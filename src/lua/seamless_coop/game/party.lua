-- Party adapter: the Link Party member list, read as plain memory. Read-only.
-- The list, its array and the members are never handed to Lua as game objects: REFramework takes and drops a reference
-- on every game object a script touches, and a public mod traced game crashes in joins, on the joining and on the
-- hosting PC, to doing that with these lists while the game builds and frees them. With plain memory reads it saw 8
-- joins and no crash. Method and memory layout learned from ZachAR3/MH-Wilds-SC (MIT, its docs/DETAILS.md "Crash
-- investigation"), no code copied. Where each field sits is asked of the game's own type database by name at start
-- (compat/registry.lua, kind "offset"); a field that is missing switches the party feature off.
-- Member names (the platform display name, `OnlineId`) stay in memory for matching and the panel; they are never
-- logged or sent (spec N5).
local sdk_env = require("seamless_coop.game.sdk_env")

local M = {}

M.ID_WAIT_S = 10 -- a member's ID fields empty for this long, and never filled before: the game's getters are asked

-- RE Engine layout: System.Array (element count, first element), System.String (length, UTF-16 characters).
local ARRAY_COUNT, ARRAY_DATA = 0x1C, 0x20
local STRING_LENGTH, STRING_CHARS = 0x10, 0x14
local MAX_SLOTS, MAX_CHARS = 128, 128

local function address_ok(a)
    return math.type(a) == "integer" and a > 0x10000 and a < 0x7FFFFFFFFFFF and a % 8 == 0
end

function M.new(sdk, resolved, log)
    local self = {}
    local said = {}
    local function say(key, level, fmt, ...)
        if said[key] or not log then return end
        said[key] = true
        log[level](log, "party: " .. fmt, ...)
    end

    -- sdk.to_valuetype(address, type) copies a few bytes and makes no game object.
    local function at(a)
        local v = sdk.to_valuetype(a, "System.UInt64")
        if not v then error("memory not readable", 0) end
        return v
    end
    local function u64(a) return at(a):read_qword(0) end
    local function u32(a) return at(a):read_dword(0) & 0xFFFFFFFF end
    local function u16(a) return at(a):read_short(0) & 0xFFFF end
    local function u8(a) return at(a):read_byte(0) & 0xFF end
    local function ptr(a)
        local p = u64(a)
        return address_ok(p) and p or nil
    end
    local function signed(v, bits) return v >= 1 << (bits - 1) and v - (1 << bits) or v end

    local function text(a)
        local s = ptr(a)
        if not s then return nil end
        local n = u32(s + STRING_LENGTH)
        if n > MAX_CHARS then return nil end
        local units = {}
        for i = 0, n - 1, 4 do
            local w = u64(s + STRING_CHARS + 2 * i)
            for j = 0, math.min(3, n - 1 - i) do units[#units + 1] = (w >> (16 * j)) & 0xFFFF end
        end
        local out, i = {}, 1
        while i <= #units do
            local c, d = units[i], units[i + 1]
            if c >= 0xD800 and c < 0xDC00 and d and d >= 0xDC00 and d < 0xE000 then
                c, i = 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00), i + 1
            end
            out[#out + 1] = utf8.char(c)
            i = i + 1
        end
        return table.concat(out)
    end

    -- A copy of the Guid at `a` (safe to keep, and to pass to a game call) and its text; nil when it is all zero.
    local function guid(a)
        local lo, hi = u64(a), u64(a + 8)
        if lo == 0 and hi == 0 then return nil end
        local raw = string.pack("<i8i8", lo, hi)
        local d1, d2, d3 = string.unpack("<I4I2I2", raw)
        return sdk.to_valuetype(a, "System.Guid"), string.format("%08x-%04x-%04x-%02x%02x-%02x%02x%02x%02x%02x%02x", d1,
            d2, d3, raw:byte(9, 16))
    end

    local O = resolved
    local field_worked -- the ID fields held an ID at least once this session
    -- Everything the mod uses of the Net_UserInfo at address `info`, as plain values.
    local function read(info)
        local p = ptr(info + O["Net_UserInfo.param"])
        if not p then return nil end
        local m = {
            self = u8(info + O["Net_UserInfo.IsSelf"]) ~= 0,
            index = signed(u32(info + O["Net_UserInfo.MemberIndex"]), 32),
            name = text(p + O["Net_UserParam.OnlineId"]),
            hunter_name = text(p + O["Net_UserParam.PlName"]), -- panel only
            platform = u8(p + O["Net_UserParam.PlatformId"]),
            progress = signed(u16(p + O["Net_UserParam.MemberListProgressId"]), 16),
            sync = u8(p + O["Net_UserParam.IsPartySync"]) ~= 0,
        }
        m.hunter_id, m.hunter = guid(p + O["Net_UserParam.HunterId"])
        m.user_id, m.user = guid(p + O["Net_UserParam.UserId"])
        if O["Net_UserParam.FieldId"] then m.stage = signed(u8(p + O["Net_UserParam.FieldId"]), 8) end
        if O["Net_UserParam.IsQuest"] then m.in_quest = u8(p + O["Net_UserParam.IsQuest"]) ~= 0 end
        return m
    end

    -- The second way to the IDs: the game's getters, which need the member as a game object. A public mod saw these
    -- getters return nothing on an older REFramework and read the fields instead, so the fields come first.
    local function ask_getters(m, info)
        local ui = sdk.to_managed_object(info)
        local function get(id)
            local ok, g = pcall(function() return O[id]:call(ui) end)
            local s = ok and g and sdk_env.guid_to_string(g)
            if s and s:find("[1-9a-f]") then return g, s end
            return nil
        end
        m.hunter_id, m.hunter = get("Net_UserInfo.get_HunterId")
        m.user_id, m.user = get("Net_UserInfo.get_UserId")
    end

    local held, empty_since
    local function read_list(now)
        local nm = sdk.get_managed_singleton("app.NetworkManager")
        if not nm then return nil end
        held = nm -- kept, so the same wrapper serves every reading
        local uim = ptr(math.tointeger(held:get_address()) + O["NetworkManager._UserInfoManager"])
        local list = uim and ptr(uim + O["Net_UserInfoManager._mlkInfo"])
        if not list then return nil end
        local kind = u32(list + O["Net_UserInfoList.sessionType"])
        if kind ~= O["SESSION_TYPE.LINK"] then
            error(string.format("the list found has session type %d, not the Link Party's %d", kind, O["SESSION_TYPE.LINK"]), 0)
        end
        local arr = ptr(list + O["Net_UserInfoList._ListInfo"])
        if not arr then return nil end
        local n = u32(arr + ARRAY_COUNT)
        if n > MAX_SLOTS then error("the Link Party list has " .. n .. " slots, not a list", 0) end
        local out, empty = {}, {}
        for i = 0, n - 1 do
            local info = ptr(arr + ARRAY_DATA + 8 * i)
            if info and u8(info + O["Net_UserInfo.IsValid"]) ~= 0 then
                local m = read(info)
                if m then
                    out[#out + 1] = m
                    if m.hunter then field_worked = true else empty[#empty + 1] = { m, info } end
                end
            end
        end
        say("list", "info", "Link Party list read as plain memory: %d slots, %d in use", n, #out)
        if #empty == 0 or field_worked then
            empty_since = nil
        else
            empty_since = empty_since or now
            if now - empty_since >= M.ID_WAIT_S then
                for _, e in ipairs(empty) do ask_getters(e[1], e[2]) end
            end
        end
        for _, m in ipairs(out) do
            if m.self and m.hunter then
                say("self", "info", "your own hunter ID is there, read from %s", field_worked
                    and "the game's field (Net_UserParam.HunterId)" or "the game's getter (get_HunterId): its field was empty")
            elseif m.self and empty_since and now - empty_since >= M.ID_WAIT_S then
                say("no_self", "warn", "your own hunter ID is empty both in the game's field and from its getter: steps "
                    .. "3 and 5 to 7 cannot work until it is there")
            end
        end
        if #out == 0 then say("none", "info", "nobody is in the Link Party list yet, so your own hunter ID is not known yet") end
        return out
    end

    -- Returns a list of { self, hunter, user (ID texts), hunter_id, user_id (the game's Guid values, copies), name,
    -- platform, index, progress, sync, hunter_name, stage, in_quest }, or nil if unavailable.
    function self.members(now)
        local ok, res = pcall(read_list, now or 0)
        if ok then return res end
        say("error", "error", "the Link Party list could not be read: %s", tostring(res))
        return nil
    end

    -- The same IDs of one member the game hands a hook by address: { hunter, hunter_id, user_id }, or nil.
    function self.ids(info)
        local ok, m = pcall(function()
            local m = address_ok(info) and read(info) or nil
            if m and not m.hunter and not field_worked then ask_getters(m, info) end
            return m
        end)
        return ok and m or nil
    end

    -- Developer check for an unattended start (config dev_member_check, title-check.ps1): does read() see what the
    -- game writes? Makes one Net_UserInfo of its own, in none of the game's lists, fills it through the game's own
    -- setters with made-up values and reads it back, then asks the ID getter for the same. Returns one line for the log.
    function self.check()
        local ok, res = pcall(function()
            local info = sdk.create_instance("app.Net_UserInfo"):add_ref()
            if info:get_field("param") == nil then
                info:set_field("param", sdk.create_instance("app.Net_UserParam"):add_ref())
            end
            local word = sdk.create_managed_string("Made-up member")
            local g1 = sdk.to_valuetype(word:get_address() + STRING_CHARS, "System.Guid") -- any bytes but zero
            local g2 = sdk.to_valuetype(word:get_address() + STRING_CHARS + 2, "System.Guid")
            local want = { self = true, index = 2, name = "Made-up member", hunter_name = "Made-up member", platform = 5,
                           progress = 250, sync = true, stage = 3, in_quest = true,
                           hunter = sdk_env.guid_to_string(g1), user = sdk_env.guid_to_string(g2) }
            for _, s in ipairs({ { "set_IsSelf(System.Boolean)", true }, { "set_MemberIndex(System.Int32)", 2 },
                { "set_OnlineId(System.String)", word }, { "set_PlName(System.String)", word },
                { "set_PlatformId(System.Byte)", 5 }, { "set_MemberListProgressId(System.Int16)", 250 },
                { "set_IsPartySync(System.Boolean)", true }, { "set_FieldId(System.SByte)", 3 },
                { "set_IsQuest(System.Boolean)", true }, { "set_HunterId(System.Guid)", g1 },
                { "set_UserId(System.Guid)", g2 } }) do
                info:call(s[1], s[2])
            end
            local got = read(info:get_address()) or {}
            local same, differ = 0, {}
            for k, v in pairs(want) do
                if got[k] == v then same = same + 1 else differ[#differ + 1] = k end
            end
            table.sort(differ)
            local okg, g = pcall(function() return O["Net_UserInfo.get_HunterId"]:call(info) end)
            local getter = okg and g and sdk_env.guid_to_string(g) == want.hunter
            return string.format("member check: %d of %d fields read from plain memory as the game's own setters wrote "
                .. "them%s; the hunter ID getter %s", same, same + #differ,
                #differ > 0 and (", not: " .. table.concat(differ, ", ")) or "",
                getter and "gives the same ID" or "gives no such ID (the mod reads the field)")
        end)
        return ok and res or ("member check failed: " .. tostring(res))
    end

    return self
end

-- Stable key for change detection (hunter IDs of valid members, sorted).
function M.signature(members)
    local keys = {}
    for _, m in ipairs(members or {}) do keys[#keys + 1] = (m.hunter or "?") .. (m.self and "*" or "") end
    table.sort(keys)
    return table.concat(keys, ",")
end

return M
