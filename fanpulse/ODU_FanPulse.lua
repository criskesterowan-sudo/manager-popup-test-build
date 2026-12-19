local m = {version = "0.5-fulltime-period"}

local duration_ms = 6000

local root, renderer, kernel
local renderer_ready, renderer_failed, retry_at, render_error = false, false, 0, nil
local signature, flow_pending
local half_seen, final_seen, first_seen, second_seen
local queue, last_card

local function say(message)
    log("[ODU FANPULSE] " .. message)
end

local function now()
    return tonumber(kernel.odu_fp_tick())
end

local function reset_match()
    flow_pending = nil
    half_seen, final_seen, first_seen, second_seen = false, false, false, false
    queue, last_card = {}, {}
    if renderer_ready then renderer.odu_fp_clear() end
end

local function file_exists(path)
    local file = io.open(path, "rb")
    if not file then return false end
    file:close()
    return true
end

local function ensure_renderer(tick)
    if renderer_ready then return true end
    if renderer_failed or tick < retry_at then return false end
    retry_at = tick + 5000
    local file = io.open(root .. "sider.log", "r")
    if not file then
        say("cannot open sider.log; renderer not ready")
        return false
    end
    local address
    for line in file:lines() do
        address = line:match("^==> swap chain: (%x+)") or address
    end
    file:close()
    if not address then
        say("waiting for the game's swap chain")
        return false
    end
    if renderer.odu_fp_init(tonumber("0x" .. address)) ~= 1 then
        say("renderer init failed: " .. ffi.string(renderer.odu_fp_error()))
        renderer_failed = true
        return false
    end
    renderer_ready = true
    local warning = ffi.string(renderer.odu_fp_error())
    if warning ~= "none" then
        say("renderer warning: " .. warning .. "; further popups disabled")
        render_error = warning
        return false
    end
    say("renderer ready")
    return true
end

local function choose_card(category)
    local folder = root .. "content\\odu_fanpulse\\" .. category .. "\\"
    local files, alternatives = {}, {}
    for name, kind in fs.find_files(folder .. "*") do
        if kind == "file" and name:lower():match("%.png$") then
            files[#files + 1] = folder .. name
        end
    end
    table.sort(files)
    if #files == 0 then
        say("no PNG files in " .. category)
        return nil
    end
    for _, path in ipairs(files) do
        if path ~= last_card[category] then
            alternatives[#alternatives + 1] = path
        end
    end
    if #alternatives == 0 then alternatives = files end
    local path = alternatives[math.random(#alternatives)]
    last_card[category] = path
    return path
end

local function enqueue(category)
    local path = choose_card(category)
    if path then
        queue[#queue + 1] = {category = category, path = path}
        say("queued " .. category)
    end
end

local function break_category(kind, score)
    if kind == "halftime" then
        local diff = score.home - score.away
        if math.abs(diff) >= 3 then return "halftime_big_lead" end
        if diff > 0 then return "halftime_home_lead" end
        if diff < 0 then return "halftime_away_lead" end
        return "halftime_level"
    end

    if score.period == 5 and score.pk_home ~= score.pk_away then
        return score.pk_home > score.pk_away
            and "fulltime_home_win" or "fulltime_away_win"
    end

    local diff = score.home - score.away
    if diff == 0 then return "fulltime_draw" end
    if math.abs(diff) >= 3 then return "fulltime_big_win" end
    return diff > 0 and "fulltime_home_win" or "fulltime_away_win"
end

local function current_stats()
    if not match or not match.stats then return nil end
    local s = match.stats()
    if not s then return nil end
    local home, away = tonumber(s.home_score), tonumber(s.away_score)
    local period, minute, second = tonumber(s.period), tonumber(s.clock_minutes), tonumber(s.clock_seconds)
    if not home or not away or not period or not minute or not second
        or home < 0 or away < 0 or home > 99 or away > 99
        or home % 1 ~= 0 or away % 1 ~= 0
        or period < 1 or period > 5 or minute < 0 or second < 0 or second > 59 then
        return nil
    end
    return {home = home, away = away, period = period, minute = minute, second = second,
        pk_home = tonumber(s.pk_home_score) or 0, pk_away = tonumber(s.pk_away_score) or 0}
end

local function process_flow(s, tick)
    if not flow_pending then return end
    local p, clock = flow_pending, s.minute * 60 + s.second
    if s.home ~= p.score.home or s.away ~= p.score.away
        or s.pk_home ~= p.score.pk_home or s.pk_away ~= p.score.pk_away
        or (clock ~= p.clock and not
            ((p.kind == "halftime" and clock == 45 * 60) or
             (p.kind == "fulltime" and clock == 90 * 60))) then
        say(p.kind .. " flow cancelled after match continued")
        flow_pending = nil
    elseif tick - p.at >= 2000 then
        if p.kind == "halftime" then half_seen = true else final_seen = true end
        enqueue(break_category(p.kind, p.score))
        flow_pending = nil
    end
end

function m.set_teams(ctx, home, away)
    local current = tostring(ctx.tournament_id) .. ":" .. tostring(home) .. ":" .. tostring(away)
    if current ~= signature then
        reset_match()
        signature = current
    end
end

function m.context_reset()
    signature = nil
    reset_match()
end

function m.make_key(ctx, filename)
    if type(filename) ~= "string" or not signature or flow_pending then return end
    local path = filename:lower():gsub("/", "\\")
    local s = current_stats()
    if not s then return end
    local kind
    if path == "common\\script\\flow\\match\\matchprehalftime.json"
        and first_seen and not half_seen and not second_seen
        and s.minute >= 45 and (s.period == 1 or s.period == 2) then
        kind = "halftime"
    elseif path == "common\\script\\flow\\match\\matchstatsresult.json"
        and second_seen and not final_seen and s.minute >= 89 then
        local regular_time = s.period == 2 or (s.period == 3 and s.minute < 105)
        local completed_period = regular_time or (s.period == 4 and s.minute >= 119) or s.period == 5
        local drawn_before_extra = regular_time and s.home == s.away
        local drawn_before_penalties = s.period == 4 and s.home == s.away
        if completed_period and drawn_before_extra and
            (tonumber(ctx.extra_time) ~= 0 or tonumber(ctx.penalties) ~= 0) then
            say("fulltime skipped: match may continue to extra time or penalties")
        elseif completed_period and drawn_before_penalties and tonumber(ctx.penalties) ~= 0 then
            say("fulltime skipped: match may continue to penalties")
        elseif completed_period then
            kind = "fulltime"
        else
            say("fulltime flow ignored: period=" .. s.period .. " minute=" .. s.minute)
        end
    end
    if kind then
        flow_pending = {kind = kind, score = s,
            clock = s.minute * 60 + s.second, at = now()}
        say(kind .. " flow detected; waiting for confirmation")
    end
end

function m.display_frame(ctx)
    local tick = now()
    if not ensure_renderer(tick) then return end
    local warning = ffi.string(renderer.odu_fp_error())
    if warning == "D3D rendering failed" and not render_error then
        render_error = warning
        say(warning .. "; further popups disabled")
    end
    if render_error then return end
    local s = current_stats()
    if s and signature then
        if final_seen and s.period == 1 and s.minute < 10 and s.home == 0 and s.away == 0 then
            reset_match()
            say("new match detected")
        end
        if s.period == 1 and s.minute < 45 then first_seen = true end
        if s.period == 2 and s.minute >= 46 and s.minute < 90 then second_seen = true end
        process_flow(s, tick)
    end
    if renderer.odu_fp_is_active() == 0 and #queue > 0 then
        local item = table.remove(queue, 1)
        if renderer.odu_fp_show(item.path, duration_ms) ~= 1 then
            say("cannot show " .. item.category .. ": " .. ffi.string(renderer.odu_fp_error()))
        end
    end
end

function m.overlay_on()
    return "ODU FanPulse: halftime and full-time only"
end

function m.init(ctx)
    if not ffi or not fs or not fs.find_files or not match or not match.stats then
        say("requires LuaJIT extensions, filesystem and match statistics")
        return
    end
    if not ffi.__odu_fp_cdef then
        ffi.cdef[[
            unsigned long long odu_fp_tick(void) __asm__("GetTickCount64");
            int odu_fp_init(unsigned long long) __asm__("odu_fanpulse_init");
            int odu_fp_show(const char*, int) __asm__("odu_fanpulse_show");
            int odu_fp_is_active(void) __asm__("odu_fanpulse_is_active");
            void odu_fp_clear(void) __asm__("odu_fanpulse_clear");
            const char* odu_fp_error(void) __asm__("odu_fanpulse_error");
        ]]
        ffi.__odu_fp_cdef = true
    end
    root = ctx.sider_dir
    reset_match()
    local path = root .. "content\\odu_fanpulse\\odu_fanpulse_dx.dll"
    if not file_exists(path) then
        say("renderer DLL missing: " .. path)
        return
    end
    renderer = ffi.load(path)
    kernel = ffi.load("kernel32")
    ctx.register("set_teams", m.set_teams)
    ctx.register("context_reset", m.context_reset)
    ctx.register("livecpk_make_key", m.make_key)
    ctx.register("display_frame", m.display_frame)
    ctx.register("overlay_on", m.overlay_on)
    say("loaded v" .. m.version)
end

return m
