<#
.SYNOPSIS
  Takes REFramework and the Seamless Co-op mod out of Monster Hunter Wilds again, so the game folder is as before
  install-mod.ps1. Stops if the game is running.
  Moves dinput8.dll, the reframework folder and REFramework's own files (re2_framework_log*.txt, re2_fw_config.txt,
  reframework_crash*.dmp) to Documents\MHWilds-mod-removed-<date>, then checks that none is left in the game folder.
  The mod's own save backups (reframework\data\seamless_coop) are kept there too. Saves are never touched.
    powershell -NoProfile -ExecutionPolicy Bypass -File remove-mod.ps1 [-DryRun]
  -DryRun only lists what would be moved. Exit codes: 0 done (or nothing to remove), 2 stopped.
  Windows PowerShell 5.1, ASCII only.
#>
param([string]$GameDir, [string]$SteamDir, [string]$BackupRoot, [switch]$DryRun)
$ErrorActionPreference = 'Stop'
$AppId = '2246340'

function Stop-Here([string]$Why) { Write-Host "STOPPED: $Why" -ForegroundColor Red; exit 2 }
trap { Stop-Here ('Unexpected error: ' + $_.Exception.Message) }

if (Get-Process -Name MonsterHunterWilds -ErrorAction SilentlyContinue) {
    Stop-Here 'Monster Hunter Wilds is running. Quit the game, then run this again.'
}
if (-not $GameDir) {
    if (-not $SteamDir) { $SteamDir = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath }
    if (-not $SteamDir -or -not (Test-Path -LiteralPath $SteamDir)) { Stop-Here 'Steam folder not found (pass -GameDir).' }
    $vdf = Get-Content -LiteralPath (Join-Path $SteamDir 'steamapps\libraryfolders.vdf') -Raw
    foreach ($m in [regex]::Matches($vdf, '"path"\s+"([^"]+)"')) {
        $lib = $m.Groups[1].Value -replace '\\\\', '\'
        $acf = Join-Path $lib "steamapps\appmanifest_$AppId.acf"
        if ((Test-Path -LiteralPath $acf) -and ((Get-Content -LiteralPath $acf -Raw) -match '"installdir"\s+"([^"]+)"')) {
            $GameDir = Join-Path $lib ('steamapps\common\' + $Matches[1])
        }
    }
}
if (-not $GameDir -or -not (Test-Path -LiteralPath (Join-Path $GameDir 'MonsterHunterWilds.exe'))) {
    Stop-Here "Game folder not found ($GameDir). Pass -GameDir <the folder with MonsterHunterWilds.exe>."
}
Write-Host "Game folder: $GameDir"

function Get-ModItems {
    @(Get-ChildItem -LiteralPath $GameDir -Force | Where-Object {
        $_.Name -eq 'dinput8.dll' -or $_.Name -eq 'reframework' -or $_.Name -like 're2_framework_log*.txt' -or
        $_.Name -eq 're2_fw_config.txt' -or $_.Name -like 'reframework_crash*.dmp' })
}
$items = Get-ModItems
if ($items.Count -eq 0) { Write-Host 'Nothing to remove: no REFramework or mod files in the game folder.' -ForegroundColor Green; exit 0 }
$items | ForEach-Object { Write-Host "  $($_.Name)" }
if ($DryRun) { Write-Host 'Dry run: nothing moved.'; exit 0 }

if (-not $BackupRoot) { $BackupRoot = [Environment]::GetFolderPath('MyDocuments') }
$dest = Join-Path $BackupRoot ('MHWilds-mod-removed-' + (Get-Date -Format 'yyyy-MM-dd-HHmmss'))
New-Item -ItemType Directory -Force -Path $dest | Out-Null
# Copy, then delete: Move-Item cannot move a folder to another drive (the game is often on a library drive).
foreach ($i in $items) {
    Copy-Item -LiteralPath $i.FullName -Destination $dest -Recurse -Force
    Remove-Item -LiteralPath $i.FullName -Recurse -Force
}
$left = Get-ModItems
if ($left.Count -gt 0) { Stop-Here ('Still in the game folder: ' + (($left | ForEach-Object { $_.Name }) -join ', ')) }
Write-Host "Removed. The game folder is as before; the removed files are in $dest" -ForegroundColor Green
exit 0
