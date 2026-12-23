BeforeAll {
    $repositoryRoot = Split-Path -Parent $PSScriptRoot
    $modulePath = Join-Path $repositoryRoot 'src/CopyGitHubRepo/CopyGitHubRepo.psd1'
    Import-Module $modulePath -Force
    $script:gh = Get-Command gh -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
}

Describe 'GitHub CLI compatibility with a local HTTP fixture' {
    It 'supports paginated slurped reads and explicit version headers without contacting GitHub' {
        if ($null -eq $script:gh) {
            if ($env:GITHUB_ACTIONS -eq 'true') {
                throw 'GitHub CLI is required to qualify the hosted runner.'
            }
            Set-ItResult -Skipped -Because 'GitHub CLI is unavailable in this local test environment.'
            return
        }
        $ghPath = $script:gh.Source
        $version = (& $ghPath --version | Select-Object -First 1)
        $version | Should -Match '^gh version '

        foreach ($explicit in @($false, $true)) {
            $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
            $process = $null
            try {
                $listener.Start()
                $port = ([System.Net.IPEndPoint] $listener.LocalEndpoint).Port
                $start = [System.Diagnostics.ProcessStartInfo]::new($ghPath)
                $start.UseShellExecute = $false
                $start.RedirectStandardOutput = $true
                $start.RedirectStandardError = $true
                $start.Environment['GH_TOKEN'] = 'synthetic-local-fixture'
                $start.Environment['GH_ENTERPRISE_TOKEN'] = 'synthetic-local-fixture'
                $start.Environment['GITHUB_TOKEN'] = 'synthetic-local-fixture'
                $start.Environment['GITHUB_ENTERPRISE_TOKEN'] = 'synthetic-local-fixture'
                $start.Environment['GH_HOST'] = 'github.com'
                $start.Environment['GH_CONFIG_DIR'] = $TestDrive
                $start.Environment['GH_PROMPT_DISABLED'] = '1'
                $start.Environment['GH_NO_UPDATE_NOTIFIER'] = '1'
                $start.Environment['NO_PROXY'] = '127.0.0.1,localhost'
                $start.Environment['no_proxy'] = '127.0.0.1,localhost'
                foreach ($name in @('HTTP_PROXY', 'HTTPS_PROXY', 'http_proxy', 'https_proxy', 'ALL_PROXY', 'all_proxy')) {
                    $start.Environment[$name] = 'http://127.0.0.1:1'
                }

                foreach ($argument in @('api', '--hostname', 'github.com', '--paginate', '--slurp')) {
                    $start.ArgumentList.Add($argument)
                }
                if ($explicit) {
                    $start.ArgumentList.Add('--include')
                    $start.ArgumentList.Add('--header')
                    $start.ArgumentList.Add('X-GitHub-Api-Version: 2026-03-10')
                }
                $start.ArgumentList.Add("http://127.0.0.1:$port/page1")
                $process = [System.Diagnostics.Process]::Start($start)

                for ($page = 1; $page -le 2; $page++) {
                    $pending = $listener.AcceptTcpClientAsync()
                    $timer = [System.Diagnostics.Stopwatch]::StartNew()
                    while (-not $pending.IsCompleted -and -not $process.HasExited -and $timer.ElapsedMilliseconds -lt 15000) {
                        Start-Sleep -Milliseconds 25
                    }
                    if (-not $pending.IsCompleted) {
                        throw "GitHub CLI did not reach the local fixture for page $page."
                    }

                    $client = $pending.GetAwaiter().GetResult()
                    try {
                        $stream = $client.GetStream()
                        $stream.ReadTimeout = 15000
                        $reader = [System.IO.StreamReader]::new($stream, [System.Text.Encoding]::ASCII, $false, 1024, $true)
                        $versionHeader = $null
                        while ($null -ne ($line = $reader.ReadLine()) -and $line.Length -gt 0) {
                            if ($line -match '^X-GitHub-Api-Version:\s*(.+)$') {
                                $versionHeader = $Matches[1].Trim()
                            }
                        }
                        if ($explicit) {
                            $versionHeader | Should -Be '2026-03-10'
                        }
                        Write-Information "$version, local page $page, explicit=$explicit, version header=$versionHeader" -InformationAction Continue

                        $newline = [string] [char] 13 + [char] 10
                        $body = '[{"id":' + $page + '}]'
                        $link = if ($page -eq 1) {
                            'Link: <http://127.0.0.1:{0}/page2>; rel="next"{1}' -f $port, $newline
                        }
                        else {
                            ''
                        }
                        $response = 'HTTP/1.1 200 OK{0}Content-Type: application/json{0}Content-Length: {1}{0}{2}Connection: close{0}{0}{3}' -f $newline, $body.Length, $link, $body
                        $bytes = [System.Text.Encoding]::ASCII.GetBytes($response)
                        $stream.Write($bytes, 0, $bytes.Length)
                        $stream.Flush()
                        $reader.Dispose()
                    }
                    finally {
                        $client.Dispose()
                    }
                }

                $process.WaitForExit(15000) | Should -BeTrue
                $process.ExitCode | Should -Be 0
                $output = $process.StandardOutput.ReadToEnd()
                if ($explicit) {
                    $httpLines = @($output -split '\r?\n')
                    $response = & (Get-Module CopyGitHubRepo) {
                        param($Lines)
                        ConvertFrom-CgrGitHubApiHttpOutput -Lines $Lines
                    } $httpLines
                    $response.HasHeaders | Should -BeTrue
                    $response.StatusCode | Should -Be 200
                    $output = $response.Body
                }
                $pages = ConvertFrom-Json -InputObject $output -NoEnumerate
                $pages.Count | Should -Be 2
                $pages[0][0].id | Should -Be 1
                $pages[1][0].id | Should -Be 2
            }
            finally {
                $listener.Stop()
                if ($null -ne $process) {
                    if (-not $process.HasExited) {
                        $process.Kill($true)
                    }
                    $process.Dispose()
                }
            }
        }
    }
}
