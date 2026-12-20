-- Every game type, method, field and enum value the mod uses, tagged by feature (implementation plan D6).
-- build_check resolves all entries at startup; a feature with an unresolved entry is disabled ("fail closed").
-- If a `core` entry fails, the whole mod stays off and installs no hooks (spec F5.1).
local M = {}

-- needs_verified_build: the feature changes game behaviour, so it only runs on a game build listed in
-- core/version.lua. Read-only features also run on unverified builds (with a warning).
M.features = {
    core = { label = "Core", required = true },
    story = { label = "Story point" },
    party = { label = "Link Party members" },
    safe = { label = "Safe moment (conversation, cutscene)" },
    auto_accept = { label = "Step 5: hunt invite" },
    relink = { label = "Step 6: Environment Link dropped" },
    follow_story = { label = "Step 7: follow the leader's story" },
    acts = { label = "Steps 5 and 6: making the game calls" },
    relink_later = { label = "Step 6b: the game's own Environment Link invite, where it allows a link" },
    join_guard = { label = "No member reads while the game joins" },
    join_watch = { label = "The game's session joins (watched, for the join pause)" },
    join_host = { label = "The game's member-joined events (watched, for the hosting PC's hold)" },
    link_checks = { label = "Environment Link checks (read only, for the log)" },
    world_check = { label = "Step 7: does your world follow (read only)" },
    follow_states = { label = "Step 7b: objective states" },
}

-- kind = "offset": where a field sits in its object, for plain memory reads. optional = true: a missing entry is named
-- in the log and switches nothing off.
-- Methods named without their parameter list resolve by name (first overload). Their parameter types are checked and
-- logged when a part hooks them (features/parts.lua), so the log shows the real signature on today's game build.

M.entries = {
    -- core
    { id = "MissionManager", kind = "type", type = "app.MissionManager", feature = "core" },
    { id = "NetworkManager", kind = "type", type = "app.NetworkManager", feature = "core" },

    -- story: the player's story progress point (docs/re/game-model.md §1)
    { id = "MissionManager.getProgressId", kind = "method", type = "app.MissionManager", sig = "getProgressId()",
      feature = "story" },
    { id = "MissionManager.getPartySyncProgressId", kind = "method", type = "app.MissionManager",
      sig = "getPartySyncProgressId()", feature = "story" },

    -- party: the Link Party member list, read as plain memory (game/party.lua): where each field sits, asked of the
    -- game's type database by name. Net_UserInfo's fields: signatures.log on 26623353; NetworkManager, _mlkInfo and
    -- Net_UserParam: ZachAR3/MH-Wilds-SC (MIT) reads the same ones (and game-model.md §4.1 for _mlkInfo).
    { id = "SESSION_TYPE.LINK", kind = "enum", type = "app.net_session_manager.SESSION_TYPE", name = "LINK",
      feature = "party" },
    { id = "NetworkManager._UserInfoManager", kind = "offset", type = "app.NetworkManager", name = "_UserInfoManager",
      feature = "party" },
    { id = "Net_UserInfoManager._mlkInfo", kind = "offset", type = "app.Net_UserInfoManager", name = "_mlkInfo",
      feature = "party" },
    { id = "Net_UserInfoList.sessionType", kind = "offset", type = "app.Net_UserInfoList", name = "sessionType",
      feature = "party" },
    { id = "Net_UserInfoList._ListInfo", kind = "offset", type = "app.Net_UserInfoList", name = "_ListInfo",
      feature = "party" },
    { id = "Net_UserInfo.param", kind = "offset", type = "app.Net_UserInfo", name = "param", feature = "party" },
    { id = "Net_UserInfo.IsValid", kind = "offset", type = "app.Net_UserInfo", name = "<IsValid>k__BackingField",
      feature = "party" },
    { id = "Net_UserInfo.IsSelf", kind = "offset", type = "app.Net_UserInfo", name = "<IsSelf>k__BackingField",
      feature = "party" },
    { id = "Net_UserInfo.MemberIndex", kind = "offset", type = "app.Net_UserInfo", name = "<MemberIndex>k__BackingField",
      feature = "party" },
    { id = "Net_UserParam.HunterId", kind = "offset", type = "app.Net_UserParam", name = "HunterId", feature = "party" },
    { id = "Net_UserParam.UserId", kind = "offset", type = "app.Net_UserParam", name = "UserId", feature = "party" },
    { id = "Net_UserParam.OnlineId", kind = "offset", type = "app.Net_UserParam", name = "OnlineId", feature = "party" },
    { id = "Net_UserParam.PlName", kind = "offset", type = "app.Net_UserParam", name = "PlName", feature = "party" },
    { id = "Net_UserParam.PlatformId", kind = "offset", type = "app.Net_UserParam", name = "PlatformId",
      feature = "party" },
    { id = "Net_UserParam.MemberListProgressId", kind = "offset", type = "app.Net_UserParam",
      name = "MemberListProgressId", feature = "party" },
    { id = "Net_UserParam.IsPartySync", kind = "offset", type = "app.Net_UserParam", name = "IsPartySync",
      feature = "party" },
    -- for the log and the old step 6 only: without them the mod says "?" there
    { id = "Net_UserParam.FieldId", kind = "offset", type = "app.Net_UserParam", name = "FieldId", feature = "party",
      optional = true },
    { id = "Net_UserParam.IsQuest", kind = "offset", type = "app.Net_UserParam", name = "IsQuest", feature = "party",
      optional = true },
    -- the second way to a member's IDs, asked only when the fields above stay empty
    { id = "Net_UserInfo.get_HunterId", kind = "method", type = "app.Net_UserInfo", sig = "get_HunterId()", feature = "party" },
    { id = "Net_UserInfo.get_UserId", kind = "method", type = "app.Net_UserInfo", sig = "get_UserId()", feature = "party" },

    -- safe: not in a story conversation or cutscene (game-model.md §6; the probe reads the same getters)
    { id = "DialogueManager", kind = "type", type = "app.DialogueManager", feature = "safe" },
    { id = "DialogueManager.get_IsTalking", kind = "method", type = "app.DialogueManager", sig = "get_IsTalking()",
      feature = "safe" },
    { id = "DemoMediator", kind = "type", type = "app.DemoMediator", feature = "safe" },
    { id = "DemoMediator.isExistRequestPlaying", kind = "method", type = "app.DemoMediator",
      sig = "isExistRequestPlaying()", feature = "safe" },

    -- auto_accept (step 5): the game notes a Link Party member's quest invite (game-model.md §3, "Quest invites")
    { id = "Net_Party.addQuestInviteNotify", kind = "method", type = "app.Net_Party", sig = "addQuestInviteNotify",
      params = { "app.Net_UserInfo" }, feature = "auto_accept" },

    -- relink (step 6): the game leaves Environment Link, with the reason (game-model.md §3, "Join/leave sync").
    -- On build 26623353 Net_Party has it only as an explicit interface method, under this name (signatures.log).
    { id = "Net_Party.leaveLinkPartySync", kind = "method", type = "app.Net_Party",
      sig = "app.NetworkRequestManager.INet_LinkParty.leaveLinkPartySync(System.Boolean, app.Net_Party.PARTY_SYNC_OPTION)",
      params = { "System.Boolean", "app.Net_Party.PARTY_SYNC_OPTION" }, feature = "relink" },
    { id = "PARTY_SYNC_OPTION.LEAVE_StoryEvent", kind = "enum", type = "app.Net_Party.PARTY_SYNC_OPTION",
      name = "LEAVE_StoryEvent", feature = "relink" },

    -- follow_story (step 7): story steps the game records while a main mission runs (design f1 §4.2, run 1)
    { id = "MissionController.setClearObjective", kind = "method", type = "app.MissionController",
      sig = "setClearObjective", feature = "follow_story" },
    { id = "MissionController.setMissionClear", kind = "method", type = "app.MissionController",
      sig = "setMissionClear", feature = "follow_story" },
    -- step 7 acts: the follower's own controller of the leader's mission (game-model.md §7), and the leader's mission
    { id = "MissionManager.getEnableMissionController", kind = "method", type = "app.MissionManager",
      sig = "getEnableMissionController(app.MissionIDList.ID)", feature = "follow_story" },
    { id = "MissionController.get_ParentMissionID", kind = "method", type = "app.MissionController",
      sig = "get_ParentMissionID()", feature = "follow_story" },

    -- acts (steps 5 and 6): where the calls go and the IDs they take. NetworkManager's _Party and _RequestManager
    -- fields as a public script for this game reads them (features/acts.lua SCRIPT); signatures: signatures.log.
    { id = "NetworkManager._Party", kind = "field", type = "app.NetworkManager", name = "_Party", feature = "acts" },
    { id = "NetworkManager._RequestManager", kind = "field", type = "app.NetworkManager", name = "_RequestManager",
      feature = "acts" },
    { id = "Guid.Empty", kind = "field", type = "System.Guid", name = "Empty", feature = "acts" },

    -- step 5 acts: is the invite there, under which ID (asked), the two accept calls a hand accept may use (learned),
    -- the invite's quest data
    { id = "Net_Party.isRecvInviteQuest", kind = "method", type = "app.Net_Party", sig = "isRecvInviteQuest(System.Guid)",
      feature = "auto_accept" },
    { id = "NRM.acceptInviteLinkPartyQuest", kind = "method", type = "app.NetworkRequestManager",
      sig = "acceptInviteLinkPartyQuest(System.Guid, System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>)",
      feature = "auto_accept" },
    { id = "Net_Party.checkAndAcceptSyncQuest", kind = "method", type = "app.Net_Party",
      sig = "checkAndAcceptSyncQuest(System.Boolean, app.cActiveQuestData)", feature = "auto_accept" },
    { id = "Net_Party.getRecvInviteQuestIndex", kind = "method", type = "app.Net_Party",
      sig = "getRecvInviteQuestIndex(System.Guid)", feature = "auto_accept" },
    { id = "Net_Party.get_InvitedQuestList", kind = "method", type = "app.Net_Party", sig = "get_InvitedQuestList()",
      feature = "auto_accept" },

    -- step 6 acts: the Environment Link invite (sent and received) and its accept
    { id = "Net_Party.isRecvInviteSync", kind = "method", type = "app.Net_Party", sig = "isRecvInviteSync(System.Guid)",
      feature = "relink" },
    { id = "Net_Party.getInviteSyncInfo", kind = "method", type = "app.Net_Party", sig = "getInviteSyncInfo(System.Guid)",
      feature = "relink" },
    { id = "NRM.inviteLinkPartySync", kind = "method", type = "app.NetworkRequestManager",
      sig = "inviteLinkPartySync(System.Guid, app.FieldDef.STAGE, System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>)",
      feature = "relink" },
    { id = "NRM.acceptInviteLinkPartySync", kind = "method", type = "app.NetworkRequestManager",
      sig = "acceptInviteLinkPartySync(System.Guid, System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>, "
          .. "System.String, System.Boolean)",
      feature = "relink" },

    -- build 6, step 6b: where the game itself allows Environment Link now. The game switches it per mission and stage
    -- (MissionManager.setPartySyncInfo, docs/re/run1-analysis.md §4); probe 0.1.4 read it on build 26623353 at the
    -- title ("canPartySyncHere": false).
    { id = "MissionManager.getCanPartySyncInfoInCurrentStage", kind = "method", type = "app.MissionManager",
      sig = "getCanPartySyncInfoInCurrentStage()", feature = "relink_later" },
    -- step 6b's invite: the game's own menu request "invite my Link Party to my environment", called with the game's
    -- live Link Party HUD as the game's menu does; it makes its own callback. Learned from ZachAR3/MH-Wilds-SC (MIT),
    -- which saw it work live on 21-22 Nov 2026 (3 of 3 joins); not in our signatures.log, so the start check decides.
    { id = "cGUINetworkRequest.reqLinkPartySyncInvite", kind = "method", type = "app.cGUINetworkRequest",
      sig = "reqLinkPartySyncInvite", feature = "relink_later" },
    { id = "GUIManager", kind = "type", type = "app.GUIManager", feature = "relink_later" },
    { id = "GUIManager._AllGUI", kind = "field", type = "app.GUIManager", name = "_AllGUI", feature = "relink_later" },
    { id = "GUI020011", kind = "type", type = "app.GUI020011", feature = "relink_later" },

    -- build 6: the game's own flags that it is joining Environment Link (signatures.log; probe 0.1.4 read
    -- "syncJoining" on 26623353). While one is set the mod leaves the member list alone (game/party.lua says why).
    { id = "Net_Party.get_IsJoiningSync", kind = "method", type = "app.Net_Party", sig = "get_IsJoiningSync()",
      feature = "join_guard" },
    { id = "Net_Party.get_IsJoiningSyncToLoad", kind = "method", type = "app.Net_Party", sig = "get_IsJoiningSyncToLoad()",
      feature = "join_guard" },
    -- build 7, watched only: the game's session joins (signatures.log on 26623353), so the join pause also covers a
    -- Link Party or hunt join, not only Environment Link. Whether every join goes through these is not known.
    { id = "NRM.joinSession.id", kind = "method", type = "app.NetworkRequestManager",
      sig = "joinSession(app.net_session_manager.SESSION_TYPE, System.UInt32, "
          .. "System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>)", feature = "join_watch" },
    { id = "NRM.joinSession.info", kind = "method", type = "app.NetworkRequestManager",
      sig = "joinSession(app.net_session_manager.SESSION_TYPE, app.net_session_manager.cJoinSessionInfo, "
          .. "System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>)", feature = "join_watch" },
    { id = "NRM.joinSessionCallback", kind = "method", type = "app.NetworkRequestManager",
      sig = "joinSessionCallback(System.Boolean, System.Int32, System.Byte[])", feature = "join_watch" },
    -- build 9, watched only: the game's events that a member joined, for the PC that is being joined. onJoinMember was
    -- hooked by the probe on 26623353 (its parameters are not known yet: the log shows them); evNetJoinMember as in
    -- game-model.md §4, not seen on 26623353, so optional. Whether either fires on the host is not known.
    { id = "Net_UserInfoManager.onJoinMember", kind = "method", type = "app.Net_UserInfoManager", sig = "onJoinMember",
      feature = "join_host" },
    { id = "MissionManager.evNetJoinMember", kind = "method", type = "app.MissionManager",
      sig = "evNetJoinMember(app.net_session_manager.SESSION_TYPE, System.Int32, System.Boolean, System.Guid)",
      feature = "join_host", optional = true },
    -- build 6, read only for the log: the game's own flag that it left Environment Link for a story event (probe 0.1.4
    -- read it on 26623353: "syncLeaveStoryEvent"), and the game's own question whether this PC may accept a link
    -- invite (signatures.log: returns app.NETWORK_ERROR_CODE)
    { id = "Net_Party._IsLeaveStoryEvent", kind = "field", type = "app.Net_Party", name = "_IsLeaveStoryEvent",
      feature = "link_checks" },
    { id = "Net_Party.isEnableJoinAcceptPartySync", kind = "method", type = "app.Net_Party",
      sig = "isEnableJoinAcceptPartySync(System.Guid)", feature = "link_checks" },

    -- build 6, step 7: what is active and cleared in a mission on this PC (read only), compared with the leader's
    { id = "MissionController.getEnableObjectiveIdList", kind = "method", type = "app.MissionController",
      sig = "getEnableObjectiveIdList()", feature = "world_check" },
    { id = "MissionController.getClearObjectiveList", kind = "method", type = "app.MissionController",
      sig = "getClearObjectiveList()", feature = "world_check" },
    -- step 7b: the game's own objective state routine (run 1: called as often as setClearObjective), forward states only
    { id = "MissionController.setObjectiveState", kind = "method", type = "app.MissionController",
      sig = "setObjectiveState(System.Int32, app.MissionController.OBJECTIVE_STATE)",
      params = { "System.Int32", "app.MissionController.OBJECTIVE_STATE" }, feature = "follow_states" },
    { id = "OBJECTIVE_STATE.ENABLE", kind = "enum", type = "app.MissionController.OBJECTIVE_STATE", name = "ENABLE",
      feature = "follow_states" },
    { id = "OBJECTIVE_STATE.SKIP", kind = "enum", type = "app.MissionController.OBJECTIVE_STATE", name = "SKIP",
      feature = "follow_states" },
    { id = "OBJECTIVE_STATE.CLEAR", kind = "enum", type = "app.MissionController.OBJECTIVE_STATE", name = "CLEAR",
      feature = "follow_states" },
}

return M
