$script:ResolveCgrGitHubApiReadResponse = {
    param(
        [Parameter(Mandatory)]
        [object] $Result,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $Path,

        [switch] $AllowNotFound
    )

    if ($Result.ExitCode -ne 0) {
        $errorText = Protect-CgrDiagnosticText -Text ([string] $Result.ErrorText)
        $httpStatusCode = if ($null -ne $Result.PSObject.Properties['HttpStatusCode']) {
            $Result.HttpStatusCode
        }
        elseif ([string] $Result.ErrorText -match '(?i)\bHTTP\s+404\b') {
            404
        }
        else {
            0
        }
        if ($AllowNotFound -and $httpStatusCode -eq 404) {
            return [pscustomobject] @{
                Status = 'NotFound'
                Data = $null
                ErrorRecord = $null
            }
        }

        $attemptText = if ($Result.RetryAttempts -gt 1) {
            " after $($Result.RetryAttempts) attempts"
        }
        else {
            ''
        }
        $retryDiagnostic = if ([string]::IsNullOrWhiteSpace([string] $Result.RetryDiagnostic)) {
            ''
        }
        else {
            ' ' + (Protect-CgrDiagnosticText -Text ([string] $Result.RetryDiagnostic))
        }
        $message = "GitHub CLI API request failed for '$Path'$attemptText. $errorText$retryDiagnostic"
        $exception = [System.InvalidOperationException]::new((Protect-CgrDiagnosticText -Text $message.Trim()))
        $errorRecord = [System.Management.Automation.ErrorRecord]::new(
            $exception,
            'GitHubApiRequestFailed',
            [System.Management.Automation.ErrorCategory]::InvalidOperation,
            (Protect-CgrDiagnosticText -Text $Path)
        )

        return [pscustomobject] @{
            Status = 'Error'
            Data = $null
            ErrorRecord = $errorRecord
        }
    }

    $json = ($Result.Output | Out-String).Trim()
    if ([string]::IsNullOrWhiteSpace($json)) {
        return [pscustomobject] @{
            Status = 'Empty'
            Data = $null
            ErrorRecord = $null
        }
    }

    try {
        $data = $json | ConvertFrom-Json -Depth 100 -ErrorAction Stop
    }
    catch {
        $diagnostic = Protect-CgrDiagnosticText -Exception $_.Exception
        $message = "GitHub CLI API response for '$Path' was not valid JSON. $diagnostic"
        $exception = [System.IO.InvalidDataException]::new((Protect-CgrDiagnosticText -Text $message.Trim()))
        $errorRecord = [System.Management.Automation.ErrorRecord]::new(
            $exception,
            'GitHubApiResponseInvalid',
            [System.Management.Automation.ErrorCategory]::InvalidData,
            (Protect-CgrDiagnosticText -Text $Path)
        )

        return [pscustomobject] @{
            Status = 'Error'
            Data = $null
            ErrorRecord = $errorRecord
        }
    }

    return [pscustomobject] @{
        Status = 'Success'
        Data = $data
        ErrorRecord = $null
    }
}

function Invoke-CgrGitHubApiReadRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string[]] $ArgumentList,

        [ValidateRange(1, 10)]
        [int] $MaxAttempts = 3,

        [ValidateRange(1, 60000)]
        [int] $BaseDelayMilliseconds = 250,

        [ValidateRange(1, 60000)]
        [int] $MaxDelayMilliseconds = 2000,

        [ValidateRange(1, 300)]
        [int] $MaxServerRetryAfterSeconds = 60
    )

    $context = Get-CgrCurrentOperationContext
    $cancellationToken = $context.CancellationToken
    $logicalDeadline = Get-CgrOperationDeadline -Operation GitHubRead -Context $context
    $attemptDeadline = Get-CgrOperationDeadline -Operation GitHubReadAttempt -Context $context
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $remainingMilliseconds = [long] $MaxServerRetryAfterSeconds * 1000
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        $cancellationToken.ThrowIfCancellationRequested()
        $remaining = $logicalDeadline - $clock.Elapsed
        if ($remaining -le [TimeSpan]::Zero) {
            $exception = [System.TimeoutException]::new('The logical GitHub read deadline expired.')
            $errorRecord = [System.Management.Automation.ErrorRecord]::new($exception, 'GitHubReadTimedOut', [System.Management.Automation.ErrorCategory]::OperationTimeout, $null)
            $PSCmdlet.ThrowTerminatingError($errorRecord)
        }
        $attemptTimeout = if ($attemptDeadline -lt $remaining) { $attemptDeadline } else { $remaining }
        try {
            $result = Invoke-CgrNativeCommand -FilePath 'gh' -ArgumentList (@($ArgumentList) + @('--include')) -Operation GitHubReadAttempt -Timeout $attemptTimeout -CancellationToken $cancellationToken -OperationContext $context
        }
        catch {
            if ($_.FullyQualifiedErrorId -notlike 'NativeCommandTimedOut*') { throw }
            if ($clock.Elapsed -ge $logicalDeadline) {
                $exception = [System.TimeoutException]::new('The logical GitHub read deadline expired.', $_.Exception)
                $errorRecord = [System.Management.Automation.ErrorRecord]::new($exception, 'GitHubReadTimedOut', [System.Management.Automation.ErrorCategory]::OperationTimeout, $null)
                $PSCmdlet.ThrowTerminatingError($errorRecord)
            }
            $result = [pscustomobject] @{
                ExitCode = 1; Output = @(); StandardOutput = @()
                ErrorText = 'Connection timed out during GitHub read attempt.'
                StandardError = @($_.Exception.Data['StandardError'])
            }
        }
        $response = ConvertFrom-CgrGitHubApiHttpOutput -Lines @($result.Output)
        $statusCode = $response.StatusCode
        if (-not $response.HasHeaders -and [string] $result.ErrorText -match '(?i)\bHTTP\s+(?<code>[0-9]{3})\b') {
            $statusCode = [int] $Matches['code']
        }

        if ($response.HasHeaders) {
            $result.Output = @($response.Body)
            if ($null -ne $result.PSObject.Properties['StandardOutput']) {
                $result.StandardOutput = @($response.Body)
            }
            if ($statusCode -lt 200 -or $statusCode -ge 300) {
                if ($result.ExitCode -eq 0) {
                    $result.ExitCode = 1
                }
                if ([string]::IsNullOrWhiteSpace([string] $result.ErrorText)) {
                    $result.ErrorText = "HTTP $statusCode"
                }
            }
        }

        $result | Add-Member -NotePropertyName HttpStatusCode -NotePropertyValue $statusCode -Force
        $result | Add-Member -NotePropertyName RetryAttempts -NotePropertyValue $attempt -Force
        $result | Add-Member -NotePropertyName RetryDiagnostic -NotePropertyValue $null -Force

        if ($result.ExitCode -eq 0) {
            return $result
        }

        # Partial pages are never returned as a successful read or reused for a retry.
        $result.Output = @()
        if ($null -ne $result.PSObject.Properties['StandardOutput']) {
            $result.StandardOutput = @()
        }
        if ($attempt -ge $MaxAttempts) {
            return $result
        }

        $decisionParameters = @{
            StatusCode = $statusCode
            Headers = $response.Headers
            ErrorText = [string] $result.ErrorText
            Attempt = $attempt
            BaseDelayMilliseconds = $BaseDelayMilliseconds
            MaxDelayMilliseconds = $MaxDelayMilliseconds
            RemainingMilliseconds = $remainingMilliseconds
            WaitBudgetSeconds = $MaxServerRetryAfterSeconds
            Now = [DateTimeOffset] (Get-Date -AsUTC)
        }
        $decision = Get-CgrGitHubApiRetryDecision @decisionParameters
        $result.RetryDiagnostic = $decision.Diagnostic
        if (-not $decision.Retry) {
            return $result
        }

        $logicalRemaining = ($logicalDeadline - $clock.Elapsed).TotalMilliseconds
        if ($decision.DelayMilliseconds -ge $logicalRemaining) {
            $result.RetryDiagnostic = 'Automatic retry stopped because the delay exceeds the remaining logical read deadline.'
            return $result
        }
        Wait-CgrRetryDelay -Milliseconds $decision.DelayMilliseconds -CancellationToken $cancellationToken
        $remainingMilliseconds -= $decision.DelayMilliseconds
    }
}
