$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'scripts\Launcher.Policy.ps1')

function Assert($Condition, [string]$Label) {
    if (-not $Condition) { throw "FAIL: $Label" }
    Write-Output "PASS: $Label"
}

$argsForTunnel = Get-InklingTunnelArguments -SshAlias 'inkling-example'
Assert (($argsForTunnel -join ' ') -ceq (
    '-nNT -o BatchMode=yes -o ExitOnForwardFailure=yes -o StrictHostKeyChecking=yes ' +
    '-o ConnectTimeout=8 -o ServerAliveInterval=25 -o ServerAliveCountMax=3 ' +
    '-L 127.0.0.1:18128:127.0.0.1:18128 inkling-example'
)) 'SSH forwards over loopback with strict host and forwarding checks'

foreach ($invalid in @('-oProxyCommand=unexpected', 'alias with spaces', 'user@host', 'host;other')) {
    $rejected = $false
    try { $null = Get-InklingTunnelArguments -SshAlias $invalid } catch { $rejected = $true }
    Assert $rejected 'rejects unsafe SSH alias'
}

$dummy = @{ PiProfile = 'X:\example profile'; NodeExecutable = 'X:\node.exe';
    PiCli = 'X:\pi install\cli.js'; Bearer = 'synthetic-only'; ExistingNoProxy = 'existing.example' }
$envMap = New-InklingBbEnvironment @dummy
$launchArgs = @($envMap['BB_PI_BRIDGE_ARGS'] | ConvertFrom-Json)
Assert (($launchArgs -join '|') -ceq 'X:\pi install\cli.js|--tools|read|--no-approve|--no-extensions|--no-skills|--no-prompt-templates|--no-context-files') 'read-only Pi with no discovered project resources'
Assert ($envMap['INKLING_GATEWAY_API_KEY'] -ceq 'synthetic-only' -and
    $envMap['BB_PI_BRIDGE_ARGS'] -notmatch 'synthetic-only') 'key only in child process environment'
Assert ($envMap['NO_PROXY'] -ceq 'existing.example,127.0.0.1,localhost') 'dedicated child bypasses proxies for loopback'

$profile = Get-Content -LiteralPath (Join-Path $repo 'config\models.json') -Raw | ConvertFrom-Json
$provider = $profile.providers.'inkling-local'
Assert ($provider.baseUrl -ceq 'http://127.0.0.1:18128/v1' -and
    $provider.api -ceq 'openai-completions' -and
    $provider.apiKey -ceq '$INKLING_GATEWAY_API_KEY') 'Pi profile uses dedicated loopback endpoint and a variable placeholder'
Assert ($provider.models[0].id -ceq 'inkling-2-mini' -and
    ($provider.models[0].input -join ',') -ceq 'text' -and
    $provider.compat.maxTokensField -ceq 'max_tokens' -and
    $provider.compat.supportsUsageInStreaming) 'tested text route and streaming usage contract'

foreach ($file in (Get-ChildItem -LiteralPath (Join-Path $repo 'scripts') -File -Filter '*.ps1')) {
    $tokens = $null
    $parseErrors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$parseErrors)
    Assert ($parseErrors.Count -eq 0) "PowerShell parses $($file.Name)"
}
