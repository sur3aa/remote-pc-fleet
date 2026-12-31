![Twelve PCs connect out through a tunnel. A technician passes three checks to get in.](assets/hero.svg)

[![tests](https://github.com/sur3aa/remote-pc-fleet/actions/workflows/tests.yml/badge.svg)](https://github.com/sur3aa/remote-pc-fleet/actions/workflows/tests.yml)

In December 2026 I moved 12 Windows PCs to my own remote support server. I can see a screen, open a terminal or send a file from any browser, on any network, without opening a port on the router.

This repo has the design, the settings and the reasons, with real addresses and names removed.

## How it fits together

```mermaid
flowchart LR
  PC["12 Windows PCs<br/>agent calls out over HTTPS"] --> CF["Cloudflare"]
  Me["Technician<br/>any browser"] -->|email code| CF
  CF <-->|tunnel, opened from inside| MC["MeshCentral<br/>listens on 127.0.0.1 only"]
  Me -.->|password, then 2FA| MC
```

There are no inbound firewall rules. The server opens the tunnel from the inside, and MeshCentral only answers its own machine.

## Four things that went wrong, or would have

**The installer that killed itself.** I was moving PCs from an old server by running the new installer through the old agent. The new agent stops the old one, and the old one takes the installer down with it. So the script hands the job to a scheduled task, which carries on alone. [`Add-RemotePC.ps1`](client/Add-RemotePC.ps1)

**PCs that dropped off for no reason.** Cloudflare closes a connection after about 100 quiet seconds. The agents now check in every 60.

**A login page the PCs couldn't pass.** Agents can't type an email code. Two paths skip that step, and only those two. A person can't reach the dashboard through them, and MeshCentral still checks each agent.

**A config file broken by Notepad.** Pasted text added characters that stopped the server starting. The [runbook](docs/runbook.md) now replaces the whole file from PowerShell.

## Check it from the outside

A setup like this fails quietly: one rule that's too wide and the dashboard is public. This script tests it the way a stranger would.

```console
PS> .\checks\Test-RemoteAccess.ps1 -HostName mesh.example.com -HomeAddress 203.0.113.10

Check                            Result Detail
-----                            ------ ------
Dashboard needs a login          Pass   Sent to the Cloudflare login
Other paths need a login         Pass   Sent to the Cloudflare login
Agents can reach /agent.ashx     Pass   Answered 404
Agents can reach /meshrelay.ashx Pass   Answered 404
Port 3389 is closed              Pass   No answer
```

*Example output. If the site doesn't answer, it says "Unknown". It never calls a dead site safe.*

## Trade-offs I accepted

| Choice | What it costs |
| --- | --- |
| One server at one site | If that PC, its power or its internet is down, nothing can be reached. |
| `ignoreAgentHashCheck` | Agents see Cloudflare's certificate instead of the server's, so this extra check is off. |
| Two paths without the email check | They face the internet, so MeshCentral has to be kept up to date. |
| Traffic goes through the server | Its upload speed limits screen sharing when a direct connection isn't possible. |

## Files

| File | What it does |
| --- | --- |
| [`server/config.json`](server/config.json) | MeshCentral settings: local only, no sign-ups, 2FA for everyone |
| [`client/Add-RemotePC.ps1`](client/Add-RemotePC.ps1) | Prepares a new PC and installs the agent. Try it with `-WhatIf`. |
| [`checks/Test-RemoteAccess.ps1`](checks/Test-RemoteAccess.ps1) | Checks the front door from outside |
| [`docs/runbook.md`](docs/runbook.md) | Setup, adding PCs, and what to do when something breaks |

The scripts were rewritten for this repo and have 16 tests, which use stand-ins and don't touch a live PC. Use them only on PCs you own or have permission to manage.

MIT licence.
