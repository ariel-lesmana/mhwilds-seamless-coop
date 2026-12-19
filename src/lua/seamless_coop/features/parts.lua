-- The M2 test parts (docs/testing/m2-test-build.md): steps 3 to 7, each with its own switch (config part_<name>) and
-- its own log lines ("link:", "probe:", "signatures:", "auto_accept:", "relink:", "follow:"). Steps 5 to 7 watch what the game does
-- and log what the mod would do. Their acts stay locked (M.LOCKED) until a test log shows the game call each needs:
-- no game routine is called with arguments nobody has seen yet.
local coop = require("seamless_coop.features.coop")
local follow_story = require("seamless_coop.features.follow_story")
local watch = require("seamless_coop.game.watch")
local sdk_env = require("seamless_coop.game.sdk_env")
local json = require("seamless_coop.core.json")
local util = require("seamless_coop.core.util")
local signatures = require("seamless_coop.game.signatures")

local M = {}

M.ORDER = { "link", "probe", "signatures", "auto_accept", "relink", "follow_story" }
M.SIGNATURES_FILE = "seamless_coop/logs/signatures.log"

M.LABELS = {
    link = "Step 3: find and check modded friends",
    probe = "Step 4: research probe (writes a trace)",
    signatures = "Step 4: list the game calls steps 5 to 7 need (read only, once per start)",
    auto_accept = "Step 5: join the leader's hunt (watch only)",
    relink = "Step 6: stay linked through the story (watch only)",
    follow_story = "Step 7: follow the leader's story (watch only)",
}

-- What each locked act still needs, and the log that unlocks it.
M.LOCKED = {
    auto_accept = "the accept call: rung 4 log of a friend accepting the leader's hunt invite by hand",
    relink = "the invite and accept calls: rung 4 log of Environment Link made by hand, from both PCs",
    follow_story = "the recording calls: rung 4 log of setClearObjective and setMissionClear with their "
        .. "arguments, then one step replayed on one test character (E5)",
}

local MAX_ARGS = 8

local function ints(values)
    local a = json.array({})
    for i = 1, math.min(#values, MAX_ARGS) do a[i] = math.type(values[i]) == "integer" and values[i] or -1 end
    return a
end

local function args_text(a) return "(" .. table.concat(a or {}, ", ") .. ")" end

function M.start(app, env)
    local cfg, log, bus, sdk = app.cfg, app.log, app.bus, env.sdk
    local resolved, feats = app.report.resolved, app.decision.features
    local P = { status = {}, hooked = {}, follow = follow_story.new(), step_q = 0 }
    app.parts = P

    local function available(name)
        if name == "link" or name == "signatures" then return true end
        if name == "probe" then return env.get_probe and env.get_probe() ~= nil end
        return app.party ~= nil and app.story ~= nil and feats[name] and feats[name].on
    end
    local function active(name) return cfg:get("enabled") and cfg:get("part_" .. name) and available(name) end
    P.available, P.active = available, active

    local function members() return app.members or {} end
    local function party() return coop.party_check(members(), app.link.peers) end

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

    -- Hooks are installed the first time a part is switched on (a hook can't be removed: switched off, it ignores).
    local HOOKS = {
        auto_accept = { { id = "Net_Party.addQuestInviteNotify", fn = function(v)
            local get = resolved["Net_UserInfo.get_HunterId"]
            local hunter = v[1] and get and sdk_env.guid_to_string(get:call(v[1]))
            bus:post("quest_invite", { hunter = hunter, mission = v[2] })
        end } },
        relink = { { id = "Net_Party.leaveLinkPartySync", fn = function(v)
            bus:post("sync_left", { option = v[2] })
        end } },
        follow_story = {
            { id = "MissionController.setClearObjective", fn = function(v) bus:post("own_step", "objective", ints(v)) end },
            { id = "MissionController.setMissionClear", fn = function(v) bus:post("own_step", "mission_clear", ints(v)) end },
        },
    }
    local entry_params = {}
    for _, e in ipairs(app.registry.entries) do entry_params[e.id] = e.params end

    local function ensure_hooks(name)
        if P.hooked[name] or not HOOKS[name] then return end
        P.hooked[name] = true
        for _, h in ipairs(HOOKS[name]) do
            local ok, sig = watch.install(sdk, resolved[h.id], entry_params[h.id], h.fn)
            if ok then
                log:info("%s: watching %s", name == "follow_story" and "follow" or name, sig)
            else
                P.status[name] = "cannot watch the game: " .. tostring(sig)
                log:error("%s: cannot watch %s: %s", name == "follow_story" and "follow" or name, h.id, tostring(sig))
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

    -- Step 5
    bus:on("quest_invite", function(inv)
        if not active("auto_accept") then return end
        local p = coop.peer_by_hunter(app.link.peers, inv.hunter)
        local who = p and ("peer " .. p.log_id) or "a member without the mod"
        local verdict, why = coop.decide_invite({ members = members(), peers = app.link.peers,
            own_story = app.story_point(), safe = P.safe() }, inv)
        local text
        if verdict == "accept" then
            text = "would accept now" .. (why and (" (" .. why .. ")") or "") .. "; the act is locked, accept by hand"
        elseif verdict == "wait" then
            text = "would accept after the conversation or cutscene; the act is locked, accept by hand"
        else
            text = "would not accept: " .. why
        end
        P.status.auto_accept = string.format("last invite (mission %s): %s", tostring(inv.mission), text)
        log:info("auto_accept: invite from %s for mission %s: %s", who, tostring(inv.mission), text)
    end)

    -- Step 6
    bus:on("sync_left", function(ev)
        if not active("relink") then return end
        local verdict, why = coop.decide_sync_left({ members = members(), peers = app.link.peers,
            story_event = resolved["PARTY_SYNC_OPTION.LEAVE_StoryEvent"] }, ev.option)
        local text
        if verdict == "relink" then
            text = "would re-link now; the act is locked, so the party regroups at the hunt (M1)"
        elseif verdict == "fallback" then
            text = "no re-link (" .. why .. "): the party regroups at the hunt (M1)"
        else
            text = why .. ": nothing to do"
        end
        P.status.relink = "last time the game left Environment Link: " .. text
        log:info("relink: the game left Environment Link (option %s): %s", tostring(ev.option), text)
    end)

    -- Step 7
    local function follow_gate()
        local pok, pwhy = party()
        return follow_story.gate({
            on = active("follow_story"), link_on = active("link") and app.link.enabled, hunter = app.self_hunter,
            test_characters = cfg:get("test_characters"), backup = app.net_status and app.net_status.backup,
            party_ok = pok, party_why = pwhy, own_story = app.story_point(),
        })
    end
    P.follow_gate = follow_gate

    bus:on("own_step", function(kind, a)
        P.follow:own_step(kind, a)
        if not active("follow_story") then return end
        local ok, why = follow_gate()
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
        if msg.t ~= "STORY_STEP" then return end
        if not active("follow_story") then return end
        local ok, why = follow_gate()
        local verdict, reason = P.follow:receive(p.id .. "/" .. tostring(msg.i), msg.d, app.story_point(), ok, why)
        log:info("follow: step %d from peer %s (%s %s at story %d): %s%s", msg.d.q, p.log_id, msg.d.k,
            args_text(msg.d.a), msg.d.ps, verdict, reason and (": " .. reason) or "")
    end)

    local function drop_steps(from, why)
        local n = P.follow:drop(from)
        if n > 0 then log:info("follow: %d queued step(s) dropped (%s), never applied", n, why) end
    end
    bus:on("peer_removed", function(p) drop_steps(p.id .. "/", "the friend left") end)
    bus:on("peer_state", function(p)
        if p.state ~= "compatible" then drop_steps(p.id .. "/", "the friend is " .. p.state) end
    end)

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
            or (ok and string.format("ready, watch only (%d queued, %d would have been recorded, %d refused)",
                #P.follow.queue, P.follow.stats.applied, P.follow.stats.refused) or ("refused: " .. why))
        P.follow:drain(P.safe(), function(item)
            log:info("follow: would record %s %s from peer %s now, at a safe moment; the act is locked",
                item.step.k, args_text(item.step.a), util.short_id(item.from:match("^(.-)/")))
        end)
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

    local last_switch = {}
    app.sched:every("parts", 1.0, function()
        link_summary()
        probe_sync()
        signatures_once()
        for _, name in ipairs({ "auto_accept", "relink", "follow_story" }) do
            local on = active(name) == true
            if last_switch[name] ~= on then
                last_switch[name] = on
                local tag = name == "follow_story" and "follow" or name
                if not available(name) then
                    local f = feats[name]
                    P.status[name] = "unavailable: " .. tostring(f and f.reason or "party or story feature off")
                    if cfg:get("part_" .. name) then log:warn("%s: %s", tag, P.status[name]) end
                else
                    P.status[name] = on and "on, watch only: nothing seen yet" or "off"
                    log:info("%s: %s", tag, on and "on (watch only)" or "off")
                end
            end
            if on then ensure_hooks(name) end
        end
        follow_tick()
    end)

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
