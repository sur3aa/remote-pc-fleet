BeforeAll {
    $root   = Split-Path $PSScriptRoot
    # MeshCentral names its main domain "". Windows PowerShell 5.1 can't read an empty name.
    $config = (Get-Content "$root/server/config.json" -Raw) -replace '""\s*:', '"main":' | ConvertFrom-Json
}

Describe 'Server config' {
    It 'listens on this PC only' { $config.settings.portBind | Should -Be '127.0.0.1' }
    It 'opens no extra ports' {
        $config.settings.redirPort | Should -Be 0
        $config.settings.mpsPort   | Should -Be 0
    }
    It 'lets nobody sign up'     { $config.domains.main.newAccounts | Should -BeFalse }
    It 'makes everyone use 2FA, in the place MeshCentral looks' {
        $config.domains.main.passwordRequirements.force2factor | Should -BeTrue
        $config.domains.main.PSObject.Properties.Name | Should -Not -Contain 'force2factor'
    }
    It 'pings before Cloudflare drops an idle connection' { $config.settings.agentPing | Should -BeLessThan 100 }
    It 'uses an example address' { $config.settings.cert | Should -Be 'mesh.example.com' }
}

Describe 'Test-RemoteAccess' {
    BeforeAll {
        # Load the functions with every web request and port check replaced.
        $script:text = Get-Content "$root/checks/Test-RemoteAccess.ps1" -Raw
        function Invoke-Check([hashtable]$Answers, [int[]]$OpenPorts = @()) {
            $body = $script:text -replace '(?s)function Get-FirstResponse.*?\r?\n}\r?\n', '' `
                                 -replace '(?s)function Get-PortState.*?\r?\n}\r?\n', '' `
                                 -replace '(?s)function Test-Socket.*?\r?\n}\r?\n', ''
            function Get-FirstResponse([string]$Url) { $Answers[([uri]$Url).AbsolutePath] }
            function Get-PortState([string]$Address, [int]$Port) { if ($Port -in $OpenPorts) { 'Open' } else { 'Silent' } }
            function Test-Socket([string]$Url) { $true }
            & ([scriptblock]::Create($body)) -HostName mesh.example.com -HomeAddress 203.0.113.10
        }
        function New-Answer($Status, $Location = '') { [pscustomobject]@{ Status = $Status; Location = $Location } }
        $login = New-Answer 302 'https://team.cloudflareaccess.com/cdn-cgi/access/login'
        $good  = @{ '/' = $login; '/not-a-real-page' = $login; '/control.ashx' = $login; '/agent.ashx' = (New-Answer 400); '/meshrelay.ashx' = (New-Answer 400) }
    }
    It 'passes when only the agent paths are open' {
        (Invoke-Check $good).Result | Sort-Object -Unique | Should -Be 'Pass'
    }
    It 'fails when the dashboard is public' {
        $a = $good.Clone(); $a['/'] = New-Answer 200
        (Invoke-Check $a | Where-Object Check -EQ 'Dashboard needs a login').Result | Should -Be 'Fail'
    }
    It 'fails when the bypass covers everything' {
        $a = $good.Clone(); $a['/not-a-real-page'] = New-Answer 404
        (Invoke-Check $a | Where-Object Check -EQ 'Other paths need a login').Result | Should -Be 'Fail'
    }
    It 'is not fooled by a redirect to a lookalike site' {
        $a = $good.Clone(); $a['/'] = New-Answer 302 'https://evil.example/?x=team.cloudflareaccess.com/'
        (Invoke-Check $a | Where-Object Check -EQ 'Dashboard needs a login').Result | Should -Be 'Fail'
    }
    It 'fails when the login blocks the agents' {
        $a = $good.Clone(); $a['/agent.ashx'] = $login
        (Invoke-Check $a | Where-Object Check -Like '*agent.ashx').Result | Should -Be 'Fail'
    }
    It 'fails when Cloudflare answers <Status> for a server that is off' -ForEach @(@{ Status = 502 }, @{ Status = 530 }) {
        $a = $good.Clone(); $a['/agent.ashx'] = New-Answer $Status
        (Invoke-Check $a | Where-Object Check -Like '*agent.ashx').Result | Should -Be 'Fail'
    }
    It 'fails when the agents are refused' {
        $a = $good.Clone(); $a['/meshrelay.ashx'] = New-Answer 403
        (Invoke-Check $a | Where-Object Check -Like '*meshrelay.ashx').Result | Should -Be 'Fail'
    }
    It 'tries the ports that matter' {
        (Invoke-Check $good | Where-Object Check -Like 'Port*').Check | Should -Be @(80, 443, 3389, 4430, 4433 | ForEach-Object { "Port $_ is closed" })
    }
    It 'asks for real: a name that is not there, an open port and a closed one' {
        $listener = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback, 0)
        $listener.Start(); $open = $listener.LocalEndpoint.Port
        $other = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback, 0)
        $other.Start(); $closed = $other.LocalEndpoint.Port; $other.Stop()
        try { $r = & "$root/checks/Test-RemoteAccess.ps1" -HostName no-such-site.invalid -HomeAddress 127.0.0.1 -Ports $open, $closed }
        finally { $listener.Stop() }
        $r.Result | Should -Be @('Unknown', 'Unknown', 'Unknown', 'Unknown', 'Unknown', 'Fail', 'Pass')
    }
    It 'does not call a dead site safe' {
        $a = @{}; foreach ($k in $good.Keys) { $a[$k] = New-Answer 0 }
        Invoke-Check $a | Where-Object Check -NotLike 'Port*' | ForEach-Object Result | Sort-Object -Unique | Should -Be 'Unknown'
    }
    It 'reports a port that answers from outside' {
        (Invoke-Check $good -OpenPorts 3389 | Where-Object Result -EQ 'Fail').Check | Should -Be 'Port 3389 is closed'
    }
}

Describe 'Add-RemotePC' {
    BeforeAll {
        $script  = "$root/client/Add-RemotePC.ps1"
        $fake    = Join-Path $TestDrive 'meshagent-test.exe'
        Set-Content $fake 'not a real installer'
        Mock powercfg {}
        Mock New-Item {}
        Mock Copy-Item {}
        Mock Register-ScheduledTask {}
        Mock Start-ScheduledTask {}
    }
    It 'changes nothing with -WhatIf' {
        & $script -Installer $fake -WhatIf
        Should -Invoke powercfg -Times 0 -Exactly
        Should -Invoke Register-ScheduledTask -Times 0 -Exactly
    }
    It 'stops before any change when the installer was swapped' {
        { & $script -Installer $fake -Sha256 ('0' * 64) } | Should -Throw '*Nothing was changed*'
        Should -Invoke powercfg -Times 0 -Exactly
        Should -Invoke Register-ScheduledTask -Times 0 -Exactly
    }
    It 'keeps the PC awake on mains power, with the lid closed too' {
        & $script -Installer $fake | Out-Null
        foreach ($wanted in '/change standby-timeout-ac 0', '/change hibernate-timeout-ac 0', '/setacvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION 0', '/setactive SCHEME_CURRENT') {
            Should -Invoke powercfg -Times 1 -Exactly -ParameterFilter { "$args" -eq $wanted }
        }
    }
    It 'copies the installer off the USB stick and runs the copy, on battery too' {
        & $script -Installer $fake | Out-Null
        $copy = Join-Path $env:ProgramFiles 'MeshSetup\meshagent-setup.exe'
        Should -Invoke Copy-Item -Times 1 -Exactly -ParameterFilter { $LiteralPath -eq $fake -and $Destination -eq $copy }
        Should -Invoke Register-ScheduledTask -Times 1 -Exactly -ParameterFilter {
            $Action.Execute -eq $copy -and $Action.Arguments -eq '-fullinstall' -and -not $Settings.DisallowStartIfOnBatteries -and -not $Settings.StopIfGoingOnBatteries
        }
    }
    It 'finds the installer beside it, and will not guess between two' {
        $stick = Join-Path $TestDrive 'stick'
        [IO.Directory]::CreateDirectory($stick) | Out-Null
        [IO.File]::Copy($script, "$stick/Add-RemotePC.ps1")
        { & "$stick/Add-RemotePC.ps1" } | Should -Throw '*found 0*'
        Set-Content "$stick/meshagent64.exe" 'one'
        & "$stick/Add-RemotePC.ps1" | Should -Match 'install started'
        Set-Content "$stick/meshagent32.exe" 'two'
        { & "$stick/Add-RemotePC.ps1" } | Should -Throw '*found 2*'
    }
    It 'installs from a task that runs as SYSTEM' {
        & $script -Installer $fake -Sha256 (Get-FileHash $fake).Hash | Should -Match 'install started'
        Should -Invoke Register-ScheduledTask -Times 1 -Exactly -ParameterFilter { $Principal.UserId -eq 'SYSTEM' }
        Should -Invoke Start-ScheduledTask -Times 1 -Exactly
    }
}
