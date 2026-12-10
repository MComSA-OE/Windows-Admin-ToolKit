#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Restricts when users may log on (e.g. Sunday-Thursday 09:00-17:00), built from days and hours.

.DESCRIPTION
    The logonHours attribute is a 21-byte bitmap: 7 days x 24 hours, one bit per hour, stored in UTC.
    Hand-written byte arrays are easy to get wrong (and silently shift by the UTC offset), so this
    script builds the bitmap from readable input and converts local time to UTC.

.PARAMETER Identity
    One or more users.

.PARAMETER SearchBase
    Apply to all users in this OU instead.

.PARAMETER Days
    Allowed days. Default: Sunday-Thursday.

.PARAMETER StartHour
    First allowed hour (local time, 0-23).

.PARAMETER EndHour
    End hour, exclusive (local time, 1-24). 17 means logon is allowed until 17:00.

.PARAMETER UtcOffsetHours
    Offset of local time from UTC. Default: this computer's current offset.

.PARAMETER Clear
    Remove the restriction (allow logon at any time).

.EXAMPLE
    .\Set-ADLogonHours.ps1 -SearchBase 'OU=Manufacturing,OU=Branches,DC=contoso,DC=com' -StartHour 9 -EndHour 17 -WhatIf

.EXAMPLE
    .\Set-ADLogonHours.ps1 -Identity temp.worker -Days Monday,Tuesday -StartHour 8 -EndHour 12
#>
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Identity')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Identity')]
    [string[]]$Identity,

    [Parameter(Mandatory, ParameterSetName = 'OU')]
    [string]$SearchBase,

    [System.DayOfWeek[]]$Days = @('Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday'),

    [ValidateRange(0, 23)]
    [int]$StartHour = 9,

    [ValidateRange(1, 24)]
    [int]$EndHour = 17,

    [double]$UtcOffsetHours = [TimeZoneInfo]::Local.GetUtcOffset((Get-Date)).TotalHours,

    [switch]$Clear
)

if (-not $Clear -and $EndHour -le $StartHour) { throw 'EndHour must be later than StartHour.' }

# Build the 168-bit week (index 0 = Sunday 00:00 UTC)
[byte[]]$hours = New-Object byte[] 21
if ($Clear) {
    for ($i = 0; $i -lt 21; $i++) { $hours[$i] = 255 }
}
else {
    foreach ($day in $Days) {
        for ($h = $StartHour; $h -lt $EndHour; $h++) {
            $utcIndex = ([int]$day * 24 + $h - [int][math]::Round($UtcOffsetHours) + 168) % 168
            $hours[[math]::Floor($utcIndex / 8)] = $hours[[math]::Floor($utcIndex / 8)] -bor [byte](1 -shl ($utcIndex % 8))
        }
    }
}

$users = if ($PSCmdlet.ParameterSetName -eq 'OU') { Get-ADUser -Filter * -SearchBase $SearchBase } else { $Identity | ForEach-Object { Get-ADUser -Identity $_ } }
$desc = if ($Clear) { 'any time' } else { "$($Days -join ',') $StartHour`:00-$EndHour`:00 (UTC offset $UtcOffsetHours)" }

foreach ($u in $users) {
    if ($PSCmdlet.ShouldProcess($u.SamAccountName, "Set logon hours: $desc")) {
        Set-ADUser -Identity $u -Replace @{ logonHours = $hours }
        [pscustomobject]@{ SamAccountName = $u.SamAccountName; LogonHours = $desc }
    }
}
