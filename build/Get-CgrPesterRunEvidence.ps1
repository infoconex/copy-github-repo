function Get-CgrPesterRunEvidence {
    <#
    .SYNOPSIS
    Reads actual test-case results from a Pester NUnit XML report.
    .DESCRIPTION
    Supports NUnit result names used by Pester and rejects unrecognized results
    so incomplete evidence cannot be reported as passing.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path,

        [Parameter(Mandatory)]
        [string] $Category
    )

    $settings = [System.Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
    $reader = [System.Xml.XmlReader]::Create($Path, $settings)
    try {
        $document = [System.Xml.XmlDocument]::new()
        $document.XmlResolver = $null
        $document.Load($reader)
    }
    finally {
        $reader.Dispose()
    }

    $cases = @($document.SelectNodes('//test-case'))
    if ($cases.Count -eq 0) {
        throw "No test cases were found in '$Path'."
    }

    $counts = [ordered] @{
        Category = $Category
        Total = $cases.Count
        Passed = 0
        Failed = 0
        Skipped = 0
        Inconclusive = 0
    }
    foreach ($case in $cases) {
        switch ($case.GetAttribute('result')) {
            { $_ -in @('Passed', 'Success') } { $counts.Passed++; break }
            { $_ -in @('Failed', 'Failure', 'Error') } { $counts.Failed++; break }
            { $_ -in @('Skipped', 'Ignored', 'NotRun', 'Inconclusive') } {
                if ($_ -eq 'Inconclusive') {
                    $counts.Inconclusive++
                }
                else {
                    $counts.Skipped++
                }
                break
            }
            default { throw "Unknown test-case result '$($case.GetAttribute('result'))' in '$Path'." }
        }
    }

    [pscustomobject] $counts
}
