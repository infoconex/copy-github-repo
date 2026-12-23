function Get-CgrCurrentOperationContext {
    <#
    .SYNOPSIS
    Retrieves the operation context for the current invocation.
    .DESCRIPTION
    PowerShell's caller scope carries the public invocation context through private
    operations. Standalone private calls receive finite defaults.
    #>
    [CmdletBinding()]
    param()

    $context = Get-Variable -Name CgrOperationContext -ValueOnly -ErrorAction SilentlyContinue
    if ($null -eq $context) { return New-CgrOperationContext }
    return $context
}
