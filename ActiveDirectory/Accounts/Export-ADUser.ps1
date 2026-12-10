#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Exports users from an OU to CSV with the attributes you choose (inventory, migrations, HR checks).

.PARAMETER SearchBase
    OU to export. Default: the whole domain.

.PARAMETER Property
    Attributes to export.

.PARAMETER IncludeDisabled
    Include disabled accounts (default: enabled only).

.PARAMETER Path
    Output CSV. Default: .\reports\ad-users-<date>.csv

.EXAMPLE
    .\Export-ADUser.ps1 -SearchBase 'OU=Customer1,OU=Hosted,DC=contoso,DC=com' -Property Name,UserPrincipalName,givenName,sn
#>
[CmdletBinding()]
param(
    [string]$SearchBase,

    [string[]]$Property = @('Name', 'DisplayName', 'GivenName', 'Surname', 'SamAccountName', 'UserPrincipalName',
        'EmailAddress', 'Department', 'Title', 'Manager', 'Enabled', 'LastLogonDate', 'WhenCreated'),

    [switch]$IncludeDisabled,

    [string]$Path = (".\reports\ad-users-{0:yyyyMMdd}.csv" -f (Get-Date))
)

$query = @{ Filter = if ($IncludeDisabled) { '*' } else { 'Enabled -eq $true' }; Properties = $Property }
if ($SearchBase) { $query.SearchBase = $SearchBase }

$folder = Split-Path -Path $Path -Parent
if ($folder -and -not (Test-Path $folder)) { New-Item -ItemType Directory -Path $folder | Out-Null }

$users = Get-ADUser @query | Select-Object -Property $Property
$users | Export-Csv -Path $Path -NoTypeInformation -Encoding UTF8
Write-Host "Exported $(@($users).Count) user(s) to $Path"
