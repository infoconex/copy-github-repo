function Invoke-CgrNewDestinationFullHistory {
    <#
    .SYNOPSIS
    Orchestrates verified FullHistory publication to a newly created destination.

    .DESCRIPTION
    Copies approved history, reloads and verifies the destination, optionally
    restores the exact GitHub Releases approved during planning, then restores
    supported settings and protection. Release restoration never runs before
    FullHistory verification succeeds.

    .NOTES
    The destination repository has already been created when this function begins.
    Public ShouldProcess consent is owned by Copy-GitHubRepository; this boundary
    owns fail-safe sequencing and recovery reporting after mutation has started.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'The public Copy-GitHubRepository command performs ShouldProcess before calling this orchestration boundary.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [psobject] $Plan,
        [Parameter(Mandatory)] [psobject] $SourceRepository,
        [Parameter(Mandatory)] [psobject] $DestinationRepository,
        [ValidateNotNullOrEmpty()] [string] $HostName = 'github.com',
        [string] $ReportPath,
        [AllowNull()] [psobject] $RecoveryIntent
    )

    $includeReleases = [bool] (Get-CgrObjectProperty -InputObject $Plan -Name 'IncludeReleases')
    $completedSteps = [System.Collections.Generic.List[object]]::new()
    $completedSteps.Add([pscustomobject] @{ Order = 1; Name = 'CreateDestinationRepository'; MutatedGitHub = $true; Verified = $true })
    $failureStage = 'CopyFullHistory'
    $sourceState = Get-CgrObjectProperty -InputObject $Plan -Name 'SourceState'
    $copyResult = $null
    $verification = $null
    $releases = [pscustomobject] @{
        PSTypeName = 'CopyGitHubRepo.ReleaseMigrationResult'
        SourceRepository = $SourceRepository.FullName
        DestinationRepository = $DestinationRepository.FullName
        ApprovedReleaseCount = 0
        DestinationReleaseCount = 0
        Releases = @()
        Unsupported = @()
        IsSuccessful = $true
        Status = 'NotRequested'
    }

    try {
        $failureStage = 'InitializeWorkflowActivationGuard'
        $workflowGuard = Initialize-CgrWorkflowActivationGuard -Plan $Plan -DestinationRepository $DestinationRepository -RecoveryIntent $RecoveryIntent -HostName $HostName
        $failureStage = 'CopyFullHistory'
        if ($RecoveryIntent) {
            Set-CgrRecoveryIntentStage -Intent $RecoveryIntent -Stage 'ExecuteMigration' -Outcome AttemptedUnknown -Repository $DestinationRepository.FullName
        }
        $copyResult = Copy-CgrRepositoryFullHistory -SourceRepository $SourceRepository -DestinationRepository $DestinationRepository -HostName $HostName -ApprovedSourceState $sourceState
        $completedSteps.Add([pscustomobject] @{ Order = $completedSteps.Count + 1; Name = 'CopyFullHistory'; MutatedGitHub = $true; Verified = $copyResult.IsSuccessful })

        $failureStage = 'ReloadDestination'
        $verifiedDestination = Get-CgrRepository -Repository $DestinationRepository.FullName -HostName $HostName

        $failureStage = 'VerifyFullHistory'
        $verification = Invoke-CgrActivityStage -Name 'VerifyDestinationContent' -Message 'Verify destination content' -Action {
            if ($sourceState) {
                return Invoke-CgrApprovedFullHistoryVerification -SourceRepository $SourceRepository -DestinationRepository $verifiedDestination -ApprovedSourceState $sourceState
            }
            Invoke-CgrRepositoryFullHistoryVerification -SourceRepository $SourceRepository -DestinationRepository $verifiedDestination
        }
        $completedSteps.Add([pscustomobject] @{ Order = $completedSteps.Count + 1; Name = 'VerifyFullHistory'; MutatedGitHub = $false; Verified = $verification.IsSuccessful })

        if ($includeReleases) {
            $failureStage = 'RestoreGitHubReleases'
            if (-not $verification.IsSuccessful) {
                $releases = [pscustomobject] @{
                    PSTypeName = 'CopyGitHubRepo.ReleaseMigrationResult'
                    SourceRepository = $SourceRepository.FullName
                    DestinationRepository = $verifiedDestination.FullName
                    ApprovedReleaseCount = @($Plan.ReleaseSelection.Releases).Count
                    DestinationReleaseCount = 0
                    Releases = @()
                    Unsupported = @()
                    IsSuccessful = $false
                    Status = 'FullHistoryVerificationFailed'
                }
            }
            else {
                $releases = Invoke-CgrActivityStage -Name 'RestoreGitHubReleases' -Message 'Restore approved GitHub Releases and assets' -Action {
                    Copy-CgrApprovedGitHubRelease `
                        -SourceRepository $SourceRepository `
                        -DestinationRepository $verifiedDestination `
                        -ApprovedSelection $Plan.ReleaseSelection `
                        -HostName $HostName
                }
                $releases | Add-Member -NotePropertyName Status -NotePropertyValue 'Restored' -Force
            }
            $completedSteps.Add([pscustomobject] @{
                    Order = $completedSteps.Count + 1
                    Name = 'RestoreGitHubReleases'
                    MutatedGitHub = [bool] $verification.IsSuccessful
                    Verified = $releases.IsSuccessful
                })
        }

        $configuration = Invoke-CgrPostVerificationConfigurationRestore `
            -Plan $Plan `
            -SourceRepository $SourceRepository `
            -DestinationRepository $verifiedDestination `
            -Verification $verification `
            -WorkflowGuard $workflowGuard -RecoveryIntent $RecoveryIntent `
            -ReleaseVerified (-not $includeReleases -or $releases.IsSuccessful) `
            -VerificationFailureReason 'FullHistoryVerificationFailed' `
            -CompletedSteps $completedSteps `
            -FailureStage ([ref] $failureStage) `
            -HostName $HostName
        $workflowActivation = Get-CgrObjectProperty -InputObject $configuration -Name 'WorkflowActivation'
        if ($null -eq $workflowActivation -and -not $workflowGuard.Required) {
            $workflowActivation = [pscustomobject] @{ Status = 'NotRequired'; IsSuccessful = $true; IsComplete = $true }
        }
        $settings = $configuration.Settings
        $protection = $configuration.Protection

        $copiedSourceEvidence = Get-CgrObjectProperty -InputObject $copyResult -Name 'CopiedSourceEvidence'
        $destinationEvidence = Get-CgrDestinationProvenance -ContentMode FullHistory -SourceState $sourceState -Verification $verification -DefaultBranch (Get-CgrObjectProperty -InputObject $Plan -Name 'SourceDefaultBranch')
        $releaseSuccessful = -not $includeReleases -or $releases.IsSuccessful
        $executionResult = [pscustomobject] @{
            PSTypeName = 'CopyGitHubRepo.MigrationExecutionResult'
            SchemaVersion = 1
            Status = if (-not $workflowActivation.IsSuccessful) { 'WorkflowActivationPending' } elseif (-not $verification.IsSuccessful) { 'FullHistoryVerificationFailed' } elseif (-not $releaseSuccessful) { 'ReleaseRestoreFailed' } elseif ($Plan.SkipSettings) { 'FullHistoryVerifiedSettingsSkipped' } elseif ($settings.IsSuccessful -and $protection.IsSuccessful) { 'CompletedWithSupportedSettings' } elseif (-not $settings.IsSuccessful) { 'SettingsRestoreFailed' } else { 'ProtectionRestoreFailed' }
            SourceRepository = $Plan.SourceRepository
            ApprovedSourceState = $sourceState
            ActualCopiedSourceState = $copiedSourceEvidence
            Provenance = [pscustomobject] @{
                ContentMode = 'FullHistory'
                RecordedAtUtc = [DateTimeOffset]::UtcNow.ToString('o')
                SourceRepository = $Plan.SourceRepository
                SourceRepositoryId = Get-CgrObjectProperty -InputObject $sourceState -Name 'RepositoryId'
                SourceRepositoryNodeId = Get-CgrObjectProperty -InputObject $sourceState -Name 'RepositoryNodeId'
                SourceDefaultBranch = Get-CgrObjectProperty -InputObject $sourceState -Name 'DefaultBranch'
                SourceCommitSha = $destinationEvidence.ExpectedSourceCommitSha
                SourceTreeSha = $destinationEvidence.ExpectedDestinationTreeSha
                DestinationRepository = $verifiedDestination.FullName
                DestinationRepositoryId = Get-CgrObjectProperty -InputObject $verifiedDestination -Name 'Id'
                DestinationRepositoryNodeId = Get-CgrObjectProperty -InputObject $verifiedDestination -Name 'NodeId'
                DestinationTreeSha = $destinationEvidence.ObservedDestinationTreeSha
                PlannedSourceState = $sourceState
                DestinationEvidence = $destinationEvidence
                VerificationSuccessful = $destinationEvidence.VerificationSuccessful
            }
            DestinationRepository = $DestinationRepository.FullName
            SourceVisibility = $Plan.SourceVisibility
            DestinationVisibility = $Plan.DestinationVisibility
            DestinationHtmlUrl = $DestinationRepository.HtmlUrl
            DestinationBranch = $copyResult.DefaultBranch
            SnapshotCommitSha = $null
            IsVerified = $verification.IsSuccessful -and $releaseSuccessful
            Verification = $verification
            Releases = $releases
            Settings = $settings
            Protection = $protection
            WorkflowActivation = $workflowActivation
            Plan = $Plan
            CompletedSteps = @($completedSteps)
            StoppedBeforeSettingsRestore = -not $verification.IsSuccessful
            ReleasesRestored = [bool] ($includeReleases -and $releases.IsSuccessful)
            SettingsRestored = $configuration.SettingsRestored
            ProtectionRestored = $configuration.ProtectionRestored
        }

        if ($ReportPath) {
            $failureStage = 'WriteCompletionReport'
            Write-CgrMigrationExecutionReport -Result $executionResult -Path $ReportPath | Out-Null
        }
        if ($RecoveryIntent) {
            Set-CgrRecoveryIntentStage -Intent $RecoveryIntent -Stage 'ExecuteMigration' -Outcome ResponseReceived -Repository $DestinationRepository.FullName
        }
        return $executionResult
    }
    catch {
        $originalError = $_
        $recoveryReportPath = $null
        try {
            $recoveryProvenance = [pscustomobject] @{
                ContentMode = 'FullHistory'
                DestinationEvidence = Get-CgrDestinationProvenance -ContentMode FullHistory -SourceState $sourceState -Verification $verification -DefaultBranch (Get-CgrObjectProperty -InputObject $Plan -Name 'SourceDefaultBranch')
                PlannedSourceState = $sourceState
                PlannedReleaseSelection = Get-CgrObjectProperty -InputObject $Plan -Name 'ReleaseSelection'
                ReleaseRestoreResult = $releases
                ActualCopiedSourceState = if ($copyResult) { Get-CgrObjectProperty -InputObject $copyResult -Name 'CopiedSourceEvidence' } else { $null }
            }
            $recoveryReportPath = Write-CgrMigrationRecoveryReport -Plan $Plan -DestinationRepository $DestinationRepository -FailureStage $failureStage -ErrorRecord $originalError -CompletedSteps @($completedSteps) -Provenance $recoveryProvenance -PreferredReportPath $ReportPath -RecoveryIntent $RecoveryIntent
        }
        catch { Write-Warning (Protect-CgrDiagnosticText -Text "FullHistory copy failed after destination creation, and the recovery report could not be written. Recovery reporting error: $(Protect-CgrDiagnosticText -Exception $_.Exception)") }
        if ($recoveryReportPath) { Write-Warning (Protect-CgrDiagnosticText -Text "FullHistory copy failed after destination creation. Recovery report: $recoveryReportPath") }
        throw
    }
}
