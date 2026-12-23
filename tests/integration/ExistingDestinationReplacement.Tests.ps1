BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    $modulePath = Join-Path $root 'src/CopyGitHubRepo/CopyGitHubRepo.psd1'
    Import-Module $modulePath -Force
}

Describe 'Existing destination archive and replace planning' {
    It 'plans archive before replacement creation when an existing destination is explicitly preserved' {
        InModuleScope CopyGitHubRepo {
            Mock Get-CgrWorkflowActivationPlan {
                [pscustomobject] @{
                    SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = [bool] $AllowWorkflowActivation
                    OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false
                }
            }

            $source = [pscustomobject] @{
                FullName = 'infoconex/source'
                Owner = 'infoconex'
                Visibility = 'public'
                DefaultBranch = 'main'
            }
            Mock Test-CgrGitHubRepositoryExistence { param($Repository) $Repository -eq 'infoconex/destination' }
            Mock Get-CgrRepository { [pscustomobject] @{ FullName = 'infoconex/destination'; Id = 20L; NodeId = 'R_original' } }
            Mock Get-CgrApprovedSourceState {
                [pscustomobject] @{ ContentMode = 'Snapshot'; Repository = 'infoconex/source'; DefaultBranch = 'main'; CommitSha = 'source-commit'; TreeSha = 'source-tree' }
            }

            $plan = New-CgrMigrationPlan `
                -SourceRepository $source `
                -DestinationRepository 'infoconex/destination' `
                -ContentMode Snapshot `
                -DestinationVisibility public `
                -ExistingDestinationArchiveName 'destination-archive-20260813-213700' `
                -CommitMessage 'Initial repository commit' `
                -PlanOnly

            $plan.Mode | Should -Be 'ExistingDestinationReplacement'
            $plan.DestinationExistedBeforeMigration | Should -BeTrue
            $plan.ArchiveRepository | Should -Be 'infoconex/destination-archive-20260813-213700'
            $plan.SourceState.CommitSha | Should -Be 'source-commit'
            $plan.DestinationState.RepositoryId | Should -Be 20
            $plan.DestinationState.RepositoryNodeId | Should -Be 'R_original'
            $plan.DestinationState.ArchiveRepository | Should -Be $plan.ArchiveRepository
            @($plan.Steps)[0].Name | Should -Be 'PreserveDestinationAsArchive'
            @($plan.Steps)[1].Name | Should -Be 'CreateReplacementRepository'
        }
    }

    It 'rejects an archive-name collision before source-state capture or mutation' {
        InModuleScope CopyGitHubRepo {
            Mock Get-CgrWorkflowActivationPlan {
                [pscustomobject] @{
                    SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = [bool] $AllowWorkflowActivation
                    OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false
                }
            }

            $source = [pscustomobject] @{
                FullName = 'infoconex/source'
                Owner = 'infoconex'
                Visibility = 'public'
                DefaultBranch = 'main'
            }
            Mock Test-CgrGitHubRepositoryExistence { $true }
            Mock Get-CgrApprovedSourceState { throw 'source-state capture must not run after archive collision' }

            {
                New-CgrMigrationPlan `
                    -SourceRepository $source `
                    -DestinationRepository 'infoconex/destination' `
                    -ContentMode Snapshot `
                    -DestinationVisibility public `
                    -ExistingDestinationArchiveName 'destination-archive' `
                    -CommitMessage 'Initial repository commit' `
                    -PlanOnly
            } | Should -Throw -ErrorId 'ExistingDestinationArchiveAlreadyExists,New-CgrMigrationPlan'
        }
    }
}

Describe 'Existing destination archive and replace confirmation' {
    It 'requires the exact destination archive and replacement names' {
        InModuleScope CopyGitHubRepo {
            Mock Get-CgrWorkflowActivationPlan {
                [pscustomobject] @{
                    SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = [bool] $AllowWorkflowActivation
                    OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false
                }
            }

            $plan = [pscustomobject] @{
                WorkflowActivation = [pscustomobject] @{
                    SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = $false
                    OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false
                }
                 DestinationRepository = 'infoconex/destination'; ArchiveRepository = 'infoconex/destination-archive' }
            $expected = 'DESTINATION=infoconex/destination;ARCHIVE=infoconex/destination-archive;REPLACEMENT=infoconex/destination'

            Assert-CgrExistingDestinationReplacementConfirmation -Plan $plan -Confirmation $expected | Should -BeTrue
            { Assert-CgrExistingDestinationReplacementConfirmation -Plan $plan -Confirmation 'destination' } |
                Should -Throw -ErrorId 'ExistingDestinationReplacementConfirmationRequired,Assert-CgrExistingDestinationReplacementConfirmation'
        }
    }
}

Describe 'Existing destination archive and replace recovery' {
    It 'preserves the renamed destination and records recovery when replacement copy fails' {
        InModuleScope CopyGitHubRepo {
            Mock Get-CgrWorkflowActivationPlan {
                [pscustomobject] @{
                    SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = [bool] $AllowWorkflowActivation
                    OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false
                }
            }

            $source = [pscustomobject] @{ FullName = 'infoconex/source'; Id = 10 }
            $existingDestination = [pscustomobject] @{ FullName = 'infoconex/destination'; Id = 20 }
            $sourceState = [pscustomobject] @{ ContentMode = 'Snapshot'; Repository = 'infoconex/source'; RepositoryId = 10; DefaultBranch = 'main'; CommitSha = 'source-commit'; TreeSha = 'source-tree' }
            $plan = [pscustomobject] @{
                WorkflowActivation = [pscustomobject] @{
                    SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = $false
                    OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false
                }
                
                SourceRepository = 'infoconex/source'
                DestinationRepository = 'infoconex/destination'
                ArchiveRepository = 'infoconex/destination-archive'
                DestinationVisibility = 'public'
                ContentMode = 'Snapshot'
                SourceState = $sourceState
                DestinationState = [pscustomobject] @{ Repository = 'infoconex/destination'; RepositoryId = 20L; RepositoryNodeId = $null; ArchiveRepository = 'infoconex/destination-archive' }
            }

            Mock Assert-CgrApprovedSourceState { [pscustomobject] @{ DefaultBranch = 'main'; CommitSha = 'source-commit'; TreeSha = 'source-tree' } }
            Mock Test-CgrGitHubRepositoryExistence { $false }
            Mock Get-CgrRepository { [pscustomobject] @{ FullName = 'infoconex/destination'; Id = 20L } }
            Mock Rename-CgrGitHubRepository { [pscustomobject] @{ FullName = 'infoconex/destination-archive'; Id = 20 } }
            Mock New-CgrGitHubRepository { [pscustomobject] @{ FullName = 'infoconex/destination'; Id = 30 } }
            Mock Invoke-CgrNewDestinationSnapshot { throw 'Synthetic copy failure.' }
            Mock Write-CgrExistingDestinationRecoveryReport { 'recovery.json' }

            {
                Invoke-CgrExistingDestinationReplacement `
                    -Plan $plan `
                    -SourceRepository $source `
                    -ExistingDestinationRepository $existingDestination
            } | Should -Throw '*Synthetic copy failure*'

            Should -Invoke Assert-CgrApprovedSourceState -Times 1 -Exactly
            Should -Invoke Rename-CgrGitHubRepository -Times 1 -Exactly
            Should -Invoke New-CgrGitHubRepository -Times 1 -Exactly
            Should -Invoke Write-CgrExistingDestinationRecoveryReport -Times 1 -Exactly -ParameterFilter {
                $ArchiveRepository.FullName -eq 'infoconex/destination-archive' -and
                $DestinationRepository.FullName -eq 'infoconex/destination' -and
                $FailureStage -eq 'CopySnapshot'
            }
        }
    }
}


Describe 'Existing destination durable recovery report I/O boundary' {
    It 'fails a final execution report at an existing directory while writing a sibling recovery report' {
        InModuleScope CopyGitHubRepo {
            Mock Get-CgrWorkflowActivationPlan {
                [pscustomobject] @{
                    SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = [bool] $AllowWorkflowActivation
                    OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false
                }
            }

            $probeRoot = Join-Path ([System.IO.Path]::GetTempPath()) "cgr-recovery-report-contract-$([guid]::NewGuid().ToString('N'))"
            New-Item -Path $probeRoot -ItemType Directory -ErrorAction Stop | Out-Null
            try {
                $reportTarget = Join-Path $probeRoot 'blocked-execution-report.json'
                New-Item -Path $reportTarget -ItemType Directory -ErrorAction Stop | Out-Null
                Mock Format-CgrMigrationExecutionResult { '{"fixture":true}' }

                $reportError = $null
                try {
                    Write-CgrMigrationExecutionReport -Result ([pscustomobject] @{}) -Path $reportTarget -ErrorAction Stop
                }
                catch { $reportError = $_ }
                $reportError | Should -Not -BeNullOrEmpty
                (Test-Path -LiteralPath $reportTarget -PathType Container) | Should -BeTrue

                $plan = [pscustomobject] @{
                WorkflowActivation = [pscustomobject] @{
                    SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = $false
                    OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false
                }
                
                    SourceRepository = 'infoconex/fixture-source'
                    DestinationRepository = 'infoconex/fixture-destination'
                    ArchiveRepository = 'infoconex/fixture-archive'
                    ContentMode = 'Snapshot'
                }
                $archive = [pscustomobject] @{ FullName = $plan.ArchiveRepository; Id = 20 }
                $replacement = [pscustomobject] @{ FullName = $plan.DestinationRepository; Id = 30 }
                $steps = @(
                    [pscustomobject] @{ Order = 1; Name = 'PreserveDestinationAsArchive'; MutatedGitHub = $true; Verified = $true }
                    [pscustomobject] @{ Order = 2; Name = 'VerifyArchivedDestinationIdentity'; MutatedGitHub = $false; Verified = $true }
                    [pscustomobject] @{ Order = 3; Name = 'CreateReplacementRepository'; MutatedGitHub = $true; Verified = $true }
                    [pscustomobject] @{ Order = 4; Name = 'VerifyReplacementRepositoryIdentity'; MutatedGitHub = $false; Verified = $true }
                )

                $savedPath = Write-CgrExistingDestinationRecoveryReport `
                    -Plan $plan `
                    -OriginalDestinationRepositoryId 20 `
                    -ArchiveRepository $archive `
                    -DestinationRepository $replacement `
                    -FailureStage 'WriteCompletionReport' `
                    -ErrorRecord $reportError `
                    -CompletedSteps $steps `
                    -PreferredReportPath $reportTarget

                $savedPath | Should -Be ([System.IO.Path]::GetFullPath("$reportTarget.recovery.json"))
                (Test-Path -LiteralPath $savedPath -PathType Leaf) | Should -BeTrue
                $recovery = Get-Content -LiteralPath $savedPath -Raw | ConvertFrom-Json
                $recovery.Status | Should -Be 'ExistingDestinationReplacementFailed'
                $recovery.FailureStage | Should -Be 'WriteCompletionReport'
                $recovery.ErrorId | Should -Be $reportError.FullyQualifiedErrorId
                $recovery.OriginalDestinationRepositoryId | Should -Be 20
                $recovery.ArchiveRepositoryId | Should -Be 20
                $recovery.ReplacementRepositoryId | Should -Be 30
                $recovery.Recovery.AutomaticRollbackAttempted | Should -BeFalse
                $recovery.Recovery.AutomaticDeletionAttempted | Should -BeFalse
                @($recovery.CompletedSteps).Count | Should -Be 4
            }
            finally {
                Remove-Item -LiteralPath $probeRoot -Recurse -Force -ErrorAction Stop
            }
        }
    }
}

Describe 'Local-only native Git commit failure fixture' {
    It 'rejects a real commit-tree with invalid scoped author date without publishing a ref' {
        InModuleScope CopyGitHubRepo {
            Mock Get-CgrWorkflowActivationPlan {
                [pscustomobject] @{
                    SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = [bool] $AllowWorkflowActivation
                    OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false
                }
            }

            $probeRoot = Join-Path ([System.IO.Path]::GetTempPath()) "cgr-commit-tree-probe-$([guid]::NewGuid().ToString('N'))"
            New-Item -ItemType Directory -Path $probeRoot -ErrorAction Stop | Out-Null
            try {
                $init = Invoke-CgrNativeCommand -FilePath 'git' -ArgumentList @('init', '-b', 'main', $probeRoot)
                $init.ExitCode | Should -Be 0
                Set-Content -LiteralPath (Join-Path $probeRoot 'probe.txt') -Value 'No remote mutation' -Encoding utf8NoBOM
                $add = Invoke-CgrNativeCommand -FilePath 'git' -ArgumentList @('-C', $probeRoot, 'add', 'probe.txt')
                $add.ExitCode | Should -Be 0
                $treeResult = Invoke-CgrNativeCommand -FilePath 'git' -ArgumentList @('-C', $probeRoot, 'write-tree')
                $treeResult.ExitCode | Should -Be 0
                $treeSha = [string] @($treeResult.Output)[0]
                $result = Invoke-CgrNativeCommand -FilePath 'git' -ArgumentList @('-C', $probeRoot, '-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit-tree', $treeSha, '-m', 'Expected local Git failure') -Environment @{ GIT_AUTHOR_DATE = 'not-a-valid-date'; GIT_COMMITTER_DATE = 'not-a-valid-date' }
                $result.ExitCode | Should -Not -Be 0
                $result.ErrorText | Should -Match 'invalid date format'
                $heads = Invoke-CgrNativeCommand -FilePath 'git' -ArgumentList @('-C', $probeRoot, 'show-ref', '--heads')
                @($heads.Output).Count | Should -Be 0
            }
            finally {
                Remove-Item -LiteralPath $probeRoot -Recurse -Force -ErrorAction Stop
            }
        }
    }
}

InModuleScope CopyGitHubRepo {
            Mock Get-CgrWorkflowActivationPlan {
                [pscustomobject] @{
                    SchemaVersion = 1; Inventory = @(); HasWorkflows = $false; AllowWorkflowActivation = [bool] $AllowWorkflowActivation
                    OriginalActionsEnabled = $null; ExistingDestination = $null; PagesRequiresActions = $false
                }
            }

    Describe 'CGR-001 reviewed destination identity regression' {
        BeforeEach {
            $script:identitySource = [pscustomobject] @{ FullName = 'acme/source'; Owner = 'acme'; Visibility = 'private'; DefaultBranch = 'main'; Id = 10L; NodeId = 'R_source' }
            $script:identityLive = [pscustomobject] @{ FullName = 'acme/destination'; Owner = 'acme'; Id = 1001L; NodeId = 'R_original' }
            $script:identityArchiveOccupied = $false
            $script:identityReadFailure = $false
            Mock Invoke-CgrNativeCommand { throw 'Unexpected native command in destination identity test.' }
            Mock Test-CgrGitHubRepositoryExistence {
                param($Repository)
                $Repository -eq 'acme/destination' -or ($Repository -eq 'acme/destination-archive' -and $script:identityArchiveOccupied)
            }
            Mock Get-CgrRepository {
                if ($script:identityReadFailure) { throw 'Destination read unavailable.' }
                $script:identityLive
            }
            Mock Get-CgrApprovedSourceState {
                [pscustomobject] @{ Repository = 'acme/source'; RepositoryId = 10L; RepositoryNodeId = 'R_source'; DefaultBranch = 'main'; CommitSha = 'source-commit'; TreeSha = 'source-tree'; Refs = @(); BranchTrees = @(); GitLfsObjectsAvailable = $true }
            }
            Mock Assert-CgrApprovedSourceState {}
            Mock Assert-CgrLocalResourcePreflight {}
            Mock Rename-CgrGitHubRepository { throw 'Unexpected rename.' }
            Mock New-CgrGitHubRepository { throw 'Unexpected creation.' }
            Mock Invoke-CgrNewDestinationSnapshot { throw 'Unexpected Snapshot publication.' }
            Mock Invoke-CgrNewDestinationFullHistory { throw 'Unexpected FullHistory publication.' }
            Mock Write-CgrExistingDestinationRecoveryReport { 'mock-recovery.json' }
            $script:identityConfirmation = 'DESTINATION=acme/destination;ARCHIVE=acme/destination-archive;REPLACEMENT=acme/destination'
        }

        It 'rejects <Case> after <ContentMode> approval before any rename, create, or publication' -ForEach @(
            @{ Case = 'substitution'; ContentMode = 'Snapshot' }
            @{ Case = 'substitution'; ContentMode = 'FullHistory' }
            @{ Case = 'renamed'; ContentMode = 'Snapshot' }
            @{ Case = 'transferred'; ContentMode = 'FullHistory' }
            @{ Case = 'node mismatch'; ContentMode = 'Snapshot' }
            @{ Case = 'missing observed node'; ContentMode = 'FullHistory' }
            @{ Case = 'missing observed ID'; ContentMode = 'Snapshot' }
            @{ Case = 'missing approved evidence'; ContentMode = 'FullHistory' }
            @{ Case = 'archive intent mismatch'; ContentMode = 'Snapshot' }
            @{ Case = 'unavailable destination'; ContentMode = 'FullHistory' }
            @{ Case = 'archive collision'; ContentMode = 'Snapshot' }
        ) {
            $plan = New-CgrMigrationPlan -SourceRepository $script:identitySource -DestinationRepository acme/destination -ContentMode $ContentMode -DestinationVisibility private -ExistingDestinationArchiveName destination-archive -CommitMessage 'Initial repository commit' -SkipSettings -PlanOnly
            switch ($Case) {
                'substitution' { $script:identityLive.Id = 2002L; $script:identityLive.NodeId = 'R_substitute' }
                'renamed' { $script:identityLive.FullName = 'acme/renamed' }
                'transferred' { $script:identityLive.FullName = 'other/destination'; $script:identityLive.Owner = 'other' }
                'node mismatch' { $script:identityLive.NodeId = 'r_original' }
                'missing observed node' { $script:identityLive.NodeId = $null }
                'missing observed ID' { $script:identityLive.Id = $null }
                'missing approved evidence' { $plan.PSObject.Properties.Remove('DestinationState') }
                'archive intent mismatch' { $plan.DestinationState.ArchiveRepository = 'acme/other-archive' }
                'unavailable destination' { $script:identityReadFailure = $true }
                'archive collision' { $script:identityArchiveOccupied = $true }
            }

            $failure = $null
            try { Invoke-CgrApprovedMigrationPlan -Plan $plan -SourceRepository $script:identitySource -ExistingDestinationConfirmation $script:identityConfirmation | Out-Null }
            catch { $failure = $_ }

            # On the baseline the substitution case reaches Rename.
            Should -Invoke Rename-CgrGitHubRepository -Times 0 -Exactly
            Should -Invoke New-CgrGitHubRepository -Times 0 -Exactly
            Should -Invoke Invoke-CgrNewDestinationSnapshot -Times 0 -Exactly
            Should -Invoke Invoke-CgrNewDestinationFullHistory -Times 0 -Exactly
            Should -Invoke Invoke-CgrNativeCommand -Times 0 -Exactly
            $failure | Should -Not -BeNullOrEmpty
            if ($Case -in @('missing approved evidence', 'archive intent mismatch')) {
                $failure.FullyQualifiedErrorId | Should -Match '^ApprovedDestinationStateMissing(?:,|$)'
            }
            elseif ($Case -eq 'archive collision') {
                $failure.FullyQualifiedErrorId | Should -Match '^ExistingDestinationArchiveAlreadyExists(?:,|$)'
            }
            elseif ($Case -ne 'unavailable destination') {
                $failure.FullyQualifiedErrorId | Should -Match '^DestinationStateChangedSincePlanning(?:,|$)'
            }
        }

        It 'fails closed when the destination changes between initial execution read and final pre-rename read' {
            $plan = New-CgrMigrationPlan -SourceRepository $script:identitySource -DestinationRepository acme/destination -ContentMode Snapshot -DestinationVisibility private -ExistingDestinationArchiveName destination-archive -CommitMessage 'Initial repository commit' -SkipSettings -PlanOnly
            $script:identityExecutionReads = 0
            Mock Get-CgrRepository {
                $script:identityExecutionReads++
                if ($script:identityExecutionReads -eq 1) { return $script:identityLive }
                [pscustomobject] @{ FullName = 'acme/destination'; Id = 2002L; NodeId = 'R_substitute' }
            }
            { Invoke-CgrApprovedMigrationPlan -Plan $plan -SourceRepository $script:identitySource -ExistingDestinationConfirmation $script:identityConfirmation } |
                Should -Throw -ErrorId 'DestinationStateChangedSincePlanning,Assert-CgrApprovedDestinationState'
            Should -Invoke Rename-CgrGitHubRepository -Times 0 -Exactly
            Should -Invoke New-CgrGitHubRepository -Times 0 -Exactly
            Should -Invoke Invoke-CgrNewDestinationSnapshot -Times 0 -Exactly
        }

        It 'rejects missing numeric destination identity during planning' {
            $script:identityLive.Id = $null
            { New-CgrMigrationPlan -SourceRepository $script:identitySource -DestinationRepository acme/destination -ContentMode Snapshot -DestinationVisibility private -ExistingDestinationArchiveName destination-archive -CommitMessage 'Initial repository commit' -SkipSettings -PlanOnly } |
                Should -Throw -ErrorId 'ApprovedDestinationStateMissing,Assert-CgrApprovedDestinationState'
            Should -Invoke Get-CgrApprovedSourceState -Times 0 -Exactly
            Should -Invoke Rename-CgrGitHubRepository -Times 0 -Exactly
        }

        It 'carries the reviewed identity through unchanged <ContentMode> execution' -ForEach @(
            @{ ContentMode = 'Snapshot'; NodeId = 'R_original' }
            @{ ContentMode = 'FullHistory'; NodeId = 'R_original' }
            @{ ContentMode = 'Snapshot'; NodeId = $null }
        ) {
            $script:identityLive.NodeId = $NodeId
            $plan = New-CgrMigrationPlan -SourceRepository $script:identitySource -DestinationRepository acme/destination -ContentMode $ContentMode -DestinationVisibility private -ExistingDestinationArchiveName destination-archive -CommitMessage 'Initial repository commit' -SkipSettings -PlanOnly
            $plan.DestinationState.Repository | Should -Be 'acme/destination'
            $plan.DestinationState.RepositoryId | Should -Be 1001
            $plan.DestinationState.RepositoryNodeId | Should -Be $NodeId
            $plan.DestinationState.ArchiveRepository | Should -Be 'acme/destination-archive'
            (Format-CgrMigrationPlan -Plan $plan -Format Json | ConvertFrom-Json).DestinationState.RepositoryId | Should -Be 1001
            Format-CgrMigrationPlan -Plan $plan -Format Markdown | Should -Match 'Approved Destination Identity'
            Format-CgrMigrationPlan -Plan $plan -Format Markdown | Should -Match 'Repository ID \| 1001'
            Mock Rename-CgrGitHubRepository { [pscustomobject] @{ FullName = 'acme/destination-archive'; Id = 1001L; NodeId = $script:identityLive.NodeId } }
            Mock New-CgrGitHubRepository { [pscustomobject] @{ FullName = 'acme/destination'; Id = 3003L; NodeId = 'R_replacement' } }
            Mock Invoke-CgrNewDestinationSnapshot { [pscustomobject] @{ IsVerified = $true; CompletedSteps = @() } }
            Mock Invoke-CgrNewDestinationFullHistory { [pscustomobject] @{ IsVerified = $true; CompletedSteps = @() } }
            $result = Invoke-CgrApprovedMigrationPlan -Plan $plan -SourceRepository $script:identitySource -ExistingDestinationConfirmation $script:identityConfirmation
            $result.OriginalDestinationRepositoryId | Should -Be 1001
            $result.ArchiveRepositoryId | Should -Be 1001
            $result.ReplacementDestinationRepositoryId | Should -Be 3003
            $result.ArchivedOriginalIdentityPreserved | Should -BeTrue
            $result.ReplacementHasDistinctIdentity | Should -BeTrue
            Should -Invoke Rename-CgrGitHubRepository -Times 1 -Exactly -ParameterFilter { $SourceRepository.Id -eq 1001L -and $ArchiveRepository -eq 'acme/destination-archive' }
            Should -Invoke New-CgrGitHubRepository -Times 1 -Exactly
            if ($ContentMode -eq 'Snapshot') {
                Should -Invoke Invoke-CgrNewDestinationSnapshot -Times 1 -Exactly
                Should -Invoke Invoke-CgrNewDestinationFullHistory -Times 0 -Exactly
            }
            else {
                Should -Invoke Invoke-CgrNewDestinationFullHistory -Times 1 -Exactly
                Should -Invoke Invoke-CgrNewDestinationSnapshot -Times 0 -Exactly
            }
        }

        It 'stops replacement creation when archive readback loses a reviewed node ID' {
            $plan = New-CgrMigrationPlan -SourceRepository $script:identitySource -DestinationRepository acme/destination -ContentMode Snapshot -DestinationVisibility private -ExistingDestinationArchiveName destination-archive -CommitMessage 'Initial repository commit' -SkipSettings -PlanOnly
            Mock Rename-CgrGitHubRepository { [pscustomobject] @{ FullName = 'acme/destination-archive'; Id = 1001L; NodeId = $null } }
            { Invoke-CgrApprovedMigrationPlan -Plan $plan -SourceRepository $script:identitySource -ExistingDestinationConfirmation $script:identityConfirmation } |
                Should -Throw -ErrorId 'ArchivedDestinationIdentityMismatch'
            Should -Invoke New-CgrGitHubRepository -Times 0 -Exactly
            Should -Invoke Invoke-CgrNewDestinationSnapshot -Times 0 -Exactly
            Should -Invoke Write-CgrExistingDestinationRecoveryReport -Times 1 -Exactly
        }
    }
}
