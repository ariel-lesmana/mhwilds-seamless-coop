-- Settings (spec §7) with validation. Persisted as reframework/data/seamless_coop/config.json through an injected
-- store { load = fn() -> table|nil, save = fn(table) -> bool }.
local M = {}

M.DEFAULTS = {
    enabled = true,
    seamless_story_join = true,
    auto_follow = "story",
    return_with_leader = true,
    match_start_point = true,
    share_cutscenes = true,
    skip_mode = "vote",
    show_skip_prompt = true,
    catch_up_distance_m = 60,
    save_backup_on_launch = true,
    save_backups_to_keep = 10,
    overlay_visible = true,
    log_level = "info",
    hotkey_kill_switch = "Ctrl+F12",
    hotkey_overlay = "F11",
    hotkey_join = "F9",
    hotkey_vote_skip = "F10",
    dev_tools = false,
    dev_selftest = false,
    dev_member_check = false, -- one check of the member reader at start on a made-up member (title-check.ps1)
    -- Test parts of the M2 test build (docs/testing/m2-test-build.md), each with its own switch in the panel.
    part_link = true,          -- step 3: modded Link Party members find and check each other
    part_probe = false,        -- step 4: watch-only research probe (seamless_coop_probe.lua) writes a trace
    part_signatures = true,    -- step 4: method signatures steps 5 to 7 need, read from the type database (read only)
    part_auto_accept = false,  -- step 5: accept the leader's hunt invite by itself (features/parts.lua, acts.lua)
    part_relink = false,       -- step 6: invite and accept again when a story event drops Environment Link
    part_follow_story = false, -- step 7: follow the leader's story through the game's routines, forward only
    follow_lead = false,       -- step 7: this PC leads (sends its story steps, never records a friend's)
    part_join_pause = true,    -- the Link Party list is left alone while this PC joins (a public mod saw crashes from it)
    part_join_host = true,     -- the same on the PC that is being joined, from the game's own member-joined events
    part_relink_later = false, -- step 6b: the game's own invite at the next moment it allows a link, at every story drop
    part_follow_states = true, -- step 7b: if your world does not follow a step, also the leader's objective states
    test_characters = {},      -- hunter IDs marked in the panel as test characters (steps 5 to 7 act only on these)
}

local RULES = {
    enabled = { type = "boolean" },
    seamless_story_join = { type = "boolean" },
    auto_follow = { enum = { off = true, story = true, all = true } },
    return_with_leader = { type = "boolean" },
    match_start_point = { type = "boolean" },
    share_cutscenes = { type = "boolean" },
    skip_mode = { enum = { vote = true, leader = true, ["local-if-seen"] = true } },
    show_skip_prompt = { type = "boolean" },
    catch_up_distance_m = { type = "number", min = 10, max = 500 },
    save_backup_on_launch = { type = "boolean" },
    save_backups_to_keep = { type = "number", min = 1, max = 50, integer = true },
    overlay_visible = { type = "boolean" },
    log_level = { enum = { debug = true, info = true, warn = true, error = true } },
    hotkey_kill_switch = { type = "string", max = 24 },
    hotkey_overlay = { type = "string", max = 24 },
    hotkey_join = { type = "string", max = 24 },
    hotkey_vote_skip = { type = "string", max = 24 },
    dev_tools = { type = "boolean" },
    dev_selftest = { type = "boolean" },
    dev_member_check = { type = "boolean" },
    part_link = { type = "boolean" },
    part_probe = { type = "boolean" },
    part_signatures = { type = "boolean" },
    part_auto_accept = { type = "boolean" },
    part_relink = { type = "boolean" },
    part_follow_story = { type = "boolean" },
    follow_lead = { type = "boolean" },
    part_join_pause = { type = "boolean" },
    part_join_host = { type = "boolean" },
    part_relink_later = { type = "boolean" },
    part_follow_states = { type = "boolean" },
    test_characters = { list = "^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$", max = 3 },
}

-- Returns nil if valid, else a reason string.
function M.check(key, value)
    local rule = RULES[key]
    if not rule then return "unknown setting" end
    if rule.enum then
        if not rule.enum[value] then return "not an allowed value" end
        return nil
    end
    if rule.list then
        if type(value) ~= "table" then return "expected a list" end
        local n = 0
        for k, v in pairs(value) do
            n = n + 1
            if math.type(k) ~= "integer" or type(v) ~= "string" or not v:match(rule.list) then return "bad list item" end
        end
        if n ~= #value then return "expected a list" end
        if n > rule.max then return "too many items" end
        return nil
    end
    if type(value) ~= rule.type then return "expected " .. rule.type end
    if rule.type == "number" then
        if value ~= value then return "not a number" end
        if rule.integer and math.type(value) ~= "integer" and value % 1 ~= 0 then return "expected an integer" end
        if (rule.min and value < rule.min) or (rule.max and value > rule.max) then return "out of range" end
    elseif rule.type == "string" and rule.max and #value > rule.max then
        return "too long"
    end
    return nil
end

local Config = {}
Config.__index = Config

-- Loads and validates. Invalid or unknown entries are dropped (defaults apply) and reported in cfg.warnings.
function M.new(store)
    local self = setmetatable({ store = store, values = {}, warnings = {} }, Config)
    for k, v in pairs(M.DEFAULTS) do self.values[k] = v end
    local loaded = store and store.load and store.load()
    if type(loaded) == "table" then
        for k, v in pairs(loaded) do
            local reason = M.check(k, v)
            if reason then
                self.warnings[#self.warnings + 1] = string.format("config: ignored %s (%s)", tostring(k), reason)
            else
                if RULES[k].integer then v = math.tointeger(v) or v end
                self.values[k] = v
            end
        end
    end
    return self
end

function Config:get(key)
    return self.values[key]
end

-- Returns true, or false + reason.
function Config:set(key, value)
    local reason = M.check(key, value)
    if reason then return false, reason end
    self.values[key] = value
    self.dirty = true
    return true
end

function Config:save()
    if not (self.store and self.store.save) then return false end
    local ok = self.store.save(self.values)
    if ok then self.dirty = false end
    return ok
end

return M
