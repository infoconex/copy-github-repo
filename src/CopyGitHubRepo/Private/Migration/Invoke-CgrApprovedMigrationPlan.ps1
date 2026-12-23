function Invoke-CgrApprovedMigrationPlan {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions',
        '',
        Justification = 'ShouldProcess and exact replacement confirmation are enforced by the public command or wizard before this approved-plan execution boundary.'
    )]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [psobject] $Plan,

        [Parameter(Mandatory)]
        [psobject] $SourceRepository,

        [string] $SameNameConfirmation,

        [string] $ExistingDestinationConfirmation,

        [ValidateNotNullOrEmpty()]
        [string] $HostName = 'github.com',

        [string] $ReportPath
    )

    $sourceState = Get-CgrObjectProperty -InputObject $Plan -Name 'SourceState'
    if ($null -eq $sourceState) {
        $message = 'The approved repository copy plan does not contain immutable source-state evidence. Recreate and review the plan before execution.'
        $exception = [System.InvalidOperationException]::new($message)
        $errorRecord = [System.Management.Automation.ErrorRecord]::new(
            $exception,
            'ApprovedSourceStateMissing',
            [System.Management.Automation.ErrorCategory]::InvalidData,
            $Plan.SourceRepository
        )
        $PSCmdlet.ThrowTerminatingError($errorRecord)
    }

    Assert-CgrApprovedSourceState -Repository $SourceRepository -SourceState $sourceState | Out-Null
    Assert-CgrLocalResourcePreflight -Plan $Plan | Out-Null

    $workflowPolicy = Get-CgrObjectProperty -InputObject $Plan -Name 'WorkflowActivation'
    if ($null -eq $workflowPolicy -or $workflowPolicy.SchemaVersion -ne 1) {
        throw 'Approved workflow activation evidence is missing. Recreate the plan before mutation.'
    }
    if ($workflowPolicy.ExistingDestination) {
        $actualEnabled = Get-CgrActionsEnabled -Repository $workflowPolicy.ExistingDestination -HostName $HostName
        if ($workflowPolicy.OriginalActionsEnabled -isnot [bool] -or $actualEnabled -ne $workflowPolicy.OriginalActionsEnabled) {
            throw 'Destination Actions permissions changed after planning. Recreate the plan before mutation.'
        }
        if ($workflowPolicy.HasWorkflows -and $actualEnabled -and -not $workflowPolicy.AllowWorkflowActivation) {
            throw 'Workflow publication requires explicit -AllowWorkflowActivation consent. No repository was changed.'
        }
    }

    if ($Plan.Mode -eq 'SameNameReplacement') {
        Assert-CgrSameNameReplacementConfirmation -Plan $Plan -Confirmation $SameNameConfirmation | Out-Null
        $intent = Initialize-CgrRecoveryIntent -Plan $Plan -ReportPath $ReportPath
        if ($Plan.ContentMode -eq 'FullHistory') {
            $result = Invoke-CgrSameNameFullHistoryReplacement -Plan $Plan -SourceRepository $SourceRepository -HostName $HostName -ReportPath $ReportPath -RecoveryIntent $intent
        }
        else {
            $result = Invoke-CgrSameNameSnapshotReplacement -Plan $Plan -SourceRepository $SourceRepository -HostName $HostName -ReportPath $ReportPath -RecoveryIntent $intent
        }
    }
    elseif ($Plan.Mode -eq 'ExistingDestinationReplacement') {
        Assert-CgrExistingDestinationReplacementConfirmation -Plan $Plan -Confirmation $ExistingDestinationConfirmation | Out-Null
        $existingDestination = Get-CgrRepository -Repository $Plan.DestinationRepository -HostName $HostName
        Assert-CgrApprovedDestinationState -Plan $Plan -Repository $existingDestination | Out-Null
        $intent = Initialize-CgrRecoveryIntent -Plan $Plan -ReportPath $ReportPath
        $result = Invoke-CgrExistingDestinationReplacement `
            -Plan $Plan -SourceRepository $SourceRepository -ExistingDestinationRepository $existingDestination `
            -HostName $HostName -ReportPath $ReportPath -RecoveryIntent $intent
    }
    else {
        $intent = Initialize-CgrRecoveryIntent -Plan $Plan -ReportPath $ReportPath
        Set-CgrRecoveryIntentStage -Intent $intent -Stage 'CreateRepository' -Outcome AttemptedUnknown -Repository $Plan.DestinationRepository
        try {
            $destination = New-CgrGitHubRepository -Repository $Plan.DestinationRepository -Visibility $Plan.DestinationVisibility -HostName $HostName -RecoveryIntent $intent
        }
        catch {
            $originalError = $_
            try {
                $unknownDestination = [pscustomobject] @{ FullName = $Plan.DestinationRepository; HtmlUrl = $null }
                $recoveryPath = Write-CgrMigrationRecoveryReport -Plan $Plan -DestinationRepository $unknownDestination `
                    -FailureStage 'CreateDestinationRepository' -ErrorRecord $originalError -RecoveryIntent $intent -PreferredReportPath $ReportPath
                Write-Warning (Protect-CgrDiagnosticText -Text "Destination creation failed or its outcome is unknown. Recovery report: $recoveryPath")
            }
            catch {
                Write-Warning (Protect-CgrDiagnosticText -Text "Destination creation failed or its outcome is unknown. Recovery reporting failed: $(Protect-CgrDiagnosticText -Exception $_.Exception)")
            }
            $PSCmdlet.ThrowTerminatingError($originalError)
        }
        if ($Plan.ContentMode -eq 'FullHistory') {
            $result = Invoke-CgrNewDestinationFullHistory -Plan $Plan -SourceRepository $SourceRepository -DestinationRepository $destination -HostName $HostName -ReportPath $ReportPath -RecoveryIntent $intent
        }
        else {
            $result = Invoke-CgrNewDestinationSnapshot -Plan $Plan -SourceRepository $SourceRepository -DestinationRepository $destination -HostName $HostName -ReportPath $ReportPath -RecoveryIntent $intent
        }
    }

    if ($null -ne $result) {
        $result | Add-Member -NotePropertyName RecoveryIntentPath -NotePropertyValue $intent.Path -Force
    }
    return $result
}
