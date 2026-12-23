function Get-CgrInstallItem {
    <#
    .SYNOPSIS
    Reads a filesystem item without following a missing path.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Path)

    try {
        return (Get-Item -LiteralPath $Path -Force -ErrorAction Stop)
    }
    catch [System.Management.Automation.ItemNotFoundException] {
        return $null
    }
}
