local t = require("lib.t")
local coop = require("seamless_coop.features.coop")

local HA, HB, HC = "aaaaaaaa-0000-0000-0000-000000000001", "bbbbbbbb-0000-0000-0000-000000000002",
    "cccccccc-0000-0000-0000-000000000003"

local function peer(hunter, state, story)
    return { expected_hunter = hunter, state = state or "compatible", log_id = "..." .. hunter:sub(-4),
             remote_state = story and { story = story } or nil, hello = { story = 250 } }
end

local function party(n)
    local m = { { self = true, hunter = "eeeeeeee-0000-0000-0000-000000000000", index = 0 },
                { hunter = HA, index = 1 }, { hunter = HB, index = 2 }, { hunter = HC, index = 3 } }
    return { table.unpack(m, 1, n) }
end

t.test("coop: the party check needs every other member to be a compatible modded Steam friend", function()
    local peers = { a = peer(HA), b = peer(HB), c = peer(HC) }
    t.ok(coop.party_check(party(4), peers))
    local ok, why = coop.party_check(party(1), peers)
    t.no(ok)
    t.eq(why, "no other Link Party member")
    ok, why = coop.party_check(party(4), { a = peer(HA), b = peer(HB) })
    t.no(ok)
    t.eq(why, "member 3 is not a Steam friend in game with the mod")
    ok, why = coop.party_check(party(3), { a = peer(HA), b = peer(HB, "incompatible") })
    t.no(ok)
    t.eq(why, "member 2 is incompatible")
end)

t.test("coop: step 5 accepts only a modded friend's invite at the same story point, never mid-scene", function()
    local peers = { a = peer(HA, "compatible", 300), b = peer(HB, "compatible", 300) }
    local ctx = { members = party(3), peers = peers, own_story = 300, safe = true }
    t.eq(coop.decide_invite(ctx, { hunter = HA, mission = 12 }), "accept")
    local v, why = coop.decide_invite(ctx, { hunter = HC, mission = 12 })
    t.eq(v, "refuse")
    t.eq(why, "the invite is not from a Link Party member with the mod")
    ctx.own_story = 250
    v, why = coop.decide_invite(ctx, { hunter = HA })
    t.eq(v, "refuse")
    t.eq(why, "not at the same story point (yours 250, theirs 300)")
    ctx.own_story, ctx.safe = 300, false
    t.eq(coop.decide_invite(ctx, { hunter = HA }), "wait")
    ctx.safe = nil
    v, why = coop.decide_invite(ctx, { hunter = HA })
    t.eq(v, "accept")
    t.eq(why, "safe moment unknown")
    peers.b.state = "lost"
    v, why = coop.decide_invite(ctx, { hunter = HA })
    t.eq(v, "refuse")
    t.eq(why, "member 2 is lost")
end)

t.test("coop: step 5 takes the story jump the leader's own hunt causes, only when it just moved from your point", function()
    local a = peer(HA, "compatible", 300)
    a.story_was, a.story_moved = 250, 100
    local ctx = { members = party(2), peers = { a = a }, own_story = 250, safe = true, now = 101 }
    t.eq(coop.decide_invite(ctx, { hunter = HA }), "accept", "invite right after the leader's story moved 250 to 300")
    ctx.now = 100 + coop.HUNT_JUMP_S + 1
    local v, why = coop.decide_invite(ctx, { hunter = HA })
    t.eq(v, "refuse", "moved on long ago")
    t.eq(why, "not at the same story point (yours 250, theirs 300)")
    ctx.now, a.story_was = 101, 200
    t.eq(coop.decide_invite(ctx, { hunter = HA }), "refuse", "came from another point")
    a.story_was, ctx.own_story = 250, 350
    t.eq(coop.decide_invite(ctx, { hunter = HA }), "refuse", "you are ahead")
end)

t.test("coop: a peer's story point comes from its heartbeat, else its HELLO", function()
    t.eq(coop.peer_story(peer(HA, "compatible", 300)), 300)
    t.eq(coop.peer_story(peer(HA)), 250)
    t.eq(coop.peer_story({ hello = { story = -1 } }), nil)
end)

t.test("coop: step 6 re-links only after a story event, else falls back to the hunt (M1)", function()
    local ctx = { members = party(2), peers = { a = peer(HA) }, story_event = 1 }
    t.eq(coop.decide_sync_left(ctx, 1), "relink")
    local v, why = coop.decide_sync_left(ctx, 2)
    t.eq(v, "ignore")
    t.eq(why, "not a story event (option 2)")
    ctx.peers = {}
    v = coop.decide_sync_left(ctx, 1)
    t.eq(v, "fallback")
    ctx.story_event = nil
    t.eq(coop.decide_sync_left(ctx, 1), "ignore", "no enum value: never treated as a story event")
end)
