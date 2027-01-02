-- Plytz's Knox Airspace: what players see and hear of a flight (clients, and single player).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Keeps the latest position of every flight, moves it smoothly between updates, plays its rotor loop
-- and, when the Plytz's Knox Airspace 3D add-on is loaded, draws the aircraft model.
--
-- Sound: Heli Pack's rotor loops are meant for nearby vehicles, so a flight hundreds of tiles away
-- would be silent. The loop plays from a point on the line toward the flight, at most NEAR tiles from
-- the listener, with its volume set by the real distance. Direction stays right; loudness fades out.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Visuals")
local Catalog = require "OpRebirth/Catalog"

local Visuals = {flights = {}, audio = {}, ended = {}, lastMs = nil}
OpRebirth.Visuals = Visuals

Visuals.NEAR = 30
Visuals.HEARING = 700     -- tiles; beyond this a flight is silent
Visuals.STALE_MS = 3000   -- a flight missing from updates this long is removed
Visuals.ENDED_MS = 30000  -- ignore late snapshots for a crashed/removed flight this long

function Visuals.option(name, default)
    local options = PZAPI and PZAPI.ModOptions and PZAPI.ModOptions:getOptions(OpRebirth.MOD_ID)
    local option = options and options:getOption(name)
    if not option then return default end
    local ok, value = pcall(function() return option:getValue() end)
    if not ok or value == nil then return default end
    return value
end

function Visuals.renderer()
    if Visuals.option("models", true) == false then return nil end
    return _G.OpRebirthRenderer
end

local function listener()
    return getSpecificPlayer(0) or getPlayer()
end

--- Script name and skin of the first installed model for this aircraft, or nil.
function Visuals.model(aircraft)
    local renderer = Visuals.renderer()
    if not renderer or not aircraft or not aircraft.models then return nil end
    for _, entry in ipairs(aircraft.models) do
        local ok, has = pcall(renderer.hasAircraft, entry[1])
        if ok and has then return entry[1], entry[2] end
    end
    return nil
end

--- Start a sound on this machine only. Every client plays its own copy of each flight, so nothing here
-- may go over the network: on a multiplayer client emitter:playSound() also sends the sound to the
-- server, which plays it on every other player's machine in range with no handle to stop it by
-- (PlayWorldSoundPacket). For a rotor loop that copy never ends, and they pile up for as long as the
-- server runs. playSoundLoopedImpl is the game's local call (it loops only if the sound itself does).
function Visuals.play(emitter, sound)
    if not emitter or not sound then return nil end
    local handle = emitter:playSoundLoopedImpl(sound)
    if not handle or handle == 0 then return nil end
    return handle
end

local function stopAudio(id)
    local audio = Visuals.audio[id]
    if audio then
        pcall(function() audio.emitter:stopSound(audio.handle) end)
        pcall(function() audio.emitter:stopAll() end)
        Visuals.audio[id] = nil
    end
end

--- Silence every sound Visuals started (leaving a world, losing the server).
function Visuals.silence()
    for id in pairs(Visuals.audio) do stopAudio(id) end
end

function Visuals.remove(id)
    Visuals.flights[id] = nil
    Visuals.ended[id] = OpRebirth.nowMs()
    stopAudio(id)
    local renderer = Visuals.renderer()
    if renderer then pcall(renderer.remove, id) end
end

function Visuals.clear()
    for id in pairs(Visuals.flights) do Visuals.remove(id) end
    Visuals.ended = {}
    Visuals.silence()
    local renderer = Visuals.renderer()
    if renderer then pcall(renderer.clear) end
end

function Visuals.receive(list)
    local now = OpRebirth.nowMs()
    for eid, at in pairs(Visuals.ended) do
        if now - at > Visuals.ENDED_MS then Visuals.ended[eid] = nil end
    end
    for _, snap in ipairs(list) do
        if not Visuals.ended[snap.id] then
        local flight = Visuals.flights[snap.id]
        if not flight then
            flight = {id = snap.id, x = snap.x, y = snap.y, z = snap.z, ex = 0, ey = 0}
            Visuals.flights[snap.id] = flight
        end
        flight.event, flight.aircraft, flight.state = snap.e, snap.a, snap.st
        flight.bx, flight.by, flight.landed, flight.wing, flight.crew = snap.bx, snap.by, snap.ld, snap.w, snap.c
        flight.sputter, flight.damaged, flight.beamLock = snap.sp, snap.dm, snap.bl
        flight.bank, flight.pitch = snap.bk or 0, snap.pt or 0
        flight.sz = snap.z
        flight.dx, flight.dy, flight.speed = snap.dx, snap.dy, snap.s
        -- travel velocity (a helicopter can drift sideways, so not always along the nose)
        flight.vx = snap.vx or (snap.dx or 0) * (snap.s or 0)
        flight.vy = snap.vy or (snap.dy or 0) * (snap.s or 0)
        -- the gap between where we drew it and where it really is gets worked off over a few frames,
        -- so fast jets glide instead of jumping back on every update
        flight.ex, flight.ey = snap.x - flight.x, snap.y - flight.y
        if flight.ex * flight.ex + flight.ey * flight.ey > 60 * 60 then
            flight.x, flight.y, flight.ex, flight.ey = snap.x, snap.y, 0, 0
        end
        flight.seen = now
        end
    end
end

-- Volume 0..1 for a distance, times the player's volume setting.
function Visuals.volume(distance, hearing)
    hearing = hearing or Visuals.HEARING
    if distance >= hearing then return 0 end
    local fade = 1 - distance / hearing
    return fade * fade * (Visuals.option("volume", 8) / 10)
end

--- Where to put a sound for something at (x, y) so the listener hears it from the right direction.
function Visuals.soundSpot(x, y)
    local player = listener()
    if not player then return x, y, 0 end
    local px, py = player:getX(), player:getY()
    local distance = OpRebirth.distance(px, py, x, y)
    if distance <= Visuals.NEAR then return x, y, distance end
    local k = Visuals.NEAR / distance
    return px + (x - px) * k, py + (y - py) * k, distance
end

-- A jet is heard as one recorded flyby. It starts when the jet is `peak` seconds from its closest
-- point to the listener, so the roar overhead matches the jet overhead, then follows the jet.
local function updateFlyby(flight, aircraft)
    local flyby = aircraft.flyby
    local audio = Visuals.audio[flight.id]
    if audio then
        local sx, sy = Visuals.soundSpot(flight.x, flight.y)
        pcall(function() audio.emitter:setPos(sx, sy, 0) end)
        return
    end
    if flight.flybyDone then return end
    local player = listener()
    if not player then return end
    local vx, vy = flight.vx or 0, flight.vy or 0
    local v2 = vx * vx + vy * vy
    if v2 < 1 then return end
    local px, py = player:getX(), player:getY()
    local closest = ((px - flight.x) * vx + (py - flight.y) * vy) / v2    -- seconds until closest
    if closest < 0 then flight.flybyDone = true return end
    if closest > flyby.peak then return end
    flight.flybyDone = true
    local miss = OpRebirth.distance(flight.x + vx * closest, flight.y + vy * closest, px, py)
    local volume = Visuals.volume(miss, flyby.range)
    if volume <= 0.01 then return end
    local sx, sy = Visuals.soundSpot(flight.x, flight.y)
    local emitter = getWorld():getFreeEmitter(sx, sy, 0)
    if not emitter then return end
    local handle = Visuals.play(emitter, flyby.sound)
    if not handle then return end
    pcall(function() emitter:setVolume(handle, volume) end)
    Visuals.audio[flight.id] = {emitter = emitter, handle = handle}
    flight.flybyAt = OpRebirth.nowMs()
end

local function updateAudio(flight, aircraft)
    if aircraft.flyby then return updateFlyby(flight, aircraft) end
    if not aircraft.rotor then return end
    local sx, sy, distance = Visuals.soundSpot(flight.x, flight.y)
    local volume = Visuals.volume(distance, aircraft.hearing)
    local audio = Visuals.audio[flight.id]
    if volume <= 0.01 then
        if audio then stopAudio(flight.id) end
        return
    end
    if not audio then
        local emitter = getWorld():getFreeEmitter(sx, sy, 0)
        if not emitter then return end
        local handle = Visuals.play(emitter, aircraft.rotor)
        if not handle then return end
        audio = {emitter = emitter, handle = handle}
        Visuals.audio[flight.id] = audio
    end
    audio.emitter:setPos(sx, sy, 0)
    local outVolume = volume
    if flight.sputter then
        if math.sin(OpRebirth.nowMs() / 190) <= -0.35 then outVolume = volume * 0.12 end
    end
    pcall(function() audio.emitter:setVolume(audio.handle, outVolume) end)
end

-- A small sway for the 3D model that grows with the wind (0 in calm air).
function Visuals.gust()
    local climate = getClimateManager and getClimateManager()
    local ok, wind = pcall(function() return climate:getWindIntensity() end)
    if not ok or type(wind) ~= "number" then return 0 end
    return wind * math.sin(OpRebirth.nowMs() / 700)
end

local function updateModel(flight, aircraft)
    local renderer = Visuals.renderer()
    if not renderer then return end
    if aircraft.jet then
        if renderer.jetUpdate then pcall(renderer.jetUpdate, flight.id, flight.x, flight.y, flight.z, flight.dx, flight.dy, 4) end
        return
    end
    local script, skin = Visuals.model(aircraft)
    if script then
        pcall(renderer.update, flight.id, script, skin, flight.x, flight.y, flight.z, flight.dx, flight.dy, Visuals.gust())
    end
end

-- Background traffic: aircraft crossing the far sky that never come near (drawn small and far, so
-- the renderer uses its low-detail models). Each client flies its own; they thin out as the
-- infection goes on (OpRebirth.skyLeft), the same as the events.
Visuals.AMBIENT_BASE = 700000
Visuals.ambientNext = 0
Visuals.ambientTimer = 5
Visuals.AMBIENT_GAP = {45, 150}   -- seconds between background aircraft

function Visuals.ambientCap(day)
    local level = math.floor(OpRebirth.clamp(tonumber(OpRebirth.setting("BackgroundTraffic")) or 3, 1, #Catalog.BACKGROUND))
    return math.floor(Catalog.BACKGROUND[level] * OpRebirth.skyLeft(day) + 0.5)
end

local function ambientCount()
    local n = 0
    for _, flight in pairs(Visuals.flights) do if flight.ambient then n = n + 1 end end
    return n
end

--- Start one background flight on a straight line past the player that never comes closer than
-- `near` tiles. Returns it (or nil when there is nobody to fly past).
function Visuals.spawnAmbient(player)
    player = player or listener()
    if not player then return nil end
    local helis, jet = {}, nil
    for id, aircraft in pairs(Catalog.AIRCRAFT) do
        if aircraft.jet then jet = id else helis[#helis + 1] = id end
    end
    table.sort(helis)
    local id = (jet and ZombRand(4) == 0) and jet or helis[ZombRand(#helis) + 1]
    local aircraft = id and Catalog.aircraft(id)
    if not aircraft then return nil end
    local near = aircraft.jet and ZombRandFloat(900, 2200) or ZombRandFloat(550, 1100)
    local reach = aircraft.jet and 4500 or 1600
    local side = ZombRandFloat(0, math.pi * 2)
    local half = math.sqrt(reach * reach - near * near)
    local dir = (ZombRand(2) == 0) and 1 or -1
    local hx, hy = -math.sin(side) * dir, math.cos(side) * dir       -- along the line
    local px, py = player:getX(), player:getY()
    local cx, cy = px + math.cos(side) * near, py + math.sin(side) * near
    local speed = aircraft.speed * ZombRandFloat(0.85, 1.05)
    Visuals.ambientNext = (Visuals.ambientNext + 1) % 100000
    local flight = {
        id = Visuals.AMBIENT_BASE + Visuals.ambientNext, ambient = true, aircraft = id, state = "background",
        x = cx - hx * half, y = cy - hy * half, z = aircraft.cruise, sz = aircraft.cruise,
        dx = hx, dy = hy, speed = speed, vx = hx * speed, vy = hy * speed, ex = 0, ey = 0,
        left = half * 2, seen = OpRebirth.nowMs(), born = OpRebirth.nowMs(),
    }
    Visuals.flights[flight.id] = flight
    return flight
end

-- A background aircraft is gone after this long whatever happens (it takes one to two minutes to cross).
Visuals.AMBIENT_MAX_MS = 240000

local function tickAmbient(dt, now)
    local wanted = Visuals.option("background", true) ~= false
    for id, flight in pairs(Visuals.flights) do
        if flight.ambient then
            flight.seen = now
            flight.left = flight.left - (flight.speed or 0) * dt
            if flight.left <= 0 or not wanted or now - (flight.born or now) > Visuals.AMBIENT_MAX_MS then
                Visuals.remove(id)
            end
        end
    end
    if not wanted then return end
    Visuals.ambientTimer = Visuals.ambientTimer - dt
    if Visuals.ambientTimer > 0 then return end
    Visuals.ambientTimer = ZombRandFloat(Visuals.AMBIENT_GAP[1], Visuals.AMBIENT_GAP[2])
    local day = OpRebirth.day and OpRebirth.day() or 0
    if ambientCount() < Visuals.ambientCap(day) then Visuals.spawnAmbient() end
end

--- Move every flight forward from its last update and refresh sound and model.
function Visuals.tick()
    local now = OpRebirth.nowMs()
    local last = Visuals.lastMs or now
    Visuals.lastMs = now
    local dt = OpRebirth.clamp((now - last) / 1000, 0, 0.5) * OpRebirth.speedFactor()
    pcall(tickAmbient, dt, now)
    for id in pairs(Visuals.audio) do
        if not Visuals.flights[id] then stopAudio(id) end   -- a sound must never outlive its aircraft
    end
    for id, flight in pairs(Visuals.flights) do
        if now - (flight.seen or now) > Visuals.STALE_MS then
            Visuals.remove(id)
        else
            -- dead-reckon along the travel velocity, plus a share of the remaining correction
            local share = math.min(1, dt * 5)
            local cx, cy = (flight.ex or 0) * share, (flight.ey or 0) * share
            flight.ex, flight.ey = (flight.ex or 0) - cx, (flight.ey or 0) - cy
            flight.x = flight.x + (flight.vx or 0) * dt + cx
            flight.y = flight.y + (flight.vy or 0) * dt + cy
            flight.z = flight.z + ((flight.sz or flight.z) - flight.z) * math.min(1, dt * 6)
            local aircraft = Catalog.aircraft(flight.aircraft)
            if aircraft then
                updateAudio(flight, aircraft)
                updateModel(flight, aircraft)
            end
        end
    end
end

--- One-off sound (gunfire, a crash) heard from (x, y).
function Visuals.playAt(sound, x, y, loudness, hearing)
    if not sound then return end
    local sx, sy, distance = Visuals.soundSpot(x, y)
    local volume = Visuals.volume(distance, hearing) * (loudness or 1)
    if volume <= 0.01 then return end
    local emitter = getWorld():getFreeEmitter(sx, sy, 0)
    if not emitter then return end
    local handle = Visuals.play(emitter, sound)
    if handle then pcall(function() emitter:setVolume(handle, math.min(1, volume)) end) end
end

function Visuals.status()
    local renderer = Visuals.renderer()
    local lines = {}
    lines[#lines + 1] = "Plytz's Knox Airspace " .. OpRebirth.VERSION
    if renderer then
        local ok, text = pcall(renderer.status)
        lines[#lines + 1] = "3D renderer: loaded" .. (ok and text and (" (" .. tostring(text) .. ")") or "")
    else
        lines[#lines + 1] = "3D renderer: off (enable the Plytz's Knox Airspace 3D add-on); flights are heard and marked on screen"
    end
    local count = 0
    for _ in pairs(Visuals.flights) do count = count + 1 end
    lines[#lines + 1] = "Flights in the air: " .. count
    lines[#lines + 1] = OpRebirth.checkSummary()
    return table.concat(lines, "\n")
end

OpRebirth.handlers.flights = function(args)
    if args and args.list then Visuals.receive(args.list) end
end
OpRebirth.handlers.remove = function(args)
    if args and args.id then Visuals.remove(args.id) end
end

if not Visuals.registered and Events then
    Visuals.registered = true
    Events.OnTick.Add(Visuals.tick)
    Events.OnPostRender.Add(function()
        local renderer = Visuals.renderer()
        if renderer and renderer.render then pcall(renderer.render) end
    end)
    Events.OnServerCommand.Add(function(module, command, args)
        if module ~= OpRebirth.CHANNEL then return end
        local handler = OpRebirth.handlers[command]
        if handler then handler(args) end
    end)
    Events.OnGameStart.Add(function()
        Visuals.clear()
        if isClient() then
            sendClientCommand(OpRebirth.CHANNEL, "hello", {})
        else
            if OpRebirth.LZ then OpRebirth.LZ.publish() end
            if OpRebirth.Market then OpRebirth.Market.publish() end
            if OpRebirth.NoFly then OpRebirth.NoFly.publish() end
        end
    end)
    Events.OnMainMenuEnter.Add(Visuals.clear)
    if Events.OnDisconnect then Events.OnDisconnect.Add(Visuals.clear) end
end

return Visuals
