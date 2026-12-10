#Requires -Modules Microsoft.Graph.Authentication, Microsoft.Graph.Groups
<#
.SYNOPSIS
    Deletes Entra ID groups listed in a CSV, after showing what will be removed.

.DESCRIPTION
    For cleanups after a migration or a reorganisation. Each group is looked up first and its
    name and member count are shown; deletion asks for confirmation unless -Confirm:$false.
    Deleted Microsoft 365 groups can be restored from the recycle bin for 30 days.

    CSV column: GroupId (object id) or DisplayName.

.EXAMPLE
    .\Remove-EntraGroupFromCsv.ps1 -CsvPath .\old-groups.csv -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path $_ -PathType Leaf })]
    [string]$CsvPath
)

Connect-MgGraph -Scopes 'Group.ReadWrite.All' -NoWelcome

foreach ($row in Import-Csv -Path $CsvPath) {
    $group = if ($row.GroupId) { Get-MgGroup -GroupId $row.GroupId -ErrorAction SilentlyContinue }
             else { @(Get-MgGroup -Filter "displayName eq '$($row.DisplayName -replace "'", "''")'") }
    if (@($group).Count -ne 1) {
        [pscustomobject]@{ Group = "$($row.GroupId)$($row.DisplayName)"; Status = "Skipped: found $(@($group).Count) match(es)" }
        continue
    }
    $count = @(Get-MgGroupMember -GroupId $group.Id -All).Count
    if ($PSCmdlet.ShouldProcess("$($group.DisplayName) ($count members)", 'Delete group')) {
        try {
            Remove-MgGroup -GroupId $group.Id -ErrorAction Stop
            [pscustomobject]@{ Group = $group.DisplayName; Status = 'Deleted' }
        }
        catch { [pscustomobject]@{ Group = $group.DisplayName; Status = "Failed: $($_.Exception.Message)" } }
    }
}
