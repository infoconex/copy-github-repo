function Protect-CgrDiagnosticText {
    [CmdletBinding(DefaultParameterSetName = 'Text')]
    param(
        [Parameter(ParameterSetName = 'Text')]
        [AllowNull()]
        [AllowEmptyString()]
        [string] $Text,

        [Parameter(Mandatory, ParameterSetName = 'Exception')]
        [System.Exception] $Exception
    )

    if ($PSCmdlet.ParameterSetName -eq 'Exception') {
        # Flatten exception messages, not exception objects, stacks, or Data.
        $messages = [System.Collections.Generic.List[string]]::new()
        $pending = [System.Collections.Generic.Queue[System.Exception]]::new()
        $pending.Enqueue($Exception)
        while ($pending.Count -gt 0) {
            $current = $pending.Dequeue()
            if (-not [string]::IsNullOrWhiteSpace($current.Message) -and -not $messages.Contains($current.Message)) {
                $messages.Add($current.Message)
            }
            if ($current -is [System.AggregateException]) {
                foreach ($inner in $current.InnerExceptions) { $pending.Enqueue($inner) }
            }
            elseif ($current.InnerException) {
                $pending.Enqueue($current.InnerException)
            }
        }
        $Text = $messages -join [Environment]::NewLine
    }

    if ([string]::IsNullOrEmpty($Text)) {
        return $Text
    }

    # Strip complete userinfo before token replacement can obscure its delimiter.
    # Preserve the scheme, host, and path for useful troubleshooting.
    $protectedText = $Text -replace '(?i)(\b[a-z][a-z0-9+.-]*://)[^\s/\\?#"''<>@]+@', '$1[REDACTED]@'
    $patterns = @(
        '(?im)\bAuthorization["'']?\s*[:=]\s*[^\r\n]+'
        '(?i)\bBearer\s+[^ \t\r\n,;]+'
        '(?i)\bgithub_pat_[A-Za-z0-9_]{20,}\b'
        '(?i)\bgh[pousr]_[A-Za-z0-9_]{20,}\b'
    )

    foreach ($pattern in $patterns) {
        $protectedText = $protectedText -replace $pattern, '[REDACTED]'
    }

    return $protectedText
}
