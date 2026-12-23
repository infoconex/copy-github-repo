function Invoke-CgrStagedInstallation {
    <#
    .SYNOPSIS
    Stages, validates, promotes, and when needed restores a custom module installation.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Source,
        [Parameter(Mandatory)] [string] $Root,
        [Parameter(Mandatory)] [string] $Version,
        [Parameter(Mandatory)] [guid] $Guid,
        [Parameter(Mandatory)] [bool] $Replace
    )

    $moduleRoot = Join-Path $Root 'CopyGitHubRepo'
    $destination = Join-Path $moduleRoot $Version
    $lockPath = Join-Path $Root '.CopyGitHubRepo.install.lock'
    $journalPath = Join-Path $moduleRoot ".CopyGitHubRepo-$Version.install.json"
    if ((Test-CgrInstallPathWithin -Path $moduleRoot -Parent $Source) -or
        (Test-CgrInstallPathWithin -Path $Source -Parent $moduleRoot)) {
        throw "Source '$Source' and installation '$moduleRoot' must not overlap."
    }

    Assert-CgrInstallNotLink -Path $Root
    [System.IO.Directory]::CreateDirectory($Root) | Out-Null
    Assert-CgrInstallNotLink -Path $lockPath
    $lock = $null
    try {
        try {
            $lock = [System.IO.FileStream]::new($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        }
        catch [System.IO.IOException] {
            throw "Cannot acquire the installer lock '$lockPath'. Another installation may be running. $($_.Exception.Message)"
        }

        Assert-CgrInstallNotLink -Path $moduleRoot
        [System.IO.Directory]::CreateDirectory($moduleRoot) | Out-Null
        Assert-CgrInstallNotLink -Path $destination
        Assert-CgrInstallNotLink -Path $journalPath
        if ($null -ne (Get-CgrInstallItem -Path $journalPath)) {
            throw "An incomplete installation requires inspection of '$journalPath'. Preserve the paths recorded there and follow the recovery instructions in docs/security/installation-security.md."
        }

        $existing = $null -ne (Get-CgrInstallItem -Path $destination)
        if ($existing -and -not $Replace) {
            throw (ConvertTo-CgrApplicationErrorRecord -Message "CopyGitHubRepo $Version is already installed at '$destination'. Use -Force to replace that version." -ErrorId 'CopyGitHubRepo.VersionAlreadyInstalled' -TargetObject $destination)
        }

        $priorInventory = $null
        if ($existing) {
            $priorInventory = Get-CgrInstallInventory -Path $destination
            Assert-CgrInstallManifest -Path $destination -Version $Version -Guid $Guid
        }
        $sourceInventory = Get-CgrInstallInventory -Path $Source
        $id = [guid]::NewGuid().ToString('N')
        $stage = Join-Path $moduleRoot ".CopyGitHubRepo-$Version-$id.stage"
        $backup = Join-Path $moduleRoot ".CopyGitHubRepo-$Version-$id.backup"
        $rejected = Join-Path $moduleRoot ".CopyGitHubRepo-$Version-$id.rejected"
        foreach ($path in @($stage, $backup, $rejected)) {
            if ($null -ne (Get-CgrInstallItem -Path $path)) {
                throw "Unexpected installation transaction path '$path'."
            }
        }

        $stageCreated = $false
        $journalActive = $false
        $originalMoved = $false
        $promoted = $false
        $rejectedCreated = $false
        try {
            [System.IO.Directory]::CreateDirectory($stage) | Out-Null
            $stageCreated = $true
            Get-ChildItem -LiteralPath $Source -Force -ErrorAction Stop |
                Copy-Item -Destination $stage -Recurse -Force -ErrorAction Stop
            Assert-CgrInstallInventory -Expected $sourceInventory -Path $stage
            Assert-CgrInstallManifest -Path $stage -Version $Version -Guid $Guid

            $record = [ordered] @{
                SchemaVersion = 1
                OperationId = $id
                Version = $Version
                Destination = $destination
                Stage = $stage
                Backup = $(if ($existing) { $backup } else { $null })
                Rejected = $rejected
            }
            Write-CgrInstallJournal -Path $journalPath -Record $record
            $journalActive = $true

            if ($existing) {
                Assert-CgrInstallInventory -Expected $priorInventory -Path $destination
                Rename-Item -LiteralPath $destination -NewName ([System.IO.Path]::GetFileName($backup)) -Force -Confirm:$false -ErrorAction Stop
                $originalMoved = $true
            }
            Rename-Item -LiteralPath $stage -NewName ([System.IO.Path]::GetFileName($destination)) -Force -Confirm:$false -ErrorAction Stop
            $promoted = $true
            $stageCreated = $false
            Assert-CgrInstallInventory -Expected $sourceInventory -Path $destination
            Assert-CgrInstallManifest -Path $destination -Version $Version -Guid $Guid
        }
        catch {
            $failure = $_
            if ($journalActive) {
                try {
                    if ($promoted) {
                        $null = Get-CgrInstallInventory -Path $destination
                        Rename-Item -LiteralPath $destination -NewName ([System.IO.Path]::GetFileName($rejected)) -Force -Confirm:$false -ErrorAction Stop
                        $rejectedCreated = $true
                    }
                    if ($originalMoved) {
                        if ($null -ne (Get-CgrInstallItem -Path $destination)) {
                            throw "Destination '$destination' is occupied."
                        }
                        Assert-CgrInstallInventory -Expected $priorInventory -Path $backup
                        Rename-Item -LiteralPath $backup -NewName ([System.IO.Path]::GetFileName($destination)) -Force -Confirm:$false -ErrorAction Stop
                        Assert-CgrInstallInventory -Expected $priorInventory -Path $destination
                    }
                    Remove-Item -LiteralPath $journalPath -Force -Confirm:$false -ErrorAction Stop
                    $journalActive = $false
                }
                catch {
                    throw "Installation failed: $($failure.Exception.Message) Recovery also failed: $($_.Exception.Message) Preserve and inspect '$journalPath'. The recorded backup is '$backup' when a prior installation existed. Follow the recovery instructions in docs/security/installation-security.md."
                }
            }
            throw $failure
        }
        finally {
            if (-not $journalActive) {
                foreach ($path in @($(if ($stageCreated) { $stage }), $(if ($rejectedCreated) { $rejected }))) {
                    if ($null -ne $path) {
                        try {
                            $null = Get-CgrInstallInventory -Path $path
                            Remove-Item -LiteralPath $path -Recurse -Force -Confirm:$false -ErrorAction Stop
                        }
                        catch {
                            Write-Warning "Could not remove transaction directory '$path'. Inspect it before manual cleanup. $($_.Exception.Message)"
                        }
                    }
                }
            }
        }

        try {
            if ($originalMoved) {
                Assert-CgrInstallInventory -Expected $priorInventory -Path $backup
                $null = Get-CgrInstallInventory -Path $backup
                Remove-Item -LiteralPath $backup -Recurse -Force -Confirm:$false -ErrorAction Stop
            }
            Remove-Item -LiteralPath $journalPath -Force -Confirm:$false -ErrorAction Stop
        }
        catch {
            throw "The new installation at '$destination' was verified, but transaction cleanup was incomplete. Preserve and inspect '$journalPath' and backup '$backup' before manual cleanup. $($_.Exception.Message)"
        }

        return $existing
    }
    finally {
        if ($null -ne $lock) {
            $lock.Dispose()
        }
    }
}
