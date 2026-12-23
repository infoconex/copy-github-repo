BeforeAll {
    $repositoryRoot = Split-Path -Parent $PSScriptRoot
    $modulePath = Join-Path $repositoryRoot 'src/CopyGitHubRepo/CopyGitHubRepo.psd1'
    Import-Module $modulePath -Force
}

Describe 'GitHub Pages workflow activation guard' {
    It 'disables and verifies Actions on a fresh destination before repository creation returns when Pages restoration is reviewed' {
        InModuleScope CopyGitHubRepo {
            $script:CgrPagesWorkflowActivationGuardRequested = $true
            $script:activationEvents = [System.Collections.Generic.List[string]]::new()
            Mock Send-CgrActivityEvent {}
            Mock Get-CgrGitHubApi {
                if ($Path -eq 'users/acme') { return [pscustomobject] @{ type = 'Organization' } }
                $script:activationEvents.Add('VerifyGuard')
                [pscustomobject] @{ enabled = $false }
            }
            Mock Get-CgrRepository {
                [pscustomobject] @{ Id = 20L; NodeId = 'R_destination'; FullName = 'acme/destination' }
            }
            Mock Invoke-CgrGitHubApiMutation {
                if ($Method -eq 'POST') {
                    $script:activationEvents.Add('CreateRepository')
                    return [pscustomobject] @{ id = 20L; node_id = 'R_destination'; full_name = 'acme/destination' }
                }
                $script:activationEvents.Add('GuardActions')
            }

            $result = New-CgrGitHubRepository -Repository 'acme/destination' -Visibility public

            $result.FullName | Should -Be 'acme/destination'
            ($script:activationEvents -join ',') | Should -Be 'CreateRepository,GuardActions,VerifyGuard'
            Should -Invoke Invoke-CgrGitHubApiMutation -Times 1 -ParameterFilter {
                $Method -eq 'PUT' -and $Path -eq '/repos/acme/destination/actions/permissions' -and $Body.enabled -eq $false
            }
            Remove-Variable -Name CgrPagesWorkflowActivationGuardRequested -Scope Script -ErrorAction SilentlyContinue
        }
    }

    It 'fails closed before publication when the activation guard cannot be verified' {
        InModuleScope CopyGitHubRepo {
            $script:CgrPagesWorkflowActivationGuardRequested = $true
            Mock Send-CgrActivityEvent {}
            Mock Get-CgrGitHubApi {
                if ($Path -eq 'users/acme') { return [pscustomobject] @{ type = 'Organization' } }
                [pscustomobject] @{ enabled = $true }
            }
            Mock Get-CgrRepository { [pscustomobject] @{ Id = 20L; NodeId = 'R_destination'; FullName = 'acme/destination' } }
            Mock Invoke-CgrGitHubApiMutation {
                if ($Method -eq 'POST') { return [pscustomobject] @{ id = 20L; node_id = 'R_destination'; full_name = 'acme/destination' } }
            }

            { New-CgrGitHubRepository -Repository 'acme/destination' -Visibility public } |
                Should -Throw -ErrorId 'PagesWorkflowActivationGuardVerificationFailed,New-CgrGitHubRepository'

            Remove-Variable -Name CgrPagesWorkflowActivationGuardRequested -Scope Script -ErrorAction SilentlyContinue
        }
    }

    It 'requires an explicit Boolean false to verify the disabled guard' {
        InModuleScope CopyGitHubRepo {
            $script:CgrPagesWorkflowActivationGuardRequested = $true
            Mock Send-CgrActivityEvent {}
            Mock Get-CgrGitHubApi {
                if ($Path -eq 'users/acme') { return [pscustomobject] @{ type = 'Organization' } }
                return $script:permissionReadback
            }
            Mock Get-CgrRepository { [pscustomobject] @{ Id = 20L; NodeId = 'R_destination'; FullName = 'acme/destination' } }
            Mock Invoke-CgrGitHubApiMutation {
                if ($Method -eq 'POST') { return [pscustomobject] @{ id = 20L; node_id = 'R_destination'; full_name = 'acme/destination' } }
            }

            try {
                $cases = @(
                    [pscustomobject] @{}
                    [pscustomobject] @{ enabled = $null }
                    [pscustomobject] @{ enabled = 'false' }
                    [pscustomobject] @{ enabled = 0 }
                    [pscustomobject] @{ enabled = $true }
                    [pscustomobject] @{ enabled = @($false) }
                )
                foreach ($readback in $cases) {
                    $script:permissionReadback = $readback
                    { New-CgrGitHubRepository -Repository 'acme/destination' -Visibility public } |
                        Should -Throw -ErrorId 'PagesWorkflowActivationGuardVerificationFailed,New-CgrGitHubRepository'
                }
            }
            finally {
                Remove-Variable -Name CgrPagesWorkflowActivationGuardRequested -Scope Script -ErrorAction SilentlyContinue
                Remove-Variable -Name permissionReadback -Scope Script -ErrorAction SilentlyContinue
            }
        }
    }

    It 'requires an explicit Boolean true to verify guard release' {
        InModuleScope CopyGitHubRepo {
            Mock Invoke-CgrGitHubApiMutation {}
            Mock Get-CgrGitHubApi { $script:permissionReadback }
            $destination = [pscustomobject] @{ FullName = 'acme/destination' }
            try {
                $cases = @(
                    [pscustomobject] @{}
                    [pscustomobject] @{ enabled = $null }
                    [pscustomobject] @{ enabled = 'true' }
                    [pscustomobject] @{ enabled = 1 }
                    [pscustomobject] @{ enabled = $false }
                    [pscustomobject] @{ enabled = @($true) }
                )
                foreach ($readback in $cases) {
                    $script:permissionReadback = $readback
                    { Enable-CgrPagesWorkflowActivationAfterRestore -DestinationRepository $destination } |
                        Should -Throw -ErrorId 'PagesWorkflowActivationGuardReleaseFailed'
                }
                $script:permissionReadback = [pscustomobject] @{ enabled = $true }
                { Enable-CgrPagesWorkflowActivationAfterRestore -DestinationRepository $destination } | Should -Not -Throw
            }
            finally {
                Remove-Variable -Name permissionReadback -Scope Script -ErrorAction SilentlyContinue
            }
        }
    }

    It 'does not alter Actions when Pages restoration was not requested' {
        InModuleScope CopyGitHubRepo {
            Remove-Variable -Name CgrPagesWorkflowActivationGuardRequested -Scope Script -ErrorAction SilentlyContinue
            Mock Send-CgrActivityEvent {}
            Mock Get-CgrGitHubApi {
                if ($Path -eq 'users/acme') { return [pscustomobject] @{ type = 'Organization' } }
                throw 'must not read Actions permissions'
            }
            Mock Get-CgrRepository { [pscustomobject] @{ Id = 20L; NodeId = 'R_destination'; FullName = 'acme/destination' } }
            Mock Invoke-CgrGitHubApiMutation {
                if ($Method -eq 'POST') { return [pscustomobject] @{ id = 20L; node_id = 'R_destination'; full_name = 'acme/destination' } }
                throw 'must not change Actions'
            }

            New-CgrGitHubRepository -Repository 'acme/destination' -Visibility public | Out-Null

            Should -Invoke Invoke-CgrGitHubApiMutation -Times 1 -Exactly -ParameterFilter { $Method -eq 'POST' }
            Should -Invoke Invoke-CgrGitHubApiMutation -Times 0 -ParameterFilter { $Method -eq 'PUT' }
            Should -Invoke Get-CgrGitHubApi -Times 0 -ParameterFilter { $Path -like '*actions/permissions' }
        }
    }

    It 'carries the reviewed guard across every migration dispatch path and restores prior execution context afterward' {
        InModuleScope CopyGitHubRepo {
            $source = [pscustomobject] @{ FullName = 'acme/source' }
            $sourceState = [pscustomobject] @{ RepositoryId = 1 }
            $script:observedPagesGuard = [System.Collections.Generic.List[string]]::new()

            Mock Assert-CgrApprovedSourceState {}
            Mock Assert-CgrLocalResourcePreflight {}
            Mock Assert-CgrSameNameReplacementConfirmation {}
            Mock Assert-CgrExistingDestinationReplacementConfirmation {}
            Mock Get-CgrRepository { [pscustomobject] @{ FullName = 'acme/destination'; Id = 2L; NodeId = 'DEST' } }
            Mock New-CgrGitHubRepository {
                $value = Get-Variable -Name CgrPagesWorkflowActivationGuardRequested -Scope Script -ErrorAction SilentlyContinue
                $script:observedPagesGuard.Add("New:$([bool] $value.Value)")
                [pscustomobject] @{ FullName = 'acme/destination' }
            }
            Mock Invoke-CgrNewDestinationSnapshot { [pscustomobject] @{ Status = 'Snapshot' } }
            Mock Invoke-CgrNewDestinationFullHistory { [pscustomobject] @{ Status = 'FullHistory' } }
            Mock Invoke-CgrSameNameSnapshotReplacement {
                $value = Get-Variable -Name CgrPagesWorkflowActivationGuardRequested -Scope Script -ErrorAction SilentlyContinue
                $script:observedPagesGuard.Add("SameSnapshot:$([bool] $value.Value)")
                [pscustomobject] @{ Status = 'SameSnapshot' }
            }
            Mock Invoke-CgrSameNameFullHistoryReplacement {
                $value = Get-Variable -Name CgrPagesWorkflowActivationGuardRequested -Scope Script -ErrorAction SilentlyContinue
                $script:observedPagesGuard.Add("SameFullHistory:$([bool] $value.Value)")
                [pscustomobject] @{ Status = 'SameFullHistory' }
            }
            Mock Invoke-CgrExistingDestinationReplacement {
                $value = Get-Variable -Name CgrPagesWorkflowActivationGuardRequested -Scope Script -ErrorAction SilentlyContinue
                $script:observedPagesGuard.Add("Existing:$([bool] $value.Value)")
                [pscustomobject] @{ Status = 'Existing' }
            }

            foreach ($case in @(
                    @{ Mode = 'NewDestination'; ContentMode = 'Snapshot' },
                    @{ Mode = 'NewDestination'; ContentMode = 'FullHistory' },
                    @{ Mode = 'SameNameReplacement'; ContentMode = 'Snapshot' },
                    @{ Mode = 'SameNameReplacement'; ContentMode = 'FullHistory' },
                    @{ Mode = 'ExistingDestinationReplacement'; ContentMode = 'Snapshot' },
                    @{ Mode = 'ExistingDestinationReplacement'; ContentMode = 'FullHistory' }
                )) {
                $plan = [pscustomobject] @{
                    SourceState = $sourceState
                    ArchiveRepository = 'acme/destination-archive'
                    DestinationState = [pscustomobject] @{ Repository = 'acme/destination'; RepositoryId = 2L; RepositoryNodeId = 'DEST'; ArchiveRepository = 'acme/destination-archive' }
                    SourceRepository = 'acme/source'
                    DestinationRepository = 'acme/destination'
                    DestinationVisibility = 'public'
                    Mode = $case.Mode
                    ContentMode = $case.ContentMode
                    RestorePages = $true
                }
                Invoke-CgrApprovedMigrationPlan -Plan $plan -SourceRepository $source -SameNameConfirmation 'approved' -ExistingDestinationConfirmation 'approved' | Out-Null
            }

            ($script:observedPagesGuard -join ',') | Should -Be 'New:True,New:True,SameSnapshot:True,SameFullHistory:True,Existing:True,Existing:True'
            Get-Variable -Name CgrPagesWorkflowActivationGuardRequested -Scope Script -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        }
    }
}
