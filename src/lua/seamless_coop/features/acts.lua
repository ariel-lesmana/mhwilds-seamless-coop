-- How steps 5 and 6 get the arguments of a game call before they make it (docs/testing/m2-test-build.md, "How each
-- argument is established"). An act runs only with every argument established in the running game:
--   asked:   a read-only question of the game answered for exactly one candidate (isRecvInviteQuest(Guid));
--   learned: a call the game made when the player did the same thing by hand, each argument matched to a role;
--   read:    a field of the game's own invite object (its password, its stage);
--   script:  how a public script for this game makes the same call (named in SCRIPT), for that call only.
-- Roles are saved (learned.json), never the values behind them: no ID, name or password is ever written.
local M = {}

M.ZERO = "00000000-0000-0000-0000-000000000000"

-- Public scripts whose game calls a recipe follows. Learned from reading them; no code copied.
M.SCRIPT = "the public Aetherall/monster-hunter-wilds-seamless-coop script (played in game 15 Nov 2026)"

-- What a role means, for the log and the panel.
M.ROLE_TEXT = {
    ["inviter.hunter"] = "the inviter's hunter ID",
    ["inviter.user"] = "the inviter's user ID",
    ["empty_guid"] = "the empty Guid (the whole Link Party)",
    ["none"] = "none (no callback)",
    ["invite.password"] = "the invite's own password field",
    ["invite.quest"] = "the invite's own quest data",
    ["self.stage"] = "your current stage",
    ["invite.stage"] = "the invite's stage",
}

function M.role_text(role)
    if M.ROLE_TEXT[role] then return M.ROLE_TEXT[role] end
    local b = role:match("^bool:(%a+)$")
    if b then return b end
    local n = role:match("^int:(%-?%d+)$")
    if n then return n end
    return role
end

local function same_object(a, b)
    if a == nil or b == nil or a == false or b == false then return false end
    if a == b then return true end
    local oka, x = pcall(function() return a:get_address() end)
    local okb, y = pcall(function() return b:get_address() end)
    return oka and okb and x ~= nil and x == y
end

-- The role of one argument the game passed in a call made by hand. `ptype` is the parameter's type name, `v` what
-- game/watch.lua captured (Guid and String as text, numbers as integers, objects as the object, false for null).
-- ctx = { guids = { role = text }, strings = { role = text }, objects = { role = obj }, ints = { role = n } }.
-- Returns the role, or nil and why it cannot be made again.
function M.role(ptype, v, ctx)
    if ptype == "System.Boolean" then
        if v == 1 or v == true then return "bool:true" end
        if v == 0 or v == false then return "bool:false" end
        return nil, "a Boolean without a value"
    end
    if ptype == "System.Guid" then
        if v == M.ZERO then return "empty_guid" end
        local hit
        for role, g in pairs(ctx.guids or {}) do
            if g == v then
                if hit then return nil, "a Guid that is two IDs at once" end
                hit = role
            end
        end
        if hit then return hit end
        return nil, "a Guid that is no ID the mod knows"
    end
    if ptype == "System.String" then
        if type(v) ~= "string" then return nil, "a String the mod could not read" end
        for role, s in pairs(ctx.strings or {}) do
            if s == v then return role end
        end
        return nil, "a String that is no field of the invite"
    end
    if math.type(v) == "integer" then
        for role, n in pairs(ctx.ints or {}) do
            if n == v and ptype:find("STAGE", 1, true) then return role end
        end
        return "int:" .. v
    end
    if v == false or v == nil then return "none" end
    for role, o in pairs(ctx.objects or {}) do
        if same_object(o, v) then return role end
    end
    if ptype:find("System.Action", 1, true) then return nil, "the game's own callback, which a script cannot make" end
    return nil, "an object (" .. ptype .. ") that is none the mod can get again"
end

-- Roles for every argument of a call made by hand, or nil, "argument N: why".
function M.learn(ptypes, values, ctx)
    local roles = {}
    for i, ptype in ipairs(ptypes) do
        local r, why = M.role(ptype, values[i], ctx)
        if not r then return nil, string.format("argument %d is %s", i, why) end
        roles[i] = r
    end
    return roles
end

-- The values for a recipe's roles. get(role) returns the value (nil when not available now, plus why). Literal
-- roles need no lookup. Returns args, or nil and what is missing. `n` = number of arguments (nil values allowed).
function M.supply(roles, get)
    local args = {}
    for i, role in ipairs(roles) do
        local b = role:match("^bool:(%a+)$")
        local n = role:match("^int:(%-?%d+)$")
        if b then
            args[i] = b == "true"
        elseif n then
            args[i] = math.tointeger(tonumber(n))
        elseif role == "none" then
            args[i] = nil
        else
            local v, why = get(role)
            if v == nil then return nil, string.format("%s (%s)", M.role_text(role), why or "not available") end
            args[i] = v
        end
    end
    return args
end

-- "m(Guid = the inviter's hunter ID [asked], callback = none [learned])" for the log line before a call.
function M.describe(label, names, roles, sources)
    local parts = {}
    for i, role in ipairs(roles) do
        local n = names and names[i] or ("argument " .. i)
        parts[i] = string.format("%s = %s [%s]", n, M.role_text(role), sources and sources[i] or "?")
    end
    return label .. "(" .. table.concat(parts, ", ") .. ")"
end

-- Asks a yes/no question of the game with each candidate (role -> value) and returns the one role that answered
-- yes. ask(value) returns true, false or nil (could not ask). Returns role, how, 1 | nil, why, number of yes.
function M.ask_one(candidates, order, ask, question)
    local yes, said = {}, {}
    for _, role in ipairs(order) do
        local v = candidates[role]
        if v ~= nil then
            local ok, ans = pcall(ask, v)
            if not ok then ans = nil end
            said[#said + 1] = string.format("%s for %s", ans == true and "yes" or (ans == false and "no" or "no answer"),
                M.role_text(role))
            if ans == true then yes[#yes + 1] = role end
        end
    end
    local how = question .. " said " .. table.concat(said, ", ")
    if #yes == 1 then return yes[1], how, 1 end
    if #yes == 0 then return nil, how, 0 end
    return nil, how .. ": two IDs at once, nothing to tell them apart", #yes
end

-- One act (step 5 accept, step 6 invite/accept): writes what it will call and how each argument was established,
-- calls, then checks what the game did. One failed call stops the act for this session, with the reason.
local Act = {}
Act.__index = Act

function M.act(tag, log)
    return setmetatable({ tag = tag, log = log, calls = 0 }, Act)
end

function Act:stop(why)
    if self.stopped then return end
    self.stopped = why
    self.log:error("%s: stopped for this session: %s", self.tag, why)
end

-- Calls m on obj with args. what = text from describe(). Returns true, or false and why. Never raises.
function Act:call(what, m, obj, args, n)
    if self.stopped then return false, "stopped for this session: " .. self.stopped end
    self.log:info("%s: calling %s", self.tag, what)
    self.calls = self.calls + 1
    local ok, res = pcall(function() return m:call(obj, table.unpack(args, 1, n)) end)
    if not ok then
        self:stop("the game raised an error: " .. tostring(res))
        return false, self.stopped
    end
    return true, res
end

-- The game's answer after a call: ok and what it did, or not ok and why (stops the act).
function Act:outcome(ok, text)
    if ok then
        self.log:info("%s: the game did it: %s", self.tag, text)
    else
        self:stop("the game did not do it: " .. text)
    end
end

return M
