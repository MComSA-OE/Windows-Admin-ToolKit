<#
.SYNOPSIS
    Generates strong random passwords with a cryptographic random number generator.

.DESCRIPTION
    Every password contains at least one lowercase letter, uppercase letter, digit and symbol.
    Ambiguous characters (0/O, 1/l/I) are left out so passwords can be read over the phone.
    Uses RandomNumberGenerator, not Get-Random (which is not meant for secrets).

    Can be run as a script (prints the password and copies it to the clipboard) or dot-sourced
    with -DefineOnly so other scripts can call the New-SecurePassword function.

.PARAMETER Length
    Password length, 8-128. Default: 16.

.PARAMETER Count
    How many passwords to generate. Default: 1.

.PARAMETER NoClipboard
    Do not copy the (first) password to the clipboard.

.EXAMPLE
    .\New-SecurePassword.ps1 -Length 20

.EXAMPLE
    . .\New-SecurePassword.ps1 -DefineOnly
    $pwd = New-SecurePassword -Length 14
#>
[CmdletBinding()]
param(
    [ValidateRange(8, 128)]
    [int]$Length = 16,

    [ValidateRange(1, 1000)]
    [int]$Count = 1,

    [switch]$NoClipboard,

    [switch]$DefineOnly
)

function New-SecurePassword {
    [CmdletBinding()]
    [OutputType([string])]
    param([ValidateRange(8, 128)][int]$Length = 16)

    $sets = @('abcdefghijkmnopqrstuvwxyz', 'ABCDEFGHJKLMNPQRSTUVWXYZ', '23456789', '!@#$%&*?-_=+')
    $all = -join $sets
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $next = {
            param([int]$Max)
            # Rejection sampling: no modulo bias
            $buf = New-Object byte[] 4
            $limit = [uint32]::MaxValue - ([uint32]::MaxValue % [uint32]$Max)
            do { $rng.GetBytes($buf); $v = [BitConverter]::ToUInt32($buf, 0) } while ($v -ge $limit)
            [int]($v % [uint32]$Max)
        }
        $chars = New-Object System.Collections.Generic.List[char]
        foreach ($s in $sets) { $chars.Add($s[(& $next $s.Length)]) }                 # one from each set
        while ($chars.Count -lt $Length) { $chars.Add($all[(& $next $all.Length)]) }
        for ($i = $chars.Count - 1; $i -gt 0; $i--) {                                    # Fisher-Yates shuffle
            $j = & $next ($i + 1)
            $tmp = $chars[$i]; $chars[$i] = $chars[$j]; $chars[$j] = $tmp
        }
        -join $chars
    }
    finally { $rng.Dispose() }
}

function ConvertTo-ProtectedString {
    # Builds a SecureString character by character (for generated secrets that must also be shown once)
    [CmdletBinding()]
    [OutputType([securestring])]
    param([Parameter(Mandatory)][string]$Text)
    $s = New-Object System.Security.SecureString
    foreach ($c in $Text.ToCharArray()) { $s.AppendChar($c) }
    $s.MakeReadOnly()
    $s
}

if ($DefineOnly) { return }

$passwords = 1..$Count | ForEach-Object { New-SecurePassword -Length $Length }
if (-not $NoClipboard -and (Get-Command Set-Clipboard -ErrorAction SilentlyContinue)) {
    $passwords | Select-Object -First 1 | Set-Clipboard
    Write-Host 'First password copied to the clipboard.' -ForegroundColor Green
}
$passwords
