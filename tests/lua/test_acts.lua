-- How an act's arguments are established (features/acts.lua): roles from a call made by hand, values for a recipe,
-- the yes/no question asked with each ID, and one failed call stopping the act.
local t = require("lib.t")
local acts = require("seamless_coop.features.acts")

local H, U = "0a1b2c3d-0001-0002-0304-05060708090a", "0000aaaa-0001-0002-0304-05060708090a"
local CTX = { guids = { ["inviter.hunter"] = H, ["inviter.user"] = U }, strings = { ["invite.password"] = "pw" },
              ints = { ["invite.stage"] = 4 }, objects = {} }

t.test("acts: each argument of a hand call gets a role, or the reason it cannot be made again", function()
    t.eq(acts.role("System.Guid", H, CTX), "inviter.hunter")
    t.eq(acts.role("System.Guid", U, CTX), "inviter.user")
    t.eq(acts.role("System.Guid", acts.ZERO, CTX), "empty_guid")
    t.eq(acts.role("System.Boolean", 0, CTX), "bool:false")
    t.eq(acts.role("System.String", "pw", CTX), "invite.password")
    t.eq(acts.role("app.FieldDef.STAGE", 4, CTX), "invite.stage")
    t.eq(acts.role("System.Int32", 7, CTX), "int:7")
    t.eq(acts.role("System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>", false, CTX), "none")
    local r, why = acts.role("System.Guid", "ffffffff-ffff-ffff-ffff-ffffffffffff", CTX)
    t.eq(r, nil)
    t.eq(why, "a Guid that is no ID the mod knows")
    r, why = acts.role("System.String", "someone else's text", CTX)
    t.eq(why, "a String that is no field of the invite")
    r, why = acts.role("System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>", { cb = true }, CTX)
    t.eq(why, "the game's own callback, which a script cannot make")
    r, why = acts.role("System.Guid", H, { guids = { a = H, b = H } })
    t.eq(why, "a Guid that is two IDs at once")
end)

t.test("acts: learn names the first argument it cannot make; supply fills literals and asks for the rest", function()
    local roles = acts.learn({ "System.Guid", "System.Action", "System.String", "System.Boolean" }, { U, false, "pw", 1 }, CTX)
    t.same(roles, { "inviter.user", "none", "invite.password", "bool:true" })
    local none, why = acts.learn({ "System.Guid", "System.String" }, { H, "x" }, CTX)
    t.eq(none, nil)
    t.eq(why, "argument 2 is a String that is no field of the invite")
    local args = acts.supply(roles, function(role) return role == "inviter.user" and "U-value" or "pw-value" end)
    t.eq(args[1], "U-value")
    t.eq(args[2], nil)
    t.eq(args[3], "pw-value")
    t.eq(args[4], true)
    local missing
    args, missing = acts.supply({ "inviter.hunter" }, function() return nil, "the invite is under the user ID" end)
    t.eq(args, nil)
    t.eq(missing, "the inviter's hunter ID (the invite is under the user ID)")
end)

t.test("acts: the yes/no question tells the one ID that answers yes, and says so when none or both do", function()
    local c = { ["inviter.hunter"] = "h", ["inviter.user"] = "u" }
    local order = { "inviter.hunter", "inviter.user" }
    local role, how = acts.ask_one(c, order, function(v) return v == "u" end, "isRecvInviteQuest")
    t.eq(role, "inviter.user")
    t.eq(how, "isRecvInviteQuest said no for the inviter's hunter ID, yes for the inviter's user ID")
    local _, _, yes = acts.ask_one(c, order, function() return false end, "q")
    t.eq(yes, 0)
    role, how = acts.ask_one(c, order, function() return true end, "q")
    t.eq(role, nil)
    t.ok(how:find("two IDs at once"))
    role, how = acts.ask_one(c, order, function(v) if v == "h" then error("boom") end return false end, "q")
    t.ok(how:find("no answer for the inviter's hunter ID"), how)
end)

t.test("acts: an act writes before it calls; one failed call stops it for the session", function()
    local lines = {}
    local log = { info = function(_, f, ...) lines[#lines + 1] = string.format(f, ...) end,
                  error = function(_, f, ...) lines[#lines + 1] = "ERROR " .. string.format(f, ...) end }
    local a = acts.act("auto_accept", log)
    local m = { call = function(_, obj, x) if x == "bad" then error("refused") end return obj .. x end }
    t.ok(a:call("m(x)", m, "o", { "k" }, 1))
    t.eq(lines[1], "auto_accept: calling m(x)")
    t.no(a:call("m(bad)", m, "o", { "bad" }, 1))
    t.ok(a.stopped:find("the game raised an error: .*refused"))
    local ok, why = a:call("m(y)", m, "o", { "k" }, 1)
    t.no(ok)
    t.ok(why:find("^stopped for this session"))
    t.eq(a.calls, 2, "nothing called once stopped")
end)
