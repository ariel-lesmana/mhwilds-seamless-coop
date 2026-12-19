<#
.SYNOPSIS
  Puts the Seamless Co-op logs into one zip on the Desktop, to send after a test: the mod's session logs, probe traces,
  diagnostics.json, config.json and REFramework's log. Run it BEFORE remove-mod.ps1 (that moves the logs away).
  Personal details are taken out of every file first:
    - the Windows user name and computer name
    - Steam IDs (SteamID64: only the last 4 digits are kept) and the Steam account number in userdata paths
    - this PC's Steam account name and Steam display name (read from Steam's loginusers.vdf)
    - every GUID (hunter and user IDs)
  The mod and the probe never write player names; this is the second line of defence.
    powershell -NoProfile -ExecutionPolicy Bypass -File collect-logs.ps1
  Exit codes: 0 done, 2 stopped. Windows PowerShell 5.1, ASCII only.
#>
param([string]$GameDir, [string]$SteamDir, [string]$OutDir)
$ErrorActionPreference = 'Stop'
$AppId = '2246340'

function Stop-Here([string]$Why) { Write-Host "STOPPED: $Why" -ForegroundColor Red; exit 2 }
trap { Stop-Here ('Unexpected error: ' + $_.Exception.Message) }

if (-not $SteamDir) { $SteamDir = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath }
if (-not $GameDir) {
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

# Words to take out, longest first so a name inside a longer one goes with it.
$words = New-Object System.Collections.Generic.List[string]
foreach ($w in @($env:USERNAME, $env:COMPUTERNAME)) { if ($w -and $w.Length -ge 3) { $words.Add($w) } }
$login = if ($SteamDir) { Join-Path $SteamDir 'config\loginusers.vdf' } else { $null }
if ($login -and (Test-Path -LiteralPath $login)) {
    $raw = Get-Content -LiteralPath $login -Raw
    foreach ($m in [regex]::Matches($raw, '"(AccountName|PersonaName)"\s+"([^"]+)"')) {
        if ($m.Groups[2].Value.Length -ge 3) { $words.Add($m.Groups[2].Value) }
    }
}
$words = @($words | Select-Object -Unique | Sort-Object Length -Descending)

function Protect([string]$Text) {
    foreach ($w in $words) { $Text = [regex]::Replace($Text, [regex]::Escape($w), '<name>', 'IgnoreCase') }
    $Text = [regex]::Replace($Text, '7656119\d{6}(\d{4})', '...$1')
    $Text = [regex]::Replace($Text, '(userdata[\\/]+)\d+', '$1<account>')
    $Text = [regex]::Replace($Text, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}', '<guid>')
    return $Text
}

$data = Join-Path $GameDir 'reframework\data\seamless_coop'
$files = @()
foreach ($sub in 'logs', 'traces') {
    $files += @(Get-ChildItem -LiteralPath (Join-Path $data $sub) -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in '.log', '.jsonl', '.json' })
}
foreach ($n in 'diagnostics.json', 'config.json') {
    $p = Join-Path $data $n
    if (Test-Path -LiteralPath $p) { $files += @(Get-Item -LiteralPath $p) }
}
foreach ($n in 're2_framework_log.txt', 're2_framework_log.prev.txt') {
    $p = Join-Path $GameDir $n
    if (Test-Path -LiteralPath $p) { $files += @(Get-Item -LiteralPath $p) }
}
if ($files.Count -eq 0) { Stop-Here 'No logs found. Start the game with the mod once, then run this again.' }

$stamp = Get-Date -Format 'yyyy-MM-dd-HHmmss'
$stage = Join-Path $env:TEMP "seamless-coop-logs-$stamp"
New-Item -ItemType Directory -Force -Path $stage | Out-Null
foreach ($f in $files) {
    # Shared read: the game may still have a log open.
    $fs = [IO.File]::Open($f.FullName, 'Open', 'Read', 'ReadWrite')
    $sr = New-Object IO.StreamReader($fs)
    $text = $sr.ReadToEnd(); $sr.Close(); $fs.Close()
    $name = $f.Directory.Name + '-' + $f.Name
    [IO.File]::WriteAllText((Join-Path $stage $name), (Protect $text), (New-Object Text.UTF8Encoding($false)))
}

if (-not $OutDir) { $OutDir = [Environment]::GetFolderPath('Desktop') }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$zip = Join-Path $OutDir "seamless-coop-logs-$stamp.zip"
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip)
Remove-Item -LiteralPath $stage -Recurse -Force
Write-Host "Created $zip ($($files.Count) files, names and Steam IDs taken out). Send this file." -ForegroundColor Green
exit 0
