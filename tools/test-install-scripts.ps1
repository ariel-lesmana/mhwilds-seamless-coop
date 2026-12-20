<#
.SYNOPSIS
  CI test for install-mod.ps1 and remove-mod.ps1 on a fake Steam folder and a fake game folder (never a real game).
  Downloads the real pinned REFramework.zip. Runs on Windows PowerShell 5.1.
    powershell -File tools\test-install-scripts.ps1 -ModZip dist\seamless-coop-<version>.zip
#>
param([Parameter(Mandatory = $true)][string]$ModZip)
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:TEMP ('seamless-coop-test-' + [guid]::NewGuid().ToString('N'))
$steam = Join-Path $root 'steam'
$game = Join-Path $root 'game'
$bk = Join-Path $root 'backups'
$remote = Join-Path $steam 'userdata\1001\2246340\remote'
New-Item -ItemType Directory -Force -Path (Join-Path $remote 'sub'), $game, $bk | Out-Null
[IO.File]::WriteAllBytes((Join-Path $remote 'data001Slot.bin'), [byte[]](1..200))
[IO.File]::WriteAllBytes((Join-Path $remote 'sub\x.bin'), [byte[]](7, 7, 7))
# The fake game is a copy of ping.exe, so the "game is running" case can start it under the game's process name.
Copy-Item "$env:WINDIR\System32\PING.EXE" (Join-Path $game 'MonsterHunterWilds.exe')
$install = Join-Path $PSScriptRoot 'install-mod.ps1'
$remove = Join-Path $PSScriptRoot 'remove-mod.ps1'

Add-Type -AssemblyName System.IO.Compression.FileSystem
$z = [IO.Compression.ZipFile]::OpenRead($ModZip)
try { $z.Entries | Select-Object -First 6 | ForEach-Object { Write-Host "zip entry: $($_.FullName)" } } finally { $z.Dispose() }

function Run([string]$Script, [string[]]$Extra) {
    $script:out = @(& powershell -NoProfile -ExecutionPolicy Bypass -File $Script -GameDir $game -SteamDir $steam -BackupRoot $bk @Extra)
    $code = $LASTEXITCODE
    $script:out | ForEach-Object { Write-Host "    $_" }
    return $code
}
function Check([bool]$Ok, [string]$What) {
    if (-not $Ok) { throw "FAIL: $What" }
    Write-Host "ok: $What" -ForegroundColor Green
}
function GameFiles { (@(Get-ChildItem -LiteralPath $game -Force | ForEach-Object { $_.Name }) | Sort-Object) -join ',' }

# Vortex has mods deployed (its list names files): install stops before the save copy and says to purge them there.
$vortex = Join-Path $game 'vortex.deployment.monsterhunterwilds-reframework.json'
Set-Content -LiteralPath $vortex -Value '{"files":[{"relPath":"dinput8.dll","source":"REFramework"}]}'
Check ((Run $install @('-ModZip', $ModZip)) -eq 2) 'install stops while Vortex has mods in the game folder'
Check (($script:out -join "`n") -match 'Purge') 'and says to purge them in Vortex first'
Check (@(Get-ChildItem -LiteralPath $bk).Count -eq 0) 'nothing copied or installed'
Set-Content -LiteralPath $vortex -Value '{"files":[]}'
Check ((Run $install @('-ModZip', $ModZip, '-DryRun')) -eq 0) 'after a purge in Vortex (empty list) the install goes on'
Remove-Item -LiteralPath $vortex
Get-ChildItem -LiteralPath $bk | Remove-Item -Recurse -Force

Check ((Run $install @('-ModZip', $ModZip, '-DryRun')) -eq 0) 'dry run passes'
Check ((GameFiles) -eq 'MonsterHunterWilds.exe') 'dry run leaves the game folder as it was'
$copy = @(Get-ChildItem -LiteralPath $bk -Directory -Filter 'MHWilds-save-*')
Check ($copy.Count -eq 1 -and (Test-Path (Join-Path $copy[0].FullName '1001\sub\x.bin'))) 'dry run copies the saves'

Check ((Run $install @('-ModZip', $ModZip)) -eq 0) 'install passes'
$list = Get-ChildItem -LiteralPath $bk -Directory -Filter 'MHWilds-save-*' | Sort-Object Name | Select-Object -Last 1 |
    ForEach-Object { Join-Path $_.FullName 'game-folder-before.txt' }
Check ((Test-Path -LiteralPath $list) -and ((@(Get-Content -LiteralPath $list -Encoding UTF8) -join ',') -eq 'MonsterHunterWilds.exe')) 'install lists the game folder before it changes it'
Check (Test-Path (Join-Path $game 'dinput8.dll')) 'dinput8.dll installed'
Check (Test-Path (Join-Path $game 'reframework\plugins\seamless_net.dll')) 'seamless_net.dll installed'
Check (Test-Path (Join-Path $game 'reframework\autorun\seamless_coop.lua')) 'Lua mod installed'
Check (Test-Path (Join-Path $game 'reframework\autorun\seamless_coop_probe.lua')) 'research probe installed beside the mod'
Check ((GameFiles) -eq 'dinput8.dll,MonsterHunterWilds.exe,reframework') 'nothing else lands in the game folder'
Check ((Run $install @('-ModZip', $ModZip)) -eq 2) 'a second install stops (dinput8.dll already there)'

$p = Start-Process -FilePath (Join-Path $game 'MonsterHunterWilds.exe') -ArgumentList '-n', '60', '127.0.0.1' -WindowStyle Hidden -PassThru
try {
    Check ((Run $remove @()) -eq 2) 'remove stops while the game runs'
    Check (Test-Path (Join-Path $game 'dinput8.dll')) 'nothing removed while the game runs'
} finally { Stop-Process -Id $p.Id -Force; $p.WaitForExit() }

Check ((Run $remove @('-DryRun')) -eq 0) 'remove dry run passes'
Check (Test-Path (Join-Path $game 'dinput8.dll')) 'remove dry run moves nothing'
# Everything REFramework writes next to the game after one start (its source at the pinned commit), plus one file
# nobody knows, which remove must name and leave alone.
$refFiles = 're2_framework_log.txt', 're2_framework_log.prev.txt', 're2_fw_config.txt', 'ref_ui.ini', 'ref_dropdown_status.ini',
    'reframework_accessed_files.txt', 'reframework_loose_files.txt', 'reframework_faulty_files.txt', 'reframework_crash.dmp'
foreach ($f in $refFiles + 'stray.txt') { New-Item -ItemType File -Path (Join-Path $game $f) | Out-Null }
New-Item -ItemType Directory -Path (Join-Path $game '_storage_') | Out-Null
Copy-Item (Join-Path $game 'dinput8.dll') (Join-Path $game '_storage_\dinput8.dll')
Check ((Run $remove @()) -eq 3) 'remove passes and says the folder differs (exit 3)'
Check ((GameFiles) -eq 'MonsterHunterWilds.exe,stray.txt') 'every REFramework and mod file is out, the unknown file stays'
Check (($script:out -join "`n") -match 'left in place: stray\.txt') 'remove names the unknown file'
$moved = @(Get-ChildItem -LiteralPath $bk -Directory -Filter 'MHWilds-mod-removed-*')
Check ($moved.Count -eq 1 -and (Test-Path (Join-Path $moved[0].FullName 'reframework\plugins\seamless_net.dll')) -and
    (Test-Path (Join-Path $moved[0].FullName '_storage_\dinput8.dll')) -and
    @($refFiles | Where-Object { -not (Test-Path (Join-Path $moved[0].FullName $_)) }).Count -eq 0) 'removed files kept in the backup folder'
Remove-Item -LiteralPath (Join-Path $game 'stray.txt')
Check ((Run $remove @()) -eq 0) 'remove with nothing installed passes'
Check (($script:out -join "`n") -match 'matches the list') 'remove says the game folder matches the list'

$p = Start-Process -FilePath (Join-Path $game 'MonsterHunterWilds.exe') -ArgumentList '-n', '60', '127.0.0.1' -WindowStyle Hidden -PassThru
try {
    Check ((Run $install @('-ModZip', $ModZip)) -eq 2) 'install stops while the game runs'
    Check ((GameFiles) -eq 'MonsterHunterWilds.exe') 'nothing installed while the game runs'
} finally { Stop-Process -Id $p.Id -Force; $p.WaitForExit() }

Remove-Item -LiteralPath $root -Recurse -Force
Write-Host 'All install/remove checks passed.' -ForegroundColor Green
exit 0  # the last child run's deliberate exit 2 would otherwise become this step's result
