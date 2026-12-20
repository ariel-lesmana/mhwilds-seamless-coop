<#
.SYNOPSIS
  Installs REFramework and the Seamless Co-op zip into Monster Hunter Wilds.
  1. Stops if the game is running, or if other mods are in the game folder: Fluffy Mod Manager's or Vortex's (it says
     to take them out in their manager first, which keeps them), or other mods' scripts or plugins in reframework\.
  2. Copies the save folder (Steam\userdata\<account>\2246340\remote) to Documents\MHWilds-save-<date> and checks the
     copy file by file. Any difference: stops, nothing installed. Saves the game folder's top-level names there as
     game-folder-before.txt, which remove-mod.ps1 compares the folder with.
  3. Downloads REFramework.zip (pinned nightly, SHA-256 checked) and puts only its dinput8.dll in the game folder, as
     its release notes say for non-VR players. Then extracts the reframework\ part of the mod zip into the game folder.
  Run it from the folder that holds this script and seamless-coop-<version>.zip:
    powershell -NoProfile -ExecutionPolicy Bypass -File install-mod.ps1 [-DryRun]
  -DryRun does steps 1 and 2 and every check of step 3, but changes nothing in the game folder.
  Take it out again with remove-mod.ps1. Exit codes: 0 done, 2 stopped.
  Windows PowerShell 5.1, ASCII only.
#>
param([string]$GameDir, [string]$SteamDir, [string]$BackupRoot, [string]$ModZip, [switch]$DryRun)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# REFramework as praydog releases it. Game Ver.1.43 crashed at start on nightlies 01466 to 01472
# (praydog/REFramework#1916, fixed in 01473). Bump both lines together with REF_COMMIT in src/plugin/cmake/RefDeps.cmake.
$RefUrl = 'https://github.com/praydog/REFramework-nightly/releases/download/nightly-01476-726412df44fc5a24b30f6cc7b05512db272babef/REFramework.zip'
$RefSha = '81F9555463B3337F20A812EDC5240D99F52CB0993852796973CD41906F648391'
$AppId = '2246340'
$script:tmp = $null
$script:installing = $false

function Stop-Here([string]$Why) {
    if ($script:tmp) { Remove-Item -LiteralPath $script:tmp -Recurse -Force -ErrorAction SilentlyContinue }
    Write-Host "STOPPED: $Why" -ForegroundColor Red
    if ($script:installing) { Write-Host 'The install did not finish: run remove-mod.ps1 before playing.' -ForegroundColor Red }
    else { Write-Host 'Nothing in the game folder was changed.' }
    exit 2
}
trap { Stop-Here ('Unexpected error: ' + $_.Exception.Message) }

# The game folder's top-level names, plus REFramework's AppData folder (it writes there when the game folder is not
# writable). remove-mod.ps1 has the same function: change both together.
function Get-TopLevel([string]$Dir) {
    $n = @(Get-ChildItem -LiteralPath $Dir -Force | ForEach-Object { $_.Name })
    if (Test-Path -LiteralPath (Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'REFramework\MonsterHunterWilds')) {
        $n += '%APPDATA%\REFramework\MonsterHunterWilds'
    }
    $n | Sort-Object
}

function Get-Sha([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $f = [IO.File]::OpenRead($Path)
    try { return ([BitConverter]::ToString($sha.ComputeHash($f)) -replace '-', '') } finally { $f.Dispose(); $sha.Dispose() }
}

if (Get-Process -Name MonsterHunterWilds -ErrorAction SilentlyContinue) {
    Stop-Here 'Monster Hunter Wilds is running. Quit the game, then run this again.'
}

if (-not $SteamDir) { $SteamDir = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath }
if (-not $SteamDir -or -not (Test-Path -LiteralPath $SteamDir)) { Stop-Here 'Steam folder not found (pass -SteamDir).' }
$SteamDir = (Resolve-Path -LiteralPath $SteamDir).Path
if (-not $GameDir) {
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
if (-not $ModZip) {
    $ModZip = Get-ChildItem -LiteralPath $PSScriptRoot -Filter 'seamless-coop-*.zip' | Sort-Object Name |
        Select-Object -Last 1 -ExpandProperty FullName
}
if (-not $ModZip -or -not (Test-Path -LiteralPath $ModZip)) { Stop-Here 'seamless-coop-<version>.zip not found next to this script.' }
Write-Host "Mod zip: $ModZip"
Add-Type -AssemblyName System.IO.Compression.FileSystem

# Other mods. Fluffy Mod Manager marks a game folder it has mods in (ModdedByFluffyModManager.txt) and puts their files
# straight into reframework\, natives\ and the game's pak files; Vortex lists what it put there (vortex.deployment*.json).
# They come out through their manager, which keeps them for later: remove-mod.ps1 would only move them away, and
# Fluffy's own files (Modmanager.exe) can be Vortex's, so Fluffy goes first.
$steps = @()
if (Test-Path -LiteralPath (Join-Path $GameDir 'ModdedByFluffyModManager.txt')) {
    $steps += 'Fluffy Mod Manager: uninstall all your mods (they stay in Fluffy). If ModdedByFluffyModManager.txt is ' +
        'still in the game folder after that, delete it.'
}
foreach ($f in @(Get-ChildItem -LiteralPath $GameDir -Filter 'vortex.deployment*.json' -Force)) {
    $listed = 1
    try { $listed = @((Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json).files).Count } catch { }
    if ($listed -gt 0) { $steps += "Vortex, Mods: press Purge (your mods stay in Vortex; it lists them in $($f.Name))."; break }
}
if ($steps.Count) {
    $n = 0
    Stop-Here ('Other mods are in the game folder. ' + (($steps | ForEach-Object { $n++; "$n. $_" }) -join ' ') +
        ' Then run this again. After playing with this mod: remove-mod.ps1, then Deploy in Vortex if you use it, then ' +
        'install your mods again in Fluffy Mod Manager if you use it.')
}
if (Test-Path -LiteralPath (Join-Path $GameDir 'dinput8.dll')) {
    Stop-Here 'dinput8.dll is already in the game folder (REFramework or another mod). Run remove-mod.ps1 first.'
}
# Scripts and plugins of other mods left in reframework\ would run together with this one. Settings they left in
# reframework\data do not run: remove-mod.ps1 moves them with the folder and says where they are.
$z = [IO.Compression.ZipFile]::OpenRead($ModZip)
try { $ours = @($z.Entries | ForEach-Object { $_.FullName -replace '/', '\' }) } finally { $z.Dispose() }
$root = (Get-Item -LiteralPath $GameDir).FullName.TrimEnd('\')
$others = @(foreach ($sub in 'reframework\autorun', 'reframework\plugins') {
    $d = Join-Path $root $sub
    if (Test-Path -LiteralPath $d) {
        Get-ChildItem -LiteralPath $d -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($root.Length + 1) } |
            Where-Object { $ours -notcontains $_ }
    }
})
if ($others.Count) {
    Stop-Here ("Other mods' files are in reframework\ ($(@($others | Select-Object -First 3) -join ', ')" +
        $(if ($others.Count -gt 3) { ", $($others.Count - 3) more" } else { '' }) + '). Uninstall them in the mod ' +
        'manager that put them there, then run this again. Put there by hand? remove-mod.ps1 moves them to ' +
        'Documents\MHWilds-mod-removed-<date>.')
}

# 2. Save copy, checked file by file
$saves = @(Get-ChildItem -LiteralPath (Join-Path $SteamDir 'userdata') -Directory -ErrorAction SilentlyContinue |
    ForEach-Object { Join-Path $_.FullName "$AppId\remote" } | Where-Object { Test-Path -LiteralPath $_ })
if ($saves.Count -eq 0) { Stop-Here 'No Monster Hunter Wilds save folder found under Steam\userdata.' }
if (-not $BackupRoot) { $BackupRoot = [Environment]::GetFolderPath('MyDocuments') }
$dest = Join-Path $BackupRoot ('MHWilds-save-' + (Get-Date -Format 'yyyy-MM-dd-HHmmss'))
foreach ($src in $saves) {
    $files = @(Get-ChildItem -LiteralPath $src -Recurse -File -Name)
    if ($files.Count -eq 0) { Stop-Here "The save folder is empty: $src" }
    $to = Join-Path $dest (Split-Path (Split-Path (Split-Path $src -Parent) -Parent) -Leaf)
    New-Item -ItemType Directory -Force -Path $to | Out-Null
    Copy-Item -Path (Join-Path $src '*') -Destination $to -Recurse -Force
    foreach ($rel in $files) {
        $copy = Join-Path $to $rel
        if (-not (Test-Path -LiteralPath $copy) -or (Get-Sha $copy) -ne (Get-Sha (Join-Path $src $rel))) {
            Stop-Here "The save copy does not match the save: $rel. Nothing installed."
        }
    }
    Write-Host "Saves copied and checked: $($files.Count) files in $to" -ForegroundColor Green
}
Set-Content -LiteralPath (Join-Path $dest 'game-folder-before.txt') -Encoding UTF8 -Value @(Get-TopLevel $GameDir)
Write-Host "Game folder's top level listed in $(Join-Path $dest 'game-folder-before.txt')"

# 3. REFramework: download, check, take dinput8.dll only. Mod zip: only reframework\ files go into the game folder.
$script:tmp = Join-Path $env:TEMP ('seamless-coop-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $script:tmp | Out-Null
$refZip = Join-Path $script:tmp 'REFramework.zip'
$dll = Join-Path $script:tmp 'dinput8.dll'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Invoke-WebRequest -Uri $RefUrl -OutFile $refZip -UseBasicParsing
if ((Get-Sha $refZip) -ne $RefSha) { Stop-Here 'The REFramework download does not match its SHA-256.' }
$z = [IO.Compression.ZipFile]::OpenRead($refZip)
try {
    $e = $z.Entries | Where-Object { $_.FullName -eq 'dinput8.dll' } | Select-Object -First 1
    if ($e) { [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dll) }
} finally { $z.Dispose() }
if (-not (Test-Path -LiteralPath $dll)) { Stop-Here 'dinput8.dll is missing from REFramework.zip.' }
Write-Host 'REFramework nightly-01476 downloaded, SHA-256 matches.'
$z = [IO.Compression.ZipFile]::OpenRead($ModZip)
try {
    $modFiles = @($z.Entries | Where-Object { $_.FullName -like 'reframework/*' -and $_.Name })
    $bad = @($z.Entries | Where-Object { $_.FullName -match '\.\.|^/|:' })
} finally { $z.Dispose() }
if ($bad.Count -gt 0) { Stop-Here "The mod zip has an odd path: $($bad[0].FullName)" }
if ($modFiles.Count -eq 0) { Stop-Here 'The mod zip has no reframework\ files.' }

if ($DryRun) {
    Remove-Item -LiteralPath $script:tmp -Recurse -Force
    Write-Host "Dry run: all checks passed ($($modFiles.Count) mod files). The game folder was not changed." -ForegroundColor Green
    exit 0
}

$script:installing = $true
$z = [IO.Compression.ZipFile]::OpenRead($ModZip)
try {
    foreach ($e in $z.Entries) {
        if (-not ($e.FullName -like 'reframework/*' -and $e.Name)) { continue }
        $out = Join-Path $GameDir ($e.FullName -replace '/', '\')
        New-Item -ItemType Directory -Force -Path (Split-Path $out -Parent) | Out-Null
        [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $out, $true)
    }
} finally { $z.Dispose() }
Copy-Item -LiteralPath $dll -Destination (Join-Path $GameDir 'dinput8.dll')
Remove-Item -LiteralPath $script:tmp -Recurse -Force
Write-Host "Installed REFramework (dinput8.dll) and $($modFiles.Count) mod files into $GameDir" -ForegroundColor Green
Write-Host 'Before normal online play: quit the game and run remove-mod.ps1.'
exit 0
