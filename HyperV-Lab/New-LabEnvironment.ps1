#Requires -RunAsAdministrator
#Requires -Modules Hyper-V
<#
.SYNOPSIS
    Builds a complete multi-site Windows Server lab on Hyper-V from one definition file.

.DESCRIPTION
    Reads a .psd1 lab definition (see lab.sample.psd1) and, in phases:

      Network   Creates the virtual switches (and NAT for internet access).
      VMs       Creates differencing disks from sysprepped parent images, Gen2 VMs with nested
                virtualization, extra NICs and data disks, then starts them.
      Configure Through PowerShell Direct (no network needed): static IPs, gateway, DNS, NIC names,
                no screen timeout, computer name. Waits for each VM to come back.
      Domain    Promotes the first domain controller (new forest), then joins every other VM and
                promotes additional DCs.
      Roles     Installs Windows features per VM, and LAN routing on the router VM.

    Every phase checks what already exists and skips it, so the script can be re-run after a failure
    or to add VMs. Credentials are prompted for - nothing is stored in the script.

    This replaces a dozen copy-paste scripts (one per VM) with a single data-driven build.

.PARAMETER ConfigPath
    Lab definition file.

.PARAMETER Phase
    Which phases to run. Default: all.

.PARAMETER VMName
    Limit the run to these VMs.

.PARAMETER LocalCredential
    Local Administrator credential of the parent images.

.PARAMETER DomainCredential
    Domain admin credential (e.g. CONTOSO\Administrator). After the forest is created this is the
    former local Administrator of the first DC with the same password.

.EXAMPLE
    .\New-LabEnvironment.ps1 -ConfigPath .\lab.sample.psd1

.EXAMPLE
    .\New-LabEnvironment.ps1 -ConfigPath .\lab.sample.psd1 -Phase VMs, Configure -VMName CL-TA, CL-NY
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path $_ -PathType Leaf })]
    [string]$ConfigPath,

    [ValidateSet('Network', 'VMs', 'Configure', 'Domain', 'Roles')]
    [string[]]$Phase = @('Network', 'VMs', 'Configure', 'Domain', 'Roles'),

    [string[]]$VMName,

    [pscredential]$LocalCredential,

    [pscredential]$DomainCredential
)

$ErrorActionPreference = 'Stop'
$lab = Import-PowerShellDataFile -Path $ConfigPath
$vms = @($lab.VMs | Where-Object { -not $VMName -or $VMName -contains $_.Name })
$prefix = "$($lab.LabName)-"

if (-not $LocalCredential -and ($Phase -contains 'Configure' -or $Phase -contains 'Domain')) {
    $LocalCredential = Get-Credential -UserName 'Administrator' -Message 'Local Administrator of the lab base images'
}

function Write-Step([string]$Text) { Write-Host "==> $Text" -ForegroundColor Cyan }

function Wait-LabVM {
    # Waits until PowerShell Direct answers (after a reboot)
    param([string]$Name, [pscredential]$Credential, [int]$TimeoutMinutes = 15)
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    Start-Sleep -Seconds 15
    while ((Get-Date) -lt $deadline) {
        try {
            $null = Invoke-Command -VMName $Name -Credential $Credential -ScriptBlock { $env:COMPUTERNAME } -ErrorAction Stop
            return
        }
        catch { Start-Sleep -Seconds 10 }
    }
    throw "$Name did not respond within $TimeoutMinutes minutes."
}

function Restart-LabVM([string]$Name, [pscredential]$Credential) {
    Restart-VM -Name $Name -Force -Wait -For Heartbeat
    Wait-LabVM -Name $Name -Credential $Credential
}

# ---------------- Network ----------------
if ($Phase -contains 'Network') {
    Write-Step 'Virtual switches'
    foreach ($sw in $lab.Switches) {
        if (-not (Get-VMSwitch -Name $sw.Name -ErrorAction SilentlyContinue)) {
            if ($PSCmdlet.ShouldProcess($sw.Name, "Create $($sw.Type) switch")) { New-VMSwitch -Name $sw.Name -SwitchType $sw.Type | Out-Null }
        }
        if ($sw.NatPrefix) {
            $ifIndex = (Get-NetAdapter -Name "vEthernet ($($sw.Name))").ifIndex
            $len = [int]($sw.NatPrefix -split '/')[1]
            if (-not (Get-NetIPAddress -InterfaceIndex $ifIndex -IPAddress $sw.HostIP -ErrorAction SilentlyContinue)) {
                New-NetIPAddress -InterfaceIndex $ifIndex -IPAddress $sw.HostIP -PrefixLength $len | Out-Null
            }
            if (-not (Get-NetNat -Name "$($sw.Name)-NAT" -ErrorAction SilentlyContinue)) {
                New-NetNat -Name "$($sw.Name)-NAT" -InternalIPInterfaceAddressPrefix $sw.NatPrefix | Out-Null
            }
        }
    }
}

# ---------------- VMs ----------------
if ($Phase -contains 'VMs') {
    if (-not (Test-Path $lab.VhdPath)) { New-Item -ItemType Directory -Path $lab.VhdPath | Out-Null }
    foreach ($vm in $vms) {
        $name = $prefix + $vm.Name
        if (Get-VM -Name $name -ErrorAction SilentlyContinue) { Write-Verbose "$name exists"; continue }
        if (-not $PSCmdlet.ShouldProcess($name, 'Create VM')) { continue }
        Write-Step "Creating $name"

        $switches = @($vm.Switch)
        $osDisk = Join-Path $lab.VhdPath "$name.vhdx"
        New-VHD -ParentPath $lab.ParentDisks[$vm.Parent] -Path $osDisk -Differencing | Out-Null
        New-VM -Name $name -Generation 2 -MemoryStartupBytes ([int64]$vm.MemoryGB * 1GB) -VHDPath $osDisk -SwitchName $switches[0] | Out-Null
        Set-VM -Name $name -AutomaticCheckpointsEnabled $false -ProcessorCount 2
        Set-VMProcessor -VMName $name -ExposeVirtualizationExtensions $true
        for ($i = 1; $i -lt $switches.Count; $i++) { Add-VMNetworkAdapter -VMName $name -SwitchName $switches[$i] }

        $d = 0
        foreach ($size in @($vm.DataDisksGB)) {
            if (-not $size) { continue }
            $d++
            $disk = Join-Path $lab.VhdPath "$name-data$d.vhdx"
            New-VHD -Path $disk -SizeBytes ([int64]$size * 1GB) -Dynamic | Out-Null
            Add-VMHardDiskDrive -VMName $name -Path $disk
        }
        Start-VM -Name $name
    }
}

# ---------------- Configure (IP, DNS, name) ----------------
if ($Phase -contains 'Configure') {
    foreach ($vm in $vms) {
        $name = $prefix + $vm.Name
        Write-Step "Configuring $name"
        Wait-LabVM -Name $name -Credential $LocalCredential
        $nics = @(Get-VMNetworkAdapter -VMName $name)
        $settings = for ($i = 0; $i -lt $nics.Count; $i++) {
            @{
                Mac     = ($nics[$i].MacAddress -replace '(..)(?!$)', '$1-')
                Alias   = @($vm.Switch)[$i] -replace '^Lab-'
                IP      = @($vm.IP)[$i]
                Gateway = @($vm.Gateway)[$i]
            }
        }
        if (-not $PSCmdlet.ShouldProcess($name, 'Set IP, DNS and computer name')) { continue }

        $renamed = Invoke-Command -VMName $name -Credential $LocalCredential -ScriptBlock {
            param($Nics, $Dns, $NewName)
            foreach ($n in $Nics) {
                $adapter = Get-NetAdapter | Where-Object MacAddress -eq $n.Mac
                if (-not $adapter) { continue }
                if ($adapter.Name -ne $n.Alias) { Rename-NetAdapter -Name $adapter.Name -NewName $n.Alias; $adapter = Get-NetAdapter -Name $n.Alias }
                if ($n.IP) {
                    $ip, $len = $n.IP -split '/'
                    if (-not (Get-NetIPAddress -InterfaceIndex $adapter.ifIndex -IPAddress $ip -ErrorAction SilentlyContinue)) {
                        Set-NetIPInterface -InterfaceIndex $adapter.ifIndex -Dhcp Disabled
                        $p = @{ InterfaceIndex = $adapter.ifIndex; IPAddress = $ip; PrefixLength = [int]$len }
                        if ($n.Gateway) { $p.DefaultGateway = $n.Gateway }
                        New-NetIPAddress @p | Out-Null
                    }
                }
            }
            $first = Get-NetAdapter | Where-Object MacAddress -eq $Nics[0].Mac
            Set-DnsClientServerAddress -InterfaceIndex $first.ifIndex -ServerAddresses $Dns
            powercfg.exe /change monitor-timeout-ac 0
            if ($env:COMPUTERNAME -ne $NewName) { Rename-Computer -NewName $NewName -Force; return $true }
            $false
        } -ArgumentList $settings, @($vm.DNS), $vm.Name

        if ($renamed) { Restart-LabVM -Name $name -Credential $LocalCredential }
    }
}

# ---------------- Domain ----------------
if ($Phase -contains 'Domain') {
    $domain = $lab.Domain.Name
    $first = $lab.VMs | Where-Object Role -eq 'FirstDC' | Select-Object -First 1
    $firstName = $prefix + $first.Name

    if ($vms.Name -contains $first.Name) {
        $isDc = Invoke-Command -VMName $firstName -Credential $LocalCredential -ScriptBlock {
            (Get-CimInstance Win32_ComputerSystem).DomainRole -ge 4 } -ErrorAction SilentlyContinue
        if (-not $isDc -and $PSCmdlet.ShouldProcess($firstName, "Create forest $domain")) {
            Write-Step "Creating forest $domain on $firstName"
            $dsrm = Read-Host -AsSecureString 'Directory Services Restore Mode (DSRM) password'
            Invoke-Command -VMName $firstName -Credential $LocalCredential -ScriptBlock {
                param($Domain, $NetBIOS, [securestring]$Dsrm)
                Install-WindowsFeature AD-Domain-Services, GPMC -IncludeManagementTools | Out-Null
                Install-ADDSForest -DomainName $Domain -DomainNetbiosName $NetBIOS -InstallDns `
                    -SafeModeAdministratorPassword $Dsrm -Force -NoRebootOnCompletion | Out-Null
            } -ArgumentList $domain, $lab.Domain.NetBIOS, $dsrm
            Restart-VM -Name $firstName -Force
            Write-Host 'Waiting for the domain controller to finish its first boot (this takes several minutes)...'
            Start-Sleep -Seconds 120
        }
    }

    if (-not $DomainCredential) {
        $DomainCredential = Get-Credential -UserName "$($lab.Domain.NetBIOS)\Administrator" -Message 'Domain administrator'
    }
    Wait-LabVM -Name $firstName -Credential $DomainCredential -TimeoutMinutes 20

    foreach ($vm in $vms | Where-Object Role -ne 'FirstDC') {
        $name = $prefix + $vm.Name
        $joined = Invoke-Command -VMName $name -Credential $LocalCredential -ScriptBlock {
            (Get-CimInstance Win32_ComputerSystem).PartOfDomain } -ErrorAction SilentlyContinue
        if (-not $joined -and $PSCmdlet.ShouldProcess($name, "Join $domain")) {
            Write-Step "Joining $name to $domain"
            Invoke-Command -VMName $name -Credential $LocalCredential -ScriptBlock {
                param($Domain, [pscredential]$JoinCredential) Add-Computer -DomainName $Domain -Credential $JoinCredential -Force
            } -ArgumentList $domain, $DomainCredential
            Restart-LabVM -Name $name -Credential $DomainCredential
        }

        if ($vm.Role -eq 'DC' -and $PSCmdlet.ShouldProcess($name, 'Promote to additional domain controller')) {
            $isDc = Invoke-Command -VMName $name -Credential $DomainCredential -ScriptBlock { (Get-CimInstance Win32_ComputerSystem).DomainRole -ge 4 }
            if (-not $isDc) {
                Write-Step "Promoting $name to domain controller"
                if (-not $dsrm) { $dsrm = Read-Host -AsSecureString 'Directory Services Restore Mode (DSRM) password' }
                Invoke-Command -VMName $name -Credential $DomainCredential -ScriptBlock {
                    param($Domain, [pscredential]$AdminCredential, [securestring]$Dsrm)
                    Install-WindowsFeature AD-Domain-Services, GPMC -IncludeManagementTools | Out-Null
                    Install-ADDSDomainController -DomainName $Domain -InstallDns -Credential $AdminCredential `
                        -SafeModeAdministratorPassword $Dsrm -Force -NoRebootOnCompletion | Out-Null
                } -ArgumentList $domain, $DomainCredential, $dsrm
                Restart-LabVM -Name $name -Credential $DomainCredential
            }
        }
    }
}

# ---------------- Roles ----------------
if ($Phase -contains 'Roles') {
    if (-not $DomainCredential) { $DomainCredential = Get-Credential -UserName "$($lab.Domain.NetBIOS)\Administrator" -Message 'Domain administrator' }
    foreach ($vm in $vms) {
        $name = $prefix + $vm.Name
        $features = @($vm.Features | Where-Object { $_ })
        if ($vm.Role -eq 'Router') { $features += 'RemoteAccess', 'Routing', 'RSAT-RemoteAccess-PowerShell' }
        if (-not $features -or -not $PSCmdlet.ShouldProcess($name, "Install $($features -join ', ')")) { continue }

        Write-Step "Roles on $name : $($features -join ', ')"
        $needsReboot = Invoke-Command -VMName $name -Credential $DomainCredential -ScriptBlock {
            param($Features, $IsRouter)
            $r = Install-WindowsFeature -Name $Features -IncludeManagementTools
            if ($IsRouter -and (Get-RemoteAccess -ErrorAction SilentlyContinue).RoutingStatus -ne 'Installed') {
                Install-RemoteAccess -VpnType RoutingOnly -ErrorAction SilentlyContinue
            }
            $r.RestartNeeded -eq 'Yes'
        } -ArgumentList $features, ($vm.Role -eq 'Router')
        if ($needsReboot) { Restart-LabVM -Name $name -Credential $DomainCredential }
    }
}

Write-Host "`nLab '$($lab.LabName)' is ready." -ForegroundColor Green
Get-VM -Name "$prefix*" | Select-Object Name, State, @{ n = 'MemoryGB'; e = { $_.MemoryStartup / 1GB } }, Uptime | Format-Table -AutoSize
