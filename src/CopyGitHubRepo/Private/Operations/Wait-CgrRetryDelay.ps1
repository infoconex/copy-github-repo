function Wait-CgrRetryDelay {
    <#
    .SYNOPSIS
    Waits for a read retry without delaying cancellation.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [ValidateRange(0, 2147483647)] [int] $Milliseconds,
        [Parameter(Mandatory)] [System.Threading.CancellationToken] $CancellationToken
    )

    $CancellationToken.ThrowIfCancellationRequested()
    if ($CancellationToken.CanBeCanceled) {
        if ($CancellationToken.WaitHandle.WaitOne($Milliseconds)) { $CancellationToken.ThrowIfCancellationRequested() }
    }
    else {
        Start-Sleep -Milliseconds $Milliseconds
    }
    $CancellationToken.ThrowIfCancellationRequested()
}
