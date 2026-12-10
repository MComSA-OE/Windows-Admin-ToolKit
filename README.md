# Windows Admin Toolkit

![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%7C%207.x-5391FE?logo=powershell&logoColor=white)
![Active Directory](https://img.shields.io/badge/Active%20Directory-0078D4)
![Microsoft 365](https://img.shields.io/badge/Entra%20ID%20%7C%20M365-Graph-0078D4)
![Hyper-V](https://img.shields.io/badge/Hyper--V-Lab%20automation-555)
![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)

PowerShell tools for the day-to-day work of a Windows infrastructure team: Active Directory groups and
accounts, hybrid mail attributes, Entra ID / Microsoft 365, Windows Server roles (PKI, WSUS, DHCP, file
servers, iSCSI), a data-driven Hyper-V lab builder and an Azure lab deployment.

They started as scripts I wrote for real operations and training labs. This repository is the
cleaned-up version: generic, parameterised, documented, and safe to run.

> User **onboarding, offboarding and the AD security audit** live in my companion repository
> [powershell-ad-automation](https://github.com/MComSA-OE/powershell-ad-automation).

## ✨ Highlights

| Area | Script | What it does |
|---|---|---|
| 🧪 Lab | [`New-LabEnvironment.ps1`](HyperV-Lab/New-LabEnvironment.ps1) | Builds a two-site Windows Server lab (DCs, router, PKI, DHCP, file server, WSUS, clients) on Hyper-V from **one definition file**: switches + NAT, differencing disks, IPs via PowerShell Direct, forest, domain join, roles. Idempotent and resumable. |
| 👥 AD | [`Sync-ADDepartmentGroup.ps1`](ActiveDirectory/Groups/Sync-ADDepartmentGroup.ps1) | Keeps department groups (staff + managers) in sync with the org chart in AD; optional removal of leavers. |
| 🕘 AD | [`Set-ADLogonHours.ps1`](ActiveDirectory/Accounts/Set-ADLogonHours.ps1) | Logon-hour restrictions from readable days/hours, with the UTC conversion people usually get wrong. |
| 🔐 PKI | [`Install-CertificationAuthority.ps1`](WindowsServer/PKI/Install-CertificationAuthority.ps1) | Two-tier PKI: offline root CA (CDP/AIA, CRL periods, auditing) and enterprise issuing CA request. SHA-256. |
| ☁️ Entra | [`Invoke-EntraGuestBulkInvite.ps1`](EntraID-M365/Invoke-EntraGuestBulkInvite.ps1) | Bulk B2B guest invitations + group membership with Microsoft Graph. Re-runnable. |
| 📁 Files | [`Get-FolderPermissionReport.ps1`](WindowsServer/FileServer/Get-FolderPermissionReport.ps1) | NTFS access review: flags disabled users with access and orphaned SIDs. |
| 🩺 AD | [`Get-ADReplicationReport.ps1`](ActiveDirectory/Health/Get-ADReplicationReport.ps1) | DC reachability, forced sync, partner failures and the site topology in one report. |

## 📂 Contents

### Active Directory
| Script | Purpose |
|---|---|
| `Groups/Add-ADGroupMemberBulk.ps1` | Add users from a file and/or other groups (nested expanded); skips existing members |
| `Groups/Copy-ADUserGroupMembership.ps1` | "Same access as..." - copy memberships between users, with exclusions |
| `Groups/Remove-ADUserGroupMembership.ps1` | Strip memberships except the ones to keep, with a CSV backup first |
| `Groups/Export-ADGroupMember.ps1` | Members + count, recursive, filter by any attribute (e.g. location) |
| `Groups/Sync-ADDepartmentGroup.ps1` | Department staff/manager groups follow the OU structure |
| `Mail/New-ADDistributionGroup.ps1` | Mail-enabled distribution group for hybrid Exchange, with duplicate checks |
| `Mail/Set-ADMailAddress.ps1` | Primary SMTP + routing alias on users, groups or contacts; single or CSV |
| `Accounts/Unlock-ADLockedAccount.ps1` | Help-desk unlock with a picker, or unlock all |
| `Accounts/Set-ADLogonHours.ps1` | Logon hours from days/hours, UTC-correct |
| `Accounts/Send-PasswordExpiryNotification.ps1` | Daily HTML reminder before passwords expire (FGPP aware), with a test mode and a log |
| `Accounts/Move-ADDisabledObject.ps1` | Sweep disabled users/computers into the Disabled OU |
| `Accounts/Export-ADUser.ps1` | User export with selectable attributes |
| `Structure/Import-ADStructure.ps1` | OUs, groups and mail contacts from CSV; safe to re-run |
| `Health/Get-ADReplicationReport.ps1` | Replication health and topology |

### Entra ID / Microsoft 365
| Script | Purpose |
|---|---|
| `Invoke-EntraConnectSync.ps1` | Start a delta/initial sync remotely and wait until it finishes |
| `Invoke-EntraGuestBulkInvite.ps1` | B2B guests from CSV into a group |
| `New-EntraUserFromCsv.ps1` | Cloud users via Graph with unique random temporary passwords |
| `Remove-EntraGroupFromCsv.ps1` | Bulk group cleanup with confirmation |
| `Set-UserPhotoFromFolder.ps1` | New employees' photos from the badge system to M365 (Graph) |
| `Export-MailboxInventory.ps1` | Mailbox sizes/types for migration planning; optional FullAccess for the migration account |
| `Get-SharePointSiteInventory.ps1` | Every file in a site and its subsites (PnP.PowerShell) |
| `Set-PowerAppConsentBypass.ps1` | Remove the consent prompt for reviewed Power Apps |
| `Export-AutopilotHardwareHash.ps1` | Autopilot hardware hash to USB, many devices per file |

### Windows Server
| Script | Purpose |
|---|---|
| `PKI/Install-CertificationAuthority.ps1` | Offline root / enterprise issuing CA |
| `PKI/Export-MachineCertificate.ps1` | Backup of computer certificates (.cer, or .pfx with a prompted password) |
| `WSUS/Install-WsusServer.ps1` | WSUS end to end: content, proxy, languages, products, classifications, groups, IIS pool fix |
| `DHCP/Remove-DhcpBadAddressLease.ps1` | Free addresses marked BAD_ADDRESS, all scopes |
| `FileServer/Get-FolderPermissionReport.ps1` | NTFS access review |
| `Storage/Connect-IscsiTargetRemote.ps1` | Connect cluster nodes to iSCSI storage, optional MPIO |

### Labs, Azure and utilities
| Script | Purpose |
|---|---|
| `HyperV-Lab/New-LabEnvironment.ps1` + `lab.sample.psd1` | The lab builder |
| `HyperV-Lab/Initialize-LabDirectory.ps1` | Site/department OUs, groups, users and managers from a CSV |
| `Azure/New-AzLabNetwork.ps1` | Two regions, peered VNets, NSGs (RDP only from your IP), VMs with auto-shutdown, IIS via Run Command |
| `Utilities/New-SecurePassword.ps1` | Cryptographically random passwords (also used by other scripts) |
| `Utilities/Invoke-WakeOnLan.ps1` | Wake-on-LAN, pipeline friendly |

## 🛡️ Conventions

- **Dry run first:** every script that changes something supports `-WhatIf`; destructive ones ask for confirmation.
- **No secrets in code:** credentials are prompted for (`Get-Credential`, `Read-Host -AsSecureString`); generated passwords use a cryptographic RNG and are only written to disk when you ask for it.
- **Idempotent:** creation scripts skip what already exists, so they can be re-run after a failure.
- **Results as objects:** scripts return objects you can pipe to `Export-Csv`, `Format-Table` or `Where-Object`.
- **Help built in:** `Get-Help .\path\Script.ps1 -Full` shows the description, parameters and examples.

## 📋 Requirements

- Windows PowerShell 5.1 or PowerShell 7.x
- Per area: RSAT **ActiveDirectory** and **DhcpServer** modules, **Hyper-V** module, **Microsoft.Graph**,
  **ExchangeOnlineManagement**, **PnP.PowerShell**, **Az** (each script lists its own `#Requires`)

## ✅ Quality checks

```powershell
Install-Module PSScriptAnalyzer -Scope CurrentUser
.\tools\Test-Repository.ps1          # syntax, PSScriptAnalyzer, secret scan
```

## 👤 Author

**Shai Madar** · IT & DevOps Engineer
[LinkedIn](https://www.linkedin.com/in/shai-madar) · [Email](mailto:shai@mcomsa.email)
