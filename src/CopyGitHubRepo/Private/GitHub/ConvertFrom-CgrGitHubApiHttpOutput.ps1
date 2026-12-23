function ConvertFrom-CgrGitHubApiHttpOutput {
    <#
    .SYNOPSIS
    Separates gh response headers from body output, including paginated responses.
    #>
    [CmdletBinding()]
    param([AllowEmptyCollection()] [string[]] $Lines = @())

    $text = $Lines -join [Environment]::NewLine
    $pattern = [regex]::new('HTTP/[0-9.]+[ \t]+(?<status>[0-9]{3})[^\r\n]*\r?\n(?<headers>(?:[A-Za-z0-9-]+:[^\r\n]*\r?\n)*)\r?\n')
    $matchesFound = $pattern.Matches($text)
    $statusCode = 0
    $headers = @{}
    foreach ($match in $matchesFound) {
        $currentStatus = [int] $match.Groups['status'].Value
        if ($statusCode -lt 400) {
            $statusCode = $currentStatus
            $headers = @{}
            foreach ($line in ($match.Groups['headers'].Value -split '\r?\n')) {
                if ($line -match '^(?<name>Retry-After|X-RateLimit-Remaining|X-RateLimit-Reset):[ \t]*(?<value>.*)$') {
                    $headers[$Matches['name']] = $Matches['value'].Trim()
                }
            }
        }
    }

    [pscustomobject] @{
        HasHeaders = $matchesFound.Count -gt 0
        StatusCode = $statusCode
        Headers = $headers
        Body = $pattern.Replace($text, '').Trim([char[]] @([char] 13, [char] 10))
    }
}
