function Set-CgrActionsEnabled {
    <#
    .SYNOPSIS
    Changes Actions permissions for a verified destination identity and reads them back.
    .DESCRIPTION
    Records uncertain mutation evidence before sending the request. Name-addressed
    GitHub requests cannot atomically exclude a concurrent repository rename.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'The approved migration owns the public consent boundary.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [psobject] $DestinationRepository,
        [Parameter(Mandatory)] [bool] $Enabled,
        [AllowNull()] [psobject] $RecoveryIntent,
        [ValidateNotNullOrEmpty()] [string] $HostName = 'github.com'
    )

    $name = [string] $DestinationRepository.FullName
    $id = Get-CgrObjectProperty -InputObject $DestinationRepository -Name 'Id'
    $nodeId = [string] (Get-CgrObjectProperty -InputObject $DestinationRepository -Name 'NodeId')
    $current = Get-CgrRepository -Repository $name -HostName $HostName
    if ($null -eq $id -or [long] $id -le 0 -or $current.Id -ne $id -or $current.FullName -ne $name -or
        (-not [string]::IsNullOrWhiteSpace($nodeId) -and [string] $current.NodeId -cne $nodeId)) {
        throw 'Destination identity changed before the Actions permission mutation.'
    }

    $stage = if ($Enabled) { 'EnableWorkflowActions' } else { 'PauseWorkflowActions' }
    if ($RecoveryIntent) {
        Set-CgrRecoveryIntentStage -Intent $RecoveryIntent -Stage $stage -Outcome AttemptedUnknown -Repository $name -RepositoryId $id -RepositoryNodeId $nodeId
    }
    Invoke-CgrGitHubApiMutation -Method PUT -Path "/repos/$name/actions/permissions" -Body @{ enabled = $Enabled } -HostName $HostName | Out-Null
    if ($RecoveryIntent) {
        Set-CgrRecoveryIntentStage -Intent $RecoveryIntent -Stage $stage -Outcome ResponseReceived -Repository $name -RepositoryId $id -RepositoryNodeId $nodeId
    }
    $actual = Get-CgrActionsEnabled -Repository $name -HostName $HostName
    $readback = Get-CgrRepository -Repository $name -HostName $HostName
    if ($actual -ne $Enabled -or $readback.Id -ne $id -or $readback.FullName -ne $name -or
        (-not [string]::IsNullOrWhiteSpace($nodeId) -and [string] $readback.NodeId -cne $nodeId)) {
        throw [System.InvalidOperationException]::new("Actions permission or destination identity verification failed for '$name'.")
    }
    if ($RecoveryIntent) {
        Set-CgrRecoveryIntentStage -Intent $RecoveryIntent -Stage $stage -Outcome Verified -Repository $name -RepositoryId $id -RepositoryNodeId $nodeId
    }
}
