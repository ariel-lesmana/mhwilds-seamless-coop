# M2 test build (0.2.0-test6): what each part does, what it assumes, and which log line decides it

Steps 3 to 7 of the plan, each a switch in the panel (Insert > Script Generated UI > Seamless Co-op > Test parts)
with its own log prefix in `reframework/data/seamless_coop/logs/session-N.log`. Code: `src/lua/seamless_coop/features/`.

**Steps 5 to 7 act by themselves** when switched on (all three are off by default). An act calls the game only when
every argument of the call is established in the running game (table below). Before each call it writes what it
calls and how each argument was found; after it, what the game did. One failed call stops that act until the game
restarts, with the reason in the panel: no retries.

Every act needs, at the moment it would call (`features/parts.lua` `act_gate`, step 7 `follow_story.gate`):
1. its switch on, and the mod on (kill switch Ctrl+F12);
2. this character **marked as a test character** in the panel;
3. **this launch's save copy confirmed**: seamless_net copied the save folder at start and read every copy back byte
   for byte (`backup.verified == backup.files > 0`);
4. every other Link Party member a Steam friend running a compatible build of the mod whose hunter ID the handshake
   proved (`features/coop.lua` `party_check`; candidates come only from Steam friends in game, `net/discovery.lua`).

**Start check without opening a menu:** near the top of the log, after the `game build` line: `ready: all 43 game entries found, every feature on`,
or `NOT READY: N of 43 game entries missing, features off: ...` with a `registry:` line per missing entry above it.
Each act switched on says once what it will do by itself (`auto_accept: on, acts by itself ...`).

**Saves:** the mod never writes save files itself; seamless_net only reads the save folder to copy it at launch. What
steps 5 to 7 make the game do (a hunt joined, Environment Link made, a story step recorded) the game saves as the
player's own play. The game rewrites both save files at the title screen by itself: seen on 20 Dec 2026 with no mod
and no loader installed, 36 s after start, no key pressed (and the same with test2 earlier that day). Every
character of an account is in the same save files, so test characters only, and the install copies the save folder
first.

## How each argument is established

| Way | What it means | Logged as |
|---|---|---|
| asked | A read-only question of the game, asked with each candidate ID; exactly one must answer yes | `[asked: the game's isRecvInviteQuest said yes for the inviter's hunter ID, no for the inviter's user ID]` |
| learned | The player did the same thing once by hand; the mod's hook saw the game's own call and matched each argument to a role (an ID of the inviter, the empty Guid, the invite's password, quest data or stage, no callback, a Boolean's value). Saved in `reframework/data/seamless_coop/learned.json` as roles and values only, never IDs or text, so the next start acts from the first time | `[learned from your accept by hand on 2026-12-21]` |
| read | A field of the game's own invite object, read when the call is made | `[read from the game's invite]` |
| script | How the public [Aetherall/monster-hunter-wilds-seamless-coop](https://github.com/Aetherall/monster-hunter-wilds-seamless-coop) script (GPL-3.0, played in game on 15 Nov 2026 by its author) makes the **same** call. The call was learned from reading it; no code was copied | `[as the public ... script ... makes this call]` |
| leader | The values the leader's own game passed to the same story routine (step 7) | `[the leader's own game call]` |

An argument that is none of these is never guessed: the act says what is missing and calls nothing.

| Step, switch | Call (build 26623353, `logs/signatures.log`) | Arguments and how | Before any hand call |
|---|---|---|---|
| 5 `part_auto_accept`: a friend's PC accepts a Link Party member's hunt invite | `NetworkRequestManager.acceptInviteLinkPartyQuest(Guid, Action)` **or** `Net_Party.checkAndAcceptSyncQuest(Boolean, cActiveQuestData)`, whichever the player's hand accept went through and the mod can make again | Guid: asked (`Net_Party.isRecvInviteQuest` with the inviter's hunter ID and user ID). Callback: learned, only if the game's own accept passed none (a callback the game made cannot be made by a script). Boolean: learned. Quest data: read (`Net_Party.get_InvitedQuestList` at `getRecvInviteQuestIndex(Guid)`, `_KeepQuestData`), matched to the hand call's object | Asks and logs which ID the invite is under, then `Missing: the accept call itself`. **The first invite is accepted by hand** |
| 6 `part_relink`, the PC whose game left Environment Link for a story event (the lowest hunter ID if several did): invites the party back | `NetworkRequestManager.inviteLinkPartySync(Guid, FieldDef.STAGE, Action)` | Guid: the empty Guid (whole party), script or learned. Stage: read (own `Net_UserInfo.get_FieldId`). Callback: none, script or learned | Acts from the first drop |
| 6, every other PC (told over the side channel, `RELINK`): accepts the invite of any friend who left, whoever told it first or last | `NetworkRequestManager.acceptInviteLinkPartySync(Guid, Action, String, Boolean)` | Guid: asked (`Net_Party.isRecvInviteSync`). Callback none, String = the invite's `_Password` (read), Boolean false: script, or learned from a hand accept | Acts from the first drop |
| 7 `part_follow_story`, a follower at the same story point (the leader's PC ticks "leads": it only sends, never records) | `MissionController.setClearObjective(MissionIDList.ID, Int32, Boolean)`, `MissionController.setMissionClear()` | Values: leader. Instance: asked (`MissionManager.getEnableMissionController(mission)`; none = not in the same mission, step refused) | Acts from the first step |

What the game did, checked after each call: step 5, the invite is no longer listed within 30 s (and whether this PC
shows "in a quest"); step 6, a friend (inviter) or this PC (accepter) shows Environment Link within 60 s or 30 s;
step 7, the call raised no error and the story point did not go down.

## Steps and what decides them

| Step | Switch, default | Assumes | Proves it | Kills it |
|---|---|---|---|---|
| 3 Find modded friends | `part_link`, on | The member's `OnlineId` equals their Steam display name (else the one-left-over pairing, two players only) | `link: N of N Link Party member(s) modded and compatible` on every PC | `0 matched by name` with 3 or 4 players; peers stuck `pending` |
| 4 Signatures | `part_signatures`, on | REFramework's type database lists the 5 types' methods at the title | `signatures: 5 of 5 types read ...` | types `not found` |
| 4 Research probe | `part_probe`, off | Probe 0.1.5 hooks resolve on 26623353 | trace `start` record with `hooks_ok` near 426 | many `hook_failed` |
| 5 Join the hunt | `part_auto_accept`, off | `Net_Party.addQuestInviteNotify(Net_UserInfo, MissionIDList.ID)` fires on the friend's PC when the invite arrives (the inviter at your story point, or moved on from it in the last 2 minutes: accepting a story hunt moves the story on, 250 to 300 in run 1); a hand accept goes through one of the two hooked calls without a game-made callback | `auto_accept: learned from your accept by hand: ...`, then on the next invite `auto_accept: calling ...` and `the game did it: the invite for mission M is taken` | no `invite from` line when an invite arrives; `cannot make that call` for both calls; `stopped for this session` |
| 6 Stay linked | `part_relink`, off | Starting a story mission makes the game call `leaveLinkPartySync(Boolean, PARTY_SYNC_OPTION.LEAVE_StoryEvent)` on at least one PC (design f1 §1; experiment E1 never run) | `relink: the game left Environment Link (option 1): told N friend(s)`, then `calling ...inviteLinkPartySync` on one PC, `calling ...acceptInviteLinkPartySync` on the others, `the game did it` | no line while the link visibly drops; `stopped for this session ... the party regroups at the hunt (step 5)` |
| 7 Follow the story | `part_follow_story`, off; "leads" off | Story steps show up as `setClearObjective` / `setMissionClear` calls, the same on every PC for the same step | leader: `follow: your game recorded objective (...)`; follower: `calling MissionController.setClearObjective(...)` then `recorded; your story point A before, B after` | steps `refused`, `no active mission`, or the story point going down |

## Step 7 gates (all must hold, `features/follow_story.lua` `gate`)

1. Switched on (off by default), side channel on.
2. Own hunter ID known (in a Link Party) and **marked as a test character** in the panel. Unmarked: refused.
3. **This launch's save backup confirmed on disk** (as above).
4. Party check above.
5. Own story point known; the leader's step was taken at the **same** story point, checked when it arrives and again
   just before the call. Ahead: never written (P1). Behind: refused (catching up, design R10, is not built; window 0).
   One leader: only the PC with "leads" ticked sends its steps and it records none; a follower records only the first
   leader it hears from this session.
6. Steps wait for a safe moment (no story conversation, no cutscene); unknown counts as not safe.
7. P1 watch: if the story point ever goes down while step 7 is on, it stops for the session and drops its queue.
   There is no rollback code at all.

## What only a run can show

- Whether each act's call does in the game what its name says, and whether the game answers a call made with no
  callback as it does for the public script.
- On whose PC `leaveLinkPartySync(LEAVE_StoryEvent)` fires (E1), and whether a re-invite right after a story event is
  refused (D3 fallback: the party regroups at the hunt).
- Whether recording a leader's objective on a same-point follower moves the follower's world with it (E5).
- Rung 4's probe trace stays the record of every call either way: switch the probe on during a first try.
