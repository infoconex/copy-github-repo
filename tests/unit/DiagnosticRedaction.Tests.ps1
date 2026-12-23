BeforeAll {
    $repositoryRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repositoryRoot 'src/CopyGitHubRepo/CopyGitHubRepo.psd1') -Force
}

Describe 'Diagnostic credential protection' {
    It 'protects supported credentials and preserves useful context idempotently' {
        InModuleScope CopyGitHubRepo {
            $secrets = @(
                'github_pat_' + ('x' * 32)
                'ghp_' + ('y' * 36)
                'opaque-bearer-value'
                'opaque-basic-value'
                'user:p%40ss'
                'user:p@ss'
            )
            $messages = @(
                "Failure $($secrets[0])"
                "Failure $($secrets[1])"
                "Failure Bearer $($secrets[2])"
                "Failure Authorization: Basic $($secrets[3])"
                "Failure https://$($secrets[4])@example.test/path"
                "Failure https://$($secrets[5])@example.test/path"
            )
            for ($index = 0; $index -lt $messages.Count; $index++) {
                $protected = Protect-CgrDiagnosticText -Text $messages[$index]
                $protected.Contains($secrets[$index]) | Should -BeFalse
                $protected.Contains('Failure') | Should -BeTrue
                $protected.Contains('[REDACTED]') | Should -BeTrue
                (Protect-CgrDiagnosticText -Text $protected) -ceq $protected | Should -BeTrue
            }
            $safe = 'GET https://example.test/path returned HTTP 403'
            (Protect-CgrDiagnosticText -Text $safe) -ceq $safe | Should -BeTrue
        }
    }

    It 'protects nested aggregate exceptions while retaining the failure context' {
        InModuleScope CopyGitHubRepo {
            $token = 'github_pat_' + ('z' * 32)
            $inner = [System.Exception]::new("remote denied $token")
            $aggregate = [System.AggregateException]::new('operation failed', [System.Exception[]] @($inner))
            $outer = [System.Exception]::new('verification failed', $aggregate)
            $text = Protect-CgrDiagnosticText -Exception $outer

            $text.Contains($token) | Should -BeFalse
            $text.Contains('verification failed') | Should -BeTrue
            $text.Contains('remote denied') | Should -BeTrue
            $text.Contains('[REDACTED]') | Should -BeTrue
        }
    }

    It 'protects activity messages before sending them to a sink' {
        InModuleScope CopyGitHubRepo {
            $token = 'github_pat_' + ('z' * 32)
            $events = [System.Collections.Generic.List[object]]::new()
            $sink = { param($activity) $events.Add($activity) }.GetNewClosure()
            $action = { Send-CgrActivityEvent -Name 'Verify' -State Failed -Message "Verification failed $token" }
            Invoke-CgrWithActivitySink -Sink $sink -Action $action

            $events.Count | Should -Be 1
            $events[0].Message.Contains($token) | Should -BeFalse
            $events[0].Message.Contains('Verification failed') | Should -BeTrue
        }
    }

    It 'protects API failures and preserves successful structured data' {
        InModuleScope CopyGitHubRepo {
            $token = 'github_pat_' + ('z' * 32)
            Mock Invoke-CgrNativeCommand {
                [pscustomobject] @{ ExitCode = 1; Output = @(); ErrorText = "HTTP 403 Authorization: Bearer $token" }
            }
            foreach ($operation in @('Read', 'Mutation')) {
                $caught = $null
                try {
                    if ($operation -eq 'Read') { Get-CgrGitHubApi -Path 'repos/acme/source' }
                    else { Invoke-CgrGitHubApiMutation -Method POST -Path 'repos/acme/source' }
                }
                catch { $caught = $_ }

                ($null -ne $caught) | Should -BeTrue
                $caught.Exception.Message.Contains($token) | Should -BeFalse
                $caught.Exception.Message.Contains('HTTP 403') | Should -BeTrue
                $caught.FullyQualifiedErrorId | Should -BeLike 'GitHubApi*Failed*'
            }

            Mock Invoke-CgrNativeCommand {
                [pscustomobject] @{ ExitCode = 0; Output = @((@{ body = $token; id = 42 } | ConvertTo-Json -Compress)); ErrorText = '' }
            }
            $data = Get-CgrGitHubApi -Path 'repos/acme/source'
            $data.id | Should -Be 42
            ($data.body -ceq $token) | Should -BeTrue
        }
    }

    It 'protects invalid API response diagnostics without exposing parser input' {
        InModuleScope CopyGitHubRepo {
            $token = 'github_pat_' + ('z' * 32)
            Mock Invoke-CgrNativeCommand {
                [pscustomobject] @{ ExitCode = 0; Output = @("{`"value`":`"$token`""); ErrorText = '' }
            }
            foreach ($operation in @('Read', 'Mutation')) {
                $caught = $null
                try {
                    if ($operation -eq 'Read') { Get-CgrGitHubApi -Path 'repos/acme/source' }
                    else { Invoke-CgrGitHubApiMutation -Method POST -Path 'repos/acme/source' }
                }
                catch { $caught = $_ }
                ($null -ne $caught) | Should -BeTrue
                $caught.Exception.Message.Contains($token) | Should -BeFalse
                $caught.Exception.Message.Contains('was not valid JSON') | Should -BeTrue
                $caught.FullyQualifiedErrorId | Should -BeLike 'GitHubApi*ResponseInvalid*'
            }
        }
    }

    It 'protects native timeout and cancellation output in exception data' {
        InModuleScope CopyGitHubRepo {
            $token = 'github_pat_' + ('z' * 32)
            $powerShellPath = (Get-Command pwsh -ErrorAction Stop).Source
            $command = "[Console]::Out.WriteLine('$token'); [Console]::Error.WriteLine('failure $token'); Start-Sleep -Seconds 30"
            foreach ($mode in @('Timeout', 'Cancellation')) {
                $source = [System.Threading.CancellationTokenSource]::new()
                $caught = $null
                try {
                    if ($mode -eq 'Cancellation') { $source.CancelAfter(4000) }
                    $timeout = if ($mode -eq 'Timeout') { [TimeSpan]::FromSeconds(4) } else { [System.Threading.Timeout]::InfiniteTimeSpan }
                    Invoke-CgrNativeCommand -FilePath $powerShellPath -ArgumentList @('-NoLogo', '-NoProfile', '-Command', $command) -Timeout $timeout -CancellationToken $source.Token
                }
                catch { $caught = $_ }
                finally { $source.Dispose() }

                ($null -ne $caught) | Should -BeTrue
                $caught.FullyQualifiedErrorId | Should -BeLike "NativeCommand$(if ($mode -eq 'Timeout') { 'TimedOut' } else { 'Cancelled' })*"
                $stdout = $caught.Exception.Data['StandardOutput'] -join "`n"
                $stderr = $caught.Exception.Data['StandardError'] -join "`n"
                $stdout.Contains($token) | Should -BeFalse
                $stderr.Contains($token) | Should -BeFalse
                $stdout.Contains('[REDACTED]') | Should -BeTrue
                $stderr.Contains('failure') | Should -BeTrue
                $stderr.Contains('[REDACTED]') | Should -BeTrue
            }
        }
    }
}
