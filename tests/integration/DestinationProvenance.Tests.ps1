BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $root 'src/CopyGitHubRepo/CopyGitHubRepo.psd1') -Force
}

Describe 'Destination provenance boundaries' {
    It 'keeps copied Snapshot state out of recovery readback fields after verification fails' {
        InModuleScope CopyGitHubRepo {
            $plan = [pscustomobject] @{
                WorkflowActivation = [pscustomobject] @{
                    SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = $false
                    OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false
                }
                
                ContentMode = 'Snapshot'; SourceRepository = 'acme/source'; DestinationRepository = 'acme/destination'
                SourceDefaultBranch = 'main'; CommitMessage = 'Snapshot'; SourceVisibility = 'private'; DestinationVisibility = 'private'
                SourceState = [pscustomobject] @{ CommitSha = 'approved-commit'; TreeSha = 'approved-tree'; RepositoryId = 1L }
            }
            $source = [pscustomobject] @{ FullName = 'acme/source'; Id = 1L }
            $destination = [pscustomobject] @{ FullName = 'acme/destination'; Id = 2L; HtmlUrl = 'https://github.com/acme/destination' }
            $script:provenanceDestination = $destination
            Mock Copy-CgrRepositorySnapshot {
                [pscustomobject] @{ CommitSha = 'generated-commit'; TreeSha = 'approved-tree'; SourceCommitSha = 'approved-commit'; Verified = $true }
            }
            Mock Get-CgrRepository { $script:provenanceDestination }
            Mock Invoke-CgrRepositorySnapshotVerification { throw 'destination readback interrupted' }
            $path = Join-Path $TestDrive 'new-snapshot'
            { Invoke-CgrNewDestinationSnapshot -Plan $plan -SourceRepository $source -DestinationRepository $destination -ReportPath $path -WarningAction SilentlyContinue } |
                Should -Throw -ExpectedMessage '*destination readback interrupted*'

            $report = Get-Content -LiteralPath "$path.recovery.json" -Raw | ConvertFrom-Json
            $report.Provenance.DestinationTreeSha | Should -BeNullOrEmpty
            $report.Provenance.DestinationEvidence.ExpectedDestinationTreeSha | Should -Be 'approved-tree'
            $report.Provenance.DestinationEvidence.ExpectedDestinationCommitSha | Should -Be 'generated-commit'
            $report.Provenance.DestinationEvidence.ObservationStatus | Should -Be 'Unavailable'
        }
    }

    It 'retains the observed mismatch in same-name results and recovery reports' {
        InModuleScope CopyGitHubRepo {
            $source = [pscustomobject] @{ FullName = 'acme/source'; Id = 1L; NodeId = 'R_source' }
            $archive = [pscustomobject] @{ FullName = 'acme/archive'; Id = 1L; NodeId = 'R_source'; HtmlUrl = 'https://github.com/acme/archive' }
            $destination = [pscustomobject] @{ FullName = 'acme/source'; Id = 2L; NodeId = 'R_destination'; HtmlUrl = 'https://github.com/acme/source' }
            $script:provenanceArchive = $archive
            $script:provenanceDestination = $destination
            $plan = [pscustomobject] @{
                WorkflowActivation = [pscustomobject] @{
                    SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = $false
                    OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false
                }
                
                ContentMode = 'Snapshot'; SourceRepository = 'acme/source'; DestinationRepository = 'acme/source'
                ArchiveRepository = 'acme/archive'; SourceDefaultBranch = 'main'; CommitMessage = 'Snapshot'; SourceVisibility = 'private'
                DestinationVisibility = 'private'; SkipSettings = $true
                SourceState = [pscustomobject] @{ CommitSha = 'approved-commit'; TreeSha = 'approved-tree'; RepositoryId = 1L }
            }
            Mock Assert-CgrApprovedSourceState {}
            Mock Rename-CgrGitHubRepository { $script:provenanceArchive }
            Mock New-CgrGitHubRepository { $script:provenanceDestination }
            Mock Assert-CgrReplacementRepositoryIdentity {
                [pscustomobject] @{ SourceRepositoryId = 1L; ArchiveRepositoryId = 1L; ReplacementRepositoryId = 2L }
            }
            Mock Copy-CgrRepositorySnapshot {
                [pscustomobject] @{ CommitSha = 'generated-commit'; TreeSha = 'approved-tree'; SourceCommitSha = 'approved-commit'; Verified = $true }
            }
            Mock Get-CgrRepository { $script:provenanceDestination }
            Mock Invoke-CgrRepositorySnapshotVerification {
                [pscustomobject] @{ IsSuccessful = $false; DestinationTree = 'observed-tree'; DestinationCommit = 'observed-commit' }
            }
            Mock Get-CgrSnapshotReleasePreservationEvidence { $null }
            Mock Write-CgrMigrationExecutionReport { throw 'completion report unavailable' }
            $path = Join-Path $TestDrive 'same-name'
            { Invoke-CgrSameNameSnapshotReplacement -Plan $plan -SourceRepository $source -ReportPath $path -WarningAction SilentlyContinue } |
                Should -Throw -ExpectedMessage '*completion report unavailable*'

            $report = Get-Content -LiteralPath "$path.recovery.json" -Raw | ConvertFrom-Json
            $report.Provenance.DestinationTreeSha | Should -Be 'observed-tree'
            $report.Provenance.DestinationEvidence.ExpectedDestinationTreeSha | Should -Be 'approved-tree'
            $report.Provenance.DestinationEvidence.ObservedDestinationCommitSha | Should -Be 'observed-commit'
            $report.Provenance.DestinationEvidence.ObservationStatus | Should -Be 'Mismatch'
        }
    }

    It 'keeps FullHistory ref and branch-tree observations separate from approved values' {
        InModuleScope CopyGitHubRepo {
            $sourceState = [pscustomobject] @{
                DefaultBranch = 'main'
                Refs = @('refs/heads/main approved-commit', 'refs/tags/v1 approved-tag')
                BranchTrees = @('refs/heads/main approved-tree')
            }
            $verification = [pscustomobject] @{
                IsSuccessful = $false
                DestinationRefs = @('refs/heads/main observed-commit', 'refs/tags/v1 observed-tag')
                DestinationBranchTrees = @('refs/heads/main observed-tree')
            }
            $evidence = Get-CgrDestinationProvenance -ContentMode FullHistory -SourceState $sourceState -Verification $verification
            $evidence.ExpectedDestinationCommitSha | Should -Be 'approved-commit'
            $evidence.ObservedDestinationCommitSha | Should -Be 'observed-commit'
            $evidence.ExpectedDestinationTreeSha | Should -Be 'approved-tree'
            $evidence.ObservedDestinationTreeSha | Should -Be 'observed-tree'
            $evidence.ExpectedRefs.Count | Should -Be 2
            $evidence.ObservedRefs.Count | Should -Be 2
            $evidence.ObservationStatus | Should -Be 'Mismatch'
            $evidence.VerificationSuccessful | Should -BeFalse

            $missing = Get-CgrDestinationProvenance -ContentMode FullHistory -SourceState $sourceState
            $missing.ObservedDestinationTreeSha | Should -BeNullOrEmpty
            $missing.ObservedRefs | Should -BeNullOrEmpty
            $missing.ObservationStatus | Should -Be 'Unavailable'
            $incomplete = Get-CgrDestinationProvenance -ContentMode Snapshot -SourceState ([pscustomobject] @{}) -SnapshotCopyResult ([pscustomobject] @{ TreeSha = 'copied-tree'; CommitSha = 'generated' })
            $incomplete.ExpectedDestinationTreeSha | Should -BeNullOrEmpty
            $incomplete.ObservationStatus | Should -Be 'Unavailable'
        }
    }

    It 'uses checkpoint HEAD readback and preserves mismatches in Markdown and JSON' {
        InModuleScope CopyGitHubRepo {
            $state = [pscustomobject] @{ CommitSha = 'source-commit'; TreeSha = 'approved-tree' }
            $copy = [pscustomobject] @{ CommitSha = 'generated-head'; TreeSha = 'approved-tree' }
            $verification = [pscustomobject] @{ IsSuccessful = $false; DestinationHeadCommitSha = 'generated-head'; DestinationHeadTreeSha = 'observed-tree' }
            $evidence = Get-CgrDestinationProvenance -ContentMode Snapshot -SourceState $state -SnapshotCopyResult $copy -Verification $verification
            $evidence.ObservationStatus | Should -Be 'Mismatch'
            $evidence.ObservedDestinationTreeSha | Should -Be 'observed-tree'
            $result = [pscustomobject] @{
                Status = 'SnapshotVerificationFailed'; SourceRepository = 'acme/source'; DestinationRepository = 'acme/destination'
                SourceVisibility = 'private'; DestinationVisibility = 'private'; DestinationHtmlUrl = ''
                DestinationBranch = 'main'; SnapshotCommitSha = 'generated-head'; IsVerified = $false
                SettingsRestored = $false; ProtectionRestored = $false; CompletedSteps = @(); Verification = $null
                Settings = $null; Protection = $null
                Provenance = [pscustomobject] @{ ContentMode = 'Snapshot'; DestinationTreeSha = 'observed-tree'; DestinationEvidence = $evidence }
            }
            $markdown = Format-CgrMigrationExecutionResult -Result $result -Format Markdown
            $markdown | Should -Match 'approved-tree'
            $markdown | Should -Match 'observed-tree'
            $markdown | Should -Match 'Mismatch'
            $json = Format-CgrMigrationExecutionResult -Result $result -Format Json | ConvertFrom-Json
            $json.Provenance.DestinationEvidence.ObservedDestinationTreeSha | Should -Be 'observed-tree'
        }
    }
}
