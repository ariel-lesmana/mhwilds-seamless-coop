-- Decisions for steps 5 and 6 (docs/design/f1-story-together.md: L3 regroup at the gate, L1 stay linked). Pure
-- functions: features/parts.lua feeds them the party, the peers and what the game just did, and logs the answer.
local M = {}

-- Steps 5 to 7 act only when every other Link Party member is a Steam friend running a compatible build of the mod
-- whose hunter ID the handshake proved (spec F1.3, C7). Candidates are only ever made from the player's Steam friends
-- who are in the game (net/discovery.lua), so "compatible" here means: Steam friend, modded, same versions, identity.
-- Returns ok, reason, number of other members.
function M.party_check(members, peers)
    local by_hunter = {}
    for _, p in pairs(peers or {}) do
        if p.expected_hunter then by_hunter[p.expected_hunter] = p end
    end
    local n = 0
    for _, m in ipairs(members or {}) do
        if not m.self then
            n = n + 1
            local p = m.hunter and by_hunter[m.hunter]
            local who = "member " .. tostring(m.index or n)
            if not p then return false, who .. " is not a Steam friend in game with the mod", n end
            if p.state ~= "compatible" then return false, who .. " is " .. p.state, n end
        end
    end
    if n == 0 then return false, "no other Link Party member", 0 end
    return true, nil, n
end

function M.peer_by_hunter(peers, hunter)
    if not hunter then return nil end
    for _, p in pairs(peers or {}) do
        if p.expected_hunter == hunter and p.state == "compatible" then return p end
    end
    return nil
end

-- The story point a peer last reported (heartbeat, else HELLO), or nil.
function M.peer_story(p)
    local s = (p.remote_state and p.remote_state.story) or (p.hello and p.hello.story)
    if s and s >= 0 then return s end
    return nil
end

-- Step 5: accepting a story hunt moves the inviter's story point on in the same moment the invite goes out (run 1:
-- 250 to 300 at the Quematrice gate, docs/re/run1-analysis.md §3). An inviter who moved from your point this
-- recently still counts as at your point.
M.HUNT_JUMP_S = 120

-- Step 5: the game noted a quest invite from the member with hunter ID `invite.hunter`.
-- ctx = { members, peers, own_story, safe = true | false | nil (unknown), now }.
-- Returns "accept" | "wait" | "refuse", reason.
function M.decide_invite(ctx, invite)
    local ok, why = M.party_check(ctx.members, ctx.peers)
    if not ok then return "refuse", why end
    local p = M.peer_by_hunter(ctx.peers, invite.hunter)
    if not p then return "refuse", "the invite is not from a Link Party member with the mod" end
    local theirs = M.peer_story(p)
    if not theirs or not ctx.own_story or ctx.own_story < 0 then return "refuse", "story point unknown" end
    local hunt_jump = theirs > ctx.own_story and p.story_was == ctx.own_story and p.story_moved and ctx.now
        and ctx.now - p.story_moved <= M.HUNT_JUMP_S
    if theirs ~= ctx.own_story and not hunt_jump then
        return "refuse", string.format("not at the same story point (yours %d, theirs %d)", ctx.own_story, theirs)
    end
    if ctx.safe == false then return "wait", "in a conversation or cutscene" end
    return "accept", ctx.safe == nil and "safe moment unknown" or nil
end

-- Step 6: the game left Environment Link with `option` (a Net_Party.PARTY_SYNC_OPTION value).
-- ctx = { members, peers, story_event = value of LEAVE_StoryEvent }.
-- Returns "relink" | "fallback" | "ignore", reason. "fallback" = stay apart now, regroup at the hunt (M1, step 5).
function M.decide_sync_left(ctx, option)
    if option ~= ctx.story_event then
        return "ignore", "not a story event (option " .. tostring(option) .. ")"
    end
    local ok, why = M.party_check(ctx.members, ctx.peers)
    if not ok then return "fallback", why end
    return "relink"
end

-- Step 6b: why modded friends dropped out of this PC's Environment Link at time `at`, from what the mod saw within
-- `window` s. seen = { leave = { at, option } (this PC's leaveLinkPartySync), story_event = LEAVE_StoryEvent's value,
-- own_flag = the game's _IsLeaveStoryEvent (true, false or nil), relink = { at, who } (a friend's RELINK) }.
-- Returns "story", how it is known | "purpose", how | nil (not known).
function M.drop_source(seen, at, window)
    local l = seen.leave
    if l and math.abs(l.at - at) <= window then
        if l.option == seen.story_event then
            return "story", "your game left it for a story event (leaveLinkPartySync, option " .. tostring(l.option) .. ")"
        end
        return "purpose", "your game left it with option " .. tostring(l.option) .. ", not a story event"
    end
    if seen.own_flag == true then return "story", "your game's own flag _IsLeaveStoryEvent is set" end
    local r = seen.relink
    if r and math.abs(r.at - at) <= window then return "story", "friend " .. r.who .. "'s game left it for a story event" end
    return nil
end

-- Step 6b: who sends the invite: the lowest hunter ID of this PC and `hunters`, every modded friend who was in
-- Environment Link with it before the drop (IDs compared, never logged). The others accept it.
function M.inviter(self_hunter, hunters)
    local low = self_hunter
    for _, h in ipairs(hunters) do
        if h < low then low = h end
    end
    return low
end

return M
