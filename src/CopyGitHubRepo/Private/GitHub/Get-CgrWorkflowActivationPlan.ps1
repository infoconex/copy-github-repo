function Get-CgrWorkflowActivationPlan {
    <#
    .SYNOPSIS
    Captures workflow activation risk from immutable reviewed Git trees.
    .DESCRIPTION
    Treats every workflow file at a published ref tip as potentially active.
    A truncated or unavailable tree and an unknown existing Actions state fail closed.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [psobject] $SourceRepository,
        [Parameter(Mandatory)] [psobject] $SourceState,
        [AllowNull()] [psobject] $ReleaseCheckpointPlan,
        [AllowNull()] [psobject] $PagesPlan,
        [string] $ExistingDestinationRepository,
        [switch] $AllowWorkflowActivation,
        [ValidateNotNullOrEmpty()] [string] $HostName = 'github.com'
    )

    $refs = [System.Collections.Generic.List[object]]::new()
    if ($SourceState.ContentMode -eq 'Snapshot') {
        $refs.Add([pscustomobject] @{ Ref = "refs/heads/$($SourceState.DefaultBranch)"; TreeSha = [string] $SourceState.TreeSha })
        if ($ReleaseCheckpointPlan) {
            foreach ($checkpoint in @(Get-CgrObjectProperty -InputObject $ReleaseCheckpointPlan -Name 'Checkpoints')) {
                $refs.Add([pscustomobject] @{ Ref = "checkpoint:$($checkpoint.SourceCommitSha)"; TreeSha = [string] $checkpoint.SourceTreeSha })
            }
        }
    }
    elseif ($SourceState.ContentMode -eq 'FullHistory') {
        $branchTrees = @{}
        foreach ($entry in @(Get-CgrObjectProperty -InputObject $SourceState -Name 'BranchTrees')) {
            if ([string] $entry -notmatch '^(refs/heads/.+) ([0-9a-fA-F]{40})$') {
                throw [System.InvalidOperationException]::new('FullHistory branch tree evidence is malformed.')
            }
            $branchTrees[$Matches[1]] = $Matches[2]
        }
        foreach ($entry in @(Get-CgrObjectProperty -InputObject $SourceState -Name 'Refs')) {
            if ([string] $entry -notmatch '^(refs/(heads|tags)/.+) ([0-9a-fA-F]{40})$') {
                throw [System.InvalidOperationException]::new('FullHistory ref evidence is malformed.')
            }
            $refName = $Matches[1]
            $kind = $Matches[2]
            $sha = $Matches[3]
            if ($kind -eq 'heads') {
                $tree = $branchTrees[$refName]
                if ([string]::IsNullOrWhiteSpace($tree)) {
                    throw [System.InvalidOperationException]::new("Missing reviewed branch tree for '$refName'.")
                }
            }
            else {
                $tagName = $refName.Substring('refs/tags/'.Length)
                $tagRef = Get-CgrGitHubApi -Path "repos/$($SourceRepository.FullName)/git/ref/tags/$([uri]::EscapeDataString($tagName))" -HostName $HostName
                $tagObject = Get-CgrObjectProperty -InputObject $tagRef -Name 'object'
                $tagType = [string] (Get-CgrObjectProperty -InputObject $tagObject -Name 'type')
                if ([string] (Get-CgrObjectProperty -InputObject $tagObject -Name 'sha') -ne $sha -or $tagType -notin @('commit', 'tag')) {
                    throw 'Reviewed tag identity could not be verified for workflow inventory.'
                }
                $tree = Resolve-CgrGitObjectTree -Repository $SourceRepository.FullName -ObjectSha $sha -ObjectType $tagType -HostName $HostName
            }
            $refs.Add([pscustomobject] @{ Ref = $refName; TreeSha = [string] $tree })
        }
        if ($refs.Count -eq 0) { throw 'FullHistory workflow inventory requires reviewed refs.' }
    }
    else {
        throw 'Workflow inventory requires a supported reviewed content mode.'
    }

    $trees = @{}
    $inventory = @(
        foreach ($ref in $refs) {
            if ($ref.TreeSha -notmatch '^[0-9a-fA-F]{40}$') { throw 'Workflow inventory requires an immutable tree SHA.' }
            if (-not $trees.ContainsKey($ref.TreeSha)) {
                $tree = Get-CgrGitHubApi -Path "repos/$($SourceRepository.FullName)/git/trees/$($ref.TreeSha)?recursive=1" -HostName $HostName
                $truncated = Get-CgrObjectProperty -InputObject $tree -Name 'truncated'
                $entries = Get-CgrObjectProperty -InputObject $tree -Name 'tree'
                if ($truncated -isnot [bool] -or $truncated -or $null -eq $entries -or [string] $tree.sha -ne $ref.TreeSha) {
                    throw [System.InvalidOperationException]::new('The complete reviewed Git tree could not be verified for workflow inventory.')
                }
                $paths = @($entries | ForEach-Object { [string] $_.path })
                $trees[$ref.TreeSha] = @($paths | Where-Object { $_ -match '^\.github/workflows/[^/]+\.(yml|yaml)\z' } | Sort-Object -Unique)
            }
            [pscustomobject] @{ Ref = $ref.Ref; TreeSha = $ref.TreeSha; WorkflowPaths = @($trees[$ref.TreeSha]) }
        }
    )
    $hasWorkflows = @($inventory | Where-Object { @($_.WorkflowPaths).Count -gt 0 }).Count -gt 0
    $pagesNeedsActions = [bool] ($PagesPlan -and
        (Get-CgrObjectProperty -InputObject $PagesPlan -Name 'Configured') -and
        (Get-CgrObjectProperty -InputObject $PagesPlan -Name 'BuildType') -eq 'workflow')
    $originalEnabled = if (-not [string]::IsNullOrWhiteSpace($ExistingDestinationRepository)) {
        Get-CgrActionsEnabled -Repository $ExistingDestinationRepository -HostName $HostName
    }
    else { $null }
    if ($pagesNeedsActions -and (-not $AllowWorkflowActivation -or ($null -ne $originalEnabled -and -not $originalEnabled))) {
        throw [System.InvalidOperationException]::new('Workflow-based Pages requires explicit workflow activation consent and an eligible destination Actions state.')
    }

    [pscustomobject] @{
        PSTypeName = 'CopyGitHubRepo.WorkflowActivationPlan'
        SchemaVersion = 1
        Inventory = $inventory
        HasWorkflows = $hasWorkflows
        PagesRequiresActions = $pagesNeedsActions
        AllowWorkflowActivation = [bool] $AllowWorkflowActivation
        ExistingDestination = $ExistingDestinationRepository
        OriginalActionsEnabled = $originalEnabled
        Policy = 'BlockUntilVerified'
    }
}
 } | Sort-Object -Unique)
            }
            [pscustomobject] @{ Ref = $ref.Ref; TreeSha = $ref.TreeSha; WorkflowPaths = @($trees[$ref.TreeSha]) }
        }
    )
    $hasWorkflows = @($inventory | Where-Object { @($_.WorkflowPaths).Count -gt 0 }).Count -gt 0
    $pagesNeedsActions = [bool] ($PagesPlan -and
        (Get-CgrObjectProperty -InputObject $PagesPlan -Name 'Configured') -and
        (Get-CgrObjectProperty -InputObject $PagesPlan -Name 'BuildType') -eq 'workflow')
    $originalEnabled = if (-not [string]::IsNullOrWhiteSpace($ExistingDestinationRepository)) {
        Get-CgrActionsEnabled -Repository $ExistingDestinationRepository -HostName $HostName
    }
    else { $null }
    if ($pagesNeedsActions -and (-not $AllowWorkflowActivation -or ($null -ne $originalEnabled -and -not $originalEnabled))) {
        throw [System.InvalidOperationException]::new('Workflow-based Pages requires explicit workflow activation consent and an eligible destination Actions state.')
    }

    [pscustomobject] @{
        PSTypeName = 'CopyGitHubRepo.WorkflowActivationPlan'
        SchemaVersion = 1
        Inventory = $inventory
        HasWorkflows = $hasWorkflows
        PagesRequiresActions = $pagesNeedsActions
        AllowWorkflowActivation = [bool] $AllowWorkflowActivation
        ExistingDestination = $ExistingDestinationRepository
        OriginalActionsEnabled = $originalEnabled
        Policy = 'BlockUntilVerified'
    }
}
