#Requires -Modules DhcpServer
<#
.SYNOPSIS
    Removes BAD_ADDRESS leases from one or all DHCP scopes, freeing addresses lost to IP conflicts.

.DESCRIPTION
    When DHCP conflict detection (or a client) finds an address already in use, the server marks the
    lease as BAD_ADDRESS and stops handing it out. On a busy scope these can exhaust the pool.
    This lists them per scope and removes them. Find and fix the device with the static IP first,
    or the address will be marked bad again.

.PARAMETER ComputerName
    DHCP server. Default: this computer.

.PARAMETER ScopeId
    One scope (e.g. 10.0.10.0). Default: all IPv4 scopes on the server.

.EXAMPLE
    .\Remove-DhcpBadAddressLease.ps1 -ComputerName dhcp01.contoso.com -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$ComputerName = $env:COMPUTERNAME,
    [ipaddress[]]$ScopeId
)

if (-not $ScopeId) { $ScopeId = (Get-DhcpServerv4Scope -ComputerName $ComputerName).ScopeId }

foreach ($scope in $ScopeId) {
    $bad = @(Get-DhcpServerv4Lease -ComputerName $ComputerName -ScopeId $scope | Where-Object HostName -eq 'BAD_ADDRESS')
    foreach ($lease in $bad) {
        if ($PSCmdlet.ShouldProcess("$($lease.IPAddress) in $scope", 'Remove BAD_ADDRESS lease')) {
            $lease | Remove-DhcpServerv4Lease -ComputerName $ComputerName
            [pscustomobject]@{ Scope = "$scope"; IPAddress = "$($lease.IPAddress)"; Status = 'Removed' }
        }
    }
    if (-not $bad) { Write-Verbose "No BAD_ADDRESS leases in $scope" }
}
