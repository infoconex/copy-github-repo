BeforeAll {
    $repositoryRoot = Split-Path -Parent $PSScriptRoot
    . (Join-Path $repositoryRoot 'build/Get-CgrPowerShellSourceMeasurement.ps1')
    . (Join-Path $repositoryRoot 'build/Get-CgrPesterRunEvidence.ps1')
}

Describe 'PowerShell source quality measurements' {
    It 'counts code, comments, mixed lines, functions and static calls independently' {
        $source = @(
            '# heading'
            'function Get-Sample {'
            '    param([string] $Name, [int] $Count)'
            '    Get-Thing -Name $Name # trailing'
            '    & $Name'
            '}'
            ''
            '<#'
            'comment'
            '#>'
        ) -join [char] 10
        $measurement = Get-CgrPowerShellSourceMeasurement -Text ($source + [char] 10) -Path 'sample.ps1' -BoundaryCommands @('Get-Thing')
        $measurement.PhysicalLines | Should -Be 10
        $measurement.NonblankLines | Should -Be 9
        $measurement.CodeLines | Should -Be 5
        $measurement.CommentLines | Should -Be 5
        $measurement.CommentOnlyLines | Should -Be 4
        $measurement.MixedLines | Should -Be 1
        @($measurement.Functions).Count | Should -Be 1
        $measurement.Functions[0].PhysicalExtentLines | Should -Be 5
        $measurement.Functions[0].ParameterCount | Should -Be 2
        @($measurement.BoundaryCalls).Count | Should -Be 1
        $measurement.BoundaryCalls[0].Line | Should -Be 4
    }

    It 'treats line endings consistently and rejects invalid source' {
        $source = 'function Get-Sample { $Value }'
        $lf = Get-CgrPowerShellSourceMeasurement -Text ($source + [char] 10) -Path 'lf.ps1'
        $crlf = Get-CgrPowerShellSourceMeasurement -Text ($source + [char] 13 + [char] 10) -Path 'crlf.ps1'
        $lf.PhysicalLines | Should -Be $crlf.PhysicalLines
        $lf.CodeLines | Should -Be $crlf.CodeLines
        $empty = Get-CgrPowerShellSourceMeasurement -Text '' -Path 'empty.ps1'
        $empty.PhysicalLines | Should -Be 0
        @($empty.Functions).Count | Should -Be 0
        { Get-CgrPowerShellSourceMeasurement -Text 'function {' -Path 'invalid.ps1' } | Should -Throw
    }

    It 'counts actual NUnit results and rejects unknown or empty reports' {
        $path = Join-Path $TestDrive 'results.xml'
        $xml = '<test-run><test-case result="Success"/><test-case result="Passed"/><test-case result="Failure"/><test-case result="Skipped"/><test-case result="Inconclusive"/></test-run>'
        [System.IO.File]::WriteAllText($path, $xml)
        $evidence = Get-CgrPesterRunEvidence -Path $path -Category 'Unit'
        $evidence.Total | Should -Be 5
        $evidence.Passed | Should -Be 2
        $evidence.Failed | Should -Be 1
        $evidence.Skipped | Should -Be 1
        $evidence.Inconclusive | Should -Be 1

        [System.IO.File]::WriteAllText($path, '<test-run><test-case result="Unknown"/></test-run>')
        { Get-CgrPesterRunEvidence -Path $path -Category 'Unit' } | Should -Throw
        [System.IO.File]::WriteAllText($path, '<test-run/>')
        { Get-CgrPesterRunEvidence -Path $path -Category 'Unit' } | Should -Throw
    }
}
