-- Two, three and four booted copies of the mod against each other through "Forest Findings" (Chapter 1-3) on one
-- shared fake world: one Link Party, one Environment Link session, one side channel between the PCs whose messages
-- can come late, twice, never, or stall, and players who join late, restart the game, are behind or ahead. Each PC has
-- its own fake game, config, learned.json and log, as on four real PCs; only the world between them is shared.
-- The fake game does what each call is named for. Whether the real game does is what only real PCs can show.
local t = require("lib.t")
local fakes = require("fakes.reframework")

local MISSION = 1080                    -- "Forest Findings"
local START, HUNT, CLEARED = 250, 300, 350 -- story points: at the start, after the hunt's accept, after the clear
local LEAVE_STORY = { 0, {}, 1, 1 }     -- leaveLinkPartySync(Boolean, PARTY_SYNC_OPTION.LEAVE_StoryEvent)
local STEAM_TIMEOUT_S = 10              -- Steam drops what a stalled session could not deliver after about this long
local NAMES = { "Ann", "Bob", "Cid", "Dee" } -- Ann has the lowest hunter ID, Dee the highest
local NRM = "app.NetworkRequestManager"
local ACCEPT_SIG = "acceptInviteLinkPartyQuest(System.Guid, System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>)"
local SYNC_SIG = "acceptInviteLinkPartySync(System.Guid, System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>, "
    .. "System.String, System.Boolean)"
local ACCEPT_QUEST = { method = "NRM.acceptInviteLinkPartyQuest", args = { "inviter.hunter", "none" }, on = "2026-12-21" }

local function lcg(seed)
    local s = seed or 7
    return function()
        s = (1103515245 * s + 12345) % 2147483648
        return s / 2147483648
    end
end

-- opts: n (players), leader (index, default 1 = Ann, the lowest hunter ID), story = { [i] = start point },
-- late = { [i] = true } (not in the Link Party at first), learned = true (step 5 learned on an earlier evening),
-- faults = { latency, jitter, drop (unreliable only), dup }, y_after (s before a player presses Y), seed,
-- no6b = { [i] = true } (step 6 off on that PC).
local function world(opts)
    local W = { c = t.clock(10), pcs = {}, by_id = {}, queue = {}, sent = 0, stalls = {}, last_rel = {}, session = {},
                timers = {}, faults = opts.faults or {}, rand = lcg(opts.seed), y_after = opts.y_after or 4 }
    local now = W.c.fn
    W.leader = opts.leader or 1

    local function view_of(P)
        return { valid = true, self = false, hunter = P.hunter, user = P.user, name = P.name, pl_name = P.name .. "Hunter",
                 platform = 5, index = P.i - 1, progress = START, sync = false, stage = 4, in_quest = false }
    end

    function W.at(delay, fn) W.timers[#W.timers + 1] = { at = now() + delay, fn = fn } end

    -- The side channel --------------------------------------------------------------------------------------------
    local function pair(a, b) return a < b and (a .. "|" .. b) or (b .. "|" .. a) end
    local function stall_of(a, b)
        local s = W.stalls[pair(a, b)]
        if s and now() < s.till then return s end
        return nil
    end
    function W.stall(i, j, seconds)
        W.stalls[pair(W.pcs[i].id, W.pcs[j].id)] = { from = now(), till = now() + seconds }
    end
    local function push(m)
        W.sent = W.sent + 1
        m.n = W.sent
        W.queue[#W.queue + 1] = m
    end
    function W.send(P, to, data, reliable)
        local Q = W.by_id[to]
        if not Q then return false, "no route" end
        local f = W.faults
        if not reliable and f.drop and W.rand() < f.drop then return true end
        local at = now() + (f.latency or 0.08) + (f.jitter or 0) * W.rand()
        local key = P.id .. ">" .. to
        if reliable then
            at = math.max(at, W.last_rel[key] or 0)
            W.last_rel[key] = at
        end
        push({ from = P.id, to = to, data = data, at = at })
        if f.dup and W.rand() < f.dup then push({ from = P.id, to = to, data = data, at = at + 0.3 }) end
        return true
    end
    function W.poll(P, max)
        local due, kept = {}, {}
        for _, m in ipairs(W.queue) do
            local s = m.to == P.id and stall_of(m.from, m.to)
            if s and s.till - s.from > STEAM_TIMEOUT_S then
                -- lost: the session gave up while the link stalled
            elseif m.to == P.id and m.at <= now() and not s and #due < (max or 64) then
                due[#due + 1] = m
            else
                kept[#kept + 1] = m
            end
        end
        W.queue = kept
        table.sort(due, function(a, b) return a.at == b.at and a.n < b.n or a.at < b.at end)
        local out = {}
        for i, m in ipairs(due) do out[i] = { from = m.from, data = m.data } end
        return out
    end

    -- The game world: Link Party list, Environment Link session, invites ------------------------------------------
    local function in_session(i)
        local n = 0
        for j in pairs(W.session) do
            if W.pcs[j].in_party then n = n + 1 end
        end
        return W.session[i] and n >= 2
    end
    function W.refresh()
        for _, P in ipairs(W.pcs) do
            local list = {}
            if P.in_party then
                for _, Q in ipairs(W.pcs) do
                    if Q.in_party then
                        local v = P.views[Q.i]
                        v.sync, v.in_quest, v.progress = in_session(Q.i) == true, Q.in_quest, Q.game.progress
                        list[#list + 1] = v
                    end
                end
            end
            P.game.members = list
        end
    end
    -- The game's own menu invite from PC i ("invite my Link Party to my environment").
    function W.menu_invite(i)
        local P = W.pcs[i]
        W.session[i] = true
        for _, Q in ipairs(W.pcs) do
            if Q ~= P and Q.in_party and not W.session[Q.i] then
                Q.game.sync_invites[fakes.gtext(P.hunter)] = { password = "pw-secret-" .. i, stage = 4,
                    host = P.game.progress, at = now(), from = i, guid = P.hunter }
            end
        end
    end
    -- A player presses Y on the game's notice, then Yes: the game's own accept, through its hook.
    function W.press_y(Q, inv)
        local nrm = Q.game.singletons["app.NetworkManager"].fields._RequestManager
        Q.game.sdk.find_type_definition(NRM):get_method(SYNC_SIG):call(nrm, inv.guid, nil, inv.password, false)
    end
    local function fire(P, name, args)
        if P.running and P.game.sdk.hooks[name] then P.game.sdk.fire(name, args) end
    end
    -- The leader's game accepts the story hunt at the gate and invites the Link Party (its story moves on at once).
    function W.hunt()
        local L = W.pcs[W.leader]
        L.in_quest, L.game.progress = true, HUNT
        for _, Q in ipairs(W.pcs) do
            if Q ~= L and Q.in_party then
                Q.game.quest_invites[fakes.gtext(L.hunter)] = { mission = MISSION, quest = {} }
                fire(Q, "addQuestInviteNotify", { 0, {}, Q.views[L.i], MISSION })
            end
        end
    end
    function W.cancel_hunt()
        local L = W.pcs[W.leader]
        for _, Q in ipairs(W.pcs) do Q.game.quest_invites[fakes.gtext(L.hunter)] = nil end
    end
    function W.accept_hunt_by_hand(i)
        local Q, L = W.pcs[i], W.pcs[W.leader]
        local nrm = Q.game.singletons["app.NetworkManager"].fields._RequestManager
        Q.game.sdk.find_type_definition(NRM):get_method(ACCEPT_SIG):call(nrm, L.hunter, nil)
    end
    -- The leader plays: its own game records an objective / the mission clear (through the hooks, as the game does).
    function W.play(o)
        local L = W.pcs[W.leader]
        L.game.sdk.find_type_definition("app.MissionController"):get_method("setClearObjective")
            :call(L.game.controllers[MISSION], MISSION, o, true)
    end
    function W.clear()
        local L = W.pcs[W.leader]
        L.game.sdk.find_type_definition("app.MissionController"):get_method("setMissionClear")
            :call(L.game.controllers[MISSION])
    end
    -- A story event on these PCs: their game leaves Environment Link, a scene plays, Environment Link is not allowed
    -- until `scene` s later.
    function W.story_drop(list, scene)
        for _, i in ipairs(list) do
            local P = W.pcs[i]
            W.session[i] = nil
            P.game.cutscene, P.game.can_sync = true, false
            fire(P, fakes.LEAVE_SYNC, LEAVE_STORY)
        end
        W.at(scene or 20, function()
            for _, i in ipairs(list) do W.pcs[i].game.cutscene, W.pcs[i].game.can_sync = false, true end
        end)
    end
    function W.join(i)
        local P = W.pcs[i]
        P.in_party = true
        fire(P, "joinSession", { 0, {}, 2, 7, 0 })
        for _, Q in ipairs(W.pcs) do
            if Q ~= P and Q.in_party then fire(Q, "onJoinMember", { 0, {}, Q.game.memory.address_of(Q.views[i]) }) end
        end
        W.at(2, function() fire(P, "joinSessionCallback", { 0, {}, 1, 0, 0 }) end)
        W.at(3, function() W.session[i] = true end)
    end

    -- The PCs -----------------------------------------------------------------------------------------------------
    local function boot(P)
        package.loaded["seamless_coop.main"] = nil
        local main = require("seamless_coop.main")
        P.re, P.imgui = fakes.re(), fakes.imgui()
        P.app = main.start({
            re = P.re.api, sdk = P.game.sdk, imgui = P.imgui, json = P.store.json, io = P.store.io,
            reframework = { is_key_down = function() return false end, get_tag = function() return "x" end },
            seamless_net = P.net, clock = now, get_probe = function() return nil end,
        })
        for _, line in ipairs(P.app.log:lines()) do P.lines[#P.lines + 1] = line end
        P.app.log:add_sink({ write = function(line) P.lines[#P.lines + 1] = line end, flush = function() end,
                             close = function() end })
        P.running = true
    end
    -- The game restarts on PC i: the mod says BYE, is gone for `down` s, then starts again with the same config,
    -- learned.json and save (story point, mission state); hooks are installed again.
    function W.restart(i, down)
        local P = W.pcs[i]
        P.re.run("reset")
        P.running = false
        W.at(down or 20, function()
            P.game.sdk.hooks = {}
            boot(P)
        end)
    end

    for i = 1, opts.n do
        local P = { i = i, name = NAMES[i], id = "7656119800000010" .. i, lines = {}, in_quest = false,
                    in_party = not (opts.late and opts.late[i]),
                    hunter = fakes.guid(i * 0x01000000, 1, 1, { 1, 1, 1, 1, 1, 1, 1, 1 }),
                    user = fakes.guid(i * 0x11, 2, 2, { 2, 2, 2, 2, 2, 2, 2, 2 }) }
        W.pcs[i], W.by_id[P.id] = P, P
    end
    for _, P in ipairs(W.pcs) do
        P.views = {}
        for _, Q in ipairs(W.pcs) do
            P.views[Q.i] = view_of(Q)
            P.views[Q.i].self = P == Q
        end
        local g = fakes.game({ members = {}, progress = (opts.story and opts.story[P.i]) or START })
        P.game = g
        g.activate(MISSION, { 1 })
        local M = g.types["app.cGUINetworkRequest"].methods.reqLinkPartySyncInvite
        M.fn = function(_, gui)
            g.calls[#g.calls + 1] = { name = "reqLinkPartySyncInvite", args = table.pack(gui), at = now() }
            W.menu_invite(P.i)
        end
        local S = g.types[NRM].methods[SYNC_SIG]
        local sync_fn = S.fn
        S.fn = function(obj, id, cb, pw, b)
            local inv = g.sync_invites[fakes.gtext(id)]
            sync_fn(obj, id, cb, pw, b)
            if inv and inv.password == pw then W.session[P.i], W.session[inv.from] = true, true end
        end
        local A = g.types[NRM].methods[ACCEPT_SIG]
        local accept_fn = A.fn
        A.fn = function(obj, id, cb)
            local key = fakes.gtext(id)
            local had = g.quest_invites[key] ~= nil
            accept_fn(obj, id, cb)
            if had and g.quest_invites[key] == nil then
                P.in_quest = true
                if g.progress == START then g.progress = HUNT end -- accepting the story hunt moves the story on
            end
        end
        local C = g.types["app.MissionController"].methods.setMissionClear
        local clear_fn = C.fn
        C.fn = function(c)
            clear_fn(c)
            if g.progress == HUNT then g.progress = CLEARED end
        end
        P.store = fakes.data_store()
        P.store.files["seamless_coop/config.json"] = {
            part_auto_accept = true, part_relink_later = not (opts.no6b and opts.no6b[P.i]), part_follow_story = true,
            follow_lead = P.i == W.leader, test_characters = { fakes.gtext(P.hunter) },
        }
        if opts.learned then P.store.files["seamless_coop/learned.json"] = { auto_accept = ACCEPT_QUEST } end
        P.net = fakes.net({})
        P.net.friends_in_game = function()
            local out = {}
            for _, Q in ipairs(W.pcs) do
                if Q ~= P and Q.running then out[#out + 1] = { id = Q.id, name = Q.name } end
            end
            return out
        end
        P.net.send = function(to, data, reliable)
            if not P.running then return false, "not running" end
            return W.send(P, to, data, reliable)
        end
        P.net.poll = function(max) return W.poll(P, max) end
        P.net.local_id = function() return P.id end
    end
    for _, P in ipairs(W.pcs) do
        if P.in_party then W.session[P.i] = true end
    end
    W.refresh()
    for _, P in ipairs(W.pcs) do boot(P) end

    function W.frames(seconds)
        for _ = 1, math.floor(seconds / 0.05 + 0.5) do
            W.c.advance(0.05)
            local due = {}
            for k = #W.timers, 1, -1 do
                if W.timers[k].at <= now() then
                    due[#due + 1] = W.timers[k]
                    table.remove(W.timers, k)
                end
            end
            for k = #due, 1, -1 do due[k].fn() end
            for _, Q in ipairs(W.pcs) do
                if not Q.running then -- what is sent to a closed game is lost
                    W.poll(Q, 1000000)
                elseif Q.in_party and not Q.game.cutscene and Q.presses_y ~= false then
                    for _, inv in pairs(Q.game.sync_invites) do
                        if now() - inv.at >= W.y_after then
                            W.press_y(Q, inv)
                            break
                        end
                    end
                end
            end
            W.refresh()
            for _, Q in ipairs(W.pcs) do
                if Q.running then Q.re.run("frame") end
            end
        end
    end

    -- Checks ------------------------------------------------------------------------------------------------------
    function W.count(i, pattern)
        local n = 0
        for _, line in ipairs(W.pcs[i].lines) do
            if line:find(pattern) then n = n + 1 end
        end
        return n
    end
    function W.logged(i, pattern)
        for _, line in ipairs(W.pcs[i].lines) do
            if line:find(pattern) then return line end
        end
        return nil
    end
    function W.menu_calls()
        local out = {}
        for _, P in ipairs(W.pcs) do
            for _, c in ipairs(P.game.calls) do
                if c.name == "reqLinkPartySyncInvite" then out[#out + 1] = { i = P.i, at = c.at } end
            end
        end
        return out
    end
    function W.cleared(i)
        local list = {}
        for _, o in ipairs(W.pcs[i].game.controllers[MISSION].cleared) do list[#list + 1] = o end
        table.sort(list)
        return table.concat(list, ",")
    end
    function W.dump(i)
        return "\n    " .. table.concat(W.pcs[i].lines, "\n    ")
    end
    -- What must hold on every PC at any time: no game object of the member list was handed to Lua, no task faulted,
    -- no player name, hunter ID or Steam ID in a log, no story point lower than it was.
    function W.invariants()
        for _, P in ipairs(W.pcs) do
            t.eq(P.game.wrapped, 0, P.name .. ": member objects handed to Lua")
            for _, line in ipairs(P.lines) do
                t.no(line:find("task .* failed"), P.name .. ": " .. line)
                t.no(line:find("story point went down"), P.name .. ": " .. line)
                for _, Q in ipairs(W.pcs) do
                    for _, bad in ipairs({ Q.name, Q.id, fakes.gtext(Q.hunter), fakes.gtext(Q.user), "pw-secret" }) do
                        t.no(line:find(bad, 1, true), P.name .. ": " .. line)
                    end
                end
            end
        end
    end
    return W
end

-- "Forest Findings" as one evening plays it: the leader clears objectives 1 and 2, a story scene drops Environment
-- Link on `drop` PCs, objectives 3 and 4, the hunt (accepted by hand on a first evening, by step 5 with `learned`),
-- the mission clear. hooks = { after_2, during_scene, after_scene, before_hunt } run at those points.
local function forest_findings(W, drop, hooks)
    hooks = hooks or {}
    W.frames(6) -- everyone finds everyone (handshake), step 7 ready
    W.play(1)
    W.frames(3)
    W.play(2)
    W.frames(3)
    if hooks.after_2 then hooks.after_2() end
    W.story_drop(drop, 20)
    if hooks.during_scene then hooks.during_scene() end
    W.frames(45) -- the scene, then 6b's invite at the next moment the game allows a link, then Y
    if hooks.after_scene then hooks.after_scene() end
    W.play(3)
    W.frames(3)
    W.play(4)
    W.frames(8)
    if hooks.before_hunt then hooks.before_hunt() end
    W.hunt()
    W.frames(2)
    if not W.learned then
        for _, P in ipairs(W.pcs) do
            if P.i ~= W.leader and P.in_party and P.game.quest_invites[fakes.gtext(W.pcs[W.leader].hunter)] then
                W.accept_hunt_by_hand(P.i)
            end
        end
    end
    W.frames(5)
    W.clear()
    W.frames(40)
end

local function followers(W)
    local out = {}
    for _, P in ipairs(W.pcs) do
        if P.i ~= W.leader then out[#out + 1] = P end
    end
    return out
end

-- Every follower at the leader's point has the leader's objectives cleared, its story where the leader's is, and
-- went into the hunt.
local function all_followed(W)
    local L = W.pcs[W.leader]
    for _, P in ipairs(followers(W)) do
        t.eq(W.cleared(P.i), W.cleared(L.i), P.name .. "'s cleared objectives" .. W.dump(P.i))
        t.eq(P.game.progress, L.game.progress, P.name .. "'s story point" .. W.dump(P.i))
        t.ok(P.in_quest, P.name .. " in the hunt")
        for name, a in pairs(P.app.parts.acts) do t.no(a.stopped, P.name .. ": " .. name .. " stopped: " .. tostring(a.stopped)) end
    end
end

for _, n in ipairs({ 2, 3, 4 }) do
    t.test(string.format("together: %d players through Forest Findings, the scene drops the leader: one invite, "
        .. "everyone follows", n), function()
        local W = world({ n = n })
        forest_findings(W, { 1 })
        t.eq(W.pcs[1].game.progress, CLEARED)
        all_followed(W)
        local calls = W.menu_calls()
        t.eq(#calls, 1, "one invite for the drop")
        t.eq(calls[1].i, 1, "from the lowest hunter ID")
        W.invariants()
    end)
end

for _, n in ipairs({ 3, 4 }) do
    t.test(string.format("together: %d players, the scene drops only the friend with the highest hunter ID: "
        .. "one invite, not one from every PC", n), function()
        local W = world({ n = n })
        forest_findings(W, { n })
        local calls = W.menu_calls()
        t.eq(#calls, 1, "invites sent: " .. #calls)
        all_followed(W)
        W.invariants()
    end)
end

for _, n in ipairs({ 3, 4 }) do
    t.test(string.format("together: %d players, step 6 is off on Ann (lowest hunter ID) and the scene drops the "
        .. "friend with the highest: Bob sends the one invite", n), function()
        local W = world({ n = n, no6b = { [1] = true } })
        forest_findings(W, { n })
        local calls = W.menu_calls()
        t.eq(#calls, 1, "invites sent: " .. #calls .. W.dump(2))
        t.eq(calls[1].i, 2, "from Bob, the lowest hunter ID that can send it")
        all_followed(W)
        W.invariants()
    end)
end

t.test("together: 3 players, step 6 is off on every PC: no invite, each PC says to link by hand, the story still "
    .. "follows", function()
    local W = world({ n = 3, no6b = { true, true, true } })
    forest_findings(W, { 3 })
    t.eq(#W.menu_calls(), 0)
    for i = 1, 3 do t.no(W.logged(i, "a friend sends the invite"), W.dump(i)) end
    all_followed(W)
    W.invariants()
end)

t.test("together: 4 players, the scene drops two friends at once: one invite", function()
    local W = world({ n = 4 })
    forest_findings(W, { 2, 4 })
    t.eq(#W.menu_calls(), 1)
    all_followed(W)
    W.invariants()
end)

t.test("together: 4 players, every PC's game leaves Environment Link at the scene: one invite", function()
    local W = world({ n = 4 })
    forest_findings(W, { 1, 2, 3, 4 })
    t.eq(#W.menu_calls(), 1)
    all_followed(W)
    W.invariants()
end)

t.test("together: 4 players, the side channel stalls 8 s at the scene: the word of the drop arrives late, still one "
    .. "invite", function()
    local W = world({ n = 4 })
    forest_findings(W, { 4 }, { after_2 = function()
        for i = 1, 3 do W.stall(i, 4, 8) end
    end })
    t.eq(#W.menu_calls(), 1)
    all_followed(W)
    W.invariants()
end)

t.test("together: 4 players, the side channel to one friend is gone 25 s at the scene: that friend is lost, then "
    .. "found again and follows", function()
    local W = world({ n = 4 })
    forest_findings(W, { 1 }, { after_2 = function()
        for i = 1, 3 do W.stall(i, 4, 25) end
    end })
    all_followed(W)
    W.invariants()
end)

t.test("together: 4 players, messages late (up to 1.5 s), doubled and lost (unreliable): every step once, in order",
    function()
    local W = world({ n = 4, faults = { latency = 0.5, jitter = 1.0, dup = 0.3, drop = 0.2 }, seed = 11 })
    forest_findings(W, { 1 })
    all_followed(W)
    for _, P in ipairs(followers(W)) do
        local steps = {}
        for _, s in ipairs(P.game.controllers[MISSION].steps) do
            if s[1] == MISSION then steps[#steps + 1] = s[2] end
        end
        t.eq(table.concat(steps, ","), "1,2,3,4", P.name .. "'s recorded objectives, in order")
    end
    W.invariants()
end)

t.test("together: 4 players, step 5 learned on an earlier evening: everyone joins the hunt by itself", function()
    local W = world({ n = 4, learned = true })
    W.learned = true
    forest_findings(W, { 1 })
    all_followed(W)
    for _, P in ipairs(followers(W)) do
        t.ok(W.logged(P.i, "auto_accept: the game did it: the invite for mission 1080 is taken"), P.name .. W.dump(P.i))
    end
    W.invariants()
end)

t.test("together: 4 players, Dee joins the Link Party after objective 2: follows from there, older objectives cleared "
    .. "through step 7b", function()
    local W = world({ n = 4, late = { [4] = true } })
    -- 7b clears older objectives once the leader's list and Dee's have differed 30 s: a quiet stretch before the hunt
    forest_findings(W, { 1 }, { after_2 = function() W.join(4) end, before_hunt = function() W.frames(35) end })
    t.ok(W.logged(4, "older objectives %(1%) are still open here and cleared at the leader's: clearing them too"),
        W.dump(4))
    t.eq(W.cleared(4), "1,3,4", "objective 2 was never open on Dee's PC")
    W.pcs[4].game.controllers[MISSION].cleared = W.pcs[1].game.controllers[MISSION].cleared -- for all_followed
    all_followed(W)
    W.invariants()
end)

t.test("together: 4 players, Cid restarts the game during the scene: back, found again, follows to the end", function()
    local W = world({ n = 4 })
    forest_findings(W, { 1 }, { during_scene = function() W.restart(3, 15) end })
    all_followed(W)
    W.invariants()
end)

t.test("together: 4 players, Bob is a step behind and Cid a step ahead: nothing is written to either, the others "
    .. "follow", function()
    local W = world({ n = 4, story = { [2] = 200, [3] = 280 } })
    forest_findings(W, { 1 })
    t.eq(W.cleared(2), "", "Bob behind: never written")
    t.eq(W.cleared(3), "", "Cid ahead: never written")
    t.eq(W.pcs[2].game.progress, 200)
    t.eq(W.cleared(4), W.cleared(1))
    t.ok(W.logged(3, "your story is ahead of the leader's: never written"), W.dump(3))
    W.invariants()
end)

t.test("together: 4 players, the leader cancels the hunt after the friends accepted and invites again: everyone "
    .. "joins the second one", function()
    local W = world({ n = 4, learned = true })
    W.learned = true
    forest_findings(W, { 1 }, { before_hunt = function()
        W.hunt()
        W.frames(3)
        W.cancel_hunt()
        for _, P in ipairs(W.pcs) do P.in_quest = false end
        W.frames(10)
    end })
    all_followed(W)
    W.invariants()
end)

t.test("together: 4 players, the leader restarts the game after objective 2: the friends follow its new start to the "
    .. "end", function()
    local W = world({ n = 4 })
    forest_findings(W, { 2 }, { after_2 = function() W.restart(1, 15) end })
    all_followed(W)
    W.invariants()
end)

t.test("together: 3 players, the invite waits for the dropped friend's own scene to end; a friend who never presses Y "
    .. "gets no second one in the same stretch, and the story still follows", function()
    local W = world({ n = 3 })
    W.pcs[3].presses_y = false
    local scene_end
    forest_findings(W, { 3 }, { during_scene = function() scene_end = W.c.now + 20 end,
                                after_scene = function() W.frames(200) end })
    local calls = W.menu_calls()
    t.eq(#calls, 1, "one invite" .. W.dump(1))
    t.ok(calls[1].at >= scene_end, "sent after the friend's scene ended")
    t.ok(W.logged(1, "friends still in a scene or conversation: 1"), W.dump(1))
    t.ok(W.logged(1, "relink_later: no friend back within 120 s of the game's invite"), W.dump(1))
    all_followed(W)
    W.invariants()
end)
