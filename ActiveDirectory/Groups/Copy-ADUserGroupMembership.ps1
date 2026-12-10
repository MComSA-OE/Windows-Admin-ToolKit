#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Copies group memberships from one user to another (the "same access as..." request).

.DESCRIPTION
    Adds the target user to every group the source user belongs to, except groups that match
    -ExcludeGroup patterns (for example license or MFA pilot groups). Groups the target already
    has are skipped. Without -SourceUser / -TargetUser a picker window (Out-GridView) is shown.

.PARAMETER SourceUser
    User to copy memberships from.

.PARAMETER TargetUser
    User that receives the memberships.

.PARAMETER ExcludeGroup
    Wildcard patterns of group names to skip, e.g. 'Jira-*','*VPN*'.

.PARAMETER Credential
    Optional credential with rights to modify the groups.

.EXAMPLE
    .\Copy-ADUserGroupMembership.ps1 -SourceUser dana.levi -TargetUser noa.cohen -ExcludeGroup '*Admins*' -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$SourceUser,
    [string]$TargetUser,
    [string[]]$ExcludeGroup = @(),
    [pscredential]$Credential
)

$cred = @{}
if ($Credential) { $cred.Credential = $Credential }

function Select-User([string]$Title) {
    $picked = Get-ADUser -Filter 'Enabled -eq $true' @cred |
        Select-Object Name, SamAccountName |
        Sort-Object Name |
        Out-GridView -Title $Title -OutputMode Single
    if (-not $picked) { throw 'No user selected.' }
    $picked.SamAccountName
}

if (-not $SourceUser) { $SourceUser = Select-User 'Choose the SOURCE user (copy from)' }
if (-not $TargetUser) { $TargetUser = Select-User 'Choose the TARGET user (copy to)' }

$source = Get-ADUser -Identity $SourceUser -Properties MemberOf @cred -ErrorAction Stop
$target = Get-ADUser -Identity $TargetUser -Properties MemberOf @cred -ErrorAction Stop
$already = @{}
$target.MemberOf | ForEach-Object { $already[$_] = $true }

foreach ($dn in $source.MemberOf) {
    $group = Get-ADGroup -Identity $dn @cred
    $status = 'Added'
    if ($ExcludeGroup | Where-Object { $group.Name -like $_ }) { $status = 'Excluded' }
    elseif ($already.ContainsKey($dn)) { $status = 'AlreadyMember' }
    elseif ($PSCmdlet.ShouldProcess($group.Name, "Add $($target.SamAccountName)")) {
        try { Add-ADGroupMember -Identity $group -Members $target @cred -ErrorAction Stop }
        catch { $status = "Failed: $($_.Exception.Message)" }
    }
    else { $status = 'WhatIf' }

    [pscustomobject]@{ Group = $group.Name; Status = $status }
}
