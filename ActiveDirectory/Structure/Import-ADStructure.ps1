#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Builds OUs, security/distribution groups and mail contacts from CSV files. Safe to re-run.

.DESCRIPTION
    Creates whatever is missing and skips what already exists, so the same files can be used to
    stand up a new domain, a lab, or a new branch. Any of the three files can be omitted.

      OUs CSV:       Name, Path [, Description]
      Groups CSV:    Name, Path [, Category (Security|Distribution), Scope (Global|Universal|DomainLocal), Description]
      Contacts CSV:  DisplayName, GivenName, Surname, Mail, Path

    OUs are created in file order, so parent OUs must come before their children.
    User accounts are intentionally not handled here: use New-ADUserOnboarding.ps1 from the
    powershell-ad-automation repository, which also generates secure passwords.

.EXAMPLE
    .\Import-ADStructure.ps1 -OUPath ..\..\samples\ous.sample.csv -GroupPath ..\..\samples\groups.sample.csv -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateScript({ Test-Path $_ -PathType Leaf })]
    [string]$OUPath,

    [ValidateScript({ Test-Path $_ -PathType Leaf })]
    [string]$GroupPath,

    [ValidateScript({ Test-Path $_ -PathType Leaf })]
    [string]$ContactPath
)

function Write-Result($Type, $Name, $Status) { [pscustomobject]@{ Type = $Type; Name = $Name; Status = $Status } }
function Test-Exists([string]$Dn) { try { $null = Get-ADObject -Identity $Dn -ErrorAction Stop; $true } catch { $false } }

if ($OUPath) {
    foreach ($ou in Import-Csv $OUPath) {
        $dn = "OU=$($ou.Name),$($ou.Path)"
        if (Test-Exists $dn) { Write-Result 'OU' $dn 'Exists'; continue }
        if ($PSCmdlet.ShouldProcess($dn, 'Create OU')) {
            $p = @{ Name = $ou.Name; Path = $ou.Path; ProtectedFromAccidentalDeletion = $true }
            if ($ou.Description) { $p.Description = $ou.Description }
            New-ADOrganizationalUnit @p
            Write-Result 'OU' $dn 'Created'
        }
    }
}

if ($GroupPath) {
    foreach ($g in Import-Csv $GroupPath) {
        if (Get-ADGroup -Filter "Name -eq '$($g.Name -replace "'", "''")'") { Write-Result 'Group' $g.Name 'Exists'; continue }
        if ($PSCmdlet.ShouldProcess($g.Name, 'Create group')) {
            $p = @{
                Name          = $g.Name
                Path          = $g.Path
                GroupCategory = if ($g.Category) { $g.Category } else { 'Security' }
                GroupScope    = if ($g.Scope) { $g.Scope } else { 'Global' }
            }
            if ($g.Description) { $p.Description = $g.Description }
            New-ADGroup @p
            Write-Result 'Group' $g.Name 'Created'
        }
    }
}

if ($ContactPath) {
    foreach ($c in Import-Csv $ContactPath) {
        if (Get-ADObject -Filter "objectClass -eq 'contact' -and mail -eq '$($c.Mail)'") { Write-Result 'Contact' $c.Mail 'Exists'; continue }
        if ($PSCmdlet.ShouldProcess($c.Mail, 'Create mail contact')) {
            New-ADObject -Type contact -Name $c.DisplayName -Path $c.Path -OtherAttributes @{
                displayName    = $c.DisplayName
                givenName      = $c.GivenName
                sn             = $c.Surname
                mail           = $c.Mail
                proxyAddresses = "SMTP:$($c.Mail)"
            }
            Write-Result 'Contact' $c.Mail 'Created'
        }
    }
}
