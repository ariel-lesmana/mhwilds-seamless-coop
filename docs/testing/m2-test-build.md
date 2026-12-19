# M2 test build (0.2.0-test4): what each part assumes and which log line decides it

Steps 3 to 7 of the plan, each a switch in the panel (Insert > Script Generated UI > Seamless Co-op > Test parts)
with its own log prefix in `reframework/data/seamless_coop/logs/session-N.log`. Code: `src/lua/seamless_coop/features/`.

**Steps 5 to 7 call nothing in the game.** They watch what the game does and log what the mod would do. Each act
stays locked until a test log shows the game call it needs, with its real parameters on today's build (26623353). No
game routine is called with arguments nobody has seen.

**Saves:** the mod never writes save files; seamless_net only reads the save folder to copy it at launch. That the
game leaves the saves as they would be without the mod is not shown: in a title-screen check with an earlier test build
(test2) the game rewrote both save files before any key was pressed, and whether it does that without the mod too is
not known yet. As of 20 Dec 2026 no later test build has run in the game.
Every character of an account is in the same save files, so test characters only, and the install copies the save
folder first.

Before any of steps 5 to 7 would act, every other Link Party member must be a Steam friend running a compatible
build of the mod whose hunter ID the handshake proved (`features/coop.lua` `party_check`; candidates come only from
Steam friends in game, `net/discovery.lua`).

| Step | Switch, default | Written | Assumes | Supported by | Proves it | Kills it |
|---|---|---|---|---|---|---|
| 3 Find modded friends | `part_link`, on | Fully | The member's `OnlineId` equals their Steam display name (else the one-left-over pairing, two players only) | game-model §4.1 (R5); selftest Steam self-loop reached "compatible" on one PC | `link: N of N Link Party member(s) modded and compatible` on every PC; `party: ... N matched by name` | `0 matched by name` with 3 or 4 players; peers stuck `pending` |
| 4 List the game calls (signatures) | `part_signatures`, **on** | Fully | REFramework's type database lists the methods of `app.Net_Party`, `app.NetworkRequestManager`, `app.MissionController`, `app.cStoryFsmController`, `app.Net_UserInfo` at the title screen | REFramework docs (RETypeDefinition, REMethodDefinition) and its bindings at the pinned commit 726412d: `get_methods`, `get_param_types`, `get_param_names`, `get_return_type`, `is_static`, `get_fields` | `signatures: 5 of 5 types read, N methods, M types they use, in logs/signatures.log`; the file lists e.g. `app.Net_Party.joinPartySync(...)` with parameter names | `not found` types, or methods listed without parameter names |
| 4 Research probe + collect logs | `part_probe`, off | Fully | Probe 0.1.5 hooks still resolve on build 26623353; `sdk.to_valuetype(ptr, "System.Guid")` reads a Guid argument | Probe 0.1.3 ran on 24705561 (run 1, 358 hooks) | Trace `start` record with `hooks_ok` near 358, `hook_failed` short; `<Guid:m1.hunter>`-style labels | Many `hook_failed`, or every Guid logged as `<Guid>` (labels unreadable, values still never written) |
| 5 Join the leader's hunt | `part_auto_accept`, off | Watch + decide; **accept locked** | The game calls `Net_Party.addQuestInviteNotify(Net_UserInfo, ...)` on a friend's PC when the leader's hunt invite arrives | game-model §3 "Quest invites" (method listed, never seen firing: run 1 was solo) | `auto_accept: invite from peer ...NNNN for mission M: would accept now` on each friend's PC when the leader's hunt opens | No such line while the probe shows another `Net_Party` method firing at that moment |
| 6 Stay linked | `part_relink`, off | Watch + decide; **re-link locked** | Starting a story mission makes the game call `Net_Party.leaveLinkPartySync(bool, PARTY_SYNC_OPTION.LEAVE_StoryEvent)`; on 26623353 Net_Party has it only as `app.NetworkRequestManager.INet_LinkParty.leaveLinkPartySync` (the registry uses that name since test3) | design f1 §1, game-model §3 (enum listed); E1 never run | `relink: the game left Environment Link (option N): would re-link now` when the leader starts the mission | No line while the link visibly drops; or the option is never `LEAVE_StoryEvent` |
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

`logs/signatures.log` (written at the title screen, one PC is enough) gives each call's parameter types and the
values of the enums it takes. On build 26623353 it has no parameter names, so what an argument means comes only from
rung 4's probe trace: which call fires at which moment, with which values.

| Act | Log that unlocks it |
|---|---|
| Step 5: accept the invite | Probe lines on a friend's PC when they accept the leader's hunt invite by hand: which method fires (`NetworkRequestManager.acceptInviteLinkPartyQuest`, `Net_Party.checkAndAcceptSyncQuest` or another), its full parameter list from the trace's `hooked` record, and the Guid roles it gets |
| Step 6: re-link | Probe lines on both PCs while Environment Link is made by hand: `inviteLinkPartySync` on the inviter (Guid role, stage), the accept call on the joiner; then the drop when the leader starts the mission |
| Step 7: record a step | Probe lines for `setClearObjective` / `setMissionClear` on both PCs in the same mission (parameter types and values), then experiment E5 on one test character before any two-PC try |

The probe never writes Guid values, names or strings: roles and tags are enough to write those calls.

## Steps 5 and 6: the arguments nobody knows yet

Each rung 4 `call` record is `{"m": "<method(parameter types)>", "a": [...]}`, one entry per argument: numbers,
enums and Booleans as values, a Guid as its role (`<Guid:m1.hunter>`, `<Guid:self.user>`, `<Guid:other#n>`), a String
as a tag (`<String:#n>`: same text, same tag, never the text), other objects as their type, the ones below with a few
fields. Return values are not written. Probe 0.1.5 adds the calls its getter filter skipped (`checkAndAcceptSyncQuest`,
`updateQuestInvite`, `updateSyncInvite`, the three `cancel...` methods) and `NetworkRequestManager.inviteLinkPartySyncCancel`.

| Call (build 26623353) | Not known | Answered by |
|---|---|---|
| 5: `NetworkRequestManager.acceptInviteLinkPartyQuest(Guid, Action<Boolean,NETWORK_ERROR_CODE>)` | Whose Guid: the leader's hunter or user ID, or an invite or session ID | `a[1]` on the friend's PC. `other#n`: another call with the same `#n` (for example `Net_Party.ClearQuestInvite(Guid)`) narrows down what it is |
| 5: `Net_Party.checkAndAcceptSyncQuest(Boolean, cActiveQuestData) -> Boolean` | What the Boolean means | `a[1]`: its value only. No field says what it means |
| | Which quest data | `a[2]` `_MissionId` (0.1.5): equal to `addQuestInviteNotify`'s mission ID = the leader's invite |
| 6, leader: `Net_Party.inviteLinkPartySync(Guid, FieldDef.STAGE) -> Boolean`, its `INet_LinkParty` twin, `NetworkRequestManager.inviteLinkPartySync(Guid, STAGE, Action)` | Whose Guid; which stage; which of the three the game calls | `a[1]` role, `a[2]` against the next `state` record's `activeStage`; the order of the `call` records |
| 6, friend: `Net_Party.app.NetworkRequestManager.INet_LinkParty.acceptInviteLinkPartySync(Guid, Boolean) -> ValueTuple<Boolean,String>` | Whose Guid; what the Boolean means | `a[1]` role; `a[2]` value only |
| 6, friend: `NetworkRequestManager.acceptInviteLinkPartySync(Guid, Action, String, Boolean)` | Whose Guid; which String (the invite's password or session ID); the Boolean | `a[1]` role; `a[3]` tag (0.1.5), matched to the same tag in `recvInvitePartySync`'s `@cSysPartyInviteSync{session_id, password}` or `updateSyncInvite(Net_UserInfo, String, String)`; `a[4]` value only |
| 6, friend: `Net_Party.app.NetworkRequestManager.INet_LinkParty.joinPartySync(Guid, Action<Boolean,STAGE,NETWORK_ERROR_CODE>, Boolean)` | Whose Guid; the Boolean | `a[1]` role; `a[3]` value only |
| 6, trigger: `Net_Party.app.NetworkRequestManager.INet_LinkParty.leaveLinkPartySync(Boolean, PARTY_SYNC_OPTION) -> Boolean` | The Boolean | `a[1]` value only; `a[2]` 1 = `LEAVE_StoryEvent` |

No recording field says what a Boolean means: the next build passes the value the game itself passed at the same
moment, or the act stays locked. Not recorded on purpose: whether a call succeeded (return values; the next `state`
records show `syncJoining` and the member counts) and `Net_Party.isEnableJoinAcceptPartySync(Guid)`, a getter whose
answer is its return value.
