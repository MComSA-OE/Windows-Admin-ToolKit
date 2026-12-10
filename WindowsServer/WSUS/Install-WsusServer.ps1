#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Installs and configures a WSUS server: content folder, upstream source, proxy, languages,
    products, classifications, computer groups and the IIS application pool fix.

.DESCRIPTION
    Automates the WSUS post-install wizard so a new server is configured the same way every time:
      - Installs the UpdateServices role (WID database) and runs postinstall to the content folder
      - Syncs from Microsoft Update, optionally through a proxy
      - Selects update languages, products and classifications
      - Runs the first category sync and waits for it, then starts a full sync
      - Creates computer target groups (client-side targeting)
      - Raises the WsusPool memory limit, the most common cause of WSUS console crashes
    Approvals are intentionally not automated: create auto-approval rules for your environment.

.PARAMETER ContentDir
    Folder for update files. Default: D:\WSUS

.PARAMETER Product
    Product titles to enable, exactly as shown in WSUS (wildcards allowed).

.PARAMETER Classification
    Update classifications to enable.

.PARAMETER Language
    Update languages. Default: en

.PARAMETER ProxyServer
    Optional proxy host name or IP. Use -ProxyPort for a non-default port.

.PARAMETER TargetGroup
    Computer groups to create.

.EXAMPLE
    .\Install-WsusServer.ps1 -ContentDir D:\WSUS -Product 'Windows Server 2022','Windows 11' -TargetGroup Servers,Workstations,Pilot
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$ContentDir = 'D:\WSUS',

    [string[]]$Product = @('Windows Server 2022', 'Windows 11'),

    [string[]]$Classification = @('Critical Updates', 'Security Updates', 'Update Rollups', 'Updates', 'Definition Updates'),

    [string[]]$Language = @('en'),

    [string]$ProxyServer,

    [int]$ProxyPort = 80,

    [string[]]$TargetGroup = @('Servers', 'Workstations', 'Pilot'),

    [int]$CategorySyncTimeoutMinutes = 60
)

$ErrorActionPreference = 'Stop'
if (-not $PSCmdlet.ShouldProcess($env:COMPUTERNAME, 'Install and configure WSUS')) { return }

Install-WindowsFeature -Name UpdateServices -IncludeManagementTools | Out-Null
if (-not (Test-Path $ContentDir)) { New-Item -ItemType Directory -Path $ContentDir | Out-Null }
& "$env:ProgramFiles\Update Services\Tools\WsusUtil.exe" postinstall CONTENT_DIR=$ContentDir
if ($LASTEXITCODE -ne 0) { throw "WsusUtil postinstall failed ($LASTEXITCODE)" }

$wsus = Get-WsusServer
$config = $wsus.GetConfiguration()
Set-WsusServerSynchronization -SyncFromMU | Out-Null
if ($ProxyServer) {
    $config.UseProxy = $true
    $config.ProxyName = $ProxyServer
    $config.ProxyServerPort = $ProxyPort
}
$config.AllUpdateLanguagesEnabled = $false
$langs = New-Object System.Collections.Specialized.StringCollection
$langs.AddRange([string[]]$Language)
$config.SetEnabledUpdateLanguages($langs)
$config.TargetingMode = 'Client'
$config.Save()

Write-Host 'Initial category sync (this can take a while)...'
$sub = $wsus.GetSubscription()
$sub.StartSynchronizationForCategoryOnly()
$deadline = (Get-Date).AddMinutes($CategorySyncTimeoutMinutes)
while ($sub.GetSynchronizationStatus() -ne 'NotProcessing' -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 15; Write-Host '.' -NoNewline }
Write-Host ''

Get-WsusProduct | ForEach-Object {
    $title = $_.Product.Title
    if ($Product | Where-Object { $title -like $_ }) { $_ | Set-WsusProduct } else { $_ | Set-WsusProduct -Disable }
}
Get-WsusClassification | ForEach-Object {
    if ($Classification -contains $_.Classification.Title) { $_ | Set-WsusClassification } else { $_ | Set-WsusClassification -Disable }
}

$config.OobeInitialized = $true
$config.Save()
$sub.SynchronizeAutomatically = $true
$sub.NumberOfSynchronizationsPerDay = 1
$sub.Save()

$existing = $wsus.GetComputerTargetGroups() | ForEach-Object Name
foreach ($g in $TargetGroup) { if ($existing -notcontains $g) { $null = $wsus.CreateComputerTargetGroup($g) } }

# The default WsusPool memory limit (~1.7 GB) makes the console and clients fail on busy servers
Import-Module WebAdministration
Set-ItemProperty IIS:\AppPools\WsusPool -Name recycling.periodicRestart.privateMemory -Value 0
Set-ItemProperty IIS:\AppPools\WsusPool -Name queueLength -Value 2000
Restart-WebAppPool -Name WsusPool

$sub.StartSynchronization()
Write-Host 'WSUS is configured and the first full sync has started.' -ForegroundColor Green
Write-Host "Point clients at http://$($env:COMPUTERNAME):8530 with a GPO (client-side targeting groups: $($TargetGroup -join ', '))."
