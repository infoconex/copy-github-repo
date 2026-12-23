function Initialize-CgrRecoveryIntent {
    <#
    .SYNOPSIS
    Creates durable recovery intent before a repository mutation can begin.

    .DESCRIPTION
    Records reviewed names and identities without claiming that a destination
    exists. The unique file remains available after success or interruption.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [psobject] $Plan,
        [string] $ReportPath
    )

    $operationId = [guid]::NewGuid().ToString('N')
    $directory = if ([string]::IsNullOrWhiteSpace($ReportPath)) {
        Join-Path (Get-Location) '.copy-github-repo/recovery'
    }
    else {
        $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ReportPath) | Split-Path -Parent
    }
    $path = [System.IO.Path]::GetFullPath((Join-Path $directory "$operationId.intent.json"))
    $sourceState = Get-CgrObjectProperty -InputObject $Plan -Name 'SourceState'
    $destinationState = Get-CgrObjectProperty -InputObject $Plan -Name 'DestinationState'
    $now = [DateTimeOffset]::UtcNow.ToString('o')
    $record = [pscustomobject] @{
        SchemaVersion = 1
        OperationId = $operationId
        CreatedAtUtc = $now
        UpdatedAtUtc = $now
        Mode = Get-CgrObjectProperty -InputObject $Plan -Name 'Mode'
        ContentMode = Get-CgrObjectProperty -InputObject $Plan -Name 'ContentMode'
        SourceRepository = Get-CgrObjectProperty -InputObject $Plan -Name 'SourceRepository'
        SourceRepositoryId = Get-CgrObjectProperty -InputObject $sourceState -Name 'RepositoryId'
        DestinationRepository = Get-CgrObjectProperty -InputObject $Plan -Name 'DestinationRepository'
        OriginalDestinationRepositoryId = Get-CgrObjectProperty -InputObject $destinationState -Name 'RepositoryId'
        ArchiveRepository = Get-CgrObjectProperty -InputObject $Plan -Name 'ArchiveRepository'
        Events = @()
    }
    Write-CgrRecoveryIntent -Path $path -Record $record -CreateNew
    [pscustomobject] @{ Path = $path; Record = $record; UnpersistedObservation = $null }
}
