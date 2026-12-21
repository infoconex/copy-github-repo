#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $RepositoryRoot,
    [Parameter(Mandatory)] [string] $OutputPath
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $RepositoryRoot).Path
$head = [string] (git --no-optional-locks -C $root rev-parse HEAD)
if ($LASTEXITCODE -ne 0 -or $head -ne 'abf580a4bb6afcb08079505362d251b8b994a668') { throw 'Baseline SHA mismatch.' }
$functions = [System.Collections.Generic.List[object]]::new()
$calls = [System.Collections.Generic.List[object]]::new()
$files = [System.Collections.Generic.List[object]]::new()
$boundaries = @('Invoke-CgrNativeCommand','Invoke-CgrGitCommand','Invoke-CgrGitHubApiReadRequest','Invoke-CgrGitHubApiMutation','Get-CgrGitHubApi','Get-CgrGitHubApiOptional')
foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $root 'src/CopyGitHubRepo') -Recurse -File | Where-Object Extension -In '.ps1','.psm1' | Sort-Object FullName)) {
    $path = [System.IO.Path]::GetRelativePath($root,$file.FullName).Replace('\','/')
    $lines = @(Get-Content -LiteralPath $file.FullName)
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref] $tokens,[ref] $errors)
    if ($errors.Count -ne 0) { throw "Parse failure: $path" }
    $files.Add([pscustomobject] @{ Path = $path; PhysicalLines = $lines.Count; NonblankLines = @($lines | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count })
    foreach ($fn in @($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst]},$true))) {
        $paramCount = if ($fn.Body.ParamBlock) { @($fn.Body.ParamBlock.Parameters).Count } else { @($fn.Parameters | Where-Object { $null -ne $_ }).Count }
        $functions.Add([pscustomobject] @{ Path = $path; Name = $fn.Name; StartLine = $fn.Extent.StartLineNumber; PhysicalExtentLines = $fn.Extent.EndLineNumber - $fn.Extent.StartLineNumber + 1; ParameterCount = $paramCount })
    }
    foreach ($command in @($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.CommandAst]},$true))) {
        $name = $command.GetCommandName()
        if ($name -notin $boundaries) { continue }
        $parameters = @($command.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } | ForEach-Object ParameterName)
        $calls.Add([pscustomobject] @{ Path = $path; Line = $command.Extent.StartLineNumber; Command = $name; ExplicitParameters = $parameters })
    }
}
$adapters = @(foreach ($name in @('Get-CgrGitHubApi.ps1','Get-CgrGitHubApiOptional.ps1','Invoke-CgrGitHubApiReadRequest.ps1','Invoke-CgrGitHubApiMutation.ps1')) {
    $text = Get-Content -LiteralPath (Join-Path $root "src/CopyGitHubRepo/Private/GitHub/$name") -Raw
    [pscustomobject] @{ File = $name; ContainsApiVersionHeaderLiteral = $text -match '(?i)X-GitHub-Api-Version' }
})
$report = [ordered] @{
    SchemaVersion = 1; BaselineCommit = $head; PowerShellVersion = $PSVersionTable.PSVersion.ToString()
    Scope = 'src/CopyGitHubRepo .ps1 and .psm1 only'
    Interpretation = 'AST function extents and explicit static call sites are observations, not cyclomatic complexity, coverage, dynamic call graph, or defect proof. API header literal absence is not wire-level evidence.'
    FileCount = $files.Count; FunctionCount = $functions.Count
    PhysicalLines = ($files | Measure-Object PhysicalLines -Sum).Sum
    NonblankLines = ($files | Measure-Object NonblankLines -Sum).Sum
    BoundaryCallCount = $calls.Count
    Files = @($files); Functions = @($functions | Sort-Object PhysicalExtentLines -Descending); BoundaryCalls = @($calls)
    ApiAdapterHeaderLiteralObservations = $adapters
}
$report | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $OutputPath -Encoding utf8NoBOM
Write-Host "Structure: files=$($report.FileCount); functions=$($report.FunctionCount); physicalLines=$($report.PhysicalLines); nonblankLines=$($report.NonblankLines); boundaryCalls=$($report.BoundaryCallCount)"
$report.Functions | Select-Object -First 10 Name,PhysicalExtentLines,ParameterCount | Format-Table -AutoSize | Out-Host
$report.ApiAdapterHeaderLiteralObservations | Format-Table -AutoSize | Out-Host
