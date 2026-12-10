#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Collects this device's Windows Autopilot hardware hash into a CSV, ready to import into Intune.

.DESCRIPTION
    Installs the official Get-WindowsAutopilotInfo script from the PowerShell Gallery for this session
    only (if missing) and writes the hash to the output folder - typically a USB stick, so the same
    stick can be used on a batch of new devices. Rows are appended, so one file can hold many devices.

.PARAMETER OutputFolder
    Folder for AutopilotHWID.csv. Default: the folder this script runs from.

.PARAMETER GroupTag
    Optional Autopilot group tag written into the CSV.

.EXAMPLE
    .\Export-AutopilotHardwareHash.ps1 -OutputFolder E:\HWID -GroupTag Sales
#>
[CmdletBinding()]
param(
    [string]$OutputFolder = $PSScriptRoot,
    [string]$GroupTag
)

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
if (-not (Test-Path $OutputFolder)) { New-Item -ItemType Directory -Path $OutputFolder | Out-Null }

Set-ExecutionPolicy -Scope Process -ExecutionPolicy RemoteSigned -Force
$scripts = Join-Path $env:ProgramFiles 'WindowsPowerShell\Scripts'
if (-not (Get-Command Get-WindowsAutopilotInfo -ErrorAction SilentlyContinue)) {
    Install-Script -Name Get-WindowsAutopilotInfo -Scope AllUsers -Force
}
$env:Path += ";$scripts"

$file = Join-Path $OutputFolder 'AutopilotHWID.csv'
$params = @{ OutputFile = $file; Append = $true }
if ($GroupTag) { $params.GroupTag = $GroupTag }
Get-WindowsAutopilotInfo @params
Write-Host "Hardware hash for $env:COMPUTERNAME added to $file" -ForegroundColor Green
