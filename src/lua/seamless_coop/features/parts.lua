-- The M2 test parts (docs/testing/m2-test-build.md): steps 3 to 7, each with its own switch (config part_<name>) and
-- its own log lines ("link:", "probe:", "signatures:", "auto_accept:", "relink:", "follow:"). Steps 5 to 7 act by
-- themselves, only with every argument of the call established in the running game (features/acts.lua), only on a
-- character marked as a test character, after this launch's save copy is confirmed, in a Link Party whose other
-- members are all Steam friends running the mod. Each act writes what it calls and how each argument was found
-- before it calls, then what the game did; one failed call stops that act for the session.
local coop = require("seamless_coop.features.coop")
local follow_story = require("seamless_coop.features.follow_story")
local acts = require("seamless_coop.features.acts")
local watch = require("seamless_coop.game.watch")
local sdk_env = require("seamless_coop.game.sdk_env")
local json = require("seamless_coop.core.json")
local util = require("seamless_coop.core.util")
local signatures = require("seamless_coop.game.signatures")

local M = {}

-- Step 6 for a first evening is relink_later (the game's own invite, seen working live in a public mod); the
-- old way, relink (invite and accept calls with no callback), is shown after it as the one to leave off.
M.ORDER = { "link", "probe", "signatures", "join_pause", "join_host", "auto_accept", "relink_later", "relink",
            "follow_story", "follow_states" }
M.SIGNATURES_FILE = "seamless_coop/logs/signatures.log"
M.LEARNED_FILE = "seamless_coop/learned.json"

M.LABELS = {
    link = "Step 3: find and check modded friends",
    probe = "Step 4: research probe (writes a trace)",
    signatures = "Step 4: list the game calls steps 5 to 7 need (read only, once per start)",
    auto_accept = "Step 5: join the leader's hunt by itself",
    relink = "Step 6, old way (leave off): invite and accept calls with no callback, which froze another mod",
    follow_story = "Step 7: follow the leader's story by itself (test characters only)",
    join_pause = "Safety: leave the Link Party list alone while this PC joins (Environment Link, Link Party, hunt)",
    join_host = "Safety: leave the Link Party list alone when someone joins this PC (for the PC that hosts)",
    relink_later = "Step 6: re-link with the game's own Link Party invite once the game allows it (friends press Y)",
    follow_states = "Step 7b: if your world does not follow a step, also record the leader's objective states",
}
M.LEAD_LABEL = "Step 7: this PC leads the story (sends its steps, never records a friend's; tick on one PC only)"

-- The game features (compat/registry.lua) a part needs; a part not listed needs the feature of its own name.
M.NEEDS = { join_pause = { "join_guard", "acts" }, relink_later = { "relink", "relink_later" },
            follow_states = { "follow_story", "world_check", "follow_states" } }

-- The calls a learned recipe may name, per act, with names for their arguments (log lines).
M.CALLS = {
    auto_accept = {
        ["NRM.acceptInviteLinkPartyQuest"] = { label = "NetworkRequestManager.acceptInviteLinkPartyQuest",
            names = { "Guid", "callback" }, on = "nrm" },
        ["Net_Party.checkAndAcceptSyncQuest"] = { label = "Net_Party.checkAndAcceptSyncQuest",
            names = { "Boolean", "quest data" }, on = "party" },
    },
    relink_invite = {
        ["NRM.inviteLinkPartySync"] = { label = "NetworkRequestManager.inviteLinkPartySync",
            names = { "Guid", "stage", "callback" }, on = "nrm" },
    },
    relink_accept = {
        ["NRM.acceptInviteLinkPartySync"] = { label = "NetworkRequestManager.acceptInviteLinkPartySync",
            names = { "Guid", "callback", "String", "Boolean" }, on = "nrm" },
    },
}

-- Step 6 before any hand call was seen: the same calls as the public script (acts.SCRIPT) makes them. "@asked" is
-- replaced by the ID the game says the invite is under.
M.SCRIPT_RECIPES = {
    relink_invite = { method = "NRM.inviteLinkPartySync", args = { "empty_guid", "self.stage", "none" } },
    relink_accept = { method = "NRM.acceptInviteLinkPartySync",
        args = { "@asked", "none", "invite.password", "bool:false" } },
}

M.WAIT_SAFE_S = 60      -- step 5: an invite waits this long for the end of a conversation or cutscene
M.ACCEPT_CHECK_S = 30   -- step 5 and 6 accepts: time for the game to show the result
M.INVITE_CHECK_S = 60   -- step 6 invite: time for a friend to come back into Environment Link
M.RELINK_WAIT_S = 120   -- step 6 friend: how long the leader's new invite is awaited
M.RELINK_DECIDE_S = 3   -- step 6: who invites when several PCs dropped (the lowest hunter ID)
M.JOIN_HOLD_S = 5       -- join pause: seconds the hold goes on after the game says it finished joining
M.JOIN_MAX_S = 60       -- join pause: a joinSession call with no callback stops holding reads after this
M.HOST_MAX_S = 20       -- host's hold: longest hold when member-joined events keep coming (a busy public lobby)
M.HOST_REST_S = 5       -- host's hold: after such a longest hold, time in which no new one starts (steps 5 to 7 run)
M.EVENT_WINDOW_S = 30   -- host's hold, for the log: how close an event and a new member in the list belong together
M.LATER_WAIT_S = 120    -- step 6b: time for friends to come back after the game's invite (they may press Y by hand)
M.LATER_TRIES = 3       -- step 6b: invites per drop at most, one per stretch in which the game allows a link
M.DROP_WINDOW_S = 10    -- step 6b: how close a leave call, flag or friend's word must be to the drop to explain it
M.SCENE_WAIT_S = 90     -- step 6b: longest wait for the dropped friends' own scene or conversation to end
M.WORLD_CHECK_S = 5     -- step 7: seconds after a recorded step before your active objectives are compared
M.WORLD_STABLE_S = 3    -- step 7: the leader's list must be this old (not changing) to compare with it
M.WORLD_WAIT_S = 30     -- step 7: how long a difference may last before it counts as "did not follow"
M.CLEAR_WAIT_S = 30     -- step 7: how long after a recorded mission clear your story point may take to move
-- Step 6b's invite as the public ZachAR3/MH-Wilds-SC mod (MIT) makes it; learned from reading it, no code copied.
M.MENU_FROM = "as the public ZachAR3/MH-Wilds-SC mod makes this call (seen working live 21-22 Nov 2026)"

local MAX_ARGS = 8

local function ints(values)
    local a = json.array({})
    for i = 1, math.min(#values, MAX_ARGS) do a[i] = math.type(values[i]) == "integer" and values[i] or -1 end
    return a
end

local function args_text(a) return "(" .. table.concat(a or {}, ", ") .. ")" end

local function today()
    local ok, d = pcall(os.date, "%Y-%m-%d")
    return ok and d or "?"
end

-- A learned.json entry is used only if it names a known call and only holds roles (never an ID, name or text).
local function valid_recipe(act, r)
    if type(r) ~= "table" or type(r.method) ~= "string" or type(r.args) ~= "table" then return false end
    local call = M.CALLS[act] and M.CALLS[act][r.method]
    if not call or #r.args ~= #call.names then return false end
    for _, a in ipairs(r.args) do
        if type(a) ~= "string" or not (acts.ROLE_TEXT[a] or a:match("^bool:%a+$") or a:match("^int:%-?%d+$")) then
            return false
        end
    end
    return true
end

function M.start(app, env)
    local cfg, log, bus, sdk = app.cfg, app.log, app.bus, env.sdk
    local resolved, feats = app.report.resolved, app.decision.features
    local clock = env.clock
    local P = { status = {}, hooked = {}, follow = follow_story.new(), step_q = 0, acting = false,
                acts = { auto_accept = acts.act("auto_accept", log), relink = acts.act("relink", log),
                         follow_story = acts.act("follow", log), relink_later = acts.act("relink_later", log),
                         follow_states = acts.act("follow_states", log) },
                hooked_ids = {}, world = { states = false, peer_en = {}, older = {} } }
    app.parts = P

    -- Learned recipes (roles and values only) survive restarts.
    local store = app.learned_store
    P.learned = {}
    local loaded = store and store.load() or {}
    for act in pairs(M.CALLS) do
        if loaded[act] ~= nil then
            if valid_recipe(act, loaded[act]) then
                P.learned[act] = loaded[act]
            else
                log:warn("learned.json: the %s entry is not a known call with roles only; not used", act)
            end
        end
    end
    local function save_learned()
        if store then store.save(P.learned) end
    end

    local function missing_feature(name)
        for _, f in ipairs(M.NEEDS[name] or { name }) do
            if not (feats[f] and feats[f].on) then return f end
        end
        return nil
    end
    local function available(name)
        if name == "link" or name == "signatures" then return true end
        if name == "probe" then return env.get_probe and env.get_probe() ~= nil end
        if name ~= "join_pause" and (app.party == nil or app.story == nil) then return false end
        return missing_feature(name) == nil
    end
    local function active(name) return cfg:get("enabled") and cfg:get("part_" .. name) and available(name) end
    P.available, P.active = available, active

    local function members() return app.members or {} end
    local function party() return coop.party_check(members(), app.link.peers) end
    local function self_member()
        for _, m in ipairs(members()) do
            if m.self then return m end
        end
        return nil
    end
    local function member_by_hunter(h)
        for _, m in ipairs(members()) do
            if h and m.hunter == h then return m end
        end
        return nil
    end
    local function who(hunter)
        local p = coop.peer_by_hunter(app.link.peers, hunter)
        return p and ("peer " .. p.log_id) or "a member without the mod"
    end

    -- Game access for the acts: a registry handle called on an object, nil when it cannot be done.
    local function rcall(id, obj, ...)
        local m = resolved[id]
        if not m or obj == nil then return nil end
        local ok, v = pcall(m.call, m, obj, ...)
        if ok then return v end
        return nil
    end
    local held = {} -- the two long-lived network objects, kept so one wrapper serves every question
    local function nm_field(id)
        local nm = sdk.get_managed_singleton("app.NetworkManager")
        local f = resolved[id]
        if not nm or not f then return nil end
        local ok, v = pcall(f.get_data, f, nm)
        held[id] = ok and v or nil
        return held[id]
    end
    local function net_party() return nm_field("NetworkManager._Party") end
    local function nrm() return nm_field("NetworkManager._RequestManager") end
    local function field(obj, name)
        if obj == nil then return nil end
        local ok, v = pcall(obj.get_field, obj, name)
        return ok and v or nil
    end
    -- A member's two IDs as the game's Guid values (copies from the last reading), by role.
    local function ids_of(m)
        return { ["inviter.hunter"] = m.hunter_id, ["inviter.user"] = m.user_id }
    end
    local function id_texts(ids)
        local out = {}
        for role, g in pairs(ids) do out[role] = sdk_env.guid_to_string(g) end
        return out
    end
    local function own_stage()
        local me = self_member()
        local v = me and me.stage
        if v and v >= 0 then return v end
        return nil
    end

    -- A game List<Int32> as Lua integers (Count and Item, which REFramework returns as numbers); nil if unreadable.
    local function int_list(lst)
        if lst == nil then return nil end
        local ok, n = pcall(lst.call, lst, "get_Count")
        n = ok and math.tointeger(n)
        if not n then return nil end
        local out = {}
        for i = 0, math.min(n, 32) - 1 do
            local oki, v = pcall(lst.call, lst, "get_Item", i)
            v = oki and math.tointeger(v)
            if v == nil then return nil end
            out[#out + 1] = v
        end
        return out
    end
    -- "NAME (n)" for a value of a game enum, read from the game's own type; the number alone if it can't be read.
    local enum_names = {}
    local function enum_name(type_name, v)
        if v == nil then return "no answer" end
        enum_names[type_name] = enum_names[type_name] or {}
        local cache = enum_names[type_name]
        if cache[v] == nil then
            local ok, name = pcall(function()
                for _, f in ipairs(sdk.find_type_definition(type_name):get_fields()) do
                    if f:is_static() and f:get_data(nil) == v then return f:get_name() end
                end
            end)
            cache[v] = (ok and name) and (name .. " (" .. tostring(v) .. ")") or tostring(v)
        end
        return cache[v]
    end
    local function controller(mission)
        return rcall("MissionManager.getEnableMissionController", sdk.get_managed_singleton("app.MissionManager"), mission)
    end

    -- The hold: from the moment this PC's game calls joinSession (the hook below, also when the join is answered at
    -- once) or its Environment Link flags say it is joining, until JOIN_HOLD_S after it is done. Meanwhile the mod
    -- leaves the Link Party list alone and steps 5 to 7 wait. A joinSession with no callback holds JOIN_MAX_S at most.
    -- The PC that is being joined has its own hold (host, below). Everywhere the list is read as plain memory only
    -- (game/party.lua), which is what a public mod saw stop the crashes in joins on both PCs.
    local join -- { since, open = time of a joinSession not answered yet, flag = the game's flags were set, ended, said }
    local function join_called()
        local now = clock()
        join = join or { since = now }
        join.open, join.ended = now, nil
    end
    local function join_answered()
        if join then join.open, join.ended = nil, clock() end
    end
    local function own_join_wait(now)
        if not active("join_pause") then
            join = nil
            return false
        end
        local np = net_party()
        local flag = rcall("Net_Party.get_IsJoiningSync", np) == true or rcall("Net_Party.get_IsJoiningSyncToLoad", np) == true
        if flag then
            join = join or { since = now }
            join.flag, join.ended = true, nil
        end
        if not join then return false end
        if join.open and now - join.open >= M.JOIN_MAX_S then join.open = nil end
        if not flag and not join.open then join.ended = join.ended or now end
        if not join.said then
            join.said = true
            log:info("party: the game is joining %s: the Link Party list is left alone until it is done",
                join.flag and "Environment Link" or "a session (joinSession)")
        end
        if flag or join.open or now < join.ended + M.JOIN_HOLD_S then return true end
        log:info("party: the game finished joining after %d s, then %d s held: Link Party list read again",
            math.floor(join.ended - join.since + 0.5), M.JOIN_HOLD_S)
        join = nil
        return false
    end

    -- The host's hold (part join_host): from the game's own event that a member joined until JOIN_HOLD_S after the last
    -- such event, the list is left alone and steps 5 to 7 wait. Not known: whether the events fire on the PC that is
    -- being joined, and whether they come before the game changes the list. list_read() logs that order, from the
    -- readings before and after the hold: nothing is read during it.
    -- Every session type counts (which one an Environment Link join is, is not known), so strangers joining a busy
    -- public lobby may start holds too: HOST_MAX_S and HOST_REST_S keep them from stopping steps 5 to 7.
    local host          -- { since, last, n = events, seen = { text } }
    local host_rest = 0 -- no new hold before this time
    local event         -- the first event since the last reading: { at, what }
    local reading       -- the last reading: { at, known = { [member] = true } }
    local showed_at     -- a new member showed in the list at this time with no event before it
    local function member_event(method)
        return function(v, _, names)
            local now, what = clock(), method
            for i, n in ipairs(names) do
                if n == "app.net_session_manager.SESSION_TYPE" then
                    what = what .. (v[i] == resolved["SESSION_TYPE.LINK"] and " (Link Party)"
                        or " (session type " .. tostring(v[i]) .. ")")
                end
            end
            if not event or (reading and event.at <= reading.at) then event = { at = now, what = what } end
            if not host and now < host_rest then return end
            host = host or { since = now, n = 0, seen = {} }
            host.last, host.n = now, host.n + 1
            if #host.seen < 4 then
                host.seen[#host.seen + 1] = string.format("%s at +%.1f s", what, now - host.since)
            end
        end
    end
    local function host_wait(now)
        if not active("join_host") then
            host, host_rest = nil, 0
            return false
        end
        if not host then return false end
        if not host.said then
            host.said = true
            local late = showed_at and host.since - showed_at <= M.EVENT_WINDOW_S
            log:info("join_host: the game says a member joined (%s): the Link Party list is left alone until %d s after%s",
                host.seen[1], M.JOIN_HOLD_S, late and string.format("; the new member showed in the list %.1f s before "
                .. "this event: too late to hold for it", host.since - showed_at) or "")
            showed_at = nil
            log:flush() -- in the file before a crash could take it
        end
        local quiet, longest = now >= host.last + M.JOIN_HOLD_S, now >= host.since + M.HOST_MAX_S
        if not quiet and not longest then return true end
        local text = string.format("held %.1f s for %d join event(s): %s", now - host.since, host.n,
            table.concat(host.seen, ", "))
        log:info("join_host: %s; Link Party list read again%s", text, quiet and "" or string.format(
            ", and for %d s no new hold starts (events keep coming)", M.HOST_REST_S))
        P.status.join_host = "on, last: " .. text
        if not quiet then host_rest = now + M.HOST_REST_S end
        host = nil
        return false
    end

    -- true = leave the Link Party list alone now (main.lua's party tick, once a second).
    function P.join_wait(now)
        local own, hosted = own_join_wait(now), host_wait(now)
        return own or hosted
    end

    -- main.lua: the list was read. Logs, for every new member, when the join event came against when they show.
    function P.list_read(now, list)
        local known, new = {}, 0
        for _, m in ipairs(list) do
            local key = m.hunter or ("slot " .. tostring(m.index))
            known[key] = true
            if reading and not m.self and not reading.known[key] then new = new + 1 end
        end
        local before = reading
        reading = { at = now, known = known }
        if new == 0 or not active("join_host") then return end
        local head = string.format("join_host: order: %d new member(s) in the Link Party list, not there %.1f s ago; ",
            new, now - before.at)
        if not event or now - event.at > M.EVENT_WINDOW_S then
            showed_at = now
            log:info("%sno join event came before that on this PC", head)
        elseif event.at <= before.at then
            log:info("%sthe join event (%s) came %.1f s ago, %.1f s before that reading: the event is first", head,
                event.what, now - event.at, before.at - event.at)
        else
            log:info("%sthe join event (%s) came %.1f s ago, %.1f s after that reading: the event is first, or at most "
                .. "that much late", head, event.what, now - event.at, event.at - before.at)
        end
        event = nil -- told; the next new member needs its own
    end

    -- Safe moment: not in a story conversation, no cutscene playing. nil when the game can't tell us.
    local function call0(id, singleton)
        local m = resolved[id]
        local obj = m and sdk.get_managed_singleton(singleton)
        if not obj then return nil end
        local ok, v = pcall(m.call, m, obj)
        if ok and type(v) == "boolean" then return v end
        return nil
    end
    function P.safe()
        if not feats.safe.on then return nil end
        local talking = call0("DialogueManager.get_IsTalking", "app.DialogueManager")
        local playing = call0("DemoMediator.isExistRequestPlaying", "app.DemoMediator")
        if talking == nil or playing == nil then return nil end
        return not talking and not playing
    end

    -- Everything that must hold before step 5 or 6 calls the game (step 7 has its own gate in follow_story.lua).
    -- act_ready: all of it but the party, which stays the same over an evening.
    local function act_ready(name)
        if not feats.acts.on then return false, "acts unavailable: " .. tostring(feats.acts.reason) end
        if P.acts[name].stopped then return false, "stopped for this session: " .. P.acts[name].stopped end
        if not app.self_hunter then return false, "character not known yet (join a Link Party)" end
        if not follow_story.is_test_character(cfg:get("test_characters"), app.self_hunter) then
            return false, "not marked as a test character"
        end
        if not follow_story.backup_confirmed(app.net_status and app.net_status.backup) then
            return false, "this launch's save backup is not confirmed on disk"
        end
        return true
    end
    local function act_gate(name)
        local ok, why = act_ready(name)
        if not ok then return false, why end
        return party()
    end
    P.act_gate = act_gate
    -- Whether this PC can send step 6b's invite. Its heartbeat says so (i6), and every PC picks the inviter among the
    -- PCs that can, so a PC with 6b off or stopped is never the one everyone waits for.
    function P.can_invite()
        return active("relink_later") and (act_ready("relink_later")) or false
    end

    -- The invite's quest data (for checkAndAcceptSyncQuest): Net_Party's invite list at the index the game gives.
    local function quest_data(g)
        local np = net_party()
        local i = math.tointeger(rcall("Net_Party.getRecvInviteQuestIndex", np, g))
        local list = rcall("Net_Party.get_InvitedQuestList", np)
        if not i or i < 0 or not list then return nil end
        local items = sdk_env.array_items(field(list, "_Array"))
        return field(items[i + 1], "_KeepQuestData")
    end

    -- What the mod knows when a call is made by hand, one context per other Link Party member: their IDs and, if
    -- the game still lists their invite, its password, stage or quest data. Built inside the hook, before the game's
    -- own code runs and takes the invite away.
    local function contexts_for(act)
        if act == "relink_invite" then return { { ints = { ["self.stage"] = own_stage() } } } end
        local contexts = {}
        local np = net_party()
        for _, m in ipairs(members()) do
            if not m.self then
                local ids = ids_of(m)
                local ctx = { guids = id_texts(ids), strings = {}, objects = {}, ints = {} }
                for _, role in ipairs({ "inviter.hunter", "inviter.user" }) do
                    local g = ids[role]
                    if act == "relink_accept" and rcall("Net_Party.isRecvInviteSync", np, g) == true then
                        local info = rcall("Net_Party.getInviteSyncInfo", np, g)
                        local pw = field(info, "_Password")
                        if type(pw) ~= "string" and pw ~= nil then
                            local okp, txt = pcall(function() return pw:call("ToString()") end)
                            pw = okp and txt or nil
                        end
                        ctx.strings["invite.password"] = pw
                        ctx.ints["invite.stage"] = math.tointeger(field(info, "_Stage"))
                    elseif act == "auto_accept" and rcall("Net_Party.isRecvInviteQuest", np, g) == true then
                        ctx.objects["invite.quest"] = quest_data(g)
                    end
                end
                contexts[#contexts + 1] = ctx
            end
        end
        return contexts
    end

    -- A call made by hand (not by the mod) arrives here from its hook, for learning.
    local function hand(act, id)
        local part = act == "auto_accept" and "auto_accept" or "relink"
        return function(v, _, names)
            if P.acting or not active(part) then return end
            bus:post("hand_call", act, id, v, names, contexts_for(act))
        end
    end

    -- Hooks are installed the first time a part is switched on (a hook can't be removed: switched off, it ignores).
    local HOOKS = {
        auto_accept = {
            { id = "Net_Party.addQuestInviteNotify", fn = function(v)
                local m = app.party.ids(v[1]) or {}
                bus:post("quest_invite", { hunter = m.hunter, ids = ids_of(m), mission = v[2] })
            end, plain = true },
            { id = "NRM.acceptInviteLinkPartyQuest", fn = hand("auto_accept", "NRM.acceptInviteLinkPartyQuest") },
            { id = "Net_Party.checkAndAcceptSyncQuest", fn = hand("auto_accept", "Net_Party.checkAndAcceptSyncQuest") },
        },
        relink = {
            { id = "Net_Party.leaveLinkPartySync", fn = function(v)
                if P.acting then return end
                bus:post("sync_left", { option = v[2] })
            end },
            { id = "NRM.inviteLinkPartySync", fn = hand("relink_invite", "NRM.inviteLinkPartySync") },
            { id = "NRM.acceptInviteLinkPartySync", fn = hand("relink_accept", "NRM.acceptInviteLinkPartySync") },
        },
        -- Each step carries the story point from before the game's own call (P.story_seen, last frame): a mission clear
        -- moves the leader's story on in the same frame, and followers compare their point with the one it was taken at.
        follow_story = {
            { id = "MissionController.setClearObjective", fn = function(v)
                bus:post("own_step", "objective", ints(v), P.acting, P.story_seen)
            end },
            { id = "MissionController.setMissionClear", fn = function(_, this)
                local mission = this and math.tointeger(rcall("MissionController.get_ParentMissionID", this))
                bus:post("own_step", "mission_clear", ints({ mission }), P.acting, P.story_seen)
            end },
            -- step 7b: the game's objective states, sent like the other steps (followers use them only for 7b)
            { id = "MissionController.setObjectiveState", fn = function(v, this)
                local mission = this and math.tointeger(rcall("MissionController.get_ParentMissionID", this))
                bus:post("own_step", "objective_state", ints({ mission, v[1], v[2] }), P.acting, P.story_seen)
            end },
        },
    }
    HOOKS.relink_later = HOOKS.relink
    -- Join pause: watched only, never a game call in here.
    HOOKS.join_pause = {
        { id = "NRM.joinSession.id", fn = join_called, plain = true },
        { id = "NRM.joinSession.info", fn = join_called, plain = true },
        { id = "NRM.joinSessionCallback", fn = join_answered, plain = true },
    }
    HOOKS.join_host = {
        { id = "Net_UserInfoManager.onJoinMember", fn = member_event("onJoinMember"), plain = true },
        { id = "MissionManager.evNetJoinMember", fn = member_event("evNetJoinMember"), plain = true },
    }
    local entry_params = {}
    for _, e in ipairs(app.registry.entries) do entry_params[e.id] = e.params end

    local function tag_of(name) return name == "follow_story" and "follow" or name end

    local function ensure_hooks(name)
        if P.hooked[name] or not HOOKS[name] then return end
        P.hooked[name] = true
        for _, h in ipairs(HOOKS[name]) do
            if resolved[h.id] and not P.hooked_ids[h.id] then
                P.hooked_ids[h.id] = true
                local ok, sig = watch.install(sdk, resolved[h.id], entry_params[h.id], h.fn, h.plain)
                if ok then
                    log:info("%s: watching %s", tag_of(name), sig)
                else
                    P.status[name] = "cannot watch the game: " .. tostring(sig)
                    log:error("%s: cannot watch %s: %s", tag_of(name), h.id, tostring(sig))
                end
            end
        end
    end

    -- Step 3: one line per change, "link: 2 of 3 Link Party member(s) modded and compatible".
    local last_link
    local function link_summary()
        local others, ok = 0, 0
        local by_hunter = {}
        for _, p in pairs(app.link.peers) do
            if p.expected_hunter then by_hunter[p.expected_hunter] = p end
        end
        for _, m in ipairs(members()) do
            if not m.self then
                others = others + 1
                local p = by_hunter[m.hunter or ""]
                if p and p.state == "compatible" then ok = ok + 1 end
            end
        end
        local text = string.format("%d of %d Link Party member(s) modded and compatible", ok, others)
        P.status.link = active("link") and text or "off"
        if text ~= last_link then
            last_link = text
            log:info("link: %s", text)
        end
    end

    -- Step 4: the probe is its own script (seamless_coop_probe.lua); this switch turns it on and off.
    local function probe_sync()
        local probe = env.get_probe and env.get_probe()
        if not probe then
            P.status.probe = "not installed (seamless_coop_probe.lua missing)"
            return
        end
        local want = active("probe") == true
        local okst, st = pcall(probe.status)
        st = okst and type(st) == "table" and st or {}
        if st.on ~= want then
            local ok, err = pcall(probe.set_on, want)
            log:info("probe: %s%s", want and "on" or "off", ok and "" or (" failed: " .. tostring(err)))
            okst, st = pcall(probe.status)
            st = okst and type(st) == "table" and st or {}
        end
        P.status.probe = want and string.format("writing a trace (%s lines, %s hooks, %s failed)", tostring(st.lines),
            tostring(st.hooks_ok), tostring(st.hooks_failed)) or "off"
    end

    -- Runs a recipe: supplies each role, writes the call line, calls. sources[role] says how a role was found.
    -- Returns true, or false and why nothing was called / what failed.
    local function run_recipe(act_name, call_set, recipe, get, sources)
        local call = M.CALLS[call_set][recipe.method]
        local args, missing = acts.supply(recipe.args, get)
        if not args then return false, "missing: " .. missing end
        local target = call.on == "nrm" and nrm() or net_party()
        if target == nil then return false, "missing: the game's " .. (call.on == "nrm" and "request manager" or "Net_Party") end
        local src = {}
        for i, role in ipairs(recipe.args) do
            src[i] = sources[role] or ((role == "none" or role:match("^%a+:")) and (recipe.from or "?") or "?")
        end
        local what = acts.describe(call.label, call.names, recipe.args, src)
        P.acting = true
        local ok, res = P.acts[act_name]:call(what, resolved[recipe.method], target, args, #recipe.args)
        P.acting = false
        return ok, res
    end

    -- Step 5 -----------------------------------------------------------------------------------------------------
    local A5 = P.acts.auto_accept
    local pending       -- one invite waiting for a safe moment
    local accepting     -- the accept the game is answering: { g, mission, who, until }
    local function note5(text, inv)
        P.status.auto_accept = string.format("last invite (mission %s): %s", tostring(inv.mission), text)
        log:info("auto_accept: invite from %s for mission %s: %s", who(inv.hunter), tostring(inv.mission), text)
    end

    local function accept_now(inv)
        local m = member_by_hunter(inv.hunter)
        local ids = m and ids_of(m) or inv.ids
        local np = net_party()
        local role, how, yes = acts.ask_one(ids, { "inviter.hunter", "inviter.user" }, function(g)
            return rcall("Net_Party.isRecvInviteQuest", np, g)
        end, "the game's isRecvInviteQuest")
        if not role then
            note5("not accepted: " .. how .. (yes == 0 and "; the invite is gone (cancelled or answered by hand?)" or ""),
                inv)
            return
        end
        local recipe = P.learned.auto_accept
        if not recipe then
            note5("the invite is under " .. acts.role_text(role) .. " (" .. how .. "). Missing: the accept call "
                .. "itself. Accept this one by hand: the mod learns the call and accepts the next invite itself", inv)
            return
        end
        local g = ids[role]
        local from = "learned from your accept by hand on " .. tostring(recipe.on)
        local ok, res = run_recipe("auto_accept", "auto_accept", { method = recipe.method, args = recipe.args, from = from },
            function(r)
                if r == "inviter.hunter" or r == "inviter.user" then
                    if r ~= role then return nil, "the invite is under " .. acts.role_text(role) .. ", " .. how end
                    return g
                end
                if r == "invite.quest" then return quest_data(g), "the game's invite list has no quest data for it" end
                return nil, "unknown role"
            end, { [role] = "asked: " .. how, ["invite.quest"] = "read from the game's invite list" })
        if not ok then
            note5("not accepted: " .. tostring(res), inv)
            return
        end
        accepting = { g = g, mission = inv.mission, who = who(inv.hunter), deadline = clock() + M.ACCEPT_CHECK_S }
        P.status.auto_accept = string.format("accepting the invite for mission %s; waiting for the game", tostring(inv.mission))
    end

    local function handle_invite(inv)
        local verdict, why = coop.decide_invite({ members = members(), peers = app.link.peers,
            own_story = app.story_point(), safe = P.safe(), now = clock() }, inv)
        if verdict == "refuse" then return note5("not accepting: " .. why, inv) end
        local ok, gwhy = act_gate("auto_accept")
        if not ok then return note5("not accepting by itself (" .. gwhy .. "): accept by hand", inv) end
        if accepting then return note5("another accept is still under way: accept this one by hand if you want it", inv) end
        if verdict == "wait" then
            pending = { inv = inv, deadline = clock() + M.WAIT_SAFE_S }
            return note5("waits for the end of the conversation or cutscene (up to " .. M.WAIT_SAFE_S .. " s)", inv)
        end
        accept_now(inv)
    end

    bus:on("quest_invite", function(inv)
        if not active("auto_accept") then return end
        if join or host then -- the member list may be older than the inviter: decide after the hold (tick5)
            pending = { inv = inv, deadline = clock() + M.WAIT_SAFE_S }
            return note5("waits until the join is over", inv)
        end
        handle_invite(inv)
    end)

    local function tick5(now)
        if accepting then
            local still = rcall("Net_Party.isRecvInviteQuest", net_party(), accepting.g)
            local me = self_member()
            local in_quest = me and me.in_quest
            -- Taken = the game no longer lists the invite. Whether this PC shows "in a quest" is reported, not required
            -- (that flag on the Link Party's own entry is not shown to follow a quest join yet).
            if still == false then
                A5:outcome(true, string.format("the invite for mission %s is taken (in a quest: %s)",
                    tostring(accepting.mission), in_quest == true and "yes" or (in_quest == false and "not yet" or "?")))
                P.status.auto_accept = string.format("accepted the invite for mission %s by itself",
                    tostring(accepting.mission))
                accepting = nil
            elseif now >= accepting.deadline then
                A5:outcome(false, still == true and string.format("the invite is still there after %d s", M.ACCEPT_CHECK_S)
                    or string.format("the game could not be asked for %d s whether the invite is still there",
                        M.ACCEPT_CHECK_S))
                P.status.auto_accept = "stopped for this session: " .. tostring(A5.stopped)
                accepting = nil
            end
        end
        if pending then
            local inv = pending.inv
            local safe = P.safe()
            if safe == true then
                pending = nil
                handle_invite(inv)
            elseif now >= pending.deadline then
                pending = nil
                note5("still in a conversation or cutscene after " .. M.WAIT_SAFE_S .. " s: accept by hand", inv)
            end
        end
    end

    -- Step 6 -----------------------------------------------------------------------------------------------------
    local A6 = P.acts.relink
    local relink_seen = {}  -- peer id -> { at, hunter } of RELINK messages
    local dropped_at        -- when our own game left for a story event
    local awaiting          -- { peers, deadline }: we accept the next Environment Link invite of any of these friends
    local linking           -- { kind = "invite" | "accept", deadline }: the game is answering our call
    local FALLBACK = "the party regroups at the hunt (step 5)"
    local function fallback()
        if active("relink_later") and not P.acts.relink_later.stopped then
            return "step 6b re-links with the game's own invite at the next moment the game allows it"
        end
        return FALLBACK
    end
    local function note6(text)
        P.status.relink = text
        log:info("relink: %s", text)
    end

    -- Read only, for the log: the game's own check whether this PC may accept the invite now, and the inviter's
    -- story point the invite carries (_HostProgress) against this PC's.
    local function link_check(tag, g, info)
        if not feats.link_checks.on then return end
        local code = rcall("Net_Party.isEnableJoinAcceptPartySync", net_party(), g)
        local host = math.tointeger(field(info, "_HostProgress"))
        log:info("%s: the game's isEnableJoinAcceptPartySync says %s; the invite's story point %s, yours %d", tag,
            enum_name("app.NETWORK_ERROR_CODE", code), host and tostring(host) or "?", app.story_point())
    end

    -- Which of member m's IDs the game lists an Environment Link invite under (read only): role, Guid, how | nil.
    local function sync_invite(m)
        local ids = ids_of(m)
        local np = net_party()
        local role, how = acts.ask_one(ids, { "inviter.hunter", "inviter.user" }, function(g)
            return rcall("Net_Party.isRecvInviteSync", np, g)
        end, "the game's isRecvInviteSync")
        if not role then return nil end
        return role, ids[role], how
    end

    local function invite_now()
        local recipe = P.learned.relink_invite or M.SCRIPT_RECIPES.relink_invite
        local from = P.learned.relink_invite and ("learned from your invite by hand on " .. tostring(recipe.on))
            or ("as " .. acts.SCRIPT .. " makes this call")
        local ok, res = run_recipe("relink", "relink_invite", { method = recipe.method, args = recipe.args, from = from },
            function(r)
                if r == "empty_guid" then
                    local f = resolved["Guid.Empty"]
                    local okg, v = pcall(function() return f:get_data(nil) end)
                    return okg and v or nil, "System.Guid.Empty not readable"
                end
                if r == "self.stage" then return own_stage(), "your stage is not known" end
                return nil, "unknown role"
            end, { empty_guid = from, ["self.stage"] = "read from your game (Net_UserParam.FieldId)" })
        if not ok then
            note6("could not invite the party back (" .. tostring(res) .. "): " .. fallback())
            return
        end
        linking = { kind = "invite", deadline = clock() + M.INVITE_CHECK_S }
        P.status.relink = "invited the party back into Environment Link; waiting for a friend to join"
    end

    -- With three or four players several friends can drop at once and only one of them (the lowest hunter ID)
    -- invites: the invite of any friend who dropped is accepted, whoever told us first or last.
    local function arm_accept(list, why)
        awaiting = awaiting or { peers = {} }
        for _, p in ipairs(list) do
            local known = false
            for _, q in ipairs(awaiting.peers) do known = known or q == p end
            if not known then awaiting.peers[#awaiting.peers + 1] = p end
        end
        awaiting.deadline = clock() + M.RELINK_WAIT_S
        note6(string.format("%s: accepting an Environment Link invite from %s when it comes (up to %d s)", why,
            #awaiting.peers == 1 and "them" or ("any of " .. #awaiting.peers .. " friends who left"), M.RELINK_WAIT_S))
    end
    local function log_ids(list)
        local out = {}
        for i, p in ipairs(list) do out[i] = p.log_id end
        return table.concat(out, ", ")
    end

    bus:on("sync_left", function(ev)
        if not active("relink") then return end
        local verdict, why = coop.decide_sync_left({ members = members(), peers = app.link.peers,
            story_event = resolved["PARTY_SYNC_OPTION.LEAVE_StoryEvent"] }, ev.option)
        local head = string.format("the game left Environment Link (option %s)", tostring(ev.option))
        if verdict == "ignore" then return note6(head .. ": " .. why .. ": nothing to do") end
        if verdict == "fallback" then return note6(head .. ": no re-link (" .. why .. "): " .. FALLBACK) end
        local ok, gwhy = act_gate("relink")
        if not ok then return note6(head .. ": not re-linking by itself (" .. gwhy .. "): " .. FALLBACK) end
        dropped_at = clock()
        local sent = 0
        for _, p in pairs(app.link.peers) do
            if p.state == "compatible" and app.link:send(p, "RELINK", { st = own_stage() or -1 }) then sent = sent + 1 end
        end
        note6(string.format("%s: told %d friend(s); re-linking in %d s", head, sent, M.RELINK_DECIDE_S))
        app.sched:after("relink_decide", M.RELINK_DECIDE_S, function()
            -- Several dropped: the lowest hunter ID invites, the others accept. Hunter IDs are compared, never logged.
            local lower = {}
            for _, s in pairs(relink_seen) do
                if s.at >= dropped_at - 10 and s.hunter and app.self_hunter and s.hunter < app.self_hunter then
                    lower[#lower + 1] = s.peer
                end
            end
            if #lower > 0 then
                return arm_accept(lower, "your friend(s) " .. log_ids(lower) .. " left too; the one with the lowest "
                    .. "hunter ID invites")
            end
            invite_now()
        end)
    end)

    local function tick6(now)
        if linking then
            local me = self_member()
            local back = 0
            for _, m in ipairs(members()) do
                if not m.self and m.sync then back = back + 1 end
            end
            local ok = me and me.sync and (linking.kind == "accept" or back > 0)
            if ok then
                A6:outcome(true, linking.kind == "invite" and string.format("%d friend(s) back in Environment Link", back)
                    or "you are back in Environment Link")
                P.status.relink = "back in Environment Link by itself"
                linking = nil
            elseif now >= linking.deadline then
                A6:outcome(false, linking.kind == "invite" and
                    string.format("no friend back in Environment Link after %d s", M.INVITE_CHECK_S)
                    or string.format("not back in Environment Link after %d s", M.ACCEPT_CHECK_S))
                P.status.relink = "stopped for this session: " .. tostring(A6.stopped) .. "; " .. fallback()
                linking = nil
            end
            return
        end
        if not awaiting then return end
        if now >= awaiting.deadline then
            note6(string.format("no Environment Link invite from friend(s) %s within %d s: %s", log_ids(awaiting.peers),
                M.RELINK_WAIT_S, fallback()))
            awaiting = nil
            return
        end
        if P.safe() == false then return end
        local peer, role, g, how
        for _, q in ipairs(awaiting.peers) do
            local m = member_by_hunter(q.expected_hunter)
            if m then
                role, g, how = sync_invite(m)
                if role then peer = q break end
            end
        end
        if not peer then return end -- no invite there yet: keep waiting quietly
        local info = rcall("Net_Party.getInviteSyncInfo", net_party(), g)
        link_check("relink", g, info)
        local learned = P.learned.relink_accept
        local recipe = learned or M.SCRIPT_RECIPES.relink_accept
        local from = learned and ("learned from your accept by hand on " .. tostring(learned.on))
            or ("as " .. acts.SCRIPT .. " makes this call")
        local args = {}
        for i, r in ipairs(recipe.args) do args[i] = r == "@asked" and role or r end
        awaiting = nil
        local ok, res = run_recipe("relink", "relink_accept", { method = recipe.method, args = args, from = from },
            function(r)
                if r == "inviter.hunter" or r == "inviter.user" then
                    if r ~= role then return nil, "the invite is under " .. acts.role_text(role) .. ", " .. how end
                    return g
                end
                if r == "invite.password" then return field(info, "_Password"), "the invite has no password field" end
                if r == "invite.stage" then return field(info, "_Stage"), "the invite has no stage field" end
                return nil, "unknown role"
            end, { [role] = "asked: " .. how, ["invite.password"] = "read from the game's invite, " .. from,
                   ["invite.stage"] = "read from the game's invite, " .. from })
        if not ok then
            note6("did not accept " .. peer.log_id .. "'s invite (" .. tostring(res) .. "): " .. fallback())
            return
        end
        linking = { kind = "accept", deadline = now + M.ACCEPT_CHECK_S }
        P.status.relink = "accepted " .. peer.log_id .. "'s Environment Link invite; waiting for the game"
    end

    -- Step 6b -----------------------------------------------------------------------------------------------------
    -- When modded friends drop out of Environment Link for a story event and step 6 is off, stopped or got no answer:
    -- the PC with the lowest hunter ID (of this PC and every modded friend in Environment Link with it before the drop,
    -- the same one on every PC) sends the game's own menu invite
    -- ("invite my Link Party to my environment") the next time the game allows a link here
    -- (getCanPartySyncInfoInCurrentStage, no conversation or cutscene); never twice in one such stretch, at most
    -- LATER_TRIES per drop, again at every later drop. Friends accept it by step 6 if it is on there, else with Y on the
    -- game's notice: the mod opens no join window (a public mod saw the game crash when it did). A call the game
    -- answers with an error stops 6b for the session.
    local A6b = P.acts.relink_later
    local linked = {}   -- hunter -> true: modded friends in Environment Link with this PC, at the last reading
    local lost          -- friends a drop took out: { at, hunters, a6, tries, gap, source, inviter, sent, said }
    local last_leave    -- { at, option }: this PC's last leaveLinkPartySync
    local allowed_said  -- the last "allowed here" reading written to the log
    local function note6b(text)
        P.status.relink_later = text
        log:info("relink_later: %s", text)
    end
    local function once6b(key, text)
        if lost and lost.said ~= key then
            lost.said = key
            note6b(text)
        end
    end
    local function linked_friends()
        local out, me = {}, self_member()
        if not (me and me.sync) then return out end
        for _, m in ipairs(members()) do
            if not m.self and m.sync and coop.peer_by_hunter(app.link.peers, m.hunter) then out[m.hunter] = true end
        end
        return out
    end
    local function allowed_here()
        local v = rcall("MissionManager.getCanPartySyncInfoInCurrentStage", sdk.get_managed_singleton("app.MissionManager"))
        if type(v) == "boolean" then return v end
        return nil
    end
    local function last_relink()
        local best
        for _, r in pairs(relink_seen) do
            if not best or r.at > best.at then best = r end
        end
        return best and { at = best.at, who = best.peer.log_id } or nil
    end
    local function busy6() -- step 6 is still on this drop
        return active("relink") and not A6.stopped and (linking ~= nil or awaiting ~= nil
            or (dropped_at ~= nil and clock() - dropped_at <= M.RELINK_DECIDE_S + 1))
    end
    local function hud()
        local gm = sdk.get_managed_singleton("app.GUIManager")
        local f = resolved["GUIManager._AllGUI"]
        if not gm or not f then return nil end
        local ok, arr = pcall(f.get_data, f, gm)
        if not ok then return nil end
        for _, g in ipairs(sdk_env.array_items(arr)) do
            local okn, n = pcall(function() return g:get_type_definition():get_full_name() end)
            if okn and n == "app.GUI020011" then return g end
        end
        return nil
    end
    -- The game's own menu request, with the game's live Link Party HUD as its one argument (as its menu calls it).
    -- Returns true, or false and why ("missing: ..." = nothing was called).
    local function menu_invite()
        local m = resolved["cGUINetworkRequest.reqLinkPartySyncInvite"]
        local okp, ptypes = pcall(m.get_param_types, m)
        ptypes = okp and ptypes or {}
        if #ptypes ~= 1 then
            return false, string.format("missing: the game's reqLinkPartySyncInvite takes %d arguments on this build, "
                .. "not the Link Party HUD alone", #ptypes)
        end
        local gui = hud()
        if not gui then return false, "missing: the game's Link Party HUD (app.GUI020011) is not there now" end
        local what = string.format("cGUINetworkRequest.reqLinkPartySyncInvite(%s = the game's own Link Party HUD [read: "
            .. "the live app.GUI020011 in app.GUIManager, %s]), static, the game makes its own callback",
            ptypes[1]:get_full_name(), M.MENU_FROM)
        P.acting = true
        local ok, res = A6b:call(what, m, nil, { gui }, 1)
        P.acting = false
        return ok, res
    end

    bus:on("sync_left", function(ev)
        last_leave = { at = clock(), option = ev.option }
        if not active("relink_later") or active("relink") then return end
        if ev.option ~= resolved["PARTY_SYNC_OPTION.LEAVE_StoryEvent"] then return end
        -- Step 6 is off: tell the friends why their link dropped (step 6 does it when it is on).
        for _, p in pairs(app.link.peers) do
            if p.state == "compatible" then app.link:send(p, "RELINK", { st = own_stage() or -1 }) end
        end
    end)

    local function tick6b(now)
        local cur = linked_friends()
        if not lost then
            local gone = {}
            for h in pairs(linked) do
                if not cur[h] then gone[#gone + 1] = h end
            end
            linked = cur
            if #gone == 0 then return end
            lost = { at = now, hunters = gone, a6 = A6.calls, tries = 0 }
        end
        local missing = 0
        for _, h in ipairs(lost.hunters) do
            if not cur[h] then missing = missing + 1 end
        end
        if missing == 0 then
            if lost.sent then
                A6b:outcome(true, string.format("friends back in Environment Link %d s after the drop (try %d)",
                    math.floor(now - lost.at + 0.5), lost.tries))
                note6b("back in Environment Link by the game's own invite (step 6b)")
            elseif lost.source then
                note6b(string.format("back in Environment Link %d s after the drop, without 6b",
                    math.floor(now - lost.at + 0.5)))
            end
            lost, linked = nil, cur
            return
        end
        if not lost.source then
            local np = net_party()
            local kind, how = coop.drop_source({ leave = last_leave,
                story_event = resolved["PARTY_SYNC_OPTION.LEAVE_StoryEvent"],
                own_flag = feats.link_checks.on and field(np, "_IsLeaveStoryEvent") or nil,
                relink = last_relink() }, lost.at, M.DROP_WINDOW_S)
            if kind == "purpose" then
                note6b("Environment Link dropped: " .. how .. ": 6b does nothing, link by hand")
                lost = nil
                return
            end
            if not kind then
                -- A friend's word may come late (a stalled side channel delivers within Steam's timeout, about 10 s).
                if now - lost.at < M.DROP_WINDOW_S then return end
                note6b("Environment Link dropped and no story event was seen on this PC or from a friend: 6b does "
                    .. "nothing, link by hand")
                lost = nil
                return
            end
            lost.source = how
            -- Who invites is decided over everyone who was in Environment Link with this PC before the drop and can
            -- send the invite (own check, friends' heartbeat), so every PC picks the same one: over the dropped friends
            -- alone, each PC still linked with a lower ID would invite.
            local can = {}
            if P.can_invite() and app.self_hunter then can[1] = app.self_hunter end
            local function add(h)
                local p = coop.peer_by_hunter(app.link.peers, h)
                if p and p.remote_state and p.remote_state.i6 == true then can[#can + 1] = h end
            end
            for _, h in ipairs(lost.hunters) do add(h) end
            for h in pairs(cur) do add(h) end
            lost.inviter = coop.inviter(can) or false
            note6b(string.format("Environment Link dropped (%s); %s", how, not lost.inviter
                and "no PC can send the game's invite (step 6 off or stopped everywhere): link by hand"
                or lost.inviter == app.self_hunter and "this PC sends the game's invite when the game allows a link"
                or "a friend sends the invite"))
        end
        if not lost.inviter then return end
        if busy6() then return end
        local ok, why = act_gate("relink_later")
        if not ok then return once6b("gate:" .. why, "not re-linking by itself (" .. why .. "): " .. FALLBACK) end
        if lost.inviter ~= app.self_hunter then
            -- A friend invites: say when it is there (read only); step 6 accepts it if on, else the player does.
            local m = member_by_hunter(lost.inviter)
            local role, g
            if m then role, g = sync_invite(m) end
            if role and not lost.prompted then
                lost.prompted = true
                link_check("relink_later", g, rcall("Net_Party.getInviteSyncInfo", net_party(), g))
                note6b("your friend's Environment Link invite is here: press Y on the game's notice, then Yes")
            end
            return
        end
        if lost.sent then
            if now < lost.sent + M.LATER_WAIT_S then return end
            lost.sent = nil
            note6b(string.format("no friend back within %d s of the game's invite (they accept with Y on the "
                .. "game's notice)", M.LATER_WAIT_S))
        end
        if lost.tries >= M.LATER_TRIES then
            return once6b("tries", string.format("%d invites for this drop got no friend back: invite from the "
                .. "game's menu by hand; 6b tries again at the next drop", M.LATER_TRIES))
        end
        local allowed, safe = allowed_here(), P.safe()
        -- A dropped friend still in its own scene could miss the game's notice: their heartbeat says when it ends.
        local in_scene = 0
        for _, h in ipairs(lost.hunters) do
            local p = coop.peer_by_hunter(app.link.peers, h)
            if p and p.remote_state and p.remote_state.st == "cutscene" then in_scene = in_scene + 1 end
        end
        local said = string.format("allowed here: %s, safe moment: %s, friends still in a scene or conversation: %d",
            allowed == nil and "unknown" or tostring(allowed), safe == nil and "unknown" or tostring(safe), in_scene)
        if said ~= allowed_said then
            allowed_said = said
            log:info("relink_later: the game says Environment Link %s", said)
        end
        if not (allowed == true and safe == true) then
            lost.gap = true
            return
        end
        if in_scene > 0 and now - lost.at < M.SCENE_WAIT_S then return end
        if (lost.tries > 0 or A6.calls > lost.a6) and not lost.gap then
            return once6b("gap", "the last invite got no friend back; waiting for the next moment the game allows a "
                .. "link (it allows one now, so the same call now would be the same try)")
        end
        local okc, res = menu_invite()
        if not okc then
            if tostring(res):find("^missing: ") then return once6b("missing:" .. res, "cannot invite: " .. res) end
            note6b("could not send the game's invite (" .. tostring(res) .. "): " .. FALLBACK)
            lost = nil
            return
        end
        lost.tries, lost.gap, lost.sent = lost.tries + 1, false, now
        -- Friends with step 6 on accept it by themselves (their step 6 waits for this PC's invite).
        for _, h in ipairs(lost.hunters) do
            local p = coop.peer_by_hunter(app.link.peers, h)
            if p then app.link:send(p, "RELINK", { st = own_stage() or -1 }) end
        end
        note6b(string.format("sent the game's own Environment Link invite (try %d of %d, %d s after the drop); "
            .. "friends accept with Y or by step 6", lost.tries, M.LATER_TRIES, math.floor(now - lost.at + 0.5)))
    end

    -- Learning from a call made by hand: each argument matched to a role, saved as roles only.
    bus:on("hand_call", function(act, id, v, names, contexts)
        local part = act == "auto_accept" and "auto_accept" or "relink"
        if not active(part) then return end
        local call = M.CALLS[act][id]
        local tag = tag_of(part)
        local roles, why
        for _, ctx in ipairs(contexts) do
            roles, why = acts.learn(names, v, ctx)
            if roles then break end
        end
        if not roles then
            log:info("%s: your %s by hand went through %s: %s, so the mod cannot make that call; it stays by hand",
                tag, act == "relink_invite" and "invite" or "accept", call.label, why or "no Link Party member to match")
            if act == "auto_accept" and not P.learned.auto_accept then
                P.status.auto_accept = "cannot learn the accept: " .. call.label .. " got " .. tostring(why)
            end
            return
        end
        local old = P.learned[act]
        -- One hand accept can go through both step 5 calls: keep acceptInviteLinkPartyQuest if it was learned.
        if old and old.method == "NRM.acceptInviteLinkPartyQuest" and id ~= old.method then return end
        P.learned[act] = { method = id, args = roles, on = today() }
        save_learned()
        log:info("%s: learned from your %s by hand: %s; from the next one on the mod makes this call itself", tag,
            act == "relink_invite" and "invite" or "accept",
            (acts.describe(call.label, call.names, roles, nil):gsub(" %[%?%]", "")))
    end)

    -- Step 7 -----------------------------------------------------------------------------------------------------
    local A7 = P.acts.follow_story
    local function follow_gate()
        local pok, pwhy = party()
        return follow_story.gate({
            on = active("follow_story"), link_on = active("link") and app.link.enabled, hunter = app.self_hunter,
            test_characters = cfg:get("test_characters"), backup = app.net_status and app.net_status.backup,
            party_ok = pok, party_why = pwhy, own_story = app.story_point(),
        })
    end
    P.follow_gate = follow_gate

    -- One leader: only the PC with "leads" ticked sends its steps, and it never records a friend's.
    local function leads() return cfg:get("follow_lead") == true end
    P.leads = leads

    bus:on("own_step", function(kind, a, by_mod, seen)
        P.follow:own_step(kind, a)
        if a[1] and a[1] >= 0 then P.my_mission = a[1] end
        if by_mod or not active("follow_story") then return end
        local ok, why = follow_gate()
        if ok and not leads() then ok, why = false, "this PC follows; only the leader's PC sends" end
        if not ok then
            if kind ~= "objective_state" then
                log:info("follow: your game recorded %s %s; not sent (%s)", kind, args_text(a), why)
            end
            return
        end
        P.step_q = P.step_q + 1
        local ps = seen or app.story_point()
        local sent = 0
        for _, p in pairs(app.link.peers) do
            if p.state == "compatible"
                and app.link:send(p, "STORY_STEP", { q = P.step_q, k = kind, a = a, ps = ps }) then
                sent = sent + 1
            end
        end
        if kind ~= "objective_state" then -- states are many; sent quietly
            log:info("follow: your game recorded %s %s at story %d; step %d sent to %d friend(s)", kind, args_text(a),
                ps, P.step_q, sent)
        end
    end)

    bus:on("net_message", function(p, msg)
        if msg.t == "RELINK" then
            relink_seen[p.id] = { at = clock(), hunter = p.expected_hunter, peer = p }
            if not active("relink") or p.state ~= "compatible" then return end
            if dropped_at and dropped_at >= clock() - 10 then return end -- our own drop decides (relink_decide)
            local ok, why = act_gate("relink")
            if not ok then
                return note6(string.format("friend %s left Environment Link for a story event: not re-linking by "
                    .. "itself (%s): %s", p.log_id, why, FALLBACK))
            end
            return arm_accept({ p }, "friend " .. p.log_id .. " left Environment Link for a story event")
        end
        if msg.t == "OBJECTIVES" then
            P.world.peer_en[p.id] = { m = msg.d.m, en = msg.d.en, cl = msg.d.cl or {}, at = clock() }
            return
        end
        if msg.t ~= "STORY_STEP" then return end
        if not active("follow_story") then return end
        -- The leader's objective states are used only once step 7b is in use (your world did not follow).
        if msg.d.k == "objective_state" and not (P.world.states and active("follow_states")) then return end
        local ok, why = follow_gate()
        if ok and leads() then
            ok, why = false, "this PC leads the story: it never records a friend's steps"
        elseif ok and P.leader and P.leader ~= p.id then
            ok, why = false, "friend " .. tostring(P.leader_log) .. " leads already: one leader only"
        end
        if ok and not P.leader then P.leader, P.leader_log = p.id, p.log_id end
        local verdict, reason = P.follow:receive(p.id .. "/" .. tostring(msg.i), msg.d, app.story_point(), ok, why)
        log:info("follow: step %d from peer %s (%s %s at story %d): %s%s", msg.d.q, p.log_id, msg.d.k,
            args_text(msg.d.a), msg.d.ps, verdict, reason and (": " .. reason) or "")
    end)

    local function drop_steps(from, why)
        local n = P.follow:drop(from)
        if n > 0 then log:info("follow: %d queued step(s) dropped (%s), never applied", n, why) end
    end
    bus:on("peer_removed", function(p)
        drop_steps(p.id .. "/", "the friend left")
        if P.leader == p.id then P.leader = nil end
    end)
    bus:on("peer_state", function(p)
        if p.state ~= "compatible" then return drop_steps(p.id .. "/", "the friend is " .. p.state) end
        P.world.sent = nil -- someone joined or came back: the leader sends its objective lists again
    end)

    -- Records one leader step through the follower's own controller of that mission. Returns true if called.
    local function record(item)
        local s = item.step
        local from = util.short_id(item.from:match("^(.-)/"))
        local mission = s.a[1]
        local ctrl = rcall("MissionManager.getEnableMissionController", sdk.get_managed_singleton("app.MissionManager"),
            mission)
        if not ctrl then
            P.follow.stats.refused = P.follow.stats.refused + 1
            log:info("follow: step %s %s from peer %s not recorded: your game has no active mission %s (not in the "
                .. "same mission)", s.k, args_text(s.a), from, tostring(mission))
            return
        end
        if s.k == "objective_state" then return P.record_state(item, ctrl, from) end
        if s.k == "objective" and feats.world_check.on then
            local cleared = int_list(rcall("MissionController.getClearObjectiveList", ctrl))
            if cleared and follow_story.has(cleared, s.a[2]) then
                log:info("follow: step objective %s from peer %s not recorded: already cleared in your game",
                    args_text(s.a), from)
                return
            end
        end
        local m, args, what
        if s.k == "objective" then
            m, args = resolved["MissionController.setClearObjective"], { s.a[1], s.a[2], s.a[3] == 1 }
            what = string.format("MissionController.setClearObjective(mission = %d, objective = %d, Boolean = %s) "
                .. "[the leader's own game call, from peer %s], on your controller of mission %d [asked: "
                .. "MissionManager.getEnableMissionController]", s.a[1], s.a[2], tostring(s.a[3] == 1), from, mission)
        else
            m, args = resolved["MissionController.setMissionClear"], {}
            what = string.format("MissionController.setMissionClear() [the leader's own game call, from peer %s], on "
                .. "your controller of mission %d [asked: MissionManager.getEnableMissionController]", from, mission)
        end
        -- P1, read again just before the call: the story may have moved on while the step waited for a safe moment.
        local before = app.story_point()
        local c = follow_story.classify(before, s.ps)
        if c ~= "same" then
            P.follow.stats.refused = P.follow.stats.refused + 1
            log:info("follow: step %s %s from peer %s not recorded: your story point is %s now, the step was taken at %d%s",
                s.k, args_text(s.a), from, tostring(before), s.ps, c == "ahead" and ": never written (P1)" or "")
            return
        end
        P.acting = true
        local ok = A7:call(what, m, ctrl, args, #args)
        P.acting = false
        if not ok then
            P.follow.stopped = "a call failed: " .. tostring(A7.stopped)
            P.follow.queue = {}
            return
        end
        P.follow:own_step(s.k, s.a)
        local after = app.story_point()
        if not P.follow:check_progress(app.self_hunter, after) then
            A7:stop(P.follow.stopped)
            return
        end
        if s.k == "mission_clear" then
            -- The call alone does not show that the story moved: clear_check compares the two story points.
            log:info("follow: mission clear called; your story point %d before, %d right after; compared with the "
                .. "leader's for up to %d s", before, after, M.CLEAR_WAIT_S)
            P.world.check = nil
            P.world.clear = { from = item.from:match("^(.-)/"), before = before, deadline = clock() + M.CLEAR_WAIT_S }
            return
        end
        A7:outcome(true, string.format("recorded; your story point %d before, %d after", before, after))
        if feats.world_check.on then
            local now = clock()
            P.world.check = { from = item.from:match("^(.-)/"), mission = mission, ps = s.ps, objective = s.a[2],
                              at = now + M.WORLD_CHECK_S, deadline = now + M.WORLD_WAIT_S }
        end
    end

    -- Step 7b: one objective state through the follower's own controller, forward only (never WAIT, never back on an
    -- objective this PC cleared or has active). item.why says where the step came from.
    local A7b = P.acts.follow_states
    function P.record_state(item, ctrl, from)
        local s = item.step
        local st = { enable = resolved["OBJECTIVE_STATE.ENABLE"], skip = resolved["OBJECTIVE_STATE.SKIP"],
                     clear = resolved["OBJECTIVE_STATE.CLEAR"] }
        local enabled = int_list(rcall("MissionController.getEnableObjectiveIdList", ctrl))
        local cleared = int_list(rcall("MissionController.getClearObjectiveList", ctrl))
        local ok, why = false, "your objective lists could not be read"
        if enabled and cleared then ok, why = follow_story.forward_state(s.a[3], s.a[2], st, enabled, cleared) end
        if ok and follow_story.classify(app.story_point(), s.ps) ~= "same" then
            ok, why = false, string.format("your story point %d is not the leader's %d", app.story_point(), s.ps or -1)
        end
        if not ok then
            log:info("follow: state %s %s from peer %s not recorded: %s", enum_name("app.MissionController.OBJECTIVE_STATE",
                s.a[3]), args_text(s.a), from, why)
            return
        end
        local what = string.format("MissionController.setObjectiveState(objective = %d, state = %s) [%s, from peer %s], "
            .. "on your controller of mission %d [asked: MissionManager.getEnableMissionController] (step 7b)", s.a[2],
            enum_name("app.MissionController.OBJECTIVE_STATE", s.a[3]), item.why or "the leader's own game call", from,
            s.a[1])
        local before = app.story_point()
        P.acting = true
        local okc = A7b:call(what, resolved["MissionController.setObjectiveState"], ctrl, { s.a[2], s.a[3] }, 2)
        P.acting = false
        if not okc then return end
        P.follow:own_step(s.k, s.a)
        local after = app.story_point()
        if not P.follow:check_progress(app.self_hunter, after) then
            A7b:stop(P.follow.stopped)
            return
        end
        A7b:outcome(true, string.format("recorded; your story point %d before, %d after", before, after))
    end

    -- Step 7: your active objectives against the leader's, after a recorded step. Your world follows when everything the
    -- leader has active is active here too, or already cleared here (you are a step ahead). Something missing for longer
    -- than WORLD_WAIT_S = it did not follow: next way 7b (record what the leader has active, then its states); still
    -- missing after 7b = following stops for the session.
    -- An older objective still open here (you joined late, or your mission started after the leader's first steps) never
    -- stops following: if the leader cleared it, 7b clears it here too, once; else it stays yours to finish.
    local function world_check(now)
        local c = P.world.check
        if not c or now < c.at or #P.follow.queue > 0 or P.safe() ~= true then return end
        local theirs = P.world.peer_en[c.from]
        local ctrl = controller(c.mission)
        local mine = ctrl and int_list(rcall("MissionController.getEnableObjectiveIdList", ctrl))
        local comparable = theirs and theirs.m == c.mission and mine and now - theirs.at >= M.WORLD_STABLE_S
        local cleared = comparable and int_list(rcall("MissionController.getClearObjectiveList", ctrl)) or {}
        local missing = comparable and follow_story.missing(follow_story.missing(theirs.en, mine), cleared) or {}
        local older = comparable and follow_story.missing(mine, theirs.en) or {}
        local way = P.world.states and "step 7b: clears and states" or "step 7: objective clears alone"
        if comparable and #missing == 0 and #older == 0 then
            log:info("follow: world check: your world follows the leader's: active objectives %s match (%s)",
                args_text(mine), way)
            P.world.check = nil
            return
        end
        if now < c.deadline then return end
        P.world.check = nil
        if not comparable then
            log:info("follow: world check: could not compare (%s)", not ctrl and ("your game has no active mission "
                .. c.mission) or (not mine and "your active objectives could not be read")
                or "the leader sent no list for this mission")
            return
        end
        local from = util.short_id(c.from)
        local use_states = active("follow_states") and not A7b.stopped
        local function state(o, st, why)
            P.record_state({ step = { k = "objective_state", a = { c.mission, o, st }, ps = c.ps }, why = why }, ctrl, from)
        end
        local function again()
            P.world.check = { from = c.from, mission = c.mission, ps = c.ps, objective = c.objective,
                              at = now + M.WORLD_CHECK_S, deadline = now + M.WORLD_WAIT_S }
        end
        if #missing == 0 then
            local done = {}
            for _, o in ipairs(older) do
                local key = c.mission .. ":" .. o
                if follow_story.has(theirs.cl, o) and use_states and not P.world.older[key] then
                    P.world.older[key] = true -- one try each, never again this session
                    done[#done + 1] = o
                end
            end
            if #done > 0 then
                log:info("follow: world check: your world has what the leader has active %s; older objectives %s are still "
                    .. "open here and cleared at the leader's: clearing them too (step 7b)", args_text(theirs.en), args_text(done))
                for _, o in ipairs(done) do
                    state(o, resolved["OBJECTIVE_STATE.CLEAR"], "the leader's own list of cleared objectives")
                end
                return again()
            end
            log:info("follow: world check: your world follows the leader's: active objectives %s are there (%s)%s",
                args_text(theirs.en), way, #older > 0 and ("; open only here: " .. args_text(older) .. ", yours to finish") or "")
            return
        end
        local head = string.format("your world did not follow the leader's: your active objectives %s, the leader's %s",
            args_text(mine), args_text(theirs.en))
        if P.world.states or not use_states then
            local why = head .. (P.world.states and "; step 7b did not move it either" or "; step 7b is off")
            A7:stop(why)
            P.follow.stopped, P.follow.queue = why, {}
            log:error("follow: following is off for this session; the party regroups at the hunt (step 5)")
            return
        end
        P.world.states = true
        log:info("follow: world check: %s. Next way, step 7b: recording the cleared objective's state and the objectives "
            .. "the leader has active, then the leader's objective states", head)
        -- The objective the leader's recorded step cleared, if still active here, then what the leader has active.
        if follow_story.has(mine, c.objective) then
            state(c.objective, resolved["OBJECTIVE_STATE.CLEAR"], "the objective the leader's recorded step cleared")
        end
        for _, o in ipairs(missing) do state(o, resolved["OBJECTIVE_STATE.ENABLE"], "the leader's active objectives") end
        again()
    end

    -- Step 7, read only: did a recorded mission clear move this save's story as far as the leader's? If not, every later
    -- step would be refused as "behind" without a word why, so the panel says it (P.world.behind) until they match again.
    local function clear_check(now)
        local own = app.story_point()
        local function leader_story(id)
            local p = app.link.peers[id]
            return p and coop.peer_story(p)
        end
        local b = P.world.behind
        if b then
            local theirs = leader_story(b.from)
            if own >= 0 and theirs and own >= theirs then
                log:info("follow: your story point is %d, the leader's %d: the leader's steps are followed again", own, theirs)
                P.world.behind = nil
            end
        end
        local c = P.world.clear
        if not c or own < 0 then return end
        local theirs = leader_story(c.from)
        if theirs and own == theirs and own > c.before then
            log:info("follow: the game did it: the mission clear moved your story point from %d to %d, the same as the "
                .. "leader's", c.before, own)
            P.world.clear, P.world.behind = nil, nil
            return
        end
        if now < c.deadline then return end
        P.world.clear = nil
        if not theirs then
            log:info("follow: mission clear: your story point went from %d to %d; the leader's is not known", c.before, own)
        elseif own < theirs then
            P.world.behind = { from = c.from, text = string.format("the mission clear did not move your story as far as the "
                .. "leader's (yours %d, theirs %d): finish this mission yourself; until then the leader's steps are not "
                .. "recorded here, and the hunt (step 5) still works once you are at the same point", own, theirs) }
            log:warn("follow: %s", P.world.behind.text)
        else
            log:info("follow: mission clear: your story point went from %d to %d, the leader's is %d", c.before, own, theirs)
        end
    end

    -- Step 7: this PC's active and cleared objectives of its mission, sent to the friends whenever they change (world
    -- check).
    local function send_objectives()
        local mission = P.my_mission
        local ctrl = mission and controller(mission)
        local en = ctrl and int_list(rcall("MissionController.getEnableObjectiveIdList", ctrl))
        if not en then return end
        local cl = int_list(rcall("MissionController.getClearObjectiveList", ctrl)) or {}
        local key = mission .. ":" .. table.concat(en, ",") .. ":" .. table.concat(cl, ",")
        if key == P.world.sent then return end
        P.world.sent = key
        for _, p in pairs(app.link.peers) do
            if p.state == "compatible" then
                app.link:send(p, "OBJECTIVES", { m = mission, en = json.array(en), cl = json.array(cl) })
            end
        end
    end

    local was_stopped
    local function follow_tick()
        if not active("follow_story") then
            drop_steps(nil, "switched off")
            P.status.follow_story = "off"
            return
        end
        -- P1 watch (only while the part is on: switching characters with it on stops it until the game restarts).
        if not P.follow:check_progress(app.self_hunter, app.story_point()) and not was_stopped then
            was_stopped = true
            log:error("follow: %s; following is off for this session", P.follow.stopped)
        end
        local ok, why = follow_gate()
        P.status.follow_story = P.follow.stopped and ("stopped: " .. P.follow.stopped)
            or (P.world.behind and "behind: " .. P.world.behind.text)
            or (ok and leads() and string.format("ready, leads: sends your story steps (%d sent), records none", P.step_q))
            or (ok and string.format("ready, acts at safe moments (%d queued, %d recorded, %d refused)",
                #P.follow.queue, A7.calls, P.follow.stats.refused) or ("refused: " .. why))
        if ok and not leads() then P.follow:drain(P.safe(), record) end
        -- World check: the leader sends its active objectives, a follower compares its own after a recorded step.
        if ok and feats.world_check.on then
            if leads() then send_objectives() else world_check(clock()) end
        end
        if ok and not leads() then clear_check(clock()) end
    end

    -- Step 4 (read only): the methods steps 5 to 7 need, from REFramework's type database, once per start or switch-on.
    local sig_done = false
    local function signatures_once()
        if not active("signatures") then
            sig_done, P.status.signatures = false, "off"
            return
        end
        if sig_done then return end
        sig_done = true
        local ok, lines, summary = pcall(signatures.read, sdk)
        local okf, fh = false, nil
        if ok then okf, fh = pcall(env.io.open, M.SIGNATURES_FILE, "w") end
        if ok and okf and fh then
            fh:write(table.concat(lines, "\n"), "\n")
            fh:close()
            P.status.signatures = "written: " .. summary
            log:info("signatures: %s, in logs/signatures.log", summary)
        else
            P.status.signatures = "failed: " .. (ok and "cannot write logs/signatures.log" or tostring(lines))
            log:error("signatures: %s", P.status.signatures)
        end
    end

    -- What each act does by itself, said once when it is switched on (an unattended start reads these lines).
    local function armed_text(name)
        if not feats.acts.on and name ~= "follow_story" and name ~= "follow_states" and name ~= "join_pause"
            and name ~= "join_host" then
            return "acts unavailable: " .. tostring(feats.acts.reason)
        end
        if name == "auto_accept" then
            local r = P.learned.auto_accept
            return r and ("acts by itself with the accept call learned on " .. tostring(r.on) .. " ("
                .. M.CALLS.auto_accept[r.method].label .. ")")
                or "acts by itself once the accept call is learned: the first invite is accepted by hand"
        elseif name == "relink" then
            return "acts by itself: invite and accept " .. ((P.learned.relink_invite or P.learned.relink_accept)
                and "partly learned by hand, the rest " or "") .. "as " .. acts.SCRIPT .. " makes them"
        elseif name == "relink_later" then
            return "after a story drop, the lowest hunter ID sends the game's own Environment Link invite at the next "
                .. "moment the game allows a link (up to " .. M.LATER_TRIES .. " per drop); friends accept with Y or "
                .. "by step 6"
        elseif name == "follow_states" then
            return "if a recorded step does not move your world, records the leader's active objectives and then its "
                .. "objective states, forward only"
        elseif name == "join_pause" then
            return "leaves the Link Party list alone while this PC joins Environment Link or a session, and 5 s after"
        elseif name == "join_host" then
            return "leaves the Link Party list alone from the game's event that a member joined until 5 s after it"
        end
        if leads() then return "leads: sends this PC's story steps to the friends, records none" end
        return "acts by itself at safe moments through the game's own story routines, forward only"
    end

    local last_switch = {}
    app.sched:every("parts", 1.0, function(now)
        link_summary()
        probe_sync()
        signatures_once()
        for _, name in ipairs({ "join_pause", "join_host", "auto_accept", "relink", "relink_later", "follow_story", "follow_states" }) do
            local on = active(name) == true
            if last_switch[name] ~= on then
                last_switch[name] = on
                local tag = tag_of(name)
                if not available(name) then
                    local f = feats[missing_feature(name) or name]
                    P.status[name] = "unavailable: " .. tostring(f and f.reason or "party or story feature off")
                    if cfg:get("part_" .. name) then log:warn("%s: %s", tag, P.status[name]) end
                else
                    P.status[name] = on and ("on, " .. armed_text(name) .. "; nothing seen yet") or "off"
                    log:info("%s: %s", tag, on and ("on, " .. armed_text(name)) or "off")
                end
            end
            if on then ensure_hooks(name) end
        end
    end)
    -- Every step on its own task: the scheduler switches a task off after 5 faults, and a fault in step 6 or 7 must
    -- never take the hunt (step 5) with it. All wait during a hold (P.join_wait, also in main.lua).
    local function step(name, tick, off)
        app.sched:every("step " .. name, 1.0, function(now)
            if not active(name) then off() elseif not (join or host) then tick(now) end
        end)
    end
    step("auto_accept", tick5, function() pending, accepting = nil, nil end)
    step("relink", tick6, function() awaiting, linking = nil, nil end)
    step("relink_later", tick6b, function() lost, linked = nil, {} end)
    step("follow_story", follow_tick, follow_tick)
    -- The leader's story point each frame, for the steps its game records in the next one (follow_story hooks).
    app.sched:on_frame("story seen", function()
        P.story_seen = leads() and active("follow_story") and app.story_point() or nil
    end)

    function P.set_lead(on)
        cfg:set("follow_lead", on)
        cfg:save()
        log:info("follow: this PC %s", on and "leads the story: sends its steps, records none"
            or "follows: records the leader's steps")
    end

    function P.set(name, on)
        cfg:set("part_" .. name, on)
        cfg:save()
        if name == "link" then app.link:set_enabled(on and cfg:get("enabled"), "kill_switch") end
    end

    function P.mark_test_character(on)
        local hunter = app.self_hunter
        if not hunter then return false end
        local list = {}
        for _, h in ipairs(cfg:get("test_characters") or {}) do
            if h ~= hunter then list[#list + 1] = h end
        end
        if on then
            if #list >= 3 then table.remove(list, 1) end
            list[#list + 1] = hunter
        end
        cfg:set("test_characters", list)
        cfg:save()
        log:info("follow: this character is %s", on and "marked as a test character" or "no longer a test character")
        return true
    end

    return P
end

return M
