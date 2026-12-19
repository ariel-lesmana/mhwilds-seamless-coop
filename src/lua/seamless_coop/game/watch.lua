-- Watch-only hooks for the test parts (implementation plan §6.1: hooks capture arguments and post events, nothing
-- more). The game's method always runs unchanged (CALL_ORIGINAL). Arguments are copied as integers (numbers, enum
-- values, booleans as 1/0) or kept as the managed object; strings and value types are never read.
-- Same argument rules as the research probe (re/probes/seamless_probe.lua).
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

-- Hooks method handle `m`. Before installing, its leading parameter types must equal `expect` (list of type names,
-- may be empty). on_call(values) gets one entry per parameter: an integer for numbers/enums/booleans, the managed
-- object for reference types, false for anything else. on_call runs inside the game's call: keep it tiny.
-- Returns true, "name(params)" or false, reason. Never raises.
function M.install(sdk, m, expect, on_call)
    local ok, res = pcall(function()
        local ptypes = m:get_param_types() or {}
        local names, kinds = {}, {}
        for i, p in ipairs(ptypes) do
            names[i] = p:get_full_name()
            kinds[i] = kind(p)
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
                    if k == "obj" then
                        values[i] = ptr ~= nil and sdk.to_managed_object(ptr) or false
                    elseif k == "vt" or ptr == nil then
                        values[i] = false
                    else
                        values[i] = as_int(sdk, ptr, k)
                    end
                end
                on_call(values)
            end)
            return sdk.PreHookResult.CALL_ORIGINAL
        end, function(retval) return retval end)
        return { true, sig }
    end)
    if not ok then return false, tostring(res) end
    return res[1], res[2]
end

return M
