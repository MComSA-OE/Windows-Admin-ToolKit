<#
.SYNOPSIS
    Wakes computers by sending a Wake-on-LAN magic packet to their MAC addresses.

.DESCRIPTION
    Builds the standard magic packet (6 x 0xFF followed by the MAC address 16 times) and sends it as
    a UDP broadcast. Accepts MAC addresses with ':', '-', '.' or no separators, from parameters or the
    pipeline (e.g. a CSV with a MacAddress column). The target network card and BIOS must have
    Wake-on-LAN enabled; across subnets, use the subnet's directed broadcast address.

.PARAMETER MacAddress
    One or more MAC addresses.

.PARAMETER Broadcast
    Broadcast address. Default: 255.255.255.255. For another subnet use e.g. 10.0.20.255

.PARAMETER Port
    UDP port. Default: 9 (7 is also common).

.EXAMPLE
    .\Invoke-WakeOnLan.ps1 -MacAddress '24:EE:9A:54:1B:E5' -Verbose

.EXAMPLE
    Import-Csv .\lab-pcs.csv | .\Invoke-WakeOnLan.ps1 -Broadcast 10.0.20.255

.EXAMPLE
    # MAC addresses of this computer's active adapters (to record them)
    Get-CimInstance Win32_NetworkAdapter -Filter 'NetConnectionStatus=2' | Select-Object Name, MACAddress
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
    [ValidatePattern('^([0-9A-Fa-f]{2}[:.-]?){5}[0-9A-Fa-f]{2}$')]
    [string[]]$MacAddress,

    [ipaddress]$Broadcast = [ipaddress]::Broadcast,

    [ValidateRange(1, 65535)]
    [int]$Port = 9
)

begin {
    $udp = New-Object System.Net.Sockets.UdpClient
    $udp.EnableBroadcast = $true
    $endpoint = New-Object System.Net.IPEndPoint($Broadcast, $Port)
}
process {
    foreach ($mac in $MacAddress) {
        $hex = $mac -replace '[:.-]', ''
        $bytes = [byte[]](0..5 | ForEach-Object { [Convert]::ToByte($hex.Substring($_ * 2, 2), 16) })
        $packet = [byte[]](@(0xFF) * 6 + ($bytes * 16))
        try {
            $null = $udp.Send($packet, $packet.Length, $endpoint)
            Write-Verbose "Magic packet sent to $mac via $Broadcast`:$Port"
            [pscustomobject]@{ MacAddress = $mac; Sent = $true }
        }
        catch {
            Write-Warning "Could not send to $mac : $($_.Exception.Message)"
            [pscustomobject]@{ MacAddress = $mac; Sent = $false }
        }
    }
}
end { $udp.Close() }
