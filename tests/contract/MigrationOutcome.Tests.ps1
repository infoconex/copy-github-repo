BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $root 'src/CopyGitHubRepo/CopyGitHubRepo.psd1') -Force
}

Describe 'Canonical migration outcome' {
    It 'classifies <Case> consistently' -ForEach @(
        @{ Case = 'Pages failure'; Stage = 'Pages'; Evidence = @{ Status = 'Failed'; IsSuccessful = $false; IsComplete = $false }; Expected = 'Failed'; Complete = $false; Status = 'PagesRestoreFailed' }
        @{ Case = 'partial protection'; Stage = 'Protection'; Evidence = @{ Status = 'Partial'; IsSuccessful = $true; IsComplete = $false }; Expected = 'Partial'; Complete = $false; Status = 'CompletedWithWarnings' }
        @{ Case = 'unsupported protection'; Stage = 'Protection'; Evidence = @{ Status = 'Unsupported'; IsSuccessful = $true; IsComplete = $false }; Expected = 'Unsupported'; Complete = $false; Status = 'CompletedWithWarnings' }
        @{ Case = 'failed releases'; Stage = 'Releases'; Evidence = @{ Status = 'Failed'; IsSuccessful = $false }; Expected = 'Failed'; Complete = $false; Status = 'ReleaseRestoreFailed' }
        @{ Case = 'pending certificate'; Stage = 'Pages'; Evidence = @{ Status = 'Restored'; IsSuccessful = $true; IsComplete = $true; Configured = $true; HttpsEnforcementStatus = 'PendingCertificate' }; Expected = 'Pending'; Complete = $false; Status = 'CompletedWithWarnings' }
        @{ Case = 'unknown protection'; Stage = 'Protection'; Evidence = @{ Status = 'Unknown' }; Expected = 'Unknown'; Complete = $false; Status = 'CompletedWithWarnings' }
    ) {
        InModuleScope CopyGitHubRepo -Parameters @{ Stage = $Stage; Evidence = $Evidence; Expected = $Expected; Complete = $Complete; Status = $Status } {
            $result = [pscustomobject] @{
                IsVerified = $true
                Verification = [pscustomobject] @{ IsSuccessful = $true }
                Plan = [pscustomobject] @{ ContentMode = 'Snapshot'; Mode = 'NewDestination'; RestorePages = $true; IncludeReleases = $true; SkipSettings = $false }
                Releases = [pscustomobject] @{ IsSuccessful = $true }
                Settings = [pscustomobject] @{ IsSuccessful = $true; Skipped = @() }
                Pages = [pscustomobject] @{ Status = 'Restored'; IsSuccessful = $true; IsComplete = $true; Configured = $true }
                Protection = [pscustomobject] @{ Status = 'NotApplicable'; IsSuccessful = $true; IsComplete = $true }
                WorkflowActivation = [pscustomobject] @{ Status = 'NotRequired'; IsSuccessful = $true; IsComplete = $true }
            }
            $result.$Stage = [pscustomobject] $Evidence
            $outcome = Get-CgrMigrationOutcome -Result $result
            ($outcome.Stages | Where-Object Name -eq $Stage).Status | Should -Be $Expected
            $outcome.IsComplete | Should -Be $Complete
            $outcome.Status | Should -Be $Status
        }
    }

    It 'keeps intentional skips distinct from failure and reports external readiness as unverified' {
        InModuleScope CopyGitHubRepo {
            $result = [pscustomobject] @{
                IsVerified = $true
                ArchivedOriginalIdentityPreserved = $true; ReplacementHasDistinctIdentity = $true
                Verification = [pscustomobject] @{ IsSuccessful = $true }
                Plan = [pscustomobject] @{ ContentMode = 'FullHistory'; Mode = 'SameNameReplacement'; SkipSettings = $true; RestorePages = $true }
                Pages = [pscustomobject] @{ Status = 'Restored'; IsSuccessful = $true; IsComplete = $true; Configured = $true; ExternalReadiness = @{ Dns = 'ExternalNotQueried' } }
            }
            $outcome = Get-CgrMigrationOutcome -Result $result
            ($outcome.Stages | Where-Object Name -eq 'Settings').Status | Should -Be 'SkippedByRequest'
            ($outcome.Stages | Where-Object Name -eq 'Protection').Status | Should -Be 'SkippedByRequest'
            $outcome.IsComplete | Should -BeTrue
            $outcome.Status | Should -Be 'SameNameFullHistoryVerifiedSettingsSkipped'
            $outcome.ExternalReadiness.Status | Should -Be 'Unverified'
            $outcome.ExternalReadiness.IsReady | Should -BeNullOrEmpty
        }
    }

    It 'requires independently confirmed replacement identities' {
        InModuleScope CopyGitHubRepo {
            $result = [pscustomobject] @{
                IsVerified = $true; ArchivedOriginalIdentityPreserved = $true; ReplacementHasDistinctIdentity = $false
                Verification = [pscustomobject] @{ IsSuccessful = $true }
                Plan = [pscustomobject] @{ ContentMode = 'Snapshot'; Mode = 'SameNameReplacement'; SkipSettings = $true }
            }
            $outcome = Get-CgrMigrationOutcome -Result $result
            ($outcome.Stages | Where-Object Name -eq 'ReplacementIdentity').Status | Should -Be 'Failed'
            $outcome.IsComplete | Should -BeFalse
            $outcome.Status | Should -Be 'ReplacementIdentityUnverified'
        }
    }

    It 'preserves content evidence when release verification fails' {
        InModuleScope CopyGitHubRepo {
            $result = [pscustomobject] @{
                IsVerified = $false
                Verification = [pscustomobject] @{ GitContentSuccessful = $true; IsSuccessful = $false }
                Plan = [pscustomobject] @{ ContentMode = 'Snapshot'; IncludeReleases = $true; SkipSettings = $true }
                Releases = [pscustomobject] @{ IsSuccessful = $false }
            }
            $outcome = Get-CgrMigrationOutcome -Result $result
            ($outcome.Stages | Where-Object Name -eq 'Content').Status | Should -Be 'Verified'
            $outcome.Status | Should -Be 'ReleaseRestoreFailed'
            $result.IsVerified | Should -BeFalse
        }
    }

    It 'requires independent release verification after a successful restore' {
        InModuleScope CopyGitHubRepo {
            $result = [pscustomobject] @{
                IsVerified = $false
                Verification = [pscustomobject] @{ GitContentSuccessful = $true; IsSuccessful = $false; ReleasesVerified = $false }
                Plan = [pscustomobject] @{ ContentMode = 'Snapshot'; IncludeReleases = $true; SkipSettings = $true }
                Releases = [pscustomobject] @{ Status = 'Restored'; IsSuccessful = $true }
            }
            $outcome = Get-CgrMigrationOutcome -Result $result
            ($outcome.Stages | Where-Object Name -eq 'Content').Status | Should -Be 'Verified'
            ($outcome.Stages | Where-Object Name -eq 'Releases').Status | Should -Be 'Failed'
            $outcome.Status | Should -Be 'ReleaseRestoreFailed'
            $outcome.IsComplete | Should -BeFalse
        }
    }

    It 'never shows an unqualified wizard completion when requested Pages failed' {
        InModuleScope CopyGitHubRepo {
            $script:outcomeMessages = [System.Collections.Generic.List[string]]::new()
            Mock Write-CgrWizardMessage { if ($Message) { $script:outcomeMessages.Add([string] $Message) } }
            $result = [pscustomobject] @{
                Status = 'PagesRestoreFailed'; SourceRepository = 'owner/source'; DestinationRepository = 'owner/destination'
                SourceVisibility = 'private'; DestinationVisibility = 'private'; DestinationHtmlUrl = 'https://example.invalid'
                DestinationBranch = 'main'; SnapshotCommitSha = 'abc'; CompletedSteps = @()
                IsVerified = $true; SettingsRestored = $true; ProtectionRestored = $false
                Plan = [pscustomobject] @{ ContentMode = 'Snapshot'; RestorePages = $true; SkipSettings = $false }
                Verification = [pscustomobject] @{ IsSuccessful = $true; Checks = @() }
                Settings = [pscustomobject] @{ IsSuccessful = $true; Restored = @(); Skipped = @(); Unsupported = @() }
                Protection = [pscustomobject] @{ Status = 'NotApplicable'; IsSuccessful = $true; IsComplete = $true; Restored = @(); Skipped = @() }
                Pages = [pscustomobject] @{ Status = 'Failed'; IsSuccessful = $false; IsComplete = $false }
            }
            $result | Add-Member -NotePropertyName Outcome -NotePropertyValue (Get-CgrMigrationOutcome -Result $result)
            $result.Status = $result.Outcome.Status
            Write-CgrWizardCompletionSummary -Result $result
            ($script:outcomeMessages -join "`n") | Should -Not -Match 'Repository copy complete$'
            ($script:outcomeMessages -join "`n") | Should -Match 'Repository copy requires attention'
            $json = Format-CgrMigrationExecutionResult -Result $result -Format Json | ConvertFrom-Json
            $json.Outcome.Status | Should -Be 'PagesRestoreFailed'
            $markdown = Format-CgrMigrationExecutionResult -Result $result -Format Markdown
            $markdown | Should -Match '\| Pages \| Failed \|'
        }
    }

    It 'keeps missing workflow evidence unknown when the plan requires workflow handling' {
        InModuleScope CopyGitHubRepo {
            $result = [pscustomobject] @{
                Verification = [pscustomobject] @{ IsSuccessful = $true }
                Plan = [pscustomobject] @{
                    ContentMode = 'Snapshot'
                    Mode = 'NewDestination'
                    SkipSettings = $true
                    WorkflowActivation = [pscustomobject] @{
                        HasWorkflows = $true
                        PagesRequiresActions = $false
                        AllowWorkflowActivation = $false
                        OriginalActionsEnabled = $true
                    }
                }
            }
            $outcome = Get-CgrMigrationOutcome -Result $result
            ($outcome.Stages | Where-Object Name -eq 'WorkflowActivation').Status | Should -Be 'Unknown'
            $outcome.IsComplete | Should -BeFalse
        }
    }

    It 'keeps workflow activation not requested when the plan proves no workflow handling is needed' {
        InModuleScope CopyGitHubRepo {
            $result = [pscustomobject] @{
                Verification = [pscustomobject] @{ IsSuccessful = $true }
                Plan = [pscustomobject] @{
                    ContentMode = 'Snapshot'
                    Mode = 'NewDestination'
                    SkipSettings = $true
                    WorkflowActivation = [pscustomobject] @{
                        HasWorkflows = $false
                        PagesRequiresActions = $false
                        AllowWorkflowActivation = $false
                        OriginalActionsEnabled = $true
                    }
                }
            }
            $outcome = Get-CgrMigrationOutcome -Result $result
            ($outcome.Stages | Where-Object Name -eq 'WorkflowActivation').Status | Should -Be 'NotRequested'
        }
    }

    It 'does not verify an unexpected reported stage status' {
        InModuleScope CopyGitHubRepo {
            $result = [pscustomobject] @{
                Verification = [pscustomobject] @{ IsSuccessful = $true }
                Plan = [pscustomobject] @{ ContentMode = 'Snapshot'; Mode = 'NewDestination'; SkipSettings = $false }
                Settings = [pscustomobject] @{ Status = 'UnexpectedStageState'; IsSuccessful = $true; Skipped = @() }
            }
            $outcome = Get-CgrMigrationOutcome -Result $result
            ($outcome.Stages | Where-Object Name -eq 'Settings').Status | Should -Be 'Unknown'
            $outcome.IsComplete | Should -BeFalse
        }
    }
}
