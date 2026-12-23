BeforeAll {
    $script:repositoryRoot = Split-Path -Parent $PSScriptRoot
    $script:compatibilityPath = Join-Path $script:repositoryRoot 'docs/engineering/github-api-compatibility.md'
    $script:adapterPaths = @(
        'src/CopyGitHubRepo/Private/GitHub/Get-CgrGitHubApi.ps1'
        'src/CopyGitHubRepo/Private/GitHub/Get-CgrGitHubApiOptional.ps1'
        'src/CopyGitHubRepo/Private/GitHub/Invoke-CgrGitHubApiReadRequest.ps1'
        'src/CopyGitHubRepo/Private/GitHub/Invoke-CgrGitHubApiMutation.ps1'
    )
}

Describe 'GitHub API compatibility policy' {
    It 'documents the supported host, version lifecycle and adapter classes' {
        $policy = Get-Content -LiteralPath $script:compatibilityPath -Raw
        $policy | Should -Match 'GitHub.com'
        $policy | Should -Match '2022-11-28'
        $policy | Should -Match '2026-03-10'
        $policy | Should -Match 'Deprecation and Sunset'
        $policy | Should -Match 'Required reads'
        $policy | Should -Match 'Optional reads'
        $policy | Should -Match 'Mutations'
        $policy | Should -Match 'does not establish'
    }

    It 'characterizes the current adapter source without claiming wire headers' {
        foreach ($path in $script:adapterPaths) {
            $source = Get-Content -LiteralPath (Join-Path $script:repositoryRoot $path) -Raw
            $source | Should -Not -Match 'X-GitHub-Api-Version' -Because "a version decision must update the compatibility policy for $path"
        }

        $mutation = Get-Content -LiteralPath (Join-Path $script:repositoryRoot $script:adapterPaths[3]) -Raw
        $mutation | Should -Not -Match 'Invoke-CgrGitHubApiReadRequest'
    }
}
