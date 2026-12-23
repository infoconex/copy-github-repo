function Invoke-CgrWithActivitySink {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [scriptblock] $Sink,

        [Parameter(Mandatory)]
        [scriptblock] $Action
    )

    # The local scope restores the caller's sink when this invocation exits.
    Set-Variable -Name CgrActivitySink -Scope Local -Value $Sink
    & $Action
}
