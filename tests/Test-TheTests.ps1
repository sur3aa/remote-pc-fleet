# Do the tests notice when something is wrong? This breaks a copy of the scripts and the server settings,
# one line at a time, and runs the tests against each broken copy. A break nobody notices is a missing test.
# Run it from the repo folder, with Pester 5 loaded.
$ErrorActionPreference = 'Stop'
$breaks = @(
    @('checks/Test-RemoteAccess.ps1', 'A dead site counts as locked', 'if ($r.Status -eq 0) { return New-Check $Name ''Unknown''', 'if ($false) { return New-Check $Name ''Unknown'''),
    @('checks/Test-RemoteAccess.ps1', 'A failed request counts as an answer', 'return [pscustomobject]@{ Status = 0; Location = '''' }', 'return [pscustomobject]@{ Status = 404; Location = '''' }'),
    @('checks/Test-RemoteAccess.ps1', 'Any address with the login''s name in it will do', '$to.Host -like ''*.cloudflareaccess.com''', '$r.Location -match ''cloudflareaccess\.com'''),
    @('checks/Test-RemoteAccess.ps1', 'Only the front page is checked', '''Other paths need a login'' ''/not-a-real-page''', '''Other paths need a login'' ''/'''),
    @('checks/Test-RemoteAccess.ps1', 'Agents sent to the login count as connected', 'elseif ($r.Location -match ''cloudflareaccess\.com'')', 'elseif ($false)'),
    @('checks/Test-RemoteAccess.ps1', 'A server that is off counts as reachable', '$r.Status -ge 500', '$false'),
    @('checks/Test-RemoteAccess.ps1', 'Refused agents count as connected', '$r.Status -in 401, 403', '$false'),
    @('checks/Test-RemoteAccess.ps1', 'Open ports are not reported', 'if ($states -contains ''Open'')', 'if ($false)'),
    @('checks/Test-RemoteAccess.ps1', 'Every port looks closed', 'if ($client.ConnectAsync($ip, $Port).Wait(3000)) { ''Open'' }', 'if ($false) { ''Open'' }'),
    @('checks/Test-RemoteAccess.ps1', 'Remote Desktop''s port is not tried', '443, 3389, 4430', '443, 4430'),
    @('checks/Test-RemoteAccess.ps1', 'The dashboard''s own connection is not checked', '''/control.ashx''', '''/'''),
    @('checks/Test-RemoteAccess.ps1', 'A tunnel that leads nowhere is fine', 'elseif (-not (Test-Socket "wss://$HostName$path"))', 'elseif ($false)'),
    @('checks/Test-RemoteAccess.ps1', 'Any web server takes agents', 'catch { $false }', 'catch { $true }'),
    @('checks/Test-RemoteAccess.ps1', 'Offline means closed', '$online = @($pages | Where-Object Result -NE ''Unknown'').Count -gt 0', '$online = $true'),
    @('checks/Test-RemoteAccess.ps1', 'An address inside the network is good enough', 'elseif ($local)', 'elseif ($false)'),
    @('checks/Test-RemoteAccess.ps1', 'A failed connection means closed', 'elseif ($states -contains ''Failed'')', 'elseif ($false)'),
    @('checks/Test-RemoteAccess.ps1', 'An address that is not there means closed', 'if (-not $addresses) { New-Check $name ''Unknown''', 'if (-not $addresses) { New-Check $name ''Pass'''),
    @('checks/Test-RemoteAccess.ps1', 'IPv6 ports are never seen', 'TcpClient $ip.AddressFamily', 'TcpClient ([Net.Sockets.AddressFamily]::InterNetwork)'),
    @('client/Add-RemotePC.ps1', 'Any user can plant a file beside the installer', '= Join-Path $env:ProgramFiles', '= Join-Path $env:ProgramData'),
    @('client/Add-RemotePC.bat', 'The admin question comes back for ever', 'fltmc >nul', 'net session >nul'),
    @('client/Add-RemotePC.bat', 'An apostrophe in the path stops it', '$env:SELF', '''%~f0'''),
    @('client/Add-RemotePC.ps1', 'A swapped installer is used', 'if ($actual -ne $Sha256)', 'if ($false)'),
    @('client/Add-RemotePC.ps1', 'It guesses between two installers', 'if ($found.Count -ne 1)', 'if ($false)'),
    @('client/Add-RemotePC.ps1', '-WhatIf changes the power settings', 'if ($PSCmdlet.ShouldProcess($env:COMPUTERNAME, ''Never sleep or hibernate on mains power''))', 'if ($true)'),
    @('client/Add-RemotePC.ps1', '-WhatIf installs', 'if ($PSCmdlet.ShouldProcess($env:COMPUTERNAME, ''Install the remote support agent''))', 'if ($true)'),
    @('client/Add-RemotePC.ps1', 'The PC still sleeps', 'powercfg /change standby-timeout-ac 0', ''),
    @('client/Add-RemotePC.ps1', 'The PC still hibernates', 'powercfg /change hibernate-timeout-ac 0', ''),
    @('client/Add-RemotePC.ps1', 'Closing the lid cuts it off', 'powercfg /setacvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION 0', ''),
    @('client/Add-RemotePC.ps1', 'It runs from the USB stick', '-Execute $target', '-Execute $Installer'),
    @('client/Add-RemotePC.ps1', 'A laptop on battery never installs', '-AllowStartIfOnBatteries ', ''),
    @('client/Add-RemotePC.ps1', 'The task doesn''t run as SYSTEM', '-UserId ''SYSTEM''', '-UserId ''LOCAL SERVICE'''),
    @('client/Add-RemotePC.ps1', 'The task is never started', 'Start-ScheduledTask -TaskName $taskName', ''),
    @('server/config.json', 'The server listens to the whole network', '"portBind": "127.0.0.1"', '"portBind": "0.0.0.0"'),
    @('server/config.json', 'Strangers can sign up', '"newAccounts": false', '"newAccounts": true'),
    @('server/config.json', '2FA is optional', '"force2factor": true', '"force2factor": false'),
    @('server/config.json', 'Quiet PCs are cut off', '"agentPing": 60', '"agentPing": 120')
)
$root = Split-Path $PSScriptRoot
$copy = Join-Path ([IO.Path]::GetTempPath()) "fleet-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory $copy | Out-Null
Copy-Item "$root/checks", "$root/client", "$root/server", "$root/tests" $copy -Recurse

function Get-Failed {
    # Some tests must still pass: a script that can't be read proves nothing.
    foreach ($name in 'Fleet', 'Faults') {
        $run = Invoke-Pester "$copy/tests/$name.Tests.ps1" -PassThru -Output None
        if ($run.PassedCount -lt 1) { throw "No test passed in $name, so this proves nothing" }
        if ($run.FailedCount) { return $run.FailedCount }
    }
    0
}

$missed = 0
try {
    if (Get-Failed) { throw 'The tests must pass before anything is broken' }
    foreach ($b in $breaks) {
        $file = "$copy/$($b[0])"
        $good = [IO.File]::ReadAllText($file)
        if (($good.Length - $good.Replace($b[2], '').Length) -ne $b[2].Length) { throw "Update this list: '$($b[1])' no longer matches one place in $($b[0])" }
        [IO.File]::WriteAllText($file, $good.Replace($b[2], $b[3]))
        $failed = Get-Failed
        [IO.File]::WriteAllText($file, $good)
        if (-not $failed) { $missed++ }
        '{0,-8} {1}' -f $(if ($failed) { 'noticed' } else { 'MISSED' }), $b[1]
    }
}
finally { Remove-Item $copy -Recurse -Force }
"$($breaks.Count - $missed) of $($breaks.Count) noticed"
# Pester leaves the last broken run behind as the exit code, so say which one counts.
exit [int][bool]$missed
