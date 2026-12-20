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
local ANN_USER = "0000aaaa-0001-0002-0304-05060708090a"
local MY_HUNTER = "00000001-0001-0001-0101-010101010101"
local BOB_ID = "76561198000000002"
local BOB_HUNTER = "0b0b0b0b-0001-0002-0304-05060708090a"
local CID_ID = "76561198000000003"
local CID_HUNTER = "0c0c0c0c-0001-0002-0304-05060708090a"
local HIGH_HUNTER = "0d000000-0001-0001-0101-010101010101" -- boot({ high = true }): this PC has the highest hunter ID
local LEARNED = "seamless_coop/learned.json"
local ACCEPT_QUEST = { method = "NRM.acceptInviteLinkPartyQuest", args = { "inviter.hunter", "none" }, on = "2026-12-21" }

local function boot(opts)
    opts = opts or {}
    package.loaded["seamless_coop.main"] = nil
    local main = require("seamless_coop.main")
    local me = { valid = true, self = true, name = "Me",
                 hunter = fakes.guid(opts.high and 0x0d000000 or 1, 1, 1, { 1, 1, 1, 1, 1, 1, 1, 1 }),
                 pl_name = "Testy", platform = 5, index = 0, progress = 250 }
    me.user, me.stage = fakes.guid(0x11, 1, 1, { 1, 1, 1, 1, 1, 1, 1, 1 }), 4
    local ann = { valid = true, self = false, hunter = fakes.guid(0x0a1b2c3d, 1, 2, { 3, 4, 5, 6, 7, 8, 9, 10 }),
                  user = fakes.guid(0xaaaa, 1, 2, { 3, 4, 5, 6, 7, 8, 9, 10 }),
                  name = "Ann", pl_name = "AnnHunter", platform = 5, index = 1, progress = 250 }
    local bob = { valid = true, self = false, hunter = fakes.guid(0x0b0b0b0b, 1, 2, { 3, 4, 5, 6, 7, 8, 9, 10 }),
                  user = fakes.guid(0xbbbb, 1, 2, { 3, 4, 5, 6, 7, 8, 9, 10 }),
                  name = "Bob", pl_name = "BobHunter", platform = 5, index = 2, progress = 250 }
    local list, friends = { me, ann }, { { id = ANN_ID, name = "Ann" } }
    local cid = { valid = true, self = false, hunter = fakes.guid(0x0c0c0c0c, 1, 2, { 3, 4, 5, 6, 7, 8, 9, 10 }),
                  user = fakes.guid(0xcccc, 1, 2, { 3, 4, 5, 6, 7, 8, 9, 10 }),
                  name = "Cid", pl_name = "CidHunter", platform = 5, index = 3, progress = 250 }
    if opts.bob or opts.cid then
        list[3] = bob
        friends[2] = { id = BOB_ID, name = "Bob" }
    end
    if opts.cid then
        list[4] = cid
        friends[3] = { id = CID_ID, name = "Cid" }
    end
    if opts.fields_empty then
        for _, m in ipairs(list) do m.fields_empty = true end
    end
    local probe = { on = false, calls = {} }
    probe.api = {
        set_on = function(on) probe.on = on probe.calls[#probe.calls + 1] = on end,
        status = function() return { on = probe.on, lines = 3, hooks_ok = 300, hooks_failed = 0 } end,
    }
    local w = {
        store = fakes.data_store(), game = fakes.game({ members = list }), re = fakes.re(), imgui = fakes.imgui(),
        c = t.clock(10), keys = {}, probe = probe, me = me, ann = ann, bob = bob, cid = cid, seq = 1,
        net = fakes.net({ friends = friends, backup = opts.backup }),
    }
    for type_name, sig in pairs(opts.without or {}) do w.game.types[type_name].methods[sig] = nil end
    if opts.config then w.store.files["seamless_coop/config.json"] = opts.config end
    if opts.learned then w.store.files[LEARNED] = opts.learned end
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
    function w.from_ann(mtype, d, from)
        w.seq = w.seq + 1
        w.net.inbox[#w.net.inbox + 1] = { from = from or ANN_ID, data = assert(protocol.encode(mtype, w.seq, 77, d)) }
    end
    function w.ann_says_hello(story)
        w.from_ann("HELLO", { mod = version.mod, proto = protocol.VERSION, build = 24705561, ref = "x",
                              hunter = ANN_HUNTER, story = story or 250, caps = json.array({ "party" }), t = 5 })
        w.frames(0.3)
    end
    function w.bob_says_hello()
        w.from_ann("HELLO", { mod = version.mod, proto = protocol.VERSION, build = 24705561, ref = "x",
                              hunter = BOB_HUNTER, story = 250, caps = json.array({ "party" }), t = 5 }, BOB_ID)
        w.frames(0.3)
    end
    function w.cid_says_hello()
        w.from_ann("HELLO", { mod = version.mod, proto = protocol.VERSION, build = 24705561, ref = "x",
                              hunter = CID_HUNTER, story = 250, caps = json.array({ "party" }), t = 5 }, CID_ID)
        w.frames(0.3)
    end
    function w.count(pattern)
        local n = 0
        for _, line in ipairs(w.app.log:lines()) do
            if line:find(pattern) then n = n + 1 end
        end
        return n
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
        for _, bad in ipairs({ "Ann", "Bob", "Cid", "Testy", ANN_ID, ANN_HUNTER, ANN_USER, MY_HUNTER, BOB_ID,
                               BOB_HUNTER, CID_ID, CID_HUNTER, HIGH_HUNTER, "pw-secret" }) do
            t.no(line:find(bad, 1, true), line)
        end
    end
end

t.test("parts: the panel has one switch per step; only step 3, the signature list, the safety parts and step 7b are on at first", function()
    local w = boot()
    w.draw()
    for _, name in ipairs(parts.ORDER) do
        local found
        for _, c in ipairs(w.imgui.calls) do
            if c.name == "checkbox" and c.args[1] == parts.LABELS[name] then found = c end
        end
        t.ok(found, name)
        t.eq(found.args[2], name == "link" or name == "signatures" or name == "join_pause" or name == "join_host"
            or name == "follow_states", name)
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

local READY = { part_auto_accept = true, part_relink = true, part_follow_story = true,
                test_characters = { MY_HUNTER } }

local function cfg(extra)
    local c = {}
    for k, v in pairs(READY) do c[k] = v end
    for k, v in pairs(extra or {}) do c[k] = v end
    return c
end

-- The fake game's own accept, as the player's click would make it (through the hook, not by the mod).
local function by_hand(w, type_name, sig, ...)
    local td = w.game.sdk.find_type_definition(type_name)
    local obj = type_name == "app.Net_Party" and w.game.singletons["app.NetworkManager"].fields._Party
        or w.game.singletons["app.NetworkManager"].fields._RequestManager
    td:get_method(sig):call(obj, ...)
end
local NRM, PARTY = "app.NetworkRequestManager", "app.Net_Party"
local ACCEPT_SIG = "acceptInviteLinkPartyQuest(System.Guid, System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>)"
local CHECK_SIG = "checkAndAcceptSyncQuest(System.Boolean, app.cActiveQuestData)"
local SYNC_SIG = "acceptInviteLinkPartySync(System.Guid, System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>, "
    .. "System.String, System.Boolean)"

local function invite(w, key, mission, from)
    w.game.quest_invites[key] = { mission = mission }
    w.game.sdk.fire("addQuestInviteNotify", { 0, {}, from or w.ann, mission })
    w.frames(0.2)
end

t.test("parts: step 5 asks the game which ID the invite is under; with no accept call learned it calls nothing", function()
    local w = boot({ config = cfg() })
    w.ann_says_hello()
    w.frames(1.1)
    t.ok(w.logged("auto_accept: on, acts by itself once the accept call is learned: the first invite is accepted by hand"))
    t.ok(w.logged("auto_accept: watching addQuestInviteNotify%(app.Net_UserInfo, app.MissionIDList.ID%)"))
    invite(w, ANN_HUNTER, 12)
    local line = w.logged("auto_accept: invite from peer %.%.%.0001 for mission 12:")
    t.ok(line and line:find("the invite is under the inviter's hunter ID %(the game's isRecvInviteQuest said yes for "
        .. "the inviter's hunter ID, no for the inviter's user ID%)%. Missing: the accept call itself"), line)
    t.eq(#w.game.calls, 0, "nothing called")
    no_personal_data(w)
end)

t.test("parts: step 5 learns the call from one accept by hand, saves roles only, then accepts the next invite itself", function()
    local w = boot({ config = cfg() })
    w.ann_says_hello()
    w.frames(1.1)
    invite(w, ANN_HUNTER, 12)
    by_hand(w, NRM, ACCEPT_SIG, w.ann.hunter, nil)
    w.frames(0.2)
    t.ok(w.logged("auto_accept: learned from your accept by hand: NetworkRequestManager%.acceptInviteLinkPartyQuest%("
        .. "Guid = the inviter's hunter ID, callback = none %(no callback%)%); from the next one on the mod makes this "
        .. "call itself"))
    local saved = w.store.files[LEARNED]
    t.same(saved.auto_accept.args, { "inviter.hunter", "none" })
    t.eq(saved.auto_accept.method, "NRM.acceptInviteLinkPartyQuest")
    t.no(json.encode(saved):find(ANN_HUNTER, 1, true), "no ID saved")
    w.me.in_quest = false

    invite(w, ANN_HUNTER, 13)
    local line = w.logged("auto_accept: calling ")
    t.ok(line and line:find("NetworkRequestManager%.acceptInviteLinkPartyQuest%(Guid = the inviter's hunter ID %[asked: "
        .. "the game's isRecvInviteQuest said yes for the inviter's hunter ID, no for the inviter's user ID%], callback = "
        .. "none %(no callback%) %[learned from your accept by hand on "), line)
    local calls = w.game.called("acceptInviteLinkPartyQuest")
    t.eq(#calls, 2, "the hand accept and the mod's")
    t.eq(calls[2].args[1], w.ann.hunter)
    t.eq(calls[2].args[2], nil, "no callback")
    w.frames(1.1)
    t.ok(w.logged("auto_accept: the game did it: the invite for mission 13 is taken %(in a quest: not yet%)"),
        "the quest flag is from the last list reading, a second old at most")
    t.eq(w.count("auto_accept: learned"), 1, "the mod's own call is not learned again")
    no_personal_data(w)
end)

t.test("parts: step 5 learned on an earlier day acts from the first invite; an invite under the other ID is not taken", function()
    local w = boot({ config = cfg(), learned = { auto_accept = ACCEPT_QUEST } })
    w.ann_says_hello()
    w.frames(1.1)
    t.ok(w.logged("auto_accept: on, acts by itself with the accept call learned on 2026%-12%-21"))
    -- wrong answer: the game keeps this invite under the user ID, the learned call takes the hunter ID
    invite(w, ANN_USER, 12)
    t.ok(w.logged("mission 12: not accepted: missing: the inviter's hunter ID %(the invite is under the inviter's user "
        .. "ID, the game's isRecvInviteQuest said no for the inviter's hunter ID, yes for the inviter's user ID%)"))
    -- both IDs answer yes: nothing tells them apart
    w.game.quest_invites[ANN_HUNTER] = { mission = 14 }
    invite(w, ANN_USER, 14)
    t.ok(w.logged("mission 14: not accepted: the game's isRecvInviteQuest said yes for the inviter's hunter ID, yes for "
        .. "the inviter's user ID: two IDs at once"))
    t.eq(#w.game.calls, 0)
    -- the right one: under the hunter ID only
    w.game.quest_invites = {}
    invite(w, ANN_HUNTER, 15)
    t.eq(#w.game.called("acceptInviteLinkPartyQuest"), 1)
    no_personal_data(w)
end)

t.test("parts: step 5 with two friends' invites at once accepts the first and leaves the second to the player", function()
    local w = boot({ bob = true, config = cfg(), learned = { auto_accept = ACCEPT_QUEST } })
    w.ann_says_hello()
    w.bob_says_hello()
    w.frames(1.1)
    w.game.refuse.quest = "ignore" -- the game is still answering the first accept
    w.game.quest_invites[ANN_HUNTER] = { mission = 12 }
    w.game.quest_invites[BOB_HUNTER] = { mission = 20 }
    w.game.sdk.fire("addQuestInviteNotify", { 0, {}, w.ann, 12 })
    w.game.sdk.fire("addQuestInviteNotify", { 0, {}, w.bob, 20 })
    w.frames(0.2)
    t.eq(#w.game.called("acceptInviteLinkPartyQuest"), 1)
    t.ok(w.logged("invite from peer %.%.%.0002 for mission 20: another accept is still under way: accept this one by hand"))
    no_personal_data(w)
end)

t.test("parts: step 5 stops for the session after one refused call and never retries", function()
    local w = boot({ config = cfg(), learned = { auto_accept = ACCEPT_QUEST } })
    w.ann_says_hello()
    w.frames(1.1)
    w.game.refuse.quest = "error"
    invite(w, ANN_HUNTER, 12)
    t.ok(w.logged("auto_accept: stopped for this session: the game raised an error: .*NullReferenceException"))
    invite(w, ANN_HUNTER, 13)
    t.ok(w.logged("mission 13: not accepting by itself %(stopped for this session: the game raised an error"))
    t.eq(#w.game.called("acceptInviteLinkPartyQuest"), 1)
    w.draw()
    t.ok(w.imgui.has_text("Stopped for this session: the game raised an error"))

    local w2 = boot({ config = cfg(), learned = { auto_accept = ACCEPT_QUEST } })
    w2.ann_says_hello()
    w2.frames(1.1)
    w2.game.refuse.quest = "ignore"
    invite(w2, ANN_HUNTER, 12)
    w2.frames(31)
    t.ok(w2.logged("auto_accept: stopped for this session: the game did not do it: the invite is still there after 30 s"))
    t.eq(#w2.game.called("acceptInviteLinkPartyQuest"), 1, "no retry storm")
end)

t.test("parts: step 5 never accepts an invite the player answered or the leader cancelled while it waited", function()
    local w = boot({ config = cfg(), learned = { auto_accept = ACCEPT_QUEST } })
    w.ann_says_hello()
    w.frames(1.1)
    w.game.cutscene = true
    invite(w, ANN_HUNTER, 12)
    t.ok(w.logged("mission 12: waits for the end of the conversation or cutscene %(up to 60 s%)"))
    w.game.quest_invites = {} -- declined by hand (or cancelled by the leader)
    w.game.cutscene = false
    w.frames(1.1)
    t.ok(w.logged("mission 12: not accepted: .*the invite is gone %(cancelled or answered by hand%?%)"))
    t.eq(#w.game.calls, 0)
end)

t.test("parts: step 5 joins the story hunt whose acceptance just moved the leader's story on (250 to 300)", function()
    local w = boot({ config = cfg(), learned = { auto_accept = ACCEPT_QUEST } })
    w.ann_says_hello(250)
    w.frames(1.1)
    -- run 1: accepting the Quematrice hunt took the story from 250 to 300 in the same frame the invite went out
    w.from_ann("HEARTBEAT", { st = "quest", story = 300, ms = 0, seg = 0, t = 6 })
    w.frames(0.2)
    invite(w, ANN_HUNTER, 12)
    t.eq(#w.game.called("acceptInviteLinkPartyQuest"), 1, "accepted")
    t.no(w.logged("not at the same story point"))

    -- a leader who was never at your point (or moved on long ago) is not followed into a hunt
    local w2 = boot({ config = cfg(), learned = { auto_accept = ACCEPT_QUEST } })
    w2.ann_says_hello(300)
    w2.frames(1.1)
    invite(w2, ANN_HUNTER, 12)
    t.ok(w2.logged("mission 12: not accepting: not at the same story point %(yours 250, theirs 300%)"))
    t.eq(#w2.game.calls, 0)
    no_personal_data(w)
end)

t.test("parts: step 5 cannot learn a hand accept that passes the game's own callback; checkAndAcceptSyncQuest it can", function()
    local w = boot({ config = cfg() })
    w.ann_says_hello()
    w.frames(1.1)
    local quest = { name = "the invite's quest data" }
    w.game.quest_list.fields._Array = { get_elements = function() return { fakes.fobj({ _KeepQuestData = quest }) } end }
    w.game.quest_invites[ANN_HUNTER] = { mission = 12, quest = quest, index = 0 }
    w.game.refuse.quest = "ignore"
    by_hand(w, NRM, ACCEPT_SIG, w.ann.hunter, { name = "a GUI callback" })
    w.frames(0.2)
    t.ok(w.logged("auto_accept: your accept by hand went through NetworkRequestManager%.acceptInviteLinkPartyQuest: "
        .. "argument 2 is the game's own callback, which a script cannot make"))
    by_hand(w, PARTY, CHECK_SIG, true, quest)
    w.frames(0.2)
    t.ok(w.logged("auto_accept: learned from your accept by hand: Net_Party%.checkAndAcceptSyncQuest%(Boolean = true, "
        .. "quest data = the invite's own quest data%)"))
    local quest2 = { name = "the next invite's quest data" }
    w.game.quest_list.fields._Array = { get_elements = function() return { fakes.fobj({ _KeepQuestData = quest2 }) } end }
    w.game.quest_invites[ANN_HUNTER] = { mission = 13, quest = quest2, index = 0 }
    w.game.sdk.fire("addQuestInviteNotify", { 0, {}, w.ann, 13 })
    w.frames(1.3)
    local calls = w.game.called("checkAndAcceptSyncQuest")
    t.eq(#calls, 2)
    t.eq(calls[2].args[1], true)
    t.eq(calls[2].args[2], quest2, "this invite's own quest data")
    t.ok(w.logged("auto_accept: the game did it: the invite for mission 13 is taken"))
end)

t.test("parts: step 5 and 6 refuse an unmarked character and say why", function()
    local w = boot({ config = { part_auto_accept = true, part_relink = true } })
    w.ann_says_hello()
    w.frames(1.1)
    invite(w, ANN_HUNTER, 12)
    t.ok(w.logged("mission 12: not accepting by itself %(not marked as a test character%): accept by hand"))
    w.game.sdk.fire(fakes.LEAVE_SYNC, { 0, {}, 1, 1 })
    w.frames(0.2)
    t.ok(w.logged("relink: the game left Environment Link %(option 1%): not re%-linking by itself %(not marked as a test "
        .. "character%): the party regroups at the hunt %(step 5%)"))
    w.game.sdk.fire(fakes.LEAVE_SYNC, { 0, {}, 0, 0 })
    w.frames(0.2)
    t.ok(w.logged("option 0%): not a story event %(option 0%): nothing to do"))
    t.eq(#w.game.calls, 0)
end)

t.test("parts: step 6 tells the friends, invites the party back as the public script does and sees a friend back", function()
    local w = boot({ config = cfg() })
    w.ann_says_hello()
    w.frames(1.1)
    t.ok(w.logged("relink: on, acts by itself: invite and accept as the public Aetherall"))
    w.game.sdk.fire(fakes.LEAVE_SYNC, { 0, {}, 1, 1 })
    w.frames(0.2)
    t.ok(w.logged("relink: the game left Environment Link %(option 1%): told 1 friend%(s%); re%-linking in 3 s"))
    local rl = w.sent("RELINK")
    t.eq(#rl, 1)
    t.eq(rl[1].d.st, 4, "your stage")
    w.frames(3.2)
    local line = w.logged("relink: calling ")
    t.ok(line and line:find("NetworkRequestManager%.inviteLinkPartySync%(Guid = the empty Guid %(the whole Link Party%) "
        .. "%[as the public Aetherall/monster%-hunter%-wilds%-seamless%-coop script %(played in game 15 Nov 2026%) makes "
        .. "this call%], stage = your current stage %[read from your game %(Net_UserParam%.FieldId%)%], callback = "
        .. "none %(no callback%) %[as the public"), line)
    local c = w.game.called("inviteLinkPartySync")[1]
    t.eq(c.args[1], fakes.ZERO)
    t.eq(c.args[2], 4)
    t.eq(c.args[3], nil)
    w.frames(1.1)
    t.ok(w.logged("relink: the game did it: 1 friend%(s%) back in Environment Link"))
    no_personal_data(w)
end)

t.test("parts: step 6 on a friend's drop waits for their invite, asks its ID and accepts it with the invite's password", function()
    local w = boot({ config = cfg() })
    w.ann_says_hello()
    w.frames(1.1)
    w.from_ann("RELINK", { st = 4 })
    w.frames(0.2)
    t.ok(w.logged("relink: friend %.%.%.0001 left Environment Link for a story event: accepting an Environment "
        .. "Link invite from them when it comes %(up to 120 s%)"))
    w.frames(5)
    t.eq(#w.game.calls, 0, "no invite yet: nothing called")
    w.game.sync_invites[ANN_HUNTER] = { password = "pw-secret", stage = 4 }
    w.frames(1.1)
    local line = w.logged("relink: calling ")
    t.ok(line and line:find("NetworkRequestManager%.acceptInviteLinkPartySync%(Guid = the inviter's hunter ID %[asked: "
        .. "the game's isRecvInviteSync said yes for the inviter's hunter ID, no for the inviter's user ID%], callback = "
        .. "none %(no callback%) %[as the public .-%], String = the invite's own password field %[read from the game's "
        .. "invite, as the public .-%], Boolean = false %[as the public"), line)
    local c = w.game.called("acceptInviteLinkPartySync")[1]
    t.eq(c.args[3], "pw-secret")
    t.eq(c.args[4], false)
    w.frames(1.1)
    t.ok(w.logged("relink: the game did it: you are back in Environment Link"))
    no_personal_data(w)
end)

t.test("parts: step 6 with three players: two friends drop, the third PC accepts whichever of them invites", function()
    local w = boot({ bob = true, config = cfg() })
    w.ann_says_hello()
    w.bob_says_hello()
    w.frames(1.1)
    w.from_ann("RELINK", { st = 4 })
    w.from_ann("RELINK", { st = 4 }, BOB_ID)
    w.frames(0.2)
    t.ok(w.logged("accepting an Environment Link invite from any of 2 friends who left when it comes"))
    w.game.sync_invites[ANN_HUNTER] = { password = "pw-secret", stage = 4 } -- Ann (lower hunter ID) invites
    w.frames(1.1)
    local calls = w.game.called("acceptInviteLinkPartySync")
    t.eq(#calls, 1)
    t.eq(calls[1].args[1], w.ann.hunter, "Ann's invite, though Bob told last")
    w.frames(1.1)
    t.ok(w.logged("relink: the game did it: you are back in Environment Link"))
    no_personal_data(w)
end)

t.test("parts: step 6 when three PCs drop: the lowest hunter ID invites, the others accept, never two invites", function()
    local w = boot({ bob = true, high = true, config = cfg({ test_characters = { HIGH_HUNTER } }) })
    w.ann_says_hello()
    w.bob_says_hello()
    w.frames(1.1)
    w.from_ann("RELINK", { st = 4 }, BOB_ID)
    w.from_ann("RELINK", { st = 4 })
    w.game.sdk.fire(fakes.LEAVE_SYNC, { 0, {}, 1, 1 })
    w.frames(3.3)
    t.ok(w.logged("relink: your friend%(s%) .* left too; the one with the lowest hunter ID invites: accepting an "
        .. "Environment Link invite from any of 2 friends who left"))
    t.eq(#w.game.called("inviteLinkPartySync"), 0, "this PC has the highest hunter ID: it does not invite")
    w.game.sync_invites[ANN_HUNTER] = { password = "pw-secret", stage = 4 }
    w.frames(1.1)
    t.eq(w.game.called("acceptInviteLinkPartySync")[1].args[1], w.ann.hunter)
    no_personal_data(w)
end)

t.test("parts: step 6 with four players: Bob and Cid drop with this PC, Bob (lowest of those) invites", function()
    local w = boot({ cid = true, high = true, config = cfg({ test_characters = { HIGH_HUNTER } }) })
    w.ann_says_hello()
    w.bob_says_hello()
    w.cid_says_hello()
    w.frames(1.1)
    t.ok(w.logged("link: 3 of 3 Link Party member%(s%) modded and compatible"))
    w.from_ann("RELINK", { st = 4 }, CID_ID)
    w.from_ann("RELINK", { st = 4 }, BOB_ID)
    w.game.sdk.fire(fakes.LEAVE_SYNC, { 0, {}, 1, 1 })
    w.frames(3.3)
    t.eq(#w.game.called("inviteLinkPartySync"), 0)
    w.game.sync_invites[BOB_HUNTER] = { password = "pw-secret", stage = 4 }
    w.frames(1.1)
    local calls = w.game.called("acceptInviteLinkPartySync")
    t.eq(#calls, 1)
    t.eq(calls[1].args[1], w.bob.hunter)
    -- this PC with the lowest ID of the four would invite instead
    local w2 = boot({ cid = true, config = cfg() })
    w2.ann_says_hello()
    w2.bob_says_hello()
    w2.cid_says_hello()
    w2.frames(1.1)
    w2.from_ann("RELINK", { st = 4 }, CID_ID)
    w2.from_ann("RELINK", { st = 4 })
    w2.game.sdk.fire(fakes.LEAVE_SYNC, { 0, {}, 1, 1 })
    w2.frames(3.3)
    t.eq(#w2.game.called("inviteLinkPartySync"), 1)
    t.eq(#w2.game.called("acceptInviteLinkPartySync"), 0)
    no_personal_data(w)
    no_personal_data(w2)
end)

t.test("parts: step 6 refused by the game stops for the session and falls back to the hunt (step 5)", function()
    local w = boot({ config = cfg() })
    w.ann_says_hello()
    w.frames(1.1)
    w.game.refuse.sync = "ignore"
    w.from_ann("RELINK", { st = 4 })
    w.game.sync_invites[ANN_HUNTER] = { password = "pw-secret", stage = 4 }
    w.frames(32)
    t.ok(w.logged("relink: stopped for this session: the game did not do it: not back in Environment Link after 30 s"))
    t.ok(w.app.parts.status.relink:find("the party regroups at the hunt %(step 5%)"), w.app.parts.status.relink)
    w.from_ann("RELINK", { st = 4 })
    w.frames(2)
    t.eq(#w.game.called("acceptInviteLinkPartySync"), 1, "never again this session")
    local _, why = w.app.parts.act_gate("relink")
    t.ok(why:find("^stopped for this session"), why)

    local w2 = boot({ config = cfg() })
    w2.ann_says_hello()
    w2.frames(1.1)
    w2.from_ann("RELINK", { st = 4 })
    w2.frames(122)
    t.ok(w2.logged("relink: no Environment Link invite from friend%(s%) %.%.%.0001 within 120 s: the party regroups at the hunt"))
end)

t.test("parts: step 6 learns an Environment Link accept made by hand, roles only", function()
    local w = boot({ config = cfg() })
    w.ann_says_hello()
    w.frames(1.1)
    w.game.sync_invites[ANN_USER] = { password = "pw-secret", stage = 4 }
    by_hand(w, NRM, SYNC_SIG, w.ann.user, nil, "pw-secret", true)
    w.frames(0.2)
    t.same(w.store.files[LEARNED].relink_accept.args, { "inviter.user", "none", "invite.password", "bool:true" })
    t.no(json.encode(w.store.files[LEARNED]):find("pw-secret", 1, true))
    t.ok(w.logged("relink: learned from your accept by hand: NetworkRequestManager%.acceptInviteLinkPartySync%(Guid = "
        .. "the inviter's user ID, callback = none %(no callback%), String = the invite's own password field, Boolean = true%)"))
    no_personal_data(w)
end)

t.test("parts: step 7 records the leader's step through the follower's own controller, and never echoes it", function()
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
    t.ok(w.app.parts.status.follow_story:find("^ready, acts at safe moments"), w.app.parts.status.follow_story)

    -- A follower (the default) sends nothing; the PC that leads sends.
    local ctrl = w.game.activate(12)
    w.game.sdk.fire("setClearObjective", { 0, ctrl, 12, 3, 1 })
    w.frames(0.2)
    t.ok(w.logged("follow: your game recorded objective %(12, 3, 1%); not sent %(this PC follows; only the leader's PC sends%)"))
    t.eq(#w.sent("STORY_STEP"), 0)
    w.imgui.toggle[parts.LEAD_LABEL] = true
    w.draw()
    w.frames(1.1)
    t.eq(w.store.files["seamless_coop/config.json"].follow_lead, true)
    t.ok(w.app.parts.status.follow_story:find("^ready, leads: sends your story steps"), w.app.parts.status.follow_story)
    w.game.sdk.fire("setClearObjective", { 0, ctrl, 12, 4, 1 })
    w.frames(0.2)
    t.ok(w.logged("follow: your game recorded objective %(12, 4, 1%) at story 250; step 1 sent to 1 friend%(s%)"))
    t.eq(#w.sent("STORY_STEP"), 1)
    w.game.sdk.fire("setMissionClear", { 0, ctrl })
    w.frames(0.2)
    local out = w.sent("STORY_STEP")
    t.eq(out[2].d.k, "mission_clear")
    t.same(out[2].d.a, { 12 }, "the leader's mission")
    w.from_ann("STORY_STEP", { q = 1, k = "objective", a = json.array({ 12, 6, 1 }), ps = 250 })
    w.frames(1.2)
    t.ok(w.logged("step 1 from peer %.%.%.0001 %(objective %(12, 6, 1%) at story 250%): refused: this PC leads the "
        .. "story: it never records a friend's steps"))
    t.eq(#w.game.called("setClearObjective"), 0)
    w.imgui.toggle[parts.LEAD_LABEL] = false
    w.draw()
    w.frames(1.1)

    w.game.talking = true
    w.from_ann("STORY_STEP", { q = 2, k = "objective", a = json.array({ 12, 5, 1 }), ps = 250 })
    w.from_ann("STORY_STEP", { q = 3, k = "objective", a = json.array({ 12, 4, 1 }), ps = 250 })
    w.from_ann("STORY_STEP", { q = 4, k = "objective", a = json.array({ 99, 1, 1 }), ps = 250 })
    w.frames(1.2)
    t.ok(w.logged("follow: step 2 from peer %.%.%.0001 %(objective %(12, 5, 1%) at story 250%): queued"))
    t.ok(w.logged("step 3 from peer %.%.%.0001 %(objective %(12, 4, 1%) at story 250%): already_done"))
    t.no(w.logged("follow: calling"), "waits while talking")
    w.game.talking = false
    w.frames(1.1)
    t.ok(w.logged("follow: calling MissionController%.setClearObjective%(mission = 12, objective = 5, Boolean = true%) "
        .. "%[the leader's own game call, from peer %.%.%.0001%], on your controller of mission 12"))
    t.same(ctrl.steps, { { 12, 5, true } })
    t.ok(w.logged("follow: the game did it: recorded; your story point 250 before, 250 after"))
    t.ok(w.logged("follow: step objective %(99, 1, 1%) from peer %.%.%.0001 not recorded: your game has no active "
        .. "mission 99"))
    t.eq(#w.sent("STORY_STEP"), 2, "the mod's own call is not sent on as a step")

    w.from_ann("STORY_STEP", { q = 5, k = "mission_clear", a = json.array({ 12 }), ps = 200 })
    w.frames(0.3)
    t.ok(w.logged("step 5 from peer %.%.%.0001 %(mission_clear %(12%) at story 200%): refused: your story is ahead"))
    no_personal_data(w)
end)

t.test("parts: step 7 checks the story point again just before writing: a save that moved ahead is never written", function()
    local w = boot({ config = cfg() })
    w.ann_says_hello()
    w.frames(1.1)
    local ctrl = w.game.activate(12)
    w.game.talking = true
    w.from_ann("STORY_STEP", { q = 1, k = "objective", a = json.array({ 12, 5, 1 }), ps = 250 })
    w.frames(1.2)
    t.ok(w.logged("step 1 from peer %.%.%.0001 %(objective %(12, 5, 1%) at story 250%): queued"))
    w.game.progress = 270 -- your own story moved on while the step waited for the end of the conversation
    w.game.talking = false
    w.frames(1.1)
    t.ok(w.logged("follow: step objective %(12, 5, 1%) from peer %.%.%.0001 not recorded: your story point is 270 now, "
        .. "the step was taken at 250: never written %(P1%)"))
    t.eq(#w.game.called("setClearObjective"), 0)
    t.same(ctrl.steps or {}, {})
    no_personal_data(w)
end)

t.test("parts: step 7 with three players records only the one leader's steps", function()
    local w = boot({ bob = true, config = cfg() })
    w.ann_says_hello()
    w.bob_says_hello()
    w.frames(1.1)
    local ctrl = w.game.activate(12)
    w.from_ann("STORY_STEP", { q = 1, k = "objective", a = json.array({ 12, 5, 1 }), ps = 250 })
    w.frames(0.2)
    -- Bob ticked "leads" too by mistake
    w.from_ann("STORY_STEP", { q = 1, k = "objective", a = json.array({ 12, 7, 1 }), ps = 250 }, BOB_ID)
    w.frames(1.2)
    t.ok(w.logged("step 1 from peer %.%.%.0002 %(objective %(12, 7, 1%) at story 250%): refused: friend %.%.%.0001 "
        .. "leads already: one leader only"))
    t.same(ctrl.steps, { { 12, 5, true } }, "only Ann's step")
    no_personal_data(w)
end)

t.test("parts: a learned.json holding anything but roles is not used", function()
    local w = boot({ config = cfg(), learned = { auto_accept = { method = "NRM.acceptInviteLinkPartyQuest",
        args = { ANN_HUNTER, "none" } }, relink_accept = { method = "os.execute", args = {} } } })
    t.ok(w.logged("learned%.json: the auto_accept entry is not a known call with roles only; not used"))
    t.ok(w.logged("learned%.json: the relink_accept entry is not a known call with roles only; not used"))
    t.eq(w.app.parts.learned.auto_accept, nil)
    t.ok(w.logged("ready: all 67 game entries found, every feature on"))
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
    t.ok(app.parts.status.auto_accept:find("^unavailable: 5 of 6 game entries missing"), app.parts.status.auto_accept)
    t.ok(app.parts.status.relink:find("^unavailable"), app.parts.status.relink)
    local ready
    for _, l in ipairs(app.log:lines()) do
        if l:find("NOT READY: 12 of 67 game entries missing, features off: auto_accept, join_guard, link_checks, relink", 1, true) then ready = l end
    end
    t.ok(ready, "the plain NOT READY line")
end)

-- Build 7 ------------------------------------------------------------------------------------------------------------
local HIGH_HUNTER = "0d000000-0001-0001-0101-010101010101" -- boot({ high = true }): above Ann's, so Ann invites
local LEAVE_STORY, LEAVE_NONE = { 0, {}, 1, 1 }, { 0, {}, 0, 0 }

local function linked(w, on)
    w.me.sync, w.ann.sync = on, on
end
-- Time passes with Ann's mod still talking (a heartbeat every 2 s), so her PC stays a friend with the mod.
local function wait(w, seconds, story)
    while seconds > 0 do
        local step = math.min(2, seconds)
        w.frames(step)
        seconds = seconds - step
        w.from_ann("HEARTBEAT", { st = "idle", story = story or 250, ms = 0, seg = 0, t = 6 })
    end
end

t.test("parts: no Link Party list is read while the game joins Environment Link or a session, 5 s after, nor while the mod is off", function()
    local w = boot({ config = cfg() })
    w.ann_says_hello()
    w.frames(1.1)
    t.ok(w.logged("join_pause: on, leaves the Link Party list alone while this PC joins Environment Link"))
    local n = w.game.list_reads
    w.game.joining = true
    wait(w, 5)
    t.eq(w.game.list_reads, n, "no read while the game joins")
    t.ok(w.logged("party: the game is joining Environment Link: the Link Party list is left alone until it is done"))
    w.game.joining = false
    w.frames(3)
    t.eq(w.game.list_reads, n, "held a few seconds after the game finished joining")
    w.frames(3.1)
    t.ok(w.game.list_reads > n, "read again")
    t.ok(w.logged("party: the game finished joining after %d+ s, then 5 s held: Link Party list read again"))
    -- A Link Party or hunt join (joinSession) holds the reads too, until its callback and 5 s after.
    n = w.game.list_reads
    w.game.sdk.fire("joinSession", { 0, {}, 2, 7, 0 })
    w.frames(10)
    t.eq(w.game.list_reads, n, "no read while a session join waits for its callback")
    t.ok(w.logged("party: the game is joining a session %(joinSession%): the Link Party list is left alone until it is done"))
    w.game.sdk.fire("joinSessionCallback", { 0, {}, 1, 0, 0 })
    w.frames(4)
    t.eq(w.game.list_reads, n)
    w.frames(2.1)
    t.ok(w.game.list_reads > n, "read again after the callback and the hold")
    -- A join answered at once (0.3 s, between two of the mod's ticks) holds the reads just the same.
    w.frames(1.1)
    n = w.game.list_reads
    w.game.sdk.fire("joinSession", { 0, {}, 2, 7, 0 })
    w.frames(0.3)
    w.game.sdk.fire("joinSessionCallback", { 0, {}, 1, 0, 0 })
    w.frames(4.6)
    t.eq(w.game.list_reads, n, "no read for 5 s after a join that was answered at once")
    w.frames(1.5)
    t.ok(w.game.list_reads > n, "read again")
    t.eq(w.game.wrapped, 0, "no member was ever handed to Lua as a game object")
    -- A join whose callback never comes holds the reads 60 s at most.
    n = w.game.list_reads
    w.game.sdk.fire("joinSession", { 0, {}, 2, 7, 0 })
    w.frames(62)
    t.eq(w.game.list_reads, n)
    w.frames(6)
    t.ok(w.game.list_reads > n, "read again after 60 s and the hold")
    w.keys[0x11], w.keys[0x7B] = true, true
    w.frames(0.1)
    w.keys[0x11], w.keys[0x7B] = false, false
    t.eq(w.app.cfg:get("enabled"), false)
    n = w.game.list_reads
    w.frames(3)
    t.eq(w.game.list_reads, n, "the kill switch stops the reads too")
end)

t.test("parts: step 6b: the re-link at once got no friend back; 6b sends the game's own invite once the story event ends",
    function()
    local w = boot({ config = cfg({ part_relink_later = true }) })
    linked(w, true)
    w.ann_says_hello()
    w.frames(1.1)
    t.ok(w.logged("relink_later: on, after a story drop, the lowest hunter ID sends the game's own Environment Link invite"))
    w.game.refuse.invite = "ignore"
    w.game.talking = true -- the story event plays
    linked(w, false)
    w.game.sdk.fire(fakes.LEAVE_SYNC, LEAVE_STORY)
    wait(w, 66)
    t.ok(w.logged("relink: stopped for this session: the game did not do it: no friend back in Environment Link after 60 s"))
    t.ok(w.app.parts.status.relink:find("step 6b re%-links with the game's own invite"), w.app.parts.status.relink)
    t.ok(w.logged("relink_later: Environment Link dropped %(your game left it for a story event %(leaveLinkPartySync, "
        .. "option 1%)%); this PC sends the game's invite when the game allows a link"))
    t.ok(w.logged("relink_later: the game says Environment Link allowed here: true, safe moment: false"))
    t.eq(#w.game.called("reqLinkPartySyncInvite"), 0, "not while the story event plays")
    w.game.talking = false
    w.frames(1.1)
    local calls = w.game.called("reqLinkPartySyncInvite")
    t.eq(#calls, 1)
    t.eq(calls[1].args[1], w.game.huds[2], "the game's own Link Party HUD")
    local line = w.logged("relink_later: calling ")
    t.ok(line and line:find("cGUINetworkRequest%.reqLinkPartySyncInvite%(app%.GUI020011 = the game's own Link Party "
        .. "HUD %[read: the live app%.GUI020011 in app%.GUIManager, as the public ZachAR3/MH%-Wilds%-SC mod makes this "
        .. "call %(seen working live 21%-22 Nov 2026%)%]%), static, the game makes its own callback"), line)
    w.frames(1.1)
    t.ok(w.logged("relink_later: the game did it: friends back in Environment Link %d+ s after the drop %(try 1%)"))
    t.ok(w.logged("relink_later: back in Environment Link by the game's own invite %(step 6b%)"))
    no_personal_data(w)
end)

t.test("parts: step 6b with step 6 off waits while the game allows no link here, invites once it does, and again at "
    .. "the next drop", function()
    local w = boot({ config = cfg({ part_relink = false, part_relink_later = true }) })
    linked(w, true)
    w.ann_says_hello()
    w.frames(1.1)
    w.game.can_sync = false
    linked(w, false)
    w.game.sdk.fire(fakes.LEAVE_SYNC, LEAVE_STORY)
    w.frames(1.2)
    t.eq(#w.sent("RELINK"), 1, "step 6 is off: 6b tells the friends why their link dropped")
    wait(w, 30)
    t.ok(w.logged("relink_later: the game says Environment Link allowed here: false, safe moment: true"))
    t.eq(#w.game.called("reqLinkPartySyncInvite"), 0)
    w.game.can_sync = true
    w.frames(1.1)
    t.ok(w.logged("relink_later: the game says Environment Link allowed here: true, safe moment: true"))
    t.eq(#w.game.called("reqLinkPartySyncInvite"), 1)
    t.eq(#w.sent("RELINK"), 2, "friends with step 6 on accept it themselves")
    w.frames(1.1)
    t.ok(w.logged("relink_later: the game did it: friends back in Environment Link"))

    linked(w, false)
    w.game.sdk.fire(fakes.LEAVE_SYNC, LEAVE_STORY)
    w.frames(2.2)
    t.eq(#w.game.called("reqLinkPartySyncInvite"), 2, "again at the next story drop")
    wait(w, 12)

    linked(w, false)
    w.game.sdk.fire(fakes.LEAVE_SYNC, LEAVE_NONE)
    w.frames(2.2)
    t.ok(w.logged("relink_later: Environment Link dropped: your game left it with option 0, not a story event: 6b does "
        .. "nothing, link by hand"))
    linked(w, true)
    wait(w, 12)
    w.game.leave_flag = true
    linked(w, false)
    w.frames(2.2)
    t.ok(w.logged("relink_later: Environment Link dropped %(your game's own flag _IsLeaveStoryEvent is set%)"))
    t.eq(#w.game.called("reqLinkPartySyncInvite"), 3)
    w.game.leave_flag = false
    wait(w, 12)
    linked(w, false)
    wait(w, 8)
    t.no(w.logged("relink_later: Environment Link dropped and no story event was seen"), "a friend's word may come late")
    wait(w, 6)
    t.ok(w.logged("relink_later: Environment Link dropped and no story event was seen on this PC or from a friend: 6b "
        .. "does nothing, link by hand"))
    t.eq(#w.game.called("reqLinkPartySyncInvite"), 3)
    no_personal_data(w)
end)

t.test("parts: step 6b stops for the session when the game answers its invite with an error", function()
    local w = boot({ config = cfg({ part_relink = false, part_relink_later = true }) })
    linked(w, true)
    w.ann_says_hello()
    w.frames(1.1)
    w.game.refuse.menu = "error"
    linked(w, false)
    w.game.sdk.fire(fakes.LEAVE_SYNC, LEAVE_STORY)
    w.frames(2.2)
    t.ok(w.logged("relink_later: stopped for this session: the game raised an error"))
    linked(w, true)
    w.frames(2)
    linked(w, false)
    w.game.sdk.fire(fakes.LEAVE_SYNC, LEAVE_STORY)
    w.frames(3)
    t.eq(#w.game.called("reqLinkPartySyncInvite"), 1, "never again this session")
end)

t.test("parts: step 6b on a friend's PC says when the invite is there and what the game's own check says; a person "
    .. "behind sees the invite's story point; it accepts nothing itself", function()
    local w = boot({ high = true, config = cfg({ part_relink = false, part_relink_later = true,
        test_characters = { HIGH_HUNTER } }) })
    linked(w, true)
    w.ann_says_hello()
    w.frames(1.1)
    w.from_ann("HEARTBEAT", { st = "idle", story = 250, ms = 0, seg = 0, t = 3, i6 = true }) -- Ann can send 6b's invite
    w.game.join_code = 7
    linked(w, false)
    w.from_ann("RELINK", { st = 4 })
    w.frames(1.2)
    t.ok(w.logged("relink_later: Environment Link dropped %(friend %.%.%.0001's game left it for a story event%); a "
        .. "friend sends the invite"))
    w.game.sync_invites[ANN_HUNTER] = { password = "pw-secret", stage = 4, host = 300 }
    w.frames(1.1)
    t.ok(w.logged("relink_later: the game's isEnableJoinAcceptPartySync says FAKE_STORY_BEHIND %(7%); the invite's "
        .. "story point 300, yours 250"))
    t.ok(w.logged("relink_later: your friend's Environment Link invite is here: press Y on the game's notice, then Yes"))
    t.eq(#w.game.calls, 0, "nothing called: the player accepts")
    no_personal_data(w)
end)

-- A follower at mission 12 with objective 5 active; the leader (Ann) has 6 active and sends the clear of 5.
local function world_case(opts)
    local w = boot({ config = cfg() })
    w.ann_says_hello()
    w.frames(1.1)
    local ctrl = w.game.activate(12, { 5 })
    w.game.world_follows = false
    w.game.states_work = opts.states_work ~= false
    w.from_ann("OBJECTIVES", { m = 12, en = json.array({ 6 }), cl = json.array({ 5 }) })
    w.from_ann("STORY_STEP", { q = 1, k = "objective", a = json.array({ 12, 5, 1 }), ps = 250 })
    w.frames(1.2)
    t.ok(w.logged("follow: the game did it: recorded; your story point 250 before, 250 after"))
    w.from_ann("STORY_STEP", { q = 2, k = "objective_state", a = json.array({ 12, 6, 1 }), ps = 250 })
    w.frames(1.1)
    t.no(w.logged("step 2 from peer"), "the leader's states are not used before step 7b")
    return w, ctrl
end

t.test("parts: step 7 world check: a friend's world that does not follow gets step 7b, then follows", function()
    local w, ctrl = world_case({})
    wait(w, 30)
    t.ok(w.logged("follow: world check: your world did not follow the leader's: your active objectives %(5%), the "
        .. "leader's %(6%)%. Next way, step 7b"))
    t.ok(w.logged("follow_states: calling MissionController%.setObjectiveState%(objective = 5, state = CLEAR %(3%)%) %[the "
        .. "objective the leader's recorded step cleared, from peer %.%.%.0001%]"))
    t.ok(w.logged("follow_states: calling MissionController%.setObjectiveState%(objective = 6, state = ENABLE %(1%)%) %[the "
        .. "leader's active objectives, from peer %.%.%.0001%]"))
    wait(w, 6)
    t.ok(w.logged("follow: world check: your world follows the leader's: active objectives %(6%) match %(step 7b: clears "
        .. "and states%)"))
    t.same(ctrl.enabled, { 6 })
    w.from_ann("STORY_STEP", { q = 3, k = "objective_state", a = json.array({ 12, 6, 3 }), ps = 250 })
    w.from_ann("STORY_STEP", { q = 4, k = "objective_state", a = json.array({ 12, 7, 0 }), ps = 250 })
    w.frames(1.2)
    t.ok(w.logged("follow_states: calling MissionController%.setObjectiveState%(objective = 6, state = CLEAR %(3%)%) %[the "
        .. "leader's own game call"))
    t.ok(w.logged("follow: state WAIT %(0%) %(12, 7, 0%) from peer %.%.%.0001 not recorded: not a forward state"))
    no_personal_data(w)
end)

t.test("parts: step 7 world check: when step 7b does not move the world either, following stops for the session",
    function()
    local w = world_case({ states_work = false })
    wait(w, 30)
    t.ok(w.logged("Next way, step 7b"))
    wait(w, 31)
    t.ok(w.logged("follow: stopped for this session: your world did not follow the leader's: your active objectives "
        .. "%(5%), the leader's %(6%); step 7b did not move it either"))
    t.ok(w.logged("follow: following is off for this session; the party regroups at the hunt %(step 5%)"))
    w.from_ann("STORY_STEP", { q = 3, k = "objective", a = json.array({ 12, 8, 1 }), ps = 250 })
    w.frames(1.2)
    t.ok(w.logged("step 3 from peer %.%.%.0001 %(objective %(12, 8, 1%) at story 250%): refused: stopped for this session"))
end)

t.test("parts: step 7 with a person behind or ahead writes nothing, step 7b included", function()
    local w = boot({ config = cfg() })
    w.ann_says_hello(260)
    w.frames(1.1)
    local ctrl = w.game.activate(12, { 5 })
    w.from_ann("OBJECTIVES", { m = 12, en = json.array({ 6 }), cl = json.array({ 5 }) })
    w.from_ann("STORY_STEP", { q = 1, k = "objective", a = json.array({ 12, 5, 1 }), ps = 260 })
    wait(w, 40, 260)
    t.ok(w.logged("step 1 from peer %.%.%.0001 %(objective %(12, 5, 1%) at story 260%): refused: your story is behind"))
    t.same(ctrl.steps, {})
    t.no(w.logged("world check"))

    local w2, c2 = world_case({})
    w2.game.progress = 260 -- this save moved ahead of the leader's step before the check
    wait(w2, 30)
    t.ok(w2.logged("follow: state CLEAR %(3%) %(12, 5, 3%) from peer %.%.%.0001 not recorded: your story point 260 is "
        .. "not the leader's 250"))
    t.ok(w2.logged("follow: state ENABLE %(1%) %(12, 6, 1%) from peer %.%.%.0001 not recorded: your story point 260"))
    t.same(c2.steps, { { 12, 5, true } }, "only the step recorded at the same story point")
    w2.from_ann("STORY_STEP", { q = 3, k = "objective", a = json.array({ 12, 6, 1 }), ps = 250 })
    w2.frames(1.2)
    t.ok(w2.logged("step 3 from peer %.%.%.0001 %(objective %(12, 6, 1%) at story 250%): refused: your story is ahead"))
end)

t.test("parts: step 7's leader sends its active objectives whenever they change", function()
    local w = boot({ config = cfg({ follow_lead = true }) })
    w.ann_says_hello()
    w.frames(1.1)
    local ctrl = w.game.activate(12, { 4 })
    w.game.sdk.fire("setClearObjective", { 0, ctrl, 12, 3, 1 })
    w.frames(1.2)
    local out = w.sent("OBJECTIVES")
    t.eq(#out, 1)
    t.eq(out[1].d.m, 12)
    t.same(out[1].d.en, { 4 })
    w.frames(2)
    t.eq(#w.sent("OBJECTIVES"), 1, "unchanged: not sent again")
    ctrl.enabled = { 5 }
    w.frames(1.1)
    t.same(w.sent("OBJECTIVES")[2].d.en, { 5 })
end)


-- Build 8 ------------------------------------------------------------------------------------------------------------
local function objective(w, q, o, story)
    w.from_ann("STORY_STEP", { q = q, k = "objective", a = json.array({ 12, o, 1 }), ps = story or 250 })
end
local function objectives(w, en, cl)
    w.from_ann("OBJECTIVES", { m = 12, en = json.array(en), cl = json.array(cl) })
end
local function following(w)
    t.no(w.logged("following is off for this session"))
    t.ok(w.app.parts.status.follow_story:find("^ready, acts at safe moments"), w.app.parts.status.follow_story)
end

t.test("parts: step 7, friends right after the leader: the leader's first step came before this mission ran here; "
    .. "following goes on and the older objective is cleared too", function()
    local w = boot({ config = cfg() })
    w.ann_says_hello()
    w.frames(1.1)
    objective(w, 1, 1) -- the leader cleared objective 1; mission 12 does not run here yet
    objectives(w, { 2 }, { 1 })
    w.frames(1.2)
    t.ok(w.logged("follow: step objective %(12, 1, 1%) from peer %.%.%.0001 not recorded: your game has no active mission 12"))
    local ctrl = w.game.activate(12, { 1, 2 })
    objective(w, 2, 2)
    objectives(w, { 3 }, { 1, 2 })
    w.frames(1.2)
    t.same(ctrl.enabled, { 1, 3 })
    wait(w, 32)
    t.ok(w.logged("follow: world check: your world has what the leader has active %(3%); older objectives %(1%) are still "
        .. "open here and cleared at the leader's: clearing them too %(step 7b%)"))
    t.ok(w.logged("follow_states: calling MissionController%.setObjectiveState%(objective = 1, state = CLEAR %(3%)%) %[the "
        .. "leader's own list of cleared objectives"))
    wait(w, 8)
    t.ok(w.logged("follow: world check: your world follows the leader's: active objectives %(3%) match"))
    t.same(ctrl.enabled, { 3 })
    following(w)
    objective(w, 3, 3)
    w.frames(1.2)
    t.same(ctrl.steps[#ctrl.steps], { 12, 3, true }, "the next step is recorded")
    no_personal_data(w)
end)

t.test("parts: step 7, a late joiner whose older objective does not clear: one try, following goes on", function()
    local w = boot({ config = cfg() })
    local ctrl = w.game.activate(12, { 1 })
    w.frames(5)
    w.ann_says_hello() -- joins when the leader is at objective 4
    w.frames(1.1)
    w.game.states_work = false
    objective(w, 9, 4)
    objectives(w, { 5 }, { 1, 2, 3, 4 })
    wait(w, 70)
    t.same(ctrl.enabled, { 1, 5 })
    t.ok(w.logged("active objectives %(5%) are there %(step 7: objective clears alone%); open only here: %(1%), yours to finish"))
    following(w)
    objective(w, 10, 5)
    objectives(w, { 6 }, { 1, 2, 3, 4, 5 })
    wait(w, 70)
    t.eq(w.count("setObjectiveState%(objective = 1, state = CLEAR"), 1, "one try each, no retry at the next step")
    t.same(ctrl.enabled, { 1, 6 })
    following(w)
end)

t.test("parts: step 7, a friend one objective ahead in the same mission never stops following", function()
    local w = boot({ config = cfg() })
    w.ann_says_hello()
    w.frames(1.1)
    local ctrl = w.game.activate(12, { 5 })
    objective(w, 1, 5)
    objectives(w, { 6 }, { 5 })
    w.frames(1.2)
    ctrl.enabled, ctrl.cleared = { 7 }, { 5, 6 } -- this player finished objective 6 before the leader
    wait(w, 70)
    t.ok(w.logged("active objectives %(6%) are there .*; open only here: %(7%), yours to finish"))
    t.no(w.logged("follow_states: calling"))
    following(w)
end)

t.test("parts: step 7's leader sends its objective lists again when a friend joins later", function()
    local w = boot({ config = cfg({ follow_lead = true }) })
    local ctrl = w.game.activate(12, { 4 })
    ctrl.cleared = { 3 }
    w.ann_says_hello()
    w.frames(1.1)
    w.game.sdk.fire("setClearObjective", { 0, ctrl, 12, 3, 1 })
    w.frames(1.2)
    t.eq(#w.sent("OBJECTIVES"), 1)
    t.same(w.sent("OBJECTIVES")[1].d.cl, { 3 })
    w.from_ann("BYE", { reason = "shutdown" })
    w.frames(0.3)
    w.ann_says_hello()
    w.frames(1.1)
    t.eq(#w.sent("OBJECTIVES"), 2, "Ann is back: she gets the lists as they are now")
end)

t.test("parts: step 7 says whether a mission clear moved the story, and what to do when it did not", function()
    local w = boot({ config = cfg() })
    w.ann_says_hello()
    w.frames(1.1)
    w.game.activate(12, { 5 })
    w.from_ann("STORY_STEP", { q = 1, k = "mission_clear", a = json.array({ 12 }), ps = 250 })
    w.frames(1.2)
    t.ok(w.logged("follow: mission clear called; your story point 250 before, 250 right after"))
    t.no(w.logged("follow: the game did it"), "a call alone is not said to have worked")
    wait(w, 32, 300)
    t.ok(w.logged("follow: the mission clear did not move your story as far as the leader's %(yours 250, theirs 300%): "
        .. "finish this mission yourself"))
    t.ok(w.app.parts.status.follow_story:find("^behind: the mission clear did not move your story"), w.app.parts.status.follow_story)
    w.draw()
    t.ok(w.imgui.has_text("finish this mission yourself"))
    objective(w, 2, 1, 300)
    w.frames(1.2)
    t.ok(w.logged("step 2 from peer .* refused: your story is behind"))
    w.game.progress = 300 -- finished by hand
    wait(w, 3, 300)
    t.ok(w.logged("follow: your story point is 300, the leader's 300: the leader's steps are followed again"))
    following(w)

    local w2 = boot({ config = cfg() })
    w2.ann_says_hello()
    w2.frames(1.1)
    w2.game.activate(12, { 5 })
    w2.from_ann("STORY_STEP", { q = 1, k = "mission_clear", a = json.array({ 12 }), ps = 250 })
    w2.frames(1.2)
    w2.game.progress = 300
    wait(w2, 4, 300)
    t.ok(w2.logged("follow: the game did it: the mission clear moved your story point from 250 to 300, the same as the leader's"))
    following(w2)
end)

t.test("parts: the hunt (step 5) works alone: step 7 stopped, step 6 refused, their tasks switched off after faults", function()
    local w = boot({ config = cfg({ part_relink = false, part_relink_later = true }), learned = { auto_accept = ACCEPT_QUEST } })
    linked(w, true)
    w.ann_says_hello()
    w.frames(1.1)
    w.game.refuse.menu = "error"
    linked(w, false)
    w.game.sdk.fire(fakes.LEAVE_SYNC, LEAVE_STORY)
    w.frames(2.2)
    t.ok(w.logged("relink_later: stopped for this session"))
    w.app.parts.follow.check_progress = function() error("a fault in step 7") end
    wait(w, 12)
    t.ok(w.logged("task step follow_story disabled after repeated faults"))
    invite(w, ANN_HUNTER, 12)
    wait(w, 2)
    t.eq(#w.game.called("acceptInviteLinkPartyQuest"), 1)
    t.ok(w.logged("auto_accept: the game did it: the invite for mission 12 is taken"))

    local w2 = boot({ config = cfg({ part_relink = false, part_follow_story = false }), learned = { auto_accept = ACCEPT_QUEST } })
    w2.ann_says_hello()
    w2.frames(1.1)
    invite(w2, ANN_HUNTER, 12)
    t.eq(#w2.game.called("acceptInviteLinkPartyQuest"), 1, "steps 6 and 7 off")
end)

t.test("parts: step 5 with empty ID fields: after 10 s the game's getters are asked, and the hunt still works", function()
    local w = boot({ config = cfg(), learned = { auto_accept = ACCEPT_QUEST } })
    t.ok(w.logged("party: your own hunter ID is there, read from the game's field %(Net_UserParam%.HunterId%)"))
    no_personal_data(w)
    package.loaded["seamless_coop.main"] = nil
    local w2 = boot({ config = cfg(), learned = { auto_accept = ACCEPT_QUEST }, fields_empty = true })
    t.eq(w2.app.self_hunter, nil)
    t.eq(w2.game.wrapped, 0)
    w2.frames(10)
    t.ok(w2.logged("party: your own hunter ID is there, read from the game's getter %(get_HunterId%): its field was empty"))
    t.eq(w2.app.self_hunter, MY_HUNTER)
    w2.frames(5)
    w2.ann_says_hello()
    w2.frames(1.1)
    invite(w2, ANN_HUNTER, 12)
    t.eq(#w2.game.called("acceptInviteLinkPartyQuest"), 1)
    no_personal_data(w2)
end)

-- Build 9: the hosting PC's hold ---------------------------------------------------------------------------------------
local LINK_TYPE, LOBBY_TYPE = 3, 1
local function joined(w, kind) -- both of the game's events for one join; raw pointers, as the game hands them over
    w.game.sdk.fire("onJoinMember", { 0, {}, w.game.memory.address_of(w.ann) })
    w.game.sdk.fire("evNetJoinMember", { 0, {}, kind or LINK_TYPE, 2, 1, w.ann.hunter })
end
local function alone(opts) -- this PC hosts, Ann is not in the party yet
    local w = boot(opts or { config = cfg() })
    table.remove(w.game.members, 2)
    w.frames(2.2)
    return w
end

t.test("parts: the hosting PC leaves the list alone from the game's event that a member joined until 5 s after, and "
    .. "logs that the event came first", function()
    local w = alone()
    t.ok(w.logged("join_host: on, leaves the Link Party list alone from the game's event that a member joined"))
    t.ok(w.logged("join_host: watching onJoinMember%(app%.Net_UserInfo%)"))
    t.ok(w.logged("join_host: watching evNetJoinMember%(app%.net_session_manager%.SESSION_TYPE, System%.Int32, "))
    local n, wrapped = w.game.list_reads, w.game.wrapped
    joined(w)
    w.frames(0.3)
    table.insert(w.game.members, w.ann)
    w.frames(4.6)
    t.eq(w.game.list_reads, n, "no read for 5 s after the event")
    t.ok(w.logged("join_host: the game says a member joined %(onJoinMember at %+0%.0 s%): the Link Party list is left alone "
        .. "until 5 s after"))
    w.frames(1.5)
    t.ok(w.game.list_reads > n, "read again")
    t.eq(w.game.wrapped, wrapped, "no game object handed to Lua")
    t.ok(w.logged("join_host: held %d%.%d s for 2 join event%(s%): onJoinMember at %+0%.0 s, evNetJoinMember %(Link Party%) "
        .. "at %+0%.0 s; Link Party list read again"))
    t.ok(w.logged("join_host: order: 1 new member%(s%) in the Link Party list, not there %d%.%d s ago; the join event "
        .. "%(onJoinMember%) came %d%.%d s ago, %d%.%d s after that reading: the event is first, or at most that much late"))
    t.ok(w.app.parts.status.join_host:find("^on, last: held "), w.app.parts.status.join_host)
    no_personal_data(w)
end)

t.test("parts: the hosting PC's log says when no join event came, and when it came after the member showed", function()
    local w = alone()
    table.insert(w.game.members, w.ann)
    w.frames(2.2)
    t.ok(w.logged("join_host: order: 1 new member%(s%) in the Link Party list, not there 1%.%d s ago; no join event came "
        .. "before that on this PC"))
    t.no(w.logged("join_host: the game says"))
    joined(w)
    w.frames(1.1)
    t.ok(w.logged("join_host: the game says a member joined .*; the new member showed in the list %d%.%d s before this "
        .. "event: too late to hold for it"))
    no_personal_data(w)
end)

t.test("parts: the event long before the member shows: the log says the event is first", function()
    local w = alone()
    joined(w)
    w.frames(9)
    table.insert(w.game.members, w.ann)
    w.frames(1.2)
    t.ok(w.logged("the join event %(onJoinMember%) came %d+%.%d s ago, %d%.%d s before that reading: the event is first"))
end)

t.test("parts: the host's hold has its own switch; off, the events hold nothing and write nothing", function()
    local w = alone({ config = cfg({ part_join_host = false }) })
    t.eq(w.game.sdk.hooks.onJoinMember, nil, "nothing watched")
    table.insert(w.game.members, w.ann)
    local n = w.game.list_reads
    w.frames(3)
    t.ok(w.game.list_reads >= n + 2)
    t.no(w.logged("join_host: order"))
    w.toggle("join_host", true)
    w.frames(1.2)
    w.toggle("join_host", false)
    n = w.game.list_reads
    joined(w)
    w.frames(3)
    t.ok(w.game.list_reads >= n + 2, "switched off again: no hold")
    -- The join pause of the PC that joins does not depend on it.
    n = w.game.list_reads
    w.game.sdk.fire("joinSession", { 0, {}, 2, 7, 0 })
    w.frames(3)
    t.eq(w.game.list_reads, n)
end)

t.test("parts: strangers joining a busy lobby all the time cannot keep the list and the hunt (step 5) held for good", function()
    local w = boot({ config = cfg(), learned = { auto_accept = ACCEPT_QUEST } })
    w.ann_says_hello()
    w.frames(1.1)
    local first, reads, held_from, longest = w.game.list_reads, w.game.list_reads, 0, 0
    invite(w, ANN_HUNTER, 12)
    for i = 1, 80 do
        joined(w, LOBBY_TYPE)
        w.frames(1)
        if i % 2 == 0 then w.from_ann("HEARTBEAT", { st = "idle", story = 250, ms = 0, seg = 0, t = 6 }) end
        if w.game.list_reads > reads then reads, held_from = w.game.list_reads, i end
        longest = math.max(longest, i - held_from)
    end
    t.ok(longest <= 22, "held " .. longest .. " s")
    t.ok(reads - first >= 12, "read in every pause between holds: " .. reads - first)
    t.ok(w.logged("evNetJoinMember %(session type 1%) at %+"))
    t.ok(w.logged("Link Party list read again, and for 5 s no new hold starts"))
    t.eq(#w.game.called("acceptInviteLinkPartyQuest"), 1, "the invite was accepted")
end)

t.test("parts: step 5 waits during the host's hold and accepts right after it", function()
    local w = boot({ config = cfg(), learned = { auto_accept = ACCEPT_QUEST } })
    w.ann_says_hello()
    w.frames(1.1)
    joined(w)
    invite(w, ANN_HUNTER, 12)
    w.frames(2)
    t.eq(#w.game.called("acceptInviteLinkPartyQuest"), 0, "waits")
    t.ok(w.app.parts.status.auto_accept:find("waits until the join is over"), w.app.parts.status.auto_accept)
    w.frames(5)
    t.eq(#w.game.called("acceptInviteLinkPartyQuest"), 1, "accepted")

    -- The same in this PC's own join, and for a leader who was not in the list yet when the invite came.
    local w2 = boot({ config = cfg({ part_join_host = false }), learned = { auto_accept = ACCEPT_QUEST } })
    w2.ann_says_hello()
    w2.frames(1.1)
    w2.game.sdk.fire("joinSession", { 0, {}, 3, 7, 0 })
    invite(w2, ANN_HUNTER, 12)
    w2.game.sdk.fire("joinSessionCallback", { 0, {}, 1, 0, 0 })
    w2.frames(4)
    t.eq(#w2.game.called("acceptInviteLinkPartyQuest"), 0, "waits in its own join too")
    w2.frames(3)
    t.eq(#w2.game.called("acceptInviteLinkPartyQuest"), 1, "accepted")
end)

t.test("parts: without evNetJoinMember on this game build the hold still works with onJoinMember; without that too it is "
    .. "unavailable and nothing else", function()
    local entry = "evNetJoinMember(app.net_session_manager.SESSION_TYPE, System.Int32, System.Boolean, System.Guid)"
    local w = alone({ config = cfg(), without = { ["app.MissionManager"] = entry } })
    t.ok(w.logged("ready: all 66 game entries found, every feature on"))
    t.ok(w.logged("registry: method not found: app%.MissionManager%.evNetJoinMember.*%(optional, nothing is switched off%)"))
    local n = w.game.list_reads
    w.game.sdk.fire("onJoinMember", { 0, {}, 0 })
    w.frames(4.5)
    t.eq(w.game.list_reads, n)
    local w2 = boot({ config = cfg(), without = { ["app.Net_UserInfoManager"] = "onJoinMember" } })
    t.ok(w2.app.parts.status.join_host:find("^unavailable: 1 of 2 game entries missing"), w2.app.parts.status.join_host)
    t.ok(w2.app.parts.status.auto_accept:find("^on"), w2.app.parts.status.auto_accept)
end)
