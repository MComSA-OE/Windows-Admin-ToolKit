<#
.SYNOPSIS
    Starts an Entra Connect (Azure AD Connect) sync cycle on the sync server and waits for it to finish.

.DESCRIPTION
    Runs Start-ADSyncSyncCycle remotely, then polls Get-ADSyncScheduler until the cycle is no longer
    in progress, so you know when on-prem changes have reached Entra ID. If a cycle is already
    running, it waits for that one instead of failing.

.PARAMETER ComputerName
    The server running Entra Connect.

.PARAMETER PolicyType
    Delta (default, changes only) or Initial (full sync - slow, use after config changes).

.PARAMETER Credential
    Optional credential for the remote session.

.PARAMETER TimeoutMinutes
    How long to wait for the cycle to finish. Default: 15.

.EXAMPLE
    .\Invoke-EntraConnectSync.ps1 -ComputerName SYNC01
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$ComputerName,

    [ValidateSet('Delta', 'Initial')]
    [string]$PolicyType = 'Delta',

    [pscredential]$Credential,

    [int]$TimeoutMinutes = 15
)

$session = @{ ComputerName = $ComputerName }
if ($Credential) { $session.Credential = $Credential }

if (-not $PSCmdlet.ShouldProcess($ComputerName, "Start $PolicyType sync cycle")) { return }

$start = Invoke-Command @session -ScriptBlock {
    param($Type)
    if ((Get-ADSyncScheduler).SyncCycleInProgress) { return 'AlreadyRunning' }
    (Start-ADSyncSyncCycle -PolicyType $Type).Result
} -ArgumentList $PolicyType
Write-Host "Sync cycle: $start"

$deadline = (Get-Date).AddMinutes($TimeoutMinutes)
do {
    Start-Sleep -Seconds 10
    $running = Invoke-Command @session -ScriptBlock { (Get-ADSyncScheduler).SyncCycleInProgress }
    Write-Host '.' -NoNewline
} while ($running -and (Get-Date) -lt $deadline)
Write-Host ''

if ($running) { Write-Warning "Still running after $TimeoutMinutes minutes." }
else {
    $last = Invoke-Command @session -ScriptBlock { Get-ADSyncRunProfileResult -NumberRequested 5 -ErrorAction SilentlyContinue |
            Select-Object ConnectorName, RunProfileName, Result, StartDate, EndDate }
    Write-Host 'Sync finished. Last run profiles:' -ForegroundColor Green
    $last | Format-Table ConnectorName, RunProfileName, Result, EndDate -AutoSize
}
