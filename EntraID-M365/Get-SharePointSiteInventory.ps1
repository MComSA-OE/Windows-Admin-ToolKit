#Requires -Modules PnP.PowerShell
<#
.SYNOPSIS
    Inventory of every file and folder in a SharePoint site and its subsites (for migrations, audits and cleanups).

.DESCRIPTION
    Walks the site and all subsites, every visible document library with content, and writes one
    row per item: site, library, path, type, size, created/modified by and when.
    System libraries can be excluded. Large libraries are read in pages.

    PnP.PowerShell 2.x requires your own Entra ID app registration: pass its id with -ClientId
    (see https://pnp.github.io/powershell/articles/registerapplication.html).

.PARAMETER SiteUrl
    Site collection URL, e.g. https://contoso.sharepoint.com/sites/Finance

.PARAMETER ClientId
    Application (client) id of your PnP app registration.

.PARAMETER Path
    Output CSV. Default: .\reports\site-inventory-<date>.csv

.PARAMETER ExcludeLibrary
    Library titles to skip.

.EXAMPLE
    .\Get-SharePointSiteInventory.ps1 -SiteUrl https://contoso.sharepoint.com/sites/Finance -ClientId 00000000-0000-0000-0000-000000000000
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^https://')]
    [string]$SiteUrl,

    [Parameter(Mandatory)]
    [string]$ClientId,

    [string]$Path = (".\reports\site-inventory-{0:yyyyMMdd}.csv" -f (Get-Date)),

    [string[]]$ExcludeLibrary = @('Form Templates', 'Preservation Hold Library', 'Site Assets', 'Style Library'),

    [int]$PageSize = 2000
)

Connect-PnPOnline -Url $SiteUrl -ClientId $ClientId -Interactive

$folder = Split-Path $Path -Parent
if ($folder -and -not (Test-Path $folder)) { New-Item -ItemType Directory -Path $folder | Out-Null }
if (Test-Path $Path) { Remove-Item $Path }

$webs = @(Get-PnPSubWeb -Recurse -IncludeRootWeb)
$total = 0
foreach ($web in $webs) {
    Write-Host "Site: $($web.Url)" -ForegroundColor Yellow
    $lists = Get-PnPList -Web $web | Where-Object {
        $_.BaseType -eq 'DocumentLibrary' -and -not $_.Hidden -and $_.ItemCount -gt 0 -and $_.Title -notin $ExcludeLibrary
    }
    foreach ($list in $lists) {
        Write-Host "  $($list.Title) ($($list.ItemCount) items)"
        $items = Get-PnPListItem -List $list -Web $web -PageSize $PageSize -Fields FileLeafRef, FileRef, File_x0020_Size, Author, Editor, Created, Modified
        $rows = foreach ($i in $items) {
            [pscustomobject]@{
                Site       = $web.Url
                Library    = $list.Title
                Name       = $i.FieldValues.FileLeafRef
                Path       = $i.FieldValues.FileRef
                Type       = $i.FileSystemObjectType
                SizeKB     = if ($i.FieldValues.File_x0020_Size) { [math]::Round([double]$i.FieldValues.File_x0020_Size / 1KB, 1) } else { $null }
                CreatedBy  = $i.FieldValues.Author.Email
                Created    = $i.FieldValues.Created
                ModifiedBy = $i.FieldValues.Editor.Email
                Modified   = $i.FieldValues.Modified
            }
        }
        $rows | Export-Csv -Path $Path -NoTypeInformation -Encoding UTF8 -Append
        $total += @($rows).Count
    }
}
Write-Host "Inventory of $total item(s) saved to $Path" -ForegroundColor Green
