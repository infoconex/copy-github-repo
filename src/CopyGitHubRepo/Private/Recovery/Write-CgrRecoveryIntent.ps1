function Write-CgrRecoveryIntent {
    <#
    .SYNOPSIS
    Persists recovery intent through a flushed, same-directory file replacement.

    .DESCRIPTION
    Creates the initial file exclusively and replaces subsequent snapshots
    atomically. A failed write prevents the caller from starting the next
    mutation. The previous complete snapshot remains available on failure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [psobject] $Record,
        [switch] $CreateNew
    )

    $temporaryPath = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    $createdTemporary = $false
    try {
        $parent = [System.IO.Path]::GetDirectoryName($Path)
        [System.IO.Directory]::CreateDirectory($parent) | Out-Null
        $json = $Record | ConvertTo-Json -Depth 30
        $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes($json)
        $stream = [System.IO.FileStream]::new(
            $temporaryPath,
            [System.IO.FileMode]::CreateNew,
            [System.IO.FileAccess]::Write,
            [System.IO.FileShare]::None,
            4096,
            [System.IO.FileOptions]::WriteThrough
        )
        $createdTemporary = $true
        try {
            $stream.Write($bytes, 0, $bytes.Length)
            $stream.Flush($true)
        }
        finally { $stream.Dispose() }

        [System.IO.File]::Move($temporaryPath, $Path, (-not $CreateNew))
        $createdTemporary = $false
    }
    catch {
        $message = "Unable to persist mandatory recovery intent. $(Protect-CgrDiagnosticText -Exception $_.Exception)"
        $exception = [System.IO.IOException]::new($message)
        $errorRecord = [System.Management.Automation.ErrorRecord]::new(
            $exception, 'RecoveryIntentWriteFailed', [System.Management.Automation.ErrorCategory]::WriteError, $null
        )
        $PSCmdlet.ThrowTerminatingError($errorRecord)
    }
    finally {
        if ($createdTemporary) {
            try { [System.IO.File]::Delete($temporaryPath) }
            catch { Write-Verbose 'Unable to remove the temporary recovery intent file.' }
        }
    }
}
