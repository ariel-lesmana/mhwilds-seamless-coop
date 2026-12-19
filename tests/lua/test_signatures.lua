-- The read-only signature list (game/signatures.lua) over a fake type database shaped like REFramework's bindings.
local t = require("lib.t")
local sig = require("seamless_coop.game.signatures")

local function td(name, o)
    o = o or {}
    local d = { name = name }
    function d.get_full_name(self) return self.name end
    function d.get_methods() return o.methods or {} end
    function d.get_fields() return o.fields or {} end
    function d.is_enum() return o.enum == true end
    function d.get_generic_argument_types() return o.generic or {} end
    return d
end

local function method(name, params, names, ret, static)
    return {
        get_name = function() return name end,
        get_param_types = function() return params end,
        get_param_names = function() return names end,
        get_return_type = function() return ret end,
        is_static = function() return static == true end,
    }
end

local function field(name, ftype, value, static)
    return {
        get_name = function() return name end,
        get_type = function() return ftype end,
        get_data = function(_, obj) assert(obj == nil) return value end,
        is_static = function() return static == true end,
    }
end

local function world(opts)
    local guid, bool, void = td("System.Guid"), td("System.Boolean"), td("System.Void")
    local int = td("System.Int32")
    local stage = td("app.FieldDef.STAGE", { enum = true, fields = { field("value__", int, 0, false),
        field("ST101", int, 0, true), field("ST102", int, 1, true) } })
    local err = td("app.net_define.NETWORK_ERROR_CODE", { enum = true, fields = { field("NONE", int, 0, true) } })
    local cb = td("System.Action`3<System.Boolean,app.FieldDef.STAGE,app.net_define.NETWORK_ERROR_CODE>",
        { generic = { bool, stage, err } })
    local big = {}
    for i = 1, sig.MAX_ENUM + 1 do big[i] = field("M" .. i, int, i, true) end
    local mission = td("app.MissionIDList.ID", { enum = true, fields = big })
    local quest = td("app.cActiveQuestData", { fields = { field("_QuestId", int, nil, false) } })
    local types = {
        ["app.Net_Party"] = td("app.Net_Party", { methods = {
            method("joinPartySync", { guid, cb, bool }, { "id", "callback", "isRetry" }, void),
            method("checkAndAcceptSyncQuest", { bool, quest }, {}, bool),
            method("update", {}, {}, void),
        } }),
        ["app.MissionController"] = td("app.MissionController", { methods = {
            method("setClearObjective", { mission, int, bool }, { "mission", "objective", "force" }, void, true),
        } }),
    }
    if opts and opts.broken then
        types["app.Net_UserInfo"] = setmetatable({}, { __index = function() error("type database fault") end })
    end
    return { find_type_definition = function(name) return types[name] end }
end

local function has(lines, text)
    for _, l in ipairs(lines) do
        if l == text then return true end
    end
    return false
end

t.test("signatures: lists the wanted methods with parameter types, names and return type", function()
    local lines, summary = sig.read(world())
    t.ok(has(lines, "app.Net_Party.joinPartySync(System.Guid id, System.Action`3<System.Boolean,app.FieldDef.STAGE,"
        .. "app.net_define.NETWORK_ERROR_CODE> callback, System.Boolean isRetry) -> System.Void"))
    t.ok(has(lines, "app.Net_Party.checkAndAcceptSyncQuest(System.Boolean, app.cActiveQuestData) -> System.Boolean"))
    t.ok(has(lines, "static app.MissionController.setClearObjective(app.MissionIDList.ID mission, System.Int32 objective, "
        .. "System.Boolean force) -> System.Void"))
    t.no(has(lines, "app.Net_Party.update() -> System.Void"), "names outside the filter are left out")
    t.ok(has(lines, "# app.Net_Party: 3 methods, 2 listed (names with invite, accept, join, leave, sync, quest)"))
    t.ok(has(lines, "# app.NetworkRequestManager: not found"))
    t.ok(summary:find("^2 of 5 types read, 3 methods, 4 types they use; not found: app.NetworkRequestManager"), summary)
end)

t.test("signatures: enums the methods take are listed with values, big ones only counted; classes by field", function()
    local lines = sig.read(world())
    t.ok(has(lines, "enum app.FieldDef.STAGE: ST101=0, ST102=1"), "found inside the callback's generic arguments")
    t.ok(has(lines, "enum app.net_define.NETWORK_ERROR_CODE: NONE=0"))
    t.ok(has(lines, "enum app.MissionIDList.ID: " .. (sig.MAX_ENUM + 1) .. " values (too many to list)"))
    t.ok(has(lines, "type app.cActiveQuestData: 1 fields"))
    t.ok(has(lines, "  System.Int32 _QuestId"))
end)

t.test("signatures: a type that faults is reported, never raised", function()
    local lines, summary = sig.read(world({ broken = true }))
    t.ok(#lines > 0)
    t.ok(summary:find("3 of 5 types read"), summary)
end)
