function Get-CgrOperationDeadline {
    <#
    .SYNOPSIS
    Resolves a finite deadline for a named operation.
    .DESCRIPTION
    Transfer and large verification defaults scale with reviewed bytes in whole GiB.
    Unknown sizes use the documented fallback. The platform timer range is the cap.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('GitHubReadAttempt', 'GitHubRead', 'GitHubMutation', 'GitControl', 'GitTransfer', 'AssetTransfer', 'LocalVerification')]
        [string] $Operation,
        [Parameter(Mandatory)] [psobject] $Context,
        [AllowNull()] [Nullable[long]] $SizeBytes
    )

    if ($Context.Timeouts.ContainsKey($Operation)) { return [TimeSpan] $Context.Timeouts[$Operation] }
    if (-not $PSBoundParameters.ContainsKey('SizeBytes')) { $SizeBytes = $Context.ReviewedSizeBytes }
    $gib = if ($null -ne $SizeBytes -and $SizeBytes -ge 0) { [Math]::Ceiling([double] $SizeBytes / 1GB) } else { $null }
    $seconds = switch ($Operation) {
        'GitHubReadAttempt' { 60 }
        'GitHubRead' { 180 }
        'GitHubMutation' { 120 }
        'GitControl' { 60 }
        'GitTransfer' { if ($null -eq $gib) { 3600 } else { 1800 + 600 * $gib } }
        default { if ($null -eq $gib) { 1800 } else { 900 + 300 * $gib } }
    }
    $milliseconds = [Math]::Min([double] ([uint32]::MaxValue - 1), [double] $seconds * 1000)
    [TimeSpan]::FromMilliseconds($milliseconds)
}
