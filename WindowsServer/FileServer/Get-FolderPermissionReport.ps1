<#
.SYNOPSIS
    Reports who has access to the folders of a file share (NTFS ACLs), resolved against Active Directory.

.DESCRIPTION
    For every folder under -Path (to the depth you choose), lists each access rule with the rights,
    allow/deny and whether it is inherited. Each identity is resolved in AD so the report shows if it
    is a user or a group, and flags disabled users and identities that no longer exist (orphaned SIDs)
    - the usual findings in an access review. Built-in principals can be excluded.

.PARAMETER Path
    Root folder or share, e.g. \\fs01\Departments or T:\

.PARAMETER Depth
    How many folder levels to scan below -Path. Default: 1 (direct subfolders).

.PARAMETER ExplicitOnly
    Report only explicit (non-inherited) permissions - usually what an access review needs.

.PARAMETER Exclude
    Identity name patterns to skip. Default: BUILTIN, NT AUTHORITY, CREATOR OWNER, Everyone.

.PARAMETER OutputPath
    CSV file. Default: .\reports\folder-permissions-<date>.csv

.EXAMPLE
    .\Get-FolderPermissionReport.ps1 -Path \\fs01\Departments -Depth 2 -ExplicitOnly
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path $_ -PathType Container })]
    [string]$Path,

    [ValidateRange(0, 10)]
    [int]$Depth = 1,

    [switch]$ExplicitOnly,

    [string[]]$Exclude = @('BUILTIN\*', 'NT AUTHORITY\*', 'CREATOR OWNER', 'Everyone'),

    [string]$OutputPath = (".\reports\folder-permissions-{0:yyyyMMdd}.csv" -f (Get-Date))
)

$adAvailable = [bool](Get-Module -ListAvailable ActiveDirectory)
if ($adAvailable) { Import-Module ActiveDirectory }
$cache = @{}

function Resolve-Identity([string]$Identity) {
    if ($cache.ContainsKey($Identity)) { return $cache[$Identity] }
    $info = [pscustomobject]@{ Type = 'Unknown'; Enabled = $null; Note = '' }
    if ($Identity -like 'S-1-*') { $info.Note = 'Orphaned SID (account deleted)' }
    elseif ($adAvailable) {
        $sam = ($Identity -split '\\')[-1]
        $obj = Get-ADObject -Filter "sAMAccountName -eq '$($sam -replace "'", "''")'" -Properties objectClass, userAccountControl
        if ($obj) {
            $info.Type = $obj.objectClass
            if ($obj.objectClass -eq 'user') { $info.Enabled = -not ($obj.userAccountControl -band 2) }
            if ($info.Enabled -eq $false) { $info.Note = 'Disabled user still has access' }
        }
        else { $info.Note = 'Not found in AD (local or other domain)' }
    }
    $cache[$Identity] = $info
    $info
}

$folders = @(Get-Item -Path $Path)
if ($Depth -gt 0) { $folders += Get-ChildItem -Path $Path -Directory -Recurse -Depth ($Depth - 1) -ErrorAction SilentlyContinue }

$rows = foreach ($f in $folders) {
    try { $acl = Get-Acl -Path $f.FullName -ErrorAction Stop }
    catch { [pscustomobject]@{ Folder = $f.FullName; Identity = ''; Rights = ''; Access = ''; Inherited = ''; Type = ''; Enabled = ''; Note = "Cannot read ACL: $($_.Exception.Message)" }; continue }

    foreach ($rule in $acl.Access) {
        $id = "$($rule.IdentityReference)"
        if ($ExplicitOnly -and $rule.IsInherited) { continue }
        if ($Exclude | Where-Object { $id -like $_ }) { continue }
        $r = Resolve-Identity $id
        [pscustomobject]@{
            Folder    = $f.FullName
            Identity  = $id
            Rights    = $rule.FileSystemRights
            Access    = $rule.AccessControlType
            Inherited = $rule.IsInherited
            Type      = $r.Type
            Enabled   = $r.Enabled
            Note      = $r.Note
        }
    }
}

$folder = Split-Path $OutputPath -Parent
if ($folder -and -not (Test-Path $folder)) { New-Item -ItemType Directory -Path $folder | Out-Null }
$rows | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
Write-Host "$(@($folders).Count) folder(s), $(@($rows).Count) permission entries. Findings: $(@($rows | Where-Object Note).Count). Saved to $OutputPath"
