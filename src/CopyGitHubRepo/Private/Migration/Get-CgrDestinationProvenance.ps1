function Get-CgrDestinationProvenance {
    <#
    .SYNOPSIS
    Separates approved expectations from independently read destination evidence.

    .DESCRIPTION
    Snapshot commit identities are generated during copying. FullHistory retains
    approved ref identities. Neither a copied tree nor a generated commit is
    substituted for destination verification evidence.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [ValidateSet('Snapshot', 'FullHistory')] [string] $ContentMode,
        [AllowNull()] [psobject] $SourceState,
        [AllowNull()] [psobject] $Verification,
        [AllowNull()] [psobject] $SnapshotCopyResult,
        [string] $DefaultBranch
    )

    $branch = Get-CgrObjectProperty -InputObject $SourceState -Name 'DefaultBranch'
    if ([string]::IsNullOrWhiteSpace([string] $branch)) { $branch = $DefaultBranch }
    $expectedSourceCommit = Get-CgrObjectProperty -InputObject $SourceState -Name 'CommitSha'
    $expectedTree = Get-CgrObjectProperty -InputObject $SourceState -Name 'TreeSha'
    $expectedCommit = $null
    $observedTree = $null
    $observedCommit = $null
    $expectedRefs = $null
    $observedRefs = $null
    $expectedTrees = $null
    $observedTrees = $null

    if ($ContentMode -eq 'Snapshot') {
        if ($null -eq $SourceState) {
            $expectedSourceCommit = Get-CgrObjectProperty -InputObject $SnapshotCopyResult -Name 'SourceCommitSha'
            $expectedTree = Get-CgrObjectProperty -InputObject $SnapshotCopyResult -Name 'TreeSha'
        }
        $expectedCommit = Get-CgrObjectProperty -InputObject $SnapshotCopyResult -Name 'CommitSha'
        $observedTree = Get-CgrObjectProperty -InputObject $Verification -Name 'DestinationTree'
        if ($null -eq $observedTree) { $observedTree = Get-CgrObjectProperty -InputObject $Verification -Name 'DestinationHeadTreeSha' }
        $observedCommit = Get-CgrObjectProperty -InputObject $Verification -Name 'DestinationCommit'
        if ($null -eq $observedCommit) { $observedCommit = Get-CgrObjectProperty -InputObject $Verification -Name 'DestinationHeadCommitSha' }
    }
    else {
        if ($SourceState -and $SourceState.PSObject.Properties['Refs']) {
            $expectedRefs = @($SourceState.PSObject.Properties['Refs'].Value)
        }
        if ($SourceState -and $SourceState.PSObject.Properties['BranchTrees']) {
            $expectedTrees = @($SourceState.PSObject.Properties['BranchTrees'].Value)
        }
        if ($Verification -and $Verification.PSObject.Properties['DestinationRefs']) {
            $observedRefs = @($Verification.PSObject.Properties['DestinationRefs'].Value)
        }
        if ($Verification -and $Verification.PSObject.Properties['DestinationBranchTrees']) {
            $observedTrees = @($Verification.PSObject.Properties['DestinationBranchTrees'].Value)
        }
        if (-not [string]::IsNullOrWhiteSpace([string] $branch)) {
            $refPrefix = "refs/heads/$branch "
            $treePrefix = "refs/heads/$branch "
            foreach ($entry in @($expectedRefs)) {
                if ($entry -and ([string] $entry).StartsWith($refPrefix, [StringComparison]::Ordinal)) { $expectedCommit = ([string] $entry).Substring($refPrefix.Length) }
            }
            foreach ($entry in @($observedRefs)) {
                if ($entry -and ([string] $entry).StartsWith($refPrefix, [StringComparison]::Ordinal)) { $observedCommit = ([string] $entry).Substring($refPrefix.Length) }
            }
            foreach ($entry in @($expectedTrees)) {
                if ($entry -and ([string] $entry).StartsWith($treePrefix, [StringComparison]::Ordinal)) { $expectedTree = ([string] $entry).Substring($treePrefix.Length) }
            }
            foreach ($entry in @($observedTrees)) {
                if ($entry -and ([string] $entry).StartsWith($treePrefix, [StringComparison]::Ordinal)) { $observedTree = ([string] $entry).Substring($treePrefix.Length) }
            }
            $expectedSourceCommit = $expectedCommit
        }
    }

    $treeMatches = if (-not [string]::IsNullOrWhiteSpace([string] $expectedTree) -and -not [string]::IsNullOrWhiteSpace([string] $observedTree)) { $expectedTree -ceq $observedTree } else { $null }
    $commitMatches = if (-not [string]::IsNullOrWhiteSpace([string] $expectedCommit) -and -not [string]::IsNullOrWhiteSpace([string] $observedCommit)) { $expectedCommit -ceq $observedCommit } else { $null }
    $historyMismatch = $false
    if ($ContentMode -eq 'FullHistory') {
        if ($null -ne $expectedRefs -and $null -ne $observedRefs) {
            $historyMismatch = (@($expectedRefs | Sort-Object) -join [Environment]::NewLine) -cne (@($observedRefs | Sort-Object) -join [Environment]::NewLine)
        }
        if ($null -ne $expectedTrees -and $null -ne $observedTrees) {
            $historyMismatch = $historyMismatch -or ((@($expectedTrees | Sort-Object) -join [Environment]::NewLine) -cne (@($observedTrees | Sort-Object) -join [Environment]::NewLine))
        }
    }
    $reportedSuccess = Get-CgrObjectProperty -InputObject $Verification -Name 'IsSuccessful'
    $status = if ($treeMatches -eq $false -or $commitMatches -eq $false -or $historyMismatch) { 'Mismatch' }
    elseif ([string]::IsNullOrWhiteSpace([string] $observedTree) -and [string]::IsNullOrWhiteSpace([string] $observedCommit)) {
        if ($null -ne $observedRefs -or $null -ne $observedTrees) { 'Partial' } else { 'Unavailable' }
    }
    elseif ([string]::IsNullOrWhiteSpace([string] $observedTree) -or [string]::IsNullOrWhiteSpace([string] $observedCommit)) { 'Partial' }
    elseif ($treeMatches -eq $true -and $commitMatches -eq $true -and $reportedSuccess -is [bool] -and $reportedSuccess) { 'Verified' }
    else { 'Observed' }

    [pscustomobject] @{
        ExpectedSourceCommitSha = $expectedSourceCommit
        ExpectedDestinationCommitSha = $expectedCommit
        ExpectedDestinationTreeSha = $expectedTree
        ObservedDestinationCommitSha = $observedCommit
        ObservedDestinationTreeSha = $observedTree
        ExpectedRefs = $expectedRefs
        ObservedRefs = $observedRefs
        ExpectedBranchTrees = $expectedTrees
        ObservedBranchTrees = $observedTrees
        TreeMatchesExpected = $treeMatches
        CommitMatchesExpected = $commitMatches
        VerifierReportedSuccess = $reportedSuccess
        VerificationSuccessful = if ($status -eq 'Verified') { $true } elseif ($status -eq 'Mismatch' -or ($reportedSuccess -is [bool] -and -not $reportedSuccess)) { $false } else { $null }
        ObservationStatus = $status
    }
}
