#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Installs a two-tier PKI role: an offline standalone root CA, or an enterprise issuing (subordinate) CA.

.DESCRIPTION
    Run on the server that will hold the role:

      -Role Root     Offline standalone root CA (not domain joined). Writes CAPolicy.inf, installs
                     AD CS, configures CDP/AIA to your HTTP publication point, CRL validity, the
                     validity of certificates it issues (sub-CA certificates) and auditing.
      -Role Issuing  Enterprise subordinate CA (domain joined). Writes CAPolicy.inf, installs AD CS
                     and creates a certificate request (.req) to be signed by the root CA.

    Uses SHA256 and modern key lengths. Stops if CAPolicy.inf already exists so an existing CA
    configuration is never overwritten.

    After -Role Issuing: copy the .req to the root, issue it (certreq -submit, then certutil -resubmit
    and certreq -retrieve), copy back the .crt together with the root .crt/.crl, publish them to the
    HTTP location and run: certutil -installcert <file.crt>; Start-Service certsvc

.PARAMETER Role
    Root or Issuing.

.PARAMETER CACommonName
    Name of the CA, e.g. 'Contoso Root CA' or 'Contoso Issuing CA 1'.

.PARAMETER PublicationUrl
    HTTP base URL where CRLs and CA certificates are published, e.g. http://pki.contoso.com/pki

.PARAMETER DomainDN
    Root only: the forest root domain DN, e.g. DC=contoso,DC=com (used for AD publication paths).

.PARAMETER ValidityYears
    CA certificate validity. Default: 20 (root) / 10 (issuing).

.EXAMPLE
    .\Install-CertificationAuthority.ps1 -Role Root -CACommonName 'Contoso Root CA' -PublicationUrl http://pki.contoso.com/pki -DomainDN 'DC=contoso,DC=com'

.EXAMPLE
    .\Install-CertificationAuthority.ps1 -Role Issuing -CACommonName 'Contoso Issuing CA 1' -PublicationUrl http://pki.contoso.com/pki
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Root', 'Issuing')]
    [string]$Role,

    [Parameter(Mandatory)]
    [string]$CACommonName,

    [Parameter(Mandatory)]
    [ValidatePattern('^http://')]
    [string]$PublicationUrl,

    [string]$DomainDN,

    [int]$ValidityYears = $(if ($Role -eq 'Root') { 20 } else { 10 }),

    [string]$CpsUrl = "$PublicationUrl/cps.html"
)

$ErrorActionPreference = 'Stop'
$policyFile = Join-Path $env:SystemRoot 'CAPolicy.inf'
if (Test-Path $policyFile) { throw "$policyFile already exists. Review it and remove it manually if you really want to reinstall." }
if ($Role -eq 'Root' -and -not $DomainDN) { throw '-DomainDN is required for the root CA.' }

$renewalYears = $ValidityYears
$crlSection = if ($Role -eq 'Root') {
@"
CRLPeriod=Weeks
CRLPeriodUnits=26
CRLDeltaPeriod=Days
CRLDeltaPeriodUnits=0
"@
} else { '' }

$policy = @"
[Version]
Signature="`$Windows NT`$"
[PolicyStatementExtension]
Policies=InternalPolicy
[InternalPolicy]
OID=1.2.3.4.1455.67.89.5
Notice="Legal Policy Statement"
URL=$CpsUrl
[Certsrv_Server]
RenewalKeyLength=4096
RenewalValidityPeriod=Years
RenewalValidityPeriodUnits=$renewalYears
$crlSection
LoadDefaultTemplates=0
AlternateSignatureAlgorithm=0
"@

if (-not $PSCmdlet.ShouldProcess($env:COMPUTERNAME, "Install $Role CA '$CACommonName'")) { return }

Set-Content -Path $policyFile -Value $policy -Encoding ASCII
Install-WindowsFeature ADCS-Cert-Authority -IncludeManagementTools | Out-Null

$install = @{
    CACommonName       = $CACommonName
    KeyLength          = 4096
    HashAlgorithmName  = 'SHA256'
    CryptoProviderName = 'RSA#Microsoft Software Key Storage Provider'
    Force              = $true
}
if ($Role -eq 'Root') {
    $install.CAType = 'StandaloneRootCA'
    $install.ValidityPeriod = 'Years'
    $install.ValidityPeriodUnits = $ValidityYears
}
else {
    $install.CAType = 'EnterpriseSubordinateCA'
    $install.KeyLength = 2048
    $install.OutputCertRequestFile = Join-Path $env:SystemDrive "$($CACommonName -replace '\s', '_').req"
}
Install-AdcsCertificationAuthority @install | Out-Null

if ($Role -eq 'Issuing') {
    Write-Host "Request created: $($install.OutputCertRequestFile)" -ForegroundColor Green
    Write-Host 'Next: sign it on the root CA, then install the certificate (see the help of this script).'
    return
}

# --- Root CA: publication points ---
Get-CACrlDistributionPoint | ForEach-Object { Remove-CACrlDistributionPoint -Uri $_.Uri -Force | Out-Null }
Add-CACrlDistributionPoint -Uri "$env:SystemRoot\System32\CertSrv\CertEnroll\%3%8%9.crl" -PublishToServer -PublishDeltaToServer -Force | Out-Null
Add-CACrlDistributionPoint -Uri "$PublicationUrl/%3%8%9.crl" -AddToCertificateCdp -AddToFreshestCrl -Force | Out-Null

Get-CAAuthorityInformationAccess | Where-Object { $_.Uri -match '^(ldap|http|file)' } |
    ForEach-Object { Remove-CAAuthorityInformationAccess -Uri $_.Uri -Force | Out-Null }
Add-CAAuthorityInformationAccess -Uri "$PublicationUrl/%1_%3%4.crt" -AddToCertificateAia -Force | Out-Null

& certutil.exe -setreg CA\DSConfigDN "CN=Configuration,$DomainDN" | Out-Null
& certutil.exe -setreg CA\CRLOverlapPeriodUnits 12 | Out-Null
& certutil.exe -setreg CA\CRLOverlapPeriod 'Hours' | Out-Null
& certutil.exe -setreg CA\ValidityPeriodUnits 10 | Out-Null       # sub-CA certificates issued by this root
& certutil.exe -setreg CA\ValidityPeriod 'Years' | Out-Null
& certutil.exe -setreg CA\AuditFilter 127 | Out-Null
& auditpol.exe /set /subcategory:'{0CCE9221-69AE-11D9-BED3-505054503030}' /success:enable /failure:enable | Out-Null  # Certification Services (language independent)

Restart-Service certsvc
Start-Sleep -Seconds 5
& certutil.exe -crl | Out-Null

Write-Host "Root CA '$CACommonName' is ready." -ForegroundColor Green
Write-Host "Publish these files to $PublicationUrl :"
Get-ChildItem "$env:SystemRoot\System32\CertSrv\CertEnroll" | Select-Object Name, LastWriteTime | Format-Table -AutoSize
Get-CACrlDistributionPoint | Format-List
Get-CAAuthorityInformationAccess | Format-List
