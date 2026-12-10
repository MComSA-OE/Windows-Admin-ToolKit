#Requires -Modules Az.Accounts, Az.Resources, Az.Network, Az.Compute
<#
.SYNOPSIS
    Deploys a two-region Azure lab: resource groups, VNets, subnets, NSGs, peering and Windows VMs.

.DESCRIPTION
    Region 1 hosts a domain controller and an app server (HTTP open), region 2 a client VM.
    The two VNets are peered so the VMs can talk privately. RDP is allowed ONLY from the address
    you pass in -AllowedRdpSource (your public IP), never from the whole internet. VMs auto-shutdown
    daily to keep lab costs low. Re-running skips resources that already exist.

    For anything beyond a lab, prefer Bicep/Terraform; this script shows the same building blocks
    with the Az PowerShell module.

.PARAMETER Prefix
    Name prefix for all resources. Default: lab

.PARAMETER Region1 / Region2
    Azure regions. Default: northeurope / westeurope

.PARAMETER AllowedRdpSource
    Your public IP or CIDR allowed to RDP, e.g. 203.0.113.10/32

.PARAMETER VmSize
    Default: Standard_B2ms

.PARAMETER ShutdownTime
    Daily auto-shutdown time (HHmm, in -TimeZone). Default: 1900

.EXAMPLE
    .\New-AzLabNetwork.ps1 -AllowedRdpSource "$((Invoke-RestMethod https://api.ipify.org))/32"
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidatePattern('^[a-z0-9]{2,10}$')]
    [string]$Prefix = 'lab',

    [string]$Region1 = 'northeurope',

    [string]$Region2 = 'westeurope',

    [Parameter(Mandatory)]
    [ValidatePattern('^\d{1,3}(\.\d{1,3}){3}(/\d{1,2})?$')]
    [string]$AllowedRdpSource,

    [string]$VmSize = 'Standard_B2ms',

    [string]$ShutdownTime = '1900',

    [string]$TimeZone = 'Israel Standard Time',

    [pscredential]$VmCredential
)

$ErrorActionPreference = 'Stop'
if (-not (Get-AzContext)) { Connect-AzAccount | Out-Null }
if (-not $VmCredential) { $VmCredential = Get-Credential -Message 'Local admin for the VMs (password: 12+ chars, complex)' }

$sites = @(
    @{ Rg = "$Prefix-rg-1"; Location = $Region1; VNet = "$Prefix-vnet-1"; Space = '10.1.0.0/16'; Subnet = '10.1.1.0/24'; Nsg = "$Prefix-nsg-1"; Http = $true }
    @{ Rg = "$Prefix-rg-2"; Location = $Region2; VNet = "$Prefix-vnet-2"; Space = '10.2.0.0/16'; Subnet = '10.2.1.0/24'; Nsg = "$Prefix-nsg-2"; Http = $false }
)
$vmDefs = @(
    @{ Name = "$Prefix-dc1";  Site = 0; Image = 'MicrosoftWindowsServer:WindowsServer:2022-datacenter-azure-edition:latest' }
    @{ Name = "$Prefix-app1"; Site = 0; Image = 'MicrosoftWindowsServer:WindowsServer:2022-datacenter-azure-edition:latest' }
    @{ Name = "$Prefix-cl1";  Site = 1; Image = 'MicrosoftWindowsDesktop:windows-11:win11-23h2-pro:latest' }
)

$vnets = @()
foreach ($s in $sites) {
    if (-not $PSCmdlet.ShouldProcess($s.Rg, "Create network in $($s.Location)")) { continue }
    if (-not (Get-AzResourceGroup -Name $s.Rg -ErrorAction SilentlyContinue)) {
        New-AzResourceGroup -Name $s.Rg -Location $s.Location -Tag @{ Project = 'lab'; ManagedBy = 'PowerShell' } | Out-Null
    }

    $nsg = Get-AzNetworkSecurityGroup -ResourceGroupName $s.Rg -Name $s.Nsg -ErrorAction SilentlyContinue
    if (-not $nsg) {
        $rules = @(New-AzNetworkSecurityRuleConfig -Name 'allow-rdp-from-admin' -Access Allow -Protocol Tcp -Direction Inbound -Priority 100 `
                -SourceAddressPrefix $AllowedRdpSource -SourcePortRange * -DestinationAddressPrefix * -DestinationPortRange 3389)
        if ($s.Http) {
            $rules += New-AzNetworkSecurityRuleConfig -Name 'allow-http' -Access Allow -Protocol Tcp -Direction Inbound -Priority 150 `
                -SourceAddressPrefix Internet -SourcePortRange * -DestinationAddressPrefix * -DestinationPortRange 80
        }
        $nsg = New-AzNetworkSecurityGroup -Name $s.Nsg -ResourceGroupName $s.Rg -Location $s.Location -SecurityRules $rules
    }

    $vnet = Get-AzVirtualNetwork -ResourceGroupName $s.Rg -Name $s.VNet -ErrorAction SilentlyContinue
    if (-not $vnet) {
        $sub = New-AzVirtualNetworkSubnetConfig -Name 'servers' -AddressPrefix $s.Subnet -NetworkSecurityGroup $nsg
        $vnet = New-AzVirtualNetwork -Name $s.VNet -ResourceGroupName $s.Rg -Location $s.Location -AddressPrefix $s.Space -Subnet $sub
    }
    $vnets += $vnet
}

if ($vnets.Count -eq 2 -and -not (Get-AzVirtualNetworkPeering -VirtualNetworkName $vnets[0].Name -ResourceGroupName $vnets[0].ResourceGroupName)) {
    Add-AzVirtualNetworkPeering -Name 'to-site2' -VirtualNetwork $vnets[0] -RemoteVirtualNetworkId $vnets[1].Id | Out-Null
    Add-AzVirtualNetworkPeering -Name 'to-site1' -VirtualNetwork $vnets[1] -RemoteVirtualNetworkId $vnets[0].Id | Out-Null
}

foreach ($v in $vmDefs) {
    $s = $sites[$v.Site]
    if (Get-AzVM -ResourceGroupName $s.Rg -Name $v.Name -ErrorAction SilentlyContinue) { continue }
    if (-not $PSCmdlet.ShouldProcess($v.Name, "Create VM in $($s.Location)")) { continue }
    Write-Host "Creating $($v.Name)..."
    New-AzVM -ResourceGroupName $s.Rg -Location $s.Location -Name $v.Name -Image $v.Image -Size $VmSize `
        -VirtualNetworkName $s.VNet -SubnetName 'servers' -PublicIpAddressName "$($v.Name)-pip" -PublicIpSku Standard `
        -Credential $VmCredential | Out-Null

    $vm = Get-AzVM -ResourceGroupName $s.Rg -Name $v.Name
    $props = @{
        status = 'Enabled'; taskType = 'ComputeVmShutdownTask'
        dailyRecurrence = @{ time = $ShutdownTime }; timeZoneId = $TimeZone; targetResourceId = $vm.Id
        notificationSettings = @{ status = 'Disabled' }
    }
    New-AzResource -ResourceId "/subscriptions/$((Get-AzContext).Subscription.Id)/resourceGroups/$($s.Rg)/providers/microsoft.devtestlab/schedules/shutdown-computevm-$($v.Name)" `
        -Location $s.Location -Properties $props -Force | Out-Null
}

# IIS on the app server through Run Command (no RDP needed)
$app = $vmDefs | Where-Object Name -like '*app1'
if ($PSCmdlet.ShouldProcess($app.Name, 'Install IIS')) {
    Invoke-AzVMRunCommand -ResourceGroupName $sites[0].Rg -VMName $app.Name -CommandId RunPowerShellScript `
        -ScriptString 'Install-WindowsFeature Web-Server -IncludeManagementTools | Out-Null; "Hello from $env:COMPUTERNAME" | Set-Content C:\inetpub\wwwroot\index.html' | Out-Null
}

Get-AzVM -Status | Where-Object Name -like "$Prefix-*" | Select-Object Name, ResourceGroupName, Location, PowerState | Format-Table -AutoSize
Write-Host "Remove everything when done: Get-AzResourceGroup '$Prefix-rg-*' | Remove-AzResourceGroup -Force" -ForegroundColor Yellow
