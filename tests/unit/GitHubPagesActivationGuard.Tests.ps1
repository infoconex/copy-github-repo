BeforeAll {
    $repositoryRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repositoryRoot 'src/CopyGitHubRepo/CopyGitHubRepo.psd1') -Force
}

Describe 'Reviewed workflow activation policy' {
    It 'inventories Snapshot and release checkpoint trees without using current branch names as authority' {
        InModuleScope CopyGitHubRepo {
            $headTree = 'a' * 40
            $releaseTree = 'b' * 40
            $source = [pscustomobject] @{ FullName = 'acme/source' }
            $state = [pscustomobject] @{ ContentMode = 'Snapshot'; DefaultBranch = 'main'; TreeSha = $headTree }
            $checkpoints = [pscustomobject] @{ Checkpoints = @([pscustomobject] @{ SourceCommitSha = ('c' * 40); SourceTreeSha = $releaseTree }) }
            Mock Get-CgrGitHubApi {
                if ($Path -like "*$headTree*") {
                    return [pscustomobject] @{ sha = $headTree; truncated = $false; tree = @([pscustomobject] @{ path = 'README.md' }) }
                }
                if ($Path -like "*$releaseTree*") {
                    $entries = @(
                        [pscustomobject] @{ path = '.github/workflows/publish.yaml' }
                        [pscustomobject] @{ path = '.github/workflows/nested/ignore.yml' }
                    )
                    return [pscustomobject] @{ sha = $releaseTree; truncated = $false; tree = $entries }
                }
                throw "Unexpected API path $Path"
            }
            $plan = Get-CgrWorkflowActivationPlan -SourceRepository $source -SourceState $state -ReleaseCheckpointPlan $checkpoints
            $plan.HasWorkflows | Should -BeTrue
            $plan.Inventory.Count | Should -Be 2
            $plan.Inventory[0].WorkflowPaths.Count | Should -Be 0
            $plan.Inventory[1].WorkflowPaths | Should -Be '.github/workflows/publish.yaml'
            $plan.AllowWorkflowActivation | Should -BeFalse
            Should -Invoke Get-CgrGitHubApi -Times 2 -Exactly
        }
    }

    It 'resolves reviewed FullHistory branch and annotated tag trees' {
        InModuleScope CopyGitHubRepo {
            $branchTree = 'a' * 40
            $tagTree = 'b' * 40
            $tag = 'c' * 40
            $commit = 'd' * 40
            $source = [pscustomobject] @{ FullName = 'acme/source' }
            $state = [pscustomobject] @{
                ContentMode = 'FullHistory'
                BranchTrees = @("refs/heads/main $branchTree")
                Refs = @("refs/heads/main $('e' * 40)", "refs/tags/v1 $tag")
            }
            Mock Get-CgrGitHubApi {
                if ($Path -like '*/git/ref/tags/v1') { return [pscustomobject] @{ object = [pscustomobject] @{ type = 'tag'; sha = $tag } } }
                if ($Path -like "*/git/tags/$tag") { return [pscustomobject] @{ sha = $tag; object = [pscustomobject] @{ type = 'commit'; sha = $commit } } }
                if ($Path -like "*/git/commits/$commit") { return [pscustomobject] @{ sha = $commit; tree = [pscustomobject] @{ sha = $tagTree } } }
                if ($Path -like "*$branchTree*") { return [pscustomobject] @{ sha = $branchTree; truncated = $false; tree = @([pscustomobject] @{ path = 'README.md' }) } }
                if ($Path -like "*$tagTree*") { return [pscustomobject] @{ sha = $tagTree; truncated = $false; tree = @([pscustomobject] @{ path = '.github/workflows/release.yml' }) } }
                throw "Unexpected API path $Path"
            }
            $plan = Get-CgrWorkflowActivationPlan -SourceRepository $source -SourceState $state -AllowWorkflowActivation
            $plan.HasWorkflows | Should -BeTrue
            $plan.Inventory[1].TreeSha | Should -Be $tagTree
            $plan.AllowWorkflowActivation | Should -BeTrue
        }
    }

    It 'rejects truncated or unverifiable trees and permission state' {
        InModuleScope CopyGitHubRepo {
            $source = [pscustomobject] @{ FullName = 'acme/source' }
            $state = [pscustomobject] @{ ContentMode = 'Snapshot'; DefaultBranch = 'main'; TreeSha = ('a' * 40) }
            Mock Get-CgrGitHubApi { [pscustomobject] @{ sha = ('a' * 40); truncated = $true; tree = @() } }
            { Get-CgrWorkflowActivationPlan -SourceRepository $source -SourceState $state } | Should -Throw '*complete reviewed Git tree*'
            foreach ($value in @($null, 'false', 0)) {
                $script:readback = [pscustomobject] @{ enabled = $value }
                Mock Get-CgrGitHubApi { $script:readback }
                { Get-CgrActionsEnabled -Repository 'acme/destination' } | Should -Throw '*Boolean*'
            }
            Remove-Variable readback -Scope Script -ErrorAction SilentlyContinue
        }
    }

    It 'refuses unapproved activation, pauses with consent and enables only after verification' {
        InModuleScope CopyGitHubRepo {
            $destination = [pscustomobject] @{ FullName = 'acme/destination'; Id = 20L; NodeId = 'R_dest' }
            $policy = [pscustomobject] @{ SchemaVersion = 1; Inventory = @('reviewed'); HasWorkflows = $true; AllowWorkflowActivation = $false; OriginalActionsEnabled = $null; PagesRequiresActions = $false }
            $plan = [pscustomobject] @{ WorkflowActivation = $policy }
            $script:enabled = $true
            $script:mutations = [System.Collections.Generic.List[bool]]::new()
            Mock Get-CgrActionsEnabled { $script:enabled }
            Mock Set-CgrActionsEnabled { $script:enabled = $Enabled; $script:mutations.Add($Enabled) }
            try {
                { Initialize-CgrWorkflowActivationGuard -Plan $plan -DestinationRepository $destination } | Should -Throw '*explicitly*'
                $script:mutations.Count | Should -Be 0
                $policy.AllowWorkflowActivation = $true
                $guard = Initialize-CgrWorkflowActivationGuard -Plan $plan -DestinationRepository $destination
                $guard.Paused | Should -BeTrue
                $pending = Complete-CgrWorkflowActivationGuard -Guard $guard -DestinationRepository $destination -VerificationSucceeded $false
                $pending.Status | Should -Be 'PendingVerification'
                $script:enabled | Should -BeFalse
                $done = Complete-CgrWorkflowActivationGuard -Guard $guard -DestinationRepository $destination -VerificationSucceeded $true
                $done.Status | Should -Be 'EnabledAndVerified'
                ($script:mutations -join ',') | Should -Be 'False,True'
            }
            finally { Remove-Variable enabled, mutations -Scope Script -ErrorAction SilentlyContinue }
        }
    }

    It 'preserves previously disabled Actions and rejects workflow Pages without separate consent' {
        InModuleScope CopyGitHubRepo {
            $destination = [pscustomobject] @{ FullName = 'acme/destination'; Id = 20L; NodeId = 'R_dest' }
            $policy = [pscustomobject] @{
                SchemaVersion = 1; Inventory = @('reviewed'); HasWorkflows = $true
                AllowWorkflowActivation = $true; OriginalActionsEnabled = $false; PagesRequiresActions = $false
            }
            $plan = [pscustomobject] @{ WorkflowActivation = $policy }
            Mock Get-CgrActionsEnabled { $false }
            Mock Set-CgrActionsEnabled { throw 'Must preserve disabled Actions' }
            $guard = Initialize-CgrWorkflowActivationGuard -Plan $plan -DestinationRepository $destination
            $result = Complete-CgrWorkflowActivationGuard -Guard $guard -DestinationRepository $destination -VerificationSucceeded $true
            $result.Status | Should -Be 'PreservedDisabled'
            Should -Invoke Set-CgrActionsEnabled -Times 0 -Exactly

            $source = [pscustomobject] @{ FullName = 'acme/source' }
            $state = [pscustomobject] @{ ContentMode = 'Snapshot'; DefaultBranch = 'main'; TreeSha = ('a' * 40) }
            $pages = [pscustomobject] @{ Configured = $true; BuildType = 'workflow' }
            Mock Get-CgrGitHubApi { [pscustomobject] @{ sha = ('a' * 40); truncated = $false; tree = @([pscustomobject] @{ path = 'README.md' }) } }
            { Get-CgrWorkflowActivationPlan -SourceRepository $source -SourceState $state -PagesPlan $pages } | Should -Throw '*explicit workflow activation consent*'
            Mock Get-CgrActionsEnabled { $false }
            { Get-CgrWorkflowActivationPlan -SourceRepository $source -SourceState $state -PagesPlan $pages -AllowWorkflowActivation -ExistingDestinationRepository 'acme/destination' } | Should -Throw '*eligible destination*'
        }
    }

    It 'leaves repositories without workflows unchanged and detects unexpected activation' {
        InModuleScope CopyGitHubRepo {
            $destination = [pscustomobject] @{ FullName = 'acme/destination'; Id = 20L; NodeId = 'R_dest' }
            $policy = [pscustomobject] @{ SchemaVersion = 1; Inventory = @('reviewed'); HasWorkflows = $false; AllowWorkflowActivation = $false; OriginalActionsEnabled = $null; PagesRequiresActions = $false }
            $plan = [pscustomobject] @{ WorkflowActivation = $policy }
            Mock Get-CgrActionsEnabled { throw 'No permission change is required' }
            $guard = Initialize-CgrWorkflowActivationGuard -Plan $plan -DestinationRepository $destination
            (Complete-CgrWorkflowActivationGuard -Guard $guard -DestinationRepository $destination -VerificationSucceeded $true).Status | Should -Be 'NotRequired'
            $guard.Required = $true
            $guard.Paused = $true
            Mock Get-CgrActionsEnabled { $true }
            { Complete-CgrWorkflowActivationGuard -Guard $guard -DestinationRepository $destination -VerificationSucceeded $true } | Should -Throw '*became enabled*'
        }
    }
}
