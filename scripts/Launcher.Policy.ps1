function Get-InklingTunnelArguments {
    param([Parameter(Mandatory)][string]$SshAlias)
    if ($SshAlias -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$') {
        throw 'Give a host alias from your OpenSSH config, not an option or command.'
    }
    @('-nNT', '-o', 'BatchMode=yes', '-o', 'ExitOnForwardFailure=yes',
        '-o', 'StrictHostKeyChecking=yes', '-o', 'ConnectTimeout=8',
        '-o', 'ServerAliveInterval=25', '-o', 'ServerAliveCountMax=3',
        '-L', '127.0.0.1:18128:127.0.0.1:18128', $SshAlias)
}

function New-InklingBbEnvironment {
    param(
        [Parameter(Mandatory)][string]$PiProfile,
        [Parameter(Mandatory)][string]$NodeExecutable,
        [Parameter(Mandatory)][string]$PiCli,
        [Parameter(Mandatory)][string]$Bearer,
        [string]$ExistingNoProxy
    )
    $argsForPi = @($PiCli, '--tools', 'read', '--no-approve', '--no-extensions',
        '--no-skills', '--no-prompt-templates', '--no-context-files')
    $noProxy = @($ExistingNoProxy, '127.0.0.1', 'localhost') |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    @{
        PI_CODING_AGENT_DIR = $PiProfile
        PI_TELEMETRY = 'false'
        BB_TELEMETRY = 'false'
        BB_PI_BRIDGE_COMMAND = $NodeExecutable
        BB_PI_BRIDGE_ARGS = (ConvertTo-Json -InputObject $argsForPi -Compress)
        INKLING_GATEWAY_API_KEY = $Bearer
        NO_PROXY = ($noProxy -join ',')
    }
}
