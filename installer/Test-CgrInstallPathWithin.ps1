function Test-CgrInstallPathWithin {
    <#
    .SYNOPSIS
    Checks whether a path is contained within another path.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $Parent
    )

    $relative = [System.IO.Path]::GetRelativePath($Parent, $Path)
    if ([System.IO.Path]::IsPathRooted($relative) -or $relative -eq '..') {
        return $false
    }

    $parentPrefix = '..' + [System.IO.Path]::DirectorySeparatorChar
    $alternatePrefix = '..' + [System.IO.Path]::AltDirectorySeparatorChar
    return -not $relative.StartsWith($parentPrefix, [StringComparison]::Ordinal) -and -not $relative.StartsWith($alternatePrefix, [StringComparison]::Ordinal)
}
