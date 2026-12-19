-- The M2 test parts end to end inside a booted mod (fake game, fake plugin, fake probe): switches, hooks, decisions,
-- story steps over the side channel, and that player names and Steam IDs never reach the log.
local t = require("lib.t")
local fakes = require("fakes.reframework")
local json = require("seamless_coop.core.json")
local protocol = require("seamless_coop.net.protocol")
local version = require("seamless_coop.core.version")
local parts = require("seamless_coop.features.parts")
local S = require("seamless_coop.ui.strings_en")

local ANN_ID = "76561198000000001"
local ANN_HUNTER = "0a1b2c3d-0001-0002-0304-05060708090a"
local MY_HUNTER = "00000001-0001-0001-0101-010101010101"

local function boot(opts)
    opts = opts or {}
    package.loaded["seamless_coop.main"] = nil
    local main = require("seamless_coop.main")
    local me = { valid = true, self = true, hunter = fakes.guid(1, 1, 1, { 1, 1, 1, 1, 1, 1, 1, 1 }), name = "Me",
                 pl_name = "Testy", platform = 5, index = 0, progress = 250 }
    local ann = { valid = true, self = false, hunter = fakes.guid(0x0a1b2c3d, 1, 2, { 3, 4, 5, 6, 7, 8, 9, 10 }),
                  name = "Ann", pl_name = "AnnHunter", platform = 5, index = 1, progress = 250 }
    local probe = { on = false, calls = {} }
    probe.api = {
        set_on = function(on) probe.on = on probe.calls[#probe.calls + 1] = on end,
        status = function() return { on = probe.on, lines = 3, hooks_ok = 300, hooks_failed = 0 } end,
    }
    local w = {
        store = fakes.data_store(), game = fakes.game({ members = { me, ann } }), re = fakes.re(), imgui = fakes.imgui(),
        c = t.clock(10), keys = {}, probe = probe, me = me, ann = ann, seq = 1,
        net = fakes.net({ friends = { { id = ANN_ID, name = "Ann" } }, backup = opts.backup }),
    }
    if opts.config then w.store.files["seamless_coop/config.json"] = opts.config end
    w.app = main.start({
        re = w.re.api, sdk = w.game.sdk, imgui = w.imgui, json = w.store.json, io = w.store.io,
        reframework = { is_key_down = function(_, vk) return w.keys[vk] == true end, get_tag = function() return "x" end },
        seamless_net = w.net, clock = w.c.fn, get_probe = function() return probe.api end,
    })
    function w.frames(seconds)
        for _ = 1, math.floor(seconds / 0.05 + 0.5) do
            w.c.advance(0.05)
            w.re.run("frame")
        end
    end
    function w.draw()
        w.imgui.calls = {}
        w.re.run("draw")
    end
    function w.from_ann(mtype, d)
        w.seq = w.seq + 1
        w.net.inbox[#w.net.inbox + 1] = { from = ANN_ID, data = assert(protocol.encode(mtype, w.seq, 77, d)) }
    end
    function w.ann_says_hello(story)
        w.from_ann("HELLO", { mod = version.mod, proto = protocol.VERSION, build = 24705561, ref = "x",
                              hunter = ANN_HUNTER, story = story or 250, caps = json.array({ "party" }), t = 5 })
        w.frames(0.3)
    end
    function w.toggle(name, on)
        w.imgui.toggle[parts.LABELS[name]] = on
        w.draw()
        w.frames(1.1)
    end
    function w.logged(pattern)
        for _, line in ipairs(w.app.log:lines()) do
            if line:find(pattern) then return line end
        end
        return nil
    end
    function w.sent(mtype)
        local out = {}
        for _, s in ipairs(w.net.sent) do
            local m = protocol.decode(s.data)
            if m and m.t == mtype then out[#out + 1] = m end
        end
        return out
    end
    w.frames(1.5)
    return w
end

local function no_personal_data(w)
    for _, line in ipairs(w.app.log:lines()) do
        for _, bad in ipairs({ "Ann", "Testy", ANN_ID, ANN_HUNTER, MY_HUNTER }) do t.no(line:find(bad, 1, true), line) end
    end
end

t.test("parts: the panel has one switch per step; only step 3 and the signature list are on at first", function()
    local w = boot()
    w.draw()
    for _, name in ipairs(parts.ORDER) do
        local found
        for _, c in ipairs(w.imgui.calls) do
            if c.name == "checkbox" and c.args[1] == parts.LABELS[name] then found = c end
        end
        t.ok(found, name)
        t.eq(found.args[2], name == "link" or name == "signatures", name)
    end
    t.ok(w.imgui.has_text("not marked as a test character") or w.imgui.has_text("NOT a test character"))
end)

t.test("parts: the signature list is written once at start, read only", function()
    local w = boot()
    local buf = w.store.files[parts.SIGNATURES_FILE]
    t.ok(buf and buf.closed, "file written and closed")
    t.ok(w.app.parts.status.signatures:find("^written: %d of 5 types read"), w.app.parts.status.signatures)
    t.ok(w.logged("signatures: %d of 5 types read.*in logs/signatures.log"))
    w.frames(3)
    local n = 0
    for _, l in ipairs(w.app.log:lines()) do
        if l:find("signatures: ", 1, true) then n = n + 1 end
    end
    t.eq(n, 1, "once per start")
    w.toggle("signatures", false)
    t.eq(w.app.parts.status.signatures, "off")
end)

t.test("parts: step 3 logs how many party members are modded and compatible", function()
    local w = boot()
    t.ok(w.logged("link: 0 of 1 Link Party member%(s%) modded and compatible"))
    w.ann_says_hello()
    w.frames(1.1)
    t.ok(w.logged("link: 1 of 1 Link Party member%(s%) modded and compatible"))
    w.toggle("link", false)
    t.no(w.app.link.enabled)
    t.eq(w.app.parts.status.link, "off")
    w.toggle("link", true)
    t.ok(w.app.link.enabled)
    no_personal_data(w)
end)

t.test("parts: step 4 switches the probe on and off and shows its trace status", function()
    local w = boot()
    t.eq(w.app.parts.status.probe, "off")
    w.toggle("probe", true)
    t.eq(w.store.files["seamless_coop/config.json"].part_probe, true)
    t.eq(w.probe.on, true)
    t.ok(w.logged("probe: on"))
    t.ok(w.app.parts.status.probe:find("writing a trace %(3 lines, 300 hooks"))
    w.toggle("probe", false)
    t.eq(w.probe.on, false)
    t.ok(w.logged("probe: off"))
end)

t.test("parts: step 5 watches the leader's invite and says what it would do; it never accepts", function()
    local w = boot()
    w.ann_says_hello()
    t.eq(w.game.sdk.hooks.addQuestInviteNotify, nil, "nothing hooked while off")
    w.toggle("auto_accept", true)
    t.ok(w.logged("auto_accept: watching addQuestInviteNotify%(app.Net_UserInfo, app.MissionIDList.ID%)"))
    w.game.sdk.fire("addQuestInviteNotify", { 0, {}, w.ann, 12 })
    w.frames(0.2)
    local line = w.logged("auto_accept: invite from")
    t.ok(line)
    t.ok(line:find("invite from peer %.%.%.0001 for mission 12: would accept now; the act is locked, accept by hand"), line)
    w.game.cutscene = true
    w.game.sdk.fire("addQuestInviteNotify", { 0, {}, w.ann, 13 })
    w.frames(0.2)
    t.ok(w.logged("mission 13: would accept after the conversation or cutscene"))
    w.game.cutscene = false
    w.game.progress = 300
    w.game.sdk.fire("addQuestInviteNotify", { 0, {}, w.ann, 14 })
    w.frames(0.2)
    t.ok(w.logged("mission 14: would not accept: not at the same story point %(yours 300, theirs 250%)"))
    no_personal_data(w)
end)

t.test("parts: step 6 tells a story-event drop from other drops and falls back to the hunt", function()
    local w = boot()
    w.ann_says_hello()
    w.toggle("relink", true)
    t.ok(w.logged("relink: watching app%.NetworkRequestManager%.INet_LinkParty%.leaveLinkPartySync%(System%.Boolean, "
        .. "app%.Net_Party%.PARTY_SYNC_OPTION%)"))
    w.game.sdk.fire(fakes.LEAVE_SYNC, { 0, {}, 1, 1 })
    w.frames(0.2)
    t.ok(w.logged("relink: the game left Environment Link %(option 1%): would re%-link now; the act is locked, so the party regroups at the hunt %(M1%)"))
    w.game.sdk.fire(fakes.LEAVE_SYNC, { 0, {}, 0, 0 })
    w.frames(0.2)
    t.ok(w.logged("option 0%): not a story event %(option 0%): nothing to do"))
    w.toggle("relink", false)
    w.game.sdk.fire(fakes.LEAVE_SYNC, { 0, {}, 1, 1 })
    w.frames(0.2)
    local n = 0
    for _, l in ipairs(w.app.log:lines()) do
        if l:find("relink: the game left") then n = n + 1 end
    end
    t.eq(n, 2, "switched off: nothing logged")
end)

t.test("parts: step 7 refuses an unmarked character, then sends and receives steps in watch-only mode", function()
    local w = boot()
    w.ann_says_hello()
    w.toggle("follow_story", true)
    t.eq(w.app.parts.status.follow_story, "refused: not marked as a test character")
    w.game.sdk.fire("setClearObjective", { 0, {}, 12, 4, 1 })
    w.frames(0.2)
    t.ok(w.logged("follow: your game recorded objective %(12, 4, 1%); not sent %(not marked as a test character%)"))
    t.eq(#w.sent("STORY_STEP"), 0)

    w.draw()
    t.ok(w.imgui.has_text("This character: Testy %- NOT a test character"))
    w.imgui.press[S.test_mark] = true
    w.draw()
    w.frames(1.1)
    t.same(w.store.files["seamless_coop/config.json"].test_characters, { MY_HUNTER })
    t.ok(w.app.parts.status.follow_story:find("^ready, watch only"), w.app.parts.status.follow_story)

    w.game.sdk.fire("setClearObjective", { 0, {}, 12, 4, 1 })
    w.frames(0.2)
    t.ok(w.logged("follow: your game recorded objective %(12, 4, 1%) at story 250; step 1 sent to 1 friend%(s%)"))
    local out = w.sent("STORY_STEP")
    t.eq(#out, 1)
    t.same(out[1].d.a, { 12, 4, 1 })
    t.eq(out[1].d.ps, 250)

    w.game.talking = true
    w.from_ann("STORY_STEP", { q = 1, k = "objective", a = json.array({ 12, 5, 1 }), ps = 250 })
    w.from_ann("STORY_STEP", { q = 2, k = "objective", a = json.array({ 12, 4, 1 }), ps = 250 })
    w.from_ann("STORY_STEP", { q = 2, k = "objective", a = json.array({ 12, 6, 1 }), ps = 250 })
    w.frames(1.2)
    t.ok(w.logged("follow: step 1 from peer %.%.%.0001 %(objective %(12, 5, 1%) at story 250%): queued"))
    t.ok(w.logged("step 2 from peer %.%.%.0001 %(objective %(12, 4, 1%) at story 250%): already_done"))
    t.no(w.logged("would record"), "waits while talking")
    w.game.talking = false
    w.frames(1.1)
    t.ok(w.logged("follow: would record objective %(12, 5, 1%) from peer %.%.%.0001 now, at a safe moment; the act is locked"))

    w.from_ann("STORY_STEP", { q = 3, k = "mission_clear", a = json.array({}), ps = 200 })
    w.frames(0.3)
    t.ok(w.logged("step 3 from peer %.%.%.0001 %(mission_clear %(%) at story 200%): refused: your story is ahead"))
    no_personal_data(w)
end)

t.test("parts: step 7 refuses until this launch's save backup was read back and found equal", function()
    local w = boot({ backup = { state = "done", files = 2, folder = "x" }, config = {
        part_follow_story = true, test_characters = { MY_HUNTER } } })
    w.ann_says_hello()
    w.frames(1.1)
    t.eq(w.app.parts.status.follow_story, "refused: this launch's save backup is not confirmed on disk")
    w.draw()
    t.ok(w.imgui.has_text("This launch's save backup: not confirmed"))
end)

t.test("parts: step 7 stops for the session if the story point ever goes down", function()
    local w = boot({ config = { part_follow_story = true, test_characters = { MY_HUNTER } } })
    w.ann_says_hello()
    w.frames(1.1)
    w.game.progress = 240
    w.frames(1.1)
    t.ok(w.logged("follow: story point went down %(250 to 240%); following is off for this session"))
    t.eq(w.app.parts.status.follow_story, "stopped: story point went down (250 to 240)")
end)

t.test("parts: the kill switch silences every part", function()
    local w = boot({ config = { part_auto_accept = true } })
    w.ann_says_hello()
    w.frames(1.1)
    w.keys[0x11], w.keys[0x7B] = true, true
    w.frames(0.1)
    t.eq(w.app.cfg:get("enabled"), false)
    w.frames(1.1)
    w.game.sdk.fire("addQuestInviteNotify", { 0, {}, w.ann, 12 })
    w.frames(0.2)
    t.no(w.logged("auto_accept: invite from"))
end)

t.test("parts: a part whose game entries are missing is unavailable and says why", function()
    package.loaded["seamless_coop.main"] = nil
    local main = require("seamless_coop.main")
    local g = fakes.game({ remove_types = { "app.Net_Party" } })
    local store = fakes.data_store()
    store.files["seamless_coop/config.json"] = { part_auto_accept = true }
    local re, c = fakes.re(), t.clock(1)
    local app = main.start({ re = re.api, sdk = g.sdk, imgui = fakes.imgui(), json = store.json, io = store.io,
        reframework = { is_key_down = function() return false end }, seamless_net = fakes.net(), clock = c.fn })
    for _ = 1, 30 do c.advance(0.05) re.run("frame") end
    t.ok(app.parts.status.auto_accept:find("^unavailable: 1 of 1 game entries missing"), app.parts.status.auto_accept)
    t.ok(app.parts.status.relink:find("^unavailable"), app.parts.status.relink)
end)
