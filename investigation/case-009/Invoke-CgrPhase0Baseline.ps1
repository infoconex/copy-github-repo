#requires -Version 7.4
<#
.SYNOPSIS
Runs the external Phase 0 investigation probes without modifying GitHub.
.DESCRIPTION
Verifies the local checkout and pinned Pester version, runs the draft probe
suite, and retains revision-specific evidence outside the checkout. A failing
probe is not automatically classified as a reproduced defect.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $RepositoryRoot,

    [Parameter(Mandatory)]
    [string] $EvidenceDirectory,

    [ValidatePattern('^[0-9a-fA-F]{40}$')]
    [string] $ExpectedCommit = 'abf580a4bb6afcb08079505362d251b8b994a668',

    [version] $PesterVersion = '6.2.0'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-CgrProbeGitRead {
    param([string[]] $Arguments)
    $output = & git --no-optional-locks -C $script:checkout @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Git read failed: $($Arguments -join ' '), exit code $LASTEXITCODE."
    }
    return $output
}

function Get-CgrProbeProperty {
    param([object] $InputObject, [string] $Name)
    if ($null -ne $InputObject) {
        $property = $InputObject.PSObject.Properties[$Name]
        if ($null -ne $property) { return $property.Value }
    }
    return $null
}

$script:checkout = (Resolve-Path -LiteralPath $RepositoryRoot).Path
$gitRoot = [string] (Invoke-CgrProbeGitRead -Arguments @('rev-parse', '--show-toplevel'))
if ([System.IO.Path]::GetFullPath($gitRoot) -ne [System.IO.Path]::GetFullPath($script:checkout)) {
    throw 'RepositoryRoot must be the root of the local checkout.'
}
$head = [string] (Invoke-CgrProbeGitRead -Arguments @('rev-parse', 'HEAD'))
if ($head -ne $ExpectedCommit) { throw "HEAD $head does not match expected commit $ExpectedCommit." }
$before = @(Invoke-CgrProbeGitRead -Arguments @('status', '--porcelain=v1', '--untracked-files=all'))
if ($before.Count -ne 0) { throw 'Checkout is not clean. Use a dedicated clean checkout without discarding existing work.' }

$modulePath = Join-Path $script:checkout 'src/CopyGitHubRepo/CopyGitHubRepo.psd1'
$installerPath = Join-Path $script:checkout 'install.ps1'
if (-not (Test-Path -LiteralPath $modulePath -PathType Leaf) -or -not (Test-Path -LiteralPath $installerPath -PathType Leaf)) {
    throw 'Expected module manifest or installer not found.'
}
$moduleVersion = (Import-PowerShellDataFile -LiteralPath $modulePath).ModuleVersion
$suite = Join-Path $PSScriptRoot 'Cgr-Phase0-DefectDemonstrations.Tests.ps1'
if (-not (Test-Path -LiteralPath $suite -PathType Leaf)) { throw 'Probe suite is missing.' }

# No automatic installation or network activity.
if (-not (Get-Module -ListAvailable -Name Pester | Where-Object Version -EQ $PesterVersion)) {
    throw "Pester $PesterVersion is required. Install it using the repository's approved dependency procedure before running this script."
}
if (Get-Module Pester | Where-Object Version -NE $PesterVersion) {
    throw 'An incompatible Pester version is already loaded. Start a fresh pwsh session.'
}
Import-Module Pester -RequiredVersion $PesterVersion -ErrorAction Stop
if ((Get-Module Pester).Version -ne $PesterVersion) { throw 'Pester version could not be verified.' }

# Parse both external scripts before running any probes.
foreach ($scriptPath in @($suite, $PSCommandPath)) {
    $tokens = $null
    $parseErrors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref] $tokens, [ref] $parseErrors)
    if ($parseErrors.Count -gt 0) { throw "Parse failure in ${scriptPath}: $($parseErrors -join '; ')" }
}

$evidence = [System.IO.Path]::GetFullPath($EvidenceDirectory)
$root = [System.IO.Path]::TrimEndingDirectorySeparator([System.IO.Path]::GetFullPath($script:checkout))
$comparison = if ($IsWindows -or $IsMacOS) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
if ($evidence.Equals($root, $comparison) -or $evidence.StartsWith($root + [System.IO.Path]::DirectorySeparatorChar, $comparison)) {
    throw 'EvidenceDirectory must be outside the checkout.'
}
if (Test-Path -LiteralPath $evidence) { throw 'EvidenceDirectory must not already exist; use a fresh directory.' }
$parent = Split-Path -Parent $evidence
if (-not (Test-Path -LiteralPath $parent -PathType Container)) { throw 'The evidence parent directory must already exist.' }
# Reject link/reparse-point ancestors, not just a linked final path.
$ancestor = Get-Item -LiteralPath $parent -Force
while ($null -ne $ancestor) {
    if (($ancestor.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Evidence path has a linked ancestor.' }
    $ancestor = $ancestor.Parent
}
$null = New-Item -ItemType Directory -Path $evidence
$xmlPath = Join-Path $evidence 'pester-results.xml'
$suiteHash = (Get-FileHash -LiteralPath $suite -Algorithm SHA256).Hash
$runnerHash = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash
$started = [DateTimeOffset]::UtcNow
$priorRoot = [Environment]::GetEnvironmentVariable('CGR_REPO_ROOT', 'Process')
$result = $null
$executionError = $null
$postflightError = $null
$after = @()
$finalHead = $null

try {
    $env:CGR_REPO_ROOT = $script:checkout
    $configuration = New-PesterConfiguration
    $configuration.Run.Path = @($suite)
    $configuration.Run.PassThru = $true
    $configuration.Run.Exit = $false
    $configuration.TestResult.Enabled = $true
    $configuration.TestResult.OutputPath = $xmlPath
    $configuration.TestResult.OutputFormat = 'NUnitXml'
    $configuration.Output.Verbosity = 'Detailed'
    $result = Invoke-Pester -Configuration $configuration
}
catch { $executionError = $_.Exception.Message }
finally {
    [Environment]::SetEnvironmentVariable('CGR_REPO_ROOT', $priorRoot, 'Process')
    try {
        $finalHead = [string] (Invoke-CgrProbeGitRead -Arguments @('rev-parse', 'HEAD'))
        $after = @(Invoke-CgrProbeGitRead -Arguments @('status', '--porcelain=v1', '--untracked-files=all'))
    }
    catch { $postflightError = $_.Exception.Message }
}

$records = @(
    foreach ($test in @(Get-CgrProbeProperty -InputObject $result -Name 'Tests')) {
        if ($null -eq $test) { continue }
        [ordered] @{
            Name = Get-CgrProbeProperty -InputObject $test -Name 'ExpandedName'
            TestName = Get-CgrProbeProperty -InputObject $test -Name 'Name'
            Result = [string] (Get-CgrProbeProperty -InputObject $test -Name 'Result')
            Errors = @(
                foreach ($err in @(Get-CgrProbeProperty -InputObject $test -Name 'ErrorRecord')) {
                    if ($null -eq $err) { continue }
                    [ordered] @{
                        ErrorId = Get-CgrProbeProperty -InputObject $err -Name 'FullyQualifiedErrorId'
                        Message = [string] $err
                        Position = Get-CgrProbeProperty -InputObject (Get-CgrProbeProperty -InputObject $err -Name 'InvocationInfo') -Name 'PositionMessage'
                    }
                }
            )
            Disposition = 'RequiresReview'
        }
    }
)
$expectedProbeCount = 11
$passedCount = Get-CgrProbeProperty -InputObject $result -Name 'PassedCount'
$failedCount = Get-CgrProbeProperty -InputObject $result -Name 'FailedCount'
$executedAllProbes = ($null -ne $result -and ($passedCount + $failedCount) -eq $expectedProbeCount)
$xmlHash = if (Test-Path -LiteralPath $xmlPath -PathType Leaf) { (Get-FileHash -LiteralPath $xmlPath -Algorithm SHA256).Hash } else { $null }
$summary = [ordered] @{
    SchemaVersion = 1
    Commit = $head
    FinalCommit = $finalHead
    ModuleVersion = $moduleVersion
    PowerShellVersion = $PSVersionTable.PSVersion.ToString()
    OperatingSystem = [System.Runtime.InteropServices.RuntimeInformation]::OSDescription
    PesterVersion = $PesterVersion.ToString()
    SuiteSha256 = $suiteHash
    RunnerSha256 = $runnerHash
    StartedUtc = $started.ToString('o')
    CompletedUtc = [DateTimeOffset]::UtcNow.ToString('o')
    ExpectedProbeCount = $expectedProbeCount
    AllProbesPassedOrFailed = $executedAllProbes
    TotalCount = Get-CgrProbeProperty -InputObject $result -Name 'TotalCount'
    PassedCount = Get-CgrProbeProperty -InputObject $result -Name 'PassedCount'
    FailedCount = Get-CgrProbeProperty -InputObject $result -Name 'FailedCount'
    SkippedCount = Get-CgrProbeProperty -InputObject $result -Name 'SkippedCount'
    PesterResult = Get-CgrProbeProperty -InputObject $result -Name 'Result'
    ExecutionError = $executionError
    PostflightError = $postflightError
    CheckoutCleanAndUnchanged = ($null -eq $postflightError -and $finalHead -eq $head -and $after.Count -eq 0)
    CheckoutStatusAfter = $after
    NUnitXmlSha256 = $xmlHash
    Tests = $records
    QualificationDisposition = 'RequiresManualReview'
}
$summaryPath = Join-Path $evidence 'summary.json'
$summary | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $summaryPath -Encoding utf8NoBOM
Write-Host "Investigation evidence: $summaryPath"
if ($null -ne $executionError -or $null -eq $result -or $null -eq $xmlHash -or -not $summary.CheckoutCleanAndUnchanged -or -not $executedAllProbes) {
    throw 'Probe execution or evidence postflight was incomplete. Inspect the retained summary.'
}
# A completed red run is not release qualification, nor is a green run proof of a defect.
[pscustomobject] $summary
