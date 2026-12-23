function New-CgrWizardActivitySink {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions',
        '',
        Justification = 'This presentation factory initializes in-memory renderer state and returns a scriptblock; it does not mutate GitHub or external state.'
    )]
    [CmdletBinding()]
    param()

    $state = [pscustomobject] @{
        Interactive = Test-CgrInteractiveTerminal
        StartedAt = @{}
        SpinnerFrames = @('|', '/', '-', '\')
        SpinnerIndex = 0
        ProgressId = 417
    }

    $writer = ${function:Write-CgrWizardActivityEvent}
    return {
        param([psobject] $ActivityEvent)
        & $writer -ActivityEvent $ActivityEvent -PresentationState $state
    }.GetNewClosure()
}
