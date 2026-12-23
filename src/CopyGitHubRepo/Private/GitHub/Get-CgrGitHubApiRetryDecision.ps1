function Get-CgrGitHubApiRetryDecision {
    <#
    .SYNOPSIS
    Determines a bounded read retry using GitHub response timing and the remaining wait budget.
    #>
    [CmdletBinding()]
    param(
        [int] $StatusCode,
        [hashtable] $Headers = @{},
        [string] $ErrorText,
        [ValidateRange(1, 10)] [int] $Attempt,
        [ValidateRange(1, 60000)] [int] $BaseDelayMilliseconds,
        [ValidateRange(1, 60000)] [int] $MaxDelayMilliseconds,
        [long] $RemainingMilliseconds,
        [int] $WaitBudgetSeconds,
        [DateTimeOffset] $Now
    )

    $decision = [pscustomobject] @{ Retry = $false; DelayMilliseconds = 0; Diagnostic = $null }
    $rateMessage = $ErrorText -match '(?i)secondary rate limit|rate limit exceeded|abuse detection'
    $secondary = $ErrorText -match '(?i)secondary rate limit|abuse detection'
    $primary = $Headers.ContainsKey('X-RateLimit-Remaining') -and $Headers['X-RateLimit-Remaining'] -eq '0'
    $hasRetryAfter = $Headers.ContainsKey('Retry-After')
    $throttled = $StatusCode -eq 429 -or ($StatusCode -eq 403 -and ($rateMessage -or $primary -or $hasRetryAfter))
    $transient = $StatusCode -in @(502, 503, 504)
    if ($StatusCode -eq 0) {
        $transient = $ErrorText -match '(?i)connection (was )?reset|connection timed out|temporary failure|TLS handshake timeout|server disconnected|unexpected EOF'
    }

    if (-not $throttled -and -not $transient) {
        return $decision
    }

    [double] $delay = 0
    if ($throttled) {
        if ($Headers.ContainsKey('X-RateLimit-Remaining') -and [string] $Headers['X-RateLimit-Remaining'] -notmatch '^\d+$') {
            $decision.Diagnostic = 'Automatic retry stopped because the remaining rate limit was invalid.'
            return $decision
        }

        if ($hasRetryAfter) {
            [long] $seconds = 0
            $value = [string] $Headers['Retry-After']
            if ($value -notmatch '^\d+$' -or -not [long]::TryParse($value, [ref] $seconds)) {
                $decision.Diagnostic = 'Automatic retry stopped because Retry-After was invalid.'
                return $decision
            }
            $delay = [double] $seconds * 1000
        }

        if ($primary) {
            [long] $reset = 0
            $value = [string] $Headers['X-RateLimit-Reset']
            if ($value -notmatch '^\d+$' -or -not [long]::TryParse($value, [ref] $reset)) {
                $decision.Diagnostic = 'Automatic retry stopped because the primary rate-limit reset was missing or invalid.'
                return $decision
            }
            try {
                $resetTime = [DateTimeOffset]::FromUnixTimeSeconds($reset)
                $resetDelay = [Math]::Max(0, [Math]::Ceiling(($resetTime - $Now).TotalMilliseconds)) + 1000
                $delay = [Math]::Max($delay, $resetDelay)
            }
            catch [System.ArgumentOutOfRangeException] {
                $decision.Diagnostic = 'Automatic retry stopped because the primary rate-limit reset was invalid.'
                return $decision
            }
        }

        if (-not $hasRetryAfter -and -not $primary) {
            if ($secondary -or $StatusCode -eq 429) {
                $delay = 60000 * [Math]::Pow(2, $Attempt - 1)
            }
            else {
                $decision.Diagnostic = 'Automatic retry stopped because rate-limit timing was unavailable.'
                return $decision
            }
        }
    }
    else {
        $baseDelay = [Math]::Min($MaxDelayMilliseconds, $BaseDelayMilliseconds * [Math]::Pow(2, $Attempt - 1))
        $jitter = Get-Random -Minimum 0 -Maximum ([Math]::Max(1, [int] [Math]::Ceiling($BaseDelayMilliseconds / 4)) + 1)
        $delay = [Math]::Min($MaxDelayMilliseconds, $baseDelay + $jitter)
    }

    if ($delay -gt $RemainingMilliseconds) {
        $secondsRequested = [Math]::Ceiling($delay / 1000)
        $decision.Diagnostic = "Automatic retry was not attempted because the required $secondsRequested second delay exceeds the $WaitBudgetSeconds second automatic-wait limit or its remaining budget."
        return $decision
    }

    if ($throttled -and $delay -lt $RemainingMilliseconds) {
        $jitter = Get-Random -Minimum 0 -Maximum 1001
        $delay += [Math]::Min($jitter, $RemainingMilliseconds - $delay)
    }

    $decision.Retry = $true
    $decision.DelayMilliseconds = [int] $delay
    return $decision
}
) {
            $decision.Diagnostic = 'Automatic retry stopped because the remaining rate limit was invalid.'
            return $decision
        }

        if ($hasRetryAfter) {
            [long] $seconds = 0
            $value = [string] $Headers['Retry-After']
            if ($value -notmatch '^\d+$' -or -not [long]::TryParse($value, [ref] $seconds)) {
                $decision.Diagnostic = 'Automatic retry stopped because Retry-After was invalid.'
                return $decision
            }
            $delay = [double] $seconds * 1000
        }

        if ($primary) {
            [long] $reset = 0
            $value = [string] $Headers['X-RateLimit-Reset']
            if ($value -notmatch '^\d+$' -or -not [long]::TryParse($value, [ref] $reset)) {
                $decision.Diagnostic = 'Automatic retry stopped because the primary rate-limit reset was missing or invalid.'
                return $decision
            }
            try {
                $resetTime = [DateTimeOffset]::FromUnixTimeSeconds($reset)
                $resetDelay = [Math]::Max(0, [Math]::Ceiling(($resetTime - $Now).TotalMilliseconds)) + 1000
                $delay = [Math]::Max($delay, $resetDelay)
            }
            catch [System.ArgumentOutOfRangeException] {
                $decision.Diagnostic = 'Automatic retry stopped because the primary rate-limit reset was invalid.'
                return $decision
            }
        }

        if (-not $hasRetryAfter -and -not $primary) {
            if ($secondary -or $StatusCode -eq 429) {
                $delay = 60000 * [Math]::Pow(2, $Attempt - 1)
            }
            else {
                $decision.Diagnostic = 'Automatic retry stopped because rate-limit timing was unavailable.'
                return $decision
            }
        }
    }
    else {
        $baseDelay = [Math]::Min($MaxDelayMilliseconds, $BaseDelayMilliseconds * [Math]::Pow(2, $Attempt - 1))
        $jitter = Get-Random -Minimum 0 -Maximum ([Math]::Max(1, [int] [Math]::Ceiling($BaseDelayMilliseconds / 4)) + 1)
        $delay = [Math]::Min($MaxDelayMilliseconds, $baseDelay + $jitter)
    }

    if ($delay -gt $RemainingMilliseconds) {
        $secondsRequested = [Math]::Ceiling($delay / 1000)
        $decision.Diagnostic = "Automatic retry was not attempted because the required $secondsRequested second delay exceeds the $WaitBudgetSeconds second automatic-wait limit or its remaining budget."
        return $decision
    }

    if ($throttled -and $delay -lt $RemainingMilliseconds) {
        $jitter = Get-Random -Minimum 0 -Maximum 1001
        $delay += [Math]::Min($jitter, $RemainingMilliseconds - $delay)
    }

    $decision.Retry = $true
    $decision.DelayMilliseconds = [int] $delay
    return $decision
}
