#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Lists (and optionally exports) the members of a group, with an optional attribute filter and a count.

.DESCRIPTION
    Replaces several one-off scripts: "members of group", "count members", and "find members whose
    location attribute is / is not X". Nested groups can be expanded with -Recursive.

.PARAMETER Group
    The group to list.

.PARAMETER Recursive
    Include members of nested groups.

.PARAMETER FilterAttribute
    A user attribute to filter on, e.g. extensionAttribute9, Country, Department.

.PARAMETER FilterValue
    Wildcard value for -FilterAttribute, e.g. '*Israel*'.

.PARAMETER NotMatch
    Return members whose attribute does NOT match the value.

.PARAMETER Path
    Optional CSV output file.

.EXAMPLE
    .\Export-ADGroupMember.ps1 -Group 'jira-sd-agents' -Path .\reports\agents.csv

.EXAMPLE
    # Members outside Israel, based on a custom attribute
    .\Export-ADGroupMember.ps1 -Group 'All-Staff' -Recursive -FilterAttribute extensionAttribute9 -FilterValue '*Israel*' -NotMatch
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$Group,

    [switch]$Recursive,

    [string]$FilterAttribute,

    [string]$FilterValue = '*',

    [switch]$NotMatch,

    [string]$Path
)

$props = @('Department', 'Title', 'Enabled')
if ($FilterAttribute) { $props += $FilterAttribute }

$members = Get-ADGroupMember -Identity $Group -Recursive:$Recursive -ErrorAction Stop
$rows = foreach ($m in $members) {
    if ($m.objectClass -ne 'user') {
        [pscustomobject]@{ Name = $m.Name; SamAccountName = $m.SamAccountName; ObjectClass = $m.objectClass; Department = $null; Title = $null; Enabled = $null; FilterValue = $null }
        continue
    }
    $u = Get-ADUser -Identity $m.DistinguishedName -Properties $props
    [pscustomobject]@{
        Name           = $u.Name
        SamAccountName = $u.SamAccountName
        ObjectClass    = 'user'
        Department     = $u.Department
        Title          = $u.Title
        Enabled        = $u.Enabled
        FilterValue    = if ($FilterAttribute) { $u.$FilterAttribute } else { $null }
    }
}

if ($FilterAttribute) {
    $rows = $rows | Where-Object { $_.ObjectClass -eq 'user' -and (($_.FilterValue -like $FilterValue) -xor [bool]$NotMatch) }
}

Write-Host "Members found: $(@($rows).Count)"
if ($Path) {
    $rows | Export-Csv -Path $Path -NoTypeInformation -Encoding UTF8
    Write-Host "Saved to $Path"
}
$rows
