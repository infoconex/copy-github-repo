function Enable-CgrPagesWorkflowActivationAfterRestore {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'This releases the temporary Pages-specific guard after the public command mutation gate and successful Pages verification.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [psobject] $DestinationRepository,
        [ValidateNotNullOrEmpty()] [string] $HostName = 'github.com'
    )

    Invoke-CgrGitHubApiMutation -Method PUT -Path "/repos/$($DestinationRepository.FullName)/actions/permissions" -Body @{ enabled = $true } -HostName $HostName | Out-Null
    $permissions = Get-CgrGitHubApi -Path "repos/$($DestinationRepository.FullName)/actions/permissions" -HostName $HostName
    # Preserve the JSON value's type, including singleton arrays.
    $enabled = $null
    if ($null -ne $permissions) {
        $enabledProperty = $permissions.PSObject.Properties['enabled']
        if ($null -ne $enabledProperty) { $enabled = $enabledProperty.Value }
    }
    if ($enabled -isnot [bool] -or -not $enabled) {
        $message = "The temporary Pages workflow activation guard could not be released for '$($DestinationRepository.FullName)'. Expected Actions permissions to report Boolean enabled=true. Check repository and organization Actions permissions."
        $exception = [System.InvalidOperationException]::new((Protect-CgrDiagnosticText -Text $message))
        throw [System.Management.Automation.ErrorRecord]::new($exception, 'PagesWorkflowActivationGuardReleaseFailed', [System.Management.Automation.ErrorCategory]::InvalidResult, $DestinationRepository.FullName)
    }
}
