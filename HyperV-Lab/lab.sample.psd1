# Lab definition for New-LabEnvironment.ps1
# Two sites (Tel Aviv / New York) joined by a routed link, a domain, PKI, DHCP, a file server, WSUS and clients.
# Parent disks are sysprepped base images (Windows Server / Windows client) with a known local admin password.
@{
    LabName     = 'ContosoLab'
    VhdPath     = 'F:\Lab\VHD'
    ParentDisks = @{
        Server     = 'F:\Lab\Base\WS2022-Desktop.vhdx'
        ServerCore = 'F:\Lab\Base\WS2022-Core.vhdx'
        Client     = 'F:\Lab\Base\Win11.vhdx'
    }
    Domain      = @{
        Name    = 'contoso.lab'
        NetBIOS = 'CONTOSO'
    }
    Switches    = @(
        @{ Name = 'Lab-TelAviv';  Type = 'Private' }
        @{ Name = 'Lab-NewYork';  Type = 'Private' }
        @{ Name = 'Lab-Storage1'; Type = 'Private' }
        @{ Name = 'Lab-Storage2'; Type = 'Private' }
        # Internet for the lab through NAT on the host
        @{ Name = 'Lab-NAT'; Type = 'Internal'; NatPrefix = '192.168.100.0/24'; HostIP = '192.168.100.1' }
    )
    VMs         = @(
        @{ Name = 'DC1';   Parent = 'Server';     MemoryGB = 4; Switch = 'Lab-TelAviv'; IP = '172.16.10.1/24';  Gateway = '172.16.10.254'; DNS = '127.0.0.1';   Role = 'FirstDC' }
        @{ Name = 'RTR1';  Parent = 'ServerCore'; MemoryGB = 1; Switch = 'Lab-TelAviv', 'Lab-NewYork', 'Lab-NAT'
           IP = '172.16.10.254/24', '172.16.20.254/24', '192.168.100.2/24'; Gateway = '', '', '192.168.100.1'; DNS = '172.16.10.1'; Role = 'Router' }
        @{ Name = 'DC2';   Parent = 'Server';     MemoryGB = 4; Switch = 'Lab-NewYork'; IP = '172.16.20.1/24';  Gateway = '172.16.20.254'; DNS = '172.16.10.1'; Role = 'DC' }
        @{ Name = 'CA1';   Parent = 'Server';     MemoryGB = 2; Switch = 'Lab-TelAviv'; IP = '172.16.10.2/24';  Gateway = '172.16.10.254'; DNS = '172.16.10.1'; Role = 'Member'; Features = 'Web-Server' }
        @{ Name = 'DHCP1'; Parent = 'ServerCore'; MemoryGB = 1; Switch = 'Lab-TelAviv'; IP = '172.16.10.3/24';  Gateway = '172.16.10.254'; DNS = '172.16.10.1'; Role = 'Member'; Features = 'DHCP' }
        @{ Name = 'FS1';   Parent = 'ServerCore'; MemoryGB = 2; Switch = 'Lab-NewYork'; IP = '172.16.20.10/24'; Gateway = '172.16.20.254'; DNS = '172.16.20.1'; Role = 'Member'; Features = 'FS-FileServer', 'FS-DFS-Namespace'; DataDisksGB = 60, 60, 60 }
        @{ Name = 'WSUS1'; Parent = 'Server';     MemoryGB = 4; Switch = 'Lab-TelAviv'; IP = '172.16.10.12/24'; Gateway = '172.16.10.254'; DNS = '172.16.10.1'; Role = 'Member'; DataDisksGB = 100 }
        @{ Name = 'CL-TA'; Parent = 'Client';     MemoryGB = 2; Switch = 'Lab-TelAviv'; IP = '172.16.10.50/24'; Gateway = '172.16.10.254'; DNS = '172.16.10.1'; Role = 'Member' }
        @{ Name = 'CL-NY'; Parent = 'Client';     MemoryGB = 2; Switch = 'Lab-NewYork'; IP = '172.16.20.50/24'; Gateway = '172.16.20.254'; DNS = '172.16.20.1'; Role = 'Member' }
    )
}
