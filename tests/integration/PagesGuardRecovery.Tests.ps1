BeforeAll {
    $repositoryRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repositoryRoot 'src/CopyGitHubRepo/CopyGitHubRepo.psd1') -Force
}

Describe 'Pages guard failure across migration modes' {
    It 'stops publication and records the created identity when permission evidence is missing' {
        InModuleScope CopyGitHubRepo {
            $source = [pscustomobject] @{ FullName = 'acme/source'; Id = 1L; NodeId = 'R_source' }
            $existing = [pscustomobject] @{ FullName = 'acme/destination'; Id = 2L; NodeId = 'R_existing' }
            Mock Assert-CgrApprovedSourceState {}
            Mock Assert-CgrApprovedDestinationState {}
            Mock Assert-CgrLocalResourcePreflight {}
            Mock Assert-CgrSameNameReplacementConfirmation {}
            Mock Assert-CgrExistingDestinationReplacementConfirmation {}
            Mock Test-CgrGitHubRepositoryExistence { $false }
            Mock Rename-CgrGitHubRepository {
                [pscustomobject] @{ FullName = $ArchiveRepository; Id = $SourceRepository.Id; NodeId = $SourceRepository.NodeId; HtmlUrl = 'https://github.com/acme/archive' }
            }
            Mock Get-CgrRepository {
                if ($script:created) {
                    return [pscustomobject] @{ FullName = $script:destinationName; Id = 20L; NodeId = 'R_created' }
                }
                return $existing
            }
            Mock Get-CgrGitHubApi {
                if ($Path -eq 'users/acme') { return [pscustomobject] @{ type = 'Organization' } }
                return [pscustomobject] @{}
            }
            Mock Invoke-CgrGitHubApiMutation {
                if ($Method -eq 'POST') {
                    $script:created = $true
                    return [pscustomobject] @{ id = 20L; node_id = 'R_created'; full_name = $script:destinationName }
                }
            }
            Mock Copy-CgrRepositorySnapshot { throw 'Publication must not start.' }
            Mock Copy-CgrRepositoryFullHistory { throw 'Publication must not start.' }
            Mock Invoke-CgrNewDestinationSnapshot { throw 'Publication must not start.' }
            Mock Invoke-CgrNewDestinationFullHistory { throw 'Publication must not start.' }
            Mock Get-CgrSnapshotReleasePreservationEvidence { $null }

            try {
                foreach ($mode in @('NewDestination', 'SameNameReplacement', 'ExistingDestinationReplacement')) {
                    foreach ($contentMode in @('Snapshot', 'FullHistory')) {
                        $script:created = $false
                        $script:destinationName = if ($mode -eq 'SameNameReplacement') { 'acme/source' } else { 'acme/destination' }
                        $plan = [pscustomobject] @{
                            Mode = $mode
                            ContentMode = $contentMode
                            SourceRepository = 'acme/source'
                            DestinationRepository = $script:destinationName
                            ArchiveRepository = 'acme/archive'
                            SourceVisibility = 'private'
                            DestinationVisibility = 'private'
                            SourceDefaultBranch = 'main'
                            RestorePages = $true
                            SourceState = [pscustomobject] @{ RepositoryId = 1L; Refs = @(); ReachableCommitCount = 1 }
                            DestinationState = [pscustomobject] @{ RepositoryId = 2L; RepositoryNodeId = 'R_existing' }
                        }
                        $base = Join-Path $TestDrive "$mode-$contentMode"
                        $caught = $null
                        try {
                            Invoke-CgrApprovedMigrationPlan -Plan $plan -SourceRepository $source -ReportPath $base -WarningAction SilentlyContinue
                        }
                        catch { $caught = $_ }

                        $caught.Exception.Message.Contains('Boolean enabled=false') | Should -BeTrue
                        $report = Get-Content -LiteralPath "$base.recovery.json" -Raw | ConvertFrom-Json
                        $report.RecoveryIntent.Events[-1].Stage | Should -Be 'DisablePagesActions'
                        $report.RecoveryIntent.Events[-1].Outcome | Should -Be 'ResponseReceived'
                        $created = @($report.RecoveryIntent.Events | Where-Object { $_.Stage -eq 'CreateRepository' -and $_.Outcome -eq 'ResponseReceived' })[-1]
                        $created.RepositoryId | Should -Be 20
                    }
                }
                Should -Invoke Copy-CgrRepositorySnapshot -Times 0 -Exactly
                Should -Invoke Copy-CgrRepositoryFullHistory -Times 0 -Exactly
                Should -Invoke Invoke-CgrNewDestinationSnapshot -Times 0 -Exactly
                Should -Invoke Invoke-CgrNewDestinationFullHistory -Times 0 -Exactly
            }
            finally {
                Remove-Variable -Name created, destinationName -Scope Script -ErrorAction SilentlyContinue
            }
        }
    }
}
