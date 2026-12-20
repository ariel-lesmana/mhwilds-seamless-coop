-- Fake REFramework environment for offline tests of main.lua: in-memory json/io, a scriptable sdk, recording imgui.
local M = {}

-- In-memory "reframework/data" folder shared by json and io.
function M.data_store()
    local store = { files = {} }
    store.json = {
        load_file = function(path)
            local v = store.files[path]
            if type(v) == "table" then return v end
            return nil
        end,
        dump_file = function(path, value)
            store.files[path] = value
            return true
        end,
    }
    store.io = {
        open = function(path, mode)
            if tostring(mode):sub(1, 1) == "r" then
                if store.files[path] == nil then return nil, path .. ": No such file or directory" end
                return { close = function() end, read = function() return "" end }
            end
            local buf = {}
            store.files[path] = buf
            return {
                write = function(_, ...)
                    for _, s in ipairs({ ... }) do buf[#buf + 1] = tostring(s) end
                end,
                flush = function() end,
                close = function() buf.closed = true end,
            }
        end,
    }
    return store
end

-- An object whose fields the mod reads with obj:get_field(name), as REFramework's managed objects.
function M.fobj(fields)
    return { fields = fields or {}, get_field = function(self, name) return self.fields[name] end }
end

-- A managed-object stand-in: methods by name, fields by name.
function M.object(type_name, methods, fields)
    return { type_name = type_name, methods = methods or {}, fields = fields or {} }
end

-- A parameter type stand-in for method handles: kind "prim", "enum", "obj" or "vt" (value type).
function M.ptype(name, kind)
    local t = {}
    function t.get_full_name() return name end
    function t.get_parent_type()
        if kind == "enum" then return M.ptype("System.Enum", "obj") end
        return M.ptype(kind == "vt" and "System.ValueType" or "System.Object", "obj")
    end
    function t.is_value_type() return kind == "vt" or kind == "enum" or kind == "prim" end
    function t.get_field(_, fname)
        if kind == "enum" and fname == "value__" then return { get_type = function() return M.ptype("System.Int32", "prim") end } end
        return nil
    end
    return t
end

-- sdk fake built from a type table: types[name] = { methods = { [sig] = fn(obj, ...) or { fn, params, static } },
-- fields = { [name] = value } }. sdk.hook records pre-hooks by method name; sdk.fire(name, args) calls them.
function M.sdk(types, singletons)
    local sdk = { hooks = {}, PreHookResult = { CALL_ORIGINAL = 1, SKIP_ORIGINAL = 2 } }
    function sdk.hook(m, pre, post)
        sdk.hooks[m:get_name()] = { pre = pre, post = post }
    end
    function sdk.fire(name, args)
        local h = assert(sdk.hooks[name], "no hook on " .. name)
        return h.pre(args)
    end
    function sdk.to_managed_object(p) if p == 0 then return nil end return p end -- a null pointer is 0
    function sdk.to_valuetype(p) return p end
    function sdk.to_int64(p) return p end
    function sdk.find_type_definition(name)
        local t = types[name]
        if not t then return nil end
        local td = { name = name }
        local function handle(sig, spec)
            if type(spec) == "function" then spec = { fn = spec } end
            local mname = sig:match("^([^(]+)")
            return {
                -- Like REFramework, a call goes through the method's hook if one is installed (Booleans as 1/0).
                call = function(_, obj, ...)
                    local h = sdk.hooks[mname]
                    if h then
                        local raw = table.pack(...)
                        local args = { 0, obj }
                        for i = 1, raw.n do
                            local v = raw[i]
                            if v == true then v = 1 elseif v == false then v = 0 end
                            args[i + 2] = v
                        end
                        h.pre(args)
                    end
                    return spec.fn(obj, ...)
                end,
                get_name = function() return mname end,
                get_param_types = function() return spec.params or {} end,
                is_static = function() return spec.static == true end,
            }
        end
        function td:get_method(sig)
            local spec = t.methods and t.methods[sig]
            if not spec then return nil end
            return handle(sig, spec)
        end
        function td:get_methods()
            local out = {}
            for sig, spec in pairs(t.methods or {}) do out[#out + 1] = handle(sig, spec) end
            return out
        end
        -- Static fields (enum values): name and value, for reading an enum value's name.
        function td:get_fields()
            local out = {}
            for fname, v in pairs(t.fields or {}) do
                out[#out + 1] = { get_name = function() return fname end, get_data = function() return v end,
                                  is_static = function() return true end }
            end
            return out
        end
        function td:get_field(fname)
            if not t.fields or t.fields[fname] == nil then return nil end
            local v = t.fields[fname]
            return { get_data = function(_, obj)
                if obj == nil then return v end
                return obj.fields[fname]
            end, get_offset_from_base = function() return v end }
        end
        return td
    end
    function sdk.get_managed_singleton(name)
        return singletons and singletons[name] or nil
    end
    return sdk
end

-- Records every imgui call; buttons listed in `press` return true once.
function M.imgui(press)
    local g = { calls = {}, press = press or {} }
    local function rec(name, ...)
        g.calls[#g.calls + 1] = { name = name, args = { ... } }
    end
    g.tree_node = function(label) rec("tree_node", label) return true end
    g.tree_pop = function() rec("tree_pop") end
    g.text = function(s) rec("text", s) end
    g.text_colored = function(s, c) rec("text_colored", s, c) end
    g.toggle = {} -- checkboxes listed here (label -> new value) report one change
    g.checkbox = function(label, v)
        rec("checkbox", label, v)
        if g.toggle[label] ~= nil then
            local nv = g.toggle[label]
            g.toggle[label] = nil
            return true, nv
        end
        return false, v
    end
    g.button = function(label)
        rec("button", label)
        if g.press[label] then
            g.press[label] = nil
            return true
        end
        return false
    end
    g.same_line = function() rec("same_line") end
    function g.texts()
        local out = {}
        for _, c in ipairs(g.calls) do
            if c.name == "text" or c.name == "text_colored" then out[#out + 1] = c.args[1] end
        end
        return out
    end
    function g.has_text(pattern)
        for _, s in ipairs(g.texts()) do
            if tostring(s):find(pattern) then return true end
        end
        return false
    end
    return g
end

-- re.* callback registry.
function M.re()
    local r = { frame = {}, draw = {}, reset = {}, config_save = {} }
    r.api = {
        on_frame = function(fn) r.frame[#r.frame + 1] = fn end,
        on_draw_ui = function(fn) r.draw[#r.draw + 1] = fn end,
        on_script_reset = function(fn) r.reset[#r.reset + 1] = fn end,
        on_config_save = function(fn) r.config_save[#r.config_save + 1] = fn end,
    }
    function r.run(list)
        for _, fn in ipairs(r[list]) do fn() end
    end
    return r
end

-- System.Guid value-type stand-in (fields mData1..mData4_7).
function M.guid(d1, d2, d3, bytes)
    local f = { mData1 = d1, mData2 = d2, mData3 = d3 }
    for i = 0, 7 do f["mData4_" .. i] = bytes[i + 1] end
    return { get_field = function(_, name) return f[name] end }
end

local sdk_env = require("seamless_coop.game.sdk_env")
local function gtext(g) return g and sdk_env.guid_to_string(g) or nil end
M.gtext = gtext
M.ZERO = M.guid(0, 0, 0, { 0, 0, 0, 0, 0, 0, 0, 0 })

-- Net_Party's leaveLinkPartySync as build 26623353 names it (the hook name tests fire).
M.LEAVE_SYNC = "app.NetworkRequestManager.INet_LinkParty.leaveLinkPartySync"

-- The game's memory around the Link Party list, as plain bytes at made-up addresses: what sdk.to_valuetype(address)
-- reads. build() writes the list as it is now; address_of(member) is where a member's Net_UserInfo sits.
M.OFF = { uim = 0x128, link = 0x30, session = 0x18, list = 0x20, param = 0x10, valid = 0x18, is_self = 0x19, index = 0x1C,
          HunterId = 0x10, UserId = 0x20, OnlineId = 0x50, PlName = 0x58, MemberListProgressId = 0x70, FieldId = 0x74,
          PlatformId = 0x75, IsPartySync = 0x76, IsQuest = 0x77 }
local function memory(g)
    local O, mem, guids, infos, words = M.OFF, {}, {}, {}, {}
    local top = 0x10000000
    local function alloc(n)
        local a = top
        top = top + (n + 0x1F) // 0x10 * 0x10
        return a
    end
    local function put(a, n, v)
        for i = 0, n - 1 do mem[a + i] = (v >> (8 * i)) & 0xFF end
    end
    local function word(s)
        if s == nil then return 0 end
        if not words[s] then
            local a, n = alloc(0x200), 0
            for _, c in utf8.codes(s) do -- UTF-16
                if c > 0xFFFF then
                    put(a + 0x14 + 2 * n, 2, 0xD800 + ((c - 0x10000) >> 10))
                    n, c = n + 1, 0xDC00 + ((c - 0x10000) & 0x3FF)
                end
                put(a + 0x14 + 2 * n, 2, c)
                n = n + 1
            end
            put(a + 0x10, 4, n)
            words[s] = a
        end
        return words[s]
    end
    local function put_guid(a, g_)
        local t = g_ and gtext(g_):gsub("-", "") or ("0"):rep(32)
        local function x(i, n) return tonumber(t:sub(i, i + n - 1), 16) end
        put(a, 4, x(1, 8)) put(a + 4, 2, x(9, 4)) put(a + 6, 2, x(13, 4))
        for i = 0, 7 do put(a + 8 + i, 1, x(17 + 2 * i, 2)) end
        guids[a] = g_
    end
    local self = { word = word }
    function self.write(m)
        local i = infos[m]
        if not i then
            i = { info = alloc(0x40), param = alloc(0x100) }
            infos[m] = i
        end
        local p = i.param
        put(i.info + O.param, 8, p)
        put(i.info + O.valid, 1, m.valid and 1 or 0)
        put(i.info + O.is_self, 1, m.self and 1 or 0)
        put(i.info + O.index, 4, m.index or 0)
        put_guid(p + O.HunterId, not m.fields_empty and m.hunter or nil)
        put_guid(p + O.UserId, not m.fields_empty and m.user or nil)
        put(p + O.OnlineId, 8, word(m.name))
        put(p + O.PlName, 8, word(m.pl_name))
        put(p + O.MemberListProgressId, 2, m.progress or 0)
        put(p + O.FieldId, 1, m.stage or 0)
        put(p + O.PlatformId, 1, m.platform or 0)
        put(p + O.IsPartySync, 1, m.sync and 1 or 0)
        put(p + O.IsQuest, 1, m.in_quest and 1 or 0)
        return i.info
    end
    self.address_of = self.write
    function self.member_at(a)
        for m, i in pairs(infos) do
            if i.info == a then return m end
        end
    end
    local nm, uim, list, arr = alloc(0x200), alloc(0x80), alloc(0x40), alloc(0x20 + 8 * 16)
    put(nm + O.uim, 8, uim)
    put(uim + O.link, 8, list)
    put(list + O.list, 8, arr)
    function self.build()
        put(list + O.session, 4, g.list_kind or g.link_value)
        put(arr + 0x1C, 4, #g.members + 1) -- and one slot without a member
        for i, m in ipairs(g.members) do put(arr + 0x20 + 8 * (i - 1), 8, self.write(m)) end
        put(arr + 0x20 + 8 * #g.members, 8, 0)
        return nm
    end
    function self.value(a, type_name)
        if type_name == "System.Guid" and guids[a] then return guids[a] end
        local v = {}
        local function get(n)
            return function(_, off)
                local x = 0
                for i = 0, n - 1 do
                    local b = a + off + i
                    if b < 0x10000000 or b >= top then error(string.format("read outside the game's memory: %x", b)) end
                    x = x | (mem[b] or 0) << (8 * i)
                end
                return x
            end
        end
        v.read_byte, v.read_short, v.read_dword, v.read_qword = get(1), get(2), get(4), get(8)
        function v.get_field(_, name)
            if name == "mData1" then return v:read_dword(0) end
            if name == "mData2" then return v:read_short(4) end
            if name == "mData3" then return v:read_short(6) end
            return v:read_byte(8 + tonumber(name:match("_(%d)$")))
        end
        return v
    end
    return self
end

-- A fake game implementing every registry entry. members: list of
-- { valid, self, hunter (guid), user (guid), name, platform, index, progress, sync, stage, in_quest }; fields_empty =
-- the ID fields are empty and only the getters know the IDs. The mod reads them from memory() only: g.wrapped counts
-- every member handed over as a game object.
-- Invites: g.quest_invites[guid text] = { mission, quest }, g.sync_invites[guid text] = { password, stage }, keyed by
-- whichever ID the test chooses (the game's own choice is what the mod must find out). g.calls lists every act call.
-- g.refuse = { quest = "error" | "ignore", sync = ..., invite = ..., menu = ... } makes the game refuse.
-- Build 6: g.can_sync (the game allows Environment Link here), g.joining (the game is joining Environment Link),
-- g.join_code (what isEnableJoinAcceptPartySync answers), g.leave_flag (_IsLeaveStoryEvent); a mission controller
-- keeps `enabled` and `cleared` objective lists; g.world_follows = false makes recorded clears move nothing there,
-- g.states_work = false the same for objective states.
function M.game(opts)
    opts = opts or {}
    local g = { members = opts.members or {}, progress = opts.progress or 250, link_value = 3, talking = false,
                can_sync = true, joining = false, join_code = 0, leave_flag = false, world_follows = true,
                states_work = true,
                cutscene = false, quest_invites = {}, sync_invites = {}, calls = {}, refuse = {}, controllers = {},
                quest_list = M.fobj({ _Array = { get_elements = function() return {} end } }) }
    local function me()
        for _, m in ipairs(g.members) do
            if m.self then return m end
        end
    end
    local function record(name, ...) g.calls[#g.calls + 1] = { name = name, args = table.pack(...) } end
    function g.called(name)
        local out = {}
        for _, c in ipairs(g.calls) do
            if c.name == name then out[#out + 1] = c end
        end
        return out
    end
    -- The controller of an active mission on this PC: records the story steps the mod makes.
    function g.activate(mission, enabled)
        local c = { mission = mission, steps = {}, enabled = enabled or { 1 }, cleared = {} }
        g.controllers[mission] = c
        return c
    end
    -- A game List<Int32>: Count and Item, as REFramework calls them.
    local function int_list(items)
        return { call = function(_, name, i)
            if name == "get_Count" then return #items end
            if name == "get_Item" then return items[i + 1] end
        end }
    end
    local function drop(list, v)
        for i = #list, 1, -1 do
            if list[i] == v then table.remove(list, i) end
        end
    end
    local function add(list, v)
        for _, x in ipairs(list) do
            if x == v then return end
        end
        list[#list + 1] = v
    end
    local party = { name = "party", fields = {} }
    function party.get_field(self, name)
        if name == "_IsLeaveStoryEvent" then return g.leave_flag end
        return self.fields[name]
    end
    local nrm = { name = "nrm" }
    local hud = { get_type_definition = function()
        return { get_full_name = function() return "app.GUI020011" end }
    end }
    local other_gui = { get_type_definition = function()
        return { get_full_name = function() return "app.GUI000001" end }
    end }
    g.huds = { other_gui, hud }
    local gm = { name = "gm", fields = { _AllGUI = { get_elements = function() return g.huds end } } }
    local mm = { name = "mm" }
    local mem = memory(g)
    g.memory, g.wrapped = mem, 0
    local nm = { name = "nm", fields = { _Party = party, _RequestManager = nrm }, get_address = function()
        g.list_reads = (g.list_reads or 0) + 1 -- only the member list reader asks for this address
        return mem.build()
    end }
    local GUID = M.ptype("System.Guid", "vt")
    local ACTION = M.ptype("System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>", "obj")
    local BOOL = M.ptype("System.Boolean", "prim")
    local function getter(key) return function(o) return o[key] end end
    g.types = {
        ["app.MissionManager"] = { methods = {
            ["getProgressId()"] = function() return g.progress end,
            ["getPartySyncProgressId()"] = function() return 0 end,
            ["getEnableMissionController(app.MissionIDList.ID)"] = function(_, mission) return g.controllers[mission] end,
            ["evNetJoinMember(app.net_session_manager.SESSION_TYPE, System.Int32, System.Boolean, System.Guid)"] = {
                params = { M.ptype("app.net_session_manager.SESSION_TYPE", "enum"), M.ptype("System.Int32"),
                           M.ptype("System.Boolean"), GUID }, fn = function() end },
            ["getCanPartySyncInfoInCurrentStage()"] = function() return g.can_sync end,
        } },
        ["app.NetworkManager"] = { fields = { _Party = true, _RequestManager = true, _UserInfoManager = M.OFF.uim } },
        ["System.Guid"] = { fields = { Empty = M.ZERO } },
        ["app.Net_UserInfoManager"] = { fields = { _mlkInfo = M.OFF.link }, methods = {
            -- the real parameters are not known yet; the mod needs none of them
            onJoinMember = { params = { M.ptype("app.Net_UserInfo", "obj") }, fn = function() end },
        } },
        ["app.net_session_manager.SESSION_TYPE"] = { fields = { LINK = g.link_value } },
        ["app.Net_UserInfoList"] = { fields = { _ListInfo = M.OFF.list, sessionType = M.OFF.session } },
        ["app.Net_UserInfo"] = { methods = {
            ["get_HunterId()"] = getter("hunter"),
            ["get_UserId()"] = getter("user"),
        }, fields = { param = M.OFF.param, ["<IsValid>k__BackingField"] = M.OFF.valid,
                      ["<IsSelf>k__BackingField"] = M.OFF.is_self, ["<MemberIndex>k__BackingField"] = M.OFF.index } },
        ["app.Net_UserParam"] = { fields = { HunterId = M.OFF.HunterId, UserId = M.OFF.UserId, OnlineId = M.OFF.OnlineId,
            PlName = M.OFF.PlName, MemberListProgressId = M.OFF.MemberListProgressId, FieldId = M.OFF.FieldId,
            PlatformId = M.OFF.PlatformId, IsPartySync = M.OFF.IsPartySync, IsQuest = M.OFF.IsQuest } },
        ["app.DialogueManager"] = { methods = { ["get_IsTalking()"] = function() return g.talking end } },
        ["app.DemoMediator"] = { methods = { ["isExistRequestPlaying()"] = function() return g.cutscene end } },
        ["app.Net_Party"] = { methods = {
            addQuestInviteNotify = { fn = function() end,
                params = { M.ptype("app.Net_UserInfo", "obj"), M.ptype("app.MissionIDList.ID", "enum") } },
            -- build 26623353: only the explicit interface method, no plain leaveLinkPartySync
            [M.LEAVE_SYNC .. "(System.Boolean, app.Net_Party.PARTY_SYNC_OPTION)"] = { fn = function() end,
                params = { M.ptype("System.Boolean", "prim"), M.ptype("app.Net_Party.PARTY_SYNC_OPTION", "enum") } },
            ["isRecvInviteQuest(System.Guid)"] = function(_, id) return g.quest_invites[gtext(id)] ~= nil end,
            ["getRecvInviteQuestIndex(System.Guid)"] = function(_, id)
                local inv = g.quest_invites[gtext(id)]
                return inv and inv.index or -1
            end,
            ["get_InvitedQuestList()"] = function() return g.quest_list end,
            ["checkAndAcceptSyncQuest(System.Boolean, app.cActiveQuestData)"] = { params = { BOOL,
                M.ptype("app.cActiveQuestData", "obj") }, fn = function(_, b, quest)
                record("checkAndAcceptSyncQuest", b, quest)
                for key, inv in pairs(g.quest_invites) do
                    if inv.quest == quest then
                        g.quest_invites[key] = nil
                        me().in_quest = true
                    end
                end
                return true
            end },
            ["isRecvInviteSync(System.Guid)"] = function(_, id) return g.sync_invites[gtext(id)] ~= nil end,
            ["getInviteSyncInfo(System.Guid)"] = function(_, id)
                local inv = g.sync_invites[gtext(id)]
                return inv and M.fobj({ _Password = inv.password, _Stage = inv.stage, _HostProgress = inv.host }) or nil
            end,
            ["isEnableJoinAcceptPartySync(System.Guid)"] = function() return g.join_code end,
            ["get_IsJoiningSync()"] = function() return g.joining end,
            ["get_IsJoiningSyncToLoad()"] = function() return false end,
        }, fields = { _IsLeaveStoryEvent = true } },
        ["app.NETWORK_ERROR_CODE"] = { fields = { NONE = 0, FAKE_STORY_BEHIND = 7 } },
        ["app.MissionController.OBJECTIVE_STATE"] = { fields = { WAIT = 0, ENABLE = 1, SKIP = 2, CLEAR = 3 } },
        ["app.GUIManager"] = { fields = { _AllGUI = true } },
        ["app.GUI020011"] = {},
        -- The game's menu request: invites the whole Link Party; here they all come back at once (as if each pressed Y).
        ["app.cGUINetworkRequest"] = { methods = {
            reqLinkPartySyncInvite = { static = true, params = { M.ptype("app.GUI020011", "obj") }, fn = function(_, gui)
                record("reqLinkPartySyncInvite", gui)
                if g.refuse.menu == "error" then error("refused") end
                if g.refuse.menu == "ignore" then return end
                for _, m in ipairs(g.members) do m.sync = true end
            end },
        } },
        ["app.NetworkRequestManager"] = { methods = {
            ["joinSession(app.net_session_manager.SESSION_TYPE, System.UInt32, System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>)"] = {
                fn = function() end },
            ["joinSession(app.net_session_manager.SESSION_TYPE, app.net_session_manager.cJoinSessionInfo, System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>)"] = {
                fn = function() end },
            ["joinSessionCallback(System.Boolean, System.Int32, System.Byte[])"] = { fn = function() end },
            ["acceptInviteLinkPartyQuest(System.Guid, System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>)"] = {
                params = { GUID, ACTION }, fn = function(_, id, cb)
                    record("acceptInviteLinkPartyQuest", id, cb)
                    if g.refuse.quest == "error" then error("NullReferenceException") end
                    if g.refuse.quest == "ignore" then return end
                    if g.quest_invites[gtext(id)] then
                        g.quest_invites[gtext(id)] = nil
                        me().in_quest = true
                    end
                end },
            ["acceptInviteLinkPartySync(System.Guid, System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>, "
                .. "System.String, System.Boolean)"] = { params = { GUID, ACTION, M.ptype("System.String", "obj"), BOOL },
                fn = function(_, id, cb, pw, b)
                    record("acceptInviteLinkPartySync", id, cb, pw, b)
                    if g.refuse.sync == "error" then error("refused") end
                    local inv = g.sync_invites[gtext(id)]
                    if inv and inv.password == pw and g.refuse.sync ~= "ignore" then
                        g.sync_invites[gtext(id)] = nil
                        me().sync = true
                    end
                end },
            ["inviteLinkPartySync(System.Guid, app.FieldDef.STAGE, System.Action`2<System.Boolean,app.NETWORK_ERROR_CODE>)"] = {
                params = { GUID, M.ptype("app.FieldDef.STAGE", "enum"), ACTION }, fn = function(_, id, stage, cb)
                    record("inviteLinkPartySync", id, stage, cb)
                    if g.refuse.invite == "error" then error("refused") end
                    if g.refuse.invite == "ignore" then return end
                    for _, m in ipairs(g.members) do m.sync = true end
                end },
        } },
        ["app.Net_Party.PARTY_SYNC_OPTION"] = { fields = { LEAVE_StoryEvent = 1 } },
        ["app.MissionController"] = { methods = {
            setClearObjective = { fn = function(c, mission, objective, b)
                if type(c) == "table" and c.steps then
                    c.steps[#c.steps + 1] = { mission, objective, b }
                    if g.world_follows then
                        drop(c.enabled, objective)
                        add(c.cleared, objective)
                        add(c.enabled, objective + 1)
                    end
                end
            end, params = { M.ptype("app.MissionIDList.ID", "enum"),
                M.ptype("System.Int32", "prim"), M.ptype("System.Boolean", "prim") } },
            ["setObjectiveState(System.Int32, app.MissionController.OBJECTIVE_STATE)"] = { fn = function(c, o, state)
                c.steps[#c.steps + 1] = { "state", o, state }
                if not g.states_work then return end
                if state == 1 then add(c.enabled, o) end
                if state == 3 then drop(c.enabled, o) add(c.cleared, o) end
            end, params = { M.ptype("System.Int32", "prim"), M.ptype("app.MissionController.OBJECTIVE_STATE", "enum") } },
            ["getEnableObjectiveIdList()"] = function(c) return int_list(c.enabled) end,
            ["getClearObjectiveList()"] = function(c) return int_list(c.cleared) end,
            setMissionClear = { fn = function(c) if type(c) == "table" and c.steps then c.steps[#c.steps + 1] = { "clear" } end end },
            ["get_ParentMissionID()"] = function(c) return c.mission end,
        } },
    }
    for _, name in ipairs(opts.remove_types or {}) do g.types[name] = nil end
    g.singletons = { ["app.MissionManager"] = mm, ["app.NetworkManager"] = nm, ["app.DialogueManager"] = {},
                     ["app.DemoMediator"] = {}, ["app.GUIManager"] = gm }
    g.sdk = M.sdk(g.types, g.singletons)
    local to_valuetype, to_object = g.sdk.to_valuetype, g.sdk.to_managed_object
    function g.sdk.to_valuetype(p, type_name)
        if type(p) == "number" then return mem.value(p, type_name) end
        return to_valuetype(p)
    end
    function g.sdk.to_int64(p) -- a hook's pointer to a member is that member's address
        if type(p) == "table" and p.valid ~= nil then return mem.address_of(p) end
        return p
    end
    function g.sdk.to_managed_object(p)
        local m = type(p) == "number" and mem.member_at(p) or (type(p) == "table" and p.valid ~= nil and p) or nil
        if m then
            g.wrapped = g.wrapped + 1
            return m
        end
        return to_object(p)
    end
    -- A member made by a script (party.check): its setters write the fields above.
    function g.sdk.create_instance(name)
        local m = { valid = false }
        local KEY = { HunterId = "hunter", UserId = "user", OnlineId = "name", PlName = "pl_name", IsSelf = "self",
                      MemberIndex = "index", PlatformId = "platform", MemberListProgressId = "progress",
                      IsPartySync = "sync", FieldId = "stage", IsQuest = "in_quest" }
        function m.add_ref() return m end
        function m.get_field() return {} end
        function m.call(_, sig, v)
            local key = assert(KEY[sig:match("^set_(%w+)%(")], sig)
            if not (g.broken_setters and g.broken_setters[key]) then m[key] = type(v) == "table" and v.text or v end
        end
        function m.get_address() return mem.write(m) end
        return m
    end
    function g.sdk.create_managed_string(s_)
        return { text = s_, get_address = function() return mem.word(s_) end }
    end
    return g
end

-- seamless_net plugin stand-in that records traffic.
function M.net(opts)
    opts = opts or {}
    local n = { sent = {}, allowed = {}, inbox = {}, closed = {} }
    n.version = function() return { plugin = "0.1.0", api = 1, channel = 2246 } end
    n.game_build = function() return opts.build or 24705561 end
    n.friends_in_game = function() return opts.friends or {} end
    n.allow = function(id, on)
        n.allowed[id] = on and true or nil
        return true
    end
    n.send = function(id, data, reliable)
        n.sent[#n.sent + 1] = { id = id, data = data, reliable = reliable }
        return true
    end
    n.poll = function()
        local out = n.inbox
        n.inbox = {}
        return out
    end
    n.close = function(id) n.closed[#n.closed + 1] = id return true end
    n.local_id = function() return "76561198000000099" end
    n.status = function()
        return { steam = true, relay = 100, sent = #n.sent, received = 0, dropped_not_allowed = 0, dropped_size = 0,
                 dropped_rate = 0, backup = opts.backup or { state = "done", message = "ok", files = 2, verified = 2,
                                                             folder = "20261021-100000" } }
    end
    return n
end

return M