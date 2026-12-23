function Get-CgrActionsEnabled {
    <#
    .SYNOPSIS
    Reads an explicit Boolean repository Actions permission.
    .DESCRIPTION
    Missing, malformed and inaccessible permission state is never interpreted as disabled.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Repository,
        [ValidateNotNullOrEmpty()] [string] $HostName = 'github.com'
    )

    $permissions = Get-CgrGitHubApi -Path "repos/$Repository/actions/permissions" -HostName $HostName
    $property = if ($null -ne $permissions) { $permissions.PSObject.Properties['enabled'] } else { $null }
    if ($null -eq $property -or $property.Value -isnot [bool]) {
        throw [System.InvalidOperationException]::new("Actions permission state for '$Repository' could not be verified as a Boolean.")
    }
    return [bool] $property.Value
}
