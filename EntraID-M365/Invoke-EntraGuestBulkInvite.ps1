#Requires -Modules Microsoft.Graph.Authentication, Microsoft.Graph.Users, Microsoft.Graph.Groups, Microsoft.Graph.Identity.SignIns
<#
.SYNOPSIS
    Invites external guests from a CSV and adds them to an Entra ID group (idempotent).

.DESCRIPTION
    For each row (Email, optional DisplayName):
      1. Finds an existing user/guest with that address, or sends a B2B invitation.
      2. Adds the user to the target group, unless already a member.
    Group membership is read once up front, so large groups are not re-queried per row.
    Safe to re-run with the same file. Supports -WhatIf.

.PARAMETER CsvPath
    CSV with Email and optional DisplayName columns.

.PARAMETER GroupName
    Display name of the target group (must be unique), or use -GroupId.

.PARAMETER RedirectUrl
    Where guests land after accepting the invitation. Default: https://myapps.microsoft.com

.PARAMETER NoInvitationEmail
    Create the guests without sending Microsoft's invitation email.

.EXAMPLE
    .\Invoke-EntraGuestBulkInvite.ps1 -CsvPath .\guests.csv -GroupName 'Partners - Project X' -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByName')]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path $_ -PathType Leaf })]
    [string]$CsvPath,

    [Parameter(Mandatory, ParameterSetName = 'ByName')]
    [string]$GroupName,

    [Parameter(Mandatory, ParameterSetName = 'ById')]
    [string]$GroupId,

    [string]$RedirectUrl = 'https://myapps.microsoft.com',

    [switch]$NoInvitationEmail
)

Connect-MgGraph -Scopes 'User.Read.All', 'User.Invite.All', 'GroupMember.ReadWrite.All' -NoWelcome

if ($PSCmdlet.ParameterSetName -eq 'ByName') {
    $groups = @(Get-MgGroup -Filter "displayName eq '$($GroupName -replace "'", "''")'" -ConsistencyLevel eventual -CountVariable n)
    if ($groups.Count -ne 1) { throw "Expected exactly one group named '$GroupName', found $($groups.Count). Use -GroupId." }
    $GroupId = $groups[0].Id
}
$members = @{}
Get-MgGroupMember -GroupId $GroupId -All | ForEach-Object { $members[$_.Id] = $true }
Write-Host "Group has $($members.Count) member(s)."

function Find-User([string]$Email) {
    $e = $Email -replace "'", "''"
    Get-MgUser -Filter "mail eq '$e' or userPrincipalName eq '$e' or otherMails/any(x:x eq '$e')" -ConsistencyLevel eventual -CountVariable c -Top 1
}

foreach ($row in Import-Csv -Path $CsvPath) {
    $email = "$($row.Email)".Trim()
    if (-not $email) { continue }
    $result = [ordered]@{ Email = $email; User = 'Existing'; Group = 'AlreadyMember'; Detail = '' }

    try {
        $user = Find-User $email
        if (-not $user) {
            if ($PSCmdlet.ShouldProcess($email, 'Send B2B invitation')) {
                $inv = New-MgInvitation -InvitedUserEmailAddress $email -InviteRedirectUrl $RedirectUrl `
                    -InvitedUserDisplayName $row.DisplayName -SendInvitationMessage:(-not $NoInvitationEmail)
                $userId = $inv.InvitedUser.Id
                $result.User = 'Invited'
            }
            else { $result.User = 'WhatIf'; $result.Group = 'WhatIf'; [pscustomobject]$result; continue }
        }
        else { $userId = $user.Id }

        if (-not $members.ContainsKey($userId)) {
            if ($PSCmdlet.ShouldProcess($email, 'Add to group')) {
                New-MgGroupMember -GroupId $GroupId -DirectoryObjectId $userId
                $members[$userId] = $true
                $result.Group = 'Added'
            }
            else { $result.Group = 'WhatIf' }
        }
    }
    catch {
        $result.Detail = $_.Exception.Message
        Write-Warning "$email : $($result.Detail)"
    }
    [pscustomobject]$result
}
