-- Plytz's Knox Airspace: gunfire hits, drop and crash effects on each client (and single player).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- The authority announces a volley; every client resolves it against the zombies it controls and its
-- own players. Only targets standing outside (under open sky) can be hit.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Effects")
local Catalog = require "OpRebirth/Catalog"
local Visuals = require "OpRebirth/Visuals"

local Effects = {marks = {}}
OpRebirth.Effects = Effects

Effects.MAX_KILLS = 3

-- Sound names come from vanilla item scripts, so they follow whatever the installed game calls them.
local function scriptSound(fullType, getter, fallback)
    local ok, value = pcall(function()
        local item = getScriptManager():FindItem(fullType)
        return item and item[getter] and item[getter](item)
    end)
    if ok and type(value) == "string" and value ~= "" then return value end
    return fallback
end

function Effects.gunSound()
    return "OpRebirth_Minigun"
end

function Effects.bangSound()
    return "OpRebirth_CrashBoom"
end

local function outside(character)
    local sq = character:getCurrentSquare()
    return sq ~= nil and sq:isOutside()
end

-- A zombie this machine handles: not another client's, and not a person (an NPC mod's body, which
-- gunfire, blasts and rotor wash leave alone).
local function isLocalZombie(zombie)
    if OpRebirth.isNpc(zombie) then return false end
    if not isClient() then return true end
    local ok, remote = pcall(function() return zombie:isRemoteZombie() end)
    return ok and not remote
end

-- Game calls used for hits (all guarded): a zombie dies when its health reaches 0 with an attacker set,
-- so the game runs its normal death and corpse handling; a player takes firearm damage on one part,
-- reduced by the clothing worn there.
local function hitZombie(zombie, power)
    local ok = pcall(function()
        zombie:setAttackedBy(getCell():getFakeZombieForHit())
        zombie:setHealth(math.max(0, zombie:getHealth() - power))
    end)
    if not ok then return pcall(function() zombie:Kill(nil) end) end
    pcall(function() zombie:splatBloodFloor() end)
    if zombie:getHealth() > 0 then pcall(function() zombie:knockDown(ZombRand(2) == 0) end) end
    return true
end

-- Where a burst from above tends to land: shoulders, head and torso more than feet.
local PART_WEIGHTS = {
    {"Head", 2}, {"Neck", 1}, {"Torso_Upper", 6}, {"Torso_Lower", 4}, {"UpperArm_L", 3}, {"UpperArm_R", 3},
    {"ForeArm_L", 2}, {"ForeArm_R", 2}, {"Hand_L", 1}, {"Hand_R", 1}, {"Groin", 1}, {"UpperLeg_L", 2},
    {"UpperLeg_R", 2}, {"LowerLeg_L", 1}, {"LowerLeg_R", 1}, {"Foot_L", 1}, {"Foot_R", 1},
}
local PART_TOTAL = 0
for _, entry in ipairs(PART_WEIGHTS) do PART_TOTAL = PART_TOTAL + entry[2] end

function Effects.pickPart()
    local roll = ZombRand(PART_TOTAL)
    for _, entry in ipairs(PART_WEIGHTS) do
        roll = roll - entry[2]
        if roll < 0 then return entry[1] end
    end
    return "Torso_Upper"
end

--- Resolve one volley locally. Returns the number of zombies killed and players hit.
function Effects.volley(args)
    if not args.heavy then
        Visuals.playAt(Effects.gunSound(), args.ax or args.x, args.ay or args.y, 1)
    end
    if OpRebirth.SkyFX then OpRebirth.SkyFX.volleyFX(args) end
    local killed, wounded = 0, 0
    local cell = getCell()
    local zombies = cell and cell:getZombieList()
    if zombies then
        local range2 = args.range * args.range
        for i = 0, zombies:size() - 1 do
            if killed >= Effects.MAX_KILLS then break end
            local zombie = zombies:get(i)
            if zombie and not zombie:isDead() and isLocalZombie(zombie) then
                local dx, dy = zombie:getX() - args.x, zombie:getY() - args.y
                if dx * dx + dy * dy <= range2 and outside(zombie) and ZombRand(100) < args.hit then
                    if hitZombie(zombie, 2.5) and zombie:getHealth() <= 0 then killed = killed + 1 end
                end
            end
        end
    end
    if args.players then
        for i = 0, 3 do
            local player = getSpecificPlayer(i)
            if player and not player:isDead() and not player:getVehicle() and outside(player)
                and OpRebirth.distance(player:getX(), player:getY(), args.x, args.y) <= args.range
                and ZombRand(100) < math.floor(args.hit / 2) then
                Effects.wound(player)
                wounded = wounded + 1
            end
        end
    end
    return killed, wounded
end

--- A bullet wound on one body part, softened by what the player wears there.
function Effects.wound(player)
    local name = Effects.pickPart()
    pcall(function()
        local partType = BodyPartType.FromString(name)
        local body = player:getBodyDamage()
        local part = body:getBodyPart(partType)
        local defense = 0
        pcall(function() defense = player:getBodyPartClothingDefense(BodyPartType.ToIndex(partType), false, true) / 100 end)
        local damage = 18 * (1 - 0.7 * OpRebirth.clamp(defense, 0, 1))
        if name == "Head" or name == "Neck" then damage = damage * 2.5 end
        body:AddDamage(partType, damage)
        part:damageFromFirearm(damage)
        pcall(function() player:addHole(BloodBodyPartType.FromString(name)) end)
    end)
end

--- A temporary map marker (drop, crash site or active lure) for the marker overlay.
function Effects.mark(kind, x, y, seconds, id)
    if id ~= nil then Effects.unmark(kind, id) end
    Effects.marks[#Effects.marks + 1] = {kind = kind, id = id, x = x, y = y, untilMs = OpRebirth.nowMs() + seconds * 1000}
end

--- Clear a temporary marker by kind (and optional id).
function Effects.unmark(kind, id)
    local keep = {}
    for _, mark in ipairs(Effects.marks) do
        if mark.kind ~= kind or (id ~= nil and mark.id ~= id) then keep[#keep + 1] = mark end
    end
    Effects.marks = keep
end

-- Parachute crates: drawn by the 3D renderer when it is loaded, marked either way.
-- The crate hangs RIG metres under the canopy and swings like a pendulum (period 2*pi*sqrt(L/g),
-- about 5 s): it opens with a swing from the aircraft's speed, gusts keep pushing it, and air drag
-- slowly settles it.
Effects.chutes = {}
local CARGO_BASE = 900000   -- renderer ids for crates, apart from flight ids
local CANOPY_BASE = 950000  -- ids older builds used for a separate canopy; still cleared on landing
local ROPE_BASE = 980000
local LEVEL = 2.449         -- metres per altitude level
Effects.RIG = 6             -- metres from canopy to crate
Effects.SWING_DAMPING = 0.25

local function renderer() return Visuals.renderer() end

--- Advance one parachute's swing. Returns the tilt of the rig (radians, around world x and y).
function Effects.swing(chute, dt)
    local omega2 = 9.81 / Effects.RIG
    local wind = 0.25
    local ok, w = pcall(function() return getClimateManager():getWindIntensity() end)
    if ok and type(w) == "number" then wind = 0.25 + w end
    chute.gustIn = (chute.gustIn or 0) - dt
    if chute.gustIn <= 0 then
        chute.gustIn = ZombRandFloat(0.8, 2.5)
        chute.wx, chute.wy = ZombRandFloat(-1, 1) * wind * 0.35, ZombRandFloat(-1, 1) * wind * 0.35
    end
    local ax = -omega2 * math.sin(chute.tx) - Effects.SWING_DAMPING * chute.vx + (chute.wx or 0)
    local ay = -omega2 * math.sin(chute.ty) - Effects.SWING_DAMPING * chute.vy + (chute.wy or 0)
    chute.vx, chute.vy = chute.vx + ax * dt, chute.vy + ay * dt
    chute.tx = OpRebirth.clamp(chute.tx + chute.vx * dt, -0.6, 0.6)
    chute.ty = OpRebirth.clamp(chute.ty + chute.vy * dt, -0.6, 0.6)
    return chute.tx, chute.ty
end

function Effects.tickChutes(dt)
    local r = renderer()
    for id, chute in pairs(Effects.chutes) do
        chute.z = math.max(0, chute.z - chute.rate * dt)
        local tx, ty = Effects.swing(chute, dt)
        if r and r.dropUpdate then
            -- drop.mesh is the whole rig (canopy, lines and crate, crate at its origin, the lines meeting
            -- the canopy RIG metres up). It is tilted about the canopy: the crate is moved out under it so
            -- the canopy stays put and the crate swings. Renderer tilt: bank moves the top along +x,
            -- pitch along -y.
            local crateX = chute.x - math.sin(tx) * Effects.RIG
            local crateY = chute.y - math.sin(ty) * Effects.RIG
            local drop = Effects.RIG * (1 - math.cos(tx) * math.cos(ty)) / LEVEL
            pcall(r.dropUpdate, CARGO_BASE + id, crateX, crateY, chute.z + drop, -ty, tx)
        end
    end
end

OpRebirth.handlers.volley = function(args) Effects.volley(args) end
OpRebirth.handlers.chute = function(args)
    -- it opens with a swing: the crate keeps moving with the aircraft while the canopy brakes
    local kick = ZombRandFloat(0.25, 0.45)
    local a = ZombRandFloat(0, math.pi * 2)
    Effects.chutes[args.id] = {x = args.x, y = args.y, z = args.z, rate = args.rate,
                               tx = math.cos(a) * kick, ty = math.sin(a) * kick, vx = 0, vy = 0}
    Effects.mark("drop", args.x, args.y, 240)
    local p = getSpecificPlayer and getSpecificPlayer(0)
    if p and OpRebirth.MapPins and OpRebirth.distance(p:getX(), p:getY(), args.x, args.y) <= 280 then
        OpRebirth.MapPins.add("drop", args.x, args.y)
    end
end
OpRebirth.handlers.landed = function(args)
    Effects.chutes[args.id] = nil
    local r = renderer()
    if r and r.cargoRemove then
        pcall(r.cargoRemove, CARGO_BASE + args.id)
        pcall(r.cargoRemove, CANOPY_BASE + args.id)
        pcall(r.cargoRemove, ROPE_BASE + args.id)
    end
end
Effects.FAR_GUNS = 1400       -- tiles: gunfire from a fight far off is heard this far
Effects.FAR_BOOM = 2400       -- tiles: an aircraft coming down far off is heard this far
Effects.SMOKE_SECONDS = 900   -- its smoke stays marked on the horizon this long
OpRebirth.handlers.crash = function(args)
    if not (args and args.x and args.y) then return end
    if args.far then
        -- far across the county: one boom on the wind, smoke on the horizon, and a world-map pin
        Visuals.playAt(Effects.bangSound(), args.x, args.y, 3, Effects.FAR_BOOM)
        Effects.mark("smoke", args.x, args.y, Effects.SMOKE_SECONDS)
        if OpRebirth.MapPins then OpRebirth.MapPins.add("crash", args.x, args.y) end
    else
        Visuals.playAt(Effects.bangSound(), args.x, args.y, 1.5)
        Effects.mark("crash", args.x, args.y, 300)
        if OpRebirth.SkyFX then OpRebirth.SkyFX.crashSmoke(args.x, args.y) end
        if OpRebirth.MapPins then OpRebirth.MapPins.add("crash", args.x, args.y) end
    end
    if OpRebirth.Radio then OpRebirth.Radio.elt(args.x, args.y) end
end

-- An air battle far off: bursts of gunfire on the wind for a while, and a jet's roar in a jet fight.
Effects.battles = {}
function Effects.battle(args)
    Effects.battles[#Effects.battles + 1] = {x = args.x, y = args.y, left = args.bursts or 5, wait = 0}
    if args.jet then Visuals.playAt("OpRebirth_JetFlyby", args.x, args.y, 2, Effects.FAR_BOOM) end
end
function Effects.tickBattles(dt)
    local keep = {}
    for _, b in ipairs(Effects.battles) do
        b.wait = b.wait - dt
        if b.wait <= 0 then
            Visuals.playAt(Effects.gunSound(), b.x, b.y, 2.5, Effects.FAR_GUNS)
            b.shots = (b.shots or ZombRand(3, 6)) - 1
            if b.shots > 0 then b.wait = 0.12
            else b.shots, b.left, b.wait = nil, b.left - 1, ZombRandFloat(2, 6) end
        end
        if b.left > 0 then keep[#keep + 1] = b end
    end
    Effects.battles = keep
end
OpRebirth.handlers.battle = function(args) Effects.battle(args) end
-- aircraft firing at each other close by
OpRebirth.handlers.burst = function(args)
    Visuals.playAt(args.jet and "OpRebirth_BRRRT" or Effects.gunSound(), args.x, args.y, args.jet and 1.8 or 1.3)
    if OpRebirth.SkyFX and args.tx and args.ty then
        OpRebirth.SkyFX.addTracer(args.x, args.y, 16, args.tx, args.ty, {1.0, 0.78, 0.25}, 2)
    end
end
-- a last stand: one marker on the building held, moved or cleared as it goes
OpRebirth.handlers.stand = function(args)
    local keep = {}
    for _, mark in ipairs(Effects.marks) do if mark.kind ~= "stand" then keep[#keep + 1] = mark end end
    Effects.marks = keep
    if not args.done and (args.seconds or 0) > 0 then
        Effects.mark("stand", args.x, args.y, args.seconds)
        if OpRebirth.MapPins then OpRebirth.MapPins.add("stand", args.x, args.y) end
    end
end
-- a sling-loaded vehicle is on the ground: show where
OpRebirth.handlers.slung = function(args) Effects.mark("drop", args.x, args.y, 180) end
--- A crew call reaches a player within earshot of the flight, as text over their head.
Effects.EARSHOT = 90
-- Crew calls are off unless the player turns them on, but a player carrying a switched-on radio hears
-- them from much further away (Radio.lua), and a strike beacon's caller always hears the pilot answer.
function Effects.call(args)
    local calls = Visuals.option("calls", false) == true
    local radio = OpRebirth.Radio
    if not calls and not radio and not args.to then return 0 end
    local key = "UI_OpRebirth_Call_" .. tostring(args.e) .. "_" .. tostring(args.n)
    local text = args.a2 and getText(key, args.a1, args.a2) or (args.a1 and getText(key, args.a1) or getText(key))
    if not text or text == key then return 0 end
    if args.c then text = args.c .. ": " .. text end   -- the crew's callsign
    -- lines that aren't an event's own (mayday, answering a flare) take the colour of the aircraft speaking
    local flight = Visuals.flights[args.id]
    local event = Catalog.event(args.e) or (flight and Catalog.event(flight.event))
    local color = event and event.color or {1, 1, 1}
    local shown = 0
    for i = 0, 3 do
        local player = getSpecificPlayer(i)
        if player and not player:isDead() then
            local distance = (args.x and args.y) and OpRebirth.distance(player:getX(), player:getY(), args.x, args.y) or 0
            local line = nil
            if args.to and player:getUsername() == args.to then line = text
            elseif calls and distance <= Effects.EARSHOT then line = text
            elseif radio and distance <= radio.CHATTER * (args.far and 3 or 1) and radio.listening(player) then
                line = getText("UI_OpRebirth_Radio_Heard", text)
            end
            if line then
                pcall(function()
                    player:setHaloNote(line, math.floor(color[1] * 255), math.floor(color[2] * 255), math.floor(color[3] * 255), 400)
                end)
                if OpRebirth.RadioHUD then OpRebirth.RadioHUD.note(line, color) end
                if radio and radio.listening(player) then
                    Visuals.playAt("OpRebirth_RadioSquelch", player:getX(), player:getY(), 0.4, 40)
                end
                shown = shown + 1
            end
        end
    end
    return shown
end

OpRebirth.handlers.call = function(args) Effects.call(args) end
OpRebirth.handlers.siren = function(args)
    Visuals.playAt("OpRebirth_Siren", args.x, args.y, 1.6)
    Effects.mark("siren", args.x, args.y, 50)
end
-- A signal flare burns red on the ground for a while: a light in the world and a marker on screen.
Effects.flares = {}
function Effects.flare(args)
    local seconds = args.seconds or 60
    Effects.mark("flare", args.x, args.y, seconds)
    local light = nil
    pcall(function()
        light = IsoLightSource.new(math.floor(args.x), math.floor(args.y), 0, 1.0, 0.2, 0.15, 12)
        getCell():addLamppost(light)
    end)
    Effects.flares[#Effects.flares + 1] = {light = light, left = seconds}
end

function Effects.tickFlares(dt)
    local keep = {}
    for _, flare in ipairs(Effects.flares) do
        flare.left = flare.left - dt
        if flare.left > 0 then keep[#keep + 1] = flare
        elseif flare.light then pcall(function() getCell():removeLamppost(flare.light) end) end
    end
    Effects.flares = keep
end

OpRebirth.handlers.flare = function(args) Effects.flare(args) end

-- Airstrike: a bomb bursts. Zombies in the blast die, those near it are thrown down, and players
-- caught in it are hurt (indoors too: a bomb doesn't care about roofs).
Effects.BLAST_KILLS = 30
function Effects.blast(args)
    Visuals.playAt(Effects.bangSound(), args.x, args.y, 2)
    Effects.mark("airstrike", args.x, args.y, 90)
    if OpRebirth.SkyFX then OpRebirth.SkyFX.blastFX(args.x, args.y, args.r) end
    local killed = 0
    local r = args.r or 5
    local zombies = getCell() and getCell():getZombieList()
    if zombies then
        for i = 0, zombies:size() - 1 do
            local zombie = zombies:get(i)
            if zombie and not zombie:isDead() and isLocalZombie(zombie) then
                local d = OpRebirth.distance(zombie:getX(), zombie:getY(), args.x, args.y)
                if d <= r and killed < Effects.BLAST_KILLS then
                    if hitZombie(zombie, 10) and zombie:getHealth() <= 0 then killed = killed + 1 end
                elseif d <= r * 2.2 then
                    pcall(function() zombie:knockDown(true) end)
                end
            end
        end
    end
    for i = 0, 3 do
        local player = getSpecificPlayer(i)
        if player and not player:isDead() then
            local d = OpRebirth.distance(player:getX(), player:getY(), args.x, args.y)
            if d <= r then Effects.wound(player); Effects.wound(player)
            elseif d <= r * 2 then Effects.wound(player) end
        end
    end
    return killed
end
OpRebirth.handlers.blast = function(args) Effects.blast(args) end

-- Rotor wash: zombies under a helicopter that is landing, landed or hovering low get blown off
-- their feet now and then.
Effects.WASH_RANGE = 6
Effects.WASH_CHANCE = 30
Effects.washTimer = 0
function Effects.rotorWash()
    if OpRebirth.setting("RotorWash") == false then return 0 end
    local low = {}
    for _, flight in pairs(Visuals.flights) do
        local aircraft = Catalog.aircraft(flight.aircraft)
        if aircraft and not aircraft.jet and not flight.ambient and (flight.z or 99) < 8 then low[#low + 1] = flight end
    end
    if #low == 0 then return 0 end
    local zombies = getCell() and getCell():getZombieList()
    if not zombies then return 0 end
    local blown = 0
    for i = 0, zombies:size() - 1 do
        local zombie = zombies:get(i)
        if zombie and not zombie:isDead() and isLocalZombie(zombie) and outside(zombie) then
            for _, flight in ipairs(low) do
                if OpRebirth.distance(zombie:getX(), zombie:getY(), flight.x, flight.y) <= Effects.WASH_RANGE
                   and ZombRand(100) < Effects.WASH_CHANCE then
                    pcall(function() zombie:knockDown(ZombRand(2) == 0) end)
                    blown = blown + 1
                    break
                end
            end
        end
    end
    return blown
end

-- Searchlights: each flight with a beam on gets a pool of light on the ground where it points. A game
-- light sits on one tile and can't be moved, so it is replaced each time the beam reaches a new tile:
-- the smallest step the game's lighting can show.
Effects.beams = {}
Effects.BEAM_RADIUS = 7

local function dropLight(light)
    if light then pcall(function() getCell():removeLamppost(light) end) end
end

function Effects.tickBeams()
    local flights = OpRebirth.Visuals and OpRebirth.Visuals.flights or {}
    for id, beam in pairs(Effects.beams) do
        local flight = flights[id]
        if not (flight and flight.bx) then
            dropLight(beam.light)
            Effects.beams[id] = nil
        end
    end
    for id, flight in pairs(flights) do
        if flight.bx then
            local beam = Effects.beams[id]
            local tx, ty = math.floor(flight.bx), math.floor(flight.by)
            if not beam or beam.x ~= tx or beam.y ~= ty then
                local light = nil
                pcall(function()
                    light = IsoLightSource.new(tx, ty, 0, 1.0, 0.96, 0.85, Effects.BEAM_RADIUS)
                    getCell():addLamppost(light)
                end)
                if beam then dropLight(beam.light) end   -- the new light is up first, so it never blinks
                Effects.beams[id] = {x = tx, y = ty, light = light}
            end
        end
    end
end
-- Illumination flares: a white light drifting down under its parachute, carried along by the wind,
-- that shrinks and dims as it burns out.
Effects.illums = {}
Effects.ILLUM_RADIUS = 14
Effects.ILLUM_MAX = 4          -- the most burning over one client at once
Effects.ILLUM_DRIFT = 0.6      -- tiles a second
function Effects.illum(args)
    if #Effects.illums >= Effects.ILLUM_MAX then return false end
    local seconds = args.seconds or 45
    Effects.illums[#Effects.illums + 1] = {x = args.x, y = args.y, left = seconds, total = seconds}
    Effects.tickIllums(0)
    return true
end

function Effects.tickIllums(dt)
    local keep = {}
    for _, flare in ipairs(Effects.illums) do
        flare.left = flare.left - dt
        flare.x = flare.x + Effects.ILLUM_DRIFT * dt
        flare.y = flare.y - Effects.ILLUM_DRIFT * 0.5 * dt
        if flare.left > 0 then
            local r = math.max(4, math.floor(Effects.ILLUM_RADIUS * math.min(1, flare.left / flare.total * 2.5)))
            local tx, ty = math.floor(flare.x), math.floor(flare.y)
            if tx ~= flare.lx or ty ~= flare.ly or r ~= flare.lr then
                local light = nil
                pcall(function()
                    light = IsoLightSource.new(tx, ty, 0, 1.0, 0.93, 0.78, r)
                    getCell():addLamppost(light)
                end)
                dropLight(flare.light)   -- the new light is up first, so it never blinks
                flare.light, flare.lx, flare.ly, flare.lr = light, tx, ty, r
            end
            keep[#keep + 1] = flare
        else
            dropLight(flare.light)
        end
    end
    Effects.illums = keep
end
OpRebirth.handlers.illum = function(args) Effects.illum(args) end
-- a strike beacon's target shows on screen until the bombs fall
OpRebirth.handlers.strike = function(args) Effects.mark("airstrike", args.x, args.y, args.seconds or 20) end

OpRebirth.handlers.failing = function(args)
    local flight = Visuals.flights[args.id]
    if flight then
        local first = not flight.failing
        flight.failing = true
        if first then Visuals.playAt("OpRebirth_MaydayAlarm", flight.x, flight.y, 1.3, 450) end
    end
end

-- Bullet hit on an aircraft: metallic ping + bright sparks in world-space.
OpRebirth.handlers.hitfx = function(args)
    if not args then return end
    Visuals.playAt("OpRebirth_MetalHit", args.x, args.y, 1.2, 260)
    if OpRebirth.SkyFX then OpRebirth.SkyFX.hitSpark(args.x, args.y, args.z) end
end

-- Incoming bombs: falling aerodynamic whistle + visual bomb streak.
OpRebirth.handlers.bomb_warn = function(args)
    if not args then return end
    Visuals.playAt("OpRebirth_BombWhistle", args.x, args.y, 1.4, 450)
    if OpRebirth.SkyFX then OpRebirth.SkyFX.bombStreak(args.x, args.y, args.delay) end
end

-- A-10 GAU-8 rotary cannon BRRRRT arriving after supersonic 30mm impacts hit the street.
Effects.brrrts = {}
OpRebirth.handlers.gunrun_brrrt = function(args)
    if not args then return end
    Effects.brrrts[#Effects.brrrts + 1] = {x = args.x, y = args.y, wait = args.delay or 0.45}
end
function Effects.tickBrrrts(dt)
    local keep = {}
    for _, b in ipairs(Effects.brrrts) do
        b.wait = b.wait - dt
        if b.wait <= 0 then
            Visuals.playAt("OpRebirth_BRRRT", b.x, b.y, 2.0, 1600)
            local p = getSpecificPlayer and getSpecificPlayer(0)
            if p and OpRebirth.SkyFX and OpRebirth.distance(p:getX(), p:getY(), b.x, b.y) < 160 then
                OpRebirth.SkyFX.addShake(6)
            end
        else
            keep[#keep + 1] = b
        end
    end
    Effects.brrrts = keep
end

---------------------------------------------------------------- 0.11.0 aircraft event effects
local function bumpStat(player, name, delta, cap)
    pcall(function()
        local stat = CharacterStat and CharacterStat[name]
        local stats = stat and player:getStats()
        if not stats then return end
        local limit = cap or (stat.getMaximumValue and stat:getMaximumValue()) or 100
        local current = stats:get(stat) or 0
        if current < limit then stats:set(stat, math.min(limit, current + delta)) end
    end)
end

local function inStrip(px, py, args)
    local dx, dy = args.dx or 1, args.dy or 0
    local rx, ry = px - args.x, py - args.y
    local along = rx * dx + ry * dy
    local across = -rx * dy + ry * dx
    return math.abs(along) <= (args.length or 28) * 0.5 and math.abs(across) <= (args.width or 5) * 0.5
end

--- Water bomber dump: loud drenching splash, soaks exposed players and knocks zombies down in the strip.
function Effects.waterDrop(args)
    Visuals.playAt("OpRebirth_WaterDump", args.x, args.y, 1.5, 320)
    if OpRebirth.SkyFX then OpRebirth.SkyFX.waterDropFX(args) end
    local soaked, knocked = 0, 0
    for i = 0, 3 do
        local player = getSpecificPlayer(i)
        if player and not player:isDead() and outside(player) and inStrip(player:getX(), player:getY(), args) then
            bumpStat(player, "WETNESS", 100)
            pcall(function()
                local parts = player:getBodyDamage():getBodyParts()
                local maxWet = (CharacterStat and CharacterStat.WETNESS and CharacterStat.WETNESS:getMaximumValue()) or 100
                for k = 0, parts:size() - 1 do parts:get(k):setWetness(maxWet) end
            end)
            soaked = soaked + 1
        end
    end
    local zombies = getCell() and getCell():getZombieList()
    if zombies then
        for i = 0, zombies:size() - 1 do
            local z = zombies:get(i)
            if z and not z:isDead() and isLocalZombie(z) and outside(z) and inStrip(z:getX(), z:getY(), args) then
                pcall(function() z:knockDown(ZombRand(2) == 0) end)
                knocked = knocked + 1
            end
        end
    end
    return soaked, knocked
end
OpRebirth.handlers.waterdrop = function(args) Effects.waterDrop(args) end

--- True when the player is wearing a working gas mask, respirator, dust/surgical mask, face bandana or hazmat suit.
local MASK_WORDS = {"gasmask", "respirator", "dustmask", "surgicalmask", "bandanamask", "shemagh", "hazmat", "nbcmask", "mask"}
function Effects.hasMask(player)
    if not player then return false end
    local found = false
    pcall(function()
        local worn = player:getWornItems()
        if not worn then return end
        for i = 0, worn:size() - 1 do
            local entry = worn:get(i)
            local item = entry and (entry.getItem and entry:getItem() or entry)
            if item then
                local raw = (item.getFullType and item:getFullType()) or (item.getType and item:getType()) or ""
                local name = string.lower(tostring(raw))
                if not string.find(name, "nofilter", 1, true) then
                    for _, word in ipairs(MASK_WORDS) do
                        if string.find(name, word, 1, true) then found = true return end
                    end
                end
            end
        end
    end)
    return found
end

--- Containment sprayer mist clouds: unprotected players outdoors cough; zombies stumble briefly.
Effects.mists = {}
function Effects.mist(args)
    Visuals.playAt("OpRebirth_SprayHiss", args.x, args.y, 1.3, 280)
    if OpRebirth.SkyFX then OpRebirth.SkyFX.sprayMistFX(args) end
    local plumes = {}
    local dx, dy = args.dx or 1, args.dy or 0
    local count, spacing = args.plumes or 8, args.spacing or 7
    for k = 1, count do
        local along = (k - (count + 1) / 2) * spacing
        plumes[#plumes + 1] = {x = args.x + dx * along, y = args.y + dy * along}
    end
    Effects.mists[#Effects.mists + 1] = {
        plumes = plumes, radius = args.radius or 6, left = args.seconds or 26, pulse = 0.5, coughed = {},
    }
    return #Effects.mists
end

local function inMist(x, y, mist)
    local r2 = mist.radius * mist.radius
    for _, p in ipairs(mist.plumes) do
        local dx, dy = x - p.x, y - p.y
        if dx * dx + dy * dy <= r2 then return true end
    end
    return false
end

function Effects.tickMists(dt)
    local keep = {}
    for _, mist in ipairs(Effects.mists) do
        mist.left = mist.left - dt
        mist.pulse = mist.pulse - dt
        if mist.left > 0 then
            if mist.pulse <= 0 then
                mist.pulse = 2.5
                for i = 0, 3 do
                    local player = getSpecificPlayer(i)
                    if player and not player:isDead() and outside(player) and inMist(player:getX(), player:getY(), mist)
                       and not Effects.hasMask(player) then
                        local female = false
                        pcall(function() female = player:isFemale() == true end)
                        Visuals.playAt(female and "VoiceFemaleCough" or "VoiceMaleCough", player:getX(), player:getY(), 1, 80)
                        bumpStat(player, "DISCOMFORT", 8, 55)
                        bumpStat(player, "SICKNESS", 4, 25)
                        local who = tostring(player:getUsername())
                        if not mist.coughed[who] then
                            mist.coughed[who] = true
                            pcall(function() player:setHaloNote(getText("UI_OpRebirth_MistCough"), 180, 235, 110, 300) end)
                        end
                    end
                end
                local zombies = getCell() and getCell():getZombieList()
                if zombies then
                    for i = 0, zombies:size() - 1 do
                        local z = zombies:get(i)
                        if z and not z:isDead() and isLocalZombie(z) and outside(z)
                           and inMist(z:getX(), z:getY(), mist) and ZombRand(100) < 20 then
                            pcall(function() z:knockDown(ZombRand(2) == 0) end)
                        end
                    end
                end
            end
            keep[#keep + 1] = mist
        end
    end
    Effects.mists = keep
end
OpRebirth.handlers.mist = function(args) Effects.mist(args) end

--- High-altitude recon jet double sonic boom: two cracks 0.25s apart and a startle for players below.
Effects.booms = {}
function Effects.sonicBoom(args)
    Visuals.playAt("OpRebirth_SonicBoom", args.x, args.y, 2.0, 2000)
    Effects.booms[#Effects.booms + 1] = {x = args.x, y = args.y, wait = 0.25}
    if OpRebirth.SkyFX then OpRebirth.SkyFX.addShake(8) end
    local startled = 0
    for i = 0, 3 do
        local player = getSpecificPlayer(i)
        if player and not player:isDead() and OpRebirth.distance(player:getX(), player:getY(), args.x, args.y) <= 200 then
            bumpStat(player, "PANIC", 25, 75)
            startled = startled + 1
        end
    end
    return startled
end

function Effects.tickBooms(dt)
    local keep = {}
    for _, b in ipairs(Effects.booms) do
        b.wait = b.wait - dt
        if b.wait <= 0 then Visuals.playAt("RumbleThunder", b.x, b.y, 2.0, 2000)
        else keep[#keep + 1] = b end
    end
    Effects.booms = keep
end
OpRebirth.handlers.sonicboom = function(args) Effects.sonicBoom(args) end

--- Brief light flashes (spotter camera flashes, mid-air collision sky flash, acoustic lure strobes).
Effects.flashes = {}
function Effects.flash(args)
    local light = nil
    pcall(function()
        light = IsoLightSource.new(math.floor(args.x), math.floor(args.y), 0,
                                   args.r or 1.0, args.g or 1.0, args.b or 0.95, args.radius or 16)
        getCell():addLamppost(light)
    end)
    Effects.flashes[#Effects.flashes + 1] = {light = light, left = args.seconds or 0.6}
end

function Effects.tickFlashes(dt)
    local keep = {}
    for _, f in ipairs(Effects.flashes) do
        f.left = f.left - dt
        if f.left > 0 then keep[#keep + 1] = f else dropLight(f.light) end
    end
    Effects.flashes = keep
end
OpRebirth.handlers.flash = function(args) Effects.flash(args) end
OpRebirth.handlers.midair_flash = function(args)
    Effects.flash({x = args.x, y = args.y, radius = 20, seconds = 1.4})
    Visuals.playAt(Effects.bangSound(), args.x, args.y, 2.0, 1400)
end

--- Acoustic lure pod: edge marker while active, loud alarm pulses and amber strobe on each blast.
OpRebirth.handlers.lure = function(args)
    if args.active then
        Effects.mark("lure", args.x, args.y, args.seconds or 180, args.id)
        if OpRebirth.MapPins then OpRebirth.MapPins.add("lure", args.x, args.y) end
    else
        Effects.unmark("lure", args.id)
    end
end
OpRebirth.handlers.lure_pulse = function(args)
    Visuals.playAt("OpRebirth_LureKlaxon", args.x, args.y, 1.5, 450)
    Effects.flash({x = args.x, y = args.y, r = 1.0, g = 0.55, b = 0.1, radius = 9, seconds = 1.2})
end

--- Smuggler's unmarked drop hitting the ground: a quiet thud, no marker.
OpRebirth.handlers.thud = function(args)
    Visuals.playAt("PourLiquidOnGround", args.x, args.y, 0.5, 90)
end

if not Effects.registered and Events then
    Effects.registered = true
    local last = nil
    Events.OnTick.Add(function()
        local now = OpRebirth.nowMs()
        local dt = OpRebirth.clamp((now - (last or now)) / 1000, 0, 0.5) * OpRebirth.speedFactor()
        last = now
        if not OpRebirth.isEmpty(Effects.chutes) then Effects.tickChutes(dt) end
        if #Effects.flares > 0 then Effects.tickFlares(dt) end
        if #Effects.battles > 0 then Effects.tickBattles(dt) end
        if #Effects.illums > 0 then Effects.tickIllums(dt) end
        if #Effects.mists > 0 then Effects.tickMists(dt) end
        if #Effects.booms > 0 then Effects.tickBooms(dt) end
        if #Effects.brrrts > 0 then Effects.tickBrrrts(dt) end
        if #Effects.flashes > 0 then Effects.tickFlashes(dt) end
        Effects.tickBeams()
        Effects.washTimer = Effects.washTimer - dt
        if Effects.washTimer <= 0 then
            Effects.washTimer = 0.5
            pcall(Effects.rotorWash)
        end
    end)
end

return Effects
