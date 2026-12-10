#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Removes a user from all of their groups except the ones you choose to keep, with a backup first.

.DESCRIPTION
    Typical uses: a role change, or cleaning access before handing an account to someone else.
    The current memberships are saved to a CSV (so they can be restored), the list of groups to
    remove is shown, and you are asked to confirm (unless -Confirm:$false). The primary group
    (normally Domain Users) is never removed.

.PARAMETER Identity
    The user (sAMAccountName, UPN or DN).

.PARAMETER KeepGroup
    Wildcard patterns of group names to keep, e.g. 'VPN-Users','Dept-*'.

.PARAMETER BackupPath
    Folder for the membership backup. Default: .\backups

.EXAMPLE
    .\Remove-ADUserGroupMembership.ps1 -Identity dana.levi -KeepGroup 'VPN-Users','All-Staff' -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)]
    [string]$Identity,

    [string[]]$KeepGroup = @(),

    [string]$BackupPath = '.\backups'
)

$user = Get-ADUser -Identity $Identity -Properties MemberOf -ErrorAction Stop
$groups = @($user.MemberOf | ForEach-Object { Get-ADGroup -Identity $_ })

if (-not $groups) {
    Write-Host "$($user.SamAccountName) has no group memberships to remove."
    return
}

if (-not (Test-Path $BackupPath)) { New-Item -ItemType Directory -Path $BackupPath | Out-Null }
$backup = Join-Path $BackupPath ("{0}-groups-{1:yyyyMMdd-HHmm}.csv" -f $user.SamAccountName, (Get-Date))
$groups | Select-Object Name, DistinguishedName | Export-Csv -Path $backup -NoTypeInformation -Encoding UTF8
Write-Host "Backup of current memberships: $backup"

$toRemove = $groups | Where-Object { $g = $_; -not ($KeepGroup | Where-Object { $g.Name -like $_ }) }
Write-Host "Groups to remove from $($user.SamAccountName):"
$toRemove | ForEach-Object { Write-Host "  - $($_.Name)" }

foreach ($g in $toRemove) {
    if ($PSCmdlet.ShouldProcess($g.Name, "Remove $($user.SamAccountName)")) {
        try {
            Remove-ADGroupMember -Identity $g -Members $user -Confirm:$false -ErrorAction Stop
            [pscustomobject]@{ Group = $g.Name; Status = 'Removed' }
        }
        catch {
            [pscustomobject]@{ Group = $g.Name; Status = "Failed: $($_.Exception.Message)" }
        }
    }
}
