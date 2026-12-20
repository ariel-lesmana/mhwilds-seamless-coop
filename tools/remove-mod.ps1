<#
.SYNOPSIS
  Takes REFramework and the Seamless Co-op mod out of Monster Hunter Wilds again. Stops if the game is running.
  Moves to Documents\MHWilds-mod-removed-<date>: dinput8.dll, the reframework folder (with the mod's own save backups
  in reframework\data\seamless_coop) and everything REFramework writes next to the game: _storage_\ (its copies of the
  game's DLLs), re2_framework_log*.txt, re2_fw_config.txt, ref_ui.ini, ref_dropdown_status.ini,
  reframework_accessed_files.txt, reframework_loose_files.txt, reframework_faulty_files.txt, reframework_crash*.dmp.
  Then compares the game folder's top level with game-folder-before.txt, the list install-mod.ps1 saved in the newest
  Documents\MHWilds-save-<date>, and names anything that differs. It moves nothing it does not know: what it names
  stays where it is. What it moved that was there before the install (REFramework's files, other mods' settings left
  in reframework\data) it names with where it is now, and says how to put other mods back. Saves are never touched.
    powershell -NoProfile -ExecutionPolicy Bypass -File remove-mod.ps1 [-DryRun]
  -DryRun only lists what would be moved. Exit codes: 0 done and the game folder matches the list (or no list was
  found), 2 stopped, 3 done but the game folder differs from the list (the differences are named).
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

# REFramework's file names: src/REFramework.cpp, src/mods/LooseFileLoader.cpp, src/mods/FaultyFileDetector.cpp,
# src/ExceptionHandler.cpp at the pinned commit (see install-mod.ps1).
function Get-ModItems {
    @(Get-ChildItem -LiteralPath $GameDir -Force | Where-Object {
        $_.Name -in @('dinput8.dll', 'reframework', '_storage_', 're2_fw_config.txt', 'ref_ui.ini', 'ref_dropdown_status.ini') -or
        $_.Name -like 're2_framework_log*.txt' -or $_.Name -like 'reframework_*_files.txt' -or $_.Name -like 'reframework_crash*.dmp' })
}
# Same as in install-mod.ps1: change both together.
function Get-TopLevel([string]$Dir) {
    $n = @(Get-ChildItem -LiteralPath $Dir -Force | ForEach-Object { $_.Name })
    if (Test-Path -LiteralPath (Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'REFramework\MonsterHunterWilds')) {
        $n += '%APPDATA%\REFramework\MonsterHunterWilds'
    }
    $n | Sort-Object
}

if (-not $BackupRoot) { $BackupRoot = [Environment]::GetFolderPath('MyDocuments') }
$items = Get-ModItems
$moved = @()
$dest = $null
if ($items.Count -eq 0) { Write-Host 'No REFramework or mod files in the game folder.' -ForegroundColor Green }
else {
    $items | ForEach-Object { Write-Host "  $($_.Name)" }
    if ($DryRun) { Write-Host 'Dry run: nothing moved.'; exit 0 }
    $dest = Join-Path $BackupRoot ('MHWilds-mod-removed-' + (Get-Date -Format 'yyyy-MM-dd-HHmmss'))
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    # Copy, then delete: Move-Item cannot move a folder to another drive (the game is often on a library drive).
    foreach ($i in $items) {
        Copy-Item -LiteralPath $i.FullName -Destination $dest -Recurse -Force
        Remove-Item -LiteralPath $i.FullName -Recurse -Force
    }
    $left = Get-ModItems
    if ($left.Count -gt 0) { Stop-Here ('Still in the game folder: ' + (($left | ForEach-Object { $_.Name }) -join ', ')) }
    Write-Host "Removed $($items.Count) items; they are in $dest" -ForegroundColor Green
    $moved = @($items | ForEach-Object { $_.Name })
}
if ($DryRun) { exit 0 }

$list = Get-ChildItem -LiteralPath $BackupRoot -Directory -Filter 'MHWilds-save-*' -ErrorAction SilentlyContinue |
    Sort-Object Name | ForEach-Object { Join-Path $_.FullName 'game-folder-before.txt' } |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -Last 1
$before = @()
if ($list) { $before = @(Get-Content -LiteralPath $list -Encoding UTF8 | Where-Object { $_ }) }
# There before the install and moved now: REFramework's files from an earlier setup, other mods' settings.
$had = @($before | Where-Object { $moved -contains $_ })
if ($had.Count) { Write-Host "There before the install, moved too: $($had -join ', '). They are in $dest" -ForegroundColor Yellow }
if ($had -contains 'reframework' -or @(Get-ChildItem -LiteralPath $GameDir -Filter 'vortex.deployment*.json' -Force).Count) {
    Write-Host 'Mods you had before: put them back with their manager (Vortex: Deploy; Fluffy Mod Manager: install them again).' -ForegroundColor Yellow
    if ($had -contains 'reframework') { Write-Host "Their settings from before are in $(Join-Path $dest 'reframework\data')" -ForegroundColor Yellow }
}
if (-not $list) {
    Write-Host 'No game-folder-before.txt from install-mod.ps1 found, so the rest of the game folder was not compared.' -ForegroundColor Yellow
    exit 0
}
$now = @(Get-TopLevel $GameDir)
$extra = @($now | Where-Object { $before -notcontains $_ })
$gone = @($before | Where-Object { $now -notcontains $_ -and $moved -notcontains $_ })
if ($extra.Count -eq 0 -and $gone.Count -eq 0) {
    Write-Host "The game folder's top level matches the list from before the install ($list)." -ForegroundColor Green
    exit 0
}
if ($extra.Count) { Write-Host ('Not there before the install, left in place: ' + ($extra -join ', ')) -ForegroundColor Yellow }
if ($gone.Count) { Write-Host ('There before the install, gone now: ' + ($gone -join ', ')) -ForegroundColor Yellow }
Write-Host "The game folder differs from the list from before the install ($list)." -ForegroundColor Yellow
exit 3
