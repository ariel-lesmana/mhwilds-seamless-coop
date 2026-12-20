local t = require("lib.t")
local fakes = require("fakes.reframework")
local watch = require("seamless_coop.game.watch")

local function setup()
    local g = fakes.game()
    local td = g.sdk.find_type_definition("app.MissionController")
    return g, td:get_method("setClearObjective")
end

t.test("watch: hooks a method, copies its arguments and always lets the game's call through", function()
    local g, m = setup()
    local got
    local ok, sig = watch.install(g.sdk, m, {}, function(v) got = v end)
    t.ok(ok)
    t.eq(sig, "setClearObjective(app.MissionIDList.ID, System.Int32, System.Boolean)")
    local res = g.sdk.fire("setClearObjective", { 0, {}, 12, 0xFFFFFFFF, 3 })
    t.eq(res, g.sdk.PreHookResult.CALL_ORIGINAL)
    t.same(got, { 12, -1, 1 }, "enum as int, Int32 sign-extended, bool as 1/0")
end)

t.test("watch: refuses a method whose parameters are not the expected ones (fail closed)", function()
    local g, m = setup()
    local ok, why = watch.install(g.sdk, m, { "app.Net_UserInfo" }, function() end)
    t.no(ok)
    t.eq(why, "unexpected parameters: setClearObjective(app.MissionIDList.ID, System.Int32, System.Boolean)")
    t.eq(g.sdk.hooks.setClearObjective, nil, "nothing hooked")
end)

t.test("watch: reference arguments arrive as the managed object; a failing callback never breaks the game", function()
    local g = fakes.game()
    local m = g.sdk.find_type_definition("app.Net_Party"):get_method("addQuestInviteNotify")
    local got
    t.ok(watch.install(g.sdk, m, { "app.Net_UserInfo" }, function(v) got = v end))
    local ui = { name = "member" }
    g.sdk.fire("addQuestInviteNotify", { 0, {}, ui, 7 })
    t.eq(got[1], ui)
    t.eq(got[2], 7)
    local m2 = g.sdk.find_type_definition("app.MissionController"):get_method("setMissionClear")
    t.ok(watch.install(g.sdk, m2, nil, function() error("boom") end))
    t.eq(g.sdk.fire("setMissionClear", { 0, {} }), g.sdk.PreHookResult.CALL_ORIGINAL)
end)

t.test("watch: a missing method handle is reported, not raised", function()
    local g = fakes.game()
    local ok, why = watch.install(g.sdk, nil, {}, function() end)
    t.no(ok)
    t.ok(why)
end)

t.test("watch: plain hands over addresses, never a game object (calls around a join)", function()
    local g = fakes.game()
    local made = 0
    g.sdk.to_managed_object = function(p) made = made + 1 return p end
    local m = g.sdk.find_type_definition("app.Net_Party"):get_method("addQuestInviteNotify")
    local got, this
    t.ok(watch.install(g.sdk, m, { "app.Net_UserInfo" }, function(v, o) got, this = v, o end, true))
    g.sdk.fire("addQuestInviteNotify", { 0, {}, 0x10000040, 7 })
    t.same(got, { 0x10000040, 7 })
    t.eq(this, nil)
    t.eq(made, 0)
end)
