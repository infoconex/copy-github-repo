function Send-CgrActivityEvent {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $Name,

        [Parameter(Mandatory)]
        [ValidateSet('Started', 'Progress', 'Completed', 'Info', 'Warning', 'Failed')]
        [string] $State,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $Message,

        [Nullable[int]] $Current,

        [Nullable[int]] $Total
    )

    $sink = Get-Variable -Name CgrActivitySink -ValueOnly -ErrorAction SilentlyContinue
    if ($null -eq $sink) {
        return
    }

    $activityEvent = [pscustomobject] @{
        PSTypeName = 'CopyGitHubRepo.ActivityEvent'
        Name = $Name
        State = $State
        Message = Protect-CgrDiagnosticText -Text $Message
        Timestamp = [DateTimeOffset]::UtcNow
        Current = $Current
        Total = $Total
    }

    & $sink $activityEvent | Out-Null
}
