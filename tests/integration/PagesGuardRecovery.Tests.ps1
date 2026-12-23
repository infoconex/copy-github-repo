BeforeAll {
    $repositoryRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repositoryRoot 'src/CopyGitHubRepo/CopyGitHubRepo.psd1') -Force
}

Describe 'Workflow permission mutation recovery' {
    It 'records an unknown outcome and never replays a failed permission mutation' {
        InModuleScope CopyGitHubRepo {
            $destination = [pscustomobject] @{ FullName = 'acme/destination'; Id = 20L; NodeId = 'R_dest' }
            $intent = [pscustomobject] @{}
            $script:events = [System.Collections.Generic.List[string]]::new()
            Mock Get-CgrRepository { $destination }
            Mock Set-CgrRecoveryIntentStage { $script:events.Add("$Stage/$Outcome") }
            Mock Invoke-CgrGitHubApiMutation { throw 'Connection interrupted after request' }
            try {
                { Set-CgrActionsEnabled -DestinationRepository $destination -Enabled $false -RecoveryIntent $intent } | Should -Throw '*Connection interrupted*'
                ($script:events -join ',') | Should -Be 'PauseWorkflowActions/AttemptedUnknown'
                Should -Invoke Invoke-CgrGitHubApiMutation -Times 1 -Exactly
            }
            finally { Remove-Variable events -Scope Script -ErrorAction SilentlyContinue }
        }
    }

    It 'refuses a permission mutation when the destination identity has changed' {
        InModuleScope CopyGitHubRepo {
            $destination = [pscustomobject] @{ FullName = 'acme/destination'; Id = 20L; NodeId = 'R_dest' }
            Mock Get-CgrRepository { [pscustomobject] @{ FullName = 'acme/destination'; Id = 21L; NodeId = 'R_other' } }
            Mock Invoke-CgrGitHubApiMutation { throw 'Must not mutate' }
            { Set-CgrActionsEnabled -DestinationRepository $destination -Enabled $true } | Should -Throw '*identity changed*'
            Should -Invoke Invoke-CgrGitHubApiMutation -Times 0 -Exactly
        }
    }

    It 'requires permission readback and identity verification before recording success' {
        InModuleScope CopyGitHubRepo {
            $destination = [pscustomobject] @{ FullName = 'acme/destination'; Id = 20L; NodeId = 'R_dest' }
            $intent = [pscustomobject] @{}
            $script:events = [System.Collections.Generic.List[string]]::new()
            Mock Get-CgrRepository { $destination }
            Mock Set-CgrRecoveryIntentStage { $script:events.Add("$Stage/$Outcome") }
            Mock Invoke-CgrGitHubApiMutation {}
            Mock Get-CgrActionsEnabled { $true }
            try {
                { Set-CgrActionsEnabled -DestinationRepository $destination -Enabled $false -RecoveryIntent $intent } | Should -Throw '*verification failed*'
                ($script:events -join ',') | Should -Be 'PauseWorkflowActions/AttemptedUnknown,PauseWorkflowActions/ResponseReceived'
                Should -Invoke Invoke-CgrGitHubApiMutation -Times 1 -Exactly
            }
            finally { Remove-Variable events -Scope Script -ErrorAction SilentlyContinue }
        }
    }
}
