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
        $state = @{ SensitiveValue = $false }
        $evaluator = [System.Text.RegularExpressions.MatchEvaluator] {
            param($Match)

            $literal = $Match.Groups['literal'].Value
            if ($Match.Groups['key'].Success) {
                $key = [System.Text.Json.JsonSerializer]::Deserialize[string]($literal)
                $state.SensitiveValue = $key -in @('Authorization', 'Proxy-Authorization')
                return $Match.Value
            }
            if ($state.SensitiveValue) {
                $state.SensitiveValue = $false
                return ConvertTo-Json -InputObject '[REDACTED]' -Compress
            }
            # JSON strings may contain escaped quotes, slashes, or line breaks.
            $value = [System.Text.Json.JsonSerializer]::Deserialize[string]($literal)
            $protected = Protect-CgrDiagnosticText -Text $value
            if ($protected -ceq $value) { return $Match.Value }
            return ConvertTo-Json -InputObject ([string] $protected) -Compress
        }

        return [regex]::Replace($Json, $pattern, $evaluator)
    }
}
