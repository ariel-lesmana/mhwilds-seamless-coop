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

M.ORDER = { "link", "probe", "signatures", "auto_accept", "relink", "follow_story" }
M.SIGNATURES_FILE = "seamless_coop/logs/signatures.log"
M.LEARNED_FILE = "seamless_coop/learned.json"

M.LABELS = {
    link = "Step 3: find and check modded friends",
    probe = "Step 4: research probe (writes a trace)",
    signatures = "Step 4: list the game calls steps 5 to 7 need (read only, once per start)",
    auto_accept = "Step 5: join the leader's hunt by itself",
    relink = "Step 6: stay linked through the story by itself",
    follow_story = "Step 7: follow the leader's story by itself (test characters only)",
}
M.LEAD_LABEL = "Step 7: this PC leads the story (sends its steps, never records a friend's; tick on one PC only)"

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
                         follow_story = acts.act("follow", log) } }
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

    local function available(name)
        if name == "link" or name == "signatures" then return true end
        if name == "probe" then return env.get_probe and env.get_probe() ~= nil end
        return app.party ~= nil and app.story ~= nil and feats[name] and feats[name].on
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
    local function nm_field(id)
        local nm = sdk.get_managed_singleton("app.NetworkManager")
        local f = resolved[id]
        if not nm or not f then return nil end
        local ok, v = pcall(f.get_data, f, nm)
        return ok and v or nil
    end
    local function net_party() return nm_field("NetworkManager._Party") end
    local function nrm() return nm_field("NetworkManager._RequestManager") end
    local function field(obj, name)
        if obj == nil then return nil end
        local ok, v = pcall(obj.get_field, obj, name)
        return ok and v or nil
    end
    -- A member's two IDs as the game's Guid values, by role.
    local function ids_of(ui)
        return { ["inviter.hunter"] = rcall("Net_UserInfo.get_HunterId", ui),
                 ["inviter.user"] = rcall("Net_UserInfo.get_UserId", ui) }
    end
    local function id_texts(ids)
        local out = {}
        for role, g in pairs(ids) do out[role] = sdk_env.guid_to_string(g) end
        return out
    end
    local function own_stage()
        local me = self_member()
        local v = me and math.tointeger(rcall("Net_UserInfo.get_FieldId", me.ui))
        if v and v >= 0 then return v end
        return nil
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
    local function act_gate(name)
        if not feats.acts.on then return false, "acts unavailable: " .. tostring(feats.acts.reason) end
        if P.acts[name].stopped then return false, "stopped for this session: " .. P.acts[name].stopped end
        if not app.self_hunter then return false, "character not known yet (join a Link Party)" end
        if not follow_story.is_test_character(cfg:get("test_characters"), app.self_hunter) then
            return false, "not marked as a test character"
        end
        if not follow_story.backup_confirmed(app.net_status and app.net_status.backup) then
            return false, "this launch's save backup is not confirmed on disk"
        end
        return party()
    end
    P.act_gate = act_gate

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
                local ids = ids_of(m.ui)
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
                local hunter = v[1] and sdk_env.guid_to_string(rcall("Net_UserInfo.get_HunterId", v[1]))
                bus:post("quest_invite", { hunter = hunter, mission = v[2], ui = v[1] or nil })
            end },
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
        follow_story = {
            { id = "MissionController.setClearObjective", fn = function(v)
                bus:post("own_step", "objective", ints(v), P.acting)
            end },
            { id = "MissionController.setMissionClear", fn = function(_, this)
                local mission = this and math.tointeger(rcall("MissionController.get_ParentMissionID", this))
                bus:post("own_step", "mission_clear", ints({ mission }), P.acting)
            end },
        },
    }
    local entry_params = {}
    for _, e in ipairs(app.registry.entries) do entry_params[e.id] = e.params end

    local function tag_of(name) return name == "follow_story" and "follow" or name end

    local function ensure_hooks(name)
        if P.hooked[name] or not HOOKS[name] then return end
        P.hooked[name] = true
        for _, h in ipairs(HOOKS[name]) do
            if resolved[h.id] then
                local ok, sig = watch.install(sdk, resolved[h.id], entry_params[h.id], h.fn)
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
    local recent = {}   -- invites of the last 2 minutes (for learning from an accept by hand)
    local pending       -- one invite waiting for a safe moment
    local accepting     -- the accept the game is answering: { g, mission, who, until }
    local function note5(text, inv)
        P.status.auto_accept = string.format("last invite (mission %s): %s", tostring(inv.mission), text)
        log:info("auto_accept: invite from %s for mission %s: %s", who(inv.hunter), tostring(inv.mission), text)
    end

    local function accept_now(inv)
        local m = member_by_hunter(inv.hunter)
        local ids = ids_of(m and m.ui or inv.ui)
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
        inv.at = clock()
        recent[#recent + 1] = inv
        while #recent > 4 or (recent[1] and recent[1].at < inv.at - 120) do table.remove(recent, 1) end
        handle_invite(inv)
    end)

    local function tick5(now)
        if accepting then
            local still = rcall("Net_Party.isRecvInviteQuest", net_party(), accepting.g)
            local me = self_member()
            local in_quest = me and rcall("Net_UserInfo.get_IsQuest", me.ui)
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
    local function note6(text)
        P.status.relink = text
        log:info("relink: %s", text)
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
            end, { empty_guid = from, ["self.stage"] = "read from your game (Net_UserInfo.get_FieldId)" })
        if not ok then
            note6("could not invite the party back (" .. tostring(res) .. "): " .. FALLBACK)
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
                P.status.relink = "stopped for this session: " .. tostring(A6.stopped) .. "; " .. FALLBACK
                linking = nil
            end
            return
        end
        if not awaiting then return end
        if now >= awaiting.deadline then
            note6(string.format("no Environment Link invite from friend(s) %s within %d s: %s", log_ids(awaiting.peers),
                M.RELINK_WAIT_S, FALLBACK))
            awaiting = nil
            return
        end
        if P.safe() == false then return end
        local np = net_party()
        local peer, ids, role, how
        for _, q in ipairs(awaiting.peers) do
            local m = member_by_hunter(q.expected_hunter)
            if m then
                ids = ids_of(m.ui)
                role, how = acts.ask_one(ids, { "inviter.hunter", "inviter.user" }, function(g)
                    return rcall("Net_Party.isRecvInviteSync", np, g)
                end, "the game's isRecvInviteSync")
                if role then peer = q break end
            end
        end
        if not peer then return end -- no invite there yet: keep waiting quietly
        local g = ids[role]
        local info = rcall("Net_Party.getInviteSyncInfo", np, g)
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
            note6("did not accept " .. peer.log_id .. "'s invite (" .. tostring(res) .. "): " .. FALLBACK)
            return
        end
        linking = { kind = "accept", deadline = now + M.ACCEPT_CHECK_S }
        P.status.relink = "accepted " .. peer.log_id .. "'s Environment Link invite; waiting for the game"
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

    bus:on("own_step", function(kind, a, by_mod)
        P.follow:own_step(kind, a)
        if by_mod or not active("follow_story") then return end
        local ok, why = follow_gate()
        if ok and not leads() then ok, why = false, "this PC follows; only the leader's PC sends" end
        if not ok then
            log:info("follow: your game recorded %s %s; not sent (%s)", kind, args_text(a), why)
            return
        end
        P.step_q = P.step_q + 1
        local sent = 0
        for _, p in pairs(app.link.peers) do
            if p.state == "compatible"
                and app.link:send(p, "STORY_STEP", { q = P.step_q, k = kind, a = a, ps = app.story_point() }) then
                sent = sent + 1
            end
        end
        log:info("follow: your game recorded %s %s at story %d; step %d sent to %d friend(s)", kind, args_text(a),
            app.story_point(), P.step_q, sent)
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
        if msg.t ~= "STORY_STEP" then return end
        if not active("follow_story") then return end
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
        if p.state ~= "compatible" then drop_steps(p.id .. "/", "the friend is " .. p.state) end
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
        A7:outcome(true, string.format("recorded; your story point %d before, %d after", before, after))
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
            or (ok and leads() and string.format("ready, leads: sends your story steps (%d sent), records none", P.step_q))
            or (ok and string.format("ready, acts at safe moments (%d queued, %d recorded, %d refused)",
                #P.follow.queue, A7.calls, P.follow.stats.refused) or ("refused: " .. why))
        if ok and not leads() then P.follow:drain(P.safe(), record) end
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
        if not feats.acts.on and name ~= "follow_story" then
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
        end
        if leads() then return "leads: sends this PC's story steps to the friends, records none" end
        return "acts by itself at safe moments through the game's own story routines, forward only"
    end

    local last_switch = {}
    app.sched:every("parts", 1.0, function(now)
        link_summary()
        probe_sync()
        signatures_once()
        for _, name in ipairs({ "auto_accept", "relink", "follow_story" }) do
            local on = active(name) == true
            if last_switch[name] ~= on then
                last_switch[name] = on
                local tag = tag_of(name)
                if not available(name) then
                    local f = feats[name]
                    P.status[name] = "unavailable: " .. tostring(f and f.reason or "party or story feature off")
                    if cfg:get("part_" .. name) then log:warn("%s: %s", tag, P.status[name]) end
                else
                    P.status[name] = on and ("on, " .. armed_text(name) .. "; nothing seen yet") or "off"
                    log:info("%s: %s", tag, on and ("on, " .. armed_text(name)) or "off")
                end
            end
            if on then ensure_hooks(name) end
        end
        if active("auto_accept") then tick5(now) else pending, accepting = nil, nil end
        if active("relink") then tick6(now) else awaiting, linking = nil, nil end
        follow_tick()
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
