-- Step 4, read only: lists the methods of the few game types steps 5 to 7 need, straight from REFramework's type
-- database (sdk.find_type_definition, get_methods, get_param_types, get_param_names, get_return_type, is_static), plus
-- the values of small enums and the fields of game types those methods take. Names and types only: nothing is called,
-- hooked or read from a game object, so it runs at the title screen. Its file is what the next build writes steps
-- 5 to 7's acts from: no argument gets guessed.
local M = {}

-- keep: only methods whose lower-case name contains one of these (nil = every method of the type).
M.TYPES = {
    { name = "app.Net_Party", keep = { "invite", "accept", "join", "leave", "sync", "quest" } },
    { name = "app.NetworkRequestManager", keep = { "invite", "accept", "join", "leave", "sync", "quest", "party" } },
    { name = "app.MissionController" },
    { name = "app.cStoryFsmController" },
    { name = "app.Net_UserInfo" },
}
-- Types whose fields are listed too, though no method above names them: the Link Party list as game/party.lua reads it.
M.FIELDS_OF = { "app.Net_UserInfoManager", "app.Net_UserInfoList", "app.Net_UserParam" }
M.MAX_METHODS, M.MAX_ENUM, M.MAX_FIELDS = 400, 64, 64

-- obj:name(...) with every fault (missing method, bad handle) turned into nil.
local function try(obj, name, ...)
    local args = table.pack(...)
    local ok, v = pcall(function() return obj[name](obj, table.unpack(args, 1, args.n)) end)
    if ok then return v end
    return nil
end

local function tname(td)
    return td and try(td, "get_full_name") or "?"
end

local function wanted(name, keep)
    if not keep then return true end
    local low = name:lower()
    for _, k in ipairs(keep) do
        if low:find(k, 1, true) then return true end
    end
    return false
end

-- Game types (app.*) a method mentions, generic arguments included (Action`3<bool, STAGE, ...>).
local function collect(td, out, depth)
    if not td or depth > 2 then return end
    local n = tname(td)
    if n:sub(1, 4) == "app." and not n:find("[<`%[]") then out[n] = td end
    for _, g in ipairs(try(td, "get_generic_argument_types") or {}) do collect(g, out, depth + 1) end
end

local function method_line(type_name, m, mentioned)
    local params, names = try(m, "get_param_types") or {}, try(m, "get_param_names") or {}
    local parts = {}
    for i, p in ipairs(params) do
        collect(p, mentioned, 0)
        parts[i] = tname(p) .. (type(names[i]) == "string" and names[i] ~= "" and (" " .. names[i]) or "")
    end
    local ret = try(m, "get_return_type")
    collect(ret, mentioned, 0)
    return string.format("%s%s.%s(%s) -> %s", try(m, "is_static") and "static " or "", type_name,
        tostring(try(m, "get_name")), table.concat(parts, ", "), tname(ret))
end

-- An enum's values, or a class's fields (name and type), one line each, capped.
local function describe(name, td, out)
    local fields = try(td, "get_fields") or {}
    if try(td, "is_enum") then
        local vals = {}
        for _, f in ipairs(fields) do
            if try(f, "is_static") then
                vals[#vals + 1] = string.format("%s=%s", tostring(try(f, "get_name")), tostring(try(f, "get_data", nil)))
            end
        end
        if #vals > M.MAX_ENUM then
            out[#out + 1] = string.format("enum %s: %d values (too many to list)", name, #vals)
        else
            out[#out + 1] = string.format("enum %s: %s", name, table.concat(vals, ", "))
        end
        return
    end
    out[#out + 1] = string.format("type %s: %d fields%s", name, #fields, #fields > M.MAX_FIELDS and " (first ones)" or "")
    for i, f in ipairs(fields) do
        if i > M.MAX_FIELDS then break end
        out[#out + 1] = string.format("  %s%s %s", try(f, "is_static") and "static " or "", tname(try(f, "get_type")),
            tostring(try(f, "get_name")))
    end
end

-- Returns the lines to write and a one-line summary.
function M.read(sdk)
    local out, mentioned = {}, {}
    local types, methods, missing = 0, 0, {}
    for _, t in ipairs(M.TYPES) do
        local okf, td = pcall(sdk.find_type_definition, t.name)
        td = okf and td or nil
        if not td then
            missing[#missing + 1] = t.name
            out[#out + 1] = "# " .. t.name .. ": not found"
        else
            types = types + 1
            local all, shown = try(td, "get_methods") or {}, {}
            for _, m in ipairs(all) do
                local name = try(m, "get_name")
                if type(name) == "string" and wanted(name, t.keep) and #shown < M.MAX_METHODS then
                    shown[#shown + 1] = method_line(t.name, m, mentioned)
                end
            end
            table.sort(shown)
            out[#out + 1] = string.format("# %s: %d methods, %d listed%s", t.name, #all, #shown,
                t.keep and (" (names with " .. table.concat(t.keep, ", ") .. ")") or "")
            for _, l in ipairs(shown) do out[#out + 1] = l end
            methods = methods + #shown
        end
    end
    for _, n in ipairs(M.FIELDS_OF) do
        local okf, td = pcall(sdk.find_type_definition, n)
        if okf and td then mentioned[n] = td end
    end
    local names = {}
    for n in pairs(mentioned) do names[#names + 1] = n end
    table.sort(names)
    out[#out + 1] = string.format("# %d game types these methods take or return", #names)
    for _, n in ipairs(names) do describe(n, mentioned[n], out) end
    local summary = string.format("%d of %d types read, %d methods, %d types they use%s", types, #M.TYPES, methods,
        #names, #missing > 0 and ("; not found: " .. table.concat(missing, ", ")) or "")
    return out, summary
end

return M
