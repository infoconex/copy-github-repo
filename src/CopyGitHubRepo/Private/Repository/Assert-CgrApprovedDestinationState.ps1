function Assert-CgrApprovedDestinationState {
    <#
    .SYNOPSIS
    Requires reviewed immutable existing-destination identity before mutation.

    .DESCRIPTION
    Checks the reviewed name, positive numeric ID, optional case-sensitive node
    ID, and archive intent against the plan and a current repository observation.
    Missing approved evidence or a changed identity requires a new reviewed plan.
    This assertion is read-only; it does not make a later name-addressed API
    mutation atomic.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [psobject] $Plan,
        [Parameter(Mandatory)] [AllowNull()] [psobject] $Repository
    )

    $state = Get-CgrObjectProperty -InputObject $Plan -Name 'DestinationState'
    $expectedName = [string] (Get-CgrObjectProperty -InputObject $state -Name 'Repository')
    $expectedArchive = [string] (Get-CgrObjectProperty -InputObject $state -Name 'ArchiveRepository')
    $expectedNodeId = [string] (Get-CgrObjectProperty -InputObject $state -Name 'RepositoryNodeId')
    $expectedId = 0L
    $validId = [long]::TryParse([string] (Get-CgrObjectProperty -InputObject $state -Name 'RepositoryId'), [ref] $expectedId)
    $planName = [string] (Get-CgrObjectProperty -InputObject $Plan -Name 'DestinationRepository')
    $planArchive = [string] (Get-CgrObjectProperty -InputObject $Plan -Name 'ArchiveRepository')
    $namePattern = '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
    if (-not $validId -or $expectedId -le 0 -or
        $expectedName -notmatch $namePattern -or $expectedArchive -notmatch $namePattern -or
        $expectedName -ne $planName -or $expectedArchive -ne $planArchive -or
        $expectedName -eq $expectedArchive -or
        $expectedName.Split('/')[0] -ne $expectedArchive.Split('/')[0]) {
        $message = "The approved plan for '$planName' lacks valid immutable destination identity or matching archive intent. Recreate and review the plan before execution."
        $errorRecord = [System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new((Protect-CgrDiagnosticText -Text $message)),
            'ApprovedDestinationStateMissing',
            [System.Management.Automation.ErrorCategory]::InvalidData,
            $planName
        )
        $PSCmdlet.ThrowTerminatingError($errorRecord)
    }

    $actualName = [string] (Get-CgrObjectProperty -InputObject $Repository -Name 'FullName')
    $actualOwner = [string] (Get-CgrObjectProperty -InputObject $Repository -Name 'Owner')
    $actualNodeId = [string] (Get-CgrObjectProperty -InputObject $Repository -Name 'NodeId')
    $actualId = 0L
    $validActualId = [long]::TryParse([string] (Get-CgrObjectProperty -InputObject $Repository -Name 'Id'), [ref] $actualId)
    $sourceState = Get-CgrObjectProperty -InputObject $Plan -Name 'SourceState'
    $sourceId = Get-CgrObjectProperty -InputObject $sourceState -Name 'RepositoryId'
    if (-not $validActualId -or $actualId -ne $expectedId -or $actualName -ne $expectedName -or
        (-not [string]::IsNullOrWhiteSpace($actualOwner) -and $actualOwner -ne $expectedName.Split('/')[0]) -or
        (-not [string]::IsNullOrWhiteSpace($expectedNodeId) -and $actualNodeId -cne $expectedNodeId) -or
        ($null -ne $sourceId -and $actualId -eq $sourceId)) {
        $message = "Destination repository '$expectedName' does not match the approved immutable identity (repository ID $expectedId). No archive or replacement may be performed from this plan. Recreate and review the plan."
        $errorRecord = [System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new((Protect-CgrDiagnosticText -Text $message)),
            'DestinationStateChangedSincePlanning',
            [System.Management.Automation.ErrorCategory]::InvalidResult,
            $expectedName
        )
        $PSCmdlet.ThrowTerminatingError($errorRecord)
    }

    return $true
}
