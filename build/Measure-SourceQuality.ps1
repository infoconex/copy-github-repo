#requires -Version 7.4
<#
.SYNOPSIS
Measures tracked PowerShell source and optionally records existing Pester evidence.
.DESCRIPTION
Reports separate module, bootstrap, build and test scopes. Test evidence must be
explicitly associated with the checked-out commit by the caller. This tool does
not run tests or enforce quality thresholds.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $OutputPath,

    [string] $RepositoryPath = (Split-Path -Parent $PSScriptRoot),

    [string] $TestResultsDirectory,

    [string] $EvidenceCommit,

    [switch] $RequireCoverage
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Get-CgrPowerShellSourceMeasurement.ps1')
. (Join-Path $PSScriptRoot 'Get-CgrPesterRunEvidence.ps1')

$root = (Resolve-Path -LiteralPath $RepositoryPath).Path
$head = [string] (& git -C $root rev-parse HEAD)
if ($LASTEXITCODE -ne 0 -or $head -notmatch '^[0-9a-f]{40}$') {
    throw 'A Git checkout with an exact commit is required.'
}

$changes = @(& git -C $root status --porcelain --untracked-files=no)
if ($LASTEXITCODE -ne 0 -or $changes.Count -gt 0) {
    throw 'Tracked files must match the measured commit.'
}

$trackedPaths = @(& git -C $root ls-files -- '*.ps1' '*.psm1')
if ($LASTEXITCODE -ne 0) {
    throw 'Unable to enumerate tracked PowerShell files.'
}

$boundaries = @(
    'Invoke-CgrNativeCommand'
    'Invoke-CgrGitCommand'
    'Invoke-CgrGitHubApiReadRequest'
    'Invoke-CgrGitHubApiMutation'
    'Get-CgrGitHubApi'
    'Get-CgrGitHubApiOptional'
)
$paths = [string[]] @(
    $trackedPaths | Where-Object {
        $_ -match '^(src/CopyGitHubRepo/|build/|tests/|[^/]+\.ps1$)'
    }
)
[Array]::Sort($paths, [StringComparer]::Ordinal)
$files = @(
    foreach ($path in $paths) {
        $scope = if ($path -eq 'src/CopyGitHubRepo/CopyGitHubRepo.psm1' -or $path -notmatch '/') {
            'Bootstrap'
        }
        elseif ($path -like 'src/CopyGitHubRepo/*') {
            'Module'
        }
        elseif ($path -like 'build/*') {
            'Build'
        }
        else {
            'Tests'
        }

        $text = [System.IO.File]::ReadAllText((Join-Path $root $path))
        $measurement = Get-CgrPowerShellSourceMeasurement -Text $text -Path $path -BoundaryCommands $boundaries
        [pscustomobject] @{
            Scope = $scope
            Measurement = $measurement
        }
    }
)

$scopes = @(
    foreach ($scope in @('Module', 'Bootstrap', 'Build', 'Tests')) {
        $members = @($files | Where-Object Scope -EQ $scope)
        $totals = [ordered] @{
            Scope = $scope
            Files = $members.Count
            PhysicalLines = 0
            NonblankLines = 0
            CodeLines = 0
            CommentLines = 0
            CommentOnlyLines = 0
            MixedLines = 0
            Functions = 0
            BoundaryCalls = 0
        }
        foreach ($member in $members) {
            foreach ($metric in @('PhysicalLines', 'NonblankLines', 'CodeLines', 'CommentLines', 'CommentOnlyLines', 'MixedLines')) {
                $totals[$metric] += $member.Measurement.$metric
            }
            $totals.Functions += @($member.Measurement.Functions).Count
            $totals.BoundaryCalls += @($member.Measurement.BoundaryCalls).Count
        }
        [pscustomobject] $totals
    }
)

$testEvidence = @()
$coverage = $null
$pesterVersion = $null
if ($TestResultsDirectory) {
    if ($EvidenceCommit -ne $head) {
        throw 'The supplied test evidence commit must match the checked-out commit.'
    }

    $dependencies = Import-PowerShellDataFile -LiteralPath (Join-Path $root 'build/DevelopmentDependencies.psd1')
    Import-Module Pester -RequiredVersion $dependencies.Pester -ErrorAction Stop
    $pesterVersion = (Get-Module Pester).Version.ToString()
    $testEvidence = @(
        foreach ($category in @('Unit', 'Integration', 'Contract')) {
            $reportPath = Join-Path $TestResultsDirectory ('test-results-{0}.xml' -f $category.ToLowerInvariant())
            Get-CgrPesterRunEvidence -Path $reportPath -Category $category
        }
    )

    $coveragePath = Join-Path $TestResultsDirectory 'coverage-summary.json'
    if (Test-Path -LiteralPath $coveragePath -PathType Leaf) {
        $summary = Get-Content -LiteralPath $coveragePath -Raw | ConvertFrom-Json
        if ($summary.CommandsAnalyzed -le 0 -or
            $summary.CoveredCommands + $summary.MissedCommands -ne $summary.CommandsAnalyzed) {
            throw 'The coverage summary has inconsistent command counts.'
        }
        $coverage = [pscustomobject] @{
            Metric = 'Pester JaCoCo instruction command coverage'
            Percent = $summary.CoveragePercent
            CoveredCommands = $summary.CoveredCommands
            MissedCommands = $summary.MissedCommands
            CommandsAnalyzed = $summary.CommandsAnalyzed
            ExistingMinimumPercent = $summary.MinimumCoveragePercent
        }
    }
    elseif ($RequireCoverage) {
        throw 'The required aggregate coverage summary was not found.'
    }
}
elseif ($EvidenceCommit -or $RequireCoverage) {
    throw 'A test results directory is required when providing evidence options.'
}

$finalHead = [string] (& git -C $root rev-parse HEAD)
if ($LASTEXITCODE -ne 0 -or $finalHead -ne $head) {
    throw 'The checked-out commit changed during measurement.'
}
$finalChanges = @(& git -C $root status --porcelain --untracked-files=no)
if ($LASTEXITCODE -ne 0 -or $finalChanges.Count -gt 0) {
    throw 'Tracked files changed during measurement.'
}

$report = [ordered] @{
    SchemaVersion = 1
    Commit = $head
    PowerShellVersion = $PSVersionTable.PSVersion.ToString()
    OperatingSystem = [System.Runtime.InteropServices.RuntimeInformation]::OSDescription
    PesterVersion = $pesterVersion
    EvidenceCommit = $EvidenceCommit
    EvidenceProvenance = 'Caller associates categorized Pester reports with the measured checkout.'
    BoundaryCommands = $boundaries
    Scopes = $scopes
    Files = $files
    TestResults = $testEvidence
    Coverage = $coverage
}
$report | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $OutputPath -Encoding utf8NoBOM
Write-Output ('Source quality evidence: {0}; commit={1}; PowerShell={2}; Pester={3}' -f
    $OutputPath, $head, $report.PowerShellVersion, $pesterVersion)
$scopes | Format-Table -AutoSize | Out-String | Write-Output
$testEvidence | Format-Table -AutoSize | Out-String | Write-Output
if ($null -ne $coverage) {
    Write-Output ('Coverage evidence: {0}% ({1}/{2} commands).' -f
        $coverage.Percent, $coverage.CoveredCommands, $coverage.CommandsAnalyzed)
}
