#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Adds many users to an AD group, from a list file and/or from other groups (nested groups expanded).

.DESCRIPTION
    Collects users from:
      - a text file (one sAMAccountName per line) or a CSV with a SamAccountName column, and/or
      - one or more source groups, expanding nested groups recursively.
    Users that are already members are skipped. Every user gets a result row (Added / AlreadyMember /
    NotFound / Failed) and a summary is printed at the end. Supports -WhatIf.

.PARAMETER Group
    Target group (name, sAMAccountName or DN).

.PARAMETER Path
    Text file (one user per line) or CSV file with a SamAccountName column.

.PARAMETER SourceGroup
    One or more groups whose user members (including nested) are added to the target group.

.PARAMETER ResultPath
    Optional CSV file for the per-user results.

.EXAMPLE
    .\Add-ADGroupMemberBulk.ps1 -Group 'Hackathon-2025' -Path .\users.txt -WhatIf

.EXAMPLE
    .\Add-ADGroupMemberBulk.ps1 -Group 'Hardware Department' -SourceGroup 'RSS Group','Lab Team' -ResultPath .\reports\added.csv
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$Group,

    [ValidateScript({ Test-Path -Path $_ -PathType Leaf })]
    [string]$Path,

    [string[]]$SourceGroup,

    [string]$ResultPath
)

if (-not $Path -and -not $SourceGroup) {
    throw 'Specify -Path, -SourceGroup or both.'
}

$target = Get-ADGroup -Identity $Group -ErrorAction Stop

# Current members, read once (recursive is not used: only direct membership counts here)
$existing = @{}
Get-ADGroupMember -Identity $target | Where-Object objectClass -eq 'user' |
    ForEach-Object { $existing[$_.SamAccountName] = $true }

# Build the list of candidate users
$names = [System.Collections.Generic.List[string]]::new()
if ($Path) {
    if ([IO.Path]::GetExtension($Path) -eq '.csv') {
        Import-Csv -Path $Path | ForEach-Object { if ($_.SamAccountName) { $names.Add($_.SamAccountName.Trim()) } }
    }
    else {
        Get-Content -Path $Path | ForEach-Object { if ($_.Trim()) { $names.Add($_.Trim()) } }
    }
}
foreach ($g in $SourceGroup) {
    Get-ADGroupMember -Identity $g -Recursive | Where-Object objectClass -eq 'user' |
        ForEach-Object { $names.Add($_.SamAccountName) }
}
$names = $names | Sort-Object -Unique

$results = foreach ($name in $names) {
    $status = $null; $detail = ''
    if ($existing.ContainsKey($name)) {
        $status = 'AlreadyMember'
    }
    else {
        $user = Get-ADUser -Filter "SamAccountName -eq '$($name -replace "'", "''")'"
        if (-not $user) {
            $status = 'NotFound'
        }
        elseif ($PSCmdlet.ShouldProcess($target.Name, "Add member $name")) {
            try {
                Add-ADGroupMember -Identity $target -Members $user -ErrorAction Stop
                $status = 'Added'
            }
            catch {
                $status = 'Failed'; $detail = $_.Exception.Message
            }
        }
        else {
            $status = 'WhatIf'
        }
    }
    [pscustomobject]@{ SamAccountName = $name; Group = $target.Name; Status = $status; Detail = $detail }
}

$results | Group-Object Status | ForEach-Object { Write-Host ('{0,-14} {1}' -f $_.Name, $_.Count) }
if ($ResultPath) {
    $results | Export-Csv -Path $ResultPath -NoTypeInformation -Encoding UTF8
    Write-Host "Results saved to $ResultPath"
}
$results
