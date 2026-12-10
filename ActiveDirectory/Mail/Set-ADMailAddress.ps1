#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Sets the primary SMTP address (and an optional routing alias) on AD users, groups or contacts.

.DESCRIPTION
    In a hybrid Exchange Online setup, mail and proxyAddresses in on-prem AD are the source of truth.
    This sets mail = alias@EmailDomain and makes it the primary address (SMTP:), keeps the other
    existing addresses as secondary (smtp:), and optionally adds alias@RoutingDomain.
    Works for one object (-Identity) or many (-CsvPath with columns Identity and optionally Alias).

.PARAMETER Identity
    sAMAccountName (users/groups) or name/DN (contacts).

.PARAMETER ObjectType
    User, Group or Contact.

.PARAMETER Alias
    Part before the @. Default: the object's sAMAccountName (or the contact's name without spaces).

.PARAMETER EmailDomain
    Primary SMTP domain.

.PARAMETER RoutingDomain
    Optional onmicrosoft.com routing domain.

.PARAMETER CsvPath
    Bulk mode: CSV with Identity and optional Alias columns.

.EXAMPLE
    .\Set-ADMailAddress.ps1 -Identity dana.levi -ObjectType User -EmailDomain contoso.com -RoutingDomain contoso.mail.onmicrosoft.com -WhatIf

.EXAMPLE
    .\Set-ADMailAddress.ps1 -CsvPath .\contacts.csv -ObjectType Contact -EmailDomain partner.com
#>
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Single')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Single')]
    [string]$Identity,

    [Parameter(ParameterSetName = 'Single')]
    [string]$Alias,

    [Parameter(Mandatory, ParameterSetName = 'Bulk')]
    [ValidateScript({ Test-Path $_ -PathType Leaf })]
    [string]$CsvPath,

    [Parameter(Mandatory)]
    [ValidateSet('User', 'Group', 'Contact')]
    [string]$ObjectType,

    [Parameter(Mandatory)]
    [string]$EmailDomain,

    [string]$RoutingDomain
)

function Get-Target([string]$Id, [string]$Type) {
    switch ($Type) {
        'User'    { Get-ADUser  -Identity $Id -Properties mail, proxyAddresses }
        'Group'   { Get-ADGroup -Identity $Id -Properties mail, proxyAddresses }
        'Contact' {
            $esc = $Id -replace "'", "''"
            Get-ADObject -Filter "objectClass -eq 'contact' -and (Name -eq '$esc' -or DistinguishedName -eq '$esc')" -Properties mail, proxyAddresses
        }
    }
}

$items = if ($PSCmdlet.ParameterSetName -eq 'Bulk') { Import-Csv $CsvPath } else { [pscustomobject]@{ Identity = $Identity; Alias = $Alias } }

foreach ($item in $items) {
    $obj = Get-Target -Id $item.Identity -Type $ObjectType
    if (-not $obj) { Write-Warning "Not found: $($item.Identity)"; continue }

    $a = if ($item.Alias) { $item.Alias } elseif ($obj.SamAccountName) { $obj.SamAccountName } else { $obj.Name -replace '\s', '' }
    $primary = "$a@$EmailDomain"

    # Keep existing addresses as secondary, put the new one first as primary
    $others = @($obj.proxyAddresses | Where-Object { $_ -and ($_ -replace '^smtp:', '') -ne $primary } |
        ForEach-Object { if ($_ -clike 'SMTP:*') { 'smtp:' + $_.Substring(5) } else { $_ } })
    $proxy = @("SMTP:$primary") + $others
    if ($RoutingDomain -and ($proxy -notcontains "smtp:$a@$RoutingDomain")) { $proxy += "smtp:$a@$RoutingDomain" }

    if ($PSCmdlet.ShouldProcess($obj.Name, "Set primary SMTP $primary")) {
        Set-ADObject -Identity $obj.DistinguishedName -Replace @{ mail = $primary; proxyAddresses = [string[]]$proxy }
    }
    [pscustomobject]@{ Name = $obj.Name; Primary = $primary; ProxyAddresses = $proxy -join '; ' }
}
