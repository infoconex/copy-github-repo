function Format-CgrMigrationPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [psobject] $Plan,

        [Parameter(Mandatory)]
        [ValidateSet('Markdown', 'Json')]
        [string] $Format
    )

    process {
        if ($Format -eq 'Json') {
            return $Plan | ConvertTo-Json -Depth 20
        }

        $lines = [System.Collections.Generic.List[string]]::new()
        $lines.Add('# GitHub Repository Copy Plan')
        $lines.Add('')
        $lines.Add('| Field | Value |')
        $lines.Add('| --- | --- |')
        $lines.Add("| Source | $($Plan.SourceRepository) |")
        $lines.Add("| Destination | $($Plan.DestinationRepository) |")
        $lines.Add("| Archive | $(if ($Plan.ArchiveRepository) { $Plan.ArchiveRepository } else { 'N/A' }) |")
        $lines.Add("| Mode | $($Plan.Mode) |")
        $lines.Add("| Content mode | $($Plan.ContentMode) |")
        $lines.Add("| Source visibility | $($Plan.SourceVisibility) |")
        $lines.Add("| Destination visibility | $($Plan.DestinationVisibility) |")
        $includeReleases = [bool] (Get-CgrObjectProperty -InputObject $Plan -Name 'IncludeReleases')
        $lines.Add("| Include GitHub Releases | $includeReleases |")
        $lines.Add("| Restore Pages | $($Plan.RestorePages) |")
        $lines.Add("| Enable Actions after copy | $($Plan.EnableActionsAfterMigration) |")
        $workflow = Get-CgrObjectProperty -InputObject $Plan -Name 'WorkflowActivation'
        if ($workflow) {
            $lines.Add("| Potential workflow activation | $($workflow.HasWorkflows) |")
            $lines.Add("| Existing Actions enabled | $($workflow.OriginalActionsEnabled) |")
            $lines.Add("| Workflow consent | $($workflow.AllowWorkflowActivation) |")
        }
        $lines.Add("| Skip settings | $($Plan.SkipSettings) |")
        $lines.Add("| Plan only | $($Plan.PlanOnly) |")

        $destinationState = Get-CgrObjectProperty -InputObject $Plan -Name 'DestinationState'
        if ($destinationState) {
            $lines.Add('')
            $lines.Add('## Approved Destination Identity')
            $lines.Add('')
            $lines.Add('| Field | Value |')
            $lines.Add('| --- | --- |')
            $lines.Add("| Repository | $($destinationState.Repository) |")
            $lines.Add("| Repository ID | $($destinationState.RepositoryId) |")
            $lines.Add("| Repository node ID | $($destinationState.RepositoryNodeId) |")
            $lines.Add("| Archive | $($destinationState.ArchiveRepository) |")
            $lines.Add('')
            $lines.Add('Execution must revalidate this reviewed identity before archiving the existing destination.')
        }

        $sourceState = Get-CgrObjectProperty -InputObject $Plan -Name 'SourceState'
        if ($sourceState) {
            $lines.Add('')
            $lines.Add('## Approved Source State')
            $lines.Add('')
            $lines.Add('This immutable source fingerprint is the state approved by this plan. Execution fails closed if the source no longer matches it before mutation.')
            $lines.Add('')
            $lines.Add('| Field | Value |')
            $lines.Add('| --- | --- |')
            $lines.Add("| Repository | $(Get-CgrObjectProperty -InputObject $sourceState -Name 'Repository') |")
            $lines.Add("| Repository ID | $(Get-CgrObjectProperty -InputObject $sourceState -Name 'RepositoryId') |")
            $lines.Add("| Repository node ID | $(Get-CgrObjectProperty -InputObject $sourceState -Name 'RepositoryNodeId') |")
            $lines.Add("| Default branch | $(Get-CgrObjectProperty -InputObject $sourceState -Name 'DefaultBranch') |")
            $capturedAtUtc = Get-CgrObjectProperty -InputObject $sourceState -Name 'CapturedAtUtc'
            if ($capturedAtUtc) { $lines.Add("| Captured at UTC | $capturedAtUtc |") }

            if ($Plan.ContentMode -eq 'Snapshot') {
                $lines.Add("| Approved commit SHA | $(Get-CgrObjectProperty -InputObject $sourceState -Name 'CommitSha') |")
                $lines.Add("| Approved tree SHA | $(Get-CgrObjectProperty -InputObject $sourceState -Name 'TreeSha') |")
                $pointerFiles = @(Get-CgrObjectProperty -InputObject $sourceState -Name 'GitLfsPointerFiles')
                $lines.Add("| Git LFS pointer files | $($pointerFiles.Count) |")
                $lines.Add("| Required Git LFS objects available | $(Get-CgrObjectProperty -InputObject $sourceState -Name 'GitLfsObjectsAvailable') |")

                $historicalRecords = Get-CgrObjectProperty -InputObject $sourceState -Name 'HistoricalRecords'
                if ($historicalRecords) {
                    $tagCount = Get-CgrObjectProperty -InputObject $historicalRecords -Name 'TagCount'
                    $releaseCount = Get-CgrObjectProperty -InputObject $historicalRecords -Name 'ReleaseCount'
                    $tagCountSuffix = if (Get-CgrObjectProperty -InputObject $historicalRecords -Name 'TagCountMayBeTruncated') { '+' } else { '' }
                    $releaseCountSuffix = if (Get-CgrObjectProperty -InputObject $historicalRecords -Name 'ReleaseCountMayBeTruncated') { '+' } else { '' }
                    $lines.Add('')
                    $lines.Add('## Historical Tags and Releases')
                    $lines.Add('')
                    $lines.Add('| Record | Source | Snapshot behavior |')
                    $lines.Add('| --- | ---: | --- |')
                    $tagBehavior = if ($includeReleases) { 'Only approved selected release tags are planned as new checkpoint tags; other source tags are not published.' } elseif ($Plan.Mode -eq 'SameNameReplacement') { 'Not copied; retained by the archived original repository.' } else { 'Not copied to the clean destination.' }
                    $releaseBehavior = if ($includeReleases) { 'Only the exact approved release selection is planned for later restoration against new Snapshot checkpoint commits.' } elseif ($Plan.Mode -eq 'SameNameReplacement') { 'Not copied; retained by the archived original repository.' } else { 'Not copied to the clean destination.' }
                    $lines.Add("| Git tags | $tagCount$tagCountSuffix | $tagBehavior |")
                    $lines.Add("| GitHub Releases | $releaseCount$releaseCountSuffix | $releaseBehavior |")

                    $tagNames = @(Get-CgrObjectProperty -InputObject $historicalRecords -Name 'TagNames')
                    if ($tagNames.Count -gt 0) {
                        $lines.Add('')
                        $lines.Add("Observed source tags: $($tagNames -join ', ')")
                    }

                    $versionLikeTags = @(Get-CgrObjectProperty -InputObject $historicalRecords -Name 'VersionLikeTagNames')
                    if ($versionLikeTags.Count -gt 0) {
                        $lines.Add('')
                        $lines.Add("Release-like source tags detected: $($versionLikeTags -join ', ')")
                    }

                    if ($Plan.Mode -eq 'SameNameReplacement' -and ($tagCount -gt 0 -or $releaseCount -gt 0)) {
                        $lines.Add('')
                        $releaseSafety = if ($includeReleases) {
                            '**Release safety:** create any selected release tags and GitHub Releases on the clean replacement only after Snapshot publication and verification complete successfully.'
                        }
                        else {
                            '**Release safety:** create the new release tag and GitHub Release on the clean replacement only after Snapshot publication and verification complete successfully.'
                        }
                        $lines.Add($releaseSafety)
                    }
                }
            }
            else {
                $refs = @(Get-CgrObjectProperty -InputObject $sourceState -Name 'Refs')
                $branchTrees = @(Get-CgrObjectProperty -InputObject $sourceState -Name 'BranchTrees')
                $lines.Add("| Approved branch/tag refs | $($refs.Count) |")
                $lines.Add("| Reachable commit count | $(Get-CgrObjectProperty -InputObject $sourceState -Name 'ReachableCommitCount') |")
                $lines.Add("| Branch-tip trees | $($branchTrees.Count) |")
                $lines.Add("| Reachable Git LFS objects available | $(Get-CgrObjectProperty -InputObject $sourceState -Name 'GitLfsObjectsAvailable') |")
            }
        }

        $pages = Get-CgrObjectProperty -InputObject $Plan -Name 'Pages'
        if ([bool] (Get-CgrObjectProperty -InputObject $Plan -Name 'RestorePages') -and $pages) {
            $representability = Get-CgrObjectProperty -InputObject $pages -Name 'Representability'
            $externalReadiness = Get-CgrObjectProperty -InputObject $pages -Name 'ExternalReadiness'
            $driftEvidence = Get-CgrObjectProperty -InputObject $pages -Name 'DriftEvidence'
            $pagesSource = Get-CgrObjectProperty -InputObject $pages -Name 'Source'

            $lines.Add('')
            $lines.Add('## Approved GitHub Pages Configuration')
            $lines.Add('')
            $lines.Add('This is the immutable GitHub-side Pages evidence approved by the plan. Later Pages work must use this reviewed evidence as execution authority and revalidate drift-driving fields before any Pages mutation. External DNS, domain verification, and certificate readiness remain separate from transferable configuration.')
            $lines.Add('')
            $lines.Add('| Field | Value |')
            $lines.Add('| --- | --- |')
            $lines.Add("| Planning status | $(Get-CgrObjectProperty -InputObject $pages -Name 'Status') |")
            $lines.Add("| Pages configured | $(Get-CgrObjectProperty -InputObject $pages -Name 'Configured') |")
            $buildType = Get-CgrObjectProperty -InputObject $pages -Name 'BuildType'
            $lines.Add("| Build type | $(if ([string]::IsNullOrWhiteSpace([string] $buildType)) { 'N/A' } else { $buildType }) |")
            if ($pagesSource) {
                $lines.Add("| Publishing branch | $(Get-CgrObjectProperty -InputObject $pagesSource -Name 'Branch') |")
                $lines.Add("| Publishing path | $(Get-CgrObjectProperty -InputObject $pagesSource -Name 'Path') |")
            }
            $customDomain = Get-CgrObjectProperty -InputObject $pages -Name 'CustomDomain'
            $httpsEnforced = Get-CgrObjectProperty -InputObject $pages -Name 'HttpsEnforced'
            $lines.Add("| Custom domain | $(if ([string]::IsNullOrWhiteSpace([string] $customDomain)) { 'None' } else { $customDomain }) |")
            $lines.Add("| HTTPS enforcement intent | $(if ($null -eq $httpsEnforced) { 'Not reported' } else { [bool] $httpsEnforced }) |")
            if ($representability) {
                $lines.Add("| Representable | $(Get-CgrObjectProperty -InputObject $representability -Name 'IsRepresentable') |")
                $lines.Add("| Representability status | $(Get-CgrObjectProperty -InputObject $representability -Name 'Status') |")
                $lines.Add("| Representability reason | $((Get-CgrObjectProperty -InputObject $representability -Name 'Reason').ToString().Replace('|', '\|')) |")
            }
            if ($externalReadiness) {
                $lines.Add("| Domain verification readiness | $(Get-CgrObjectProperty -InputObject $externalReadiness -Name 'DomainVerification') |")
                $certificate = Get-CgrObjectProperty -InputObject $externalReadiness -Name 'Certificate'
                $certificateState = if ($certificate -is [string]) { $certificate } else { Get-CgrObjectProperty -InputObject $certificate -Name 'state' }
                $lines.Add("| Certificate readiness | $(if ([string]::IsNullOrWhiteSpace([string] $certificateState)) { 'NotReportedByGitHub' } else { $certificateState }) |")
                $lines.Add("| DNS evidence | $(Get-CgrObjectProperty -InputObject $externalReadiness -Name 'Dns') |")
            }
            if ($driftEvidence) {
                $lines.Add('')
                $lines.Add('### Pages drift-driving evidence')
                $lines.Add('')
                $lines.Add('| Configured | Build type | Branch | Path | Custom domain | HTTPS enforced |')
                $lines.Add('| --- | --- | --- | --- | --- | --- |')
                $lines.Add("| $(Get-CgrObjectProperty -InputObject $driftEvidence -Name 'Configured') | $(Get-CgrObjectProperty -InputObject $driftEvidence -Name 'BuildType') | $(Get-CgrObjectProperty -InputObject $driftEvidence -Name 'Branch') | $(Get-CgrObjectProperty -InputObject $driftEvidence -Name 'Path') | $(Get-CgrObjectProperty -InputObject $driftEvidence -Name 'CustomDomain') | $(Get-CgrObjectProperty -InputObject $driftEvidence -Name 'HttpsEnforced') |")
            }
        }

        $releaseSelection = Get-CgrObjectProperty -InputObject $Plan -Name 'ReleaseSelection'
        $releaseCheckpointPlan = Get-CgrObjectProperty -InputObject $Plan -Name 'ReleaseCheckpointPlan'
        if ($Plan.ContentMode -eq 'Snapshot' -and $includeReleases -and $releaseSelection -and $releaseCheckpointPlan) {
            $lines.Add('')
            $lines.Add('## Approved Snapshot Release Checkpoints')
            $lines.Add('')
            $lines.Add('Release filtering determines the approved release inventory; checkpoint order below is independently derived from peeled source commit ancestry. Execution must consume this reviewed evidence without rerunning live release selection or inventing a new order.')
            $lines.Add('')
            $lines.Add('| Field | Value |')
            $lines.Add('| --- | --- |')
            $lines.Add("| Available source releases | $(Get-CgrObjectProperty -InputObject $releaseSelection -Name 'AvailableReleaseCount') |")
            $lines.Add("| Selected releases | $(Get-CgrObjectProperty -InputObject $releaseSelection -Name 'SelectedReleaseCount') |")
            $lines.Add("| Distinct checkpoint boundaries | $(Get-CgrObjectProperty -InputObject $releaseCheckpointPlan -Name 'CheckpointCount') |")
            $lines.Add("| Planned Snapshot commits | $(Get-CgrObjectProperty -InputObject $releaseCheckpointPlan -Name 'PlannedSnapshotCommitCount') |")
            $lines.Add("| Final current-state checkpoint required | $(Get-CgrObjectProperty -InputObject $releaseCheckpointPlan -Name 'FinalHeadCheckpointRequired') |")
            $sourceHead = Get-CgrObjectProperty -InputObject $releaseCheckpointPlan -Name 'SourceHead'
            $lines.Add("| Reviewed default-branch HEAD | $($sourceHead.CommitSha) |")
            $lines.Add("| Reviewed default-branch tree | $($sourceHead.TreeSha) |")
            $includePatterns = @(Get-CgrObjectProperty -InputObject $releaseSelection -Name 'IncludePatterns')
            $excludePatterns = @(Get-CgrObjectProperty -InputObject $releaseSelection -Name 'ExcludePatterns')
            $lines.Add("| Include tag filters | $(if ($includePatterns.Count -gt 0) { $includePatterns -join ', ' } else { 'All' }) |")
            $lines.Add("| Exclude tag filters | $(if ($excludePatterns.Count -gt 0) { $excludePatterns -join ', ' } else { 'None' }) |")
            $lines.Add("| Include prereleases | $(Get-CgrObjectProperty -InputObject $releaseSelection -Name 'IncludePrerelease') |")
            $lines.Add("| Include drafts | $(Get-CgrObjectProperty -InputObject $releaseSelection -Name 'IncludeDraftReleases') |")
            $releaseLimit = Get-CgrObjectProperty -InputObject $releaseSelection -Name 'ReleaseCount'
            $lines.Add("| Newest release limit | $(if ($null -ne $releaseLimit) { $releaseLimit } else { 'None' }) |")

            $releaseEvidence = @(Get-CgrObjectProperty -InputObject $releaseCheckpointPlan -Name 'ReleaseEvidence')
            if ($releaseEvidence.Count -gt 0) {
                $lines.Add('')
                $lines.Add('### Selected release evidence')
                $lines.Add('')
                $lines.Add('| Selection order | Tag | Tag ref type | Tag ref SHA | Peeled commit SHA | Tree SHA |')
                $lines.Add('| ---: | --- | --- | --- | --- | --- |')
                foreach ($evidence in $releaseEvidence) {
                    $lines.Add("| $($evidence.SelectionOrder) | $($evidence.TagName) | $($evidence.TagObjectType) | $($evidence.TagObjectSha) | $($evidence.PeeledCommitSha) | $($evidence.TreeSha) |")
                }
            }

            $checkpoints = @(Get-CgrObjectProperty -InputObject $releaseCheckpointPlan -Name 'Checkpoints')
            if ($checkpoints.Count -gt 0) {
                $lines.Add('')
                $lines.Add('### Checkpoint construction order')
                $lines.Add('')
                $lines.Add('| Checkpoint | Source commit SHA | Source tree SHA | Selected release tags |')
                $lines.Add('| ---: | --- | --- | --- |')
                foreach ($checkpoint in $checkpoints) {
                    $lines.Add("| $($checkpoint.Order) | $($checkpoint.SourceCommitSha) | $($checkpoint.SourceTreeSha) | $(@($checkpoint.TagNames) -join ', ') |")
                }
            }
        }
        elseif ($Plan.ContentMode -eq 'FullHistory' -and $includeReleases -and $releaseSelection) {
            $lines.Add('')
            $lines.Add('## Approved GitHub Releases')
            $lines.Add('')
            $lines.Add('This is the exact GitHub Release inventory approved by the plan. Execution revalidates these releases before restoration; newly published matching releases do not silently join the migration.')
            $lines.Add('')
            $lines.Add('| Field | Value |')
            $lines.Add('| --- | --- |')
            $lines.Add("| Available source releases | $(Get-CgrObjectProperty -InputObject $releaseSelection -Name 'AvailableReleaseCount') |")
            $lines.Add("| Selected releases | $(Get-CgrObjectProperty -InputObject $releaseSelection -Name 'SelectedReleaseCount') |")
            $lines.Add("| Selected assets | $(Get-CgrObjectProperty -InputObject $releaseSelection -Name 'SelectedAssetCount') |")
            $sourceLatestTag = Get-CgrObjectProperty -InputObject $releaseSelection -Name 'SourceLatestTag'
            $lines.Add("| Source Latest release | $(if ([string]::IsNullOrWhiteSpace([string] $sourceLatestTag)) { 'None' } else { $sourceLatestTag }) |")
            $lines.Add("| Source Latest selected | $([bool] (Get-CgrObjectProperty -InputObject $releaseSelection -Name 'SourceLatestSelected')) |")
            $includePatterns = @(Get-CgrObjectProperty -InputObject $releaseSelection -Name 'IncludePatterns')
            $excludePatterns = @(Get-CgrObjectProperty -InputObject $releaseSelection -Name 'ExcludePatterns')
            $lines.Add("| Include tag filters | $(if ($includePatterns.Count -gt 0) { $includePatterns -join ', ' } else { 'All' }) |")
            $lines.Add("| Exclude tag filters | $(if ($excludePatterns.Count -gt 0) { $excludePatterns -join ', ' } else { 'None' }) |")
            $lines.Add("| Include prereleases | $(Get-CgrObjectProperty -InputObject $releaseSelection -Name 'IncludePrerelease') |")
            $lines.Add("| Include drafts | $(Get-CgrObjectProperty -InputObject $releaseSelection -Name 'IncludeDraftReleases') |")
            $releaseLimit = Get-CgrObjectProperty -InputObject $releaseSelection -Name 'ReleaseCount'
            $lines.Add("| Newest release limit | $(if ($null -ne $releaseLimit) { $releaseLimit } else { 'None' }) |")

            $approvedReleases = @(Get-CgrObjectProperty -InputObject $releaseSelection -Name 'Releases')
            if ($approvedReleases.Count -gt 0) {
                $lines.Add('')
                $lines.Add('| Tag | Commit SHA | Latest | Draft | Prerelease | Assets |')
                $lines.Add('| --- | --- | --- | --- | --- | ---: |')
                foreach ($release in $approvedReleases) {
                    $lines.Add("| $($release.TagName) | $($release.TargetCommitSha) | $([bool] $release.IsLatest) | $($release.Draft) | $($release.Prerelease) | $(@($release.Assets).Count) |")
                }
            }
        }

        $lines.Add('')
        $lines.Add('## Steps')
        $lines.Add('')
        $lines.Add('| Order | Step | Mutates GitHub | Description |')
        $lines.Add('| ---: | --- | --- | --- |')

        foreach ($step in @($Plan.Steps)) {
            $description = ([string] $step.Description).Replace('|', '\|')
            $lines.Add("| $($step.Order) | $($step.Name) | $($step.MutatesGitHub) | $description |")
        }

        $lines.Add('')
        $lines.Add('This report is a dry-run repository copy plan. No GitHub repository was created, renamed, overwritten, deleted, or given new GitHub Releases.')

        return $lines -join [Environment]::NewLine
    }
}
