# Faults found by trying to break v1.1.0. Most of them said "Pass" about something that was never seen.
BeforeAll {
    $root = Split-Path $PSScriptRoot
    $check = "$root/checks/Test-RemoteAccess.ps1"
    $functions = [Management.Automation.Language.Parser]::ParseFile($check, [ref]$null, [ref]$null).FindAll({ $args[0] -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)

    # Runs the check with the functions that use the network replaced.
    function Invoke-Check([hashtable]$Answers, [hashtable]$PortState = @{}, [string]$HomeAddress = '203.0.113.10', [string]$HostName = 'mesh.example.com', [string[]]$NoSocket = @()) {
        $body = Get-Content $check -Raw
        foreach ($f in $functions) { if ($f.Name -in 'Get-FirstResponse', 'Get-PortState', 'Test-PortOpen', 'Test-Socket') { $body = $body.Replace($f.Extent.Text, '') } }
        function Get-FirstResponse([string]$Url) {
            if ([uri]::new($Url).Host -ne 'mesh.example.com') { throw "Asked for $Url" }
            $a = $Answers[([uri]$Url).AbsolutePath]; if ($a) { $a } else { $Answers['*'] }
        }
        function Get-PortState([string]$Address, [int]$Port) { if ($PortState[$Port]) { $PortState[$Port] } else { 'Silent' } }
        function Test-PortOpen([string]$Address, [int]$Port) { (Get-PortState $Address $Port) -eq 'Open' }
        function Test-Socket([string]$Url) { ([uri]$Url).AbsolutePath -notin $NoSocket }
        & ([scriptblock]::Create($body)) -HostName $HostName -HomeAddress $HomeAddress
    }
    function New-Answer($Status, $Location = '') { [pscustomobject]@{ Status = $Status; Location = $Location } }
    $login = New-Answer 302 'https://team.cloudflareaccess.com/cdn-cgi/access/login'
    $good = @{ '*' = $login; '/agent.ashx' = (New-Answer 404); '/meshrelay.ashx' = (New-Answer 404) }
}

Describe 'The outside check does not guess' {
    It 'still passes a site that is set up properly' {
        (Invoke-Check $good).Result | Sort-Object -Unique | Should -Be 'Pass'
    }
    It 'notices when the bypass covers the dashboard''s own connection' {
        # A rule for /*.ashx looks tidy, and the two pages tried before were still behind the login.
        $a = $good.Clone(); $a['/control.ashx'] = New-Answer 404
        @(Invoke-Check $a | Where-Object Result -EQ 'Fail').Count | Should -Be 1
    }
    It 'is not fooled by <_>' -ForEach 'https://evil.example?a.cloudflareaccess.com/', 'https://evil.example#.cloudflareaccess.com/', 'https://a.cloudflareaccess.com@evil.example/' {
        $a = $good.Clone(); $a['/'] = New-Answer 302 $_
        (Invoke-Check $a | Where-Object Check -EQ 'Dashboard needs a login').Result | Should -Be 'Fail'
    }
    It 'does not count a tunnel that leads nowhere as a working server' {
        # cloudflared itself answers 404 for an address it has no rule for, which is what MeshCentral says too.
        $r = Invoke-Check $good -NoSocket '/agent.ashx', '/meshrelay.ashx'
        @($r | Where-Object { $_.Check -like 'Agents*' -and $_.Result -eq 'Fail' }).Count | Should -Be 2
    }
    It 'does not call the ports closed when this PC is offline' {
        $r = Invoke-Check @{ '*' = (New-Answer 0) }
        $r.Result | Sort-Object -Unique | Should -Be 'Unknown'
    }
    It 'counts a refusal as closed, even when the site is down' {
        $r = Invoke-Check @{ '*' = (New-Answer 0) } -PortState @{ 3389 = 'Refused' }
        ($r | Where-Object Check -EQ 'Port 3389 is closed').Result | Should -Be 'Pass'
    }
    It 'does not pass ports at <Address>, which cannot be reached from outside' -ForEach @(
        @{ Address = '192.168.1.20' }, @{ Address = '10.0.0.5' }, @{ Address = '172.20.1.1' }, @{ Address = '169.254.3.4' }, @{ Address = '100.100.1.1' }, @{ Address = 'fd00::5' }, @{ Address = 'fe80::1' }
    ) {
        @(Invoke-Check $good -HomeAddress $Address | Where-Object { $_.Check -like 'Port*' -and $_.Result -ne 'Unknown' }).Count | Should -Be 0
    }
    It 'does not pass ports when the connection failed for another reason' {
        $r = Invoke-Check $good -PortState @{ 443 = 'Failed' }
        ($r | Where-Object Check -EQ 'Port 443 is closed').Result | Should -Be 'Unknown'
    }
    It 'does not pass ports at an address that does not exist' {
        $r = & $check -HostName no-such-site.invalid -HomeAddress home.no-such-site.invalid -Ports 443
        $r[-1].Result | Should -Be 'Unknown'
    }
    It 'sees an open port at an IPv6 address' {
        # There is no router hiding ports on IPv6. Windows PowerShell 5.1 called every one of them closed.
        $listener = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::IPv6Loopback, 0)
        $listener.Start()
        try { $r = & $check -HostName no-such-site.invalid -HomeAddress '::1' -Ports $listener.LocalEndpoint.Port }
        finally { $listener.Stop() }
        $r[-1].Result | Should -Be 'Fail'
    }
    It 'takes the whole link as the host name' {
        (Invoke-Check $good -HostName 'https://mesh.example.com/').Result | Sort-Object -Unique | Should -Be 'Pass'
    }
    It 'tells a server that accepts agents from one that only answers' {
        $f = $functions | Where-Object Name -EQ 'Test-Socket'
        $f | Should -Not -BeNullOrEmpty
        . ([scriptblock]::Create($f.Extent.Text))
        foreach ($accept in $true, $false) {
            $listener = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback, 0)
            $listener.Start()
            $shell = [PowerShell]::Create().AddScript({
                param($listener, $accept)
                $client = $listener.AcceptTcpClient(); $stream = $client.GetStream()
                $buffer = New-Object byte[] 4096; $text = ''
                while ($text -notmatch "`r`n`r`n") { $text += [Text.Encoding]::ASCII.GetString($buffer, 0, $stream.Read($buffer, 0, 4096)) }
                $key = [regex]::Match($text, '(?i)Sec-WebSocket-Key: (\S+)').Groups[1].Value
                $sum = [Convert]::ToBase64String([Security.Cryptography.SHA1]::Create().ComputeHash([Text.Encoding]::ASCII.GetBytes($key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11')))
                $reply = if ($accept) { "HTTP/1.1 101 Switching Protocols`r`nUpgrade: websocket`r`nConnection: Upgrade`r`nSec-WebSocket-Accept: $sum`r`n`r`n" } else { "HTTP/1.1 404 Not Found`r`nContent-Length: 0`r`n`r`n" }
                $bytes = [Text.Encoding]::ASCII.GetBytes($reply); $stream.Write($bytes, 0, $bytes.Length)
                Start-Sleep 1; $client.Close()
            }).AddArgument($listener).AddArgument($accept)
            $wait = $shell.BeginInvoke()
            try { Test-Socket "ws://127.0.0.1:$($listener.LocalEndpoint.Port)/agent.ashx" | Should -Be $accept }
            finally { $shell.EndInvoke($wait); $shell.Dispose(); $listener.Stop() }
        }
    }
}

Describe 'Adding a PC' {
    It 'runs the installer from a folder that ordinary users cannot write to' {
        # Anyone can add files to a folder in ProgramData. SYSTEM would have loaded what they put there.
        $fake = Join-Path $TestDrive 'meshagent-test.exe'
        Set-Content $fake 'not a real installer'
        Mock powercfg {}; Mock New-Item {}; Mock Copy-Item {}; Mock Register-ScheduledTask {}; Mock Start-ScheduledTask {}
        & "$root/client/Add-RemotePC.ps1" -Installer $fake | Out-Null
        Should -Invoke Register-ScheduledTask -Times 1 -Exactly -ParameterFilter { $Action.Execute.StartsWith("$env:ProgramFiles\") }
        Should -Invoke Copy-Item -Times 1 -Exactly -ParameterFilter { $Destination.StartsWith("$env:ProgramFiles\") }
    }

    Context 'Add-RemotePC.bat' {
        BeforeEach {
            # The folder has an apostrophe, like C:\Users\O'Brien. These stand in for Windows' own programs,
            # because cmd looks in the current folder first.
            # Some shells switch that off, and then none of this would run.
            $setting = $env:NoDefaultCurrentDirectoryInExePath
            $env:NoDefaultCurrentDirectoryInExePath = $null
            $stick = Join-Path $TestDrive "O'Brien $([guid]::NewGuid().ToString('N').Substring(0, 6))"
            New-Item -ItemType Directory $stick | Out-Null
            # A batch file only comes back from another one with "call". The real net and fltmc are programs.
            $bat = [IO.File]::ReadAllText("$root/client/Add-RemotePC.bat") -replace '(?m)^(net session|fltmc)', 'call $1'
            [IO.File]::WriteAllText("$stick\Add-RemotePC.bat", $bat)
            $real = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
            Set-Content "$stick\powershell.cmd" -Encoding ascii @"
@echo off
if "%~2"=="-Command" "$real" -NoProfile -Command "function Start-Process(`$FilePath, `$Verb) { Set-Content elevated.txt `$FilePath }; %~3"
if not "%~2"=="-Command" echo installed> installed.txt
"@
            function Invoke-Bat([int]$Net, [int]$Fltmc) {
                Set-Content "$stick\net.cmd" "@exit /b $Net" -Encoding ascii
                Set-Content "$stick\fltmc.cmd" "@exit /b $Fltmc" -Encoding ascii
                $p = Start-Process cmd -ArgumentList '/c', 'Add-RemotePC.bat < nul' -WorkingDirectory $stick -WindowStyle Hidden -PassThru
                if (-not $p.WaitForExit(30000)) { $p.Kill(); throw 'The batch file never finished' }
            }
        }
        AfterEach { $env:NoDefaultCurrentDirectoryInExePath = $setting }
        It 'asks for admin rights from a folder with an apostrophe in its name' {
            Invoke-Bat -Net 2 -Fltmc 1
            "$stick\elevated.txt" | Should -Exist
            Get-Content "$stick\elevated.txt" | Should -Be "$stick\Add-RemotePC.bat"
            "$stick\installed.txt" | Should -Not -Exist
        }
        It 'does not ask again and again when file sharing is turned off' {
            # "net session" fails without the Server service, admin or not, so every window opened another one.
            Invoke-Bat -Net 2 -Fltmc 0
            "$stick\elevated.txt" | Should -Not -Exist
            "$stick\installed.txt" | Should -Exist
        }
    }
}
