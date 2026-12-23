BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $root 'src/CopyGitHubRepo/CopyGitHubRepo.psd1') -Force
}

Describe 'Activity state isolation' {
    It 'restores the outer sink after a nested failure' {
        InModuleScope CopyGitHubRepo {
            $outerEvents = [System.Collections.Generic.List[string]]::new()
            $innerEvents = [System.Collections.Generic.List[string]]::new()
            $outer = { param($activityEvent) $outerEvents.Add($activityEvent.State) }.GetNewClosure()
            $inner = { param($activityEvent) $innerEvents.Add($activityEvent.State) }.GetNewClosure()

            Invoke-CgrWithActivitySink -Sink $outer -Action {
                Send-CgrActivityEvent -Name Copy -State Started -Message 'Outer start'
                { Invoke-CgrWithActivitySink -Sink $inner -Action {
                        Send-CgrActivityEvent -Name Copy -State Failed -Message 'Inner failure'
                        throw 'Nested failure'
                    } } | Should -Throw '*Nested failure*'
                Send-CgrActivityEvent -Name Copy -State Completed -Message 'Outer completion'
            }

            ($outerEvents -join ',') | Should -Be 'Started,Completed'
            ($innerEvents -join ',') | Should -Be 'Failed'
            @(Send-CgrActivityEvent -Name Copy -State Info -Message 'No active sink').Count | Should -Be 0
        }
    }

    It 'keeps separate wizard sink timing for the same activity name' {
        InModuleScope CopyGitHubRepo {
            Mock Test-CgrInteractiveTerminal { $false }
            Mock Write-CgrWizardMessage
            $first = New-CgrWizardActivitySink
            $second = New-CgrWizardActivitySink
            $start = [DateTimeOffset]::UtcNow

            & $first ([pscustomobject] @{ Name = 'Copy'; State = 'Started'; Message = 'First'; Timestamp = $start })
            & $second ([pscustomobject] @{ Name = 'Copy'; State = 'Started'; Message = 'Second'; Timestamp = $start.AddSeconds(1) })
            & $first ([pscustomobject] @{ Name = 'Copy'; State = 'Completed'; Message = 'First done'; Timestamp = $start.AddSeconds(3) })
            & $second ([pscustomobject] @{ Name = 'Copy'; State = 'Completed'; Message = 'Second done'; Timestamp = $start.AddSeconds(11) })

            Should -Invoke Write-CgrWizardMessage -Times 1 -Exactly -ParameterFilter { $Message -eq 'First done (3.0s)' }
            Should -Invoke Write-CgrWizardMessage -Times 1 -Exactly -ParameterFilter { $Message -eq 'Second done (10.0s)' }
        }
    }
}

Describe 'Activity state source measurements' {
    It 'records the same AST measures for baseline and candidate' {
        $root = Split-Path -Parent $PSScriptRoot
        $measurement = & (Join-Path $root 'build/Compare-CgrActivityState.ps1') -RepositoryPath $root
        $measurement.Before.Count | Should -Be 4
        $measurement.After.Count | Should -Be 4
        $measurement.BeforeScriptScopedReferences | Should -Be 7
        $measurement.AfterScriptScopedReferences | Should -Be 0
        foreach ($entry in $measurement.After) { $entry.FunctionDefinitions | Should -Be 1 }
        Write-Information ($measurement | ConvertTo-Json -Depth 10 -Compress) -InformationAction Continue
    }
}
