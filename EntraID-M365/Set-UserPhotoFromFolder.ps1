#Requires -Modules ActiveDirectory, Microsoft.Graph.Authentication, Microsoft.Graph.Users
<#
.SYNOPSIS
    Uploads profile photos for new employees who do not have one yet, from a folder of <EmployeeID>.jpg files.

.DESCRIPTION
    Finds AD users created in the last N days that have an EmployeeID, looks for <EmployeeID>.jpg in
    the photo folder (for example the badge-system export) and uploads it to Microsoft 365 through
    Microsoft Graph (Teams, Outlook, SharePoint). Users that already have a photo are left alone.
    A CSV report is written and can be emailed.

    Uses Graph because the Exchange Online Set-UserPhoto cmdlet is being retired.
    For unattended runs, connect with an app registration and certificate
    (Connect-MgGraph -ClientId ... -TenantId ... -CertificateThumbprint ...) before running.

.PARAMETER SearchBase
    OU with the users.

.PARAMETER PhotoFolder
    Folder (local or UNC) with <EmployeeID>.jpg files. Photos should be square and under 4 MB.

.PARAMETER CreatedWithinDays
    Only users created in this many days. Default: 365.

.PARAMETER ReportPath
    CSV report path. Default: .\reports\photo-update-<date>.csv

.EXAMPLE
    .\Set-UserPhotoFromFolder.ps1 -SearchBase 'OU=HQ,OU=Users,DC=contoso,DC=com' -PhotoFolder '\\fs01\badges\photos' -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$SearchBase,

    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path $_ -PathType Container })]
    [string]$PhotoFolder,

    [int]$CreatedWithinDays = 365,

    [string]$ReportPath = (".\reports\photo-update-{0:yyyyMMdd}.csv" -f (Get-Date))
)

if (-not (Get-MgContext)) { Connect-MgGraph -Scopes 'User.ReadWrite.All' -NoWelcome }

$since = (Get-Date).AddDays(-$CreatedWithinDays).Date
$users = Get-ADUser -SearchBase $SearchBase -Filter { WhenCreated -ge $since -and Enabled -eq $true } -Properties EmployeeID, UserPrincipalName |
    Where-Object EmployeeID

$report = foreach ($u in $users) {
    $file = Join-Path $PhotoFolder "$($u.EmployeeID).jpg"
    $status = $null
    $hasPhoto = $false
    try { $null = Get-MgUserPhoto -UserId $u.UserPrincipalName -ErrorAction Stop; $hasPhoto = $true }
    catch { Write-Verbose "$($u.UserPrincipalName) has no photo yet" }

    if ($hasPhoto) { $status = 'AlreadyHasPhoto' }
    elseif (-not (Test-Path $file)) { $status = 'PhotoFileNotFound' }
    elseif ((Get-Item $file).Length -gt 4MB) { $status = 'PhotoTooLarge' }
    elseif ($PSCmdlet.ShouldProcess($u.UserPrincipalName, "Upload $file")) {
        try {
            Set-MgUserPhotoContent -UserId $u.UserPrincipalName -InFile $file -ErrorAction Stop
            $status = 'Updated'
        }
        catch { $status = "Failed: $($_.Exception.Message)" }
    }
    else { $status = 'WhatIf' }

    [pscustomobject]@{ User = $u.UserPrincipalName; EmployeeID = $u.EmployeeID; Status = $status }
}

$folder = Split-Path $ReportPath -Parent
if ($folder -and -not (Test-Path $folder)) { New-Item -ItemType Directory -Path $folder | Out-Null }
$report | Export-Csv -Path $ReportPath -NoTypeInformation -Encoding UTF8
$report | Group-Object Status | ForEach-Object { Write-Host ('{0,-20} {1}' -f $_.Name, $_.Count) }
Write-Host "Report: $ReportPath"
