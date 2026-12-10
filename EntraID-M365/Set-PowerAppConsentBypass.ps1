#Requires -Modules Microsoft.PowerApps.Administration.PowerShell
<#
.SYNOPSIS
    Lets users run approved Power Apps without the per-user API consent prompt.

.DESCRIPTION
    Wraps Set-AdminPowerAppApisToBypassConsent for one or more apps in an environment, and shows
    the app names first so you can confirm you are changing the right apps. Requires Power Platform
    admin rights. Only use for apps whose connectors and permissions have been reviewed.

.PARAMETER EnvironmentName
    Environment id, e.g. Default-<tenant id>.

.PARAMETER AppId
    One or more app ids (from the app's details page).

.EXAMPLE
    .\Set-PowerAppConsentBypass.ps1 -EnvironmentName 'Default-00000000-0000-0000-0000-000000000000' -AppId '11111111-2222-3333-4444-555555555555'
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$EnvironmentName,

    [Parameter(Mandatory)]
    [string[]]$AppId
)

Add-PowerAppsAccount

foreach ($id in $AppId) {
    $app = Get-AdminPowerApp -EnvironmentName $EnvironmentName -AppName $id -ErrorAction SilentlyContinue
    $label = if ($app) { "$($app.DisplayName) ($id)" } else { $id }
    if ($PSCmdlet.ShouldProcess($label, 'Bypass API consent')) {
        $r = Set-AdminPowerAppApisToBypassConsent -EnvironmentName $EnvironmentName -AppName $id
        [pscustomobject]@{ App = $label; Result = $r.Code }
    }
}
