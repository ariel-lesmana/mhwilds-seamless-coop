<#
.SYNOPSIS
  Packages the mod for release: <OutDir>\seamless-coop-<version>.zip with the layout
    reframework\autorun\seamless_coop.lua
    reframework\autorun\seamless_coop\**
    reframework\autorun\seamless_coop_probe.lua   (research probe, off until switched on in the panel)
    reframework\plugins\seamless_net.dll
    README.txt, LICENSE.txt
  (tools/install-mod.ps1 installs it with REFramework; extracting it into the game folder by hand also works).
.PARAMETER BuildDir  CMake build folder with seamless_net.dll (default build\release).
.PARAMETER OutDir    Output folder (default dist in the repo).
.PARAMETER StageOnly Only create the staging folder (returned path) without zipping. Used by the tester kit builder.
#>
param([string]$BuildDir, [string]$OutDir, [switch]$StageOnly)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
if (-not $BuildDir) { $BuildDir = Join-Path $repo 'build\release' }
if (-not $OutDir) { $OutDir = Join-Path $repo 'dist' }

$versionLua = Get-Content (Join-Path $repo 'src\lua\seamless_coop\core\version.lua') -Raw
if ($versionLua -notmatch 'M\.mod = "([^"]+)"') { throw 'Cannot read the mod version from version.lua' }
$version = $Matches[1]
$dll = Join-Path $BuildDir 'src\plugin\seamless_net.dll'
if (-not (Test-Path $dll)) { throw "seamless_net.dll not found in $BuildDir (build first)" }
$newestSource = Get-ChildItem (Join-Path $repo 'src\plugin') -Recurse -File | Sort-Object LastWriteTime | Select-Object -Last 1
if ($newestSource.LastWriteTime -gt (Get-Item $dll).LastWriteTime) {
    throw "seamless_net.dll is older than $($newestSource.Name): rebuild first"
}

$name = "seamless-coop-$version"
$stage = Join-Path $env:TEMP "$name-stage"
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
$autorun = Join-Path $stage 'reframework\autorun'
$plugins = Join-Path $stage 'reframework\plugins'
New-Item -ItemType Directory -Force -Path $autorun, $plugins | Out-Null
Copy-Item (Join-Path $repo 'src\lua\seamless_coop.lua') $autorun
Copy-Item (Join-Path $repo 'src\lua\seamless_coop') $autorun -Recurse
Copy-Item (Join-Path $repo 're\probes\seamless_probe.lua') (Join-Path $autorun 'seamless_coop_probe.lua')
Copy-Item $dll $plugins
Copy-Item (Join-Path $repo 'LICENSE') (Join-Path $stage 'LICENSE.txt')
$commit = (& git -C $repo rev-parse --short HEAD 2>$null)
@(
    "Seamless Co-op for Monster Hunter Wilds $version (development build, commit $commit)"
    'https://github.com/ariel-lesmana/mhwilds-seamless-coop (based on github.com/Hunterjet/mhwilds-seamless-coop, MIT)'
    ''
    'Requires REFramework nightly-01476. Made for Monster Hunter Wilds Ver.1.43 (Steam build 26623353).'
    'Install: install-mod.ps1 from the same Release (copies your saves first), or extract into the game folder (the'
    'folder with MonsterHunterWilds.exe). In game: Insert > Script Generated UI > Seamless Co-op.'
    'Uninstall: remove-mod.ps1 from the same Release. Settings, logs and save backups are in'
    'reframework\data\seamless_coop\.'
    ''
    'Test build: Insert > Script Generated UI > Seamless Co-op > Test parts has one switch per step (3 to 7).'
    'Steps 5 to 7 act by themselves (off by default): join the hunt a friend posts, re-link Environment Link after'
    'a story event, follow the leader story. Only on a character marked as a test character in the panel, only after'
    'this launch save copy is confirmed, only when every other Link Party member is a Steam friend running the mod.'
    'Step 7: only the leader PC ticks "this PC leads"; it sends its story steps and records none, the others record.'
    'Each act writes in the log what it calls and how each argument was found, then what the game did.'
    'Saves: the mod never writes save files itself; it copies the save folder at launch. What steps 5 to 7 make the'
    'game do (a hunt joined, a story step recorded) the game saves as your own play. The game also rewrites both save'
    'files at the title screen by itself, without the mod (seen on 20 Dec 2026).'
    'All characters are in the same save files: test characters only, and let install-mod.ps1 copy the save folder first.'
    'After a test: collect-logs.ps1 from the same Release (before remove-mod.ps1), then send the zip from the Desktop.'
) | Set-Content (Join-Path $stage 'README.txt') -Encoding ASCII

if ($StageOnly) { return $stage }

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$zip = Join-Path $OutDir "$name.zip"
if (Test-Path $zip) { Remove-Item $zip -Force }
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
# -Name gives paths relative to $stage: cutting FullName by length broke when TEMP is a short (8.3) path, as on CI.
$archive = [System.IO.Compression.ZipFile]::Open($zip, 'Create')
try {
    foreach ($rel in Get-ChildItem -LiteralPath $stage -Recurse -File -Name) {
        [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, (Join-Path $stage $rel),
            $rel.Replace('\', '/'), [System.IO.Compression.CompressionLevel]::Optimal)
    }
} finally {
    $archive.Dispose()
}
Remove-Item $stage -Recurse -Force
$sha = (Get-FileHash $zip -Algorithm SHA256).Hash
Write-Host "Packaged $zip"
Write-Host "  version $version, commit $commit, SHA-256 $sha"
