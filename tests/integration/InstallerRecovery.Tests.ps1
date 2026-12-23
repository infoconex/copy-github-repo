BeforeAll {
    $script:installer = Join-Path (Split-Path -Parent $PSScriptRoot) 'install.ps1'
    $script:uninstaller = Join-Path (Split-Path -Parent $PSScriptRoot) 'uninstall.ps1'
    $script:fixtureGuid = 'c428210d-c7a4-49db-81d1-830606e16fa6'

    function Initialize-CgrInstallerFixture {
        param([Parameter(Mandatory)] [string] $Root)

        $source = Join-Path $Root 'source'
        $destinationRoot = Join-Path $Root 'modules'
        New-Item -ItemType Directory -Path $source -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $source 'CopyGitHubRepo.psm1') -Value '# Original module'
        New-ModuleManifest -Path (Join-Path $source 'CopyGitHubRepo.psd1') -RootModule 'CopyGitHubRepo.psm1' -ModuleVersion '0.0.1' -Guid $script:fixtureGuid
        [pscustomobject] @{ Source = $source; DestinationRoot = $destinationRoot }
    }

    function Initialize-CgrInstallerDirectoryLink {
        param(
            [Parameter(Mandatory)] [string] $Path,
            [Parameter(Mandatory)] [string] $Target
        )

        $type = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        New-Item -ItemType $type -Path $Path -Target $Target -ErrorAction Stop | Out-Null
    }
}

Describe 'Custom installer recovery contract' {
    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:fixtureRoot | Out-Null
        $script:fixture = Initialize-CgrInstallerFixture -Root $script:fixtureRoot
    }

    It 'preserves the previous valid same-version installation when copying fails' {
        $initial = & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Confirm:$false
        $manifest = Join-Path $initial.DestinationPath 'CopyGitHubRepo.psd1'
        $module = Join-Path $initial.DestinationPath 'CopyGitHubRepo.psm1'
        $priorHash = (Get-FileHash -LiteralPath $module -Algorithm SHA256).Hash
        Set-Content -LiteralPath (Join-Path $script:fixture.Source 'CopyGitHubRepo.psm1') -Value '# Replacement module'
        Mock Copy-Item { throw 'Synthetic replacement copy failure.' }

        { & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Force -Confirm:$false } | Should -Throw '*Synthetic replacement copy failure*'
        Should -Invoke Copy-Item -Times 1
        Test-Path -LiteralPath $manifest -PathType Leaf | Should -BeTrue
        (Get-FileHash -LiteralPath $module -Algorithm SHA256).Hash | Should -Be $priorHash
        (Test-ModuleManifest -Path $manifest -ErrorAction Stop).Version.ToString() | Should -Be '0.0.1'
    }

    It 'preserves the previous version when staged validation fails' {
        $initial = & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Confirm:$false
        $module = Join-Path $initial.DestinationPath 'CopyGitHubRepo.psm1'
        $priorHash = (Get-FileHash -LiteralPath $module).Hash
        Mock Get-FileHash {
            if ($LiteralPath -like '*.stage*') {
                return [pscustomobject] @{ Hash = 'INVALID' }
            }
            Microsoft.PowerShell.Utility\Get-FileHash -LiteralPath $LiteralPath -Algorithm $Algorithm
        }

        { & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Force -Confirm:$false } | Should -Throw '*inventory differs*'
        (Microsoft.PowerShell.Utility\Get-FileHash -LiteralPath $module).Hash | Should -Be $priorHash
        Test-Path -LiteralPath (Join-Path $initial.DestinationPath 'CopyGitHubRepo.psd1') | Should -BeTrue
    }

    It 'restores the previous version when promotion fails' {
        $initial = & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Confirm:$false
        $module = Join-Path $initial.DestinationPath 'CopyGitHubRepo.psm1'
        $priorHash = (Get-FileHash -LiteralPath $module).Hash
        Set-Content -LiteralPath (Join-Path $script:fixture.Source 'CopyGitHubRepo.psm1') -Value '# Replacement module'
        Mock Rename-Item {
            if ($LiteralPath -like '*.stage') {
                throw 'Synthetic promotion failure.'
            }
            Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName -Force -Confirm:$false
        }

        { & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Force -Confirm:$false } | Should -Throw '*Synthetic promotion failure*'
        (Get-FileHash -LiteralPath $module).Hash | Should -Be $priorHash
        (Test-ModuleManifest -Path (Join-Path $initial.DestinationPath 'CopyGitHubRepo.psd1')).Version.ToString() | Should -Be '0.0.1'
    }

    It 'restores the previous version when promoted content fails verification' {
        $initial = & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Confirm:$false
        $script:destinationPath = $initial.DestinationPath
        $module = Join-Path $initial.DestinationPath 'CopyGitHubRepo.psm1'
        $priorHash = (Get-FileHash -LiteralPath $module).Hash
        Set-Content -LiteralPath (Join-Path $script:fixture.Source 'CopyGitHubRepo.psm1') -Value '# Replacement module'
        Mock Rename-Item {
            Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName -Force -Confirm:$false
            if ($LiteralPath -like '*.stage') {
                Set-Content -LiteralPath (Join-Path $script:destinationPath 'CopyGitHubRepo.psm1') -Value '# Corrupted promotion'
            }
        }

        { & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Force -Confirm:$false } | Should -Throw '*inventory differs*'
        (Get-FileHash -LiteralPath $module).Hash | Should -Be $priorHash
    }

    It 'retains the exact backup and journal if restoration also fails' {
        $initial = & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Confirm:$false
        $priorHash = (Get-FileHash -LiteralPath (Join-Path $initial.DestinationPath 'CopyGitHubRepo.psm1')).Hash
        Mock Rename-Item {
            if ($LiteralPath -like '*.stage' -or $LiteralPath -like '*.backup') {
                throw 'Synthetic rename failure.'
            }
            Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName -Force -Confirm:$false
        }

        { & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Force -Confirm:$false } | Should -Throw '*Recovery also failed*'
        $journalPath = Join-Path (Split-Path -Parent $initial.DestinationPath) '.CopyGitHubRepo-0.0.1.install.json'
        $journal = Get-Content -LiteralPath $journalPath -Raw | ConvertFrom-Json
        $journal.Destination | Should -Be $initial.DestinationPath
        Test-Path -LiteralPath $journal.Backup -PathType Container | Should -BeTrue
        (Get-FileHash -LiteralPath (Join-Path $journal.Backup 'CopyGitHubRepo.psm1')).Hash | Should -Be $priorHash
        (Test-ModuleManifest -Path (Join-Path $journal.Backup 'CopyGitHubRepo.psd1')).Version.ToString() | Should -Be '0.0.1'
        { & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Force -Confirm:$false } | Should -Throw '*incomplete installation*'
    }

    It 'refuses a concurrent installer while the shared lock is held' {
        $initial = & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Confirm:$false
        $lockPath = Join-Path $script:fixture.DestinationRoot '.CopyGitHubRepo.install.lock'
        $lock = [System.IO.FileStream]::new($lockPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        try {
            { & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Force -Confirm:$false } | Should -Throw '*installer lock*'
            Test-Path -LiteralPath (Join-Path $initial.DestinationPath 'CopyGitHubRepo.psd1') | Should -BeTrue
        }
        finally {
            $lock.Dispose()
        }
    }

    It 'stops before mutation when an interrupted transaction journal exists' {
        $initial = & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Confirm:$false
        $journalPath = Join-Path (Split-Path -Parent $initial.DestinationPath) '.CopyGitHubRepo-0.0.1.install.json'
        Set-Content -LiteralPath $journalPath -Value '{"SchemaVersion":1}'
        $priorHash = (Get-FileHash -LiteralPath (Join-Path $initial.DestinationPath 'CopyGitHubRepo.psm1')).Hash

        { & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Force -Confirm:$false } | Should -Throw '*incomplete installation*'
        (Get-FileHash -LiteralPath (Join-Path $initial.DestinationPath 'CopyGitHubRepo.psm1')).Hash | Should -Be $priorHash
        Test-Path -LiteralPath $journalPath | Should -BeTrue
    }

    It 'rejects linked source content without changing the installed version or link target' {
        $initial = & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Confirm:$false
        $outside = Join-Path $script:fixtureRoot 'outside'
        New-Item -ItemType Directory -Path $outside | Out-Null
        $sentinel = Join-Path $outside 'sentinel.txt'
        Set-Content -LiteralPath $sentinel -Value 'Preserve'
        $link = Join-Path $script:fixture.Source 'linked'
        Initialize-CgrInstallerDirectoryLink -Path $link -Target $outside
        try {
            { & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Force -Confirm:$false } | Should -Throw '*symbolic link or junction*'
            Get-Content -LiteralPath $sentinel | Should -Be 'Preserve'
            Test-Path -LiteralPath (Join-Path $initial.DestinationPath 'CopyGitHubRepo.psd1') | Should -BeTrue
        }
        finally {
            [System.IO.Directory]::Delete($link)
        }
    }

    It 'rejects a linked destination without changing its target' {
        $moduleRoot = Join-Path $script:fixture.DestinationRoot 'CopyGitHubRepo'
        $outside = Join-Path $script:fixtureRoot 'outside'
        New-Item -ItemType Directory -Path $moduleRoot, $outside -Force | Out-Null
        $sentinel = Join-Path $outside 'sentinel.txt'
        Set-Content -LiteralPath $sentinel -Value 'Preserve'
        $link = Join-Path $moduleRoot '0.0.1'
        Initialize-CgrInstallerDirectoryLink -Path $link -Target $outside
        try {
            { & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Force -Confirm:$false } | Should -Throw '*symbolic link or junction*'
            Get-Content -LiteralPath $sentinel | Should -Be 'Preserve'
        }
        finally {
            [System.IO.Directory]::Delete($link)
        }
    }

    It 'honors WhatIf and completes a forced replacement followed by uninstall' {
        & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -WhatIf | Should -BeNullOrEmpty
        Test-Path -LiteralPath $script:fixture.DestinationRoot | Should -BeFalse
        $initial = & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Confirm:$false
        Set-Content -LiteralPath (Join-Path $script:fixture.Source 'CopyGitHubRepo.psm1') -Value '# Replacement module'
        & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Force -WhatIf | Should -BeNullOrEmpty
        Get-Content -LiteralPath (Join-Path $initial.DestinationPath 'CopyGitHubRepo.psm1') | Should -Be '# Original module'
        $result = & $script:installer -SourcePath $script:fixture.Source -DestinationRoot $script:fixture.DestinationRoot -Force -Confirm:$false
        $result.IsSuccessful | Should -BeTrue
        $result.ReplacedExistingVersion | Should -BeTrue
        Get-Content -LiteralPath (Join-Path $result.DestinationPath 'CopyGitHubRepo.psm1') | Should -Be '# Replacement module'
        @(Get-ChildItem -LiteralPath (Split-Path -Parent $result.DestinationPath) -Force).Count | Should -Be 1
        & $script:uninstaller -Version '0.0.1' -DestinationRoot $script:fixture.DestinationRoot -WhatIf | Out-Null
        Test-Path -LiteralPath $result.DestinationPath | Should -BeTrue
        $removed = & $script:uninstaller -Version '0.0.1' -DestinationRoot $script:fixture.DestinationRoot -Confirm:$false
        $removed.WasChanged | Should -BeTrue
        Test-Path -LiteralPath $result.DestinationPath | Should -BeFalse
    }
}
