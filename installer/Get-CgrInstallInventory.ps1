function Get-CgrInstallInventory {
    <#
    .SYNOPSIS
    Collects directory names and SHA-256 hashes while rejecting linked entries.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Path)

    Assert-CgrInstallNotLink -Path $Path
    $root = Get-CgrInstallItem -Path $Path
    if ($null -eq $root -or -not $root.PSIsContainer) {
        throw "Installation directory '$Path' does not exist."
    }

    $inventory = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
    $pending = [System.Collections.Generic.Stack[string]]::new()
    $pending.Push($root.FullName)
    while ($pending.Count -gt 0) {
        $directory = $pending.Pop()
        foreach ($item in @(Get-ChildItem -LiteralPath $directory -Force -ErrorAction Stop)) {
            Assert-CgrInstallNotLink -Path $item.FullName
            $relativePath = [System.IO.Path]::GetRelativePath($root.FullName, $item.FullName)
            if ($item.PSIsContainer) {
                $inventory.Add($relativePath, 'directory')
                $pending.Push($item.FullName)
            }
            else {
                $hash = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
                $inventory.Add($relativePath, "sha256:$hash")
            }
        }
    }

    return , $inventory
}
