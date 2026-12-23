function Complete-CgrWorkflowActivationGuard {
    <#
    .SYNOPSIS
    Restores eligible Actions only after independent migration verification.
    .DESCRIPTION
    Leaves a paused destination safe when verification is incomplete. Previously
    disabled destinations remain disabled. No remote mutation is retried.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [psobject] $Guard,
        [Parameter(Mandatory)] [psobject] $DestinationRepository,
        [Parameter(Mandatory)] [bool] $VerificationSucceeded,
        [AllowNull()] [psobject] $RecoveryIntent,
        [ValidateNotNullOrEmpty()] [string] $HostName = 'github.com'
    )

    if ($Guard.Repository -ne $DestinationRepository.FullName -or
        $Guard.RepositoryId -ne (Get-CgrObjectProperty -InputObject $DestinationRepository -Name 'Id') -or
        ([string] $Guard.RepositoryNodeId -and [string] $Guard.RepositoryNodeId -cne [string] (Get-CgrObjectProperty -InputObject $DestinationRepository -Name 'NodeId'))) {
        throw 'The workflow activation guard no longer matches the destination identity.'
    }
    if (-not $Guard.Required) {
        return [pscustomobject] @{ Status = 'NotRequired'; IsSuccessful = $true; IsComplete = $true }
    }

    $enabled = Get-CgrActionsEnabled -Repository $DestinationRepository.FullName -HostName $HostName
    if ($enabled -and ($Guard.Paused -or $Guard.OriginalDisabled -or $Guard.WasEnabled -eq $false)) {
        throw 'Actions became enabled while the migration guard was held. Inspect the destination and recovery evidence.'
    }
    if ($Guard.ShouldEnable) {
        if (-not $VerificationSucceeded) {
            return [pscustomobject] @{ Status = 'PendingVerification'; IsSuccessful = $false; IsComplete = $false }
        }
        if (-not $enabled) {
            Set-CgrActionsEnabled -DestinationRepository $DestinationRepository -Enabled $true -RecoveryIntent $RecoveryIntent -HostName $HostName
        }
        return [pscustomobject] @{ Status = 'EnabledAndVerified'; IsSuccessful = $true; IsComplete = $true }
    }
    if ($Guard.OriginalDisabled -and $enabled) {
        throw 'The previously disabled Actions state was not preserved.'
    }
    [pscustomobject] @{
        Status = if ($Guard.OriginalDisabled -or $Guard.Paused) { 'PreservedDisabled' } else { 'Unchanged' }
        IsSuccessful = $true
        IsComplete = $true
    }
}
