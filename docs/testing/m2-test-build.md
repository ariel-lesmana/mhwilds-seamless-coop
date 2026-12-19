# M2 test build (0.2.0-test2): what each part assumes and which log line decides it

Steps 3 to 7 of the plan, each a switch in the panel (Insert > Script Generated UI > Seamless Co-op > Test parts)
with its own log prefix in `reframework/data/seamless_coop/logs/session-N.log`. Code: `src/lua/seamless_coop/features/`.

**Nothing in this build changes the game or a save.** Steps 5 to 7 watch what the game does and log what the mod
would do. Each act stays locked until a test log shows the game call it needs, with its real parameters on today's
build (26623353). No game routine is called with arguments nobody has seen.

Before any of steps 5 to 7 would act, every other Link Party member must be a Steam friend running a compatible
build of the mod whose hunter ID the handshake proved (`features/coop.lua` `party_check`; candidates come only from
Steam friends in game, `net/discovery.lua`).

| Step | Switch, default | Written | Assumes | Supported by | Proves it | Kills it |
|---|---|---|---|---|---|---|
| 3 Find modded friends | `part_link`, on | Fully | The member's `OnlineId` equals their Steam display name (else the one-left-over pairing, two players only) | game-model §4.1 (R5); selftest Steam self-loop reached "compatible" on one PC | `link: N of N Link Party member(s) modded and compatible` on every PC; `party: ... N matched by name` | `0 matched by name` with 3 or 4 players; peers stuck `pending` |
| 4 List the game calls (signatures) | `part_signatures`, **on** | Fully | REFramework's type database lists the methods of `app.Net_Party`, `app.NetworkRequestManager`, `app.MissionController`, `app.cStoryFsmController`, `app.Net_UserInfo` at the title screen | REFramework docs (RETypeDefinition, REMethodDefinition) and its bindings at the pinned commit 726412d: `get_methods`, `get_param_types`, `get_param_names`, `get_return_type`, `is_static`, `get_fields` | `signatures: 5 of 5 types read, N methods, M types they use, in logs/signatures.log`; the file lists e.g. `app.Net_Party.joinPartySync(...)` with parameter names | `not found` types, or methods listed without parameter names |
| 4 Research probe + collect logs | `part_probe`, off | Fully | Probe 0.1.4 hooks still resolve on build 26623353; `sdk.to_valuetype(ptr, "System.Guid")` reads a Guid argument | Probe 0.1.3 ran on 24705561 (run 1, 358 hooks) | Trace `start` record with `hooks_ok` near 358, `hook_failed` short; `<Guid:m1.hunter>`-style labels | Many `hook_failed`, or every Guid logged as `<Guid>` (labels unreadable, values still never written) |
| 5 Join the leader's hunt | `part_auto_accept`, off | Watch + decide; **accept locked** | The game calls `Net_Party.addQuestInviteNotify(Net_UserInfo, ...)` on a friend's PC when the leader's hunt invite arrives | game-model §3 "Quest invites" (method listed, never seen firing: run 1 was solo) | `auto_accept: invite from peer ...NNNN for mission M: would accept now` on each friend's PC when the leader's hunt opens | No such line while the probe shows another `Net_Party` method firing at that moment |
| 6 Stay linked | `part_relink`, off | Watch + decide; **re-link locked** | Starting a story mission makes the game call `Net_Party.leaveLinkPartySync(bool, PARTY_SYNC_OPTION.LEAVE_StoryEvent)` | design f1 §1, game-model §3 (enum listed); E1 never run | `relink: the game left Environment Link (option N): would re-link now` when the leader starts the mission | No line while the link visibly drops; or the option is never `LEAVE_StoryEvent` |
| 7 Follow the leader's story | `part_follow_story`, off | Gates, queue and P1 guard; **recording locked** | Story steps show up as `MissionController.setClearObjective` / `setMissionClear` calls on each PC, the same on every PC for the same step | design f1 §4.2 (run 1 call counts: 67 and 10) | `follow: your game recorded objective (...)` on the leader, `follow: step N from peer ...: queued` then `already_done` or `would record ... at a safe moment` on friends | Steps arrive `refused`, or the same step has different arguments on two PCs |

## Step 7 gates (all must hold, `features/follow_story.lua` `gate`)

1. Switched on (off by default), side channel on.
2. Own hunter ID known (in a Link Party) and **marked as a test character** in the panel. Unmarked: refused.
3. **This launch's save backup confirmed on disk**: seamless_net copied the save folder at start and read every copy
   back byte for byte (`backup.verified == backup.files > 0`). A plugin without the read-back is refused.
4. Party check above.
5. Own story point known; the leader's step was taken at the **same** story point. Ahead: never written (P1).
   Behind: refused (catching up, design R10, is not built; window 0).
6. Steps wait for a safe moment (no story conversation, no cutscene); unknown counts as not safe.
7. P1 watch: if the story point ever goes down while step 7 is on, it stops for the session and drops its queue.
   There is no rollback code at all.

## What unlocks each act

`logs/signatures.log` (written at the title screen, one PC is enough) gives each call's full parameter list with
names and the values of the enums it takes. Rung 4's probe trace then gives what only play shows: which call fires at
which moment, and which party member each Guid argument is.

| Act | Log that unlocks it |
|---|---|
| Step 5: accept the invite | Probe lines on a friend's PC when they accept the leader's hunt invite by hand: which method fires (`NetworkRequestManager.acceptInviteLinkPartyQuest`, `Net_Party.checkAndAcceptSyncQuest` or another), its full parameter list from the trace's `hooked` record, and the Guid roles it gets |
| Step 6: re-link | Probe lines on both PCs while Environment Link is made by hand: `inviteLinkPartySync` on the inviter (Guid role, stage), the accept call on the joiner; then the drop when the leader starts the mission |
| Step 7: record a step | Probe lines for `setClearObjective` / `setMissionClear` on both PCs in the same mission (parameter types and values), then experiment E5 on one test character before any two-PC try |

The probe never writes Guid values, names or strings: roles are enough to write those calls.
