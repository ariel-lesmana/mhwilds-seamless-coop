# Agent instructions: Seamless Co-op (Monster Hunter Wilds), this fork

## Project facts
- REFramework-based mod: **Lua** (`src/lua`, deployed to `<game>\reframework\autorun\`) for logic and UI, plus a small
  **C++20 REFramework plugin** (`src/plugin`, `seamless_net.dll`) for the Steam side channel and file I/O outside the
  Lua sandbox. Specs: `docs/feature-spec.md`; design: `docs/implementation-plan.md`, `docs/design/f1-story-together.md`.
- Built, tested and released by GitHub Actions only: `docs/dev-environment.md`.

## Limits (this fork's owner)
- For a private Link Party of friends who each own the game. Nothing that changes public lobbies, strangers' games,
  quest data or rewards.
- REFramework is used as its authors release it. Write no code that gets around the game's checks or copy protection,
  and nothing that hides the mod from Capcom. If a feature would need that, stop and say so.

## Hard rules
- **Game folder:** write only inside `<game>\reframework\` (and REFramework's `<game>\dinput8.dll`). Never touch other
  game files, PAKs or the exe. **Never touch save files** (the plugin may only *copy* them for backups).
- **Fair play:** never modify quest definitions, rewards, timers, drops, monster parameters or story flags outside the
  game's own routines. Joins must use the game's own request functions.
- **P1, progress is never lowered:** the mod must never undo or lower any save's story progress, and never write to a
  save that is ahead of the leader's. Story steps go through one forward-only writer that checks the player's own
  progress before and after every step, fails closed, and never rolls anything back. Never call the game's reset
  routines (e.g. `resetNetStoryPackageFlag`). Design: `docs/design/f1-story-together.md` §5.
- Every game type/method/field name goes through `src/lua/seamless_coop/compat/registry.lua`. Features fail closed
  when an entry does not resolve. A Steam build goes into `M.verified_builds` only after every entry resolved on it.
- Hooks do minimal work (capture, emit event). Logic runs from the scheduler under `pcall`.
- Never commit game-derived dumps (`il2cpp_dump.json`, `Enums_Internal.hpp`, generated `types/`) or raw research
  captures (`.research-cache/`).
- Do not copy code from unlicensed repositories (e.g. BetterSoS). Study it; write our own.
- Logs, commits and releases must not contain OS user names, full Steam IDs, player names or addresses.
- Pin every download (actions by commit, sources by commit, binaries by SHA-256).

## Workflow
- Windows scripts run on **Windows PowerShell 5.1**: ASCII only, no `Get-FileHash`/`Compress-Archive` (use .NET),
  `.cmd`/`.ps1` stay CRLF (`.gitattributes`). Test against fake folders (`-GameDir`, `-SteamDir`, `-BackupRoot`),
  never a real game folder: `tools/test-install-scripts.ps1` does this in CI.
- seamless_net.dll is compiled against REFramework's own Lua sources at the pinned commit (RefDeps.cmake); bump it
  together with the REFramework that `tools/install-mod.ps1` installs. Lua bindings never raise Lua errors (return nil, err).
- Docs with Mermaid: never use `;` in sequence/state diagram text (Mermaid treats it as a line break).
- Commits use the GitHub noreply address.
