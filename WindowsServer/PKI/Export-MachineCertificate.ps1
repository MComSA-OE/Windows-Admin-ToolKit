<#
.SYNOPSIS
    Exports certificates from the computer store - public .cer files, or .pfx with the private key.

.DESCRIPTION
    Useful before rebuilding a server or moving a service to new hardware. Without -IncludePrivateKey
    only the public certificates are exported (safe to share). With -IncludePrivateKey you are
    prompted for a password that protects each .pfx; certificates whose key is not exportable are
    reported and skipped. Expired certificates are skipped unless -IncludeExpired.

.PARAMETER Path
    Output folder. Default: .\certificates

.PARAMETER Store
    Store to export. Default: Cert:\LocalMachine\My

.PARAMETER IncludePrivateKey
    Export .pfx files with the private key (prompts for a password).

.PARAMETER Thumbprint
    Export only these certificates.

.EXAMPLE
    .\Export-MachineCertificate.ps1 -Path D:\backup\certs

.EXAMPLE
    .\Export-MachineCertificate.ps1 -IncludePrivateKey -Thumbprint 1A2B3C...
#>
[CmdletBinding()]
param(
    [string]$Path = '.\certificates',
    [string]$Store = 'Cert:\LocalMachine\My',
    [switch]$IncludePrivateKey,
    [switch]$IncludeExpired,
    [string[]]$Thumbprint
)

if (-not (Test-Path $Path)) { New-Item -ItemType Directory -Path $Path | Out-Null }

$certs = Get-ChildItem -Path $Store | Where-Object { $IncludeExpired -or $_.NotAfter -gt (Get-Date) }
if ($Thumbprint) { $certs = $certs | Where-Object { $Thumbprint -contains $_.Thumbprint } }

$password = $null
if ($IncludePrivateKey) {
    $password = Read-Host -AsSecureString 'Password to protect the .pfx files'
    if ($password.Length -lt 8) { throw 'Use a password of at least 8 characters.' }
}

foreach ($c in $certs) {
    $name = ($c.GetNameInfo('SimpleName', $false) -replace '[^\w.-]', '_') + "_$($c.Thumbprint.Substring(0, 8))"
    $status = 'Exported'
    try {
        if ($IncludePrivateKey) {
            if (-not $c.HasPrivateKey) { $status = 'NoPrivateKey' }
            else { $null = Export-PfxCertificate -Cert $c -FilePath (Join-Path $Path "$name.pfx") -Password $password -ErrorAction Stop }
        }
        else {
            $null = Export-Certificate -Cert $c -FilePath (Join-Path $Path "$name.cer") -Type CERT -ErrorAction Stop
        }
    }
    catch { $status = "Failed: $($_.Exception.Message)" }
    [pscustomobject]@{ Subject = $c.Subject; Expires = $c.NotAfter; Thumbprint = $c.Thumbprint; Status = $status }
}
