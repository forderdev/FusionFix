<#
.SYNOPSIS
    Collects everything needed to tell why Fusion did or did not patch the game.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\Diagnose-FusionFix.ps1 `
        -ProfileRoot "$env:APPDATA\r2modmanPlus-local\VotV\profiles\Default" `
        -GameDir     "D:\Steam\steamapps\common\VotV"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ProfileRoot,
    [Parameter(Mandatory = $true)][string]$GameDir
)

$ErrorActionPreference = 'Stop'

function Section { param([string]$Title) Write-Output ''; Write-Output "== $Title ==" }
function Line { param([string]$Key, $Value) Write-Output ("{0,-28}{1}" -f ($Key + ':'), $Value) }
function TailFile {
    param([string]$Path, [int]$Count = 40)
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        Get-Content -LiteralPath $Path -Tail $Count
    } else {
        Write-Output "(missing: $Path)"
    }
}

$shipping = Get-ChildItem -LiteralPath $GameDir -Recurse -Depth 6 -Filter 'VotV-Win64-Shipping.exe' -File -ErrorAction SilentlyContinue |
    Select-Object -First 1
if (-not $shipping) { throw "VotV-Win64-Shipping.exe was not found under $GameDir" }

$win64 = $shipping.Directory.FullName
$votv = Split-Path (Split-Path $win64 -Parent) -Parent
$modDir = Join-Path $ProfileRoot 'shimloader\mod'
$pakDir = Join-Path $ProfileRoot 'shimloader\pak'
$cfgDir = Join-Path $ProfileRoot 'shimloader\cfg'

Section 'Layout'
Line 'Game exe' $shipping.FullName
Line 'Win64' $win64
Line 'Profile' $ProfileRoot
Line 'shimloader/mod' "$modDir  (exists=$(Test-Path -LiteralPath $modDir))"
Line 'shimloader/pak' "$pakDir  (exists=$(Test-Path -LiteralPath $pakDir))"
Line 'shimloader/cfg' "$cfgDir  (exists=$(Test-Path -LiteralPath $cfgDir))"

Section 'Loader'
$proxy = Join-Path $win64 'dwmapi.dll'
Line 'dwmapi.dll (proxy)' "$(Test-Path -LiteralPath $proxy)   <- this is the DLL to override on Linux"
Line 'winhttp.dll' "$(Test-Path -LiteralPath (Join-Path $win64 'winhttp.dll'))   <- not used by shimloader"
Line 'UE4SS.log' "$(Test-Path -LiteralPath (Join-Path $win64 'UE4SS.log'))"

Section 'shimloader arguments actually used'
$shimLog = Join-Path $win64 'shimloader-log.txt'
if (Test-Path -LiteralPath $shimLog -PathType Leaf) {
    $text = Get-Content -Raw -LiteralPath $shimLog
    foreach ($argument in '--mod-dir', '--pak-dir', '--cfg-dir', '--overlay-dir') {
        $pattern = '"' + [regex]::Escape($argument) + '"\s*,\s*"([^"]+)"'
        $matched = [regex]::Matches($text, $pattern)
        if ($matched.Count -eq 0) {
            $pattern = [regex]::Escape($argument) + '\s+"([^"]+)"'
            $matched = [regex]::Matches($text, $pattern)
        }
        if ($matched.Count -gt 0) {
            $value = $matched[$matched.Count - 1].Groups[1].Value
            $suspicious = if ($value -match '^[,"\s]*$') { '   <<< BROKEN, this is the Fusion path-parsing bug' } else { '' }
            Line $argument "$value$suspicious"
        } else {
            Line $argument '(not present)'
        }
    }
} else {
    Write-Output "(missing: $shimLog)"
}

Section 'Installed mods'
if (Test-Path -LiteralPath $modDir) {
    Get-ChildItem -LiteralPath $modDir -Directory | ForEach-Object { Write-Output "  $($_.Name)" }
}

Section 'Installed paks'
foreach ($root in @($pakDir, (Join-Path $votv 'Content\Paks\LogicMods'))) {
    if (Test-Path -LiteralPath $root) {
        Write-Output "  [$root]"
        Get-ChildItem -LiteralPath $root -Recurse -File -Filter '*.pak' -ErrorAction SilentlyContinue |
            ForEach-Object { Write-Output ("    {0,10}  {1}" -f $_.Length, $_.FullName.Substring($root.Length + 1)) }
    }
}

Section 'Fusion'
$fusionRoots = @()
if (Test-Path -LiteralPath $modDir) {
    $fusionRoots += Get-ChildItem -LiteralPath $modDir -Recurse -Filter 'Fusion.exe' -File -ErrorAction SilentlyContinue |
        ForEach-Object { $_.Directory.FullName }
}
if ($fusionRoots.Count -eq 0) {
    Write-Output '  Fusion.exe was not found in this profile.'
} else {
    foreach ($root in $fusionRoots) {
        Line 'Fusion root' $root
        Line '  LastWrite.bin' "$(Test-Path -LiteralPath (Join-Path $root 'LastWrite.bin'))   <- present means Fusion thinks it is up to date"
        Line '  repak.exe' "$(Test-Path -LiteralPath (Join-Path $root 'repak.exe'))"
        $patch = Join-Path $pakDir ((Split-Path $root -Leaf) + '\FusionPatch_P.pak')
        Line '  FusionPatch_P.pak' "$(Test-Path -LiteralPath $patch)  $patch"
        Write-Output '  --- Fusion log.txt (tail) ---'
        TailFile (Join-Path $root 'log.txt') 40 | ForEach-Object { Write-Output "    $_" }
    }
}

Section 'FusionFix'
$fusionFixRoots = @()
if (Test-Path -LiteralPath $modDir) {
    $fusionFixRoots += Get-ChildItem -LiteralPath $modDir -Directory |
        Where-Object { $_.Name -match 'FusionFix' } | ForEach-Object { $_.FullName }
}
if ($fusionFixRoots.Count -eq 0) {
    Write-Output '  FusionFix is not installed in this profile.'
} else {
    foreach ($root in $fusionFixRoots) {
        Line 'FusionFix root' $root
        Line '  main.lua' "$(Test-Path -LiteralPath (Join-Path $root 'Scripts\main.lua'))"
        Line '  enabled.txt' "$(Test-Path -LiteralPath (Join-Path $root 'enabled.txt'))"
        Write-Output '  --- FusionFix.log (tail) ---'
        TailFile (Join-Path $root 'FusionFix.log') 40 | ForEach-Object { Write-Output "    $_" }
    }
}
