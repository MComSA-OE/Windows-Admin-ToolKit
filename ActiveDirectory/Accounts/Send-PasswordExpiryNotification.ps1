#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Emails users whose domain password expires within N days, with instructions for changing it.

.DESCRIPTION
    Uses msDS-UserPasswordExpiryTimeComputed, which respects Fine-Grained Password Policies.
    Intended to run daily as a scheduled task. -TestRecipient sends every message to one mailbox
    instead of the users (for testing), and -WhatIf shows who would be notified.
    A CSV log of every notification is written to -LogPath.

.PARAMETER DaysBefore
    Notify when the password expires within this many days. Default: 7.

.PARAMETER SmtpServer
    SMTP relay that accepts anonymous or authenticated mail from this server.

.PARAMETER From
    Sender address, e.g. 'IT Support <no-reply@contoso.com>'.

.PARAMETER HelpdeskContact
    Text shown at the end of the message (phone, portal link).

.PARAMETER SearchBase
    Optional OU to limit the scope.

.PARAMETER TestRecipient
    Send all messages to this address instead of the users.

.PARAMETER LogPath
    Folder for the CSV log. Default: .\logs

.EXAMPLE
    .\Send-PasswordExpiryNotification.ps1 -SmtpServer smtp.contoso.com -From 'IT <no-reply@contoso.com>' `
        -HelpdeskContact 'service desk: ext. 5000' -TestRecipient it-team@contoso.com

.NOTES
    Send-MailMessage is marked obsolete by Microsoft but is still available in Windows PowerShell 5.1
    and PowerShell 7. For Exchange Online without an SMTP relay, use Microsoft Graph (Send-MgUserMail).
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateRange(1, 60)]
    [int]$DaysBefore = 7,

    [Parameter(Mandatory)]
    [string]$SmtpServer,

    [Parameter(Mandatory)]
    [string]$From,

    [string]$HelpdeskContact = 'your IT service desk',

    [string]$SearchBase,

    [string]$TestRecipient,

    [int]$Port = 25,

    [switch]$UseSsl,

    [string]$LogPath = '.\logs'
)

$query = @{
    Filter     = 'Enabled -eq $true -and PasswordNeverExpires -eq $false'
    Properties = 'DisplayName', 'EmailAddress', 'msDS-UserPasswordExpiryTimeComputed'
}
if ($SearchBase) { $query.SearchBase = $SearchBase }

$today = (Get-Date).Date
$log = [System.Collections.Generic.List[object]]::new()

foreach ($u in Get-ADUser @query) {
    $raw = $u.'msDS-UserPasswordExpiryTimeComputed'
    if (-not $raw -or $raw -eq 0 -or $raw -eq [int64]::MaxValue) { continue }
    $expires = [datetime]::FromFileTime($raw)
    $daysLeft = ($expires.Date - $today).Days
    if ($daysLeft -lt 0 -or $daysLeft -gt $DaysBefore) { continue }

    $to = if ($TestRecipient) { $TestRecipient } else { $u.EmailAddress }
    if (-not $to) {
        $log.Add([pscustomobject]@{ User = $u.SamAccountName; Expires = $expires; DaysLeft = $daysLeft; SentTo = ''; Status = 'NoEmail' })
        continue
    }

    $when = if ($daysLeft -eq 0) { 'today' } elseif ($daysLeft -eq 1) { 'tomorrow' } else { "in $daysLeft days" }
    $subject = "Your password expires $when"
    $body = @"
<p>Hello $([System.Net.WebUtility]::HtmlEncode($u.DisplayName)),</p>
<p>Your company password expires <b>$when</b> ($($expires.ToString('dddd, dd MMMM yyyy HH:mm'))).
Please change it before then to avoid being locked out.</p>
<p><b>How to change it (Windows):</b> make sure you are on the company network or connected to VPN,
press <b>Ctrl+Alt+Del</b>, choose <b>Change a password</b> and follow the steps.<br>
<b>Mac / mobile:</b> change it in the Microsoft 365 portal under <i>Settings &gt; Password</i>.</p>
<p>A good password is at least 12 characters long, does not include your name, and mixes letters, digits and symbols.</p>
<p>Questions? Contact $([System.Net.WebUtility]::HtmlEncode($HelpdeskContact)).</p>
"@

    $status = 'WhatIf'
    if ($PSCmdlet.ShouldProcess($to, "Send password expiry notice for $($u.SamAccountName) ($when)")) {
        try {
            Send-MailMessage -To $to -From $From -Subject $subject -Body $body -BodyAsHtml -Encoding UTF8 `
                -SmtpServer $SmtpServer -Port $Port -UseSsl:$UseSsl -ErrorAction Stop -WarningAction SilentlyContinue
            $status = 'Sent'
        }
        catch { $status = "Failed: $($_.Exception.Message)" }
    }
    $log.Add([pscustomobject]@{ User = $u.SamAccountName; Expires = $expires; DaysLeft = $daysLeft; SentTo = $to; Status = $status })
}

if (-not (Test-Path $LogPath)) { New-Item -ItemType Directory -Path $LogPath | Out-Null }
$file = Join-Path $LogPath ("password-expiry-{0:yyyyMMdd}.csv" -f (Get-Date))
$log | Export-Csv -Path $file -NoTypeInformation -Encoding UTF8 -Append
Write-Host "$(@($log | Where-Object Status -eq 'Sent').Count) notice(s) sent. Log: $file"
$log
