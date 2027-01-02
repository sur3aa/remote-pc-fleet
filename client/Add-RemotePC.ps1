<#
.SYNOPSIS
    Prepares a Windows PC for remote support and installs the MeshCentral agent.
.DESCRIPTION
    1. Stops the PC sleeping on mains power, so it can always be reached.
    2. Copies the installer off the USB stick.
    3. Installs the agent from a scheduled task that runs as SYSTEM.

    Step 3 is a task because this script is often started through an older agent.
    Installing the new agent stops the old one, and the old one takes everything it
    started down with it, including the install. A task isn't its child, so it finishes.

    Use it only on PCs you own or have permission to manage.
.EXAMPLE
    .\Add-RemotePC.ps1 -WhatIf
.EXAMPLE
    .\Add-RemotePC.ps1 -Sha256 9F86D081884C7D65...
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    # Agent installer downloaded from your own server. Default: the one beside this script.
    [string]$Installer,
    # Optional: refuse to install unless the file matches this hash.
    [string]$Sha256
)
$ErrorActionPreference = 'Stop'
# Not ProgramData: any user can add files to a folder there, and SYSTEM would load them with the installer.
$target   = Join-Path $env:ProgramFiles 'MeshSetup\meshagent-setup.exe'
$taskName = 'InstallMeshAgent'

if (-not $Installer) {
    $found = @(Get-ChildItem -Path $PSScriptRoot -Filter 'meshagent*.exe' -File)
    if ($found.Count -ne 1) { throw "Expected one meshagent*.exe beside this script, found $($found.Count)." }
    $Installer = $found[0].FullName
}
if ($Sha256) {
    $actual = (Get-FileHash -LiteralPath $Installer -Algorithm SHA256).Hash
    if ($actual -ne $Sha256) { throw "The installer's hash is $actual, not the one you gave. Nothing was changed." }
}

if ($PSCmdlet.ShouldProcess($env:COMPUTERNAME, 'Never sleep or hibernate on mains power')) {
    powercfg /change standby-timeout-ac 0
    powercfg /change hibernate-timeout-ac 0
    powercfg /setacvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION 0
    powercfg /setactive SCHEME_CURRENT
}

if ($PSCmdlet.ShouldProcess($env:COMPUTERNAME, 'Install the remote support agent')) {
    New-Item -ItemType Directory -Path (Split-Path $target) -Force | Out-Null
    Copy-Item -LiteralPath $Installer -Destination $target -Force

    $action    = New-ScheduledTaskAction -Execute $target -Argument '-fullinstall'
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName $taskName -Action $action -Principal $principal -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName $taskName
    'Agent install started. The PC should appear in the dashboard within about 2 minutes.'
}
