-- Natural Chatter for FINAL FANTASY VII REMAKE INTERGRADE: passers-by talk at a natural level and distance.
-- A port of our Rebirth mod (same name). What differs between the games is in docs/HOW-IT-WORKS.md.
--
-- - Passer-by voices and the crowd's grunts carry less far: the game's own three attenuation assets get new distances.
-- - The listener stands on the character you control, so turning the camera doesn't change how loud a passer-by is.
-- - The longer wait before a line repeats is in the data pak, not here.
local MOD_DIR = package.path:match("([^;]*[\\/]NaturalChatter[\\/])[Ss]cripts[\\/]%?%.lua")
    or (debug.getinfo(1, "S").source:match("^@(.*[\\/])[Ss]cripts[\\/]")) or ""
package.path = MOD_DIR .. "Scripts/?.lua;" .. package.path

local gate = require("game_thread_gate")
local logic = require("logic")

local function read_file(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
end

local settings = logic.parse_settings(read_file(MOD_DIR .. "settings.txt"))
local log_file = nil
local function log(line)
    if not settings.log and not settings.probe and not settings.cost then return end
    log_file = log_file or io.open(MOD_DIR .. "natural-chatter-log.txt", "a")
    if log_file then
        log_file:write(os.date("!%Y-%m-%dT%H:%M:%SZ "), string.format("%.2f ", os.clock()), line, "\n")
        log_file:flush()
    end
end

print(string.format("[NaturalChatter] loaded from %s; enabled=%s listener_on_player=%s range_m=%s crowd_range_m=%s\n",
    MOD_DIR, tostring(settings.enabled), tostring(settings.listener_on_player), tostring(settings.range_m),
    tostring(settings.crowd_range_m)))
if not settings.enabled then return end

local function safe(f, ...)
    local ok, value = pcall(f, ...)
    if ok then return value end
    return nil
end
local function valid(object)
    return object ~= nil and safe(function() return object:IsValid() end) == true
end
local function vec(v)
    if v == nil then return nil end
    local x, y, z = safe(function() return v.X end), safe(function() return v.Y end), safe(function() return v.Z end)
    if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then return nil end
    return {x = x, y = y, z = z}
end
-- Names only of objects that are there: GetFName on an empty object closes the game, and pcall cannot catch it.
local function full_name(object)
    if not valid(object) then return "?" end
    return safe(function() return object:GetFullName() end) or "?"
end
local function short_name(object)
    if not valid(object) then return "-" end
    return safe(function() return object:GetFName():ToString() end) or "?"
end
local function class_name(object)
    if not valid(object) then return "-" end
    return safe(function() return object:GetClass():GetFName():ToString() end) or "?"
end
local function address_of(object) return safe(function() return object:GetAddress() end) end

-- Runtime state. mode (probe key only): "settings", "vanilla" (the game's distances) or "mute".
local state = {
    controller = nil, mode = "settings", assets_next = 0, listener = settings.listener_on_player,
    comps = {}, comp_count = 0, playing = 0,
}

-- The game's own attenuation assets, all in its resident sound level. The first two are what it plays every passer-by
-- (free talk) line with: SLU5B in Sector 5 and Wall Market, the other everywhere else.
local ROOT = "/Game/GameContents/Sound/Config/Attenuation/"
local ASSETS = {
    {name = "Voice_Talk_Mob_Attenuation", folder = "Resident/", range = logic.asset_range},
    {name = "Voice_Talk_Mob_SLU5B_Attenuation", folder = "Resident/", range = logic.asset_range},
    {name = "Voice_Mob_Look_Attenuation", folder = "Character/", range = logic.crowd_range},
}

-- No object is kept between checks (IsValid on a freed object can close the game): every 5 s each is looked up by path
-- and written when it is a new copy or the wanted distances changed.
local function apply_assets(t)
    if t < state.assets_next then return end
    state.assets_next = t + 5
    for _, a in ipairs(ASSETS) do
        -- whole-game-search ok: one StaticFindObject by path (a hash lookup) per asset, at most once per 5 s.
        local object = safe(StaticFindObject, ROOT .. a.folder .. a.name .. "." .. a.name)
        local address = object and address_of(object)
        if not address or address == 0 then
            if a.address ~= false then log(a.name .. " not loaded") end
            a.address = false
        else
            local att = safe(function() return object.Attenuation end)
            if att and not a.vanilla then
                local inner = safe(function() return att.AttenuationShapeExtents.X end)
                local falloff = safe(function() return att.FalloffDistance end)
                if type(inner) == "number" and type(falloff) == "number" then
                    a.vanilla = {inner, falloff}
                    log(string.format("%s: the game's inner %s falloff %s", a.name, inner, falloff))
                elseif not a.unread then
                    a.unread = true
                    log(a.name .. ": distances not readable, left alone")
                end
            end
            if att and a.vanilla then
                local inner, falloff = -1, -1
                if state.mode == "settings" then inner, falloff = a.range(settings)
                elseif state.mode == "mute" then inner, falloff = 1, 1 end
                if inner < 0 then inner = a.vanilla[1] end
                if falloff < 0 then falloff = a.vanilla[2] end
                local key = inner .. "/" .. falloff
                if a.address ~= address or a.key ~= key then
                    local ok = pcall(function()
                        att.AttenuationShapeExtents.X = inner
                        att.FalloffDistance = falloff
                    end)
                    a.address, a.key = address, key
                    log(string.format("%s set: %s inner %s falloff %s, reads back %s %s%s", a.name, state.mode, inner, falloff,
                        tostring(safe(function() return object.Attenuation.AttenuationShapeExtents.X end)),
                        tostring(safe(function() return object.Attenuation.FalloffDistance end)),
                        ok and "" or " (write failed)"))
                end
            end
        end
    end
end

-- Audio components as the game creates them, for the log only: kept by address, looked at on the next tick.
local MAX_COMPS = 1024
local follow_voices = settings.probe or settings.log
local function note_component(object)
    local address = address_of(object)
    if not address or state.comps[address] then return end
    if state.comp_count >= MAX_COMPS then
        if not state.full_said then state.full_said = true log("voice log full: no room for more components") end
        return
    end
    state.comps[address] = {object = object}
    state.comp_count = state.comp_count + 1
end
if follow_voices then
    pcall(NotifyOnNewObject, "/Script/Engine.AudioComponent", note_component)
    pcall(NotifyOnNewObject, "/Script/SQEXSEAD.SQEXSEADAudioComponent", note_component)
end

-- The controller from the game's own ClientRestart (title screen and every load).
gate.start(log)
pcall(RegisterHook, "/Script/Engine.PlayerController:ClientRestart", function() end, function(self)
    local controller = safe(function() return self:get() end)
    if valid(controller) then state.controller = controller end
    -- the ranges can be changed while the game runs: read them again at every load (a small file, once per load)
    local fresh = logic.parse_settings(read_file(MOD_DIR .. "settings.txt"))
    for _, k in ipairs({"range_m", "asset_inner_cm", "asset_falloff_cm", "crowd_range_m"}) do settings[k] = fresh[k] end
    state.assets_next = 0
    state.fast, state.listener_on = nil, nil   -- objects from before the load may be freed: full check first
    if follow_voices then state.scan_at = os.clock() + 8 end
end)

-- The character you control. Not the controller's Pawn: Remake can have a second Cloud there (seen at the title screen).
local PARTY = "/Script/EndGame.Default__EndPartyAPI"
local function current_pawn()
    if not valid(state.controller) then return nil end
    local party = safe(StaticFindObject, PARTY)
    if not valid(party) then return nil end
    local pawn = safe(function() return party:GetPartyLeader() end)
    if not valid(pawn) then return nil end
    local class = class_name(pawn)
    if state.pawn_class ~= class then
        state.pawn_class = class
        log(string.format("leader %s, the controller's pawn %s", class,
            address_of(pawn) == address_of(safe(function() return state.controller.Pawn end)) and "is the same" or "is another"))
    end
    if class:match("^PC%d%d%d%d") then return pawn end
    return nil
end

local function clear_listener(why)
    if state.listener_on and valid(state.controller) then
        safe(function() state.controller:ClearAudioListenerOverride() end)
        log("listener back on the camera (" .. why .. ")")
    end
    state.listener_on, state.listener_yaw, state.fast = nil, nil, nil
end

-- In the field the camera views a plain "CameraActor" or the character; a scene's camera is another class.
local function camera_views(pawn)
    local manager = safe(function() return state.controller.PlayerCameraManager end)
    if not valid(manager) then return nil, "no camera manager" end
    local target = safe(function() return manager.ViewTarget.Target end)
    if not valid(target) then return nil, "no view target" end
    if address_of(target) == address_of(pawn) then return manager, "pawn" end
    local class = class_name(target)
    if class == "CameraActor" then return manager, class end
    return nil, class
end

-- Turn the listener to its facing. The override's rotation is added to the component's own.
local function steer(f)
    local facing = state.facing or settings.listener_facing
    local yaw, roll = 0.0, 0.0
    if facing == "centre" then
        roll = 90.0   -- the listener's right-hand side points up: nothing around the character pans
    elseif facing == "camera" then
        local cam = safe(function() return f.manager:GetCameraRotation() end)
        local own = safe(function() return f.root:K2_GetComponentRotation() end)
        local cam_yaw, own_yaw = cam and safe(function() return cam.Yaw end), own and safe(function() return own.Yaw end)
        if type(cam_yaw) ~= "number" or type(own_yaw) ~= "number" then return end
        yaw = (cam_yaw - own_yaw + 540) % 360 - 180
    end
    if state.listener_on == f.address and state.listener_yaw and state.listener_roll == roll
        and math.abs((yaw - state.listener_yaw + 540) % 360 - 180) < settings.turn_step_deg then return end
    local ok = pcall(function()
        state.controller:SetAudioListenerOverride(f.root, {X = 0.0, Y = 0.0, Z = 0.0}, {Pitch = 0.0, Yaw = yaw, Roll = roll})
    end)
    if state.listener_on ~= f.address then log("listener on the character" .. (ok and "" or " (call failed)")) end
    state.listener_on, state.listener_yaw, state.listener_roll = f.address, yaw, roll
end

local function apply_listener(pawn)
    local manager, seen = camera_views(pawn)
    if state.view ~= seen then state.view = seen log("camera views " .. tostring(seen)) end
    if not state.listener then return clear_listener("off") end
    if not manager then return clear_listener("view target " .. tostring(seen)) end
    local root = safe(function() return pawn.RootComponent end)
    if not valid(root) then return clear_listener("no root") end
    state.fast = {manager = manager, root = root, pawn = pawn, address = address_of(root)}
    steer(state.fast)
end

local function location(object, name) return vec(safe(function() return object[name](object) end)) end

-- Logging only: name each voice as it starts and ends, with its distance from the character and the camera.
local last_full = -1
local function update_voices(t, pawn)
    local here = location(pawn, "K2_GetActorLocation")
    local manager = safe(function() return state.controller.PlayerCameraManager end)
    local camera = valid(manager) and location(manager, "GetCameraLocation") or nil
    local full = t - last_full >= 0.5
    if full then last_full = t end
    local playing = 0
    for address, entry in pairs(state.comps) do
        local object = entry.object
        if entry.on or (full and (entry.next_look or 0) <= t) then
            if not valid(object) then
                if entry.on then log(string.format("voice gone %s %s %.1f s", entry.kind, entry.name, t - entry.started)) end
                state.comps[address] = nil
                state.comp_count = state.comp_count - 1
            else
                local sound = safe(function() return object.Sound end)
                local kind, path, att = "other", "?", "-"
                if valid(sound) then
                    path = full_name(sound)
                    att = short_name(safe(function() return object.AttenuationSettings end))
                    kind = logic.classify(path, att)
                end
                if kind == "other" then
                    entry.on, entry.next_look = nil, t + 3
                else
                    local name = path:match("([^/%.]+)$") or path
                    local on = safe(function() return object:IsPlaying() end) == true
                    if on and (not entry.on or entry.name ~= name) then
                        entry.on, entry.name, entry.kind, entry.started = true, name, kind, t
                        local where = location(object, "K2_GetComponentLocation")
                        log(string.format("voice start %s %s pawn %.0f cm camera %.0f cm mode %s att %s/%s", kind, name,
                            logic.distance(where, here), logic.distance(where, camera), state.mode, att,
                            short_name(safe(function() return sound.AttenuationSettings end))))
                    elseif not on and entry.on then
                        log(string.format("voice end %s %s %.1f s", entry.kind, entry.name, t - entry.started))
                        entry.on = nil
                    end
                    if on then playing = playing + 1 end
                end
            end
        end
    end
    state.playing = playing
end

local function tick()
    local t = os.clock()
    local f = state.fast
    if f and t < (state.next_full or 0) then
        if valid(f.root) and valid(f.manager) then
            steer(f)
            if follow_voices then update_voices(t, f.pawn) end
            return
        end
        state.fast = nil
    end
    state.next_full = t + 1.0
    apply_assets(t)
    local pawn = current_pawn()
    if not pawn then return clear_listener("no party pawn") end
    if state.scan_at and t >= state.scan_at then
        state.scan_at = nil
        -- whole-game-search ok: development logging only, once 8 s after a load; never in a release.
        local found, before = safe(FindAllOf, "AudioComponent") or {}, state.comp_count
        for _, o in ipairs(found) do note_component(o) end
        log(string.format("scan: %d audio components, %d new", #found, state.comp_count - before))
    end
    apply_listener(pawn)
    if follow_voices then update_voices(t, pawn) end
end

if settings.probe then
    local function key(name, fn)
        pcall(RegisterKeyBind, Key[name], {ModifierKey.CONTROL, ModifierKey.SHIFT}, function()
            gate.run(function() local ok, err = pcall(fn) if not ok then log("key " .. name .. " error " .. tostring(err)) end end)
        end)
    end
    -- Ctrl+Shift+K: the distances from settings -> the game's -> silent -> settings.
    key("K", function()
        state.mode = ({settings = "vanilla", vanilla = "mute", mute = "settings"})[state.mode]
        state.assets_next = 0
        apply_assets(os.clock())
        log("mode " .. state.mode)
    end)
    -- Ctrl+Shift+L: the listener on the character or the camera.
    key("L", function()
        state.listener = not state.listener
        state.next_full = 0
        log("listener on the character wanted: " .. tostring(state.listener))
    end)
    -- Ctrl+Shift+M: where everything is, for matching a meter reading.
    key("M", function()
        local pawn = current_pawn()
        local h = pawn and location(pawn, "K2_GetActorLocation")
        log(string.format("mark mode %s pawn %s view %s comps %d playing %d", state.mode,
            h and string.format("%.0f,%.0f,%.0f", h.x, h.y, h.z) or "?", tostring(state.view), state.comp_count, state.playing))
    end)
end

local busy, idle = false, 0
local cost = {n = 0, ms = 0, max = 0, since = os.clock()}
LoopAsync(settings.tick_ms, function()
    idle = idle + 1
    -- every tick only while something follows the camera or voices are logged; otherwise once a second is enough
    local quick = follow_voices or (state.listener and (state.facing or settings.listener_facing) == "camera")
    local every = quick and 1 or math.max(1, math.floor(1000 / settings.tick_ms))
    if busy and os.clock() - busy > 5 then busy = false end   -- a load can drop the queue: don't wait on it for ever
    if not busy and idle >= every and gate.is_ready() then
        idle = 0
        busy = os.clock()   -- before queuing: the game thread can run the tick before gate.run returns
        local queued = gate.run(function()
            local t0 = settings.cost and os.clock()
            local ok, err = pcall(tick)
            if t0 then
                local ms = (os.clock() - t0) * 1000
                cost.n, cost.ms, cost.max = cost.n + 1, cost.ms + ms, math.max(cost.max, ms)
                local span = os.clock() - cost.since
                if span >= 30 then
                    log(string.format("cost: %d ticks in %.0f s, %.2f ms/s, longest %.1f ms", cost.n, span, cost.ms / span, cost.max))
                    cost.n, cost.ms, cost.max, cost.since = 0, 0, 0, os.clock()
                end
            end
            busy = false
            if not ok then log("tick error " .. tostring(err)) end
        end)
        if not queued then busy = false end
    end
    return false
end)

-- Ctrl+Shift+V (range_key): the next range, saved to settings.txt, applied at once and shown in the message log.
local function show_notice(text)
    local api = safe(StaticFindObject, "/Script/EndGame.Default__EndMenuAPI")
    if not valid(api) then return log("no menu API for: " .. text) end
    local ok, err = pcall(function() api:AddMessageLog_AnyThread(0, text, 0)   -- icon, text, effect: two arguments fewer than Rebirth
     end)
    log("notice " .. text .. (ok and "" or " (call failed " .. tostring(err) .. ")"))
end
if settings.range_key ~= "" and Key[settings.range_key] then
    local ok, err = pcall(RegisterKeyBind, Key[settings.range_key], {ModifierKey.CONTROL, ModifierKey.SHIFT}, function()
        local value = logic.next_range(settings.range_steps, settings.range_m)
        settings.range_m = value
        -- the key callback isn't on the game thread: the file is written here, the game is touched below
        local path = MOD_DIR .. "settings.txt"
        local text = read_file(path)
        if text then
            local file = io.open(path, "w")
            if file then file:write(logic.set_range_in_text(text, value)) file:close() end
        end
        log("range key: range_m " .. tostring(value))
        gate.run(function()
            state.assets_next = 0
            pcall(apply_assets, os.clock())
            pcall(show_notice, logic.range_notice(value))
        end)
    end)
    if not ok then log("range key not registered: " .. tostring(err)) end
end
