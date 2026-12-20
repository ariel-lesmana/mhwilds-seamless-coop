-- Step 7, Follow the leader's story (docs/design/f1-story-together.md L2, §4 and §5 P1). This module decides and
-- keeps the queue; it never calls the game. features/parts.lua does the rest.
-- P1: progress is never lowered, a save that is ahead of the leader's is never written, nothing is ever rolled back.
local M = {}

M.KINDS = { objective = true, mission_clear = true, objective_state = true }

-- Own story point against the leader's: "same", "behind", "ahead", or nil when either is unknown.
function M.classify(own, leader)
    if not own or not leader or own < 0 or leader < 0 then return nil end
    if own == leader then return "same" end
    return own < leader and "behind" or "ahead"
end

function M.is_test_character(list, hunter)
    for _, h in ipairs(list or {}) do
        if h == hunter then return true end
    end
    return false
end

-- True only when this launch's backup finished and every copied file was read back equal (seamless_net.dll).
function M.backup_confirmed(b)
    return type(b) == "table" and b.state == "done" and (b.files or 0) > 0 and b.verified == b.files
end

-- Everything that must hold before any step is followed (spec F1.9, F1.10, F5.3, F5.4). ctx:
--   on, link_on, hunter, test_characters, backup (seamless_net status().backup), party_ok, party_why, own_story
-- Returns ok, reason (the first check that fails).
function M.gate(ctx)
    if not ctx.on then return false, "switched off" end
    if not ctx.link_on then return false, "side channel off" end
    if not ctx.hunter then return false, "character not known yet (join a Link Party)" end
    if not M.is_test_character(ctx.test_characters, ctx.hunter) then return false, "not marked as a test character" end
    if not M.backup_confirmed(ctx.backup) then return false, "this launch's save backup is not confirmed on disk" end
    if not ctx.party_ok then return false, ctx.party_why or "party not ready" end
    if not ctx.own_story or ctx.own_story < 0 then return false, "story point unknown" end
    return true
end

local function key(kind, a) return kind .. ":" .. table.concat(a or {}, ",") end

local Follow = {}
Follow.__index = Follow

function M.new()
    return setmetatable({ last_q = {}, own_done = {}, queue = {}, stats = { queued = 0, applied = 0, refused = 0 } },
        Follow)
end

-- Our own game recorded a step (watch hook). A leader's copy of the same step is then never applied.
function Follow:own_step(kind, a)
    self.own_done[key(kind, a)] = true
end

-- A STORY_STEP from `from` (peer id + game session, so a restarted leader starts a new sequence).
-- step = { q, k, a, ps }: sequence, kind, integer arguments, the leader's story point when it was taken.
-- Returns "queued" | "duplicate" | "already_done" | "refused", reason.
function Follow:receive(from, step, own_story, gate_ok, gate_why)
    if self.stopped then return "refused", "stopped for this session: " .. self.stopped end
    if step.q <= (self.last_q[from] or 0) then return "duplicate", "sequence " .. step.q .. " already seen" end
    self.last_q[from] = step.q
    if not M.KINDS[step.k] then return "refused", "unknown step kind" end
    if not gate_ok then
        self.stats.refused = self.stats.refused + 1
        return "refused", gate_why
    end
    local c = M.classify(own_story, step.ps)
    if c ~= "same" then
        self.stats.refused = self.stats.refused + 1
        if c == "ahead" then return "refused", "your story is ahead of the leader's: never written (P1)" end
        if c == "behind" then return "refused", "your story is behind: catching up is not built" end
        return "refused", "story point unknown"
    end
    if self.own_done[key(step.k, step.a)] then return "already_done", "your own game recorded it" end
    self.queue[#self.queue + 1] = { from = from, step = step, before = own_story }
    self.stats.queued = self.stats.queued + 1
    return "queued"
end

-- At a safe moment (safe == true, never when unknown) hands each queued step to apply(item), oldest first. A step
-- our own game recorded while it waited is skipped. Returns the number handed over.
function Follow:drain(safe, apply)
    if self.stopped or safe ~= true then return 0 end
    local n = 0
    while #self.queue > 0 do
        local item = table.remove(self.queue, 1)
        if not self.own_done[key(item.step.k, item.step.a)] then
            apply(item)
            n = n + 1
            self.stats.applied = self.stats.applied + 1
        end
    end
    return n
end

-- P1 watch, on every story reading: if this character's story point ever goes down, following stops for the session
-- and the queue is dropped. Another character (new hunter ID) starts a new watch. Returns false once stopped.
function Follow:check_progress(hunter, story)
    if hunter ~= self.hunter then self.hunter, self.high = hunter, nil end
    if not story or story < 0 then return not self.stopped end
    if self.high and story < self.high then
        self.stopped = string.format("story point went down (%d to %d)", self.high, story)
        self.queue = {}
        return false
    end
    if not self.high or story > self.high then self.high = story end
    return not self.stopped
end

-- Kill switch, part switched off, or the leader left (`from` = its prefix, nil = all): queued steps are dropped,
-- never applied later. Returns how many were dropped.
function Follow:drop(from)
    local kept, n = {}, 0
    for _, item in ipairs(self.queue) do
        if from and item.from:sub(1, #from) ~= from then kept[#kept + 1] = item else n = n + 1 end
    end
    self.queue = kept
    return n
end

local function has(list, v)
    for _, x in ipairs(list or {}) do
        if x == v then return true end
    end
    return false
end
M.has = has

-- Step 7b, forward only: may this PC record objective `o` at `state`? st = { enable, skip, clear }, the game's own
-- OBJECTIVE_STATE values (WAIT, the start state, is never written). enabled/cleared: this PC's own lists, read now.
-- CLEAR or SKIP is allowed on an objective that is cleared in the list but still active (the world did not follow).
function M.forward_state(state, o, st, enabled, cleared)
    if state ~= st.enable and state ~= st.skip and state ~= st.clear then return false, "not a forward state" end
    if state == st.enable then
        if has(cleared, o) then return false, "already cleared in your game" end
        if has(enabled, o) then return false, "already active in your game" end
        return true
    end
    if has(cleared, o) and not has(enabled, o) then return false, "already cleared in your game" end
    return true
end

-- Same objectives active, order ignored.
function M.same_set(a, b)
    if #(a or {}) ~= #(b or {}) then return false end
    for _, v in ipairs(a) do
        if not has(b, v) then return false end
    end
    return true
end

return M
