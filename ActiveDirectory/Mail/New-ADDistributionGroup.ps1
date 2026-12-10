#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Creates a mail-enabled distribution group in on-prem AD (synced to Exchange Online), with validation.

.DESCRIPTION
    Checks that neither the name nor the address is already used (by any user, group or contact),
    creates the group, sets mail and proxyAddresses (primary SMTP + optional onmicrosoft.com alias)
    and optionally adds members. Replaces three near-identical interactive scripts.

.PARAMETER Name
    Display name of the group.

.PARAMETER Alias
    The part before the @. Default: the name without spaces.

.PARAMETER EmailDomain
    Primary SMTP domain, e.g. contoso.com

.PARAMETER RoutingDomain
    Optional secondary domain, e.g. contoso.mail.onmicrosoft.com

.PARAMETER Path
    OU for the group.

.PARAMETER Member
    Optional members (sAMAccountNames). Use -PickMembers to choose from a list instead.

.EXAMPLE
    .\New-ADDistributionGroup.ps1 -Name 'Finance Team' -EmailDomain contoso.com `
        -RoutingDomain contoso.mail.onmicrosoft.com -Path 'OU=Distribution Groups,DC=contoso,DC=com' -Member dana.levi,noa.cohen
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$Name,

    [ValidatePattern('^[A-Za-z0-9._-]+$')]
    [string]$Alias,

    [Parameter(Mandatory)]
    [string]$EmailDomain,

    [string]$RoutingDomain,

    [Parameter(Mandatory)]
    [string]$Path,

    [ValidateSet('Universal', 'Global')]
    [string]$GroupScope = 'Universal',

    [string]$Description,

    [string[]]$Member,

    [switch]$PickMembers
)

if (-not $Alias) { $Alias = $Name -replace '[^A-Za-z0-9._-]', '' }
$mail = "$Alias@$EmailDomain"

$nameTaken = Get-ADGroup -Filter "Name -eq '$($Name -replace "'", "''")'"
$mailTaken = Get-ADObject -Filter "mail -eq '$mail' -or proxyAddresses -eq 'smtp:$mail'"
if ($nameTaken) { throw "A group named '$Name' already exists." }
if ($mailTaken) { throw "The address $mail is already used by $($mailTaken.Name)." }

$proxy = @("SMTP:$mail")
if ($RoutingDomain) { $proxy += "smtp:$Alias@$RoutingDomain" }

if ($PSCmdlet.ShouldProcess($Name, "Create distribution group <$mail>")) {
    $params = @{
        Name            = $Name
        SamAccountName  = $Alias
        GroupCategory   = 'Distribution'
        GroupScope      = $GroupScope
        Path            = $Path
        OtherAttributes = @{ mail = $mail; proxyAddresses = [string[]]$proxy }
        PassThru        = $true
    }
    if ($Description) { $params.Description = $Description }
    $group = New-ADGroup @params

    if ($PickMembers) {
        $Member = Get-ADUser -Filter 'Enabled -eq $true' | Select-Object Name, SamAccountName | Sort-Object Name |
            Out-GridView -Title "Members for $Name" -OutputMode Multiple | ForEach-Object SamAccountName
    }
    if ($Member) { Add-ADGroupMember -Identity $group -Members $Member }

    Write-Host "Created $Name <$mail> with $(@($Member).Count) member(s)." -ForegroundColor Green
    $group
}
