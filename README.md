# bb + Inkling on Windows, through a private GB10 gateway

This recipe connects **bb desktop 0.50.1** to **Pi 0.84.4** and an authenticated
OpenAI Chat Completions lane for **`inkling-2-mini`**. bb and Pi stay on the
Windows computer. Inference stays on the server. An SSH forward binds only
`127.0.0.1:18128` on both ends; there is no public model port and no change to bb's
normal launcher, default providers, or Windows PATH.

Companion repositories: [GB10 model recipe](https://github.com/sfproject-afk/gb10-inkling-recipe)
and [gateway recipe](https://github.com/sfproject-afk/inkling-gateway-recipe).
Install the gateway first; this repository does not provision that service or
its credentials.

## 1. Prepare the prerequisites

- Windows, PowerShell 7.4 or newer, Microsoft OpenSSH client, Node.js 22.19 or newer, and npm.
- Install the official [bb desktop 0.50.1](https://github.com/get-bb/bb/releases/tag/desktop-v0.50.1)
  Windows x64 release. Match the filename and SHA-256 to the
  [official release assets](https://github.com/get-bb/bb/releases/expanded_assets/desktop-v0.50.1).
  The checked installer is `bb-0.50.1-x64.exe`, SHA-256
  `9165806819498f565956a8b99854adcd2a240b0a200c0b25f3072ab05ef4a075`.
  The checked Windows alpha asset is unsigned; do not bypass OS warnings or controls.
- Configure a dedicated SSH host alias such as `inkling-example` in your OpenSSH config,
  without any additional local or remote forwards.
  Point it to your own server and least-privilege SSH account. Pre-enroll the host
  fingerprint after verifying it through a trusted channel, and confirm the account
  can forward to the remote loopback port. The launcher uses batch mode and strict
  host-key checking; it will not enroll keys or ask for SSH passwords.
- Obtain a **dedicated gateway key**, limited to the Inkling lane, from its
  operator. Do not reuse a broad legacy gateway key or paste a key into the recipe.

## 2. Install the pinned Pi and create its isolated profile

From the root of this repository, in PowerShell 7.4+:

```powershell
$root = Join-Path $env:LOCALAPPDATA 'BbInklingRecipe'
$pi = Join-Path $root 'pi-0.84.4'
$profile = Join-Path $root 'pi-profile'
New-Item -ItemType Directory -Path $pi,$profile -Force | Out-Null

npm.cmd install --prefix $pi --cache (Join-Path $root 'npm-cache') --registry https://registry.npmjs.org/ --save-exact --ignore-scripts --no-audit --no-fund '@earendil-works/pi-coding-agent@0.84.4'
if ($LASTEXITCODE -ne 0) { throw 'Pi installation failed.' }

$lock = Get-Content -LiteralPath (Join-Path $pi 'package-lock.json') -Raw | ConvertFrom-Json -AsHashtable
$installed = $lock.packages['node_modules/@earendil-works/pi-coding-agent']
$expected = 'sha512-jmOlrqUmvhh/siNWFRXjYLJzhKFIHNsAQaysRwzQPQFnPAaV/vhqHsLH/MBsIISA1Rjj7WTUFR3nJrpXoLx39w=='
if ($installed.version -cne '0.84.4' -or $installed.integrity -cne $expected) {
    throw 'Pi package does not match the pinned public registry artifact.'
}

$config = Join-Path $profile 'models.json'
if (Test-Path -LiteralPath $config) { throw 'Review the existing isolated profile before replacing it.' }
Copy-Item -LiteralPath .\config\models.json -Destination $config
```

In the same Windows account that will run bb, save the dedicated gateway key as
a DPAPI-protected SecureString. Keep this directory private to your Windows
account. The encrypted file cannot be reused under another Windows account
or on another machine.

```powershell
$keyFile = Join-Path $root 'key.clixml'
$secret = Read-Host 'Dedicated Inkling gateway key' -AsSecureString
try {
    if ($secret.Length -eq 0) { throw 'No key entered.' }
    Export-Clixml -InputObject $secret -LiteralPath $keyFile -NoClobber
} finally { $secret.Dispose() }
```

No key belongs in `models.json`, an SSH command line, terminal history, prompts,
or a commit. At runtime the launcher decrypts the local file and uses the key
for the authenticated model check and the bb/Pi child environment only. This is
not protection from an already-compromised Windows user account or process.

## 3. Start and check

Close any existing bb window yourself, then run:

```powershell
& .\scripts\Start-BbInkling.ps1 -SshAlias inkling-example
```

The script requires a free local port, starts and verifies ownership of its own
SSH tunnel, then checks the authenticated model catalog before launching bb. It
does not reuse or terminate an unknown listener. Keep this PowerShell window open
and close bb normally to shut down the launcher and its tunnel. It keeps stdout
and stderr attached to local log files for the lifetime of Electron. This avoids
the `EPIPE` first-start failure observed when the initiating terminal closed its
pipe while bb's updater was still writing. Keep the local logs private.

In a disposable bb workspace, select **Pi → Inkling-2-Mini (GB10 gateway)**.
For a live canary, copy [the synthetic fixture](examples/read-only-canary.txt)
into that workspace, then ask:

> Read only `read-only-canary.txt` with the read tool. Return just the value
> after the equals sign. Do not read any other file.

Check that bb shows a single successful read of that fixture, a returned tool
result, and the exact marker as the final answer. Model discovery alone does not
prove that a live tool call completed. Do not use a production workspace for
this check. Read-only mode disables write, shell tools, and automatic discovery
of local extensions, skills, prompts, and context files. It is not a filesystem
sandbox; use an appropriately isolated user/workspace for sensitive work.

The profile deliberately advertises text only. Image support on other gateway
routes does not imply vision is enabled for this client. It preserves streaming
usage and the model's `reasoning_effort` field. The model backend, not bb, owns
prefix/KV caching: check `usage.prompt_tokens_details.cached_tokens` on a repeat
request with a stable prefix and do not cache complete private responses across
users. This launcher neither enables nor certifies cross-tenant caching.

## Operator-managed delegation (pilot)

Start with one lead and one worker in a disposable project. The operator can use
the installed bb CLI (`bb thread spawn --help`) to create a native child with
`--parent-thread <lead-id>` and `--parent-notifications auto`; use the project's
valid environment and provider, and pass only the needed excerpts. Verify the
stored link with `bb thread show <child-id> --json`. After completion, retrieve
the actual answer with `bb thread output <child-id> --json`; do not treat an
automatic notification as the answer. In a three-worker pilot, we observed that
batched notifications could contain child IDs and completion statuses without
their outputs. Fetch results independently before passing verified evidence to
the lead.

A known-good catalog entry and one completed canary validate the connection, not
autonomous task orchestration or general worker reliability. Increase concurrency
gradually using the gateway's limits and keep each worker's request small. Prefer
`low` reasoning for small, well-defined tasks; use deeper reasoning when the work
is genuinely difficult or a simpler attempt failed verification. Autonomous
delegation requires a separately reviewed queue, scoped tools, limits, and
approval for effects beyond read-only work; this recipe does not turn it on.

## Offline validation and upstream sources

```powershell
& .\tests\Test-Recipe.ps1
```

The tests do not start an app, install packages, read a real key, open a tunnel,
or call a network service. They verify the model profile, fail-closed SSH
argument construction, secret-free command arguments, process environment, and
PowerShell syntax.

- [bb 0.50.1 provider setup and bundled CLI](https://github.com/get-bb/bb/blob/desktop-v0.50.1/packages/bb-app/README.md#provider-credentials)
- [bb orchestration and parent/child threads](https://getbb.app/guides/orchestrate-coding-agents)
- [Pi 0.84.4 models and compatibility](https://github.com/earendil-works/pi/blob/v0.84.4/packages/coding-agent/docs/models.md)
- [Pi 0.84.4 read-only CLI flags](https://github.com/earendil-works/pi/blob/v0.84.4/packages/coding-agent/README.md)
- [Official Pi npm artifact metadata](https://registry.npmjs.org/@earendil-works%2Fpi-coding-agent/0.84.4)
- [PowerShell Start-Process options](https://learn.microsoft.com/powershell/module/microsoft.powershell.management/start-process?view=powershell-7.4)
- Upstream terms: [bb](https://github.com/get-bb/bb/blob/desktop-v0.50.1/LICENSE),
  [Pi](https://github.com/earendil-works/pi/blob/v0.84.4/LICENSE), and
  [Inkling-2-Mini model card](https://huggingface.co/thinkingmachines/Inkling-2-Mini).
  No upstream package, model weights, or recovery logs are distributed here.
