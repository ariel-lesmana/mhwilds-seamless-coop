local t = require("lib.t")
local fakes = require("fakes.reframework")
local build_check = require("seamless_coop.compat.build_check")
local registry = require("seamless_coop.compat.registry")
local sdk_env = require("seamless_coop.game.sdk_env")
local party = require("seamless_coop.game.party")
local story = require("seamless_coop.game.story")

local function member(over)
    local m = { valid = true, self = false, hunter = fakes.guid(0x0a1b2c3d, 1, 2, { 3, 4, 5, 6, 7, 8, 9, 10 }), name = "Ann",
                platform = 5, index = 1, progress = 250, sync = false }
    for k, v in pairs(over or {}) do m[k] = v end
    return m
end

local lines
local log = setmetatable({}, { __index = function(_, level)
    return function(_, fmt, ...) lines[#lines + 1] = level .. " " .. string.format(fmt, ...) end
end })

local function adapters(game)
    lines = {}
    local report = build_check.resolve(registry, sdk_env.new(game.sdk))
    t.ok(report.core_ok)
    t.eq(#report.failures, 0, "registry fully resolved by the fake game")
    return party.new(game.sdk, report.resolved, log), story.new(game.sdk, report.resolved)
end

t.test("party: reads valid Link Party members and formats hunter IDs", function()
    local game = fakes.game({ members = {
        member({ self = true, name = "Me", index = 0, hunter = fakes.guid(1, 2, 3, { 0, 0, 0, 0, 0, 0, 0, 255 }) }),
        member(),
        member({ valid = false, name = "Ghost" }),
    } })
    local p = adapters(game)
    local list = p.members()
    t.eq(#list, 2)
    t.ok(list[1].self)
    t.eq(list[1].hunter, "00000001-0002-0003-0000-0000000000ff")
    t.eq(list[2].hunter, "0a1b2c3d-0001-0002-0304-05060708090a")
    t.eq(list[2].name, "Ann")
    t.eq(list[2].platform, 5)
    t.eq(list[2].progress, 250)
    t.eq(list[2].hunter_id, game.members[2].hunter, "the game's own Guid value, to pass to a call")
    t.eq(game.wrapped, 0, "read as plain memory: no member handed to Lua as a game object")
    t.contains(lines, "info party: Link Party list read as plain memory: 4 slots, 2 in use")
end)

t.test("party: every field read from memory, long and non-English names, and the IDs of one member by address", function()
    local me = member({ self = true, name = "Ännchen 狩人 🐉 of the West", pl_name = "H", index = 3, progress = -1, sync = true,
                        stage = 4, in_quest = true, user = fakes.guid(9, 8, 7, { 1, 2, 3, 4, 5, 6, 7, 8 }) })
    local game = fakes.game({ members = { me } })
    local p = adapters(game)
    local m = p.members()[1]
    t.eq(m.name, me.name)
    t.eq(m.hunter_name, "H")
    t.eq(m.index, 3)
    t.eq(m.progress, -1)
    t.eq(m.sync, true)
    t.eq(m.stage, 4)
    t.eq(m.in_quest, true)
    t.eq(m.user, "00000009-0008-0007-0102-030405060708")
    t.eq(p.ids(game.memory.address_of(me)).hunter_id, me.hunter)
    t.eq(p.ids(0), nil, "a null pointer")
    t.eq(p.ids(1234567), nil, "no object sits at an odd address")
end)

t.test("party: empty ID fields: the getters are asked after 10 s; with those empty too it says what cannot work", function()
    local me = member({ self = true, fields_empty = true })
    local game = fakes.game({ members = { me } })
    local p = adapters(game)
    t.eq(p.members(0)[1].hunter, nil)
    t.eq(p.members(9)[1].hunter, nil)
    t.eq(game.wrapped, 0)
    t.eq(p.members(10)[1].hunter, "0a1b2c3d-0001-0002-0304-05060708090a")
    t.contains(lines, "info party: your own hunter ID is there, read from the game's getter (get_HunterId): its field was empty")

    me.hunter = nil
    p = adapters(game)
    p.members(0)
    t.eq(p.members(10)[1].hunter, nil)
    t.contains(lines, "warn party: your own hunter ID is empty both in the game's field and from its getter: steps 3 and "
        .. "5 to 7 cannot work until it is there")
end)

t.test("party: a list that is not the Link Party's is not read; a missing optional field switches nothing off", function()
    local game = fakes.game({ members = { member() } })
    local p = adapters(game)
    game.list_kind = 2
    t.eq(p.members(), nil)
    t.contains(lines, "error party: the Link Party list could not be read: the list found has session type 2, not the Link Party's 3")

    local g2 = fakes.game({ members = { member({ stage = 4 }) } })
    g2.types["app.Net_UserParam"].fields.FieldId = nil
    local report = build_check.resolve(registry, sdk_env.new(g2.sdk))
    t.eq(#report.failures, 0)
    t.same(report.absent, { "field not found: app.Net_UserParam.FieldId" })
    t.ok(build_check.decide(registry, report, "unverified").features.party.on)
    t.eq(party.new(g2.sdk, report.resolved).members()[1].stage, nil)
    g2.types["app.Net_UserParam"].fields.HunterId = nil
    report = build_check.resolve(registry, sdk_env.new(g2.sdk))
    t.no(build_check.decide(registry, report, "unverified").features.party.on, "a needed field missing: off")
end)

t.test("party: the member check reads back a made-up member the game's own setters filled, and names a field that differs",
    function()
    local game = fakes.game({ members = {} })
    local p = adapters(game)
    t.eq(p.check(), "member check: 11 of 11 fields read from plain memory as the game's own setters wrote them; the "
        .. "hunter ID getter gives the same ID")
    game.broken_setters = { platform = true }
    t.eq(p.check(), "member check: 10 of 11 fields read from plain memory as the game's own setters wrote them, not: "
        .. "platform; the hunter ID getter gives the same ID")
    game.sdk.create_instance = function() return nil end
    t.ok(p.check():find("^member check failed: "))
end)

t.test("party: unavailable while the network manager does not exist", function()
    local game = fakes.game({ members = { member() } })
    local p = adapters(game)
    game.singletons["app.NetworkManager"] = nil
    t.eq(p.members(), nil)
end)

t.test("party: signature changes only with membership", function()
    local a = { { hunter = "x" }, { hunter = "y", self = true } }
    local b = { { hunter = "y", self = true }, { hunter = "x" } }
    t.eq(party.signature(a), party.signature(b))
    t.ok(party.signature(a) ~= party.signature({ { hunter = "x" } }))
end)

t.test("story: progress point from MissionManager", function()
    local game = fakes.game({ progress = 300 })
    local _, s = adapters(game)
    t.eq(s.progress(), 300)
    t.eq(s.party_sync_progress(), 0)
    game.singletons["app.MissionManager"] = nil
    t.eq(s.progress(), -1)
end)

t.test("sdk_env: guid fallback to ToString and array fallback to get_size/get_element", function()
    local g = { get_field = function() error("no fields") end,
                call = function(_, m) return m == "ToString()" and "ABCDEF00-0000-0000-0000-000000000000" or nil end }
    t.eq(sdk_env.guid_to_string(g), "abcdef00-0000-0000-0000-000000000000")
    t.eq(sdk_env.guid_to_string(nil), nil)
    local arr = { get_elements = function() error("x") end, get_size = function() return 2 end,
                  get_element = function(_, i) return "e" .. i end }
    t.same(sdk_env.array_items(arr), { "e0", "e1" })
    t.same(sdk_env.array_items(nil), {})
end)
