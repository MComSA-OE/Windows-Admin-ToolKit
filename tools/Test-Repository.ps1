<#
.SYNOPSIS
    Quality gate for this repository: syntax check, PSScriptAnalyzer and a scan for secrets.

.DESCRIPTION
    1. Parses every .ps1/.psm1/.psd1 with the PowerShell parser and reports syntax errors.
    2. Runs PSScriptAnalyzer (if installed) and reports Error and Warning findings.
    3. Looks for things that must never be published: plain-text passwords, keys, real e-mail domains.
    Exit code 1 if anything blocking is found - suitable for a pre-commit hook or GitHub Actions.

.PARAMETER Path
    Repository root. Default: the parent of this script's folder.

.PARAMETER BlockedPattern
    Extra regex patterns that must not appear (e.g. your employer's domain).

.EXAMPLE
    .\tools\Test-Repository.ps1 -BlockedPattern 'oldcompany\.com'
#>
[CmdletBinding()]
param(
    [string]$Path = (Split-Path $PSScriptRoot -Parent),
    [string[]]$BlockedPattern = @()
)

$files = Get-ChildItem -Path $Path -Recurse -File -Include *.ps1, *.psm1, *.psd1, *.csv, *.md, *.txt |
    Where-Object { $_.FullName -notmatch '[\\/](_archive_original|\.git|reports|logs|backups)[\\/]' }
$problems = 0

Write-Host "Syntax check ($(@($files | Where-Object Extension -match 'ps').Count) PowerShell files)" -ForegroundColor Cyan
foreach ($f in $files | Where-Object Extension -match '^\.ps') {
    $tokens = $null; $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
    foreach ($e in $errors) {
        $problems++
        Write-Host ("  ERROR {0}:{1} {2}" -f $f.FullName.Substring($Path.Length + 1), $e.Extent.StartLineNumber, $e.Message) -ForegroundColor Red
    }
}

if (Get-Module -ListAvailable PSScriptAnalyzer) {
    Write-Host 'PSScriptAnalyzer' -ForegroundColor Cyan
    $exclude = @('PSAvoidUsingWriteHost', 'PSUseShouldProcessForStateChangingFunctions', 'PSUseSingularNouns')
    $findings = Invoke-ScriptAnalyzer -Path $Path -Recurse -Severity Error, Warning -ExcludeRule $exclude |
        Where-Object { $_.ScriptPath -notmatch '_archive_original' }
    foreach ($x in $findings) {
        if ($x.Severity -eq 'Error') { $problems++ }
        Write-Host ("  {0} {1}:{2} {3} - {4}" -f $x.Severity.ToString().ToUpper(), $x.ScriptName, $x.Line, $x.RuleName, $x.Message) -ForegroundColor $(if ($x.Severity -eq 'Error') { 'Red' } else { 'Yellow' })
    }
}
else {
    Write-Host 'PSScriptAnalyzer not installed (Install-Module PSScriptAnalyzer -Scope CurrentUser) - skipped.' -ForegroundColor Yellow
}

Write-Host 'Secret scan' -ForegroundColor Cyan
$patterns = @(
    'ConvertTo-SecureString\s+[''"][^''"]+[''"]\s+-AsPlainText'   # literal password turned into a SecureString
    '(?i)password\s*=\s*[''"][^''"$]{4,}[''"]'                     # password = "literal"
    'AKIA[0-9A-Z]{16}'                                              # AWS access key
    '(?i)client_?secret\s*[=:]\s*[''"][^''"]{8,}'                  # app secrets
    '-----BEGIN (RSA |EC )?PRIVATE KEY-----'
) + $BlockedPattern
foreach ($f in $files | Where-Object FullName -ne $PSCommandPath) {   # the patterns themselves live in this file
    $text = Get-Content -Path $f.FullName -Raw
    foreach ($p in $patterns) {
        foreach ($m in [regex]::Matches($text, $p)) {
            $problems++
            $line = ($text.Substring(0, $m.Index) -split "`n").Count
            Write-Host ("  FOUND {0}:{1} matches '{2}'" -f $f.FullName.Substring($Path.Length + 1), $line, $p) -ForegroundColor Red
        }
    }
}

if ($problems) { Write-Host "`n$problems blocking problem(s)." -ForegroundColor Red; exit 1 }
Write-Host "`nAll checks passed." -ForegroundColor Green
