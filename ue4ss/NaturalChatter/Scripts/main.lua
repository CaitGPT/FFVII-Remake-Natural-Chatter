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
local unfaded = require("lines")

local function read_file(path)
    local file, _, code = io.open(path, "rb")
    if not file then return nil, code end
    local text = file:read("*a")
    file:close()
    return text
end
local function write_file(path, text)
    local file = io.open(path, "wb")
    if not file then return false end
    local ok = file:write(text)
    return file:close() and ok ~= nil
end

-- NaturalChatter.ini isn't in the download, so an update can't replace the player's. The mod writes it at the first start,
-- with every value of the settings.txt that 1.0.2 and earlier used; that file is only read, and only then.
local INI = MOD_DIR .. "NaturalChatter.ini"
local ini_text, why = read_file(INI)
local note = nil
if (not ini_text and why == 2) or (ini_text and not ini_text:find("%S")) then   -- 2: no such file. One that can't be read stays.
    local old = read_file(MOD_DIR .. "settings.txt")
    ini_text = logic.first_ini(require("default_ini"), old)
    note = (write_file(INI, ini_text) and "wrote" or "could not write") .. " NaturalChatter.ini" .. (old and ", values from settings.txt" or "")
elseif not ini_text then
    note = "NaturalChatter.ini can't be read: the default settings are used"
end
if note then print("[NaturalChatter] " .. note .. "\n") end

local settings = logic.parse_settings(ini_text)
local log_file = nil
local function log(line)
    if not settings.log and not settings.probe and not settings.cost then return end
    log_file = log_file or io.open(MOD_DIR .. "natural-chatter-log.txt", "a")
    if log_file then
        log_file:write(os.date("!%Y-%m-%dT%H:%M:%SZ "), string.format("%.2f ", os.clock()), line, "\n")
        log_file:flush()
    end
end

print(string.format("[NaturalChatter] loaded from %s; enabled=%s hear_from=%s range_m=%s crowd_range_m=%s\n",
    MOD_DIR, tostring(settings.enabled), settings.hear_from, tostring(settings.range_m),
    tostring(settings.crowd_range_m)))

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
-- StaticFindObject walks every object here (UE4SS 4.0.0 can't read Remake's object tables): 4 to 7 ms, 40 when there is
-- nothing to find. The game's API objects are class defaults, which stay for as long as the game runs: found once, kept.
local apis, api_tries = {}, {}
local function api(name)
    if not apis[name] and (api_tries[name] or 0) < 3 then
        api_tries[name] = (api_tries[name] or 0) + 1
        local object = safe(StaticFindObject, "/Script/" .. (name:find(".", 1, true) and name or "EndGame.Default__" .. name))
        if valid(object) then apis[name] = object end
    end
    return apis[name]
end
local function address_of(object) return safe(function() return object:GetAddress() end) end

-- Runtime state. mode (probe key only): "settings", "vanilla" (the game's distances) or "mute".
local state = {
    controller = nil, mode = "settings", assets_next = 0, listener = settings.hear_from == "character",
    voices = {}, flattened = {},
}
local function mode() return settings.enabled and state.mode or "vanilla" end

-- The game's own attenuation assets, all in its resident sound level. The first two are what it plays every passer-by
-- (free talk) line with: SLU5B in Sector 5 and Wall Market, the other everywhere else.
local ROOT = "/Game/GameContents/Sound/Config/Attenuation/"
local ASSETS = {
    {name = "Voice_Talk_Mob_Attenuation", folder = "Resident/", range = logic.asset_range},
    {name = "Voice_Talk_Mob_SLU5B_Attenuation", folder = "Resident/", range = logic.asset_range},
    {name = "Voice_Mob_Look_Attenuation", folder = "Character/", range = logic.crowd_range},
}

-- Whether the passers-by and the crowd should have no left and right: with listener_facing = centre (a turned listener
-- alone can't centre someone at your side).
local function flat()
    if mode() == "vanilla" then return false end
    if state.flat ~= nil then return state.flat end   -- probe key only
    return settings.hear_from == "character" and settings.listener_facing == "centre"
end

-- Write one asset's distances. It is looked up by path each time and not kept: a freed object can close the game.
local function apply_asset(a)
    -- whole-game-search ok: only after a load (one asset a tick) and on a key press.
    local object = safe(StaticFindObject, ROOT .. a.folder .. a.name .. "." .. a.name)
    if not valid(object) then log(a.name .. " not loaded") return false end
    local att = safe(function() return object.Attenuation end)
    if att and not a.vanilla then
        local inner = safe(function() return att.AttenuationShapeExtents.X end)
        local falloff = safe(function() return att.FalloffDistance end)
        if type(inner) == "number" and type(falloff) == "number" then
            a.vanilla = {inner, falloff}
            a.panned = safe(function() return att.bSpatialize end)
            log(string.format("%s: the game's inner %s falloff %s", a.name, inner, falloff))
        end
    end
    if not att or not a.vanilla then log(a.name .. ": distances not readable, left alone") return true end
    local inner, falloff = -1, -1
    if mode() == "settings" then inner, falloff = a.range(settings)
    elseif mode() == "mute" then inner, falloff = 1, 1 end
    if inner < 0 then inner = a.vanilla[1] end
    if falloff < 0 then falloff = a.vanilla[2] end
    local panned = a.panned
    if panned ~= nil and flat() then panned = false end
    a.inner, a.falloff = inner, falloff
    local address, key = address_of(object), inner .. "/" .. falloff .. "/" .. tostring(panned)
    if a.address == address and a.key == key then return true end
    local ok = pcall(function()
        att.AttenuationShapeExtents.X = inner
        att.FalloffDistance = falloff
        if panned ~= nil then att.bSpatialize = panned end
    end)
    a.address, a.key = address, key
    log(string.format("%s set: %s inner %s falloff %s, reads back %s %s, left/right %s%s", a.name, mode(), inner, falloff,
        tostring(safe(function() return object.Attenuation.AttenuationShapeExtents.X end)),
        tostring(safe(function() return object.Attenuation.FalloffDistance end)),
        tostring(safe(function() return object.Attenuation.bSpatialize end)), ok and "" or " (write failed)"))
    return true
end

-- After a load the game may have a new copy of an asset: all three are checked again, one a second. One that isn't
-- there yet is tried twice more, 5 s apart.
local function check_assets(t)
    if t < state.assets_next then return end
    for _, a in ipairs(ASSETS) do
        if (a.tries or 0) > 0 and t >= (a.next or 0) then
            state.assets_next = t + 0.9
            a.tries, a.next = apply_asset(a) and 0 or a.tries - 1, t + 5
            return
        end
    end
end
local function assets_after_load()
    for _, a in ipairs(ASSETS) do a.tries, a.next = 3, 0 end
    state.assets_next = 0
end
local function apply_all_assets()
    for _, a in ipairs(ASSETS) do apply_asset(a) end
    if flat() then return end
    for path in pairs(state.flattened) do   -- the areas' own assets that fade_lines made flat: as the game had them
        -- whole-game-search ok: only after a change of the settings.
        local object = safe(StaticFindObject, path)
        if valid(object) then safe(function() object.Attenuation.bSpatialize = true end) end
        state.flattened[path] = nil
        log("left and right again for " .. path)
    end
end

-- Take over what has changed in NaturalChatter.ini: by the player in reLink's page, or by hand.
local function read_settings()
    local text = read_file(INI)
    if not text or text == ini_text then return end
    ini_text = text
    local fresh, changed = logic.parse_settings(text), nil
    for _, k in ipairs(logic.LIVE) do
        if settings[k] ~= fresh[k] then
            changed = (changed and changed .. ", " or "") .. k .. " " .. tostring(fresh[k])
            if k == "hear_from" then state.listener = fresh[k] == "character" end
            settings[k] = fresh[k]
        end
    end
    if not changed then return end
    log("settings changed: " .. changed)
    apply_all_assets()
end

-- Opening a file can take tens of milliseconds, so never while the player is just playing: once a second with the game's
-- menu open (reLink's page is in it), once when it closes, and after a load (Options at the title screen).
local function look_at_settings(t)
    if t < (state.look_next or 0) then return end
    state.look_next = t + 0.9
    local menu = api("EndMenuAPI")
    local open = menu and safe(function() return menu:IsPauseMenuClosed() end) == false
    if open or state.look then read_settings() end
    state.look = open
end

local follow_voices = settings.probe or settings.log

-- The controller from the game's own ClientRestart (title screen and every load).
gate.start(log)
pcall(RegisterHook, "/Script/Engine.PlayerController:ClientRestart", function() end, function(self)
    local controller = safe(function() return self:get() end)
    if valid(controller) then state.controller = controller end
    state.look, state.look_next = true, 0
    assets_after_load()
    -- Also on every change of character in a fight. Objects from before may be freed: full check first. The override itself
    -- stays where it was, so it is remembered: a scene that starts now must still hand the listener back to the camera.
    state.fast, state.listener_on = nil, state.listener_on and "before"
end)

-- The character you control. Not the controller's Pawn: Remake can have a second Cloud there (seen at the title screen).
local function current_pawn()
    if not valid(state.controller) then return nil end
    local party = api("EndPartyAPI")
    if not party then return nil end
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

-- Scenes and conversations are filmed with the field's own camera actor, so the camera alone doesn't tell them apart.
-- The game's own check does: false while a scene has the controls (seen in the Sector 7 slums). true is for a battle.
local function player_has_control()
    local field = api("EndFieldAPI")
    if not field then return true end
    for _, in_battle in ipairs({false, true}) do
        if safe(function() return field:IsEnableFieldControler(in_battle) end) ~= false then return true end
    end
    return false
end

-- In the field the camera views a plain "CameraActor" or the character. Anything else is not the field.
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

local function location(object, name) return vec(safe(function() return object[name](object) end)) end

-- The weapon upgrade menu is filmed at a stage of its own, far from the character, and its sounds play there: heard from
-- the character they are out of range. So the listener follows a camera that is this far away (cm), until it is well
-- within that distance again: a fight's camera has been 21 m away, and mustn't switch it back and forth.
local FAR_CAMERA, NEAR_CAMERA = 3000, 2500

local function apply_listener(pawn)
    local manager, seen = camera_views(pawn)
    if state.view ~= seen then state.view = seen log("camera views " .. tostring(seen)) end
    if not state.listener or not settings.enabled then return clear_listener("off") end
    if not manager then return clear_listener("view target " .. tostring(seen)) end
    if not player_has_control() then return clear_listener("a scene has the controls") end
    local far = logic.distance(location(manager, "GetCameraLocation"), location(pawn, "K2_GetActorLocation"))
    state.far = far < math.huge and far > (state.far and NEAR_CAMERA or FAR_CAMERA)
    if state.far then return clear_listener(string.format("the camera is %.0f m away", far / 100)) end
    local root = safe(function() return pawn.RootComponent end)
    if not valid(root) then return clear_listener("no root") end
    state.fast = {manager = manager, root = root, pawn = pawn, address = address_of(root)}
    steer(state.fast)
end

-- Some background lines are started without the game's passer-by fade (Scripts/lines.lua) and carry for up to 2 km. Such a
-- line plays on a component on its speaker, so the people around the character are looked at, twice a second and more
-- often while one of these lines plays, and the line's volume follows the distance. Nothing found here is kept: a
-- finished line's component is freed.
-- With listener_facing = centre the same goes for every passer-by and the crowd: a sound without left and right gets no
-- fade from the game, only silence beyond its range [game, 2026-12-28]. A line that was already playing when centre was
-- chosen has the game's fade and is left alone (state.others). Each line starts at full volume until it is found, and a
-- grunt lasts a third of a second. So with centre everyone within the longest range is looked at
-- every tenth of a second, and once a second everyone up to 30 m.
local AROUND = 3000
local function centre_reach()   -- the longest range, with 2 m to spare
    local longest = 0
    for _, a in ipairs(ASSETS) do longest = math.max(longest, (a.inner or 0) + (a.falloff or 0)) end
    return math.min(AROUND, longest + 200)
end
local function asset_of(voice, sound)
    local own = safe(function() return voice.AttenuationSettings end)
    if not valid(own) then own = safe(function() return sound.AttenuationSettings end) end   -- the crowd's is on the sound
    local name = short_name(own)
    for _, a in ipairs(ASSETS) do if a.name == name then return a end end
end
local function address_of_voices()
    local class = api("SQEXSEAD.SQEXSEADAudioComponent")
    return class and safe(function() return class:GetAddress() end)
end
-- Adds a person's voices to found: a passer-by's line hangs on the body, the crowd's grunts on the mesh, behind its clothes and
-- hair [game, 2026-12-28]. Sounds are attached last: from the end, up to the second thing that isn't one. There are dozens of
-- people and each step costs a few microseconds, hence one pcall for all of a person and classes compared by address.
local function add_voices(entry, class, found)
    pcall(function()
        local person = entry:get()
        local function look(children, first)
            local others = 0
            for i = #children, first, -1 do
                local child = children[i]
                if child:IsValid() and child:GetClass():GetAddress() == class then
                    found[#found + 1] = child
                else
                    others = others + 1
                    if others == 2 then return end
                end
            end
        end
        look(person.CapsuleComponent.AttachChildren, 2)   -- 1: the mesh
        local mesh = person.Mesh
        if mesh:IsValid() then look(mesh.AttachChildren, 1) end
    end)
end
-- What a voice says, or nil for anything else: most sounds on people are their clothes and steps (AS_, FS_, SE_).
local function line_of(voice)
    local sound = safe(function() return voice.Sound end)
    local name = valid(sound) and short_name(sound)
    if name and not name:find("^[AFS][SE]_") then return sound, name end
end
local function fade_lines(t, pawn)
    if t < (state.lines_next or 0) then return end
    local centre = flat()
    local reach = centre and centre_reach()
    state.lines_next = t + (centre and 0.09 or 0.45)
    if not centre then state.others = nil end
    local first = centre and not state.others
    local wide = not centre or first or t >= (state.wide_next or 0)
    if wide then state.wide_next = t + 1 end
    local inner, falloff = -1, -1
    if mode() == "settings" then inner, falloff = logic.asset_range(settings) elseif mode() == "mute" then inner, falloff = 0, 0 end
    if inner < 0 and not state.faded and not centre then return end
    local kismet, character = api("Engine.Default__KismetSystemLibrary"), api("Engine.Character")
    local at = safe(function() return pawn:K2_GetActorLocation() end)
    local here = vec(at)
    if not kismet or not character or not here then return end
    local people = {}
    local ok, err = pcall(function() kismet:SphereOverlapActors(pawn, at, wide and math.max(AROUND, inner + falloff + 300) or reach, {2}, character, {}, people) end)   -- 2: pawns
    if not ok then
        state.lines_next = math.huge
        return log("people around not readable: " .. tostring(err))
    end
    -- Between the wide looks not everyone is seen: what is known about the others stays.
    local faded = centre and not wide and state.faded or nil
    local others = centre and (not wide and state.others or {}) or nil
    local voices, class = {}, address_of_voices()
    for _, entry in ipairs(class and people or {}) do add_voices(entry, class, voices) end
    for _, voice in ipairs(voices) do
        local sound, name = line_of(voice)
        if name then
            name = name:lower()
            local id = name and name .. "@" .. tostring(address_of(voice))
            local before = id and state.faded and state.faded[id]
            local asset = name and (centre or before) and asset_of(voice, sound)
            if asset and safe(function() return voice:IsPlaying() end) ~= true then asset = nil end
            if asset and centre and (first or state.others[id]) then others[id], asset = true, nil end
            if asset or name and unfaded[name] and safe(function() return voice:IsPlaying() end) == true
                and not valid(safe(function() return voice.AttenuationSettings end)) then
                -- Its area's asset, for listener_facing = centre: a sound reads it when it starts, so from the next line on.
                if centre and not asset then
                    safe(function()
                        local own = sound.AttenuationSettings.Attenuation
                        if own.bSpatialize then
                            own.bSpatialize = false
                            local path = full_name(sound.AttenuationSettings):match(" (.+)$")
                            if path then state.flattened[path] = true end
                            log("no left and right for " .. short_name(sound.AttenuationSettings))
                        end
                    end)
                end
                local distance = logic.distance(here, vec(safe(function() return voice:K2_GetComponentLocation() end)))
                local full, fade = inner, falloff
                if asset then full, fade = asset.inner or -1, asset.falloff or -1 end
                local gain = distance < math.huge and logic.gain(distance, full, fade) or 1
                if math.abs(gain - (before or 1)) > 0.01 then
                    -- At once: over a time shorter than one long frame the level overshoots below 0, which ends the line.
                    safe(function() voice:AdjustVolume(0.0, gain) end)
                    log(string.format("fade %s at %.0f cm: %.2f", name, distance, gain))
                else
                    gain = before or 1
                end
                faded = faded or {}
                faded[id] = gain
            end
        end
    end
    state.faded, state.others = faded, others
    if faded and not centre then state.lines_next = t + 0.1 end
end

-- Logging only: name each voice as it starts and ends, with its distance from the character and the camera.
local function update_voices(t, pawn)
    if t < (state.voices_next or 0) then return end
    state.voices_next = t + 0.5
    local here = location(pawn, "K2_GetActorLocation")
    local manager = safe(function() return state.controller.PlayerCameraManager end)
    local camera = valid(manager) and location(manager, "GetCameraLocation") or nil
    local now = {}
    -- whole-game-search ok: development logging only, twice a second; never in a release.
    for _, object in ipairs(safe(FindAllOf, "SQEXSEADAudioComponent") or {}) do
        local sound = valid(object) and safe(function() return object.Sound end)
        if sound and valid(sound) and safe(function() return object:IsPlaying() end) == true then
            local path = full_name(sound)
            local att = short_name(safe(function() return object.AttenuationSettings end))
            local kind = logic.classify(path, att)
            if kind ~= "other" then
                local name = path:match("([^/%.]+)$") or path
                local key = tostring(address_of(object)) .. name
                now[key] = state.voices[key]
                if not now[key] then
                    now[key] = {kind = kind, name = name, started = t}
                    local where = location(object, "K2_GetComponentLocation")
                    log(string.format("voice start %s %s pawn %.0f cm camera %.0f cm mode %s att %s/%s", kind, name,
                        logic.distance(where, here), logic.distance(where, camera), state.mode, att,
                        short_name(safe(function() return sound.AttenuationSettings end))))
                end
            end
        end
    end
    for key, v in pairs(state.voices) do
        if not now[key] then log(string.format("voice end %s %s %.1f s", v.kind, v.name, t - v.started)) end
    end
    state.voices = now
end

local function tick()
    local t = os.clock()
    local f = state.fast
    if t < (state.tick_next or 0) then   -- in between: only with centre, see due()
        if f and valid(f.root) and valid(f.manager) then fade_lines(t, f.pawn) end
        return
    end
    state.tick_next = t + settings.tick_ms / 1000 - 0.02
    if f and t < (state.next_full or 0) then
        if valid(f.root) and valid(f.manager) then
            steer(f)
            fade_lines(t, f.pawn)
            if follow_voices then update_voices(t, f.pawn) end
            return
        end
        state.fast = nil
    end
    state.next_full = t + 1.0
    look_at_settings(t)
    if settings.enabled then check_assets(t) end
    local pawn = current_pawn()
    if not pawn then return clear_listener("no party pawn") end
    apply_listener(pawn)   -- fade_lines has the ticks in between, so the two never add up in one frame
    if not state.listener or not settings.enabled then fade_lines(t, pawn) end   -- there are no ticks in between then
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
        apply_all_assets()
        log("mode " .. state.mode)
    end)
    -- Ctrl+Shift+L: the listener on the character or the camera.
    key("L", function()
        state.listener = not state.listener
        state.next_full = 0
        log("listener on the character wanted: " .. tostring(state.listener))
    end)
    -- Ctrl+Shift+J: left and right follow the character -> centre by turning the listener -> centre, and the assets flat too.
    key("J", function()
        local was = state.flat and 3 or state.facing == "centre" and 2 or 1
        state.facing, state.flat = was == 3 and "cloud" or "centre", was == 2
        state.next_full = 0
        apply_all_assets()
        log("facing " .. state.facing .. ", assets flat: " .. tostring(state.flat))
    end)
    -- Ctrl+Shift+M: where everything is, for matching a meter reading.
    key("M", function()
        local pawn = current_pawn()
        local h = pawn and location(pawn, "K2_GetActorLocation")
        log(string.format("mark mode %s pawn %s view %s", state.mode,
            h and string.format("%.0f,%.0f,%.0f", h.x, h.y, h.z) or "?", tostring(state.view)))
    end)
end

local cost = {n = 0, ms = 0, max = 0, since = os.clock()}
local function timed_tick()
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
    if not ok then log("tick error " .. tostring(err)) end
end

-- A tick every tick_ms is often enough for a line to fade while you walk; most only turn the listener or do nothing.
-- With centre a new line has to be found quickly (see fade_lines), so the loop runs faster than that and due() lets the
-- rest go by without a call to the game.
local every_ms = math.min(25, settings.tick_ms)
local function due()
    local t = os.clock()
    return t >= (state.tick_next or 0) or state.fast ~= nil and flat() and t >= (state.lines_next or 0)
end
if LoopInGameThreadWithDelay then
    -- UE4SS 4: the loop runs on the game thread only. Lua on UE4SS's own loop thread at the same time as Lua on the game
    -- thread can corrupt the mod's memory and close the game.
    LoopInGameThreadWithDelay(every_ms, function()
        if state.controller and due() then timed_tick() end
        return false
    end)
else
    local busy = false
    LoopAsync(every_ms, function()
        if busy and os.clock() - busy > 5 then busy = false end   -- a load can drop the queue: don't wait on it for ever
        if not busy and gate.is_ready() and due() then
            busy = os.clock()   -- before queuing: the game thread can run the tick before gate.run returns
            if not gate.run(function() timed_tick() busy = false end) then busy = false end
        end
        return false
    end)
end

-- Ctrl+Shift+V (range_key): the next range, saved to NaturalChatter.ini, applied at once and shown in the message log.
local function show_notice(text)
    local menu = api("EndMenuAPI")
    if not menu then return log("no menu API for: " .. text) end
    local ok, err = pcall(function() menu:AddMessageLog_AnyThread(0, text, 0) end)   -- icon, text, effect: two arguments fewer than Rebirth
    log("notice " .. text .. (ok and "" or " (call failed " .. tostring(err) .. ")"))
end
local function next_range()
    read_settings()   -- the page may just have changed it
    if not settings.enabled then return end
    local value = logic.next_range(settings.range_steps, settings.range_m)
    settings.range_m = value
    local text = logic.set_range_in_text(ini_text or "", value)
    if ini_text and write_file(INI, text) then ini_text = text else log("NaturalChatter.ini not written") end
    log("range key: range_m " .. tostring(value))
    pcall(apply_all_assets)
    pcall(show_notice, logic.range_notice(value))
end
if settings.range_key ~= "" and settings.range_key:lower() ~= "none" and Key[settings.range_key] then
    -- The key's callback isn't on the game thread. All of it runs there: reLink writes the same file there too.
    local ok, err = pcall(RegisterKeyBind, Key[settings.range_key], {ModifierKey.CONTROL, ModifierKey.SHIFT}, function()
        gate.run(function() local done, e = pcall(next_range) if not done then log("range key error " .. tostring(e)) end end)
    end)
    if not ok then log("range key not registered: " .. tostring(err)) end
end
