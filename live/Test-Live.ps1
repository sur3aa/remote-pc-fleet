<#
.SYNOPSIS
    Builds the whole setup on a throwaway Windows PC and uses it for real.
.DESCRIPTION
    Installs MeshCentral with server/config.json, puts a stand-in for Cloudflare in front,
    checks it from outside, then adds this PC with Add-RemotePC.ps1.

    It installs a service, trusts a certificate and edits the hosts file, so it refuses to run
    anywhere except a GitHub Actions runner.
#>
#Requires -Version 7
#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'Only for a throwaway GitHub Actions PC. Nothing was changed.' }

$repo = Split-Path $PSScriptRoot
$work = Join-Path $env:RUNNER_TEMP 'live'
$name = 'mesh.example.com'
$mesh = Join-Path $work 'node_modules\meshcentral'
$results = [Collections.Generic.List[object]]::new()

function Add-Result([string]$What, [bool]$Ok, [string]$Detail) {
    $results.Add([pscustomobject]@{ Result = $Ok ? 'Pass' : 'FAIL'; What = $What; Detail = $Detail })
    Write-Host ('{0}  {1}  ({2})' -f ($Ok ? 'Pass' : 'FAIL'), $What, $Detail)
}
function Wait-Until([scriptblock]$Test, [int]$Seconds) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($clock.Elapsed.TotalSeconds -lt $Seconds) { if (& $Test) { return [math]::Round($clock.Elapsed.TotalSeconds) }; Start-Sleep 1 }
    -1
}
function Start-Mesh {
    $script:server = Start-Process node -ArgumentList $mesh -WorkingDirectory $work -PassThru -RedirectStandardOutput "$work\mesh.out" -RedirectStandardError "$work\mesh.err"
    $up = Wait-Until { (Test-NetConnection 127.0.0.1 -Port 4430 -WarningAction SilentlyContinue).TcpTestSucceeded } 120
    if ($up -lt 0) { Get-Content "$work\mesh.out", "$work\mesh.err"; throw 'MeshCentral did not start.' }
}
function Stop-Mesh { Get-CimInstance Win32_Process -Filter "Name='node.exe'" | Where-Object CommandLine -Like '*meshcentral*' | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; Start-Sleep 2 }
function Invoke-Ctrl { node "$mesh\meshctrl.js" @args --url ws://127.0.0.1:4430 --loginuser admin --loginkeyfile "$work\key.txt" }
function Get-Pc { $t = (Invoke-Ctrl ListDevices --json) -join "`n"; try { @($t | ConvertFrom-Json -AsHashtable) | Where-Object { $_ } } catch { Write-Host "ListDevices said: $t" } }
function Test-Online { [bool](Get-Pc | Where-Object { $_['conn'] -band 1 }) }
function Set-Door([string[]]$Bypass) { @{ port = 443; server = 4430; idleSeconds = 100; passphrase = $pass; bypass = $Bypass } | ConvertTo-Json | Set-Content "$work\door.json" }
function Get-Outside { & "$repo\checks\Test-RemoteAccess.ps1" -HostName $name -HomeAddress $lan -Ports 443, 4430, 4433 }

# ---- the server, with the settings from this repo
New-Item -ItemType Directory "$work\meshcentral-data" -Force | Out-Null
Copy-Item "$repo\server\config.json" "$work\meshcentral-data\config.json"
Push-Location $work
npm install meshcentral@1.3.3 --no-audit --no-fund --loglevel error
$pass = [guid]::NewGuid().ToString()
node $mesh --logintokenkey | Out-Null   # the first run only adds modules, then stops
node $mesh --createaccount admin --pass $pass --email admin@example.com
node $mesh --adminaccount admin
(node $mesh --logintokenkey | Where-Object { $_ -match '^[0-9a-fA-F]{160}$' }) | Set-Content "$work\key.txt"
Start-Mesh

# ---- the front door
Add-Content "$env:SystemRoot\System32\drivers\etc\hosts" "`n127.0.0.1 $name"
$cert = New-SelfSignedCertificate -DnsName $name -CertStoreLocation Cert:\LocalMachine\My
Export-PfxCertificate -Cert $cert -FilePath "$work\door.pfx" -Password (ConvertTo-SecureString $pass -AsPlainText -Force) | Out-Null
Export-Certificate -Cert $cert -FilePath "$work\door.cer" | Out-Null
Import-Certificate "$work\door.cer" -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
Set-Door '/agent.ashx', '/meshrelay.ashx'
$door = Start-Process node -ArgumentList "$repo\live\front-door.js", $work -PassThru -RedirectStandardError "$work\door.err"
if ((Wait-Until { Test-Path "$work\door.log" } 20) -lt 0) { Get-Content "$work\door.err"; throw 'The front door did not start.' }
$lan = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notmatch '^(127|169\.254)\.' } | Select-Object -First 1).IPAddress

# ---- from outside
$seen = Get-Outside; $seen | Format-Table -AutoSize | Out-String | Write-Host
Add-Result 'The outside check passes on the published settings' (-not ($seen | Where-Object { $_.Result -eq 'Fail' -or ($_.Result -ne 'Pass' -and $_.Check -notlike 'Port*') })) "$(@($seen).Count) checks"
Set-Door '*'; $seen = Get-Outside
Add-Result 'It fails when the bypass covers everything' (@($seen | Where-Object Result -EQ 'Fail').Count -eq 3) (($seen | Where-Object Result -EQ 'Fail').Check -join ', ')
Set-Door '/agent.ashx', '/meshrelay.ashx', '/control.ashx'; $seen = Get-Outside
Add-Result 'It fails when only the dashboard connection is open' (($seen | Where-Object Result -EQ 'Fail').Check -eq 'Dashboard connection needs a login') (($seen | Where-Object Result -EQ 'Fail').Check -join ', ')
Set-Door '/meshrelay.ashx'; $seen = Get-Outside
Add-Result 'It fails when agents are sent to the login' (($seen | Where-Object Result -EQ 'Fail').Check -eq 'Agents can reach /agent.ashx') (($seen | Where-Object Result -EQ 'Fail').Check -join ', ')
Set-Door '/agent.ashx', '/meshrelay.ashx'

# ---- does the dashboard really insist on 2FA?
function Get-SignIn { Stop-Mesh; Start-Mesh; node "$repo\live\sign-in.js" 4430 admin $pass }
$file = "$work\meshcentral-data\config.json"
$published = Get-Content $file -Raw
$said = Get-SignIn
Add-Result 'An account without 2FA has to set it up' ($said -eq 'asks') "the dashboard $said"
# The first version of this repo had the setting one level too high, where MeshCentral ignores it.
$published -replace '(?s)"passwordRequirements": \{\s*("force2factor": true)\s*\}', '$1' | Set-Content $file
$said = Get-SignIn
Add-Result 'This test notices the setting in the wrong place' ($said -eq 'lets in') "the dashboard $said"
Set-Content $file $published
Stop-Mesh; Start-Mesh
$said = (Invoke-Ctrl AddDeviceGroup --name TooEarly) -join ' '
Add-Result 'Without 2FA, the command line is refused too' ($said -match 'Two-factor authentication required') $said
$said = node "$repo\live\set-up-2fa.js" $work 4430 admin $pass
Add-Result 'The account can set up an authenticator code' ($said -eq 'done') $said
$said = (node "$mesh\meshctrl.js" ListDevices --url ws://127.0.0.1:4430 --loginuser admin --loginpass $pass) -join ' '
Add-Result 'After that, the password alone is not enough' ($said -match 'token|login') $said

# ---- add this PC
Invoke-Ctrl AddDeviceGroup --name Lab | Write-Host
$id = (((Invoke-Ctrl ListDeviceGroups --json) -join "`n" | ConvertFrom-Json -AsHashtable) | Select-Object -First 1)['_id'] -replace '^mesh//', ''
$agent = "http://127.0.0.1:4430/meshagents?id=4&meshid=$([uri]::EscapeDataString($id))&installflags=2"
# The server fetches the agent files when it first starts, so they can take a minute.
$t = Wait-Until { try { Invoke-WebRequest $agent -OutFile "$work\meshagent64-Lab.exe"; $true } catch { $false } } 120
if ($t -lt 0) { throw 'The server never offered the agent.' }
$hash = (Get-FileHash "$work\meshagent64-Lab.exe").Hash
powercfg /change standby-timeout-ac 30
& "$repo\client\Add-RemotePC.ps1" -Installer "$work\meshagent64-Lab.exe" -Sha256 $hash | Write-Host
$t = Wait-Until { Test-Online } 150
Add-Result 'The PC appears in the dashboard' ($t -ge 0) "$t s after the script"
$svc = Get-Service 'Mesh Agent' -ErrorAction SilentlyContinue
Add-Result 'The agent is a service that starts with Windows' ($svc.Status -eq 'Running' -and $svc.StartType -eq 'Automatic') "$($svc.Status), $($svc.StartType)"
$rules = (Get-Acl "$env:ProgramFiles\MeshSetup").Access | Where-Object { $_.AccessControlType -eq 'Allow' -and $_.IdentityReference -match '\\(Users|Authenticated Users|Everyone)$|^Everyone$' }
$canWrite = @($rules | Where-Object { [int64]$_.FileSystemRights -band 0x50000116 })   # write, append, or the generic rights
Add-Result 'Ordinary users cannot put files beside the installer' ($rules -and -not $canWrite) "$(@($rules).Count) rules for users, $($canWrite.Count) allow writing"
$ac = (powercfg /query SCHEME_CURRENT SUB_SLEEP STANDBYIDLE | Select-String 'Current AC Power Setting Index: (\S+)').Matches[0].Groups[1].Value
Add-Result 'It no longer sleeps on mains power' ([Convert]::ToInt64($ac, 16) -eq 0) "was 30 minutes, now $ac"

# ---- stay connected for longer than Cloudflare allows a quiet connection
function Get-DoorLog([string]$Pattern) { @(Get-Content "$work\door.log" | Where-Object { $_ -match $Pattern }) }
function Test-QuietSpell {
    $before = (Get-DoorLog 'close /agent\.ashx').Count
    Start-Sleep 130
    (Get-DoorLog 'close /agent\.ashx').Count - $before
}
$drops = Test-QuietSpell
Add-Result 'The PC stays connected through 130 quiet seconds' ($drops -eq 0 -and (Test-Online)) "dropped $drops time(s)"

# ---- install again from inside the old agent, which is how the real PCs were moved
function Get-AgentStart { (Get-CimInstance Win32_Process -Filter "Name='MeshAgent.exe'" | Sort-Object CreationDate | Select-Object -First 1).CreationDate }
function Invoke-ThroughAgent([string]$Command) {
    $node = (Get-Pc | Select-Object -First 1)['_id']
    Invoke-Ctrl RunCommand --id $node --run $Command | Write-Host
}
$old = Get-AgentStart
Invoke-ThroughAgent "powershell -NoProfile -ExecutionPolicy Bypass -File `"$repo\client\Add-RemotePC.ps1`" -Installer `"$work\meshagent64-Lab.exe`""
$t = Wait-Until { $now = Get-AgentStart; $now -and $now -ne $old -and (Test-Online) } 120
Add-Result 'Installing through the old agent works with the script' ($t -ge 0) "$t s, agent started $old, now $(Get-AgentStart)"

# ---- the same quiet spell without agentPing
Stop-Mesh
(Get-Content $file) -notmatch '"agentPing"' | Set-Content $file
Start-Mesh
Wait-Until { Test-Online } 150 | Out-Null
$idle = (Get-DoorLog 'close /agent\.ashx idle').Count
Test-QuietSpell | Out-Null
$idle = (Get-DoorLog 'close /agent\.ashx idle').Count - $idle
Add-Result 'Without agentPing, the quiet connection is cut' ($idle -ge 1) "cut $idle time(s) for being quiet"

Write-Host '---- connections, as the front door saw them'; Get-Content "$work\door.log"
$results | Format-Table -AutoSize -Wrap | Out-String | Write-Host
if ($results | Where-Object Result -EQ 'FAIL') { exit 1 }
