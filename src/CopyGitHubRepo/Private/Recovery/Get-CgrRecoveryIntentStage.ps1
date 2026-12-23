function Get-CgrRecoveryIntentStage {
    <#
    .SYNOPSIS
    Returns the latest durable event for a recovery stage.

    .DESCRIPTION
    Returns the latest observation, including an observation whose write failed.
    An attempted event alone does not establish a remote outcome.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()] [psobject] $Intent,
        [Parameter(Mandatory)] [string] $Stage
    )

    if ($null -eq $Intent) { return $null }
    if ($Intent.UnpersistedObservation -and $Intent.UnpersistedObservation.Stage -eq $Stage) {
        return $Intent.UnpersistedObservation
    }
    return $Intent.Record.Events | Where-Object { $_.Stage -eq $Stage } | Select-Object -Last 1
}
