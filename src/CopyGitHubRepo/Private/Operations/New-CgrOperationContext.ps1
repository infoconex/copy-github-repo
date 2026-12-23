function New-CgrOperationContext {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'This function creates an in-memory invocation context only.')]
    <#
    .SYNOPSIS
    Validates finite operation deadlines and creates a per-invocation context.
    .DESCRIPTION
    The context is local to the public invocation. It is never stored in module state.
    #>
    [CmdletBinding()]
    param(
        [hashtable] $OperationTimeouts = @{},
        [System.Threading.CancellationToken] $CancellationToken = [System.Threading.CancellationToken]::None
    )

    $allowed = @('GitHubReadAttempt', 'GitHubRead', 'GitHubMutation', 'GitControl', 'GitTransfer', 'AssetTransfer', 'LocalVerification')
    $timeouts = @{}
    foreach ($key in $OperationTimeouts.Keys) {
        $value = $OperationTimeouts[$key]
        if ($key -notin $allowed -or $value -isnot [TimeSpan] -or $value -le [TimeSpan]::Zero -or
            $value.TotalMilliseconds -gt ([uint32]::MaxValue - 1)) {
            throw [System.ArgumentException]::new("Operation timeout '$key' must name a supported operation and be a positive finite TimeSpan within the platform timer range.")
        }
        $timeouts[$key] = $value
    }

    [pscustomobject] @{
        PSTypeName = 'CopyGitHubRepo.OperationContext'
        Timeouts = $timeouts
        CancellationToken = $CancellationToken
        ReviewedSizeBytes = $null
    }
}
