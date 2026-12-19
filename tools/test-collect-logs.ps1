<#
.SYNOPSIS
  CI test for collect-logs.ps1 on a fake game and Steam folder: the zip must hold every log file, and none of the
  personal details planted in them (Windows user and computer name, SteamID64, Steam account number, Steam account and
  display name, GUIDs). Windows PowerShell 5.1. Exit 0 = pass.
#>
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:TEMP ('collect-logs-test-' + [guid]::NewGuid().ToString('N'))
$game = Join-Path $root 'Steam\steamapps\common\MonsterHunterWilds'
$steam = Join-Path $root 'Steam'
$out = Join-Path $root 'out'
$data = Join-Path $game 'reframework\data\seamless_coop'
New-Item -ItemType Directory -Force -Path (Join-Path $data 'logs'), (Join-Path $data 'traces'), (Join-Path $steam 'config'), $out | Out-Null
Set-Content -LiteralPath (Join-Path $game 'MonsterHunterWilds.exe') -Value 'fake' -Encoding ASCII
Set-Content -LiteralPath (Join-Path $steam 'config\loginusers.vdf') -Encoding ASCII -Value @'
"users"
{
	"76561198012345678"
	{
		"AccountName"		"plantedacct"
		"PersonaName"		"Planted Persona"
	}
}
'@
$planted = "user $env:USERNAME on $env:COMPUTERNAME, C:\Users\$env:USERNAME\x, steam 76561198012345678, " +
    "save C:\Steam\userdata\87654321\2246340\remote, hunter 0a1b2c3d-0001-0002-0304-05060708090a, " +
    "Planted Persona and plantedacct, KEEP-THIS-LINE"
Set-Content -LiteralPath (Join-Path $data 'logs\session-1.log') -Value $planted -Encoding UTF8
Set-Content -LiteralPath (Join-Path $data 'traces\trace-20261221-120000.jsonl') -Value ('{"k":"call","a":["<Guid:m1.hunter>"],"x":"' + $planted.Replace('\', '\\') + '"}') -Encoding UTF8
Set-Content -LiteralPath (Join-Path $data 'config.json') -Value '{"test_characters":["0a1b2c3d-0001-0002-0304-05060708090a"]}' -Encoding UTF8
Set-Content -LiteralPath (Join-Path $game 're2_framework_log.txt') -Value $planted -Encoding UTF8

& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'collect-logs.ps1') -GameDir $game -SteamDir $steam -OutDir $out
if ($LASTEXITCODE -ne 0) { throw "collect-logs.ps1 exited with $LASTEXITCODE" }
$zip = @(Get-ChildItem -LiteralPath $out -Filter 'seamless-coop-logs-*.zip')
if ($zip.Count -ne 1) { throw 'expected one zip' }
$x = Join-Path $root 'x'
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::ExtractToDirectory($zip[0].FullName, $x)
$got = @(Get-ChildItem -LiteralPath $x -File)
if ($got.Count -ne 4) { throw "expected 4 files in the zip, got $($got.Count): $(($got | ForEach-Object Name) -join ', ')" }
$all = ($got | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
$forbidden = @('76561198012345678', '87654321', '0a1b2c3d-0001-0002-0304-05060708090a', 'Planted Persona', 'plantedacct')
if ($env:USERNAME.Length -ge 3) { $forbidden += $env:USERNAME }
if ($env:COMPUTERNAME.Length -ge 3) { $forbidden += $env:COMPUTERNAME }
foreach ($f in $forbidden) {
    if ($all.IndexOf($f, [StringComparison]::OrdinalIgnoreCase) -ge 0) { throw "personal detail left in the zip: $f" }
}
foreach ($k in @('KEEP-THIS-LINE', '...5678', '<account>', '<guid>', '<name>', '<Guid:m1.hunter>')) {
    if ($all.IndexOf($k, [StringComparison]::Ordinal) -lt 0) { throw "expected text missing from the zip: $k" }
}
Remove-Item -LiteralPath $root -Recurse -Force
Write-Host 'collect-logs.ps1: zip has all 4 files and no planted personal detail. PASS' -ForegroundColor Green
exit 0
