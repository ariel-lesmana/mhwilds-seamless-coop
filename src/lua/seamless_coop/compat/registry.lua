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
}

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

    -- party: Link Party member list (Net_UserInfoManager lists per session type; R5 notes in game-model.md)
    { id = "NetworkManager.get_UserInfoManager", kind = "method", type = "app.NetworkManager",
      sig = "get_UserInfoManager()", feature = "party" },
    { id = "Net_UserInfoManager.getUserInfoList", kind = "method", type = "app.Net_UserInfoManager",
      sig = "getUserInfoList(app.net_session_manager.SESSION_TYPE)", feature = "party" },
    { id = "SESSION_TYPE.LINK", kind = "enum", type = "app.net_session_manager.SESSION_TYPE", name = "LINK",
      feature = "party" },
    { id = "Net_UserInfoList._ListInfo", kind = "field", type = "app.Net_UserInfoList", name = "_ListInfo",
      feature = "party" },
    { id = "Net_UserInfo.get_IsValid", kind = "method", type = "app.Net_UserInfo", sig = "get_IsValid()", feature = "party" },
    { id = "Net_UserInfo.get_IsSelf", kind = "method", type = "app.Net_UserInfo", sig = "get_IsSelf()", feature = "party" },
    { id = "Net_UserInfo.get_HunterId", kind = "method", type = "app.Net_UserInfo", sig = "get_HunterId()", feature = "party" },
    { id = "Net_UserInfo.get_OnlineId", kind = "method", type = "app.Net_UserInfo", sig = "get_OnlineId()", feature = "party" },
    { id = "Net_UserInfo.get_PlatformId", kind = "method", type = "app.Net_UserInfo", sig = "get_PlatformId()",
      feature = "party" },
    { id = "Net_UserInfo.get_MemberIndex", kind = "method", type = "app.Net_UserInfo", sig = "get_MemberIndex()",
      feature = "party" },
    { id = "Net_UserInfo.get_MemberListProgressId", kind = "method", type = "app.Net_UserInfo",
      sig = "get_MemberListProgressId()", feature = "party" },
    { id = "Net_UserInfo.get_IsPartySync", kind = "method", type = "app.Net_UserInfo", sig = "get_IsPartySync()",
      feature = "party" },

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
    { id = "Net_UserInfo.get_PlName", kind = "method", type = "app.Net_UserInfo", sig = "get_PlName()",
      feature = "follow_story" }, -- hunter name, shown in the panel only when marking a test character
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
    { id = "Net_UserInfo.get_UserId", kind = "method", type = "app.Net_UserInfo", sig = "get_UserId()", feature = "acts" },
    { id = "Guid.Empty", kind = "field", type = "System.Guid", name = "Empty", feature = "acts" },

    -- step 5 acts: is the invite there, under which ID (asked), the two accept calls a hand accept may use (learned),
    -- the invite's quest data, and whether this PC is in a quest afterwards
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
    { id = "Net_UserInfo.get_IsQuest", kind = "method", type = "app.Net_UserInfo", sig = "get_IsQuest()",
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
    { id = "Net_UserInfo.get_FieldId", kind = "method", type = "app.Net_UserInfo", sig = "get_FieldId()",
      feature = "relink" },
}

return M
