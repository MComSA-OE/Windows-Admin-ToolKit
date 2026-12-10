#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Keeps department groups in sync with the users in each department OU (staff group + managers group).

.DESCRIPTION
    Reads a mapping CSV with one row per department:
        OU, MembersGroup, ManagersGroup
    For every OU, all enabled users are added to MembersGroup, and users whose Title matches
    -ManagerTitle are added to ManagersGroup. With -RemoveExtra, members that no longer belong
    (moved, disabled or no longer a manager) are removed. Run it on a schedule so group-based
    access follows the org chart without manual work.

.PARAMETER MappingPath
    CSV with columns OU, MembersGroup, ManagersGroup (ManagersGroup may be empty).
    See samples\department-groups.sample.csv

.PARAMETER ManagerTitle
    Wildcard used to detect managers by Title. Default: '*Manager*'

.PARAMETER RemoveExtra
    Also remove group members that no longer match.

.EXAMPLE
    .\Sync-ADDepartmentGroup.ps1 -MappingPath .\samples\department-groups.sample.csv -WhatIf

.EXAMPLE
    .\Sync-ADDepartmentGroup.ps1 -MappingPath .\department-groups.csv -RemoveExtra
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path $_ -PathType Leaf })]
    [string]$MappingPath,

    [string]$ManagerTitle = '*Manager*',

    [switch]$RemoveExtra
)

function Sync-Group {
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$GroupName, [object[]]$Wanted, [string]$Department, [bool]$Prune)
    if (-not $GroupName) { return }
    $group = Get-ADGroup -Identity $GroupName -ErrorAction Stop
    $current = @(Get-ADGroupMember -Identity $group | Where-Object objectClass -eq 'user')
    $currentDn = @{}; $current | ForEach-Object { $currentDn[$_.DistinguishedName] = $true }
    $wantedDn = @{};  $Wanted  | ForEach-Object { $wantedDn[$_.DistinguishedName] = $true }

    $add = @($Wanted | Where-Object { -not $currentDn.ContainsKey($_.DistinguishedName) })
    $del = @(if ($Prune) { $current | Where-Object { -not $wantedDn.ContainsKey($_.DistinguishedName) } })

    if ($add -and $PSCmdlet.ShouldProcess($GroupName, "Add $($add.Count) member(s)")) {
        Add-ADGroupMember -Identity $group -Members $add
    }
    if ($del -and $PSCmdlet.ShouldProcess($GroupName, "Remove $($del.Count) member(s)")) {
        Remove-ADGroupMember -Identity $group -Members $del -Confirm:$false
    }
    [pscustomobject]@{ Department = $Department; Group = $GroupName; Added = $add.Count; Removed = $del.Count; Total = $Wanted.Count }
}

foreach ($row in Import-Csv -Path $MappingPath) {
    $users = @(Get-ADUser -SearchBase $row.OU -Filter 'Enabled -eq $true' -Properties Title)
    $managers = @($users | Where-Object { $_.Title -like $ManagerTitle })
    $dept = ($row.OU -split ',')[0] -replace '^OU='

    Sync-Group -GroupName $row.MembersGroup  -Wanted $users    -Department $dept -Prune $RemoveExtra.IsPresent
    Sync-Group -GroupName $row.ManagersGroup -Wanted $managers -Department $dept -Prune $RemoveExtra.IsPresent
}
