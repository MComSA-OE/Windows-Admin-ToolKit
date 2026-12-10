#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Populates a lab (or a new) domain: site and department OUs, department groups, users and managers.

.DESCRIPTION
    Builds this structure from a users CSV:

        <Root OU>
          +- <Site>                 e.g. Tel-Aviv, New-York
               +- <Department>      e.g. Sales, Finance, Help-Desk
          +- Groups                 <Department>-Members, <Department>-Managers (global security)

    Each user gets a unique sAMAccountName (first.last, with a number if taken), a random temporary
    password (must change at first logon), department, title and site attributes. Users whose title
    contains "Manager" go into the Managers group, everyone into the Members group, and each user's
    manager attribute is set to the department manager at the same site.

    Users CSV columns: FirstName, LastName, Site, Department, Title
    Re-running is safe: existing OUs, groups and users are skipped.

.PARAMETER CsvPath
    Users CSV. See lab-users.sample.csv.

.PARAMETER RootOU
    Name of the top OU to create under the domain. Default: Company

.PARAMETER HandoverFile
    Optional CSV for the temporary passwords (lab use). Without it the passwords are not kept.

.EXAMPLE
    .\Initialize-LabDirectory.ps1 -CsvPath .\lab-users.sample.csv -HandoverFile .\lab-handover.csv
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path $_ -PathType Leaf })]
    [string]$CsvPath,

    [string]$RootOU = 'Company',

    [string]$HandoverFile
)

. (Join-Path $PSScriptRoot '..\Utilities\New-SecurePassword.ps1') -DefineOnly

$domain = Get-ADDomain
$rootDn = "OU=$RootOU,$($domain.DistinguishedName)"
$users = @(Import-Csv -Path $CsvPath)

function New-OUIfMissing {
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$Name, [string]$Path)
    $dn = "OU=$Name,$Path"
    try { $null = Get-ADOrganizationalUnit -Identity $dn -ErrorAction Stop }
    catch {
        if ($PSCmdlet.ShouldProcess($dn, 'Create OU')) { New-ADOrganizationalUnit -Name $Name -Path $Path -ProtectedFromAccidentalDeletion $true }
    }
    $dn
}

# --- OUs ---
$null = New-OUIfMissing $RootOU $domain.DistinguishedName
$groupsOu = New-OUIfMissing 'Groups' $rootDn
foreach ($site in $users.Site | Sort-Object -Unique) {
    $siteDn = New-OUIfMissing $site $rootDn
    foreach ($dept in ($users | Where-Object Site -eq $site).Department | Sort-Object -Unique) { $null = New-OUIfMissing $dept $siteDn }
}

# --- Groups ---
foreach ($dept in $users.Department | Sort-Object -Unique) {
    foreach ($suffix in 'Members', 'Managers') {
        $g = "$dept-$suffix"
        if (-not (Get-ADGroup -Filter "Name -eq '$g'") -and $PSCmdlet.ShouldProcess($g, 'Create group')) {
            New-ADGroup -Name $g -Path $groupsOu -GroupCategory Security -GroupScope Global -Description "$suffix of $dept (managed by Initialize-LabDirectory)"
        }
    }
}

# --- Users ---
$issued = [System.Collections.Generic.List[object]]::new()
$created = foreach ($u in $users) {
    $base = ("$($u.FirstName).$($u.LastName)" -replace '[^A-Za-z0-9.]', '').ToLower()
    if ($base.Length -gt 20) { $base = $base.Substring(0, 20) }
    $display = "$($u.FirstName) $($u.LastName)"

    $existing = Get-ADUser -Filter "DisplayName -eq '$($display -replace "'", "''")' -and Department -eq '$($u.Department)'" -Properties Title, Department, Office
    if ($existing) { $existing; continue }

    $sam = $base; $n = 1
    while (Get-ADUser -Filter "SamAccountName -eq '$sam'") { $n++; $sam = "$base$n" }
    $password = New-SecurePassword -Length 14

    if ($PSCmdlet.ShouldProcess($sam, "Create user in $($u.Site)/$($u.Department)")) {
        $new = New-ADUser -Name $display -DisplayName $display -GivenName $u.FirstName -Surname $u.LastName `
            -SamAccountName $sam -UserPrincipalName "$sam@$($domain.DNSRoot)" `
            -Department $u.Department -Title $u.Title -Office $u.Site -Company $RootOU `
            -Path "OU=$($u.Department),OU=$($u.Site),$rootDn" `
            -AccountPassword (ConvertTo-ProtectedString -Text $password) `
            -ChangePasswordAtLogon $true -Enabled $true -PassThru
        $issued.Add([pscustomobject]@{ SamAccountName = $sam; TemporaryPassword = $password })
        Get-ADUser -Identity $new -Properties Title, Department, Office
    }
}

# --- Group membership and managers ---
foreach ($dept in $users.Department | Sort-Object -Unique) {
    $deptUsers = @($created | Where-Object Department -eq $dept)
    $managers = @($deptUsers | Where-Object Title -like '*Manager*')
    if ($deptUsers -and $PSCmdlet.ShouldProcess("$dept-Members", "Add $($deptUsers.Count) user(s)")) { Add-ADGroupMember -Identity "$dept-Members" -Members $deptUsers }
    if ($managers -and $PSCmdlet.ShouldProcess("$dept-Managers", "Add $($managers.Count) manager(s)")) { Add-ADGroupMember -Identity "$dept-Managers" -Members $managers }

    foreach ($u in $deptUsers | Where-Object { $managers -notcontains $_ }) {
        $mgr = $managers | Where-Object Office -eq $u.Office | Select-Object -First 1
        if (-not $mgr) { $mgr = $managers | Select-Object -First 1 }
        if ($mgr -and $PSCmdlet.ShouldProcess($u.SamAccountName, "Set manager $($mgr.SamAccountName)")) { Set-ADUser -Identity $u -Manager $mgr }
    }
}

if ($HandoverFile -and $issued.Count) {
    $issued | Export-Csv -Path $HandoverFile -NoTypeInformation -Encoding UTF8
    Write-Warning "Temporary passwords saved to $HandoverFile (lab use only)."
}
Write-Host "Done: $(@($created).Count) user(s) in $(@($users.Department | Sort-Object -Unique).Count) department(s)." -ForegroundColor Green
