![Twelve PCs connect out through a tunnel. A technician passes three checks to get in.](assets/hero.svg)

[![tests](https://github.com/sur3aa/remote-pc-fleet/actions/workflows/tests.yml/badge.svg)](https://github.com/sur3aa/remote-pc-fleet/actions/workflows/tests.yml)

# Remote PC fleet

In December 2026 I moved 12 Windows PCs to my own remote support server. It let me see a screen, open a terminal or send a file from any browser, on any network, without opening a port on the router.

This repo has the design, the settings and the reasons, with real addresses and names removed.

## How it fits together

1. **Each PC calls out** over HTTPS, so it works on any network that has web access.
2. **The server opens a tunnel** to Cloudflare from the inside. MeshCentral only answers its own machine.
3. **A technician passes three checks:** an email code at Cloudflare, then a password and a 2FA code at MeshCentral.

There are no inbound firewall rules anywhere.

## Nine things that went wrong, or would have

**2FA that wasn't required.** The settings file said `"force2factor": true`, and a test checked that it did. But MeshCentral only reads that inside `passwordRequirements`. Anywhere else it's ignored without a warning, so an account with no second factor could sign in. I found it by signing in on a real server instead of reading the file.

**The installer that killed itself.** I was moving PCs from an old server by running the new installer through the old agent. The new agent stops the old one, and the old one takes the installer down with it. So the script hands the job to a scheduled task, which carries on alone. I couldn't repeat the failure with today's agent, which survived a direct install. The task costs nothing, so it stays. [`Add-RemotePC.ps1`](client/Add-RemotePC.ps1)

**PCs that dropped off for no reason.** Cloudflare closes a connection after about 100 quiet seconds. The agents now check in every 60.

**A login page the PCs couldn't pass.** Agents can't type an email code. Two paths skip that step, and only those two. A person can't reach the dashboard through them, and MeshCentral still checks each agent.

**A config file broken by Notepad.** Pasted text added characters that stopped the server starting. The [runbook](docs/runbook.md) now replaces the whole file from PowerShell.

**A check that passed while the server was off.** When the server is down, Cloudflare answers for it with an error page. My outside check counted any answer as "agents can reach it". It now fails on those, and [a script](tests/Test-TheTests.ps1) breaks the code 36 ways on every push to check that the tests notice.

**An installer any user could tamper with.** The script copied the agent into a folder in `ProgramData` and ran it as SYSTEM. Windows lets every user add files to folders there, so somebody with an ordinary account could have left a file beside the installer for SYSTEM to load. It now uses `Program Files`, where they can't.

**Ports that were "closed" because nobody looked.** The outside check called a port closed whenever it got no answer. That included a mistyped address, a PC with no internet, an address that only works at home, and every IPv6 address in Windows PowerShell 5.1. Now it says "Unknown" unless it saw proof.

**An admin question that never ended.** `Add-RemotePC.bat` used `net session` to see if it was running as admin. That also fails when Windows file sharing is off, so each window would have opened another one. [The tests](tests/Faults.Tests.ps1) for these three failed on the version before.

## Check it from the outside

A setup like this fails quietly: one rule that's too wide and the dashboard is public. This script tests it the way a stranger would.

```console
PS> .\checks\Test-RemoteAccess.ps1 -HostName mesh.example.com -HomeAddress 203.0.113.10

Check                            Result Detail
-----                            ------ ------
Dashboard needs a login          Pass   Sent to the Cloudflare login
Other paths need a login         Pass   Sent to the Cloudflare login
Dashboard connection needs a login Pass   Sent to the Cloudflare login
Agents can reach /agent.ashx     Pass   Accepted a connection like an agent's
Agents can reach /meshrelay.ashx Pass   Accepted a connection like an agent's
Port 3389 is closed              Pass   No answer
```

*Example output. If the site doesn't answer, it says "Unknown". It never calls a dead site safe.*

It opens a real agent connection, because a tunnel that leads nowhere answers 404 and so does MeshCentral. It also tries `/control.ashx`, which the dashboard runs on: a tidy-looking rule for `/*.ashx` would open it to everyone.

## Tested on a real PC

Every push builds the whole setup on a throwaway Windows PC at GitHub: MeshCentral with [the settings here](server/config.json), a stand-in for Cloudflare, and the real agent, installed by the real script.

| What it checks | Result |
| --- | --- |
| The outside check passes, and fails when the login rule is too wide or too narrow | Yes, all three |
| It fails when only the dashboard's own connection is open | Yes |
| An account without 2FA has to set it up | Yes, and the old setting lets it in |
| Once it has, the password alone isn't enough | Refused |
| A new PC appears in the dashboard | 5 seconds after the script |
| Ordinary users can't put files beside the installer | Yes |
| The agent starts with Windows, and the PC no longer sleeps | Yes |
| Installing again through the old agent works | Back in 10 seconds |
| A quiet connection outlives the 100-second limit | Yes. Without `agentPing` it's cut |

[`live/front-door.js`](live/front-door.js) plays Cloudflare's part: the login, its own certificate and the 100 seconds. It isn't Cloudflare, so follow step 7 of the [runbook](docs/runbook.md) on your own address.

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
| [`live/Test-Live.ps1`](live/Test-Live.ps1) | Builds it all on a throwaway PC and tries it. Refuses to run anywhere else. |
| [`docs/runbook.md`](docs/runbook.md) | Setup, adding PCs, and what to do when something breaks |

The scripts were rewritten for this repo. Use them only on PCs you own or have permission to manage.

MIT licence.
