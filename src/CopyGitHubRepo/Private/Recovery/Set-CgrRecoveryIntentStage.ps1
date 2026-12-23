function Set-CgrRecoveryIntentStage {
    <#
    .SYNOPSIS
    Persists a new recovery event before updating the in-memory record.

    .DESCRIPTION
    An attempted operation has an unknown outcome until a response or verified
    identity is recorded. Failed persistence leaves the previous record intact and retains any new
    observation in memory for the recovery report.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'This private helper records evidence for an already approved operation.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [psobject] $Intent,
        [Parameter(Mandatory)] [string] $Stage,
        [Parameter(Mandatory)] [ValidateSet('AttemptedUnknown', 'ResponseReceived', 'Observed', 'Verified', 'Completed')] [string] $Outcome,
        [string] $Repository,
        [Nullable[long]] $RepositoryId,
        [string] $RepositoryNodeId
    )

    $next = $Intent.Record.PSObject.Copy()
    $now = [DateTimeOffset]::UtcNow.ToString('o')
    $next.UpdatedAtUtc = $now
    $stageEvent = [pscustomobject] @{
        Stage = $Stage
        Outcome = $Outcome
        RecordedAtUtc = $now
        Repository = $Repository
        RepositoryId = $RepositoryId
        RepositoryNodeId = $RepositoryNodeId
    }
    $next.Events = @($Intent.Record.Events) + @($stageEvent)
    if ($Outcome -ne 'AttemptedUnknown') {
        $Intent.UnpersistedObservation = $stageEvent
    }
    Write-CgrRecoveryIntent -Path $Intent.Path -Record $next
    $Intent.Record = $next
    $Intent.UnpersistedObservation = $null
}
