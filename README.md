# Seamless Co-op: Monster Hunter Wilds

[![CI](https://github.com/ariel-lesmana/mhwilds-seamless-coop/actions/workflows/ci.yml/badge.svg)](https://github.com/ariel-lesmana/mhwilds-seamless-coop/actions/workflows/ci.yml)

> **This fork** continues [Hunterjet/mhwilds-seamless-coop](https://github.com/Hunterjet/mhwilds-seamless-coop) (MIT,
> by José Parada) for one private group of friends. Builds and releases come from GitHub Actions; see
> [Install](#install) and [docs/dev-environment.md](docs/dev-environment.md).

Play Monster Hunter Wilds' **main story together from the first step of every story quest**: ride, talk, investigate,
fight small monsters and watch story cutscenes as one party, instead of soloing to each quest's cutscene and regrouping
through SOS.

> **Status: test build 0.2.0-test9.** Co-op is not shown to work yet: no two PCs have run these steps. The groundwork
> is done: the in-game panel, build checks, save backups at launch (read back and compared), and a private Steam side
> channel through which modded party members recognise each other. Steps 5 to 7 (join the leader's hunt, stay linked,
> follow the story) act by themselves when switched on, only with each call's arguments established in the running
> game, and only on test characters: see [docs/testing/m2-test-build.md](docs/testing/m2-test-build.md). Inspired by
> [Elden Ring Seamless Co-op](https://www.nexusmods.com/eldenring/mods/510) and
> [MHW Seamless Co-op](https://www.nexusmods.com/monsterhunterworld/mods/8805).

## Planned scope (v1.0)

- **Seamless story join**: Link Party members at the same story point join the leader's story quest from its start.
- **Follow the leader's story** (on by default, as in MHW Seamless Co-op): a follower at the leader's story point, or
  up to 3 assignments behind, gets the leader's story steps recorded through the game's own routines, so everyone's
  story matches. Story progress only ever moves **forward**: no save is ever set back, and a save that is ahead of the
  leader's is never touched.
- **Together through story segments**: shared travel, dialogue, objectives and NPCs before the hunt.
- **Shared story cutscenes** with vote-to-skip.
- **Auto-follow** the leader into quests and back.
- **Safety net**: build checks, save backups, progress guards, kill switch. The mod never touches quest data or rewards.
- **In-game panel**: party/mod status, settings, diagnostics.

Requirements (planned): PC (Steam), latest game version, [REFramework](https://github.com/praydog/REFramework).
**Everyone in the party needs the mod and must be Steam friends with each other.** No crossplay with consoles in
seamless mode.

## Install

From [Releases](https://github.com/ariel-lesmana/mhwilds-seamless-coop/releases): put the zip, `install-mod.ps1` and
`remove-mod.ps1` in one folder, quit the game, then in PowerShell:

```
powershell -ExecutionPolicy Bypass -File install-mod.ps1
```

It copies your saves to `Documents\MHWilds-save-<date>` and checks the copy, then installs the pinned REFramework
(SHA-256 checked) and the mod. Other mods in the game folder (Fluffy Mod Manager, Vortex, other REFramework scripts):
it stops first and says how to take them out through their manager, which keeps them. `remove-mod.ps1` takes both
out again, with every file REFramework writes next to the game, then compares the game folder with the list the
install saved and names anything else: run it before normal online play, then put your other mods back with their
manager.
Today's release is made for game Ver.1.43 (Steam build 26623353) with REFramework nightly-01476.

## Building from source

GitHub Actions builds every push ([docs/dev-environment.md](docs/dev-environment.md)). Locally: Windows, MSVC x64,
CMake ≥ 3.25, Ninja. In a *x64 Native Tools* / vcvars64 shell:

```
cmake --preset release
cmake --build --preset release
ctest --preset release
```

The first configure downloads the pinned REFramework plugin header and its Lua 5.4.3 sources, plus Catch2. Layout:
`src/lua/` (the REFramework Lua mod), `src/plugin/` (`seamless_net.dll`), `tests/`.

## Documentation

| Document | Purpose |
|---|---|
| [docs/feature-spec.md](docs/feature-spec.md) | What the mod does: features, rules, acceptance criteria, settings, edge cases |
| [docs/implementation-plan.md](docs/implementation-plan.md) | How it will be built: architecture, diagrams, protocol, RE spike, roadmap, risks |
| [docs/design/f1-story-together.md](docs/design/f1-story-together.md) | Draft design for story co-op (F1) after the RE findings, with open decisions |
| [docs/re/](docs/re/game-model.md) | Reverse-engineering notes: the game model and the trace analyses |
| [docs/dev-environment.md](docs/dev-environment.md) | How this fork builds, releases, updates REFramework and is installed and removed |
| [docs/testing/remote-testing.md](docs/testing/remote-testing.md) | How two-player testing works with a remote tester |
| [docs/research/](docs/research/00-research-summary.md) | Research notes (reference mods, Wilds multiplayer, community sentiment, modding ecosystem, RE tooling, game internals) |

## Risk statement

Any mod that changes online behaviour carries **account risk**. Capcom suspends accounts over modified quest data and
"takes action based on play data and history". This mod is designed to never alter quest data or rewards and never
writes save files itself. It uses only the game's own functions and works only between consenting modded party members.
*Follow the leader's story* records story progress on followers' saves through the game's own routines, for content
they play together with the leader (or, when catching up, up to 3 assignments they skipped). That is the part most
likely to draw attention, and it can be turned off. The risk cannot be ruled out.

## Licence

[MIT](LICENSE). Monster Hunter Wilds is © CAPCOM; this project is unofficial and not affiliated with Capcom.
Original work by José Parada ([Hunterjet](https://github.com/Hunterjet)) with GitHub Copilot; this fork's changes are
made with Claude. AI assistance is disclosed here.
