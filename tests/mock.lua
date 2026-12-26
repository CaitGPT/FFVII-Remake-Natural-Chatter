-- A stand-in for the game and UE4SS, enough to run main.lua. World: a table the tests change.
W = {clock = 100, hooks = {}, binds = {}, calls = {}, notify = {}, addr = 0}
os.clock = function() return W.clock end
local function object(class, fields)
    W.addr = W.addr + 16
    local o = fields or {}
    local a = W.addr
    o.IsValid = function() return not o.gone end
    o.GetAddress = function() return a end
    o.GetClass = function() return {GetFName = function() return {ToString = function() return class end} end} end
    o.GetFName = function() return {ToString = function() return o.name or class end} end
    o.GetFullName = function() return class .. " " .. (o.path or o.name or class) end
    return o
end
W.object = object
local base = "/Game/GameContents/Sound/Config/Attenuation/"
W.objects = {}
function W.asset(path, inner, falloff)
    local name = path:match("([^/]+)$")
    W.objects[base .. path .. "." .. name] = object("SoundAttenuation",
        {name = name, Attenuation = {AttenuationShapeExtents = {X = inner}, FalloffDistance = falloff, bSpatialize = true}})
end
W.asset("Resident/Voice_Talk_Mob_Attenuation", 500, 2000)
W.asset("Resident/Voice_Talk_Mob_SLU5B_Attenuation", 200, 1800)
W.asset("Character/Voice_Mob_Look_Attenuation", 200, 800)
W.asset("Resident/Weapon_Up", 5000, 10000)
function W.distances(path)
    local a = W.objects[base .. path .. "." .. path:match("([^/]+)$")].Attenuation
    return a.AttenuationShapeExtents.X, a.FalloffDistance
end
function W.panned(path) return W.objects[base .. path .. "." .. path:match("([^/]+)$")].Attenuation.bSpatialize end
W.objects["/Script/EndGame.Default__EndMenuAPI"] = object("EndMenuAPI",
    {AddMessageLog_AnyThread = function(_, ...)
        assert(select("#", ...) == 3, "wrong argument count")   -- as the game's own: icon, text, effect
        W.notice = select(2, ...)
    end})
W.objects["/Script/EndGame.Default__EndPartyAPI"] = object("EndPartyAPI", {GetPartyLeader = function() return W.leader end})
StaticFindObject = function(path) return W.objects[path] end
FindAllOf = function() return {} end
NotifyOnNewObject = function(_, f) W.notify[#W.notify + 1] = f end
RegisterHook = function(name, pre, post) W.hooks[name] = W.hooks[name] or {} table.insert(W.hooks[name], {pre, post}) return 1, 2 end
UnregisterHook = function() end
ExecuteInGameThread = function(f) f() end
LoopAsync = function(ms, f) W.loop = f W.loop_kind = "async" end
LoopInGameThreadWithDelay = function(ms, f) W.loop = f W.loop_kind = "game thread" end
W.control = true
W.objects["/Script/EndGame.Default__EndFieldAPI"] = object("EndFieldAPI",
    {IsEnableFieldControler = function(_, in_battle) assert(in_battle ~= nil, "wants an argument") return W.control end})
ExecuteWithDelay = function(ms, f) end
Key = setmetatable({}, {__index = function(_, k) return k end})
ModifierKey = {CONTROL = 1, SHIFT = 2, ALT = 3}
RegisterKeyBind = function(k, _, f) W.binds[k] = f end
print = function() end
function W.load(pawn_class)
    local cam = object("CameraActor")
    W.pawn = object(pawn_class or "PC0000_00_Cloud_Standard_C", {RootComponent = object("CapsuleComponent",
        {K2_GetComponentRotation = function() return {Yaw = 30} end})})
    W.pawn.K2_GetActorLocation = function() return {X = 0, Y = 0, Z = 0} end
    W.view = cam
    W.leader = pawn_class == nil and W.pawn or nil   -- none at the title screen
    W.other = object("PC0000_00_Cloud_Standard_C")    -- the second Cloud
    local manager = object("PlayerCameraManager", {GetCameraRotation = function() return {Yaw = 120} end,
        GetCameraLocation = function() return {X = 300, Y = 0, Z = 0} end})
    manager.ViewTarget = setmetatable({}, {__index = function() return W.view end})
    W.controller = object("PlayerController", {Pawn = W.second and W.other or W.pawn, PlayerCameraManager = manager,
        SetAudioListenerOverride = function(_, root, at, rot) W.listener = {root = root, yaw = rot.Yaw, roll = rot.Roll} end,
        ClearAudioListenerOverride = function() W.listener = nil end})
    W.restart()
end
function W.restart()   -- a load, or another character in the same controller's hands
    for _, h in ipairs(W.hooks["/Script/Engine.PlayerController:ClientRestart"]) do
        local arg = {get = function() return W.controller end}
        h[1](arg)
        if h[2] then h[2](arg) end
    end
end
function W.run(seconds)
    for _ = 1, seconds * 5 do W.clock = W.clock + 0.2 W.loop() end
end
