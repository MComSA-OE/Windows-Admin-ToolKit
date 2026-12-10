#Requires -Modules Microsoft.Graph.Authentication, Microsoft.Graph.Users
<#
.SYNOPSIS
    Creates cloud-only Entra ID users from a CSV with unique random temporary passwords.

.DESCRIPTION
    Microsoft Graph replacement for the retired AzureAD module. Each user gets a different,
    cryptographically random temporary password and must change it at first sign-in.
    Existing UPNs are skipped. The temporary passwords are written to a separate file only if you
    ask for it with -HandoverFile - store it securely and delete it after handing the passwords over.

    CSV columns: DisplayName, UserPrincipalName [, GivenName, Surname, JobTitle, Department, UsageLocation]

.PARAMETER CsvPath
    Input CSV.

.PARAMETER UsageLocation
    Default two-letter country code (required before assigning licenses). Default: IL

.PARAMETER HandoverFile
    Optional CSV to write UPN + temporary password.

.EXAMPLE
    .\New-EntraUserFromCsv.ps1 -CsvPath ..\samples\entra-users.sample.csv -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path $_ -PathType Leaf })]
    [string]$CsvPath,

    [ValidatePattern('^[A-Z]{2}$')]
    [string]$UsageLocation = 'IL',

    [string]$HandoverFile
)

. (Join-Path $PSScriptRoot '..\Utilities\New-SecurePassword.ps1') -DefineOnly

Connect-MgGraph -Scopes 'User.ReadWrite.All' -NoWelcome
$issued = [System.Collections.Generic.List[object]]::new()

foreach ($row in Import-Csv -Path $CsvPath) {
    $upn = $row.UserPrincipalName.Trim()
    if (Get-MgUser -Filter "userPrincipalName eq '$($upn -replace "'", "''")'" -ErrorAction SilentlyContinue) {
        [pscustomobject]@{ UserPrincipalName = $upn; Status = 'Exists' }; continue
    }
    $password = New-SecurePassword -Length 16
    $body = @{
        AccountEnabled    = $true
        DisplayName       = $row.DisplayName
        UserPrincipalName = $upn
        MailNickname      = ($upn -split '@')[0] -replace '[^A-Za-z0-9._-]', ''
        UsageLocation     = if ($row.UsageLocation) { $row.UsageLocation } else { $UsageLocation }
        PasswordProfile   = @{ Password = $password; ForceChangePasswordNextSignIn = $true }
    }
    foreach ($f in 'GivenName', 'Surname', 'JobTitle', 'Department') { if ($row.$f) { $body[$f] = $row.$f } }

    if ($PSCmdlet.ShouldProcess($upn, 'Create Entra ID user')) {
        try {
            $null = New-MgUser -BodyParameter $body -ErrorAction Stop
            $issued.Add([pscustomobject]@{ UserPrincipalName = $upn; TemporaryPassword = $password })
            [pscustomobject]@{ UserPrincipalName = $upn; Status = 'Created' }
        }
        catch { [pscustomobject]@{ UserPrincipalName = $upn; Status = "Failed: $($_.Exception.Message)" } }
    }
}

if ($HandoverFile -and $issued.Count) {
    $issued | Export-Csv -Path $HandoverFile -NoTypeInformation -Encoding UTF8
    Write-Warning "Temporary passwords written to $HandoverFile. Hand them over securely and delete the file."
}
