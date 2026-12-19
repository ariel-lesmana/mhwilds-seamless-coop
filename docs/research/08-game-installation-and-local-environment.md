# 08 — Game installation, technical facts & local environment

> Research note for **Seamless Co-op (Monster Hunter Wilds)**. Gathered 2026-10-20.
> Sources: PCGamingWiki (wikitext via API), Steam store page, Game8 patch notes, and read-only
> inspection of the first author's Steam install. Sections 2 and 3 were rewritten for this fork: the first author's
> PC, its other mods and its toolchain are not part of it (see the original repo's history).

## 1. Game identity & technical facts

| Item | Value | Source |
|---|---|---|
| Title / developer | Monster Hunter Wilds — Capcom | PCGamingWiki |
| Engine | **RE Engine** (same family as MH Rise, RE2/3/4/7/8, DD2, SF6) | PCGamingWiki |
| Release (PC) | 2025-02-28 | PCGamingWiki |
| Steam App ID | **2246340** (main depot 2246341; DLC depot 3308900 ≈ 32 GB installed locally — very likely the free *High Resolution Texture Pack*, unverified) | PCGamingWiki, local `appmanifest_2246340.acf` |
| Executable | `MonsterHunterWilds.exe`, x64 only, D3D12 only, AVX2 required | PCGamingWiki, local folder |
| Mapped module size | `0x2079C000` (~520 MB) at base `0x140000000` | local REFramework log |
| DRM | **Steam + Denuvo** ("All versions require Steam DRM and Denuvo") | PCGamingWiki |
| Integrity checks | Present — REFramework logs `[IntegrityCheckBypass]: Hooked VirtualProtect!` | local REFramework log |
| Multiplayer middleware | **Microsoft Azure PlayFab** (`PartyWin.dll` in the game folder = PlayFab Party native library) | PCGamingWiki "Middleware", local folder |
| Online play | 4 players per quest; **crossplay with PS5 and Xbox Series** | PCGamingWiki "Network" |
| Other middleware | Wwise (audio), DirectStorage 1.2.3, DLSS 4 / FSR 4 / XeSS, Streamline (`sl.*.dll`), NVIDIA Aftermath | PCGamingWiki, local folder |
| Steam API | `steam_api64.dll` shipped (Steam friends/invites/overlay; game networking itself is PlayFab) | local folder |
| Anti-cheat | None listed by PCGamingWiki (unverified — see 05-wilds-modding-ecosystem.md) | PCGamingWiki |

### Versions & content roadmap
- Latest **major** update found: **Ver.1.042.00.00 — 2026-08-04** (prologue demo, offline event quests,
  bug fixes) — [Game8](https://game8.co/games/Monster-Hunter-Wilds/archives/613320).
  Earlier reference points: Ver.1.020.00.00 (2025-06-27, DLSS MFG), Ver.1.041.00.00 (2026-02-18).
- Local Steam **buildid 24705561**, `LastUpdated` ≈ 2026-08-31 (likely a hotfix after 1.042).
- **Online multiplayer requires the latest game version** (stated in update notes) → the mod must
  track the current version; there is no value in supporting old builds.
- **Expansion "Monster Hunter Wilds: Ascendance" is announced for 2027** (PCGamingWiki) — new story
  content will arrive later; design should not hard-code an assumption that the story set is final.
- A **Prologue Demo** exists (Steam) — online features are not available in it (irrelevant for us,
  but note that demo saves can transfer to the full game).

## 2. File locations (Steam)

| What | Path |
|---|---|
| Game folder | `<Steam library>\steamapps\common\MonsterHunterWilds` (the library is listed in `<Steam>\steamapps\libraryfolders.vdf`) |
| Steam manifest | `<Steam library>\steamapps\appmanifest_2246340.acf` (`buildid` = the Steam build) |
| Config | `<game>\config.ini` |
| Saves | `<Steam>\userdata\<steam-user-id>\2246340\remote\win64_save`, **Steam Cloud enabled** |
| Game data | `re_chunk_000.pak` + `.patch_001...pak`, `re_chunk_000.pak.sub_000.pak` + patches, `dlc\` |

## 3. What REFramework puts next to the game

Read from REFramework's source (`src/REFramework.cpp`, `src/mods/LooseFileLoader.cpp`,
`src/mods/FaultyFileDetector.cpp`, `src/ExceptionHandler.cpp`). `tools/remove-mod.ps1` takes all of them out.

| Name | When |
|---|---|
| `dinput8.dll` | The loader, put there by the install. |
| `reframework\{autorun,data,fonts,plugins}` | Scripts, plugins and their data. |
| `_storage_\` | At every start REFramework copies every DLL in the game folder here (Wilds and newer RE Engine games). |
| `re2_framework_log.txt`, `re2_framework_log.prev.txt` | Its log; the previous start's log is kept as `.prev`. |
| `re2_fw_config.txt` | Its settings. |
| `ref_ui.ini`, `ref_dropdown_status.ini` | Its menu's window and open/closed sections, written when the menu is used. |
| `reframework_accessed_files.txt`, `reframework_loose_files.txt` | Loose-file loader lists. |
| `reframework_faulty_files.txt` | Faulty-file detector log. |
| `reframework_crash.dmp` | Only after a crash. |

If the game folder is not writable, REFramework writes these to `%APPDATA%\REFramework\MonsterHunterWilds` instead.
It also hooks `VirtualProtect` / `NtProtectVirtualMemory` (its integrity-check bypass, see section 1).

## 4. Observed in game by the first author (2026-10-21, REFramework nightly-01433)

- The game started with REFramework; live type database: 322,054 types, 1,970,957 methods, 711,740 fields.
- Live singletons: `app.MissionManager`, `app.NetworkManager`, `app.CutSceneGalleryManager`, `app.DialogueManager`.
