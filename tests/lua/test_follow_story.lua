-- P1 cases from docs/design/f1-story-together.md §5.7: classification (§4.1), the gate, out-of-order and duplicate
-- steps, the kill switch and a disconnect while steps are queued, and the story point going down.
local t = require("lib.t")
local fs = require("seamless_coop.features.follow_story")

local ME = "eeeeeeee-0000-0000-0000-000000000000"
local BACKUP = { state = "done", files = 3, verified = 3 }

local function ctx(over)
    local c = { on = true, link_on = true, hunter = ME, test_characters = { ME }, backup = BACKUP, party_ok = true,
                own_story = 300 }
    for k, v in pairs(over or {}) do c[k] = v end
    return c
end

local function step(q, k, a, ps) return { q = q, k = k or "objective", a = a or { 12, 4, 1 }, ps = ps or 300 } end

t.test("follow: classification of the follower's story against the leader's (§4.1)", function()
    t.eq(fs.classify(300, 300), "same")
    t.eq(fs.classify(250, 300), "behind")
    t.eq(fs.classify(350, 300), "ahead")
    t.eq(fs.classify(-1, 300), nil)
    t.eq(fs.classify(300, nil), nil)
end)

t.test("follow: the gate refuses until every safety check holds, in this order", function()
    t.ok(fs.gate(ctx()))
    local NOT_BACKED_UP = "this launch's save backup is not confirmed on disk"
    local cases = {
        { function(c) c.on = false end, "switched off" },
        { function(c) c.link_on = false end, "side channel off" },
        { function(c) c.hunter = nil end, "character not known yet (join a Link Party)" },
        { function(c) c.test_characters = {} end, "not marked as a test character" },
        { function(c) c.test_characters = { "ffffffff-0000-0000-0000-000000000000" } end, "not marked as a test character" },
        { function(c) c.backup = nil end, NOT_BACKED_UP },
        { function(c) c.backup = { state = "running", files = 0 } end, NOT_BACKED_UP },
        { function(c) c.backup = { state = "done", files = 3, verified = 2 } end, NOT_BACKED_UP },
        { function(c) c.backup = { state = "done", files = 3 } end, NOT_BACKED_UP }, -- an old plugin: no read-back
        { function(c) c.backup = { state = "done", files = 0, verified = 0 } end, NOT_BACKED_UP },
        { function(c) c.party_ok, c.party_why = false, "member 2 is lost" end, "member 2 is lost" },
        { function(c) c.own_story = -1 end, "story point unknown" },
    }
    for _, case in ipairs(cases) do
        local c = ctx()
        case[1](c)
        local ok, why = fs.gate(c)
        t.no(ok, case[2])
        t.eq(why, case[2])
    end
end)

t.test("follow: a same-point step is queued; ahead and behind are refused and never written (P1)", function()
    local f = fs.new()
    t.eq(f:receive("L/1", step(1, nil, nil, 300), 300, true), "queued")
    local v, why = f:receive("L/1", step(2, nil, { 12, 5, 1 }, 300), 350, true)
    t.eq(v, "refused")
    t.eq(why, "your story is ahead of the leader's: never written (P1)")
    v, why = f:receive("L/1", step(3, nil, { 12, 6, 1 }, 300), 250, true)
    t.eq(v, "refused")
    t.eq(why, "your story is behind: catching up is not built")
    v = f:receive("L/1", step(4, nil, { 12, 7, 1 }, 300), -1, true)
    t.eq(v, "refused")
    t.eq(#f.queue, 1)
    t.eq(f.stats.refused, 3)
end)

t.test("follow: refused when the gate is closed, with the gate's reason", function()
    local f = fs.new()
    local v, why = f:receive("L/1", step(1), 300, false, "not marked as a test character")
    t.eq(v, "refused")
    t.eq(why, "not marked as a test character")
    t.eq(#f.queue, 0)
end)

t.test("follow: duplicate and out-of-order steps are dropped; a restarted leader starts a new sequence", function()
    local f = fs.new()
    t.eq(f:receive("L/1", step(2), 300, true), "queued")
    t.eq(f:receive("L/1", step(2), 300, true), "duplicate")
    t.eq(f:receive("L/1", step(1, nil, { 9 }), 300, true), "duplicate")
    t.eq(f:receive("L/2", step(1, nil, { 9 }), 300, true), "queued", "new game session of the leader")
    t.eq(f:receive("M/1", step(1, "dance"), 300, true), "refused")
end)

t.test("follow: a step the follower's own game already recorded is not applied twice", function()
    local f = fs.new()
    f:own_step("objective", { 12, 4, 1 })
    t.eq(f:receive("L/1", step(1), 300, true), "already_done")
    t.eq(f:receive("L/1", step(2, "mission_clear", {}), 300, true), "queued")
    f:own_step("mission_clear", {})
    local applied = {}
    t.eq(f:drain(true, function(item) applied[#applied + 1] = item end), 0, "own game recorded it while it waited")
end)

t.test("follow: queued steps wait for a safe moment and drain oldest first", function()
    local f = fs.new()
    f:receive("L/1", step(1, nil, { 1 }), 300, true)
    f:receive("L/1", step(2, nil, { 2 }), 300, true)
    local seen = {}
    local function apply(item) seen[#seen + 1] = item.step.a[1] end
    t.eq(f:drain(false, apply), 0)
    t.eq(f:drain(nil, apply), 0, "unknown is not safe")
    t.eq(f:drain(true, apply), 2)
    t.same(seen, { 1, 2 })
    t.eq(#f.queue, 0)
end)

t.test("follow: kill switch or a friend leaving drops queued steps; they are never applied later", function()
    local f = fs.new()
    f:receive("76561198000000001/7", step(1, nil, { 1 }), 300, true)
    f:receive("76561198000000002/3", step(1, nil, { 2 }), 300, true)
    t.eq(f:drop("76561198000000001/"), 1)
    t.eq(#f.queue, 1)
    t.eq(f:drop(nil), 1)
    local n = 0
    f:drain(true, function() n = n + 1 end)
    t.eq(n, 0)
end)

t.test("follow: the story point going down stops following for the session (P1 watch)", function()
    local f = fs.new()
    t.ok(f:check_progress(ME, 300))
    t.ok(f:check_progress(ME, -1), "title screen or loading")
    t.ok(f:check_progress(ME, 350))
    f:receive("L/1", step(1, nil, nil, 350), 350, true)
    t.no(f:check_progress(ME, 300))
    t.eq(f.stopped, "story point went down (350 to 300)")
    t.eq(#f.queue, 0)
    local v, why = f:receive("L/1", step(2, nil, nil, 350), 350, true)
    t.eq(v, "refused")
    t.ok(why:find("stopped for this session"))
    t.eq(f:drain(true, function() error("never") end), 0)
end)

t.test("follow: another character (new hunter ID) starts a new P1 watch", function()
    local f = fs.new()
    t.ok(f:check_progress(ME, 900))
    t.ok(f:check_progress("ffffffff-0000-0000-0000-000000000000", 300))
    t.eq(f.stopped, nil)
end)

t.test("follow: there is no rollback: the module has no function that lowers or undoes anything", function()
    for name in pairs(getmetatable(fs.new()).__index) do
        t.no(name:find("undo") or name:find("rollback") or name:find("reset") or name:find("lower"), name)
    end
end)
