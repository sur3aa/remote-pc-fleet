# Runbook

`mesh.example.com` stands for your own address throughout.

## Set up the server

You need one Windows PC that stays on, and a domain on Cloudflare.

1. Install Node.js LTS. In `C:\MeshCentral`, run `npm.cmd install meshcentral`. Use `npm.cmd`, because PowerShell can block `npm.ps1`.
2. Put [`config.json`](../server/config.json) in `C:\MeshCentral\meshcentral-data` and change the address.
3. Install MeshCentral as a Windows service that starts automatically.
4. In Cloudflare Zero Trust, create a tunnel and install `cloudflared` as a service. Send `mesh.example.com` to `http://127.0.0.1:4430`.
5. Create two Access applications:

   | Application | Covers | Rule |
   | --- | --- | --- |
   | Dashboard | `mesh.example.com`, every path | Allow only your own email |
   | Agents | `/agent.ashx` and `/meshrelay.ashx` | Bypass |

   Cloudflare uses the most specific path, so everything else still asks for the code. Write both agent paths out in full. `/*.ashx` would open the dashboard's own connection too.
6. `newAccounts` is off. Turn it on, create your account and sign in. It should make you set up 2FA straight away. If it doesn't, `force2factor` is in the wrong place: it belongs inside `passwordRequirements`. Save the backup codes offline, then turn `newAccounts` off again.
7. From another network, run [`Test-RemoteAccess.ps1`](../checks/Test-RemoteAccess.ps1). Don't add a PC until it passes. "Unknown" isn't a pass: it means the check couldn't see.

## Add a PC

1. In the dashboard, download the Windows agent (background only, x64).
2. Put it on a USB stick beside `Add-RemotePC.bat` and `Add-RemotePC.ps1`.
3. On the PC, double-click `Add-RemotePC.bat` and accept the admin prompt.
4. It should appear in the dashboard within about 2 minutes.

Treat the stick like a key. Anyone who runs it adds a PC to your dashboard.

Did you use the script from v1.1.0 or earlier? It left a copy in `C:\ProgramData\MeshSetup`, where any user can add files, and a task that runs it as SYSTEM. The task only runs when somebody starts it. Remove both from an admin PowerShell:

```powershell
Unregister-ScheduledTask InstallMeshAgent -Confirm:$false
Remove-Item C:\ProgramData\MeshSetup -Recurse
```

## Change the settings

Replace the whole file from an admin PowerShell. Don't paste into Notepad.

```powershell
@'
<the full JSON>
'@ | Set-Content C:\MeshCentral\meshcentral-data\config.json -Encoding ascii
Restart-Service MeshCentral
```

## When something breaks

| Symptom | Check first |
| --- | --- |
| Every PC is offline | Is the server on and online? Are the `MeshCentral` and `cloudflared` services running? |
| Every PC is offline but the dashboard opens | Is the Agents bypass still there? Run the outside check. |
| One PC is offline | Is it asleep or off? Is its `Mesh Agent` service running? |
| PCs drop and come back | Is `agentPing` under 100 seconds? |
| The server won't start after a change | Is `config.json` valid? `Get-Content config.json -Raw \| ConvertFrom-Json` needs PowerShell 7. |
| Screen sharing is slow | Lower the quality to about 50%, then check the server's upload speed. |

## If the tunnel token leaks

1. Rotate it in Cloudflare.
2. On the server, run `cloudflared.exe service uninstall`, then `cloudflared.exe service install <new token>`.
3. Never put it in a screenshot, a chat or this repo.
