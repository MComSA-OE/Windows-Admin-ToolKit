#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Moves disabled users and/or computers from the working OUs into a "Disabled" OU.

.DESCRIPTION
    Keeps production OUs clean and makes sure GPOs and delegations for active objects do not apply
    to leftovers. Objects already in the target OU are skipped. Supports -WhatIf.

.PARAMETER SearchBase
    OU to scan.

.PARAMETER TargetOU
    Destination OU for disabled objects.

.PARAMETER ObjectType
    User, Computer or both. Default: User.

.PARAMETER ExcludePattern
    Wildcard patterns of names to leave in place (e.g. service accounts kept disabled on purpose).

.EXAMPLE
    .\Move-ADDisabledObject.ps1 -SearchBase 'OU=Company,DC=contoso,DC=com' -TargetOU 'OU=Disabled,DC=contoso,DC=com' -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$SearchBase,

    [Parameter(Mandatory)]
    [string]$TargetOU,

    [ValidateSet('User', 'Computer')]
    [string[]]$ObjectType = 'User',

    [string[]]$ExcludePattern = @()
)

$null = Get-ADOrganizationalUnit -Identity $TargetOU -ErrorAction Stop

$objects = @()
if ($ObjectType -contains 'User')     { $objects += Get-ADUser     -SearchBase $SearchBase -Filter 'Enabled -eq $false' }
if ($ObjectType -contains 'Computer') { $objects += Get-ADComputer -SearchBase $SearchBase -Filter 'Enabled -eq $false' }

foreach ($o in $objects) {
    if ($o.DistinguishedName -like "*,$TargetOU") { continue }
    if ($ExcludePattern | Where-Object { $o.Name -like $_ }) { continue }
    if ($PSCmdlet.ShouldProcess($o.Name, "Move to $TargetOU")) {
        Move-ADObject -Identity $o.DistinguishedName -TargetPath $TargetOU
        [pscustomobject]@{ Name = $o.Name; Type = $o.ObjectClass; From = ($o.DistinguishedName -replace '^CN=.+?(?<!\\),'); To = $TargetOU }
    }
}
