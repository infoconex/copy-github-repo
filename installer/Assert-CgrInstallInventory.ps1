function Assert-CgrInstallInventory {
    <#
    .SYNOPSIS
    Compares an installation tree against a previously captured inventory.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [System.Collections.Generic.Dictionary[string, string]] $Expected,
        [Parameter(Mandatory)] [string] $Path
    )

    $actual = Get-CgrInstallInventory -Path $Path
    if ($actual.Count -ne $Expected.Count) {
        throw "Installation inventory differs at '$Path'."
    }
    foreach ($entry in $Expected.GetEnumerator()) {
        if (-not $actual.ContainsKey($entry.Key) -or $actual[$entry.Key] -ne $entry.Value) {
            throw "Installation inventory differs at '$Path' for '$($entry.Key)'."
        }
    }
}
