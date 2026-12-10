#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Finds locked-out accounts and unlocks the ones you select (or all of them).

.DESCRIPTION
    Lists locked accounts with the last logon and bad-password details. In interactive mode a
    picker (Out-GridView) lets the help desk choose which accounts to unlock; -All unlocks every
    locked account (useful after a known incident). Returns a result row per account.

.PARAMETER All
    Unlock every locked account without the picker.

.PARAMETER SearchBase
    Optional OU to limit the search.

.EXAMPLE
    .\Unlock-ADLockedAccount.ps1

.EXAMPLE
    .\Unlock-ADLockedAccount.ps1 -All -SearchBase 'OU=Users,DC=contoso,DC=com' -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$All,
    [string]$SearchBase
)

$search = @{ LockedOut = $true; UsersOnly = $true }
if ($SearchBase) { $search.SearchBase = $SearchBase }

$locked = @(Search-ADAccount @search | ForEach-Object {
    Get-ADUser -Identity $_.DistinguishedName -Properties LastLogonDate, LastBadPasswordAttempt, BadLogonCount, UserPrincipalName
} | Select-Object Name, SamAccountName, UserPrincipalName, LastLogonDate, LastBadPasswordAttempt, BadLogonCount, DistinguishedName)

if (-not $locked) {
    Write-Host 'There are no locked accounts.' -ForegroundColor Yellow
    return
}

$selected = if ($All) { $locked } else { $locked | Out-GridView -Title 'Select accounts to unlock' -OutputMode Multiple }

foreach ($u in $selected) {
    if ($PSCmdlet.ShouldProcess($u.SamAccountName, 'Unlock account')) {
        try {
            Unlock-ADAccount -Identity $u.DistinguishedName -ErrorAction Stop
            Write-Host "Unlocked $($u.Name)" -ForegroundColor Green
            [pscustomobject]@{ SamAccountName = $u.SamAccountName; Status = 'Unlocked' }
        }
        catch {
            Write-Warning "Could not unlock $($u.Name): $($_.Exception.Message)"
            [pscustomobject]@{ SamAccountName = $u.SamAccountName; Status = 'Failed' }
        }
    }
}
