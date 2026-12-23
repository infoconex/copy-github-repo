function New-CgrGitHubRepository {
    <#
    .SYNOPSIS
    Creates a repository and binds the returned identity to a readback.

    .DESCRIPTION
    Uses the create API response to establish the new repository identity.
    A name-only readback cannot establish that this operation created it.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions',
        '',
        Justification = 'The public command performs the ShouldProcess gate before this boundary.'
    )]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$')]
        [string] $Repository,

        [Parameter(Mandatory)]
        [ValidateSet('public', 'private', 'internal')]
        [string] $Visibility,

        [ValidateNotNullOrEmpty()]
        [string] $HostName = 'github.com',

        [AllowNull()]
        [psobject] $RecoveryIntent
    )

    $normalizedRepository = ConvertTo-CgrRepositoryName -Repository $Repository
    $owner, $name = $normalizedRepository.Split('/', 2)
    $ownerInfo = Get-CgrGitHubApi -Path "users/$owner" -HostName $HostName
    $ownerType = [string] (Get-CgrObjectProperty -InputObject $ownerInfo -Name 'type')
    if ($ownerType -eq 'Organization') {
        $createPath = "orgs/$owner/repos"
        $body = @{ name = $name; visibility = $Visibility }
    }
    elseif ($ownerType -eq 'User') {
        $authenticatedUser = Get-CgrGitHubApi -Path 'user' -HostName $HostName
        $login = [string] (Get-CgrObjectProperty -InputObject $authenticatedUser -Name 'login')
        if ($login -ne $owner -or $Visibility -eq 'internal') {
            throw [System.InvalidOperationException]::new('The requested personal repository owner or visibility cannot be created by the authenticated user.')
        }
        $createPath = 'user/repos'
        $body = @{ name = $name; private = ($Visibility -eq 'private') }
    }
    else {
        throw [System.InvalidOperationException]::new('The repository owner type could not be established. Creation was not attempted.')
    }

    Send-CgrActivityEvent -Name 'CreateRepository' -State Started -Message "Create repository '$normalizedRepository'"
    $created = Invoke-CgrGitHubApiMutation -Method POST -Path $createPath -Body $body -HostName $HostName
    $createdId = Get-CgrObjectProperty -InputObject $created -Name 'id'
    $createdNodeId = [string] (Get-CgrObjectProperty -InputObject $created -Name 'node_id')
    $createdName = [string] (Get-CgrObjectProperty -InputObject $created -Name 'full_name')
    if ($null -eq $createdId -or [long] $createdId -le 0 -or [string]::IsNullOrWhiteSpace($createdNodeId) -or $createdName -ne $normalizedRepository) {
        throw [System.InvalidOperationException]::new('The create response did not establish the requested repository identity. Ownership is unknown and publication was stopped.')
    }
    if ($RecoveryIntent) {
        Set-CgrRecoveryIntentStage -Intent $RecoveryIntent -Stage 'CreateRepository' -Outcome ResponseReceived -Repository $createdName -RepositoryId $createdId -RepositoryNodeId $createdNodeId
    }

    $createdRepository = Get-CgrRepository -Repository $normalizedRepository -HostName $HostName
    $readId = Get-CgrObjectProperty -InputObject $createdRepository -Name 'Id'
    $readNodeId = [string] (Get-CgrObjectProperty -InputObject $createdRepository -Name 'NodeId')
    $readName = [string] (Get-CgrObjectProperty -InputObject $createdRepository -Name 'FullName')
    if ($RecoveryIntent) {
        Set-CgrRecoveryIntentStage -Intent $RecoveryIntent -Stage 'ReadCreatedRepository' -Outcome Observed -Repository $readName -RepositoryId $readId -RepositoryNodeId $readNodeId
    }
    if ($readId -ne $createdId -or $readNodeId -cne $createdNodeId -or $readName -ne $normalizedRepository) {
        throw [System.InvalidOperationException]::new('The created repository identity did not match its readback. Publication was stopped.')
    }
    if ($RecoveryIntent) {
        Set-CgrRecoveryIntentStage -Intent $RecoveryIntent -Stage 'ReadCreatedRepository' -Outcome Verified -Repository $readName -RepositoryId $readId -RepositoryNodeId $readNodeId
    }

    $guardRequested = Get-Variable -Name CgrPagesWorkflowActivationGuardRequested -Scope Script -ErrorAction SilentlyContinue
    if ($guardRequested -and [bool] $guardRequested.Value) {
        $permissionsPath = "/repos/$normalizedRepository/actions/permissions"
        if ($RecoveryIntent) {
            Set-CgrRecoveryIntentStage -Intent $RecoveryIntent -Stage 'DisablePagesActions' -Outcome AttemptedUnknown -Repository $normalizedRepository -RepositoryId $createdId
        }
        Invoke-CgrGitHubApiMutation -Method PUT -Path $permissionsPath -Body @{ enabled = $false } -HostName $HostName | Out-Null
        if ($RecoveryIntent) {
            Set-CgrRecoveryIntentStage -Intent $RecoveryIntent -Stage 'DisablePagesActions' -Outcome ResponseReceived -Repository $normalizedRepository -RepositoryId $createdId
        }
        $permissions = Get-CgrGitHubApi -Path $permissionsPath -HostName $HostName
        # Preserve the JSON value's type, including singleton arrays.
        $enabled = $null
        if ($null -ne $permissions) {
            $enabledProperty = $permissions.PSObject.Properties['enabled']
            if ($null -ne $enabledProperty) { $enabled = $enabledProperty.Value }
        }
        if ($enabled -isnot [bool] -or $enabled) {
            $message = "The GitHub Pages workflow activation guard could not be verified for '$normalizedRepository'. Expected Actions permissions to report Boolean enabled=false. Check repository and organization Actions permissions before retrying. Migration stopped before publication."
            $exception = [System.InvalidOperationException]::new((Protect-CgrDiagnosticText -Text $message))
            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                $exception, 'PagesWorkflowActivationGuardVerificationFailed', [System.Management.Automation.ErrorCategory]::InvalidResult, $normalizedRepository
            )
            $PSCmdlet.ThrowTerminatingError($errorRecord)
        }
        if ($RecoveryIntent) {
            Set-CgrRecoveryIntentStage -Intent $RecoveryIntent -Stage 'DisablePagesActions' -Outcome Verified -Repository $normalizedRepository -RepositoryId $createdId
        }
    }

    Send-CgrActivityEvent -Name 'CreateRepository' -State Completed -Message "Create repository '$normalizedRepository'"
    return $createdRepository
}
