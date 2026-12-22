function Protect-CgrRecoveryReportJson {
    <#
    .SYNOPSIS
    Protects credential-bearing string values in serialized recovery evidence.

    .DESCRIPTION
    Operates only on the diagnostic report copy, never the original plan, API
    data, or repository content. Decode each complete JSON string before
    applying the shared sanitizer, then encode only changed string values.
    Preserve property names, numbers, booleans, nulls, arrays, and unchanged
    identity values. This also protects nested diagnostic fields and URLs.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [string] $Json
    )

    process {
        $pattern = '(?<literal>"(?:[^"\\]|\\.)*")(?<key>\s*:)?'
        $evaluator = [System.Text.RegularExpressions.MatchEvaluator] {
            param($match)

            if ($match.Groups['key'].Success) { return $match.Value }
            # JSON strings may contain escaped quotes, slashes, or line breaks.
            $value = [System.Text.Json.JsonSerializer]::Deserialize[string]($match.Groups['literal'].Value)
            $protected = Protect-CgrDiagnosticText -Text $value
            if ($protected -ceq $value) { return $match.Value }
            return ConvertTo-Json -InputObject ([string] $protected) -Compress
        }

        return [regex]::Replace($Json, $pattern, $evaluator)
    }
}
