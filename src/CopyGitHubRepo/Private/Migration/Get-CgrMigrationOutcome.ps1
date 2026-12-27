function Get-CgrMigrationOutcome {
    <#
    .SYNOPSIS
    Classifies verified content and requested GitHub configuration independently.

    .DESCRIPTION
    Preserves the meaning of IsVerified on the execution result. Completion covers
    requested operations only. External DNS and certificate readiness are reported
    separately and are never inferred from a successful GitHub configuration write.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [psobject] $Result
    )

    $plan = Get-CgrObjectProperty -InputObject $Result -Name 'Plan'
    $verification = Get-CgrObjectProperty -InputObject $Result -Name 'Verification'
    $pages = Get-CgrObjectProperty -InputObject $Result -Name 'Pages'
    if ($null -eq $pages) { $pages = Get-CgrObjectProperty -InputObject $verification -Name 'Pages' }
    $contentSuccess = Get-CgrObjectProperty -InputObject $verification -Name 'GitContentSuccessful'
    if ($null -eq $contentSuccess) { $contentSuccess = Get-CgrObjectProperty -InputObject $verification -Name 'IsSuccessful' }
    if ($null -eq $contentSuccess -and $null -eq $verification) {
        $contentSuccess = Get-CgrObjectProperty -InputObject $Result -Name 'IsVerified'
    }
    $skipSettings = [bool] (Get-CgrObjectProperty -InputObject $plan -Name 'SkipSettings')
    $restorePages = [bool] (Get-CgrObjectProperty -InputObject $plan -Name 'RestorePages')
    $includeReleases = [bool] (Get-CgrObjectProperty -InputObject $plan -Name 'IncludeReleases')
    $planMode = Get-CgrObjectProperty -InputObject $plan -Name 'Mode'
    $replacementId = Get-CgrObjectProperty -InputObject $Result -Name 'ReplacementDestinationRepositoryId'
    $sameName = $planMode -eq 'SameNameReplacement' -or $null -ne $replacementId
    $archivePreserved = Get-CgrObjectProperty -InputObject $Result -Name 'ArchivedOriginalIdentityPreserved'
    $replacementDistinct = Get-CgrObjectProperty -InputObject $Result -Name 'ReplacementHasDistinctIdentity'
    $identitySuccess = if ($archivePreserved -is [bool] -and $replacementDistinct -is [bool]) {
        $archivePreserved -and $replacementDistinct
    }
    else { $null }

    $releaseResult = Get-CgrObjectProperty -InputObject $Result -Name 'Releases'
    $releaseSuccess = Get-CgrObjectProperty -InputObject $releaseResult -Name 'IsSuccessful'
    $releaseVerified = Get-CgrObjectProperty -InputObject $verification -Name 'ReleasesVerified'
    if ($releaseVerified -is [bool] -and -not $releaseVerified) { $releaseSuccess = $false }
    $releaseEvidence = if ($null -ne $releaseResult) {
        [pscustomobject] @{
            IsSuccessful = $releaseSuccess
            Status = Get-CgrObjectProperty -InputObject $releaseResult -Name 'Status'
        }
    }
    else { $null }
    $settings = Get-CgrObjectProperty -InputObject $Result -Name 'Settings'
    $protection = Get-CgrObjectProperty -InputObject $Result -Name 'Protection'
    $workflow = Get-CgrObjectProperty -InputObject $Result -Name 'WorkflowActivation'
    $workflowPlan = Get-CgrObjectProperty -InputObject $plan -Name 'WorkflowActivation'
    $workflowPlanHasWork = [bool] (
        (Get-CgrObjectProperty -InputObject $workflowPlan -Name 'HasWorkflows') -or
        (Get-CgrObjectProperty -InputObject $workflowPlan -Name 'PagesRequiresActions') -or
        (Get-CgrObjectProperty -InputObject $workflowPlan -Name 'AllowWorkflowActivation') -or
        (Get-CgrObjectProperty -InputObject $workflowPlan -Name 'OriginalActionsEnabled') -eq $false
    )
    $workflowRequested = ($null -ne $workflow) -or $workflowPlanHasWork
    $settingsSuccess = Get-CgrObjectProperty -InputObject $Result -Name 'SettingsRestored'
    if ($null -eq $settings) { $settings = [pscustomobject] @{ IsSuccessful = $settingsSuccess } }
    $protectionSuccess = Get-CgrObjectProperty -InputObject $Result -Name 'ProtectionRestored'
    if ($null -eq $protection) { $protection = [pscustomobject] @{ IsSuccessful = $protectionSuccess } }

    $stageInputs = @(
        [pscustomobject] @{ Name = 'Content'; Requested = $true; Skipped = $false; Evidence = [pscustomobject] @{ IsSuccessful = $contentSuccess } }
        [pscustomobject] @{ Name = 'Releases'; Requested = $includeReleases; Skipped = $false; Evidence = $releaseEvidence }
        [pscustomobject] @{ Name = 'Settings'; Requested = $true; Skipped = $skipSettings; Evidence = $settings }
        [pscustomobject] @{ Name = 'Pages'; Requested = $restorePages; Skipped = $false; Evidence = $pages }
        [pscustomobject] @{ Name = 'Protection'; Requested = $true; Skipped = $skipSettings; Evidence = $protection }
        [pscustomobject] @{ Name = 'WorkflowActivation'; Requested = $workflowRequested; Skipped = $false; Evidence = $workflow }
        [pscustomobject] @{ Name = 'ReplacementIdentity'; Requested = $sameName; Skipped = $false; Evidence = [pscustomobject] @{ IsSuccessful = $identitySuccess } }
    )
    $stages = @(
        foreach ($inputStage in $stageInputs) {
            $evidence = $inputStage.Evidence
            $reportedStatus = [string] (Get-CgrObjectProperty -InputObject $evidence -Name 'Status')
            $success = Get-CgrObjectProperty -InputObject $evidence -Name 'IsSuccessful'
            $complete = Get-CgrObjectProperty -InputObject $evidence -Name 'IsComplete'
            $skipped = Get-CgrObjectProperty -InputObject $evidence -Name 'Skipped'
            $status = if ($inputStage.Skipped) { 'SkippedByRequest' }
            elseif (-not $inputStage.Requested) { 'NotRequested' }
            elseif ($null -eq $evidence -or $success -isnot [bool]) { 'Unknown' }
            elseif ($reportedStatus -match '^Pending') { 'Pending' }
            elseif ($reportedStatus -eq 'Unsupported') { 'Unsupported' }
            elseif ($reportedStatus -eq 'Partial') { 'Partial' }
            elseif ($reportedStatus -eq 'Skipped') { 'Skipped' }
            elseif (-not $success) { 'Failed' }
            elseif (-not [string]::IsNullOrWhiteSpace($reportedStatus) -and $reportedStatus -notin @('NotApplicable', 'ReviewedNotConfigured', 'NotRequired', 'Restored', 'NotConfigured', 'EnabledAndVerified', 'PreservedDisabled', 'Unchanged', 'Completed', 'Verified', 'Activated', 'Enabled')) { 'Unknown' }
            elseif ($reportedStatus -in @('NotApplicable', 'ReviewedNotConfigured', 'NotRequired')) { 'NotApplicable' }
            elseif ($complete -is [bool] -and -not $complete) { 'Partial' }
            elseif ($inputStage.Name -eq 'Pages' -and (Get-CgrObjectProperty -InputObject $evidence -Name 'HttpsEnforcementStatus') -eq 'PendingCertificate') { 'Pending' }
            elseif ($inputStage.Name -eq 'Settings' -and $null -ne $skipped -and @($skipped).Count -gt 0) { 'Partial' }
            else { 'Verified' }
            [pscustomobject] @{ Name = $inputStage.Name; Status = $status; ReportedStatus = $reportedStatus }
        }
    )
    $byName = @{}
    foreach ($stage in $stages) { $byName[$stage.Name] = $stage.Status }
    $completeStatuses = @('Verified', 'NotRequested', 'NotApplicable', 'SkippedByRequest')
    $isComplete = @($stages | Where-Object { $_.Status -notin $completeStatuses }).Count -eq 0

    $externalEvidence = Get-CgrObjectProperty -InputObject $pages -Name 'ExternalReadiness'
    if ($null -eq $externalEvidence) {
        $plannedPages = Get-CgrObjectProperty -InputObject $plan -Name 'Pages'
        $externalEvidence = Get-CgrObjectProperty -InputObject $plannedPages -Name 'ExternalReadiness'
    }
    $pagesConfigured = [bool] (Get-CgrObjectProperty -InputObject $pages -Name 'Configured')
    $httpsStatus = [string] (Get-CgrObjectProperty -InputObject $pages -Name 'HttpsEnforcementStatus')
    $pagesStatus = [string] (Get-CgrObjectProperty -InputObject $pages -Name 'Status')
    $externalStatus = if (-not $restorePages) { 'NotApplicable' }
    elseif ($null -eq $pages) { 'Unknown' }
    elseif (-not $pagesConfigured -and $pagesStatus -in @('ReviewedNotConfigured', 'NotConfigured')) { 'NotApplicable' }
    elseif (-not $pagesConfigured) { 'Unknown' }
    elseif ($httpsStatus -eq 'PendingCertificate') { 'Pending' }
    else { 'Unverified' }
    $external = [pscustomobject] @{ Status = $externalStatus; IsReady = $null; Evidence = $externalEvidence }

    $mode = [string] (Get-CgrObjectProperty -InputObject $plan -Name 'ContentMode')
    $status = if ($byName.Content -ne 'Verified') {
        if ($mode -eq 'FullHistory') { 'FullHistoryVerificationFailed' } else { 'SnapshotVerificationFailed' }
    }
    elseif ($byName.ReplacementIdentity -notin $completeStatuses) { 'ReplacementIdentityUnverified' }
    elseif ($byName.Releases -notin $completeStatuses) { 'ReleaseRestoreFailed' }
    elseif ($byName.Settings -notin $completeStatuses) { 'SettingsRestoreFailed' }
    elseif ($byName.Pages -eq 'Failed') { 'PagesRestoreFailed' }
    elseif ($byName.Protection -eq 'Failed') { 'ProtectionRestoreFailed' }
    elseif ($byName.WorkflowActivation -in @('Failed', 'Pending', 'Unknown')) { 'WorkflowActivationPending' }
    elseif (-not $isComplete) { 'CompletedWithWarnings' }
    elseif ($skipSettings -and $sameName -and $mode -eq 'FullHistory') { 'SameNameFullHistoryVerifiedSettingsSkipped' }
    elseif ($skipSettings -and $sameName) { 'SameNameSnapshotVerifiedSettingsSkipped' }
    elseif ($skipSettings -and $mode -eq 'FullHistory') { 'FullHistoryVerifiedSettingsSkipped' }
    elseif ($skipSettings) { 'SnapshotVerifiedSettingsSkipped' }
    elseif ($sameName) { 'SameNameReplacementCompleted' }
    else { 'CompletedWithSupportedSettings' }

    [pscustomobject] @{
        SchemaVersion = 1
        Status = $status
        IsComplete = $isComplete
        Stages = $stages
        ExternalReadiness = $external
    }
}
