# M2 test build (0.2.0-test9): what each part does, what it assumes, and which log line decides it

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

**Start check without opening a menu:** near the top of the log, after the `game build` line: `ready: all 67 game entries found, every feature on`,
or `NOT READY: N of 67 game entries missing, features off: ...` with a `registry:` line per missing entry above it.
Then, once the game has its Link Party list: `party: Link Party list read as plain memory: N slots, M in use`, and once
you are in it: `party: your own hunter ID is there, read from ...`.

**Seen at the title screen** (20 Dec 2026, one PC, game build 26623353, the released test8 zip): all 65 entries found;
the Link Party list read as plain memory (4 slots, 0 in use); `dev_member_check` (off by default) made one member of
the mod's own, filled it through the game's setters and read 11 of 11 fields back the same, the hunter ID getter too.
Not seen: a real Link Party member, a join, anything between two PCs.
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
| script | How the public [Aetherall/monster-hunter-wilds-seamless-coop](https://github.com/Aetherall/monster-hunter-wilds-seamless-coop) script (GPL-3.0) makes the **same** call. Its README says a first version was played for a day on 15 Nov 2026 by two players and that the current rewrite has not run in a game yet; which version made these calls is not stated. The public [ZachAR3/MH-Wilds-SC](https://github.com/ZachAR3/MH-Wilds-SC) mod (MIT) reports that the same invite with no callback never worked for it and that calls with no callback froze or crashed the game in its 0.5.0 and 0.5.1 (its DETAILS.md). Learned from reading both; no code was copied | `[as the public ... script ... makes this call]` |
| leader | The values the leader's own game passed to the same story routine (step 7) | `[the leader's own game call]` |

An argument that is none of these is never guessed: the act says what is missing and calls nothing.

| Step, switch | Call (build 26623353, `logs/signatures.log`) | Arguments and how | Before any hand call |
|---|---|---|---|
| 5 `part_auto_accept`: a friend's PC accepts a Link Party member's hunt invite | `NetworkRequestManager.acceptInviteLinkPartyQuest(Guid, Action)` **or** `Net_Party.checkAndAcceptSyncQuest(Boolean, cActiveQuestData)`, whichever the player's hand accept went through and the mod can make again | Guid: asked (`Net_Party.isRecvInviteQuest` with the inviter's hunter ID and user ID). Callback: learned, only if the game's own accept passed none (a callback the game made cannot be made by a script). Boolean: learned. Quest data: read (`Net_Party.get_InvitedQuestList` at `getRecvInviteQuestIndex(Guid)`, `_KeepQuestData`), matched to the hand call's object | Asks and logs which ID the invite is under, then `Missing: the accept call itself`. **The first invite is accepted by hand** |
| 6 `part_relink`, the PC whose game left Environment Link for a story event (the lowest hunter ID if several did): invites the party back | `NetworkRequestManager.inviteLinkPartySync(Guid, FieldDef.STAGE, Action)` | Guid: the empty Guid (whole party), script or learned. Stage: read (own `Net_UserParam.FieldId`). Callback: none, script or learned | Acts from the first drop |
| 6, every other PC (told over the side channel, `RELINK`): accepts the invite of any friend who left, whoever told it first or last | `NetworkRequestManager.acceptInviteLinkPartySync(Guid, Action, String, Boolean)` | Guid: asked (`Net_Party.isRecvInviteSync`). Callback none, String = the invite's `_Password` (read), Boolean false: script, or learned from a hand accept | Acts from the first drop |
| 6 in the panel (`part_relink_later`, "6b" in the log and below), the lowest hunter ID of everyone who was in Environment Link before the drop and can send it (step 6 on, not stopped, a test character with this launch's save copy: each PC's heartbeat says so), the same PC on every PC; none can: link by hand: the game's own menu invite at the next moment the game allows a link and the dropped friends' own scenes are over (their heartbeat says so; 90 s at most) | `cGUINetworkRequest.reqLinkPartySyncInvite(GUI020011)`, static | The Link Party HUD: read (the live `app.GUI020011` in `GUIManager._AllGUI`), as ZachAR3/MH-Wilds-SC makes this call (seen working there live on 21-22 Nov 2026, 3 of 3 joins: plain links, not re-links after a story drop). The game makes its own callback | Acts from the first drop |
| 7b `part_follow_states`, a follower whose world did not follow a recorded step | `MissionController.setObjectiveState(Int32, OBJECTIVE_STATE)` | Objective and state: leader (its own `setObjectiveState` calls), or the leader's active and cleared objectives (`getEnableObjectiveIdList`, `getClearObjectiveList`, sent as `OBJECTIVES`). ENABLE, SKIP and CLEAR only | Acts once the world check finds a difference |
| 7 `part_follow_story`, a follower at the same story point (the leader's PC ticks "leads": it only sends, never records) | `MissionController.setClearObjective(MissionIDList.ID, Int32, Boolean)`, `MissionController.setMissionClear()` | Values: leader. Instance: asked (`MissionManager.getEnableMissionController(mission)`; none = not in the same mission, step refused) | Acts from the first step |

What the game did, checked after each call: step 5, the invite is no longer listed within 30 s (and whether this PC
shows "in a quest"); step 6, a friend (inviter) or this PC (accepter) shows Environment Link within 60 s or 30 s;
step 7, the call raised no error and the story point did not go down; after an objective, the world check; after a
mission clear, whether this PC's story point reached the leader's within 30 s.

Each step runs in its own task: an error or a stop in steps 6 or 7 leaves the hunt (step 5) working.

## Steps and what decides them

| Step | Switch, default | Assumes | Proves it | Kills it |
|---|---|---|---|---|
| Member list (no switch) | always | The list, its members and their IDs are read as plain memory (`game/party.lua`): where each field sits is asked of the game's type database by name at start, so nothing is measured in a running match. No game object of the list reaches Lua. A hunter ID comes from the field `Net_UserParam.HunterId`; if the fields stay empty for 10 s, from the getters `get_HunterId` / `get_UserId` (a public mod saw those return nothing on an older REFramework) | `party: your own hunter ID is there, read from the game's field (Net_UserParam.HunterId)` or `... from the game's getter (get_HunterId): its field was empty` | `the Link Party list could not be read: ...`; `your own hunter ID is empty both in the game's field and from its getter`: then steps 3 and 5 to 7 cannot work |
| 3 Find modded friends | `part_link`, on | The member's `OnlineId` equals their Steam display name (else the one-left-over pairing, two players only) | `link: N of N Link Party member(s) modded and compatible` on every PC | `0 matched by name` with 3 or 4 players; peers stuck `pending` |
| 4 Signatures | `part_signatures`, on | REFramework's type database lists the 5 types' methods at the title | `signatures: 5 of 5 types read ...` | types `not found` |
| 4 Research probe | `part_probe`, off; leave it off with friends: it reads the whole Link Party list every second (`re/probes/seamless_probe.lua` `refresh_roles`), also while the game joins, which the join pause does not cover | Probe 0.1.5 hooks resolve on 26623353 | trace `start` record with `hooks_ok` near 426 | many `hook_failed` |
| 5 Join the hunt | `part_auto_accept`, off | `Net_Party.addQuestInviteNotify(Net_UserInfo, MissionIDList.ID)` fires on the friend's PC when the invite arrives (the inviter at your story point, or moved on from it in the last 2 minutes: accepting a story hunt moves the story on, 250 to 300 in run 1); a hand accept goes through one of the two hooked calls without a game-made callback | `auto_accept: learned from your accept by hand: ...`, then on the next invite `auto_accept: calling ...` and `the game did it: the invite for mission M is taken` | no `invite from` line when an invite arrives; `cannot make that call` for both calls; `stopped for this session` |
| 6 old way (leave off) | `part_relink`, off; another public mod reports this call shape (no callback) froze or crashed the game | Starting a story mission makes the game call `leaveLinkPartySync(Boolean, PARTY_SYNC_OPTION.LEAVE_StoryEvent)` on at least one PC (design f1 §1; experiment E1 never run) | `relink: the game left Environment Link (option 1): told N friend(s)`, then `calling ...inviteLinkPartySync` on one PC, `calling ...acceptInviteLinkPartySync` on the others, `the game did it` | no line while the link visibly drops; `stopped for this session ... the party regroups at the hunt (step 5)` |
| Join pause | `part_join_pause`, on | Handing the Link Party list to a script as game objects during or right after a join can crash the game, on the joining and on the hosting PC (ZachAR3/MH-Wilds-SC DETAILS.md: 6 crashes in 22 joins with such reads, 2 of them on the hosting PC; 0 in 7 joins with every read off; 0 in 8 with plain memory reads). Plain memory reads (first row) cover every PC. On top of that the PC that joins leaves the list alone, and steps 5 to 7 wait, from its `NetworkRequestManager.joinSession` call (watched; also when the join is answered at once) or the game's Environment Link flags (`get_IsJoiningSync`, `get_IsJoiningSyncToLoad`) until 5 s after the game is done, 60 s at most without its `joinSessionCallback` | `party: the game is joining Environment Link` or `... a session (joinSession): the Link Party list is left alone until it is done`, then `finished joining after N s, then 5 s held` | a crash during a join anyway. The two flags are still read every second through two long-lived objects. The hosting PC has its own hold, next row. Whether every Link Party and hunt join goes through `joinSession` is not known (no line then). The other mod's 8 joins ran on an older REFramework. The kill switch stops the reads |
| Host's hold | `part_join_host`, on; since test9 | The game fires `Net_UserInfoManager.onJoinMember` (the probe's hook on it took on 26623353) or `MissionManager.evNetJoinMember` (optional here) on the PC that is being joined, before or while it changes the Link Party list. From the event until 5 s after the last one the list is left alone and steps 5 to 7 wait; 20 s at most when events keep coming (a busy public lobby), then 5 s in which no new hold starts | `join_host: the game says a member joined (...)`, `held N s for N join event(s): ...`, then `order: 1 new member(s) ... the join event (...) came N s ago, N s after that reading: the event is first, or at most that much late`. Nothing is read during the hold, so the order is known to within the time since the last reading, about 1 s | on the hosting PC `order: ... no join event came before that on this PC`, or `the new member showed in the list N s before this event: too late to hold for it`: then this hold cannot cover the host |
| 6 (6b) Re-link with the game's invite | `part_relink_later`, off; the panel calls it "Step 6" | Environment Link is allowed again at some later moment of the mission (`MissionManager.getCanPartySyncInfoInCurrentStage()` true; probe 0.1.4 read it false at the title on 26623353), and the game's menu invite works from a script as in ZachAR3 | `relink_later: Environment Link dropped (...)`, `the game says Environment Link allowed here: true`, `calling cGUINetworkRequest.reqLinkPartySyncInvite`, then `the game did it: friends back in Environment Link N s after the drop` | `allowed here: false` for the whole mission; `stopped for this session`; friends never back after 3 tries. Accepts stay by hand (Y) unless step 6 is on there: opening the join window from a script crashed both games in ZachAR3 |
| 7 Follow the story | `part_follow_story`, off; "leads" off | Story steps show up as `setClearObjective` / `setMissionClear` calls, the same on every PC for the same step | leader: `follow: your game recorded objective (...)`; follower: `calling MissionController.setClearObjective(...)` then `recorded; your story point A before, B after` | steps `refused`, `no active mission`, or the story point going down |
| 7 World check, 7b | world check with step 7; `part_follow_states`, on | After a recorded step everything the leader has active (`getEnableObjectiveIdList`) should be active on the follower's PC too, or already cleared there, within 30 s. An older objective still open only here (a late joiner, or a mission that started after the leader's first steps) never stops following: if the leader cleared it, 7b clears it here too, one try each | `follow: world check: your world follows the leader's: active objectives (...) match` (or `are there`) | `your world did not follow the leader's`, then 7b `calling MissionController.setObjectiveState`; still missing: `following is off for this session; the party regroups at the hunt (step 5)` |
| 7 Mission clear | with step 7 | Recording the leader's mission clear moves this save's story point as far as the leader's | `follow: the game did it: the mission clear moved your story point from A to B, the same as the leader's` | `the mission clear did not move your story as far as the leader's (yours A, theirs B)`, also in the panel (`behind: ...`): later steps are refused until the player finishes the mission by hand; then `the leader's steps are followed again` |

## Tested offline with two to four copies of the mod (test9)

`tests/lua/test_together.lua` boots 2, 3 and 4 copies of the mod, each with its own fake game, config and log, on one
shared fake world: one Link Party, one Environment Link session, a side channel whose messages come late, twice, never
(unreliable ones) or stall, through "Forest Findings" as a script (two objectives, a story scene that drops
Environment Link, two objectives, the hunt, the mission clear). Cases: the scene drops the leader, the friend with the
highest hunter ID, two friends or every PC; the side channel stalls 8 s or is gone 25 s at the scene; late, doubled and
lost messages; step 5 learned on an earlier evening; a player who joins late; a follower or the leader who restarts
the game; one player behind and one ahead; the leader cancelling the hunt after the accepts; a friend who never presses
Y. Each checks one invite per drop, every follower's objectives and story point equal to the leader's, the hunt joined,
no act stopped, no member object handed to Lua and no name or ID in a log. Four faults it found are fixed in test9:
the mission clear was sent with the leader's story point from after the clear (every follower refused it); up to three
PCs sent the invite when the friend with the highest hunter ID dropped; a friend's word of the drop that came 5 to 10 s
late meant nobody invited; the invite went out while the dropped friend was still in their scene.
The fake game does what each call is named for: whether the real game does is what only real PCs show.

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
- Whether Environment Link is allowed again later in a story mission (`allowed here: true` after a drop), and whether
  the game's menu invite from a script brings friends back on this build (6b).
- Whether a game still crashes in a join with plain memory reads, on either PC.
- Whether a recorded mission clear moves a follower's story point.
- Whether a follower's active objectives differ from the leader's after a recorded step (world check), and whether
  `setObjectiveState` moves them (7b). `MissionController.ReqMissionRestoreFSM()` (no arguments, effect not known) is
  the next candidate, not built.
- What `isEnableJoinAcceptPartySync` and the invite's `_HostProgress` say for a person behind or ahead: logged only,
  nothing decides on them yet.
- The research probe's trace records every call, but it reads the Link Party list every second, joins included:
  leave it off on a run with friends until its reads honour the join pause.
