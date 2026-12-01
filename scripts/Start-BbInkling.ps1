#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SshAlias,
    [string]$BbExecutable = (Join-Path $env:LOCALAPPDATA 'Programs\bb\bb.exe')
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if (-not $IsWindows) { throw 'This recipe is for native Windows bb.' }
. (Join-Path $PSScriptRoot 'Launcher.Policy.ps1')

if (Get-Process -Name bb -ErrorAction SilentlyContinue) {
    throw 'Close your existing bb window first; this launcher never closes it for you.'
}
$argsForTunnel = Get-InklingTunnelArguments -SshAlias $SshAlias
$root = Join-Path $env:LOCALAPPDATA 'BbInklingRecipe'
$profile = Join-Path $root 'pi-profile'
$piPackage = Join-Path $root 'pi-0.84.4\node_modules\@earendil-works\pi-coding-agent'
$piManifest = Join-Path $piPackage 'package.json'
$piCli = Join-Path $piPackage 'dist\bundle\cli.js'
$modelConfig = Join-Path $profile 'models.json'
$template = Join-Path (Split-Path -Parent $PSScriptRoot) 'config\models.json'
$keyFile = Join-Path $root 'key.clixml'
$node = (Get-Command node.exe -CommandType Application | Select-Object -First 1).Source
$ssh = (Get-Command ssh.exe -CommandType Application | Select-Object -First 1).Source
foreach ($file in @($BbExecutable, $piManifest, $piCli, $modelConfig, $keyFile)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Required local file is missing: $file" }
}
if ([Diagnostics.FileVersionInfo]::GetVersionInfo($BbExecutable).ProductVersion -notmatch '^0\.50\.1(?:\.0)?$') {
    throw 'This recipe is pinned to bb desktop 0.50.1.'
}
if ((Get-Content -LiteralPath $piManifest -Raw | ConvertFrom-Json).version -cne '0.84.4') {
    throw 'This recipe is pinned to Pi 0.84.4.'
}
if ((Get-FileHash -LiteralPath $modelConfig).Hash -cne (Get-FileHash -LiteralPath $template).Hash) {
    throw 'The deployed profile differs from the reviewed loopback config.'
}
if (Get-NetTCPConnection -LocalPort 18128 -State Listen -ErrorAction SilentlyContinue) {
    throw 'Port 18128 is already listening; refusing to send the key to or stop an unknown listener.'
}

$tunnel = $null
$secure = $null
$key = $null
$childEnvironment = $null
try {
    $tunnel = Start-Process -FilePath $ssh -ArgumentList $argsForTunnel -WindowStyle Hidden -PassThru
    $ownedForward = $false
    for ($i = 0; $i -lt 48; $i++) {
        if ($tunnel.HasExited) { throw 'SSH failed to establish the private forward.' }
        $listeners = @(Get-NetTCPConnection -LocalAddress '127.0.0.1' -LocalPort 18128 -State Listen -ErrorAction SilentlyContinue)
        if (@($listeners | Where-Object { $_.OwningProcess -eq $tunnel.Id }).Count -eq 1) {
            $ownedForward = $true
            break
        }
        Start-Sleep -Milliseconds 250
    }
    if (-not $ownedForward) { throw 'The newly started SSH process did not own the loopback listener.' }

    $secure = Import-Clixml -LiteralPath $keyFile
    if ($secure -isnot [securestring] -or $secure.Length -eq 0) { throw 'Invalid encrypted local key file.' }
    $key = [Net.NetworkCredential]::new('', $secure).Password
    try {
        $catalog = Invoke-RestMethod -Uri 'http://127.0.0.1:18128/v1/models' -TimeoutSec 6 -NoProxy -MaximumRedirection 0 -Headers @{ Authorization = "Bearer $key" }
    } catch { throw 'The authenticated model catalog failed; check the remote lane and its key.' }
    if ($catalog.data.id -notcontains 'inkling-2-mini') { throw 'The authenticated route did not advertise inkling-2-mini.' }

    $childEnvironment = New-InklingBbEnvironment -PiProfile $profile -NodeExecutable $node -PiCli $piCli -Bearer $key -ExistingNoProxy $env:NO_PROXY
    $logs = Join-Path $root 'local-logs'
    $null = New-Item -ItemType Directory -Path $logs -Force
    $stamp = [Guid]::NewGuid().ToString('N')
    # Keep redirection handles open until Electron quits; a short-lived spawning
    # shell can otherwise break updater stdout/stderr and produce EPIPE.
    $options = @{
        FilePath = $BbExecutable
        Environment = $childEnvironment
        RedirectStandardOutput = (Join-Path $logs "$stamp.stdout.log")
        RedirectStandardError = (Join-Path $logs "$stamp.stderr.log")
        PassThru = $true
        Wait = $true
    }
    $app = Start-Process @options
    if ($app.ExitCode -ne 0) { throw "bb exited with code $($app.ExitCode); review the private log locally." }
} finally {
    if ($null -ne $childEnvironment) { $childEnvironment.Remove('INKLING_GATEWAY_API_KEY') }
    $key = $null
    if ($secure -is [securestring]) { $secure.Dispose() }
    # Stop only the specific tunnel this invocation started; never a pre-existing listener.
    if ($null -ne $tunnel -and -not $tunnel.HasExited) {
        Stop-Process -InputObject $tunnel -ErrorAction SilentlyContinue
    }
}
