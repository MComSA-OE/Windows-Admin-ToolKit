#Requires -Modules ExchangeOnlineManagement
<#
.SYNOPSIS
    Mailbox inventory for a migration, and (optionally) FullAccess for the migration service account.

.DESCRIPTION
    Exports every mailbox (or those in one OU / with one domain) with type, size, item count and
    archive status - the numbers needed to plan a mailbox migration batch.
    With -GrantFullAccessTo it also grants FullAccess to the migration account (e.g. MigrationWiz
    or BitTitan), without automapping so the mailboxes do not appear in that account's Outlook.

    Works with Exchange Online (Connect-ExchangeOnline) or on-prem Exchange (run in the Exchange
    Management Shell; -OrganizationalUnit applies there).

.PARAMETER Domain
    Only mailboxes whose primary SMTP address is in this domain.

.PARAMETER OrganizationalUnit
    On-prem / hosted Exchange: only mailboxes in this OU.

.PARAMETER GrantFullAccessTo
    Migration account that should get FullAccess on the exported mailboxes.

.PARAMETER Path
    Output CSV. Default: .\reports\mailboxes-<date>.csv

.EXAMPLE
    Connect-ExchangeOnline
    .\Export-MailboxInventory.ps1 -Domain contoso.com

.EXAMPLE
    .\Export-MailboxInventory.ps1 -OrganizationalUnit 'OU=contoso.com,OU=Hosted,DC=mail,DC=local' -GrantFullAccessTo migration@contoso.com -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$Domain,
    [string]$OrganizationalUnit,
    [string]$GrantFullAccessTo,
    [string]$Path = (".\reports\mailboxes-{0:yyyyMMdd}.csv" -f (Get-Date))
)

$get = @{ ResultSize = 'Unlimited' }
if ($OrganizationalUnit) { $get.OrganizationalUnit = $OrganizationalUnit }
$mailboxes = @(Get-Mailbox @get)
if ($Domain) { $mailboxes = @($mailboxes | Where-Object { $_.PrimarySmtpAddress -like "*@$Domain" }) }
Write-Host "Found $($mailboxes.Count) mailbox(es)."

$rows = foreach ($mb in $mailboxes) {
    $stats = Get-MailboxStatistics -Identity $mb.Identity -ErrorAction SilentlyContinue
    [pscustomobject]@{
        DisplayName        = $mb.DisplayName
        PrimarySmtpAddress = $mb.PrimarySmtpAddress
        Domain             = ("$($mb.PrimarySmtpAddress)" -split '@')[1]
        Type               = $mb.RecipientTypeDetails
        ItemCount          = $stats.ItemCount
        TotalSize          = "$($stats.TotalItemSize)"
        LastLogon          = $stats.LastLogonTime
        ArchiveEnabled     = $mb.ArchiveStatus -eq 'Active'
        LitigationHold     = $mb.LitigationHoldEnabled
    }
    if ($GrantFullAccessTo -and $PSCmdlet.ShouldProcess($mb.PrimarySmtpAddress, "Grant FullAccess to $GrantFullAccessTo")) {
        Add-MailboxPermission -Identity $mb.Identity -User $GrantFullAccessTo -AccessRights FullAccess -AutoMapping:$false | Out-Null
    }
}

$folder = Split-Path $Path -Parent
if ($folder -and -not (Test-Path $folder)) { New-Item -ItemType Directory -Path $folder | Out-Null }
$rows | Export-Csv -Path $Path -NoTypeInformation -Encoding UTF8
Write-Host "Saved to $Path"
