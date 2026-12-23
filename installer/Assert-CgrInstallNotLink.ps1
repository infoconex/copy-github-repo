function Assert-CgrInstallNotLink {
    <#
    .SYNOPSIS
    Rejects symbolic links and junctions in managed installation paths.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Path)

    $item = Get-CgrInstallItem -Path $Path
    if ($null -eq $item) {
        return
    }

    $hasLinkType = -not [string]::IsNullOrWhiteSpace([string] $item.LinkType)
    $hasLinkTarget = -not [string]::IsNullOrWhiteSpace((@($item.Target) -join ''))
    if ($hasLinkType -or $hasLinkTarget) {
        throw (ConvertTo-CgrApplicationErrorRecord -Message "Installation path '$Path' is a symbolic link or junction. No linked content will be used." -ErrorId 'CopyGitHubRepo.UnsafeInstallPath' -TargetObject $Path)
    }
}
