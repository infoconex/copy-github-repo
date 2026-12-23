function Initialize-CgrWorkflowActivationGuard {
    <#
    .SYNOPSIS
    Enforces the approved workflow policy before publishing destination refs.
    .DESCRIPTION
    A replacement is a newly created repository. Preserve an originally disabled
    destination by disabling the new repository when necessary. An enabled
    destination with potential workflows requires explicit consent to pause it.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [psobject] $Plan,
        [Parameter(Mandatory)] [psobject] $DestinationRepository,
        [AllowNull()] [psobject] $RecoveryIntent,
        [ValidateNotNullOrEmpty()] [string] $HostName = 'github.com'
    )

    $policy = Get-CgrObjectProperty -InputObject $Plan -Name 'WorkflowActivation'
    if ($null -eq $policy -or $policy.SchemaVersion -ne 1 -or
        $policy.HasWorkflows -isnot [bool] -or $policy.AllowWorkflowActivation -isnot [bool] -or
        $null -eq $policy.Inventory) {
        throw 'The approved workflow activation evidence is missing or invalid. Recreate the plan before publication.'
    }

    $originalDisabled = $null -ne $policy.OriginalActionsEnabled -and -not $policy.OriginalActionsEnabled
    $shouldEnable = [bool] ($policy.AllowWorkflowActivation -and -not $originalDisabled)
    $requiresGuard = [bool] ($policy.HasWorkflows -or $policy.AllowWorkflowActivation -or $originalDisabled -or $policy.PagesRequiresActions)
    $wasEnabled = $null
    $paused = $false
    if ($requiresGuard) {
        $wasEnabled = Get-CgrActionsEnabled -Repository $DestinationRepository.FullName -HostName $HostName
        if ($wasEnabled -and $policy.HasWorkflows -and -not $policy.AllowWorkflowActivation -and -not $originalDisabled) {
            throw 'Workflow publication could activate Actions. Review the plan and explicitly use -AllowWorkflowActivation to permit a verified pause and later activation.'
        }
        if ($wasEnabled -and ($policy.AllowWorkflowActivation -or $originalDisabled)) {
            Set-CgrActionsEnabled -DestinationRepository $DestinationRepository -Enabled $false -RecoveryIntent $RecoveryIntent -HostName $HostName
            $paused = $true
        }
    }

    [pscustomobject] @{
        PSTypeName = 'CopyGitHubRepo.WorkflowActivationGuard'
        Repository = $DestinationRepository.FullName
        RepositoryId = Get-CgrObjectProperty -InputObject $DestinationRepository -Name 'Id'
        RepositoryNodeId = Get-CgrObjectProperty -InputObject $DestinationRepository -Name 'NodeId'
        Required = $requiresGuard
        WasEnabled = $wasEnabled
        Paused = $paused
        ShouldEnable = $shouldEnable
        OriginalDisabled = $originalDisabled
    }
}
