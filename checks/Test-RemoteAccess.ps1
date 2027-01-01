<#
.SYNOPSIS
    Checks from the outside that the remote support site is locked down as intended.
.DESCRIPTION
    Run it from any network except the server's own. It sends ordinary web requests and
    port checks, changes nothing and never signs in.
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

function Test-PortOpen([string]$Address, [int]$Port) {
    $client = New-Object Net.Sockets.TcpClient
    try { $client.ConnectAsync($Address, $Port).Wait(3000) -and $client.Connected }
    catch { $false }
    finally { $client.Dispose() }
}

function New-Check([string]$Name, [string]$Result, [string]$Detail) {
    [pscustomobject]@{ Check = $Name; Result = $Result; Detail = $Detail }
}

function Test-BehindLogin([string]$Name, [string]$Path) {
    $r = Get-FirstResponse "https://$HostName$Path"
    if ($r.Status -eq 0) { return New-Check $Name 'Unknown' 'No answer, so nothing was proved' }
    $gated = $r.Status -in 301, 302, 303, 307 -and $r.Location -match '^https://[^/]+\.cloudflareaccess\.com/'
    if ($gated) { New-Check $Name 'Pass' 'Sent to the Cloudflare login' }
    else { New-Check $Name 'Fail' "Answered $($r.Status) without asking for a login" }
}

Test-BehindLogin 'Dashboard needs a login' '/'
# A bypass rule that is too wide usually shows up on a path nobody thought about.
Test-BehindLogin 'Other paths need a login' '/not-a-real-page'

foreach ($path in '/agent.ashx', '/meshrelay.ashx') {
    $r = Get-FirstResponse "https://$HostName$path"
    if ($r.Status -eq 0) { New-Check "Agents can reach $path" 'Unknown' 'No answer' }
    elseif ($r.Location -match 'cloudflareaccess\.com') { New-Check "Agents can reach $path" 'Fail' 'Blocked by the login, so PCs will go offline' }
    # When the server or the tunnel is down, Cloudflare answers for it with an error page.
    elseif ($r.Status -ge 500) { New-Check "Agents can reach $path" 'Fail' "Answered $($r.Status), so the server or the tunnel is down" }
    elseif ($r.Status -in 401, 403) { New-Check "Agents can reach $path" 'Fail' "Refused with $($r.Status), so PCs will go offline" }
    else { New-Check "Agents can reach $path" 'Pass' "Answered $($r.Status)" }
}

if ($HomeAddress) {
    foreach ($port in $Ports) {
        if (Test-PortOpen $HomeAddress $port) { New-Check "Port $port is closed" 'Fail' "$HomeAddress answered directly" }
        else { New-Check "Port $port is closed" 'Pass' 'No answer' }
    }
}
