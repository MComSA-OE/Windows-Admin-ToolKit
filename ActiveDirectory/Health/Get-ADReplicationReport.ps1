#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    One-stop Active Directory replication health check, with an optional forced sync.

.DESCRIPTION
    1. Lists every domain controller and checks it responds (ping + LDAP port 389).
    2. Optionally forces replication of all partitions on every DC (repadmin /syncall /AdeP).
    3. Reports each DC's inbound partners: last success, last attempt, failure count and last error.
    4. Shows the topology: sites, site links (cost, interval), subnets and preferred bridgehead servers.
    Results can be exported to CSV.

.PARAMETER Sync
    Force replication from every DC before reporting.

.PARAMETER ShowTopology
    Also print sites, site links, subnets and bridgeheads.

.PARAMETER Path
    Optional CSV for the partner status table.

.EXAMPLE
    .\Get-ADReplicationReport.ps1 -ShowTopology

.EXAMPLE
    .\Get-ADReplicationReport.ps1 -Sync -Path .\reports\replication.csv
#>
[CmdletBinding()]
param(
    [switch]$Sync,
    [switch]$ShowTopology,
    [string]$Path
)

$domain = Get-ADDomain
$dcs = @(Get-ADDomainController -Filter *)
Write-Host "Domain $($domain.DNSRoot): $($dcs.Count) domain controller(s)" -ForegroundColor Cyan

$reach = foreach ($dc in $dcs) {
    [pscustomobject]@{
        DC     = $dc.HostName
        Site   = $dc.Site
        Ping   = [bool](Test-Connection -ComputerName $dc.HostName -Count 1 -Quiet)
        LDAP   = (Test-NetConnection -ComputerName $dc.HostName -Port 389 -WarningAction SilentlyContinue).TcpTestSucceeded
        IsGC   = $dc.IsGlobalCatalog
        RODC   = $dc.IsReadOnly
    }
}
$reach | Format-Table -AutoSize

if ($Sync) {
    foreach ($dc in $reach | Where-Object LDAP) {
        Write-Host "Forcing replication from $($dc.DC)..."
        & repadmin.exe /syncall $dc.DC /AdeP | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Warning "repadmin returned $LASTEXITCODE on $($dc.DC)" }
    }
    Start-Sleep -Seconds 10
}

$partners = foreach ($dc in $reach | Where-Object LDAP) {
    Get-ADReplicationPartnerMetadata -Target $dc.DC -Partition * -ErrorAction SilentlyContinue | ForEach-Object {
        [pscustomobject]@{
            DC               = $dc.DC
            Partner          = ($_.Partner -split ',')[1] -replace '^CN='
            Partition        = $_.Partition
            LastSuccess      = $_.LastReplicationSuccess
            LastAttempt      = $_.LastReplicationAttempt
            ConsecutiveFails = $_.ConsecutiveReplicationFailures
            LastResult       = $_.LastReplicationResult
        }
    }
}
$failing = @($partners | Where-Object { $_.ConsecutiveFails -gt 0 -or $_.LastResult -ne 0 })
if ($failing) {
    Write-Host "$($failing.Count) partner link(s) with errors:" -ForegroundColor Red
    $failing | Format-Table DC, Partner, Partition, LastSuccess, ConsecutiveFails, LastResult -AutoSize
}
else {
    Write-Host 'All replication partners report success.' -ForegroundColor Green
}

if ($ShowTopology) {
    Write-Host "`nSites" -ForegroundColor Cyan
    Get-ADReplicationSite -Filter * -Properties Description | Format-Table Name, Description -AutoSize
    Write-Host 'Site links' -ForegroundColor Cyan
    Get-ADReplicationSiteLink -Filter * | Format-Table Name, Cost, ReplicationFrequencyInMinutes, @{ n = 'Sites'; e = { ($_.SitesIncluded | ForEach-Object { ($_ -split ',')[0] -replace '^CN=' }) -join ', ' } } -AutoSize
    Write-Host 'Site link bridges' -ForegroundColor Cyan
    Get-ADReplicationSiteLinkBridge -Filter * | Format-Table Name, SiteLinksIncluded -AutoSize
    Write-Host 'Subnets' -ForegroundColor Cyan
    Get-ADReplicationSubnet -Filter * | Format-Table Name, @{ n = 'Site'; e = { ($_.Site -split ',')[0] -replace '^CN=' } } -AutoSize
    Write-Host 'Preferred bridgehead servers' -ForegroundColor Cyan
    $config = (Get-ADRootDSE).configurationNamingContext
    $ip = Get-ADObject -Identity "CN=IP,CN=Inter-Site Transports,CN=Sites,$config" -Properties bridgeheadServerListBL
    if ($ip.bridgeheadServerListBL) { $ip.bridgeheadServerListBL } else { '(none - KCC chooses automatically)' }
}

if ($Path) {
    $partners | Export-Csv -Path $Path -NoTypeInformation -Encoding UTF8
    Write-Host "Saved to $Path"
}
