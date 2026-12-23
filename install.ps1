#requires -Version 7.4

[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [string] $SourcePath,

    [string] $DestinationRoot,

    [switch] $Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function ConvertTo-CgrApplicationErrorRecord {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Message,

        [Parameter(Mandatory)]
        [string] $ErrorId,

        [object] $TargetObject
    )

    $exception = [System.InvalidOperationException]::new($Message)
    $exception.Data['CopyGitHubRepo.ApplicationError'] = $true
    $exception.Data['CopyGitHubRepo.ErrorId'] = $ErrorId

    return [System.Management.Automation.ErrorRecord]::new(
        $exception,
        $ErrorId,
        [System.Management.Automation.ErrorCategory]::InvalidOperation,
        $TargetObject
    )
}

function Get-CgrInstallItem {
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Path)

    try {
        return (Get-Item -LiteralPath $Path -Force -ErrorAction Stop)
    }
    catch [System.Management.Automation.ItemNotFoundException] {
        return $null
    }
}

function Assert-CgrInstallNotLink {
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Path)

    $item = Get-CgrInstallItem -Path $Path
    if ($null -eq $item) {
        return
    }

    $hasLinkType = -not [string]::IsNullOrWhiteSpace([string] $item.LinkType)
    $hasLinkTarget = -not [string]::IsNullOrWhiteSpace((@($item.Target) -join ''))
    if ($hasLinkType -or $hasLinkTarget) {
        throw (ConvertTo-CgrApplicationErrorRecord -Message "Installation path '$Path' is a symbolic link or junction. No linked content will be used." -ErrorId 'CopyGitHubRepo.UnsafeInstallPath' -TargetObject $Path)
    }
}

function Get-CgrInstallInventory {
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Path)

    Assert-CgrInstallNotLink -Path $Path
    $root = Get-CgrInstallItem -Path $Path
    if ($null -eq $root -or -not $root.PSIsContainer) {
        throw "Installation directory '$Path' does not exist."
    }

    $inventory = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
    $pending = [System.Collections.Generic.Stack[string]]::new()
    $pending.Push($root.FullName)
    while ($pending.Count -gt 0) {
        $directory = $pending.Pop()
        foreach ($item in @(Get-ChildItem -LiteralPath $directory -Force -ErrorAction Stop)) {
            Assert-CgrInstallNotLink -Path $item.FullName
            $relativePath = [System.IO.Path]::GetRelativePath($root.FullName, $item.FullName)
            if ($item.PSIsContainer) {
                $inventory.Add($relativePath, 'directory')
                $pending.Push($item.FullName)
            }
            else {
                $hash = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
                $inventory.Add($relativePath, "sha256:$hash")
            }
        }
    }

    return ,$inventory
}

function Assert-CgrInstallInventory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [System.Collections.Generic.Dictionary[string, string]] $Expected,
        [Parameter(Mandatory)] [string] $Path
    )

    $actual = Get-CgrInstallInventory -Path $Path
    if ($actual.Count -ne $Expected.Count) {
        throw "Installation inventory differs at '$Path'."
    }
    foreach ($entry in $Expected.GetEnumerator()) {
        if (-not $actual.ContainsKey($entry.Key) -or $actual[$entry.Key] -ne $entry.Value) {
            throw "Installation inventory differs at '$Path' for '$($entry.Key)'."
        }
    }
}

function Assert-CgrInstallManifest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $Version,
        [Parameter(Mandatory)] [guid] $Guid
    )

    $manifestPath = Join-Path $Path 'CopyGitHubRepo.psd1'
    $module = Test-ModuleManifest -Path $manifestPath -ErrorAction Stop
    if ($module.Version.ToString() -ne $Version -or $module.Guid -ne $Guid) {
        throw (ConvertTo-CgrApplicationErrorRecord -Message "Module identity or version at '$manifestPath' does not match the source." -ErrorId 'CopyGitHubRepo.InstalledVersionMismatch' -TargetObject $manifestPath)
    }
}

function Test-CgrInstallPathWithin {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $Parent
    )

    $relative = [System.IO.Path]::GetRelativePath($Parent, $Path)
    return -not [System.IO.Path]::IsPathRooted($relative) -and
        $relative -ne '..' -and
        -not $relative.StartsWith("..$([System.IO.Path]::DirectorySeparatorChar)", [StringComparison]::Ordinal) -and
        -not $relative.StartsWith("..$([System.IO.Path]::AltDirectorySeparatorChar)", [StringComparison]::Ordinal)
}

function Write-CgrInstallJournal {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [object] $Record
    )

    $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes(($Record | ConvertTo-Json -Depth 4))
    $stream = [System.IO.FileStream]::new($Path, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
    }
    finally {
        $stream.Dispose()
    }
}

function Invoke-CgrStagedInstallation {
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

if ([string]::IsNullOrWhiteSpace($SourcePath)) {
    $developmentSourcePath = Join-Path $PSScriptRoot 'src/CopyGitHubRepo'
    $developmentManifestPath = Join-Path $developmentSourcePath 'CopyGitHubRepo.psd1'

    if (Test-Path -LiteralPath $developmentManifestPath -PathType Leaf) {
        $SourcePath = $developmentSourcePath
    }
    else {
        $packagedModuleRoot = Join-Path $PSScriptRoot 'CopyGitHubRepo'
        $manifestCandidates = @(
            Get-ChildItem -LiteralPath $packagedModuleRoot -Filter 'CopyGitHubRepo.psd1' -File -Recurse -ErrorAction SilentlyContinue
        )

        if ($manifestCandidates.Count -ne 1) {
            throw (ConvertTo-CgrApplicationErrorRecord `
                    -Message "Unable to resolve exactly one packaged CopyGitHubRepo module under '$packagedModuleRoot'." `
                    -ErrorId 'CopyGitHubRepo.PackagedModuleNotFound' `
                    -TargetObject $packagedModuleRoot)
        }

        $SourcePath = $manifestCandidates[0].Directory.FullName
    }
}

$SourcePath = [System.IO.Path]::GetFullPath($SourcePath)
Assert-CgrInstallNotLink -Path $SourcePath
$sourceManifestPath = Join-Path $SourcePath 'CopyGitHubRepo.psd1'
Assert-CgrInstallNotLink -Path $sourceManifestPath
if (-not (Test-Path -LiteralPath $sourceManifestPath -PathType Leaf)) {
    throw (ConvertTo-CgrApplicationErrorRecord `
            -Message "CopyGitHubRepo module manifest was not found at '$sourceManifestPath'." `
            -ErrorId 'CopyGitHubRepo.ManifestNotFound' `
            -TargetObject $sourceManifestPath)
}

$sourceModule = Test-ModuleManifest -Path $sourceManifestPath -ErrorAction Stop
$version = $sourceModule.Version.ToString()

if ([string]::IsNullOrWhiteSpace($DestinationRoot)) {
    if ($IsWindows) {
        $documentsPath = [Environment]::GetFolderPath([Environment+SpecialFolder]::MyDocuments)
        if ([string]::IsNullOrWhiteSpace($documentsPath)) {
            $documentsPath = Join-Path $HOME 'Documents'
        }
        $DestinationRoot = Join-Path $documentsPath 'PowerShell/Modules'
    }
    else {
        $DestinationRoot = Join-Path $HOME '.local/share/powershell/Modules'
    }
}

$DestinationRoot = [System.IO.Path]::GetFullPath($DestinationRoot)
$moduleRoot = Join-Path $DestinationRoot 'CopyGitHubRepo'
$destinationPath = Join-Path $moduleRoot $version
$destinationExists = Test-Path -LiteralPath $destinationPath

if ($destinationExists -and -not $Force) {
    throw (ConvertTo-CgrApplicationErrorRecord `
            -Message "CopyGitHubRepo $version is already installed at '$destinationPath'. Use -Force to replace that version." `
            -ErrorId 'CopyGitHubRepo.VersionAlreadyInstalled' `
            -TargetObject $destinationPath)
}

$operation = if ($destinationExists) {
    "Replace CopyGitHubRepo $version"
}
else {
    "Install CopyGitHubRepo $version"
}

if (-not $PSCmdlet.ShouldProcess($destinationPath, $operation)) {
    return
}

$destinationExists = Invoke-CgrStagedInstallation -Source $SourcePath -Root $DestinationRoot -Version $version -Guid $sourceModule.Guid -Replace ([bool] $Force)
$installedManifestPath = Join-Path $destinationPath 'CopyGitHubRepo.psd1'

[pscustomobject] @{
    PSTypeName = 'CopyGitHubRepo.InstallationResult'
    Version = $version
    SourcePath = $SourcePath
    DestinationPath = $destinationPath
    ManifestPath = $installedManifestPath
    ReplacedExistingVersion = $destinationExists
    IsSuccessful = $true
}
