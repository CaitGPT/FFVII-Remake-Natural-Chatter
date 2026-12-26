-- Natural Chatter: pure functions (no game calls), so tests/run_tests.py can check them offline.
local M = {}

M.DEFAULTS = {
    enabled = true,
    -- 1: the listener stands on the character you control instead of the camera. 0 = the game's own listener.
    listener_on_player = true,
    -- Which way that listener faces, so which way sounds pan: "cloud" (left and right follow the character's body),
    -- "camera" (they follow the screen) or "centre" (no panning at all).
    listener_facing = "cloud",
    -- The listener is turned again only when the camera's angle moved this many degrees ("camera" only).
    turn_step_deg = 2,
    -- How far passers-by can be heard, in metres: silent from range_m, full volume within a fifth of it, a straight
    -- fade between. 0 = the game's (full to 5 m, silent from 25 m; Sector 5 and Wall Market 2 m and 20 m).
    -- Read again at every load.
    range_m = 10,
    -- Advanced: the same range in centimetres. -1 = from range_m.
    asset_inner_cm = -1,
    asset_falloff_cm = -1,
    -- How far the crowd's grunts and gasps can be heard, same shape. 0 = the game's (full to 2 m, silent from 10 m);
    -- -1 = silent. Read again at every load.
    crowd_range_m = 4,
    -- Ctrl+Shift+<range_key> steps range_m through range_steps (0 = the game's), saves it and applies it at once.
    range_key = "V",
    range_steps = "7.5 10 12.5 15 0",
    -- Development: probe keys, a log beside the scripts, and the mod's own game-thread time every 30 s.
    probe = false,
    log = false,
    cost = false,
    tick_ms = 200,
}

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

function M.parse_settings(text)
    local out = {}
    for k, v in pairs(M.DEFAULTS) do out[k] = v end
    if not text then return out end
    for raw in text:gmatch("[^\r\n]+") do
        local line = trim(raw)
        if line ~= "" and line:sub(1, 1) ~= "#" then
            local key, value = line:match("^([%w_]+)%s*=%s*(.-)$")
            if key and M.DEFAULTS[key] ~= nil then
                local default = M.DEFAULTS[key]
                if type(default) == "boolean" then
                    out[key] = (value == "1" or value:lower() == "true" or value:lower() == "on")
                elseif type(default) == "number" then
                    local n = tonumber(value)
                    if n and n == n then out[key] = n end
                else
                    out[key] = value
                end
            end
        end
    end
    out.listener_facing = out.listener_facing:lower()
    if out.listener_facing == "center" then out.listener_facing = "centre" end
    if out.tick_ms < 50 then out.tick_ms = 50 end
    if out.range_m < 0 then out.range_m = 0 end
    if out.range_m > 50 then out.range_m = 50 end
    if out.crowd_range_m < 0 then out.crowd_range_m = -1 end
    if out.crowd_range_m > 50 then out.crowd_range_m = 50 end
    return out
end

-- The range after current in the steps list ("7.5 10 12.5 15 0"); the first step when current isn't in it.
function M.next_range(steps, current)
    local list = {}
    for word in tostring(steps or ""):gmatch("%S+") do
        local n = tonumber(word)
        if n and n == n and n >= 0 and n <= 50 then list[#list + 1] = n end
    end
    if #list == 0 then list = {7.5, 10, 12.5, 15, 0} end
    for i, v in ipairs(list) do
        if math.abs(v - (current or -1)) < 1e-6 then return list[i % #list + 1] end
    end
    return list[1]
end

local function number_text(n)
    if n == math.floor(n) then return string.format("%d", n) end
    return (string.format("%.2f", n):gsub("0+$", ""):gsub("%.$", ""))
end

-- settings.txt with its range_m line set to value (added at the end if missing); the rest kept as it is.
function M.set_range_in_text(text, value)
    text = text or ""
    local line = "range_m = " .. number_text(value)
    local out, n = text:gsub("([\r\n])range_m[ \t]*=[^\r\n]*", "%1" .. line, 1)
    if n == 0 then
        out, n = text:gsub("^range_m[ \t]*=[^\r\n]*", line, 1)
    end
    if n == 0 then
        out = text .. ((text == "" or text:sub(-1) == "\n") and "" or "\n") .. line .. "\n"
    end
    return out
end

-- The line shown in the game's message log after the key.
function M.range_notice(value)
    if value <= 0 then return "Passer-by voices: the game's range" end
    return "Passer-by voices: heard up to " .. number_text(value) .. " m"
end

-- The passer-by asset's inner radius and falloff (cm) for these settings; -1 keeps the game's value.
function M.asset_range(s)
    local inner, falloff = -1, -1
    if s.range_m > 0 then
        inner = math.floor(s.range_m * 20 + 0.5)
        falloff = math.floor(s.range_m * 80 + 0.5)
    end
    if s.asset_inner_cm >= 0 then inner = s.asset_inner_cm end
    if s.asset_falloff_cm >= 0 then falloff = s.asset_falloff_cm end
    return inner, falloff
end

-- The crowd reaction asset's inner radius and falloff (cm): -1, -1 keeps the game's; silent is 1, 1.
function M.crowd_range(s)
    local r = s.crowd_range_m
    if r == 0 then return -1, -1 end
    if r < 0 then return 1, 1 end
    return math.floor(r * 20 + 0.5), math.floor(r * 80 + 0.5)
end

-- What kind of voice is playing, for the log. The game puts its passer-by attenuation on the audio component of every
-- free-talk line, whatever the line's own file asks for (docs/HOW-IT-WORKS.md), so that name decides first.
function M.classify(path, attenuation)
    if attenuation and attenuation:find("^Voice_Talk_Mob") then return "mob" end
    if type(path) ~= "string" or not path:find("/Sound/Voice/", 1, true) then return "other" end
    if path:find("/Character/Mob/", 1, true) then return "crowd" end
    if path:find("/Cut/", 1, true) then return "cut" end
    return "voice"
end

-- How loud a line without the game's own fade should be at this distance (cm), as its passer-by asset would make it: full
-- to inner, a straight fade, silent at inner + falloff. Never quite 0: the game ends a line that is turned down to 0.
M.QUIET = 0.001
function M.gain(distance, inner, falloff)
    if inner < 0 or falloff < 0 then return 1 end   -- the game's range is wanted: leave the line as the game has it
    if distance <= inner then return 1 end
    if falloff <= 0 then return M.QUIET end
    return math.max(M.QUIET, 1 - (distance - inner) / falloff)
end

function M.distance(a, b)
    if not a or not b then return math.huge end
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

return M
