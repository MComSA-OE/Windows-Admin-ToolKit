<#
.SYNOPSIS
    Connects one or more servers to an iSCSI target portal (e.g. shared storage for a failover cluster).

.DESCRIPTION
    On every server: sets the Microsoft iSCSI Initiator service to start automatically, adds the target
    portal, connects persistently (survives reboots) to the target(s) and returns the connections.
    Optionally enables multipath (MPIO) when the portal is reachable over two networks.

.PARAMETER ComputerName
    Servers that should connect, e.g. the cluster nodes.

.PARAMETER TargetPortal
    IP or name of the iSCSI target server.

.PARAMETER TargetIqn
    Connect only to these target IQNs. Default: all targets the portal offers.

.PARAMETER EnableMpio
    Install MPIO and claim iSCSI devices (a reboot may be required).

.EXAMPLE
    .\Connect-IscsiTargetRemote.ps1 -ComputerName NODE1,NODE2 -TargetPortal 10.0.50.10 -Credential (Get-Credential)
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string[]]$ComputerName,

    [Parameter(Mandatory)]
    [string]$TargetPortal,

    [int]$Port = 3260,

    [string[]]$TargetIqn,

    [switch]$EnableMpio,

    [pscredential]$Credential
)

$session = @{ ComputerName = $ComputerName }
if ($Credential) { $session.Credential = $Credential }
if (-not $PSCmdlet.ShouldProcess(($ComputerName -join ', '), "Connect to iSCSI portal $TargetPortal")) { return }

Invoke-Command @session -ScriptBlock {
    param($Portal, $Port, $Iqn, $Mpio)
    Set-Service -Name MSiSCSI -StartupType Automatic
    Start-Service -Name MSiSCSI

    if ($Mpio) {
        Install-WindowsFeature Multipath-IO | Out-Null
        Enable-MSDSMAutomaticClaim -BusType iSCSI -ErrorAction SilentlyContinue
    }

    if (-not (Get-IscsiTargetPortal | Where-Object TargetPortalAddress -eq $Portal)) {
        New-IscsiTargetPortal -TargetPortalAddress $Portal -TargetPortalPortNumber $Port | Out-Null
    }
    $targets = Get-IscsiTarget | Where-Object { -not $Iqn -or $Iqn -contains $_.NodeAddress }
    foreach ($t in $targets | Where-Object { -not $_.IsConnected }) {
        Connect-IscsiTarget -NodeAddress $t.NodeAddress -IsPersistent $true -IsMultipathEnabled ([bool]$Mpio) | Out-Null
    }
    Get-IscsiConnection | Select-Object @{ n = 'Computer'; e = { $env:COMPUTERNAME } }, TargetAddress, InitiatorAddress, ConnectionIdentifier
} -ArgumentList $TargetPortal, $Port, $TargetIqn, [bool]$EnableMpio
