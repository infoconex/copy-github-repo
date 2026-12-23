function Invoke-CgrGitCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $HostName,

        [string[]] $ArgumentList = @(),

        [hashtable] $Environment = @{},

        [ValidateSet('GitControl', 'GitTransfer', 'LocalVerification')]
        [string] $Operation = 'GitControl',

        [AllowNull()] [Nullable[long]] $SizeBytes
    )

    $credentialHelperKey = "credential.https://$HostName.helper"
    $prefixArgumentList = @(
        '-c'
        "$credentialHelperKey="
        '-c'
        "$credentialHelperKey=!gh auth git-credential"
    )

    $effectiveEnvironment = @{
        GIT_TERMINAL_PROMPT = '0'
    }
    foreach ($name in $Environment.Keys) {
        $effectiveEnvironment[$name] = $Environment[$name]
    }

    $commandIndex = if ($ArgumentList.Count -ge 2 -and $ArgumentList[0] -eq '-C') { 2 } else { 0 }
    $command = if ($ArgumentList.Count -gt $commandIndex) { $ArgumentList[$commandIndex] } else { '' }
    if ($command -eq 'lfs' -and $ArgumentList.Count -gt ($commandIndex + 1)) {
        $command = $ArgumentList[$commandIndex + 1]
    }
    if (-not $PSBoundParameters.ContainsKey('Operation') -and $command -in @('clone', 'fetch', 'push')) {
        $Operation = 'GitTransfer'
    }

    $nativeParameters = @{
        FilePath = 'git'
        PrefixArgumentList = $prefixArgumentList
        ArgumentList = $ArgumentList
        Environment = $effectiveEnvironment
        Operation = $Operation
        OperationContext = Get-CgrCurrentOperationContext
        RemoteMutation = $command -eq 'push'
    }
    if ($PSBoundParameters.ContainsKey('SizeBytes')) { $nativeParameters.SizeBytes = $SizeBytes }
    Invoke-CgrNativeCommand @nativeParameters
}
