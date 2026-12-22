BeforeAll {
    $repositoryRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repositoryRoot 'src/CopyGitHubRepo/CopyGitHubRepo.psd1') -Force
}

Describe 'Recovery report diagnostic protection' {
    It 'protects all recovery paths while preserving stage, identity, and original evidence' {
        InModuleScope CopyGitHubRepo {
            $token = 'github_pat_' + ('z' * 32)
            $plan = [pscustomobject] @{
                SourceRepository = 'acme/source'; DestinationRepository = 'acme/destination'
                ArchiveRepository = 'acme/archive'; SourceVisibility = 'private'; DestinationVisibility = 'private'
                ContentMode = 'Snapshot'; SourceDefaultBranch = 'main'
            }
            $archive = [pscustomobject] @{ Id = 10; NodeId = 'R_archive'; FullName = 'acme/archive'; HtmlUrl = 'https://example.test/acme/archive' }
            $destination = [pscustomobject] @{ Id = 20; NodeId = 'R_destination'; FullName = 'acme/destination'; HtmlUrl = 'https://example.test/acme/destination' }
            $inner = [System.Exception]::new("remote denied $token")
            $exception = [System.InvalidOperationException]::new('verification failed', $inner)
            $errorRecord = [System.Management.Automation.ErrorRecord]::new($exception, 'VerificationFailed', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
            $steps = @(
                [pscustomobject] @{
                    Order = 1; Name = 'CopySnapshot'; Verified = $false
                    Diagnostic = 'failed at https://user:pass@example.test/path'
                }
            )
            $basicCredential = 'opaque-basic-credential'
            $provenance = [pscustomobject] @{
                Diagnostic = "Bearer $token"
                SafeIdentity = 'R_destination'
                Headers = [pscustomobject] @{ Authorization = "Basic $basicCredential" }
            }
            $paths = @(
                Write-CgrMigrationRecoveryReport -Plan $plan -DestinationRepository $destination -FailureStage 'Verify' -ErrorRecord $errorRecord -CompletedSteps $steps -Provenance $provenance -PreferredReportPath (Join-Path $TestDrive 'new')
                Write-CgrSameNameRecoveryReport -Plan $plan -SourceRepositoryId 10 -ArchiveRepository $archive -DestinationRepository $destination -FailureStage 'Verify' -ErrorRecord $errorRecord -CompletedSteps $steps -ReleasePreservation $provenance -PreferredReportPath (Join-Path $TestDrive 'same')
                Write-CgrExistingDestinationRecoveryReport -Plan $plan -OriginalDestinationRepositoryId 10 -ArchiveRepository $archive -DestinationRepository $destination -FailureStage 'Verify' -ErrorRecord $errorRecord -CompletedSteps $steps -ReleasePreservation $provenance -PreferredReportPath (Join-Path $TestDrive 'existing')
            )
            foreach ($path in $paths) {
                $json = Get-Content -LiteralPath $path -Raw
                $report = $json | ConvertFrom-Json -Depth 30
                $json.Contains($token) | Should -BeFalse
                $json.Contains('user:pass') | Should -BeFalse
                $json.Contains($basicCredential) | Should -BeFalse
                $report.FailureStage | Should -Be 'Verify'
                $report.ErrorId | Should -BeLike 'VerificationFailed*'
                $report.ErrorMessage.Contains('verification failed') | Should -BeTrue
                $report.ErrorMessage.Contains('remote denied') | Should -BeTrue
                $report.DestinationRepository | Should -Be 'acme/destination'
                $report.CompletedSteps[0].Name | Should -Be 'CopySnapshot'
                $report.CompletedSteps[0].Diagnostic.Contains('example.test/path') | Should -BeTrue
                $report.CompletedSteps[0].Diagnostic.Contains('[REDACTED]') | Should -BeTrue
            }
            $provenance.Diagnostic.Contains($token) | Should -BeTrue
            $steps[0].Diagnostic.Contains('user:pass') | Should -BeTrue
        }
    }
}
