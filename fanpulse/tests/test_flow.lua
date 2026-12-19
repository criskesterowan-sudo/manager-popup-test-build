local tick, stats, shown, messages
local renderer = {
    odu_fp_init = function() return 1 end,
    odu_fp_error = function() return "none" end,
    odu_fp_clear = function() end,
    odu_fp_is_active = function() return 0 end,
    odu_fp_show = function(path)
        shown[#shown + 1] = path
        return 1
    end,
}

ffi = {
    cdef = function() end,
    string = function(value) return value end,
    load = function(path)
        if path == "kernel32" then return {odu_fp_tick = function() return tick end} end
        return renderer
    end,
}
fs = {find_files = function()
    local returned = false
    return function()
        if not returned then
            returned = true
            return "card.png", "file"
        end
    end
end}
match = {stats = function() return stats end}
log = function(message) messages[#messages + 1] = message end
io.open = function(path)
    if path:match("sider%.log$") then
        return {lines = function()
            local returned = false
            return function()
                if not returned then
                    returned = true
                    return "==> swap chain: 1234"
                end
            end
        end, close = function() end}
    end
    return {close = function() end}
end

local m = dofile("fanpulse/ODU_FanPulse.lua")
local ctx = {sider_dir = "test\\", tournament_id = 17, extra_time = 0, penalties = 0,
    register = function() end}
local half = "common\\script\\flow\\match\\matchprehalftime.json"
local final = "common\\script\\flow\\match\\matchstatsresult.json"
tick, shown, messages = 0, {}, {}
m.init(ctx)

local function frame(period, minute, home, away)
    stats = {period = period, clock_minutes = minute, clock_seconds = 0,
        home_score = home, away_score = away, pk_home_score = 0, pk_away_score = 0}
    m.display_frame(ctx)
end

local function start()
    tick, shown, messages = 0, {}, {}
    m.context_reset()
    m.set_teams(ctx, 100, 4071)
    frame(1, 10, 0, 0)
    frame(1, 45, 1, 0)
    m.make_key(ctx, half)
    tick = 2000
    m.display_frame(ctx)
    assert(#shown == 1 and shown[1]:find("halftime_home_lead", 1, true))
    frame(2, 60, 2, 0)
end

local function finish(period, minute, home, away)
    frame(period, minute, home, away)
    m.make_key(ctx, final)
    tick = tick + 2000
    m.display_frame(ctx)
end

start()
finish(3, 90, 2, 0)
assert(#shown == 2 and shown[2]:find("fulltime_home_win", 1, true))
m.make_key(ctx, final)
tick = tick + 2000
m.display_frame(ctx)
assert(#shown == 2, "full-time must be shown only once")

start()
finish(2, 90, 2, 0)
assert(#shown == 2 and shown[2]:find("fulltime_home_win", 1, true))

start()
finish(3, 90, 1, 1)
assert(#shown == 2 and shown[2]:find("fulltime_draw", 1, true))

start()
ctx.extra_time = 1
finish(3, 90, 1, 1)
assert(#shown == 1, "do not show full-time before extra time")
ctx.extra_time = 0

start()
finish(3, 105, 2, 0)
assert(#shown == 1, "do not show full-time during extra-time break")

start()
finish(4, 120, 1, 2)
assert(#shown == 2 and shown[2]:find("fulltime_away_win", 1, true))

start()
frame(5, 120, 1, 1)
stats.pk_home_score, stats.pk_away_score = 3, 4
m.make_key(ctx, final)
tick = tick + 2000
m.display_frame(ctx)
assert(#shown == 2 and shown[2]:find("fulltime_away_win", 1, true))

print("FanPulse flow tests passed")
