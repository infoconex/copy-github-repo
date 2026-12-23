BeforeAll {
    $repositoryRoot = Split-Path -Parent $PSScriptRoot
    $script:modulePath = Join-Path $repositoryRoot 'src/CopyGitHubRepo/CopyGitHubRepo.psd1'
    Import-Module $script:modulePath -Force
}

Describe 'Native command stream semantics' {
    It 'returns only stdout through the compatibility Output property' {
        InModuleScope CopyGitHubRepo {
            $powerShellPath = (Get-Command pwsh -ErrorAction Stop).Source
            $command = "[Console]::Out.WriteLine('stdout-only'); [Console]::Error.WriteLine('stderr-only')"

            $result = Invoke-CgrNativeCommand `
                -FilePath $powerShellPath `
                -ArgumentList @('-NoLogo', '-NoProfile', '-Command', $command)

            $result.ExitCode | Should -Be 0
            @($result.StandardOutput) | Should -Be @('stdout-only')
            @($result.StandardError) | Should -Be @('stderr-only')
            @($result.Output) | Should -Be @('stdout-only')
            $result.ErrorText | Should -Be 'stderr-only'
        }
    }

    It 'terminates a native command when an explicit finite timeout expires' {
        InModuleScope CopyGitHubRepo {
            $powerShellPath = (Get-Command pwsh -ErrorAction Stop).Source
            $command = "[Console]::Error.WriteLine('before-timeout'); Start-Sleep -Seconds 10"
            $caught = $null
            $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

            try {
                Invoke-CgrNativeCommand `
                    -FilePath $powerShellPath `
                    -ArgumentList @('-NoLogo', '-NoProfile', '-Command', $command) `
                    -Timeout ([TimeSpan]::FromMilliseconds(500))
            }
            catch {
                $caught = $_
            }
            finally {
                $stopwatch.Stop()
            }

            $caught | Should -Not -BeNullOrEmpty
            $caught.FullyQualifiedErrorId | Should -Match '^NativeCommandTimedOut'
            $caught.Exception.Message | Should -Match 'timed out'
            @($caught.Exception.Data['StandardError']) | Should -Contain 'before-timeout'
            $stopwatch.Elapsed.TotalSeconds | Should -BeLessThan 5
        }
    }

    It 'distinguishes explicit cancellation from timeout' {
        InModuleScope CopyGitHubRepo {
            $powerShellPath = (Get-Command pwsh -ErrorAction Stop).Source
            $command = "[Console]::Error.WriteLine('before-cancel'); Start-Sleep -Seconds 10"
            $cancellationSource = [System.Threading.CancellationTokenSource]::new()
            $caught = $null

            try {
                $cancellationSource.CancelAfter(500)
                Invoke-CgrNativeCommand `
                    -FilePath $powerShellPath `
                    -ArgumentList @('-NoLogo', '-NoProfile', '-Command', $command) `
                    -CancellationToken $cancellationSource.Token
            }
            catch {
                $caught = $_
            }
            finally {
                $cancellationSource.Dispose()
            }

            $caught | Should -Not -BeNullOrEmpty
            $caught.FullyQualifiedErrorId | Should -Match '^NativeCommandCancelled'
            $caught.Exception.Message | Should -Match 'was cancelled'
            @($caught.Exception.Data['StandardError']) | Should -Contain 'before-cancel'
        }
    }

    It 'rejects non-positive finite timeout values' {
        InModuleScope CopyGitHubRepo {
            $powerShellPath = (Get-Command pwsh -ErrorAction Stop).Source

            {
                Invoke-CgrNativeCommand `
                    -FilePath $powerShellPath `
                    -ArgumentList @('-NoLogo', '-NoProfile', '-Command', 'exit 0') `
                    -Timeout ([TimeSpan]::Zero)
            } | Should -Throw
        }
    }

    It 'parses successful GitHub API JSON when stderr contains a warning' {
        InModuleScope CopyGitHubRepo {
            Mock Invoke-CgrNativeCommand {
                [pscustomobject] @{
                    PSTypeName = 'CopyGitHubRepo.NativeCommandResult'
                    ExitCode = 0
                    StandardOutput = @('{"id":123,"name":"source"}')
                    StandardError = @('warning: harmless diagnostic')
                    Output = @('{"id":123,"name":"source"}')
                    ErrorText = 'warning: harmless diagnostic'
                }
            }

            $result = Get-CgrGitHubApi -Path 'repos/infoconex/source'

            $result.id | Should -Be 123
            $result.name | Should -Be 'source'
        }
    }

    It 'retains stderr diagnostics for a failed GitHub API request' {
        InModuleScope CopyGitHubRepo {
            Mock Invoke-CgrNativeCommand {
                [pscustomobject] @{
                    PSTypeName = 'CopyGitHubRepo.NativeCommandResult'
                    ExitCode = 1
                    StandardOutput = @('response-body')
                    StandardError = @('HTTP 403: Forbidden')
                    Output = @('response-body')
                    ErrorText = 'HTTP 403: Forbidden'
                }
            }

            { Get-CgrGitHubApi -Path 'repos/infoconex/source' } |
                Should -Throw -ErrorId 'GitHubApiRequestFailed,Get-CgrGitHubApi' -ExpectedMessage '*HTTP 403: Forbidden*'
        }
    }
}

Describe 'Operation deadlines and cancellation' {
    It 'uses finite operation defaults with size scaling and validated overrides' {
        InModuleScope CopyGitHubRepo {
            $context = New-CgrOperationContext -OperationTimeouts @{ GitHubMutation = [TimeSpan]::FromSeconds(7) }
            (Get-CgrOperationDeadline -Operation GitHubReadAttempt -Context $context).TotalSeconds | Should -Be 60
            (Get-CgrOperationDeadline -Operation GitHubRead -Context $context).TotalSeconds | Should -Be 180
            (Get-CgrOperationDeadline -Operation GitHubMutation -Context $context).TotalSeconds | Should -Be 7
            (Get-CgrOperationDeadline -Operation GitControl -Context $context).TotalSeconds | Should -Be 60
            (Get-CgrOperationDeadline -Operation GitTransfer -Context $context).TotalMinutes | Should -Be 60
            (Get-CgrOperationDeadline -Operation AssetTransfer -Context $context -SizeBytes 1GB).TotalMinutes | Should -Be 20
            $context.ReviewedSizeBytes = 1GB + 1
            (Get-CgrOperationDeadline -Operation GitTransfer -Context $context).TotalMinutes | Should -Be 50
            (Get-CgrOperationDeadline -Operation LocalVerification -Context $context).TotalMinutes | Should -Be 25
            { New-CgrOperationContext -OperationTimeouts @{ GitControl = [TimeSpan]::Zero } } | Should -Throw
            { New-CgrOperationContext -OperationTimeouts @{ GitControl = [System.Threading.Timeout]::InfiniteTimeSpan } } | Should -Throw
            { New-CgrOperationContext -OperationTimeouts @{ Unknown = [TimeSpan]::FromSeconds(1) } } | Should -Throw
        }
    }

    It 'passes invocation-local controls through Git without leaking into nested contexts' {
        InModuleScope CopyGitHubRepo {
            $source = [System.Threading.CancellationTokenSource]::new()
            try {
                $CgrOperationContext = New-CgrOperationContext -OperationTimeouts @{ GitTransfer = [TimeSpan]::FromSeconds(9) } -CancellationToken $source.Token
                $CgrOperationContext.CancellationToken.CanBeCanceled | Should -BeTrue
                Mock Invoke-CgrNativeCommand { [pscustomobject] @{ ExitCode = 0; Output = @() } }
                Invoke-CgrGitCommand -HostName github.com -ArgumentList @('clone', 'example', 'destination') | Out-Null
                Should -Invoke Invoke-CgrNativeCommand -Times 1 -Exactly -ParameterFilter {
                    $Operation -eq 'GitTransfer' -and $OperationContext.Timeouts.GitTransfer.TotalSeconds -eq 9 -and
                    $OperationContext.CancellationToken.CanBeCanceled
                }
                & {
                    $CgrOperationContext = New-CgrOperationContext
                    $CgrOperationContext.Timeouts.Count | Should -Be 0
                    (Get-CgrOperationDeadline -Operation GitTransfer -Context (Get-CgrCurrentOperationContext)).TotalMinutes | Should -Be 60
                }
                (Get-CgrOperationDeadline -Operation GitTransfer -Context (Get-CgrCurrentOperationContext)).TotalSeconds | Should -Be 9
            }
            finally { $source.Dispose() }
        }
    }

    It 'does not start a process after cancellation' {
        InModuleScope CopyGitHubRepo {
            $source = [System.Threading.CancellationTokenSource]::new()
            try {
                $source.Cancel()
                { Invoke-CgrNativeCommand -FilePath 'nonexistent-cgr-command' -CancellationToken $source.Token } |
                    Should -Throw -ErrorId 'NativeCommandCancelled,Invoke-CgrNativeCommand'
            }
            finally { $source.Dispose() }
        }
    }

    It 'prevents further GitHub read attempts when cancellation interrupts backoff' {
        InModuleScope CopyGitHubRepo {
            $source = [System.Threading.CancellationTokenSource]::new()
            try {
                $CgrOperationContext = New-CgrOperationContext -CancellationToken $source.Token
                Mock Invoke-CgrNativeCommand { [pscustomobject] @{ ExitCode = 1; Output = @(); ErrorText = 'HTTP 503' } }
                $CgrOperationContext.CancellationToken.CanBeCanceled | Should -BeTrue
                Mock Wait-CgrRetryDelay {
                    $source.Cancel()
                    $CancellationToken.ThrowIfCancellationRequested()
                }
                { Invoke-CgrGitHubApiReadRequest -ArgumentList @('api', 'repos/acme/source') } | Should -Throw
                Should -Invoke Invoke-CgrNativeCommand -Times 1 -Exactly
                Should -Invoke Wait-CgrRetryDelay -Times 1 -Exactly
            }
            finally { $source.Dispose() }
        }
    }

    It 'records unknown remote outcome after a controlled native mutation timeout' {
        InModuleScope CopyGitHubRepo {
            $powerShellPath = (Get-Command pwsh -ErrorAction Stop).Source
            $caught = $null
            try {
                Invoke-CgrNativeCommand -FilePath $powerShellPath -ArgumentList @('-NoLogo', '-NoProfile', '-Command', "[Console]::Error.WriteLine('started'); Start-Sleep -Seconds 30") -Timeout ([TimeSpan]::FromSeconds(8)) -RemoteMutation
            }
            catch { $caught = $_ }
            $caught.FullyQualifiedErrorId | Should -Match '^NativeCommandTimedOut'
            $caught.Exception.Data['RemoteOutcome'] | Should -Be 'Unknown'
            @($caught.Exception.Data['StandardError']) | Should -Contain 'started'
        }
    }

    It 'attempts to terminate a harmless child process on timeout' {
        InModuleScope CopyGitHubRepo {
            $powerShellPath = (Get-Command pwsh -ErrorAction Stop).Source
            $marker = Join-Path $TestDrive 'child-survived.txt'
            $escapedMarker = $marker.Replace("'", "''")
            $childCommand = "Start-Sleep -Seconds 14; [System.IO.File]::WriteAllText('$escapedMarker', 'survived')"
            $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($childCommand))
            $escapedPath = $powerShellPath.Replace("'", "''")
            $parentCommand = @(
                '$info = [System.Diagnostics.ProcessStartInfo]::new();'
                ('$info.FileName = ''{0}'';' -f $escapedPath)
                '$info.UseShellExecute = $false;'
                '[void] $info.ArgumentList.Add(''-NoProfile'');'
                '[void] $info.ArgumentList.Add(''-EncodedCommand'');'
                ('[void] $info.ArgumentList.Add(''{0}'');' -f $encoded)
                '$child = [System.Diagnostics.Process]::Start($info);'
                '[Console]::WriteLine(''child-started''); Start-Sleep -Seconds 30'
            ) -join ' '
            $caught = $null
            try {
                Invoke-CgrNativeCommand -FilePath $powerShellPath -ArgumentList @('-NoLogo', '-NoProfile', '-Command', $parentCommand) -Timeout ([TimeSpan]::FromSeconds(9))
            }
            catch { $caught = $_ }
            $caught.FullyQualifiedErrorId | Should -Match '^NativeCommandTimedOut'
            @($caught.Exception.Data['StandardOutput']) | Should -Contain 'child-started'
            Start-Sleep -Seconds 15
            Test-Path -LiteralPath $marker | Should -BeFalse
        }
    }
}
