#requires -Version 7.4
# Draft investigation suite. Run separately from the registered project suites.
# Set CGR_REPO_ROOT to a local CopyGitHubRepo checkout before running Pester.
# All GitHub operations are mocked; the installer uses only TestDrive fixtures.
BeforeAll {
    if ([string]::IsNullOrWhiteSpace($env:CGR_REPO_ROOT)) {
        throw 'Set CGR_REPO_ROOT to the reviewed local repository checkout.'
    }
    $script:RepoRoot = (Resolve-Path -LiteralPath $env:CGR_REPO_ROOT -ErrorAction Stop).Path
    Import-Module (Join-Path $script:RepoRoot 'src/CopyGitHubRepo/CopyGitHubRepo.psd1') -Force -ErrorAction Stop
}

Describe 'CGR-001: approved destination identity' {
    It 'rejects the substituted destination before any rename or creation' {
        InModuleScope CopyGitHubRepo {
            $source = [pscustomobject] @{
                FullName = 'acme/source'; Owner = 'acme'; Visibility = 'private'; DefaultBranch = 'main'; Id = 10L; NodeId = 'R_source'
            }
            Mock Invoke-CgrNativeCommand { throw 'Unexpected native operation in identity probe.' }
            Mock Test-CgrGitHubRepositoryExistence { param($Repository) $Repository -eq 'acme/destination' }
            Mock Get-CgrApprovedSourceState {
                [pscustomobject] @{ ContentMode = 'Snapshot'; Repository = 'acme/source'; RepositoryId = 10L; RepositoryNodeId = 'R_source'; DefaultBranch = 'main'; CommitSha = 'source-commit'; TreeSha = 'source-tree' }
            }
            Mock Get-CgrRepository {
                [pscustomobject] @{ FullName = 'acme/destination'; Owner = 'acme'; Id = 1001L; NodeId = 'R_original'; Visibility = 'private'; DefaultBranch = 'main' }
            }
            $plan = New-CgrMigrationPlan -SourceRepository $source -DestinationRepository 'acme/destination' `
                -ContentMode Snapshot -DestinationVisibility private -ExistingDestinationArchiveName 'destination-archive' `
                -CommitMessage 'Initial repository commit' -SkipSettings -PlanOnly
            $plan.Mode | Should -Be 'ExistingDestinationReplacement'

            # Between approval and execution, the same name resolves to another ID.
            Mock Get-CgrRepository {
                [pscustomobject] @{ FullName = 'acme/destination'; Owner = 'acme'; Id = 2002L; NodeId = 'R_substitute'; Visibility = 'private'; DefaultBranch = 'main' }
            }
            Mock Assert-CgrApprovedSourceState {}
            Mock Assert-CgrLocalResourcePreflight {}
            Mock Write-CgrExistingDestinationRecoveryReport { 'mock-recovery.json' }
            Mock Rename-CgrGitHubRepository { throw 'Unexpected rename in identity probe.' }
            Mock New-CgrGitHubRepository { throw 'Unexpected repository creation in identity probe.' }
            $confirmation = 'DESTINATION=acme/destination;ARCHIVE=acme/destination-archive;REPLACEMENT=acme/destination'

            $failure = $null
            try {
                Invoke-CgrApprovedMigrationPlan -Plan $plan -SourceRepository $source -ExistingDestinationConfirmation $confirmation | Out-Null
            }
            catch { $failure = $_ }

            Should -Invoke Assert-CgrApprovedSourceState -Times 1
            Should -Invoke Assert-CgrLocalResourcePreflight -Times 1 -Exactly
            Should -Invoke Get-CgrRepository -Times 1 -ParameterFilter { $Repository -eq 'acme/destination' }
            # The baseline is expected to fail here: it attempts to rename the substituted ID.
            Should -Invoke Rename-CgrGitHubRepository -Times 0 -Exactly
            Should -Invoke New-CgrGitHubRepository -Times 0 -Exactly
            $failure | Should -Not -BeNullOrEmpty
        }
    }
}

Describe 'CGR-002: Actions permission evidence' {
    It 'rejects permission readback without an enabled property' {
        InModuleScope CopyGitHubRepo {
            $previousGuard = Get-Variable -Name CgrPagesWorkflowActivationGuardRequested -Scope Script -ErrorAction SilentlyContinue
            $hadGuard = $null -ne $previousGuard
            $previousValue = if ($hadGuard) { $previousGuard.Value }
            try {
                $script:CgrPagesWorkflowActivationGuardRequested = $true
                Mock Send-CgrActivityEvent {}
                Mock Invoke-CgrNativeCommand { [pscustomobject] @{ ExitCode = 0; Output = @(); ErrorText = '' } }
                Mock Get-CgrRepository { [pscustomobject] @{ FullName = 'acme/destination'; Id = 202L; NodeId = 'R_destination' } }
                Mock Invoke-CgrGitHubApiMutation {}
                Mock Get-CgrGitHubApi { [pscustomobject] @{ allowed_actions = 'all' } }

                $failure = $null
                try { New-CgrGitHubRepository -Repository 'acme/destination' -Visibility private | Out-Null }
                catch { $failure = $_ }

                Should -Invoke Invoke-CgrGitHubApiMutation -Times 1 -Exactly -ParameterFilter { $Method -eq 'PUT' -and $Body.enabled -eq $false }
                Should -Invoke Get-CgrGitHubApi -Times 1 -Exactly
                # A missing property is not evidence that Actions is disabled.
                $failure | Should -Not -BeNullOrEmpty
                # Match the existing guard's specific failure contract.
                $failure.FullyQualifiedErrorId | Should -Match '^PagesWorkflowActivationGuardVerificationFailed(?:,|$)'
            }
            finally {
                if ($hadGuard) { $script:CgrPagesWorkflowActivationGuardRequested = $previousValue }
                else { Remove-Variable -Name CgrPagesWorkflowActivationGuardRequested -Scope Script -ErrorAction SilentlyContinue }
            }
        }
    }
}

Describe 'CGR-012: independently observed destination provenance' {
    It 'does not report an expected tree as an observed tree when verification lacks readback' {
        InModuleScope CopyGitHubRepo {
            $source = [pscustomobject] @{ FullName = 'acme/source'; Id = 101L; NodeId = 'R_source' }
            $destination = [pscustomobject] @{ FullName = 'acme/destination'; Id = 202L; NodeId = 'R_destination'; HtmlUrl = 'https://github.com/acme/destination' }
            $plan = [pscustomobject] @{
                SourceRepository = 'acme/source'; DestinationRepository = 'acme/destination'; SourceVisibility = 'private'; DestinationVisibility = 'private'
                SourceDefaultBranch = 'main'; CommitMessage = 'Initial repository commit'; SkipSettings = $true; ContentMode = 'Snapshot'
                SourceState = [pscustomobject] @{ RepositoryId = 101L; RepositoryNodeId = 'R_source'; CommitSha = 'source-commit'; TreeSha = 'expected-tree' }
            }
            Mock Invoke-CgrNativeCommand { throw 'Unexpected native operation in provenance probe.' }
            Mock Copy-CgrRepositorySnapshot {
                [pscustomobject] @{ SourceCommitSha = 'source-commit'; BranchName = 'main'; CommitSha = 'destination-root'; TreeSha = 'expected-tree'; Verified = $true }
            }
            Mock Get-CgrRepository { $destination }
            Mock Invoke-CgrRepositorySnapshotVerification { [pscustomobject] @{ IsSuccessful = $false; SourceTree = 'expected-tree'; Checks = @() } }
            Mock Set-CgrGitHubRepositorySetting { throw 'Must not restore settings after verification failure.' }
            Mock Set-CgrRepositoryProtectionConfiguration { throw 'Must not restore protection after verification failure.' }
            Mock Write-CgrMigrationRecoveryReport { 'mock-recovery.json' }

            $result = Invoke-CgrNewDestinationSnapshot -Plan $plan -SourceRepository $source -DestinationRepository $destination
            Should -Invoke Invoke-CgrRepositorySnapshotVerification -Times 1 -Exactly
            $result.IsVerified | Should -BeFalse
            $result.Provenance.SourceTreeSha | Should -Be 'expected-tree'
            # The baseline is expected to return expected-tree here, even with failed verification.
            $result.Provenance.DestinationTreeSha | Should -BeNullOrEmpty
            $json = Format-CgrMigrationExecutionResult -Result $result -Format Json | ConvertFrom-Json
            $json.Provenance.DestinationTreeSha | Should -BeNullOrEmpty
        }
    }
}

Describe 'CGR-006: recovery from a creation readback failure' {
    It 'attempts recovery reporting when creation succeeds but repository identity readback fails' {
        InModuleScope CopyGitHubRepo {
            $source = [pscustomobject] @{ FullName = 'acme/source'; Owner = 'acme'; Id = 101L; NodeId = 'R_source'; Visibility = 'private'; DefaultBranch = 'main' }
            $plan = [pscustomobject] @{
                Mode = 'NewDestination'; SourceRepository = 'acme/source'; DestinationRepository = 'acme/destination'; SourceVisibility = 'private'; DestinationVisibility = 'private'
                ContentMode = 'Snapshot'; SourceDefaultBranch = 'main'; CommitMessage = 'Initial repository commit'; SkipSettings = $true
                SourceState = [pscustomobject] @{ ContentMode = 'Snapshot'; Repository = 'acme/source'; RepositoryId = 101L; RepositoryNodeId = 'R_source'; DefaultBranch = 'main'; CommitSha = 'source-commit'; TreeSha = 'source-tree' }
            }
            Mock Assert-CgrApprovedSourceState {}
            Mock Assert-CgrLocalResourcePreflight {}
            Mock Send-CgrActivityEvent {}
            Mock Invoke-CgrNativeCommand { throw 'Unexpected native operation in recovery probe.' }
            Mock Invoke-CgrNativeCommand { [pscustomobject] @{ ExitCode = 0; Output = @(); ErrorText = '' } } -ParameterFilter { $FilePath -eq 'gh' -and $ArgumentList[0] -eq 'repo' -and $ArgumentList[1] -eq 'create' }
            Mock Get-CgrRepository { throw 'Synthetic identity readback failure.' }
            Mock Invoke-CgrGitHubApiMutation { throw 'Unexpected API mutation in recovery probe.' }
            Mock Invoke-CgrNewDestinationSnapshot { throw 'Publication must not start.' }
            Mock Write-CgrMigrationRecoveryReport { 'mock-recovery.json' }

            { Invoke-CgrApprovedMigrationPlan -Plan $plan -SourceRepository $source } | Should -Throw '*Synthetic identity readback failure*'
            Should -Invoke Invoke-CgrNativeCommand -Times 1 -Exactly -ParameterFilter { $FilePath -eq 'gh' -and $ArgumentList[0] -eq 'repo' -and $ArgumentList[1] -eq 'create' }
            Should -Invoke Get-CgrRepository -Times 1 -Exactly
            Should -Invoke Invoke-CgrNewDestinationSnapshot -Times 0 -Exactly
            # The baseline is expected to skip its recovery writer at this boundary.
            # If remediation uses a durable journal instead, assert equivalent persisted evidence.
            Should -Invoke Write-CgrMigrationRecoveryReport -Times 1 -Exactly
        }
    }
}

Describe 'CGR-007: failed installer replacement' {
    It 'preserves the previous valid same-version installation after replacement copy fails' {
        $sourcePath = Join-Path $TestDrive 'incoming'
        $destinationRoot = Join-Path $TestDrive 'modules'
        New-Item -ItemType Directory -Path $sourcePath, $destinationRoot -Force | Out-Null
        $manifest = Join-Path $sourcePath 'CopyGitHubRepo.psd1'
        Set-Content -LiteralPath (Join-Path $sourcePath 'CopyGitHubRepo.psm1') -Value '# Synthetic fixture v1'
        New-ModuleManifest -Path $manifest -RootModule 'CopyGitHubRepo.psm1' -ModuleVersion '0.0.1'
        $installer = Join-Path $script:RepoRoot 'install.ps1'
        $initial = & $installer -SourcePath $sourcePath -DestinationRoot $destinationRoot -Confirm:$false
        $initial.IsSuccessful | Should -BeTrue
        $installedManifest = Join-Path $initial.DestinationPath 'CopyGitHubRepo.psd1'
        $installedModule = Join-Path $initial.DestinationPath 'CopyGitHubRepo.psm1'
        $priorHash = (Get-FileHash -LiteralPath $installedModule -Algorithm SHA256).Hash
        Set-Content -LiteralPath (Join-Path $sourcePath 'CopyGitHubRepo.psm1') -Value '# Synthetic fixture v2'
        Mock Copy-Item { throw 'Synthetic replacement copy failure.' }

        { & $installer -SourcePath $sourcePath -DestinationRoot $destinationRoot -Force -Confirm:$false } | Should -Throw '*Synthetic replacement copy failure*'
        Should -Invoke Copy-Item -Times 1
        # The baseline deletes the valid installation before invoking the failing copy.
        Test-Path -LiteralPath $installedManifest -PathType Leaf | Should -BeTrue
        (Get-FileHash -LiteralPath $installedModule -Algorithm SHA256).Hash | Should -Be $priorHash
        (Test-ModuleManifest -Path $installedManifest -ErrorAction Stop).Version.ToString() | Should -Be '0.0.1'
    }
}

Describe 'CGR-003: completion semantics' {
    It 'does not announce an unqualified completion when requested Pages restoration failed' {
        InModuleScope CopyGitHubRepo {
            $source = [pscustomobject] @{ FullName = 'acme/source'; Id = 101L; NodeId = 'R_source' }
            $destination = [pscustomobject] @{ FullName = 'acme/destination'; Id = 202L; NodeId = 'R_destination'; HtmlUrl = 'https://github.com/acme/destination' }
            $plan = [pscustomobject] @{
                SourceRepository = 'acme/source'; DestinationRepository = 'acme/destination'; SourceVisibility = 'private'; DestinationVisibility = 'private'
                SourceDefaultBranch = 'main'; CommitMessage = 'Initial repository commit'; ContentMode = 'Snapshot'; SkipSettings = $true; RestorePages = $true
                SourceState = [pscustomobject] @{ RepositoryId = 101L; RepositoryNodeId = 'R_source'; CommitSha = 'source-commit'; TreeSha = 'source-tree' }
            }
            Mock Invoke-CgrNativeCommand { throw 'Unexpected native operation in completion probe.' }
            Mock Copy-CgrRepositorySnapshot {
                [pscustomobject] @{ SourceCommitSha = 'source-commit'; BranchName = 'main'; CommitSha = 'destination-root'; TreeSha = 'source-tree'; Verified = $true }
            }
            Mock Get-CgrRepository { $destination }
            Mock Invoke-CgrRepositorySnapshotVerification { [pscustomobject] @{ IsSuccessful = $true; SourceTree = 'source-tree'; DestinationTree = 'source-tree'; Checks = @() } }
            Mock Restore-CgrGitHubPagesConfiguration {
                [pscustomobject] @{ Status = 'Failed'; IsSuccessful = $false; IsComplete = $false; Restored = $false; Verified = $false; GuardReleased = $false }
            }
            Mock Set-CgrGitHubRepositorySetting { throw 'Settings were intentionally skipped.' }
            Mock Set-CgrRepositoryProtectionConfiguration { throw 'Protection must not be restored.' }
            Mock Write-CgrMigrationRecoveryReport { 'mock-recovery.json' }
            Mock Write-CgrWizardMessage {}

            $result = Invoke-CgrNewDestinationSnapshot -Plan $plan -SourceRepository $source -DestinationRepository $destination
            Should -Invoke Restore-CgrGitHubPagesConfiguration -Times 1 -Exactly
            $result.Verification.Pages.IsSuccessful | Should -BeFalse
            Write-CgrWizardCompletionSummary -Result $result
            # Content verification and requested configuration completion are different.
            Should -Invoke Write-CgrWizardMessage -Times 0 -Exactly -ParameterFilter { $Message -eq 'Repository copy complete' }
        }
    }
}

Describe 'CGR-004: secondary rate limiting' {
    It 'does not retry a secondary rate limit before the documented minimum without server timing' {
        InModuleScope CopyGitHubRepo {
            $script:CgrProbeRateLimitCalls = 0
            $script:CgrProbeRateLimitWaitMs = 0
            $script:CgrProbeRateLimitPremature = $false
            try {
                Mock Get-Random { 0 }
                Mock Start-Sleep {
                    # The baseline uses -Milliseconds; also accept a future -Seconds delay.
                    $script:CgrProbeRateLimitWaitMs += ([double] $Milliseconds + ([double] $Seconds * 1000))
                }
                Mock Invoke-CgrNativeCommand {
                    if ($script:CgrProbeRateLimitCalls -gt 0 -and $script:CgrProbeRateLimitWaitMs -lt 60000) {
                        $script:CgrProbeRateLimitPremature = $true
                    }
                    $script:CgrProbeRateLimitCalls++
                    [pscustomobject] @{ ExitCode = 1; Output = @(); ErrorText = 'HTTP 403: secondary rate limit' }
                }
                $result = Invoke-CgrGitHubApiReadRequest -ArgumentList @('api', 'repos/acme/source') -MaxAttempts 2
                $result.ExitCode | Should -Be 1
                $script:CgrProbeRateLimitCalls | Should -BeGreaterOrEqual 1
                # Stopping rather than waiting is also safe; only premature replay is forbidden.
                $script:CgrProbeRateLimitPremature | Should -BeFalse
            }
            finally {
                Remove-Variable -Name CgrProbeRateLimitCalls, CgrProbeRateLimitWaitMs, CgrProbeRateLimitPremature -Scope Script -ErrorAction SilentlyContinue
            }
        }
    }
}

Describe 'CGR-010: persistent diagnostic confidentiality' {
    It 'redacts synthetic credentials while preserving recovery evidence' {
        InModuleScope CopyGitHubRepo -Parameters @{ ReportPath = (Join-Path $TestDrive 'synthetic-report.json') } {
            param($ReportPath)
            $syntheticToken = 'ghp_' + ('Z' * 36)
            $source = 'acme/source'
            $destination = [pscustomobject] @{ FullName = 'acme/destination'; Id = 202L; HtmlUrl = 'https://github.com/acme/destination' }
            $plan = [pscustomobject] @{
                SourceRepository = $source; DestinationRepository = $destination.FullName; SourceVisibility = 'private'; DestinationVisibility = 'private'
                ContentMode = 'Snapshot'; SourceDefaultBranch = 'main'
            }
            $failure = $null
            try { throw "Synthetic native failure: Authorization: Bearer $syntheticToken" }
            catch { $failure = $_ }
            $path = Write-CgrMigrationRecoveryReport -Plan $plan -DestinationRepository $destination -FailureStage 'CopySnapshot' -ErrorRecord $failure -PreferredReportPath $ReportPath
            $raw = Get-Content -LiteralPath $path -Raw
            $report = $raw | ConvertFrom-Json
            $report.DestinationRepository | Should -Be 'acme/destination'
            $report.FailureStage | Should -Be 'CopySnapshot'
            $report.ErrorMessage | Should -Match 'Synthetic native failure'
            # Assert a Boolean so a failed assertion does not echo the credential.
            $raw.Contains($syntheticToken) | Should -BeFalse
        }
    }
}

# Proposed control-plane policy, not an existing universal timeout contract.
Describe 'CGR-005: proposed control-plane timeout policy' {
    It 'supplies a finite timeout for a GitHub API read' {
        InModuleScope CopyGitHubRepo {
            Mock Invoke-CgrNativeCommand {
                [pscustomobject] @{ ExitCode = 0; Output = @('{"id":123}'); ErrorText = '' }
            }
            (Get-CgrGitHubApi -Path 'repos/acme/source').id | Should -Be 123
            Should -Invoke Invoke-CgrNativeCommand -Times 1 -Exactly
            Should -Invoke Invoke-CgrNativeCommand -Times 1 -Exactly -ParameterFilter {
                $FilePath -eq 'gh' -and $null -ne $Timeout -and $Timeout -gt [TimeSpan]::Zero
            }
        }
    }

    It 'supplies a finite timeout for a GitHub API mutation' {
        InModuleScope CopyGitHubRepo {
            Mock Invoke-CgrNativeCommand {
                [pscustomobject] @{ ExitCode = 0; Output = @('{"id":123}'); ErrorText = '' }
            }
            (Invoke-CgrGitHubApiMutation -Method PATCH -Path 'repos/acme/destination' -Body @{ description = 'synthetic' }).id | Should -Be 123
            Should -Invoke Invoke-CgrNativeCommand -Times 1 -Exactly
            Should -Invoke Invoke-CgrNativeCommand -Times 1 -Exactly -ParameterFilter {
                $FilePath -eq 'gh' -and $null -ne $Timeout -and $Timeout -gt [TimeSpan]::Zero
            }
        }
    }

    It 'allows explicit caller cancellation and timeout to reach the Git wrapper native boundary' {
        InModuleScope CopyGitHubRepo {
            $command = Get-Command Invoke-CgrGitCommand -CommandType Function
            ($command.Parameters.ContainsKey('Timeout') -and $command.Parameters.ContainsKey('CancellationToken')) | Should -BeTrue
            $source = [System.Threading.CancellationTokenSource]::new()
            try {
                Mock Invoke-CgrNativeCommand {
                    [pscustomobject] @{ ExitCode = 0; Output = @(); ErrorText = '' }
                }
                $null = Invoke-CgrGitCommand -HostName 'github.com' -ArgumentList @('--version') -Timeout ([TimeSpan]::FromSeconds(30)) -CancellationToken $source.Token
                Should -Invoke Invoke-CgrNativeCommand -Times 1 -Exactly -ParameterFilter {
                    $FilePath -eq 'git' -and $Timeout -eq [TimeSpan]::FromSeconds(30) -and $CancellationToken.CanBeCanceled
                }
            }
            finally { $source.Dispose() }
        }
    }
}
