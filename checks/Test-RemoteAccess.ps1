<#
.SYNOPSIS
    Checks from the outside that the remote support site is locked down as intended.
.DESCRIPTION
    Run it from any network except the server's own. It sends ordinary web requests and
    port checks, opens the same kind of connection an agent does, changes nothing and never signs in.

    Pass means it saw proof. If it couldn't tell, it says Unknown.
.EXAMPLE
    .\Test-RemoteAccess.ps1 -HostName mesh.example.com -HomeAddress 203.0.113.10
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$HostName,
    # Optional: the server's public address, to confirm that no port answers directly.
    [string]$HomeAddress,
    [int[]]$Ports = @(80, 443, 3389, 4430, 4433)
)

function Get-FirstResponse([string]$Url) {
    # The first answer only: following the redirect would hide the login check.
    $request = [Net.HttpWebRequest]::Create($Url)
    $request.AllowAutoRedirect = $false
    $request.Timeout = 15000
    try { $response = $request.GetResponse() }
    catch {
        $response = $_.Exception.GetBaseException().Response
        if (-not $response) { return [pscustomobject]@{ Status = 0; Location = '' } }
    }
    $result = [pscustomobject]@{ Status = [int]$response.StatusCode; Location = [string]$response.Headers['Location'] }
    $response.Close()
    $result
}

function Get-PortState([string]$Address, [int]$Port) {
    # Open, Refused, Silent or Failed. Only a refusal proves that something was there to say no.
    $ip = [Net.IPAddress]::Parse($Address)
    $client = New-Object Net.Sockets.TcpClient $ip.AddressFamily
    try { if ($client.ConnectAsync($ip, $Port).Wait(3000)) { 'Open' } else { 'Silent' } }
    catch {
        switch ([string]$_.Exception.GetBaseException().SocketErrorCode) {
            'ConnectionRefused' { 'Refused' }
            'TimedOut' { 'Silent' }
            default { 'Failed' }
        }
    }
    finally { $client.Dispose() }
}

function Test-Socket([string]$Url) {
    # Agents talk over a WebSocket, so a server that only answers web requests is no use to them.
    $socket = New-Object Net.WebSockets.ClientWebSocket
    $limit = New-Object Threading.CancellationTokenSource 15000
    try { $socket.ConnectAsync([uri]$Url, $limit.Token).Wait(); $true }
    catch { $false }
    finally { $socket.Dispose(); $limit.Dispose() }
}

function Test-LocalAddress([string]$Address) {
    # Home networks, addresses Windows gave itself, and the range Tailscale and mobile networks use.
    $Address -match '^(10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.|f[cd][0-9a-f]{2}:|fe[89ab][0-9a-f]:)'
}

function New-Check([string]$Name, [string]$Result, [string]$Detail) {
    [pscustomobject]@{ Check = $Name; Result = $Result; Detail = $Detail }
}

function Test-BehindLogin([string]$Name, [string]$Path) {
    $r = Get-FirstResponse "https://$HostName$Path"
    if ($r.Status -eq 0) { return New-Check $Name 'Unknown' 'No answer, so nothing was proved' }
    $to = $null
    $gated = $r.Status -in 301, 302, 303, 307 -and [uri]::TryCreate($r.Location, [UriKind]::Absolute, [ref]$to) -and
        $to.Scheme -eq 'https' -and $to.Host -like '*.cloudflareaccess.com'
    if ($gated) { New-Check $Name 'Pass' 'Sent to the Cloudflare login' }
    else { New-Check $Name 'Fail' "Answered $($r.Status) without asking for a login" }
}

if ($HostName -match '^\w+://') { $HostName = ([uri]$HostName).Authority }
$HostName = $HostName.Trim().TrimEnd('/')

$pages = @(Test-BehindLogin 'Dashboard needs a login' '/')
# A bypass rule that is too wide usually shows up on a path nobody thought about.
$pages += Test-BehindLogin 'Other paths need a login' '/not-a-real-page'
# The dashboard does its work through this one. A rule for /*.ashx would open it and leave the pages above closed.
$pages += Test-BehindLogin 'Dashboard connection needs a login' '/control.ashx'
$pages

foreach ($path in '/agent.ashx', '/meshrelay.ashx') {
    $r = Get-FirstResponse "https://$HostName$path"
    if ($r.Status -eq 0) { New-Check "Agents can reach $path" 'Unknown' 'No answer' }
    elseif ($r.Location -match 'cloudflareaccess\.com') { New-Check "Agents can reach $path" 'Fail' 'Blocked by the login, so PCs will go offline' }
    # When the server or the tunnel is down, Cloudflare answers for it with an error page.
    elseif ($r.Status -ge 500) { New-Check "Agents can reach $path" 'Fail' "Answered $($r.Status), so the server or the tunnel is down" }
    elseif ($r.Status -in 401, 403) { New-Check "Agents can reach $path" 'Fail' "Refused with $($r.Status), so PCs will go offline" }
    # A tunnel with no rule for this address answers 404 by itself, and so does MeshCentral.
    elseif (-not (Test-Socket "wss://$HostName$path")) { New-Check "Agents can reach $path" 'Fail' "Answered $($r.Status), but takes no agent connections. Does the tunnel lead to MeshCentral?" }
    else { New-Check "Agents can reach $path" 'Pass' 'Accepted a connection like an agent''s' }
}

if ($HomeAddress) {
    $ip = $null
    $addresses = if ([Net.IPAddress]::TryParse($HomeAddress, [ref]$ip)) { "$ip" } else { try { [Net.Dns]::GetHostAddresses($HomeAddress) | ForEach-Object { "$_" } } catch { $null } }
    # Silence is only worth something if this PC is online.
    $online = @($pages | Where-Object Result -NE 'Unknown').Count -gt 0
    foreach ($port in $Ports) {
        $name = "Port $port is closed"
        if (-not $addresses) { New-Check $name 'Unknown' "$HomeAddress has no address"; continue }
        $local = @($addresses | Where-Object { Test-LocalAddress $_ }).Count
        $states = @($addresses | ForEach-Object { Get-PortState $_ $port })
        if ($states -contains 'Open') { New-Check $name 'Fail' "$HomeAddress answered directly" }
        elseif ($local) { New-Check $name 'Unknown' "$HomeAddress only works inside a network. Use the server's public address" }
        elseif ($states -contains 'Failed') { New-Check $name 'Unknown' 'The connection could not be tried from here' }
        elseif ($states -notcontains 'Silent') { New-Check $name 'Pass' 'Refused' }
        elseif ($online) { New-Check $name 'Pass' 'No answer' }
        else { New-Check $name 'Unknown' 'No answer, but this PC may be offline' }
    }
}
