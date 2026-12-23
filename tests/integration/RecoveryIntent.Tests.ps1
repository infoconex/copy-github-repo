BeforeAll {
    $repositoryRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repositoryRoot 'src/CopyGitHubRepo/CopyGitHubRepo.psd1') -Force
}

Describe 'Recovery intent at the first mutation boundary' {
    It 'records recovery when creation may have succeeded but its response was lost' {
        InModuleScope CopyGitHubRepo {
            $plan = [pscustomobject] @{
                WorkflowActivation = [pscustomobject] @{ SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = $false; OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false }
                Mode = 'NewDestination'; ContentMode = 'Snapshot'
                SourceRepository = 'acme/source'; DestinationRepository = 'acme/destination'
                DestinationVisibility = 'private'; SourceState = [pscustomobject] @{ RepositoryId = 1L }
            }
            $source = [pscustomobject] @{ FullName = 'acme/source'; Id = 1L }
            Mock Assert-CgrApprovedSourceState {}
            Mock Assert-CgrLocalResourcePreflight {}
            Mock New-CgrGitHubRepository { throw 'create response lost' }
            Mock Write-CgrMigrationRecoveryReport { 'recovery.json' }
            $caught = $null
            try { Invoke-CgrApprovedMigrationPlan -Plan $plan -SourceRepository $source -ReportPath (Join-Path $TestDrive 'report') -WarningAction SilentlyContinue }
            catch { $caught = $_ }

            ($null -ne $caught) | Should -BeTrue
            $caught.Exception.Message.Contains('create response lost') | Should -BeTrue
            Should -Invoke Write-CgrMigrationRecoveryReport -Times 1 -Exactly
        }
    }
}

Describe 'Recovery intent and repository creation boundaries' {
    BeforeEach {
        InModuleScope CopyGitHubRepo {
            $script:intentPlan = [pscustomobject] @{
                WorkflowActivation = [pscustomobject] @{ SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = $false; OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false }
                Mode = 'NewDestination'; ContentMode = 'Snapshot'
                SourceRepository = 'acme/source'; DestinationRepository = 'acme/destination'
                ArchiveRepository = 'acme/archive'; DestinationVisibility = 'private'
                SourceVisibility = 'private'; SourceDefaultBranch = 'main'
                SourceState = [pscustomobject] @{ RepositoryId = 1L }
            }
            $script:intentSource = [pscustomobject] @{ FullName = 'acme/source'; Id = 1L; NodeId = 'R_source' }
            Mock Assert-CgrApprovedSourceState {}
            Mock Assert-CgrLocalResourcePreflight {}
            Mock Get-CgrGitHubApi {
                if ($Path -eq 'users/acme') { return [pscustomobject] @{ type = 'Organization' } }
                throw 'Unexpected API read.'
            }
        }
    }

    It 'prevents any creation when mandatory intent cannot be persisted' {
        InModuleScope CopyGitHubRepo {
            Mock Write-CgrRecoveryIntent { throw 'Intent storage unavailable.' }
            Mock New-CgrGitHubRepository { throw 'Creation must not be attempted.' }
            $caught = $null
            try { Invoke-CgrApprovedMigrationPlan -Plan $script:intentPlan -SourceRepository $script:intentSource -ReportPath (Join-Path $TestDrive 'unavailable') }
            catch { $caught = $_ }

            $caught.Exception.Message.Contains('Intent storage unavailable') | Should -BeTrue
            Should -Invoke New-CgrGitHubRepository -Times 0 -Exactly
        }
    }

    It 'persists an unknown creation outcome before a lost response and does not infer ownership' {
        InModuleScope CopyGitHubRepo {
            $script:reportBase = Join-Path $TestDrive 'lost-response'
            $script:observedAttempt = $false
            Mock Invoke-CgrGitHubApiMutation {
                $files = @(Get-ChildItem -LiteralPath $TestDrive -Filter '*.intent.json' -File)
                $record = Get-Content -LiteralPath $files[0].FullName -Raw | ConvertFrom-Json
                $script:observedAttempt = $record.Events[-1].Stage -eq 'CreateRepository' -and $record.Events[-1].Outcome -eq 'AttemptedUnknown'
                throw 'create response lost'
            }
            $caught = $null
            try { Invoke-CgrApprovedMigrationPlan -Plan $script:intentPlan -SourceRepository $script:intentSource -ReportPath $script:reportBase -WarningAction SilentlyContinue }
            catch { $caught = $_ }

            $script:observedAttempt | Should -BeTrue
            $caught.Exception.Message.Contains('create response lost') | Should -BeTrue
            $report = Get-Content -LiteralPath "$script:reportBase.recovery.json" -Raw | ConvertFrom-Json
            $report.Status | Should -Be 'DestinationCreationOutcomeUnknown'
            $report.Recovery.DestinationWasCreated | Should -BeNullOrEmpty
            $report.DestinationRepositoryId | Should -BeNullOrEmpty
            $report.RecoveryIntent.Events[-1].Outcome | Should -Be 'AttemptedUnknown'
            Test-Path -LiteralPath $report.RecoveryIntent.Path | Should -BeTrue
            Should -Invoke Invoke-CgrGitHubApiMutation -Times 1 -Exactly
        }
    }

    It 'stops before publication when the readback belongs to a different repository' {
        InModuleScope CopyGitHubRepo {
            Mock Invoke-CgrGitHubApiMutation {
                [pscustomobject] @{ id = 20L; node_id = 'R_created'; full_name = 'acme/destination' }
            }
            Mock Get-CgrRepository { [pscustomobject] @{ Id = 30L; NodeId = 'R_other'; FullName = 'acme/destination' } }
            Mock Invoke-CgrNewDestinationSnapshot { throw 'Publication must not start.' }
            $base = Join-Path $TestDrive 'readback-mismatch'
            $caught = $null
            try { Invoke-CgrApprovedMigrationPlan -Plan $script:intentPlan -SourceRepository $script:intentSource -ReportPath $base -WarningAction SilentlyContinue }
            catch { $caught = $_ }

            $caught.Exception.Message.Contains('identity did not match') | Should -BeTrue
            $report = Get-Content -LiteralPath "$base.recovery.json" -Raw | ConvertFrom-Json
            $report.Status | Should -Be 'DestinationIdentityReadbackFailed'
            $report.DestinationRepositoryId | Should -Be 20
            $report.RecoveryIntent.Events[-1].RepositoryId | Should -Be 30
            $report.RecoveryIntent.Events[-1].Outcome | Should -Be 'Observed'
            Should -Invoke Invoke-CgrNewDestinationSnapshot -Times 0 -Exactly
        }
    }

    It 'retains the create identity when the readback fails' {
        InModuleScope CopyGitHubRepo {
            Mock Invoke-CgrGitHubApiMutation {
                [pscustomobject] @{ id = 20L; node_id = 'R_created'; full_name = 'acme/destination' }
            }
            Mock Get-CgrRepository { throw 'identity readback unavailable' }
            Mock Invoke-CgrNewDestinationSnapshot { throw 'Publication must not start.' }
            $base = Join-Path $TestDrive 'readback-unavailable'
            $caught = $null
            try { Invoke-CgrApprovedMigrationPlan -Plan $script:intentPlan -SourceRepository $script:intentSource -ReportPath $base -WarningAction SilentlyContinue }
            catch { $caught = $_ }

            $caught.Exception.Message.Contains('identity readback unavailable') | Should -BeTrue
            $report = Get-Content -LiteralPath "$base.recovery.json" -Raw | ConvertFrom-Json
            $report.Status | Should -Be 'DestinationIdentityReadbackFailed'
            $report.DestinationRepositoryId | Should -Be 20
            $report.RecoveryIntent.Events[-1].Outcome | Should -Be 'ResponseReceived'
            Should -Invoke Invoke-CgrNewDestinationSnapshot -Times 0 -Exactly
        }
    }

    It 'creates personal repositories only for the authenticated owner' {
        InModuleScope CopyGitHubRepo {
            Mock Get-CgrGitHubApi {
                if ($Path -eq 'users/acme') { return [pscustomobject] @{ type = 'User' } }
                if ($Path -eq 'user') { return [pscustomobject] @{ login = 'acme' } }
                throw 'Unexpected API read.'
            }
            Mock Invoke-CgrGitHubApiMutation {
                [pscustomobject] @{ id = 20L; node_id = 'R_created'; full_name = 'acme/destination' }
            }
            Mock Get-CgrRepository { [pscustomobject] @{ Id = 20L; NodeId = 'R_created'; FullName = 'acme/destination'; HtmlUrl = 'https://github.com/acme/destination' } }
            $created = New-CgrGitHubRepository -Repository 'acme/destination' -Visibility private
            $created.Id | Should -Be 20
            Should -Invoke Invoke-CgrGitHubApiMutation -Times 1 -Exactly -ParameterFilter {
                $Method -eq 'POST' -and $Path -eq 'user/repos' -and $Body.name -eq 'destination' -and $Body.private -eq $true
            }
            Mock Get-CgrGitHubApi {
                if ($Path -eq 'users/acme') { return [pscustomobject] @{ type = 'User' } }
                return [pscustomobject] @{ login = 'someone-else' }
            }
            { New-CgrGitHubRepository -Repository 'acme/destination' -Visibility private } | Should -Throw
            Should -Invoke Invoke-CgrGitHubApiMutation -Times 1 -Exactly
        }
    }

    It 'retains the created identity when the workflow pause is interrupted' {
        InModuleScope CopyGitHubRepo {
            $script:intentPlan.WorkflowActivation.HasWorkflows = $true
            $script:intentPlan.WorkflowActivation.AllowWorkflowActivation = $true
            Mock Invoke-CgrGitHubApiMutation {
                if ($Method -eq 'POST') {
                    return [pscustomobject] @{ id = 20L; node_id = 'R_created'; full_name = 'acme/destination' }
                }
                throw [System.OperationCanceledException]::new('permission response cancelled')
            }
            Mock Get-CgrRepository { [pscustomobject] @{ Id = 20L; NodeId = 'R_created'; FullName = 'acme/destination'; HtmlUrl = 'https://github.com/acme/destination' } }
            Mock Get-CgrActionsEnabled { $true }
            Mock Copy-CgrRepositorySnapshot { throw 'Publication must not start.' }
            $base = Join-Path $TestDrive 'permission-cancelled'
            $caught = $null
            try { Invoke-CgrApprovedMigrationPlan -Plan $script:intentPlan -SourceRepository $script:intentSource -ReportPath $base -WarningVariable recoveryWarnings -WarningAction Continue }
            catch { $caught = $_ }

            $caught.Exception.Message.Contains('permission response cancelled') | Should -BeTrue
            if (-not (Test-Path -LiteralPath "$base.recovery.json")) {
                throw "Recovery report missing. $($recoveryWarnings -join ' ')"
            }
            $report = Get-Content -LiteralPath "$base.recovery.json" -Raw | ConvertFrom-Json
            $report.DestinationRepositoryId | Should -Be 20
            $report.Recovery.DestinationWasCreated | Should -BeTrue
            $report.RecoveryIntent.Events[-1].Stage | Should -Be 'PauseWorkflowActions'
            $report.RecoveryIntent.Events[-1].Outcome | Should -Be 'AttemptedUnknown'
            Should -Invoke Copy-CgrRepositorySnapshot -Times 0 -Exactly
        }
    }

    It 'retains a create response in the report when its journal write fails' {
        InModuleScope CopyGitHubRepo {
            $base = Join-Path $TestDrive 'observation-write-failed'
            $intent = Initialize-CgrRecoveryIntent -Plan $script:intentPlan -ReportPath $base
            Set-CgrRecoveryIntentStage -Intent $intent -Stage 'CreateRepository' -Outcome AttemptedUnknown -Repository 'acme/destination'
            Mock Write-CgrRecoveryIntent { throw 'journal write failed' }
            $caught = $null
            try {
                Set-CgrRecoveryIntentStage -Intent $intent -Stage 'CreateRepository' -Outcome ResponseReceived -Repository 'acme/destination' -RepositoryId 20L -RepositoryNodeId 'R_created'
            }
            catch { $caught = $_ }

            $caught.Exception.Message.Contains('journal write failed') | Should -BeTrue
            $durable = Get-Content -LiteralPath $intent.Path -Raw | ConvertFrom-Json
            $durable.Events[-1].Outcome | Should -Be 'AttemptedUnknown'
            $intent.Record.Events[-1].Outcome | Should -Be 'AttemptedUnknown'
            $destination = [pscustomobject] @{ FullName = 'acme/destination'; HtmlUrl = $null }
            $reportPath = Write-CgrMigrationRecoveryReport -Plan $script:intentPlan -DestinationRepository $destination -FailureStage 'CreateDestinationRepository' -ErrorRecord $caught -RecoveryIntent $intent -PreferredReportPath $base
            $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
            $report.DestinationRepositoryId | Should -Be 20
            $report.RecoveryIntent.Events[-1].Outcome | Should -Be 'AttemptedUnknown'
            $report.RecoveryIntent.UnpersistedObservation.Outcome | Should -Be 'ResponseReceived'
        }
    }

    It 'preserves the original failure if recovery reporting also fails' {
        InModuleScope CopyGitHubRepo {
            Mock New-CgrGitHubRepository { throw 'original creation failure' }
            Mock Write-CgrMigrationRecoveryReport { throw 'secondary disk failure' }
            $caught = $null
            try { Invoke-CgrApprovedMigrationPlan -Plan $script:intentPlan -SourceRepository $script:intentSource -ReportPath (Join-Path $TestDrive 'failed-report') -WarningAction SilentlyContinue }
            catch { $caught = $_ }

            $caught.Exception.Message.Contains('original creation failure') | Should -BeTrue
            $caught.Exception.Message.Contains('secondary disk failure') | Should -BeFalse
            Should -Invoke Write-CgrMigrationRecoveryReport -Times 1 -Exactly
        }
    }
}

Describe 'Recovery intent for archive mutations' {
    It 'records an unknown archive outcome when a rename response is lost' {
        InModuleScope CopyGitHubRepo {
            $plan = [pscustomobject] @{
                WorkflowActivation = [pscustomobject] @{ SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = $false; OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false }
                Mode = 'SameNameReplacement'; ContentMode = 'Snapshot'; SourceRepository = 'acme/source'
                DestinationRepository = 'acme/source'; ArchiveRepository = 'acme/archive'
                SourceVisibility = 'private'; DestinationVisibility = 'private'; SourceDefaultBranch = 'main'
                SourceState = [pscustomobject] @{ RepositoryId = 1L }
            }
            $source = [pscustomobject] @{ FullName = 'acme/source'; Id = 1L; NodeId = 'R_source' }
            $base = Join-Path $TestDrive 'archive-lost'
            $intent = Initialize-CgrRecoveryIntent -Plan $plan -ReportPath $base
            Mock Assert-CgrApprovedSourceState {}
            Mock Rename-CgrGitHubRepository { throw 'archive response lost' }
            Mock New-CgrGitHubRepository { throw 'Replacement must not be created.' }
            Mock Get-CgrSnapshotReleasePreservationEvidence { throw 'secondary read failure' }
            $caught = $null
            try { Invoke-CgrSameNameSnapshotReplacement -Plan $plan -SourceRepository $source -ReportPath $base -RecoveryIntent $intent -WarningAction SilentlyContinue }
            catch { $caught = $_ }

            $caught.Exception.Message.Contains('archive response lost') | Should -BeTrue
            $report = Get-Content -LiteralPath "$base.recovery.json" -Raw | ConvertFrom-Json
            $report.Status | Should -Be 'ArchiveOutcomeUnknown'
            $report.Recovery.SourceWasArchived | Should -BeNullOrEmpty
            $report.Recovery.SourceRepositoryMutated | Should -BeNullOrEmpty
            $report.RecoveryIntent.Events[-1].Outcome | Should -Be 'AttemptedUnknown'
            Should -Invoke New-CgrGitHubRepository -Times 0 -Exactly
        }
    }
}

Describe 'Recovery intent across replacement modes' {
    It 'preserves unknown archive outcomes in every replacement mode' {
        InModuleScope CopyGitHubRepo {
            Mock Assert-CgrApprovedSourceState {}
            Mock Assert-CgrApprovedDestinationState {}
            Mock Test-CgrGitHubRepositoryExistence { $false }
            Mock Rename-CgrGitHubRepository { throw 'rename response lost' }
            Mock New-CgrGitHubRepository { throw 'Creation must not be attempted.' }
            Mock Get-CgrSnapshotReleasePreservationEvidence { throw 'Secondary evidence unavailable.' }
            $source = [pscustomobject] @{ FullName = 'acme/source'; Id = 1L; NodeId = 'R_source' }
            $existing = [pscustomobject] @{ FullName = 'acme/destination'; Id = 2L; NodeId = 'R_existing' }
            Mock Get-CgrRepository { $existing }

            $cases = @()
            foreach ($mode in @('SameNameReplacement', 'ExistingDestinationReplacement')) {
                foreach ($contentMode in @('Snapshot', 'FullHistory')) {
                    $cases += @{ Mode = $mode; ContentMode = $contentMode }
                }
            }
            foreach ($case in $cases) {
                $plan = [pscustomobject] @{
                    WorkflowActivation = [pscustomobject] @{ SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = $false; OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false }
                    Mode = $case.Mode; ContentMode = $case.ContentMode; SourceRepository = 'acme/source'
                    DestinationRepository = if ($case.Mode -eq 'SameNameReplacement') { 'acme/source' } else { 'acme/destination' }
                    ArchiveRepository = 'acme/archive'; SourceVisibility = 'private'; DestinationVisibility = 'private'; SourceDefaultBranch = 'main'
                    SourceState = [pscustomobject] @{ RepositoryId = 1L; Refs = @(); ReachableCommitCount = 1 }
                    DestinationState = [pscustomobject] @{ RepositoryId = 2L }
                }
                $base = Join-Path $TestDrive "$($case.Mode)-$($case.ContentMode)"
                $intent = Initialize-CgrRecoveryIntent -Plan $plan -ReportPath $base
                $caught = $null
                try {
                    if ($case.Mode -eq 'ExistingDestinationReplacement') {
                        Invoke-CgrExistingDestinationReplacement -Plan $plan -SourceRepository $source -ExistingDestinationRepository $existing -ReportPath $base -RecoveryIntent $intent -WarningAction SilentlyContinue
                    }
                    elseif ($case.ContentMode -eq 'FullHistory') {
                        Invoke-CgrSameNameFullHistoryReplacement -Plan $plan -SourceRepository $source -ReportPath $base -RecoveryIntent $intent -WarningAction SilentlyContinue
                    }
                    else {
                        Invoke-CgrSameNameSnapshotReplacement -Plan $plan -SourceRepository $source -ReportPath $base -RecoveryIntent $intent -WarningAction SilentlyContinue
                    }
                }
                catch { $caught = $_ }

                $caught.Exception.Message.Contains('rename response lost') | Should -BeTrue
                $report = Get-Content -LiteralPath "$base.recovery.json" -Raw | ConvertFrom-Json
                $report.RecoveryIntent.Events[-1].Outcome | Should -Be 'AttemptedUnknown'
                if ($case.Mode -eq 'ExistingDestinationReplacement') {
                    $report.Recovery.ExistingDestinationPreservedAsArchive | Should -BeNullOrEmpty
                }
                else {
                    $report.Status | Should -Be 'ArchiveOutcomeUnknown'
                    $report.Recovery.SourceWasArchived | Should -BeNullOrEmpty
                }
            }
            Should -Invoke New-CgrGitHubRepository -Times 0 -Exactly
        }
    }

    It 'does not rename when the attempted-stage journal write fails' {
        InModuleScope CopyGitHubRepo {
            $plan = [pscustomobject] @{
                WorkflowActivation = [pscustomobject] @{ SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = $false; OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false }
                Mode = 'SameNameReplacement'; ContentMode = 'Snapshot'; SourceRepository = 'acme/source'
                DestinationRepository = 'acme/source'; ArchiveRepository = 'acme/archive'
                SourceVisibility = 'private'; DestinationVisibility = 'private'; SourceDefaultBranch = 'main'
                SourceState = [pscustomobject] @{ RepositoryId = 1L }
            }
            $source = [pscustomobject] @{ FullName = 'acme/source'; Id = 1L; NodeId = 'R_source' }
            $base = Join-Path $TestDrive 'stage-write-failed'
            $intent = Initialize-CgrRecoveryIntent -Plan $plan -ReportPath $base
            Mock Assert-CgrApprovedSourceState {}
            Mock Write-CgrRecoveryIntent { throw 'journal write failed' }
            Mock Rename-CgrGitHubRepository { throw 'Rename must not be attempted.' }
            Mock Write-CgrSameNameRecoveryReport { 'report.json' }
            $caught = $null
            try { Invoke-CgrSameNameSnapshotReplacement -Plan $plan -SourceRepository $source -ReportPath $base -RecoveryIntent $intent -WarningAction SilentlyContinue }
            catch { $caught = $_ }

            $caught.Exception.Message.Contains('journal write failed') | Should -BeTrue
            Should -Invoke Rename-CgrGitHubRepository -Times 0 -Exactly
            @((Get-Content -LiteralPath $intent.Path -Raw | ConvertFrom-Json).Events).Count | Should -Be 0
        }
    }
}
