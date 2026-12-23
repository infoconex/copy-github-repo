function Get-CgrPowerShellSourceMeasurement {
    <#
    .SYNOPSIS
    Measures PowerShell source using parser tokens and static AST nodes.
    .DESCRIPTION
    Counts physical, nonblank, code and comment lines independently. Mixed lines
    count as both code and comment. Dynamic command names are excluded from the
    selected boundary inventory.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Text,

        [Parameter(Mandatory)]
        [string] $Path,

        [string[]] $BoundaryCommands = @()
    )

    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, $Path, [ref] $tokens, [ref] $parseErrors)
    if (@($parseErrors).Count -gt 0) {
        throw "Cannot measure '$Path' because it contains PowerShell parse errors."
    }

    $lines = @()
    if ($Text.Length -gt 0) {
        $lines = @([regex]::Split($Text, '\r\n|\n|\r'))
        if ($Text -match '(\r\n|\n|\r)$') {
            $lines = @($lines[0..($lines.Count - 2)])
        }
    }

    $codeLines = [System.Collections.Generic.HashSet[int]]::new()
    $commentLines = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($token in $tokens) {
        if ($token.Kind -in @('NewLine', 'EndOfInput')) {
            continue
        }

        $target = $codeLines
        if ($token.Kind -eq 'Comment') {
            $target = $commentLines
        }
        $tokenLines = [regex]::Split($token.Extent.Text, '\r\n|\n|\r')
        for ($index = 0; $index -lt $tokenLines.Count; $index++) {
            if (-not [string]::IsNullOrWhiteSpace($tokenLines[$index])) {
                $null = $target.Add($token.Extent.StartLineNumber + $index)
            }
        }
    }

    $functions = @(
        foreach ($functionAst in $ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
                }, $true)) {
            $parameterCount = if ($null -ne $functionAst.Body.ParamBlock) {
                @($functionAst.Body.ParamBlock.Parameters).Count
            }
            else {
                @($functionAst.Parameters | Where-Object { $null -ne $_ }).Count
            }

            [pscustomobject] @{
                Name = $functionAst.Name
                StartLine = $functionAst.Extent.StartLineNumber
                EndLine = $functionAst.Extent.EndLineNumber
                PhysicalExtentLines = $functionAst.Extent.EndLineNumber - $functionAst.Extent.StartLineNumber + 1
                ParameterCount = $parameterCount
            }
        }
    )

    $calls = @(
        foreach ($commandAst in $ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.CommandAst]
                }, $true)) {
            $name = $commandAst.GetCommandName()
            if ($null -ne $name -and $name -in $BoundaryCommands) {
                [pscustomobject] @{
                    Command = $name
                    Line = $commandAst.Extent.StartLineNumber
                }
            }
        }
    )

    $mixedCount = 0
    foreach ($line in $commentLines) {
        if ($codeLines.Contains($line)) {
            $mixedCount++
        }
    }

    [pscustomobject] @{
        Path = $Path
        PhysicalLines = $lines.Count
        NonblankLines = @($lines | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count
        CodeLines = $codeLines.Count
        CommentLines = $commentLines.Count
        CommentOnlyLines = $commentLines.Count - $mixedCount
        MixedLines = $mixedCount
        Functions = $functions
        BoundaryCalls = $calls
    }
}
