BeforeAll {
    $repositoryRoot = Split-Path -Parent $PSScriptRoot
    $modulePath = Join-Path $repositoryRoot 'src/CopyGitHubRepo/CopyGitHubRepo.psd1'
    Import-Module $modulePath -Force
}

Describe 'GitHub API response timing and bounded read retries' {
    It 'honors the later of primary reset and Retry-After using a fixed clock' {
        InModuleScope CopyGitHubRepo {
            Mock Get-Random { 0 }
            $parameters = @{
                StatusCode = 403
                Headers = @{ 'X-RateLimit-Remaining' = '0'; 'X-RateLimit-Reset' = '1700000030'; 'Retry-After' = '20' }
                ErrorText = 'API rate limit exceeded'
                Attempt = 1
                BaseDelayMilliseconds = 250
                MaxDelayMilliseconds = 2000
                RemainingMilliseconds = 60000
                WaitBudgetSeconds = 60
                Now = [DateTimeOffset]::FromUnixTimeSeconds(1700000000)
            }
            $decision = Get-CgrGitHubApiRetryDecision @parameters
            $decision.Retry | Should -BeTrue
            $decision.DelayMilliseconds | Should -Be 31000
        }
    }

    It 'waits at least a minute for secondary limits without headers and respects the remaining budget' {
        InModuleScope CopyGitHubRepo {
            Mock Get-Random { 0 }
            $parameters = @{
                StatusCode = 403
                Headers = @{}
                ErrorText = 'secondary rate limit'
                Attempt = 1
                BaseDelayMilliseconds = 250
                MaxDelayMilliseconds = 2000
                RemainingMilliseconds = 60000
                WaitBudgetSeconds = 60
                Now = [DateTimeOffset]::FromUnixTimeSeconds(1700000000)
            }
            $first = Get-CgrGitHubApiRetryDecision @parameters
            $first.Retry | Should -BeTrue
            $first.DelayMilliseconds | Should -Be 60000

            $parameters.Attempt = 2
            $parameters.RemainingMilliseconds = 0
            $second = Get-CgrGitHubApiRetryDecision @parameters
            $second.Retry | Should -BeFalse
            $second.Diagnostic | Should -Match 'automatic-wait limit'
        }
    }

    It 'stops for invalid or missing primary timing and malformed Retry-After' {
        InModuleScope CopyGitHubRepo {
            $parameters = @{
                StatusCode = 429
                ErrorText = 'rate limit exceeded'
                Attempt = 1
                BaseDelayMilliseconds = 250
                MaxDelayMilliseconds = 2000
                RemainingMilliseconds = 60000
                WaitBudgetSeconds = 60
                Now = [DateTimeOffset]::FromUnixTimeSeconds(1700000000)
            }
            foreach ($headers in @(
                    @{ 'X-RateLimit-Remaining' = '0' }
                    @{ 'X-RateLimit-Remaining' = '0'; 'X-RateLimit-Reset' = 'invalid' }
                    @{ 'X-RateLimit-Remaining' = 'invalid' }
                    @{ 'Retry-After' = 'tomorrow' }
                )) {
                $decision = Get-CgrGitHubApiRetryDecision @parameters -Headers $headers
                $decision.Retry | Should -BeFalse
                $decision.Diagnostic | Should -Not -BeNullOrEmpty
            }
        }
    }

    It 'fails fast for ordinary 403 and 404 responses even when error text contains rate-limit words' {
        InModuleScope CopyGitHubRepo {
            $parameters = @{
                Headers = @{}
                ErrorText = 'Forbidden'
                Attempt = 1
                BaseDelayMilliseconds = 250
                MaxDelayMilliseconds = 2000
                RemainingMilliseconds = 60000
                WaitBudgetSeconds = 60
                Now = [DateTimeOffset]::FromUnixTimeSeconds(1700000000)
            }
            (Get-CgrGitHubApiRetryDecision @parameters -StatusCode 403).Retry | Should -BeFalse
            $parameters.ErrorText = 'Not Found: secondary rate limit'
            (Get-CgrGitHubApiRetryDecision @parameters -StatusCode 404).Retry | Should -BeFalse
        }
    }

    It 'uses the 429 fallback and refuses a server delay beyond the total budget' {
        InModuleScope CopyGitHubRepo {
            Mock Get-Random { 0 }
            $parameters = @{
                StatusCode = 429
                Headers = @{}
                ErrorText = 'Too Many Requests'
                Attempt = 1
                BaseDelayMilliseconds = 250
                MaxDelayMilliseconds = 2000
                RemainingMilliseconds = 60000
                WaitBudgetSeconds = 60
                Now = [DateTimeOffset]::FromUnixTimeSeconds(1700000000)
            }
            (Get-CgrGitHubApiRetryDecision @parameters).DelayMilliseconds | Should -Be 60000
            $parameters.Headers = @{ 'Retry-After' = '120' }
            $decision = Get-CgrGitHubApiRetryDecision @parameters
            $decision.Retry | Should -BeFalse
            $decision.Diagnostic | Should -Match '120 second delay'
        }
    }

    It 'removes response headers from slurped data and discards partial pages on failure' {
        InModuleScope CopyGitHubRepo {
            $lines = @(
                '[HTTP/1.1 200 OK'
                'Content-Type: application/json'
                ''
                '[{"id":1}]'
                ',HTTP/2.0 429 Too Many Requests'
                'Retry-After: 120'
                'Content-Type: application/json'
                ''
                '{"message":"secondary rate limit"}]'
            )
            $parsed = ConvertFrom-CgrGitHubApiHttpOutput -Lines $lines
            $parsed.StatusCode | Should -Be 429
            $parsed.Headers['Retry-After'] | Should -Be '120'

            $script:cgrThrottleFixtureLines = $lines
            Mock Start-Sleep {}
            Mock Invoke-CgrNativeCommand {
                [pscustomobject] @{ ExitCode = 1; Output = $script:cgrThrottleFixtureLines; ErrorText = 'HTTP 429: secondary rate limit' }
            }
            $result = Invoke-CgrGitHubApiReadRequest -ArgumentList @('api', '--paginate', '--slurp', 'repos/acme/widget/tags')
            $result.ExitCode | Should -Be 1
            @($result.Output).Count | Should -Be 0
            $result.RetryDiagnostic | Should -Match '120 second delay'
            Should -Invoke Invoke-CgrNativeCommand -Times 1 -ParameterFilter { $ArgumentList -contains '--include' }
            Should -Invoke Start-Sleep -Times 0
        }
    }

    It 'preserves slurped JSON and jq text after removing all successful headers' {
        InModuleScope CopyGitHubRepo {
            $lines = @(
                '[HTTP/1.1 200 OK'
                'Content-Type: application/json'
                ''
                '[{"id":1}]'
                ',HTTP/2.0 200 OK'
                'Content-Type: application/json'
                ''
                '[{"id":2}]]'
            )
            $parsed = ConvertFrom-CgrGitHubApiHttpOutput -Lines $lines
            $pages = ConvertFrom-Json -InputObject $parsed.Body -NoEnumerate
            $pages.Count | Should -Be 2
            $pages[0][0].id | Should -Be 1
            $pages[1][0].id | Should -Be 2

            $jq = ConvertFrom-CgrGitHubApiHttpOutput -Lines @('HTTP/2.0 200 OK', 'Content-Type: application/json', '', 'abc123')
            $jq.Body | Should -Be 'abc123'
        }
    }
}
