function Invoke-CgrNativeCommand {
    <#
    .SYNOPSIS
    Runs a native command with a finite deadline and cancellation.
    .DESCRIPTION
    Captures both streams and attempts process-tree cleanup on interruption.
    A remote mutation may have succeeded when interruption is reported.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $FilePath,
        [string[]] $ArgumentList = @(),
        [string[]] $PrefixArgumentList = @(),
        [hashtable] $Environment = @{},
        [ValidateSet('GitHubReadAttempt', 'GitHubRead', 'GitHubMutation', 'GitControl', 'GitTransfer', 'AssetTransfer', 'LocalVerification')]
        [string] $Operation = 'GitControl',
        [ValidateScript({ $_ -gt [TimeSpan]::Zero -and $_.TotalMilliseconds -le ([uint32]::MaxValue - 1) })]
        [TimeSpan] $Timeout,
        [System.Threading.CancellationToken] $CancellationToken = [System.Threading.CancellationToken]::None,
        [AllowNull()] [psobject] $OperationContext,
        [AllowNull()] [Nullable[long]] $SizeBytes,
        [switch] $RemoteMutation
    )

    if ($null -eq $OperationContext) { $OperationContext = Get-CgrCurrentOperationContext }
    if (-not $PSBoundParameters.ContainsKey('Timeout')) {
        $deadlineParameters = @{ Operation = $Operation; Context = $OperationContext }
        if ($PSBoundParameters.ContainsKey('SizeBytes')) { $deadlineParameters.SizeBytes = $SizeBytes }
        $Timeout = Get-CgrOperationDeadline @deadlineParameters
    }
    if (-not $PSBoundParameters.ContainsKey('CancellationToken')) {
        $CancellationToken = $OperationContext.CancellationToken
    }
    if ($CancellationToken.IsCancellationRequested) {
        $exception = [System.OperationCanceledException]::new("Native command '$FilePath' was cancelled before start.", $CancellationToken)
        $errorRecord = [System.Management.Automation.ErrorRecord]::new(
            $exception, 'NativeCommandCancelled', [System.Management.Automation.ErrorCategory]::OperationStopped,
            (Protect-CgrDiagnosticText -Text $FilePath)
        )
        $PSCmdlet.ThrowTerminatingError($errorRecord)
    }

    $effectiveArgumentList = @($PrefixArgumentList) + @($ArgumentList)
    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $FilePath
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    foreach ($argument in $effectiveArgumentList) { [void] $startInfo.ArgumentList.Add($argument) }
    foreach ($name in $Environment.Keys) {
        if ($null -eq $Environment[$name]) { [void] $startInfo.Environment.Remove($name) }
        else { $startInfo.Environment[$name] = [string] $Environment[$name] }
    }

    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    $timeoutSource = [System.Threading.CancellationTokenSource]::new($Timeout)
    $linkedSource = $null
    try {
        try {
            if (-not $process.Start()) { throw "Failed to start native command '$FilePath'." }
        }
        catch {
            $diagnostic = Protect-CgrDiagnosticText -Exception $_.Exception
            $exception = [System.InvalidOperationException]::new((Protect-CgrDiagnosticText -Text "Failed to start native command '$FilePath'. $diagnostic"))
            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                $exception, 'NativeCommandStartFailed', [System.Management.Automation.ErrorCategory]::ResourceUnavailable,
                (Protect-CgrDiagnosticText -Text $FilePath)
            )
            $PSCmdlet.ThrowTerminatingError($errorRecord)
        }

        $standardOutputTask = $process.StandardOutput.ReadToEndAsync()
        $standardErrorTask = $process.StandardError.ReadToEndAsync()
        $terminationKind = $null
        $cleanupDiagnostic = $null
        $effectiveToken = $timeoutSource.Token
        if ($CancellationToken.CanBeCanceled) {
            $linkedSource = [System.Threading.CancellationTokenSource]::CreateLinkedTokenSource($CancellationToken, $timeoutSource.Token)
            $effectiveToken = $linkedSource.Token
        }
        try {
            $null = $process.WaitForExitAsync($effectiveToken).GetAwaiter().GetResult()
            $streams = [System.Threading.Tasks.Task]::WhenAll([System.Threading.Tasks.Task[]] @($standardOutputTask, $standardErrorTask))
            $null = $streams.WaitAsync($effectiveToken).GetAwaiter().GetResult()
        }
        catch [System.OperationCanceledException] {
            $terminationKind = if ($CancellationToken.IsCancellationRequested) { 'Cancelled' } else { 'TimedOut' }
            try {
                if (-not $process.HasExited) {
                    $process.Kill($true)
                    if (-not $process.WaitForExit(2000)) { $cleanupDiagnostic = 'Process exit was not confirmed.' }
                }
                $streams = [System.Threading.Tasks.Task]::WhenAll([System.Threading.Tasks.Task[]] @($standardOutputTask, $standardErrorTask))
                if (-not $streams.Wait(2000)) {
                    $cleanupDiagnostic = 'Stream closure was not confirmed after process cleanup.'
                    $process.StandardOutput.Dispose()
                    $process.StandardError.Dispose()
                }
            }
            catch { $cleanupDiagnostic = $_.Exception.Message }
        }

        $standardOutputText = if ($standardOutputTask.IsCompletedSuccessfully) { $standardOutputTask.GetAwaiter().GetResult() } else { '' }
        $standardErrorText = if ($standardErrorTask.IsCompletedSuccessfully) { $standardErrorTask.GetAwaiter().GetResult() } else { '' }
        $standardOutput = [System.Collections.Generic.List[string]]::new()
        $standardError = [System.Collections.Generic.List[string]]::new()

        $standardOutputReader = [System.IO.StringReader]::new($standardOutputText)
        try {
            while ($null -ne ($line = $standardOutputReader.ReadLine())) {
                $standardOutput.Add($line)
            }
        }
        finally {
            $standardOutputReader.Dispose()
        }

        $standardErrorReader = [System.IO.StringReader]::new($standardErrorText)
        try {
            while ($null -ne ($line = $standardErrorReader.ReadLine())) {
                $standardError.Add($line)
            }
        }
        finally {
            $standardErrorReader.Dispose()
        }

        $standardOutputLines = @($standardOutput)
        $standardErrorLines = @($standardError)

        if ($null -ne $terminationKind) {
            if ($terminationKind -eq 'Cancelled') {
                $message = "Native command '$FilePath' was cancelled."
                $errorId = 'NativeCommandCancelled'
                $errorCategory = [System.Management.Automation.ErrorCategory]::OperationStopped
            }
            else {
                $message = "Native command '$FilePath' timed out after $($Timeout.TotalSeconds) second(s)."
                $errorId = 'NativeCommandTimedOut'
                $errorCategory = [System.Management.Automation.ErrorCategory]::OperationTimeout
            }

            $exception = [System.OperationCanceledException]::new((Protect-CgrDiagnosticText -Text $message))
            $exception.Data['FilePath'] = Protect-CgrDiagnosticText -Text $FilePath
            $exception.Data['StandardOutput'] = @($standardOutputLines | ForEach-Object { Protect-CgrDiagnosticText -Text $_ })
            $exception.Data['StandardError'] = @($standardErrorLines | ForEach-Object { Protect-CgrDiagnosticText -Text $_ })
            if ($RemoteMutation) { $exception.Data['RemoteOutcome'] = 'Unknown' }
            if ($terminationKind -eq 'TimedOut') {
                $exception.Data['Timeout'] = $Timeout
            }
            if (-not [string]::IsNullOrWhiteSpace($cleanupDiagnostic)) {
                $exception.Data['ProcessCleanupDiagnostic'] = Protect-CgrDiagnosticText -Text $cleanupDiagnostic
            }

            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                $exception,
                $errorId,
                $errorCategory,
                (Protect-CgrDiagnosticText -Text $FilePath)
            )
            $PSCmdlet.ThrowTerminatingError($errorRecord)
        }

        [pscustomobject] @{
            PSTypeName = 'CopyGitHubRepo.NativeCommandResult'
            FilePath = $FilePath
            Arguments = $effectiveArgumentList
            ExitCode = $process.ExitCode
            StandardOutput = $standardOutputLines
            StandardError = $standardErrorLines
            Output = $standardOutputLines
            ErrorText = ($standardErrorLines | ForEach-Object { $_.ToString() }) -join [Environment]::NewLine
        }
    }
    finally {
        if ($null -ne $linkedSource) { $linkedSource.Dispose() }
        $timeoutSource.Dispose()
        $process.Dispose()
    }
}
