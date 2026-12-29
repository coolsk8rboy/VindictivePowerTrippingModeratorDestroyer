-- Plytz's Knox Airspace: shooting back at hostile helicopters (each client, and single player).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- When a player fires a gun outdoors at an aircraft, the shot may hit it. The chance falls with range
-- and rises with Aiming; heavier guns do more. Hits go to the authority (Flights.hit): a hijacked
-- helicopter or rogue gunship counts them against its armor until it comes down, with the crew's
-- weapons in the wreck. Any other crew can't be brought down, but it knows who shot at it, breaks off
-- and tells its side (Sides.lua). Every shot fired is also gunfire a passing crew could hear near your
-- base (Base.lua).

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Combat")
local Catalog = require "OpRebirth/Catalog"
local Visuals = require "OpRebirth/Visuals"

local Combat = {}
OpRebirth.Combat = Combat

Combat.RANGE = 170               -- metres of slant range a round can still hit an aircraft at
Combat.CONE = math.rad(30)       -- how far off the player's facing the aircraft can be
Combat.METRES_PER_LEVEL = 2.449

local function facing(player)
    local fx, fy = nil, nil
    pcall(function()
        local v = player:getForwardDirection()
        fx, fy = v:getX(), v:getY()
    end)
    return fx, fy
end

--- The aircraft the player is shooting at, with its slant range, or nil.
function Combat.target(player)
    local px, py = player:getX(), player:getY()
    local fx, fy = facing(player)
    local best, bestRange = nil, nil
    for _, flight in pairs(Visuals.flights) do
        local event = Catalog.event(flight.event)
        if event and not flight.ambient and flight.state ~= "falling" then
            local dx, dy = flight.x - px, flight.y - py
            local ground = math.sqrt(dx * dx + dy * dy)
            local height = (flight.z or 0) * Combat.METRES_PER_LEVEL
            local range = math.sqrt(ground * ground + height * height)
            local inCone = true
            if fx and ground > 3 then inCone = (dx * fx + dy * fy) / ground >= math.cos(Combat.CONE) end
            if range <= Combat.RANGE and inCone and (not bestRange or range < bestRange) then
                best, bestRange = flight, range
            end
        end
    end
    return best, bestRange
end

Combat.DEAD_RANGE = 25   -- tiles; a zombie this close in the line of fire is what the player is shooting at

--- Is there a zombie in front of the player, close enough to be what they're shooting at? An NPC mod's
-- person counts too: the shot is meant for them, not for the aircraft.
function Combat.deadInLine(player)
    local fx, fy = facing(player)
    if not fx then return true end
    local px, py = player:getX(), player:getY()
    local found = false
    pcall(function()
        local zombies = getCell():getZombieList()
        for i = 0, zombies:size() - 1 do
            local z = zombies:get(i)
            local dx, dy = z:getX() - px, z:getY() - py
            local d = math.sqrt(dx * dx + dy * dy)
            if d <= Combat.DEAD_RANGE and (d < 1.5 or (dx * fx + dy * fy) / d >= math.cos(Combat.CONE)) then
                found = true
                return
            end
        end
    end)
    return found
end

--- Chance in percent that a shot at `range` metres hits, for an Aiming level of `aiming`.
function Combat.chance(range, aiming)
    return OpRebirth.clamp(25 + (aiming or 0) * 5 - range / 6, 8, 80)
end

local function aimingLevel(player)
    local level = 0
    pcall(function() level = player:getPerkLevel(Perks.Aiming) end)
    return tonumber(level) or 0
end

local function loaded(weapon)
    local ok, chambered = pcall(function() return weapon:isRoundChambered() end)
    if ok and chambered ~= nil then
        if chambered then return true end
        local okCount, count = pcall(function() return weapon:getCurrentAmmoCount() end)
        return okCount and (count or 0) > 0
    end
    return true   -- can't tell: count the shot
end

--- Gunshots, for the base's signature: single player counts each one at once; a multiplayer client
-- gathers them and sends them every game minute.
Combat.shots = nil
function Combat.countShot(character)
    local x, y = character:getX(), character:getY()
    if not (type(isClient) == "function" and isClient()) then
        if OpRebirth.Base then OpRebirth.Base.shots(nil, 1, x, y) end
        return
    end
    local pending = Combat.shots
    if pending and OpRebirth.distance(pending.x, pending.y, x, y) > 30 then Combat.flushShots() end
    Combat.shots = Combat.shots or {n = 0, x = x, y = y}
    Combat.shots.n = Combat.shots.n + 1
end

function Combat.flushShots()
    local pending = Combat.shots
    Combat.shots = nil
    if not pending or pending.n <= 0 then return 0 end
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, "shots", {n = pending.n, x = pending.x, y = pending.y})
    elseif OpRebirth.Base then
        OpRebirth.Base.shots(nil, pending.n, pending.x, pending.y)
    end
    return pending.n
end

--- A player swings a weapon: if it is a loaded gun fired outdoors at an aircraft, roll the hit.
-- Returns true when a hit was sent.
function Combat.onSwing(character, weapon)
    if not (character and weapon) then return false end
    local ok, ranged = pcall(function() return weapon:isRanged() end)
    if not (ok and ranged) or not loaded(weapon) then return false end
    local isLocal = true
    pcall(function() isLocal = character:isLocalPlayer() end)
    if not isLocal then return false end
    pcall(Combat.countShot, character)
    local sq = character:getCurrentSquare()
    if not (sq and sq:isOutside()) or character:getVehicle() then return false end
    local flight, range = Combat.target(character)
    if not flight then return false end
    -- a crew that isn't hostile only counts rounds aimed at it: a player shooting the dead under a
    -- patrol working a horde is shooting at the dead
    local event = Catalog.event(flight.event)
    if not (event and event.armor) and Combat.deadInLine(character) then return false end
    if ZombRand(100) >= Combat.chance(range, aimingLevel(character)) then return false end
    local power = 1
    pcall(function() power = OpRebirth.clamp(weapon:getMaxDamage(), 0.5, 2.5) end)
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, "hit", {id = flight.id, p = power})
    elseif OpRebirth.Flights then
        OpRebirth.Flights.hit(flight.id, character, power)
    end
    return true
end

if not Combat.registered and Events and Events.OnWeaponSwing then
    Combat.registered = true
    Events.OnWeaponSwing.Add(function(character, weapon) pcall(Combat.onSwing, character, weapon) end)
    if Events.EveryOneMinute then Events.EveryOneMinute.Add(function() pcall(Combat.flushShots) end) end
end

return Combat
