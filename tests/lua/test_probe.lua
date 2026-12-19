-- The research probe (re/probes/seamless_probe.lua) over the fake sdk: which step 5 and 6 calls it hooks, and how it
-- writes their arguments (Guid roles and String tags, never the values).
local t = require("lib.t")
local fakes = require("fakes.reframework")

local P = fakes.ptype
local bool, int, guid = P("System.Boolean", "prim"), P("System.Int32", "prim"), P("System.Guid", "vt")
local function obj(name) return P(name, "obj") end
local function m(params) return { fn = function() end, params = params } end

local TYPES = {
    ["app.Net_Party"] = { methods = {
        checkAndAcceptSyncQuest = m({ bool, obj("app.cActiveQuestData") }),
        updateQuestInvite = m({ obj("app.Net_UserInfo"), obj("app.Net_LobbyUserInfo.CreateQuestInfo") }),
        updateSyncInvite = m({ obj("app.Net_UserInfo"), obj("System.String"), obj("System.String") }),
        cancelInvitaLinkPartySyncAll = m({}),
        cancelInviteLinkPartQuest = m({}),
        cancelSendInviteAll = m({ P("ace_network.EnumLinkPartyInviteCancelReason", "enum"), obj("System.Action`1") }),
        recvInvitePartySync = m({ P("app.net_session_manager.SESSION_TYPE", "enum"), int,
            obj("app.net_packet.cSysPartyInviteSync") }),
        ClearQuestInvite = m({ guid }),
        [fakes.LEAVE_SYNC] = m({ bool, P("app.Net_Party.PARTY_SYNC_OPTION", "enum") }),
        get_IsJoiningSync = m({}),
        isEnableJoinAcceptPartySync = m({ guid }),
    } },
    ["app.NetworkRequestManager"] = { methods = {
        acceptInviteLinkPartyQuest = m({ guid, obj("System.Action`2") }),
        acceptInviteLinkPartySync = m({ guid, obj("System.Action`2"), obj("System.String"), bool }),
        inviteLinkPartySyncCancel = m({ guid, obj("System.Action`2") }),
    } },
}

-- A managed object stand-in with a type name, fields and (for strings) ToString().
local function managed(type_name, fields, text)
    local o = {}
    function o.get_type_definition() return { get_full_name = function() return type_name end } end
    function o.get_field(_, name) return fields and fields[name] end
    function o.call(_, sig) if sig == "ToString()" then return text end end
    return o
end

local function start_probe()
    local sdk = fakes.sdk(TYPES, {})
    sdk.get_tdb_version = function() return 81 end
    sdk.to_valuetype = function(p) return p end
    local store, r = fakes.data_store(), fakes.re()
    local env = setmetatable({
        sdk = sdk, re = r.api, imgui = fakes.imgui(), json = store.json, io = store.io, draw = { text = function() end },
        reframework = { get_game_name = function() return "mhwilds" end, is_key_down = function() return false end },
    }, { __index = _G })
    local chunk = assert(loadfile((arg and arg[1] or ".") .. "/re/probes/seamless_probe.lua", "t", env))
    chunk()
    env.seamless_coop_probe.set_on(true)
    local function trace()
        for path, buf in pairs(store.files) do
            if path:find("traces/trace%-") then return table.concat(buf) end
        end
        return ""
    end
    -- Instance method arguments start at args[3] (args[1] thread, args[2] this).
    local function fire(name, ...) sdk.fire(name, { 0, {}, ... }) end
    return { sdk = sdk, trace = trace, fire = fire, status = env.seamless_coop_probe.status }
end

t.test("probe: hooks the step 5 and 6 calls its getter filter used to skip, still no getters", function()
    local p = start_probe()
    for _, name in ipairs({ "checkAndAcceptSyncQuest", "updateQuestInvite", "updateSyncInvite",
        "cancelInvitaLinkPartySyncAll", "cancelInviteLinkPartQuest", "cancelSendInviteAll", "inviteLinkPartySyncCancel",
        "acceptInviteLinkPartyQuest", "acceptInviteLinkPartySync", fakes.LEAVE_SYNC }) do
        t.ok(p.sdk.hooks[name], "hooked: " .. name)
    end
    t.no(p.sdk.hooks.get_IsJoiningSync, "getters stay out")
    t.no(p.sdk.hooks.isEnableJoinAcceptPartySync, "getters stay out")
    t.ok(p.trace():find('"Net_Party.checkAndAcceptSyncQuest(Boolean,cActiveQuestData)"', 1, true))
end)

t.test("probe: an accept call's quest data shows its mission, strings and other Guids as tags only", function()
    local p = start_probe()
    p.fire("checkAndAcceptSyncQuest", 1, managed("app.cActiveQuestData", { _MissionId = 1080, _MissionType = 0 }))
    local packet = managed("app.net_packet.cSysPartyInviteSync",
        { session_id = "SESSION-VALUE-1", stage_Id = 2, host_progress = 250, password = "PASSWORD-VALUE-2" })
    p.fire("recvInvitePartySync", 3, 1, packet)
    local g1 = fakes.guid(0x11111111, 1, 2, { 1, 2, 3, 4, 5, 6, 7, 8 })
    local g2 = fakes.guid(0x22222222, 1, 2, { 1, 2, 3, 4, 5, 6, 7, 8 })
    p.fire("acceptInviteLinkPartySync", g1, nil, managed("System.String", nil, "PASSWORD-VALUE-2"), 0)
    p.fire("ClearQuestInvite", g1)
    p.fire("acceptInviteLinkPartyQuest", g2, nil)
    p.fire("updateSyncInvite", managed("app.Net_UserInfo"), managed("System.String", nil, ""), nil)
    local tr = p.trace()
    t.ok(tr:find('"a":[true,"@cActiveQuestData{_MissionId=1080,_MissionType=0}"]', 1, true), tr)
    t.ok(tr:find('"a":[3,1,"@net_packet.cSysPartyInviteSync{session_id=<String:#1>,stage_Id=2,host_progress=250,'
        .. 'password=<String:#2>}"]', 1, true), tr)
    t.ok(tr:find('"a":["<Guid:other#1>",null,"<String:#2>",false]', 1, true), "same password text, same tag")
    t.ok(tr:find('"m":"Net_Party.ClearQuestInvite(Guid)"', 1, true))
    t.ok(tr:find('"a":["<Guid:other#1>"]', 1, true), "same Guid, same tag")
    t.ok(tr:find('"a":["<Guid:other#2>",null]', 1, true), "another Guid, another tag")
    t.ok(tr:find('"a":["@Net_UserInfo","<String:empty>",null]', 1, true), tr)
    t.no(tr:find("VALUE", 1, true), "no string text in the trace")
    t.no(tr:find("11111111", 1, true), "no Guid value in the trace")
    t.eq(p.status().errors, 0)
end)
