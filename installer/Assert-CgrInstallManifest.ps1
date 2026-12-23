function Assert-CgrInstallManifest {
    <#
    .SYNOPSIS
    Validates the module manifest version and identity.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $Version,
        [Parameter(Mandatory)] [guid] $Guid
    )

    $manifestPath = Join-Path $Path 'CopyGitHubRepo.psd1'
    $module = Test-ModuleManifest -Path $manifestPath -ErrorAction Stop
    if ($module.Version.ToString() -ne $Version -or $module.Guid -ne $Guid) {
        throw (ConvertTo-CgrApplicationErrorRecord -Message "Module identity or version at '$manifestPath' does not match the source." -ErrorId 'CopyGitHubRepo.InstalledVersionMismatch' -TargetObject $manifestPath)
    }
}
