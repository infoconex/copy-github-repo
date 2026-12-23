#requires -Version 7.4
<#
.SYNOPSIS
Compares PowerShell AST measurements for the activity presentation boundary.
.DESCRIPTION
The baseline stores the exact source at the recorded commit. The candidate is
read from the supplied checkout. Counts describe static scope access and source
structure. They do not measure runtime concurrency or cyclomatic complexity.
#>
[CmdletBinding()]
param(
    [string] $RepositoryPath = (Split-Path -Parent $PSScriptRoot),
    [string] $BaselinePath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'investigation/case-009/activity-state-baseline.json')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Get-CgrPowerShellSourceMeasurement.ps1')

$baseline = Get-Content -LiteralPath $BaselinePath -Raw | ConvertFrom-Json -Depth 20
$measure = {
    param([string] $Text, [string] $Path)

    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, $Path, [ref] $tokens, [ref] $errors)
    if (@($errors).Count -gt 0) { throw "Cannot measure invalid PowerShell source '$Path'." }
    $structure = Get-CgrPowerShellSourceMeasurement -Text $Text -Path $Path
    $variables = @($ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.VariablePath.IsScript
            }, $true))
    $commands = @($ast.FindAll({
                param($node)
                if ($node -isnot [System.Management.Automation.Language.CommandAst] -or
                    $node.GetCommandName() -notin @('Get-Variable', 'Set-Variable', 'Remove-Variable')) { return $false }
                $elements = $node.CommandElements
                for ($index = 1; $index -lt $elements.Count - 1; $index++) {
                    if ($elements[$index] -is [System.Management.Automation.Language.CommandParameterAst] -and
                        $elements[$index].ParameterName -eq 'Scope' -and
                        $elements[$index + 1] -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                        $elements[$index + 1].Value -eq 'Script') { return $true }
                }
                return $false
            }, $true))
    [pscustomobject] @{
        Path = $Path
        PhysicalLines = $structure.PhysicalLines
        CodeLines = $structure.CodeLines
        FunctionDefinitions = @($structure.Functions).Count
        Parameters = [int] (@($structure.Functions | Measure-Object -Property ParameterCount -Sum)[0].Sum)
        ScriptScopedVariables = $variables.Count
        ScriptScopedVariableCommands = $commands.Count
        ScriptScopedReferences = $variables.Count + $commands.Count
    }
}

$before = @()
$after = @()
foreach ($file in $baseline.Files) {
    $before += & $measure -Text $file.Source -Path $file.Path
    $candidatePath = Join-Path $RepositoryPath $file.Path
    $after += & $measure -Text (Get-Content -LiteralPath $candidatePath -Raw) -Path $file.Path
}

[pscustomobject] @{
    BaselineCommit = $baseline.Commit
    Scope = 'Wizard activity presentation'
    Before = $before
    After = $after
    BeforeScriptScopedReferences = [int] (@($before | Measure-Object -Property ScriptScopedReferences -Sum)[0].Sum)
    AfterScriptScopedReferences = [int] (@($after | Measure-Object -Property ScriptScopedReferences -Sum)[0].Sum)
}
