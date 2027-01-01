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

   Cloudflare uses the most specific path, so everything else still asks for the code.
6. Check that 2FA is really required: an account without it should be asked to set it up straight after signing in. `force2factor` has to be inside `passwordRequirements`.
7. `newAccounts` is off. Turn it on, create your account, turn on 2FA, save the backup codes offline, then turn it off again.
8. From another network, run [`Test-RemoteAccess.ps1`](../checks/Test-RemoteAccess.ps1). Don't add a PC until it passes.

## Add a PC

1. In the dashboard, download the Windows agent (background only, x64).
2. Put it on a USB stick beside `Add-RemotePC.bat` and `Add-RemotePC.ps1`.
3. On the PC, double-click `Add-RemotePC.bat` and accept the admin prompt.
4. It should appear in the dashboard within about 2 minutes.

Treat the stick like a key. Anyone who runs it adds a PC to your dashboard.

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
