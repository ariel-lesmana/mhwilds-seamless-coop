# How we build, ship and test

This fork is built by GitHub Actions only: nobody needs a Windows toolchain to make a release.
The first author's machine setup (toolchain and Ghidra installers, AI tool and MCP config) is gone from this fork;
it is still in the original repo's history.

## Build

`.github/workflows/ci.yml` runs on every push to `main`, every pull request and on demand (Actions > CI > Run workflow):

1. Builds `seamless_net.dll` with MSVC x64 (Visual Studio's own CMake and Ninja on the pinned `windows-2025` image) and
   runs both test suites (`ctest`: Lua and C++).
2. Packages `dist/seamless-coop-<version>.zip` with `tools/package.ps1`.
3. Tests `tools/install-mod.ps1` and `tools/remove-mod.ps1` on a fake game folder with `tools/test-install-scripts.ps1`
   (Windows PowerShell 5.1, the real pinned REFramework download).
4. Keeps the zip, both scripts and the `.pdb` as the run's artifact.

Everything it downloads is pinned: actions by commit, REFramework's `API.h` and Lua sources by commit
(`src/plugin/cmake/RefDeps.cmake`), upstream `lua.c` and Catch2 by commit, `REFramework.zip` by SHA-256
(`tools/install-mod.ps1`).

## Release

Push a tag `v<version>` (same as `M.mod` in `src/lua/seamless_coop/core/version.lua` and `project(VERSION)` in
`CMakeLists.txt`). The `release` job makes a GitHub pre-release with the zip, `install-mod.ps1` and `remove-mod.ps1`.

## Updating REFramework

Change three places together, then tag a new version: `REF_COMMIT` in `src/plugin/cmake/RefDeps.cmake`, `$RefUrl` and
`$RefSha` in `tools/install-mod.ps1` (the SHA-256 GitHub shows for the release asset), `M.reframework` in
`version.lua`. The plugin must be built against the REFramework it runs with.

## After a game update

The build gate (`compat/registry.lua`, `compat/build_check.lua`) resolves every game name the mod uses at game start
and turns off any feature with a missing entry. The panel lists what failed. Once every entry resolves on a new
Steam build, add that build to `M.verified_builds` in `version.lua` and release.

## Install, test, remove (player side)

- `install-mod.ps1`: stops if the game runs, copies the saves to `Documents\MHWilds-save-<date>` and checks the copy,
  downloads and checks REFramework, then installs `dinput8.dll` and the zip's `reframework\` files. `-DryRun` changes
  nothing in the game folder.
- `remove-mod.ps1`: moves `dinput8.dll`, `reframework\` and every file REFramework writes next to the game (`_storage_\`,
  its logs, configs and file lists) to `Documents\MHWilds-mod-removed-<date>`, then compares the game folder's top level
  with `game-folder-before.txt`, which `install-mod.ps1` saved beside the save copy, and names anything else (exit 3).
  Run it before normal online play.
- In game: Insert > Script Generated UI > **Seamless Co-op**: kill switch (Ctrl+F12), game build and verification,
  versions, side channel, save backup status, Link Party members with mod status and RTT, diagnostics.
- Mod data: `reframework\data\seamless_coop\`: `config.json`, `logs\session-1..5.log`, `save_backups\<UTC stamp>\`
  (last 10 launches), `diagnostics.json`.
- `"dev_selftest": true` in `config.json` logs one `selftest:` line 8 s after start (turn it off for normal play).

## Developer tools kept from the original

`tools/deploy.ps1` (copy a local build into a game folder), `re/probes/seamless_probe.lua` (read-only research probe,
F8 adds a mark), `tools/dev/` (trace summaries, REFramework log watcher, type mapper), `tools/tester-kit/` (the original
remote-tester kit, still pinned to game build 24705561 and REFramework nightly-01433, so it refuses today's game).
Some of them still assume the first author's folders; read before running.
