function Resolve-CgrGitObjectTree {
    <#
    .SYNOPSIS
    Resolves an immutable commit or annotated tag object to its tree.
    .DESCRIPTION
    Rejects missing, malformed or excessively nested tag evidence.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Repository,
        [Parameter(Mandatory)] [string] $ObjectSha,
        [Parameter(Mandatory)] [ValidateSet('commit', 'tag')] [string] $ObjectType,
        [ValidateNotNullOrEmpty()] [string] $HostName = 'github.com'
    )

    $sha = $ObjectSha
    $type = $ObjectType
    for ($depth = 0; $depth -lt 16; $depth++) {
        if ($sha -notmatch '^[0-9a-fA-F]{40}$') {
            throw [System.InvalidOperationException]::new('Workflow inventory requires an immutable Git object SHA.')
        }
        if ($type -eq 'commit') {
            $commit = Get-CgrGitHubApi -Path "repos/$Repository/git/commits/$sha" -HostName $HostName
            $tree = [string] (Get-CgrObjectProperty -InputObject (Get-CgrObjectProperty -InputObject $commit -Name 'tree') -Name 'sha')
            if ($tree -notmatch '^[0-9a-fA-F]{40}$' -or [string] $commit.sha -ne $sha) {
                throw [System.InvalidOperationException]::new('The reviewed Git commit tree could not be verified.')
            }
            return $tree
        }

        if ($type -ne 'tag') {
            throw [System.InvalidOperationException]::new('The reviewed Git tag does not resolve to a commit.')
        }
        $tag = Get-CgrGitHubApi -Path "repos/$Repository/git/tags/$sha" -HostName $HostName
        if ([string] $tag.sha -ne $sha) {
            throw [System.InvalidOperationException]::new('The reviewed Git tag identity could not be verified.')
        }
        $object = Get-CgrObjectProperty -InputObject $tag -Name 'object'
        $sha = [string] (Get-CgrObjectProperty -InputObject $object -Name 'sha')
        $type = [string] (Get-CgrObjectProperty -InputObject $object -Name 'type')
    }
    throw [System.InvalidOperationException]::new('The reviewed Git tag exceeded the supported nesting depth.')
}
