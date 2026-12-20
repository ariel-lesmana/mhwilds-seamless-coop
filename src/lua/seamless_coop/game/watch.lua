-- Watch-only hooks for the test parts (implementation plan §6.1: hooks capture arguments and post events, nothing
-- more). The game's method always runs unchanged (CALL_ORIGINAL). Arguments are copied as integers (numbers, enum
-- values, booleans as 1/0), a Guid or a String as its text (kept in memory to match it to a role, never logged), or
-- kept as the managed object; other value types are not read. With `plain`, objects arrive as their address (an
-- integer) instead and a Guid is not read, so no game object is handed to Lua: for calls the game makes around a join
-- (game/party.lua).
local sdk_env = require("seamless_coop.game.sdk_env")

local M = {}

local PRIM = {
    ["System.Boolean"] = "b", ["System.Byte"] = "u8", ["System.SByte"] = "i8", ["System.Int16"] = "i16",
    ["System.UInt16"] = "u16", ["System.Int32"] = "i32", ["System.UInt32"] = "u32", ["System.Int64"] = "i64",
    ["System.UInt64"] = "u64",
}

local function kind(ptype)
    local name = ptype:get_full_name()
    if PRIM[name] then return PRIM[name] end
    local parent = ptype:get_parent_type()
    if parent and parent:get_full_name() == "System.Enum" then
        local vf = ptype:get_field("value__")
        local vt = vf and vf:get_type()
        return PRIM[vt and vt:get_full_name() or ""] or "i32"
    end
    if ptype:is_value_type() then return "vt" end
    return "obj"
end

local function as_int(sdk, ptr, k)
    local v = type(ptr) == "number" and (math.tointeger(ptr) or 0) or sdk.to_int64(ptr)
    if k == "b" then return v & 1 end
    if k == "u8" then return v & 0xFF end
    if k == "i8" then v = v & 0xFF return v >= 0x80 and v - 0x100 or v end
    if k == "u16" then return v & 0xFFFF end
    if k == "i16" then v = v & 0xFFFF return v >= 0x8000 and v - 0x10000 or v end
    if k == "u32" then return v & 0xFFFFFFFF end
    if k == "i32" then v = v & 0xFFFFFFFF return v >= 0x80000000 and v - 0x100000000 or v end
    return v
end

-- Parameter type names of a method handle, e.g. { "app.Net_UserInfo", "app.MissionIDList.ID" }.
function M.param_names(m)
    local out = {}
    for i, p in ipairs(m:get_param_types() or {}) do out[i] = p:get_full_name() end
    return out
end

local function text(v)
    if type(v) == "string" or v == nil then return v end
    local ok, s = pcall(function() return v:call("ToString()") end)
    return ok and type(s) == "string" and s or nil
end

-- Hooks method handle `m`. Before installing, its leading parameter types must equal `expect` (list of type names,
-- may be empty). on_call(values, this, names) gets one entry per parameter: an integer for numbers/enums/booleans, a
-- Guid or String as text, the managed object for reference types, false for null or anything else; `this` is the
-- object the method runs on (nil for a static one). on_call runs inside the game's call: keep it tiny.
-- plain = true: objects as integer addresses (0 for null), a Guid or other struct as false, no `this`.
-- Returns true, "name(params)" or false, reason. Never raises.
function M.install(sdk, m, expect, on_call, plain)
    local ok, res = pcall(function()
        local ptypes = m:get_param_types() or {}
        local names, kinds = {}, {}
        for i, p in ipairs(ptypes) do
            names[i] = p:get_full_name()
            kinds[i] = kind(p)
            if plain and kinds[i] == "obj" then kinds[i] = "i64" end
        end
        local sig = m:get_name() .. "(" .. table.concat(names, ", ") .. ")"
        for i, want in ipairs(expect or {}) do
            if names[i] ~= want then return { false, "unexpected parameters: " .. sig } end
        end
        local base = m:is_static() and 2 or 3
        sdk.hook(m, function(args)
            pcall(function()
                local values = {}
                for i, k in ipairs(kinds) do
                    local ptr = args[base + i - 1]
                    if names[i] == "System.Guid" and ptr ~= nil and not plain then
                        values[i] = sdk_env.guid_to_string(sdk.to_valuetype(ptr, "System.Guid")) or false
                    elseif names[i] == "System.String" and not plain then
                        values[i] = ptr ~= nil and text(sdk.to_managed_object(ptr)) or false
                    elseif k == "obj" then
                        values[i] = ptr ~= nil and sdk.to_managed_object(ptr) or false
                    elseif k == "vt" or ptr == nil then
                        values[i] = false
                    else
                        values[i] = as_int(sdk, ptr, k)
                    end
                end
                local this = base == 3 and args[2] ~= nil and not plain and sdk.to_managed_object(args[2]) or nil
                on_call(values, this, names)
            end)
            return sdk.PreHookResult.CALL_ORIGINAL
        end, function(retval) return retval end)
        return { true, sig }
    end)
    if not ok then return false, tostring(res) end
    return res[1], res[2]
end

return M
