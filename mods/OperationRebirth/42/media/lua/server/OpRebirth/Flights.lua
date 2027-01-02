-- Plytz's Knox Airspace: flight engine (single-player game or server only).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- A flight starts far out, flies to its target player, works there (orbit, hover, drop, strafe or a
-- straight pass), then leaves and is removed. It moves in real time (sped up by fast-forward), makes
-- noise that draws zombies, and tells clients where it is so they can draw and play it.
-- Flights are never saved: a flight in the air when the game is saved simply does not come back.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Flights")
local Catalog = require "OpRebirth/Catalog"
local Heat = require "OpRebirth/Heat"

local Flights = {list = {}, nextId = 1, lastMs = nil, publishTimer = 0}
OpRebirth.Flights = Flights

Flights.MAX_AGE = 900          -- seconds; a flight that somehow never finishes is removed
Flights.VANISH = 1500          -- tiles from its target where a leaving helicopter is gone from sight
Flights.JET_VANISH = 4500
Flights.HEAT_INTERVAL = 15     -- seconds between looks at the zombie heat map
Flights.CLIMB_RATE = 6         -- altitude levels per second
Flights.NOISE_INTERVAL = 2
Flights.NOISE_RANGE = 160      -- the flight must be this close to its target to make noise
Flights.PUBLISH_SP = 0.1
Flights.PUBLISH_MP = 0.5
Flights.LZ_SEARCH = 250        -- tiles from its target where a landing flight starts looking for ground
Flights.BEAM_RANGE = 160       -- a searchlight is on within this distance of the target, at night
Flights.BEAM_NOISE = 22        -- tiles; the dead come to see what the light is on
Flights.BEAM_LOCK_NOISE = 55   -- tiles; locked onto an exposed survivor, drawing the whole block
Flights.NIGHT = {20, 6}        -- searchlights are on from 20:00 until 06:00

function Flights.count()
    local n = 0
    for _ in pairs(Flights.list) do n = n + 1 end
    return n
end

local function randomPlayer()
    local players = OpRebirth.NoFly and OpRebirth.NoFly.validPlayers() or OpRebirth.players()
    if #players == 0 then return nil end
    return players[ZombRand(#players) + 1]
end

--- Start a flight of one event type. Returns the flight, or nil when nobody can be targeted.
-- opts.player: the target (default: a random player); opts.test: a test flight (closer, never crashes);
-- opts.fixed: {x, y}, a spot on the ground to work over instead of following the player (a signal flare);
-- opts.chase: the id of a flight to hunt instead of the player; opts.angle: the bearing to come in from;
-- opts.leader: the id of the flight to fly in formation with, opts.slot: this wingman's place in the V
-- (1, 2, ...), opts.aircraft: the wingman's aircraft (default: the event's).
function Flights.launch(eventId, opts)
    opts = opts or {}
    local event = Catalog.event(eventId)
    local aircraft = event and Catalog.aircraft(opts.aircraft or event.aircraft)
    if not aircraft then return nil end
    local player = opts.player or randomPlayer()
    if not player then return nil end
    -- Never target a player inside a protected Vehicle Interior or No-Fly Zone (unless explicitly forced/test)
    if OpRebirth.NoFly and not opts.test and not opts.allowNoFly then
        if opts.fixed then
            if OpRebirth.NoFly.contains(opts.fixed.x, opts.fixed.y, 0) then
                OpRebirth.log("launch " .. event.id .. " skipped: spot inside No-Fly Zone")
                return nil
            end
        elseif OpRebirth.NoFly.isBlockedPlayer(player) then
            local alt = randomPlayer()
            if not alt then
                OpRebirth.log("launch " .. event.id .. " skipped: player inside Vehicle Interior or No-Fly Zone")
                return nil
            end
            player = alt
        end
    end

    local tx, ty = player:getX(), player:getY()
    if opts.fixed then tx, ty = opts.fixed.x, opts.fixed.y end
    local distance = opts.distance or (opts.test and 140) or OpRebirth.setting("InboundTiles") or 450
    local angle = opts.angle or ZombRandFloat(0, math.pi * 2)
    local flight = {
        id = Flights.nextId, event = event.id, aircraft = opts.aircraft or event.aircraft,
        x = tx + math.cos(angle) * distance, y = ty + math.sin(angle) * distance,
        alt = aircraft.cruise, speed = aircraft.speed,
        target = player:getUsername(), tx = tx, ty = ty,
        state = "approach", phaseTime = 0, age = 0, workLeft = event.work or 0,
        orbit = angle, side = (ZombRand(2) == 0) and 1 or -1,
        noiseTimer = 0, attackTimer = 1, targetTimer = 0, test = opts.test or false,
        start = distance,
    }
    if opts.fixed then flight.fixedX, flight.fixedY, flight.answer = tx, ty, true end
    flight.dx, flight.dy = -math.cos(angle), -math.sin(angle)
    flight.vx, flight.vy, flight.vz = flight.dx * aircraft.speed, flight.dy * aircraft.speed, 0
    flight.v = aircraft.speed
    if opts.leader then
        -- a wingman starts in its slot beside the lead, on the same course
        local back, side, up = Flights.slot(opts.slot or 1, event.formation and event.formation.spacing or 24)
        flight.leader, flight.slotBack, flight.slotSide, flight.slotUp = opts.leader, back, side, up
        local lead = Flights.list[opts.leader]
        if lead then
            flight.x = lead.x - lead.dx * back - lead.dy * side
            flight.y = lead.y - lead.dy * back + lead.dx * side
            flight.alt = lead.alt + up
        end
    end
    -- A failure happens while the flight works near its target, so the wreck lands where players are.
    if not opts.test and not aircraft.jet and (event.work or 0) > 0 then
        local condition = math.floor(OpRebirth.clamp(OpRebirth.setting("AirframeCondition") or 2, 1, #Catalog.FAILURE))
        local chance = math.min(95, Catalog.FAILURE[condition] * (event.failure or 1))
        if ZombRandFloat(0, 100) < chance then
            flight.crashAfter = ZombRandFloat(3, event.work * 0.9)
        end
    end
    -- Some flights only look as if they are coming for you, then peel off somewhere else.
    if not opts.test and not opts.noFakeout and not event.midair and not event.ghost
       and ZombRandFloat(0, 100) < (tonumber(OpRebirth.setting("FakeoutChance")) or 0) then
        flight.fakeAt = ZombRandFloat(220, math.max(260, math.min(700, distance * 0.6)))
    end
    -- a lost crew is running dry: it comes down near the end of its search unless someone helps
    if event.lost and not opts.test then flight.crashAfter = math.max(10, (event.work or 0) - 8) end
    if opts.chase then flight.chase = opts.chase end
    -- the crew flying it (opts.crew: a particular crew, if it can still fly this)
    if OpRebirth.Story and not opts.leader and not event.ghost and not opts.midairPartner then
        flight.crew = OpRebirth.Story.assign(event, opts.crew, opts.pool)
    end
    if event.smoking then flight.smoking = true end
    if event.sputter then flight.sputter = true end
    if event.ghost then flight.ghostFailAt = ZombRandFloat(85, 155) end
    if opts.midairPartner then flight.midairPartner = opts.midairPartner end
    if not flight.fixedX and not flight.chase and not flight.leader and not opts.midairPartner then Flights.aim(flight, player) end
    -- hunted: a gunship is on this one's tail and it won't get away (test flights too: that's the show)
    if event.hunted then flight.crashAfter = ZombRandFloat(10, 22) end
    Flights.nextId = Flights.nextId + 1
    Flights.list[flight.id] = flight
    if OpRebirth.Market then OpRebirth.Market.onFlight(flight) end
    OpRebirth.log("flight " .. flight.id .. " (" .. event.id .. ") toward " .. tostring(flight.target))
    if flight.smoking then OpRebirth.broadcast("failing", {id = flight.id}) end
    -- a formation: the lead's wingmen take off with it
    if event.formation and not opts.leader then
        local f = event.formation
        flight.wings = {}
        for k = 1, ZombRand(f.count[1], f.count[2] + 1) do
            local wing = Flights.launch(event.id, {player = player, leader = flight.id, slot = k, test = opts.test,
                                                   aircraft = f.wings[ZombRand(#f.wings) + 1], angle = angle,
                                                   distance = distance, noFakeout = true})
            if wing then flight.wings[#flight.wings + 1] = wing.id end
        end
    end
    if event.midair and not opts.midairPartner then
        local cross = angle + (math.pi * 0.5) * flight.side
        local partner = Flights.launch(event.id, {player = player, aircraft = event.midair, angle = cross,
                                                  distance = distance, test = opts.test, noFakeout = true,
                                                  midairPartner = flight.id, fixed = {x = flight.tx, y = flight.ty}})
        if partner then flight.partner, partner.crashAfter = partner.id, nil end
    end
    if event.hunted then
        local hunter = Flights.launch(event.hunted, {player = player, chase = flight.id, angle = angle, test = opts.test,
                                                     distance = distance + 180, noFakeout = true})
        if hunter then flight.hunter, hunter.crashAfter = hunter.id, nil end
    end
    Flights.publish(true)
    return flight
end

--- A wingman's slot in a V: rows of two behind the lead, each row further back and further out,
-- alternating sides and stepped a little in height. Returns tiles back, tiles to the side, levels up.
function Flights.slot(k, spacing)
    local row = math.ceil(k / 2)
    local side = (k % 2 == 1) and 1 or -1
    return row * spacing * 0.9, side * row * spacing, side * 2 * row
end

--- No player within `clear` tiles of (x, y).
function Flights.clearOfPlayers(x, y, clear)
    for _, player in ipairs(OpRebirth.players()) do
        if OpRebirth.distance(x, y, player:getX(), player:getY()) < clear then return false end
    end
    return true
end

function Flights.remove(id, reason)
    local flight = Flights.list[id]
    if not flight then return end
    flight.removed = true
    Flights.list[id] = nil
    OpRebirth.broadcast("remove", {id = id})
    OpRebirth.log("flight " .. id .. " ended: " .. tostring(reason))
end

function Flights.clear()
    for id in pairs(Flights.list) do Flights.remove(id, "cleared") end
end

-- Flight dynamics. Units: tiles (about a metre) and seconds; altitude in the engine's levels.
-- Helicopters fly by tilting the rotor disc: the tilt limits every acceleration, so braking, speeding up
-- and turning all share one budget (g * tan(tilt)). The nose weathervanes into the airflow at speed and
-- is turned with the pedals when slow. Jets fly coordinated banked turns (turn rate = g * tan(bank) / v),
-- roll at a finite rate, never fly slower than their stall speed, and lose speed when they climb.
Flights.G = 9.81
Flights.HELI_TILT = math.rad(28)     -- largest rotor-disc tilt in normal flight
Flights.HELI_RESPONSE = 2.2          -- seconds to close a velocity error (pilot and rotor lag)
Flights.HELI_YAW_RATE = 0.7          -- radians per second of nose turn with the pedals
Flights.WEATHERVANE = 8              -- tiles per second above which the nose follows the airflow
Flights.VERTICAL_ACCEL = 2.5         -- levels per second squared for collective changes
Flights.JET_BANK = math.rad(60)
Flights.JET_ROLL_RATE = math.rad(90)
Flights.JET_STALL = 0.55             -- fraction of cruise speed
Flights.JET_ACCEL = 6
Flights.JET_DECEL = 9

local function wrap(a)
    while a > math.pi do a = a - 2 * math.pi end
    while a < -math.pi do a = a + 2 * math.pi end
    return a
end

--- The acceleration a helicopter can pull with its rotor tilted as far as normal flight allows.
function Flights.heliAccel()
    return Flights.G * math.tan(Flights.HELI_TILT)
end

--- Speed from which a helicopter can still stop in `distance` tiles (braking curve, with margin).
-- `speed` is the current speed: the distance covered while the crew reacts is taken off first.
function Flights.brakingSpeed(distance, speed)
    local a = Flights.heliAccel() * 0.6
    local d = math.max(0, distance - (speed or 0) * Flights.HELI_RESPONSE * 0.6)
    return math.min(math.sqrt(2 * a * d), d * 0.5)
end

local function heading(flight) return OpRebirth.atan2(flight.dy, flight.dx) end

local function turnNose(flight, wanted, rate, dt)
    local current = heading(flight)
    local step = OpRebirth.clamp(wrap(wanted - current), -rate * dt, rate * dt)
    flight.dx, flight.dy = math.cos(current + step), math.sin(current + step)
end

local function vertical(flight, wanted, maxRate, dt)
    local vz = flight.vz or 0
    local target = OpRebirth.clamp((wanted - flight.alt) / 3, -maxRate, maxRate)
    local step = Flights.VERTICAL_ACCEL * dt
    vz = vz + OpRebirth.clamp(target - vz, -step, step)
    flight.vz = vz
    flight.alt = flight.alt + vz * dt
    return vz
end

-- Helicopter: fly toward (gx, gy) at `want` tiles/s; when slow, face (fx, fy) if given.
-- Computes aerodynamic rotor-disc pitch (nose-down accelerating, nose-up flaring into LZ), roll into turns,
-- and real crosswind drift in heavy weather.
local function flyHeli(flight, gx, gy, want, altWant, fx, fy, dt)
    local wx, wy = gx - flight.x, gy - flight.y
    local length = math.sqrt(wx * wx + wy * wy)
    local tvx, tvy = 0, 0
    if length > 0.01 then tvx, tvy = wx / length * want, wy / length * want end
    local vx, vy = flight.vx or 0, flight.vy or 0
    local ax, ay = (tvx - vx) / Flights.HELI_RESPONSE, (tvy - vy) / Flights.HELI_RESPONSE
    local a, limit = math.sqrt(ax * ax + ay * ay), Flights.heliAccel()
    if a > limit then ax, ay = ax / a * limit, ay / a * limit end
    vx, vy = vx + ax * dt, vy + ay * dt
    -- Subtle crosswind drift in strong wind while airborne
    if (flight.alt or 0) > 2 then
        local wind = 0
        pcall(function() wind = getClimateManager():getWindIntensity() or 0 end)
        if wind > 0.35 then
            vx = vx + wind * 0.45 * dt
            vy = vy - wind * 0.25 * dt
        end
    end
    flight.vx, flight.vy = vx, vy
    flight.ax, flight.ay = ax, ay
    -- Aerodynamic attitude: nose pitches forward when accelerating, flares up when braking; rolls laterally into turns
    local nx, ny = flight.dx or 1, flight.dy or 0
    local fwdA = ax * nx + ay * ny
    local latA = -ax * ny + ay * nx
    local pitchWant = OpRebirth.clamp(-fwdA / math.max(limit, 0.1) * 0.42, -0.45, 0.45)
    local rollWant = OpRebirth.clamp(latA / math.max(limit, 0.1) * 0.48, -0.5, 0.5)
    flight.pitch = (flight.pitch or 0) + (pitchWant - (flight.pitch or 0)) * math.min(1, dt * 4)
    flight.roll = (flight.roll or 0) + (rollWant - (flight.roll or 0)) * math.min(1, dt * 4)
    local speed = math.sqrt(vx * vx + vy * vy)
    if speed > Flights.WEATHERVANE then
        turnNose(flight, OpRebirth.atan2(vy, vx), Flights.HELI_YAW_RATE * 1.6, dt)
    elseif fx then
        turnNose(flight, OpRebirth.atan2(fy - flight.y, fx - flight.x), Flights.HELI_YAW_RATE, dt)
    end
    vertical(flight, altWant, Flights.CLIMB_RATE, dt)
    flight.x, flight.y = flight.x + vx * dt, flight.y + vy * dt
    return speed
end

-- Jet / fixed-wing: coordinated banked turn toward (gx, gy), true energy management (diving gains speed,
-- high-G pull-out trades speed for climb, never hovers below stall).
local function flyJet(flight, aircraft, gx, gy, want, altWant, dt)
    local speed = flight.v or aircraft.speed
    local err = wrap(OpRebirth.atan2(gy - flight.y, gx - flight.x) - heading(flight))
    local maxBank = (flight.event == "airwar_jet") and math.rad(70) or Flights.JET_BANK
    local bankWant = OpRebirth.clamp(err * 1.65, -maxBank, maxBank)
    local bank = flight.bank or 0
    bank = bank + OpRebirth.clamp(bankWant - bank, -Flights.JET_ROLL_RATE * dt, Flights.JET_ROLL_RATE * dt)
    flight.bank = bank
    local turn = Flights.G * math.tan(bank) / math.max(speed, 1)
    local h = heading(flight) + turn * dt
    flight.dx, flight.dy = math.cos(h), math.sin(h)
    local vz = vertical(flight, altWant, speed * math.sin(math.rad(16)), dt)
    flight.pitch = OpRebirth.clamp(vz / math.max(speed * 0.35, 1), -0.45, 0.45)
    -- thrust toward the wanted speed, minus speed traded for climb (diving adds energy!) and turning induced drag
    local thrust = OpRebirth.clamp((want - speed) / 3, -Flights.JET_DECEL, Flights.JET_ACCEL)
    local climbLoss = Flights.G * vz / math.max(speed, 1) * 0.72
    local turnDrag = (1 / math.max(0.3, math.cos(bank)) - 1) * 4.2
    speed = speed + (thrust - climbLoss - turnDrag) * dt
    speed = OpRebirth.clamp(speed, aircraft.speed * Flights.JET_STALL, aircraft.speed * 1.35)
    flight.v = speed
    flight.vx, flight.vy = flight.dx * speed, flight.dy * speed
    flight.x, flight.y = flight.x + flight.vx * dt, flight.y + flight.vy * dt
    return speed
end

Flights.BURST_GAP = 0.45   -- seconds between bursts of fire when aircraft fight each other

--- Two aircraft fighting (flight.duel = {with, range, after, kill, near, far}): bursts of fire while
-- the other is in range (with `near`, only while a player is that close), then after `after` seconds
-- `kill` goes down. A helicopter falls there; a jet, with `far`, trails away and goes down that far
-- from everyone.
local function fight(flight, dt)
    local d = flight.duel
    local other = Flights.list[d.with]
    if not other or other.state == "falling" or other.farCrash then
        flight.duel = nil
        return nil
    end
    if OpRebirth.distance(flight.x, flight.y, other.x, other.y) > d.range then return nil end
    if d.near and Flights.clearOfPlayers(flight.x, flight.y, d.near) then return nil end
    d.gap = (d.gap or 0) - dt
    if d.gap <= 0 then
        d.gap = Flights.BURST_GAP
        local own = Catalog.aircraft(flight.aircraft)
        OpRebirth.broadcast("burst", {x = flight.x, y = flight.y, tx = other.x, ty = other.y, jet = own and own.jet or nil})
    end
    if d.flares then
        d.flareGap = (d.flareGap or 1.4) - dt
        if d.flareGap <= 0 then
            d.flareGap = ZombRandFloat(2.2, 4.0)
            OpRebirth.broadcast("flares", {x = other.x, y = other.y, z = other.alt, dx = other.dx, dy = other.dy})
        end
    end
    d.after = (d.after or 0) - dt
    if d.after > 0 then return nil end
    flight.duel = nil
    local loser = Flights.list[d.kill]
    if not loser or loser.state == "falling" then return nil end
    local craft = Catalog.aircraft(loser.aircraft)
    if d.far and craft and craft.jet then
        loser.farCrash = d.far
        OpRebirth.broadcast("failing", {id = loser.id})
    else
        loser.combatKill = true
        Flights.fail(loser)
    end
    return loser
end
Flights.fight = fight

local function enter(flight, state)
    flight.state = state
    flight.phaseTime = 0
end

--- The crew speaks once as they start working: every client near the flight shows the same line,
-- with the crew's callsign. Crews in a story moment say that instead of their usual lines (`a1` fills
-- the name in a line: the crew being searched for, or avenged).
function Flights.call(flight, event)
    if flight.raid and OpRebirth.Raids and OpRebirth.Raids.call(flight, event) then return 1 end
    local key, count, a1 = event.id, event.calls or 0, nil
    if flight.avenging then key, count, a1 = "revenge", Catalog.STORY_CALLS.revenge, flight.avenging
    elseif flight.comeback then key, count = "comeback", Catalog.STORY_CALLS.comeback
    elseif flight.saved then key, count = "lostsaved", Catalog.STORY_CALLS.lostsaved
    elseif flight.searchFor then a1 = flight.searchFor
    elseif flight.answer and not event.hostile then key, count = "flare", Catalog.FLARE_CALLS end
    if count <= 0 then return nil end
    local line = ZombRand(count) + 1
    OpRebirth.broadcast("call", {id = flight.id, e = key, n = line, x = flight.x, y = flight.y, c = flight.crew, a1 = a1})
    return line
end

--- A crew going down calls it in.
function Flights.mayday(flight)
    local line = ZombRand(Catalog.MAYDAY_CALLS) + 1
    OpRebirth.broadcast("call", {id = flight.id, e = "mayday", n = line, x = flight.x, y = flight.y, c = flight.crew})
    return line
end

--- The aircraft starts to fall: tell the clients and let the crew call it in (unless silent).
-- Non-combat mechanical failures have a 40% chance of entering a forward-gliding autorotation instead of a spinout.
function Flights.fail(flight, silent)
    if not flight or flight.crashed or flight.removed or flight.state == "falling" then return end
    flight.crashAfter = nil
    flight.ghostFailAt = nil
    flight.duel = nil
    flight.farCrash = nil
    local craft = Catalog.aircraft(flight.aircraft)
    if not flight.shotDown and not flight.combatKill and not (craft and craft.jet) and ZombRand(100) < 40 then
        flight.failKind = "autorotate"
    else
        flight.failKind = "spin"
    end
    -- Clamp vertical velocity downward immediately so a climbing jet/heli never rises after failing
    flight.vz = math.min(flight.vz or 0, -2.5)
    enter(flight, "falling")
    OpRebirth.broadcast("failing", {id = flight.id})
    if not silent then Flights.mayday(flight) end
end

--- Two converging aircraft collide in mid-air: bright flash, partner peels off smoking, lead spirals
-- down leaving a burning debris trail.
function Flights.collide(flight, partner)
    if not flight or flight.crashed or flight.removed or flight.state == "falling" then return end
    local mx, my = flight.x, flight.y
    if partner then
        mx, my = (flight.x + partner.x) * 0.5, (flight.y + partner.y) * 0.5
        partner.midairPartner, partner.smoking = nil, true
        OpRebirth.broadcast("failing", {id = partner.id})
        local h = heading(partner) + math.rad(55) * (partner.side or 1)
        enter(partner, "leave")
        partner.exitX, partner.exitY = math.cos(h), math.sin(h)
    end
    flight.partner = nil
    flight.debrisTrail = true
    flight.trailTimer = 0.5
    OpRebirth.broadcast("midair_flash", {x = mx, y = my})
    Flights.fail(flight)
end

Flights.SHOT_RANGE = 220     -- tiles; hits from further away than this are not believed
Flights.SHOT_GAP_MS = 120    -- the fastest a single player's hits count

--- A player's bullet hits a flight. Only crews with armor (hostile aircraft) can be shot down. The crew
-- turns on whoever is shooting; at half its armor the aircraft is smoking (its marker blinks), and at
-- full it goes down. Returns true when the hit counted.
--- A crew taking fire it can't answer breaks off: it stops working and leaves.
function Flights.breakOff(flight)
    if flight.state == "work" then flight.workLeft = 0
    elseif flight.state == "approach" then
        enter(flight, "leave")
        flight.exitX, flight.exitY = flight.dx, flight.dy
    end
end

function Flights.hit(id, player, power)
    local flight = Flights.list[id]
    local event = flight and Catalog.event(flight.event)
    if not event or flight.state == "falling" then return false end
    if player and OpRebirth.distance(player:getX(), player:getY(), flight.x, flight.y) > Flights.SHOT_RANGE then return false end
    -- the crew knows who's shooting at it, whether or not the round can bring it down
    local side = player and OpRebirth.Sides and OpRebirth.Sides.firedAt(flight, player)
    if not (event.armor and OpRebirth.setting("ShootDown")) then
        OpRebirth.broadcast("hitfx", {id = flight.id, x = flight.x, y = flight.y, z = flight.alt, dmg = 1, max = 10})
        if side and not event.hostile then
            OpRebirth.broadcast("call", {id = flight.id, e = "firedat", n = ZombRand(Catalog.FIRED_CALLS) + 1, x = flight.x,
                                         y = flight.y, c = flight.crew, to = player:getUsername()})
            if not flight.wing and not flight.leader then Flights.breakOff(flight) end
        end
        return false
    end
    if player then
        local name = player:getUsername()
        local now = OpRebirth.nowMs()
        flight.lastHits = flight.lastHits or {}
        if flight.lastHits[name] and now - flight.lastHits[name] < Flights.SHOT_GAP_MS then return false end
        flight.lastHits[name] = now
        if not flight.chase then flight.target, flight.ox, flight.oy = name, 0, 0 end
    end
    local damage = OpRebirth.clamp(tonumber(power) or 1, 0.5, 2.5)
    if flight.landed then damage = damage * Catalog.RAIDS.groundDamage end   -- a sitting target
    flight.damage = (flight.damage or 0) + damage
    OpRebirth.broadcast("hitfx", {id = flight.id, x = flight.x, y = flight.y, z = flight.alt,
                                  dmg = flight.damage, max = event.armor})
    if not flight.damaged and flight.damage >= event.armor * 0.3 then flight.damaged = true end
    if not flight.smoking and flight.damage >= event.armor * 0.5 then
        flight.smoking = true
        OpRebirth.broadcast("failing", {id = flight.id})
    end
    if flight.damage >= event.armor then
        flight.shotDown = true
        flight.shotBy = player and player:getUsername() or nil
        if OpRebirth.Sides and flight.shotBy then OpRebirth.Sides.downed(flight, flight.shotBy) end
        if OpRebirth.ALife and player then pcall(OpRebirth.ALife.downed, flight, player) end
        Flights.fail(flight)
        OpRebirth.log("flight " .. flight.id .. " shot down by " .. tostring(player and player:getUsername()))
    end
    return true
end

--- Pick the spot near the player this flight works over, from the zombie heat map (Catalog.AIM).
-- The choice is kept as an offset from the player, so it moves with them between looks.
function Flights.aim(flight, player)
    local aim = Catalog.AIM[flight.event]
    flight.ox, flight.oy = 0, 0
    flight.heatTimer = Flights.HEAT_INTERVAL
    if not aim or not player then return end
    local px, py = player:getX(), player:getY()
    local x, y
    if aim.kind == "strike" then
        local best = nil
        for _, bin in ipairs(Heat.sample(px, py, aim.reach)) do
            if bin.count >= (aim.least or 5) and (not best or bin.count > best.count)
               and Flights.clearOfPlayers(bin.x, bin.y, aim.clear or 40) and not Flights.taken(flight, bin, aim.spread) then
                best = bin
            end
        end
        flight.noBombs = best == nil
        if best then flight.ox, flight.oy = (best.cx or best.x) - px, (best.cy or best.y) - py end
        return
    elseif aim.kind == "fire" then
        local Actions = OpRebirth.Actions
        local bestX, bestY, bestD = nil, nil, math.huge
        if not flight.fireScanned then
            flight.fireScanned = true
            local reach = math.min(aim.reach or 48, 48)
            for dx = -reach, reach, 6 do
                for dy = -reach, reach, 6 do
                    local sq = Actions and Actions.square(px + dx, py + dy)
                    if sq and Actions.isBurning(sq) then
                        local d = dx * dx + dy * dy
                        if d < bestD then bestX, bestY, bestD = sq:getX() + 0.5, sq:getY() + 0.5, d end
                    end
                end
            end
        end
        if bestX then x, y = bestX, bestY
        else x, y = Heat.hottest(px, py, aim.reach, 3) end
    elseif aim.kind == "horde" then
        x, y = Heat.hottest(px, py, aim.reach, 3)
    else
        x, y = Heat.quietest(px, py, aim.reach)
    end
    if x then flight.ox, flight.oy = x - px, y - py end
end

--- Another flight of the same event already aims within `spread` tiles of this crowd.
function Flights.taken(flight, bin, spread)
    if not spread then return false end
    local bx, by = bin.cx or bin.x, bin.cy or bin.y
    for _, other in pairs(Flights.list) do
        if other ~= flight and other.event == flight.event and other.tx
           and OpRebirth.distance(other.tx, other.ty, bx, by) < spread then return true end
    end
    return false
end

local function refreshTarget(flight, dt)
    flight.targetTimer = flight.targetTimer - dt
    if flight.targetTimer > 0 then return end
    flight.targetTimer = 1
    if flight.fixedX then return end   -- answering a flare: work over the spot it was fired from
    if flight.chase then
        local prey = Flights.list[flight.chase]
        if prey and prey.state ~= "falling" then
            flight.tx, flight.ty = prey.x, prey.y
            return
        end
        flight.chase, flight.ox, flight.oy = nil, 0, 0   -- the prey is down: now the crew looks for players
    end
    local player = OpRebirth.findPlayer(flight.target)
    if not player then return end
    flight.heatTimer = (flight.heatTimer or 0) - 1
    if flight.heatTimer <= 0 and flight.state ~= "leave" then Flights.aim(flight, player) end
    flight.tx, flight.ty = player:getX() + (flight.ox or 0), player:getY() + (flight.oy or 0)
end

local function workSpot(flight, event)
    local pattern = flight.pattern or event.pattern
    if pattern == "orbit" or pattern == "strafe" then
        return flight.tx + math.cos(flight.orbit) * event.radius, flight.ty + math.sin(flight.orbit) * event.radius
    end
    if pattern == "land" and flight.lzX then return flight.tx, flight.ty end
    if event.panicHover then
        local t = flight.phaseTime or 0
        return flight.tx + math.sin(t * 1.7) * 9, flight.ty + math.cos(t * 1.3) * 9
    end
    -- hover and drop: hold a few tiles off the target, not right on top of it
    return flight.tx + 6 * flight.side, flight.ty + 4
end

local function makeNoise(flight, event, aircraft, dt)
    flight.noiseTimer = flight.noiseTimer - dt
    if flight.noiseTimer > 0 then return end
    flight.noiseTimer = Flights.NOISE_INTERVAL
    if OpRebirth.distance(flight.x, flight.y, flight.tx, flight.ty) > Flights.NOISE_RANGE then return end
    local level = math.floor(OpRebirth.clamp(OpRebirth.setting("RotorNoise") or 3, 1, #Catalog.NOISE))
    local scale = Catalog.NOISE[level]
    if scale <= 0 then return end
    local radius = math.floor((aircraft.jet and 120 or 70) * scale * (event.noiseBoost or 1))
    if radius <= 0 then return end
    if type(addSound) == "function" then
        addSound(nil, math.floor(flight.x), math.floor(flight.y), 0, radius, 100)
    end
end

--- Speed for circling at the event's radius: the turn needs v^2 / r of sideways pull, which the
-- rotor tilt limits (a tight circle is flown slowly, as real crews do).
function Flights.orbitSpeed(event, cruise)
    local radius = math.max(event.radius or 0, 5)
    return math.min(cruise * 0.55, math.sqrt(Flights.heliAccel() * 0.8 * radius))
end

function Flights.night()
    local hour = OpRebirth.hourOfDay()
    return hour >= Flights.NIGHT[1] or hour < Flights.NIGHT[2]
end

--- A landing flight looks for clear ground near its target once it is close; the spot then stays
-- fixed, so it sets down there even if the player walks off.
local function findLandingZone(flight, event, dt)
    if flight.lzX then return true end
    flight.lzTimer = (flight.lzTimer or 0) - dt
    if flight.lzTimer > 0 then return false end
    flight.lzTimer = 1
    local x, y = OpRebirth.Actions.landingZone(flight.tx, flight.ty, event.reach or 30)
    if not x then return false end
    flight.lzX, flight.lzY = x, y
    flight.fixedX, flight.fixedY, flight.tx, flight.ty = x, y, x, y
    return true
end

--- Is a player standing outdoors and moving, or driving with headlights on?
function Flights.isExposed(player)
    if not player or player:isDead() then return false end
    local outside = false
    pcall(function()
        local sq = player:getCurrentSquare()
        outside = sq ~= nil and sq:isOutside()
    end)
    if not outside then return false end
    local moving = false
    pcall(function() moving = player:isPlayerMoving() == true end)
    if moving then return true end
    local headlights = false
    pcall(function()
        local v = player:getVehicle()
        headlights = v ~= nil and v:getHeadlightsOn() == true
    end)
    return headlights
end

--- Nearest exposed player inside the searchlight's patrol area, or nil.
function Flights.exposedPlayer(flight, event)
    local reach = (event.radius or 28) + 22
    local best, bestD = nil, reach
    for _, player in ipairs(OpRebirth.players()) do
        if Flights.isExposed(player) then
            local d = OpRebirth.distance(player:getX(), player:getY(), flight.tx, flight.ty)
            if d <= bestD then best, bestD = player, d end
        end
    end
    return best
end

--- Searchlight: at night the beam sweeps the ground around the target in a slow, wandering pattern,
-- lights it up on every client, and the dead come to look. Flights with `lockOn` track exposed moving
-- players or lit vehicles and crank up the noise until they duck inside or freeze.
local function sweepBeam(flight, event, distance, dt)
    if not (event.searchlight and flight.state ~= "falling" and distance < Flights.BEAM_RANGE and Flights.night()) then
        flight.bx, flight.by, flight.beamLock = nil, nil, nil
        return
    end
    local locked = false
    if event.lockOn and OpRebirth.setting("SearchlightLock") ~= false then
        local seen = Flights.exposedPlayer(flight, event)
        if seen then
            local who = seen:getUsername()
            if flight.beamLock ~= who then
                flight.beamLock = who
                if not flight.spotCalled then
                    flight.spotCalled = true
                    OpRebirth.broadcast("call", {id = flight.id, e = "manhunt_spot",
                                                 n = ZombRand(Catalog.MANHUNT_SPOT_CALLS or 2) + 1,
                                                 x = flight.x, y = flight.y, c = flight.crew})
                end
            end
            flight.beamLost = 2.5
            flight.bx = (flight.bx or seen:getX()) + (seen:getX() - (flight.bx or seen:getX())) * math.min(1, dt * 4)
            flight.by = (flight.by or seen:getY()) + (seen:getY() - (flight.by or seen:getY())) * math.min(1, dt * 4)
            locked = true
        elseif flight.beamLock then
            flight.beamLost = (flight.beamLost or 0) - dt
            if flight.beamLost <= 0 then flight.beamLock = nil end
        end
    end
    if not locked then
        flight.beamT = (flight.beamT or (flight.leader and 4.2 or ZombRandFloat(0, 20))) + dt
        local t, r = flight.beamT, math.max(10, (event.radius or 20) * 0.7)
        if event.panicHover then t = t * 1.9 end
        flight.bx = flight.tx + math.cos(t * 0.17) * r + math.sin(t * 0.43) * r * 0.35
        flight.by = flight.ty + math.sin(t * 0.13) * r + math.cos(t * 0.34) * r * 0.35
    end
    flight.beamNoise = (flight.beamNoise or 0) - dt
    if flight.beamNoise <= 0 then
        flight.beamNoise = 3
        if type(addSound) == "function" then
            addSound(nil, math.floor(flight.bx), math.floor(flight.by), 0,
                     locked and Flights.BEAM_LOCK_NOISE or Flights.BEAM_NOISE, locked and 75 or 40)
        end
    end
end

--- Fire a burst along a low pass (used by convoy leads and gunship wingmen).
local function strafeAlongPass(flight, event, distance, dt)
    if not (event.strafePass and event.attack and distance < 120) then return end
    flight.attackTimer = (flight.attackTimer or 0.5) - dt
    if flight.attackTimer > 0 then return end
    flight.attackTimer = event.attack.interval
    local gx = flight.x + flight.dx * 12 + ZombRandFloat(-6, 6)
    local gy = flight.y + flight.dy * 12 + ZombRandFloat(-6, 6)
    OpRebirth.broadcast("volley", {id = flight.id, x = gx, y = gy, range = event.attack.range,
                                   hit = event.attack.hit, players = false,
                                   ax = flight.x, ay = flight.y, az = flight.alt})
end

--- A wingman holds its slot: it aims at a point ahead of the slot along the lead's course, speeding up
-- when it lags behind the slot and easing off when it gets ahead.
Flights.WING_GAIN = 0.6
local function flyWing(flight, lead, event, dt)
    local fx, fy = lead.dx, lead.dy
    local v = math.sqrt((lead.vx or 0) * (lead.vx or 0) + (lead.vy or 0) * (lead.vy or 0))
    if v > 5 then fx, fy = lead.vx / v, lead.vy / v end
    local sx = lead.x - fx * flight.slotBack - fy * flight.slotSide
    local sy = lead.y - fy * flight.slotBack + fx * flight.slotSide
    local along = (sx - flight.x) * fx + (sy - flight.y) * fy   -- how far the slot is ahead of us
    local want = math.max(0, (lead.speedNow or v) + OpRebirth.clamp(along * Flights.WING_GAIN, -12, 18))
    flight.tx, flight.ty = lead.tx, lead.ty
    if flight.state ~= lead.state then
        flight.state = lead.state   -- markers and radio follow the lead
        flight.exitX, flight.exitY = lead.exitX, lead.exitY
    end
    flight.speedNow = flyHeli(flight, sx + fx * 40, sy + fy * 40, want, lead.alt + flight.slotUp, nil, nil, dt)
    if flight.alt < 0 then flight.alt, flight.vz = 0, 0 end
    local distance = OpRebirth.distance(flight.x, flight.y, flight.tx, flight.ty)
    if event then
        sweepBeam(flight, event, distance, dt)
        strafeAlongPass(flight, event, distance, dt)
    end
end

--- Illumination: a crew working at night pops a parachute flare over its target now and then. It
-- drifts down burning white and lights up the ground under it on every client.
Flights.ILLUM_INTERVAL = 22   -- seconds between one crew's flares
Flights.ILLUM_SECONDS = 45    -- how long a flare burns on its way down
local function dropIllum(flight, event, dt)
    if not (event.illum and flight.state == "work" and Flights.night()) then return end
    if OpRebirth.setting("IllumFlares") == false then return end
    flight.illumTimer = (flight.illumTimer or 4) - dt
    if flight.illumTimer > 0 then return end
    flight.illumTimer = Flights.ILLUM_INTERVAL
    OpRebirth.broadcast("illum", {x = flight.tx + ZombRandFloat(-12, 12), y = flight.ty + ZombRandFloat(-12, 12),
                                  z = flight.alt, seconds = Flights.ILLUM_SECONDS})
end

local function update(flight, dt)
    local event = Catalog.event(flight.event)
    local aircraft = Catalog.aircraft(flight.aircraft)
    flight.age = flight.age + dt
    flight.phaseTime = flight.phaseTime + dt
    if flight.age > Flights.MAX_AGE then return "too old" end
    -- hit in a fight: it flies on out of sight and comes down far from everyone
    if flight.farCrash and Flights.clearOfPlayers(flight.x, flight.y, flight.farCrash) then return "downfar" end
    local cruise = aircraft.speed
    -- what the crew wants this second: a point to fly to, a speed, a height and (when slow) a facing
    local gx, gy, want, altWant, fx, fy = flight.tx, flight.ty, cruise, aircraft.cruise, nil, nil
    if event.altitude and not aircraft.jet then altWant = event.altitude end

    if flight.leader and flight.state ~= "falling" then
        local lead = Flights.list[flight.leader]
        if lead and lead.state ~= "falling" then
            flyWing(flight, lead, event, dt)
            return nil
        end
        -- the lead is gone: break off and carry on along the course
        flight.leader = nil
        if flight.state ~= "leave" then
            enter(flight, "leave")
            flight.exitX, flight.exitY = flight.dx, flight.dy
        end
    end

    if flight.state ~= "falling" then refreshTarget(flight, dt) end
    -- If target drifted into a Vehicle Interior or player No-Fly Zone, peel off safely
    if OpRebirth.NoFly and not flight.test and not flight.allowNoFly
       and (flight.state == "approach" or flight.state == "work")
       and OpRebirth.NoFly.contains(flight.tx, flight.ty, 0) then
        enter(flight, "leave")
        flight.exitX, flight.exitY = flight.dx, flight.dy
    end
    -- Low-fuel lost / straggler crews can divert onto a nearby player LZ that has fuel cans on the pad!
    if OpRebirth.LZ and OpRebirth.LZ.tryEmergencyDivert
       and (flight.state == "approach" or flight.state == "work")
       and not flight.saved and not flight.lzDiverted and not flight.crashed then
        OpRebirth.LZ.tryEmergencyDivert(flight, event)
    end
    if flight.raid and OpRebirth.Raids then OpRebirth.Raids.update(flight, event, dt) end
    local distance = OpRebirth.distance(flight.x, flight.y, flight.tx, flight.ty)
    -- a flight can change what it does (a lost crew talked down by a flare lands instead of circling)
    local pattern = flight.pattern or event.pattern
    local orbiting = pattern == "orbit" or pattern == "strafe"

    if pattern == "land" and flight.state ~= "leave" and flight.state ~= "falling" and distance < Flights.LZ_SEARCH then
        findLandingZone(flight, event, dt)
        distance = OpRebirth.distance(flight.x, flight.y, flight.tx, flight.ty)
    end

    if flight.state == "approach" then
        local arrive = orbiting and event.radius + 8 or 18
        if not aircraft.jet and not orbiting and pattern ~= "pass" then
            -- slow down on the way in so the helicopter arrives at a hover instead of overshooting
            local px, py = workSpot(flight, event)
            gx, gy = px, py
            want = math.min(cruise, Flights.brakingSpeed(OpRebirth.distance(flight.x, flight.y, px, py), flight.speedNow) + 2)
        elseif orbiting then
            want = math.min(cruise, math.max(Flights.orbitSpeed(event, cruise), Flights.brakingSpeed(distance - event.radius, flight.speedNow)))
        end
        if flight.fakeAt and distance < flight.fakeAt then
            -- fakeout: bank away 60-120 degrees and head off without ever arriving
            local turn = math.rad(ZombRandFloat(60, 120)) * ((ZombRand(2) == 0) and 1 or -1)
            local h = heading(flight) + turn
            enter(flight, "leave")
            flight.fakeout, flight.fakeAt = true, nil
            flight.exitX, flight.exitY = math.cos(h), math.sin(h)
        elseif pattern == "pass" then
            if not flight.called and not flight.midairPartner and distance < 120 then
                flight.called = true
                Flights.call(flight, event)
            end
            if event.midair and flight.partner then
                local partner = Flights.list[flight.partner]
                if partner and partner.state ~= "falling"
                   and ((distance < 75 and OpRebirth.distance(flight.x, flight.y, partner.x, partner.y) < 34)
                        or distance < 22) then
                    Flights.collide(flight, partner)
                    return nil
                end
            end
            if event.waterDrop and not flight.waterDropped and distance < 34 then
                flight.waterDropped = true
                OpRebirth.Actions.waterDrop(flight, event)
            end
            if event.spray and not flight.sprayed and distance < 45 then
                flight.sprayed = true
                OpRebirth.Actions.spray(flight, event)
            end
            if event.smuggler and not flight.smuggled and distance < 34 then
                flight.smuggled = true
                OpRebirth.Actions.smuggleDrop(flight, event)
            end
            if event.sonicBoom and not flight.boomed and distance < 85 then
                flight.boomed = true
                OpRebirth.Actions.sonicBoom(flight, event)
            end
            if event.jettison and distance < 85 and (flight.jettisoned or 0) < event.jettison.count then
                local since = flight.lastJettisonX and OpRebirth.distance(flight.x, flight.y, flight.lastJettisonX, flight.lastJettisonY) or math.huge
                if since >= event.jettison.spacing then
                    flight.jettisoned = (flight.jettisoned or 0) + 1
                    flight.lastJettisonX, flight.lastJettisonY = flight.x, flight.y
                    OpRebirth.Actions.jettisonOne(flight, event, flight.jettisoned)
                end
            end
            strafeAlongPass(flight, event, distance, dt)
            local bombs = event.bombs
            if bombs and not flight.bombed and distance < (flight.speedNow or cruise) * bombs.delay + 10 then
                flight.bombed = true
                -- last look before release: never drop on players who have walked under the strike
                local aim = Catalog.AIM[event.id]
                if not flight.noBombs and Flights.clearOfPlayers(flight.tx, flight.ty, (aim and aim.clear or 40) * 0.5) then
                    OpRebirth.Actions.bomb(flight, event)
                end
            end
            local gr = event.gunRun
            if gr and not flight.gunRan and distance < (flight.speedNow or cruise) * (gr.delay or 0.7) + 15 then
                flight.gunRan = true
                local aim = Catalog.AIM[event.id]
                if not flight.noBombs and Flights.clearOfPlayers(flight.tx, flight.ty, (aim and aim.clear or 35) * 0.6) then
                    OpRebirth.Actions.gunRun(flight, event)
                end
            end
            if distance < 25 then enter(flight, "leave"); flight.exitX, flight.exitY = flight.dx, flight.dy end
        elseif distance < arrive then
            enter(flight, "work")
            if not flight.saved then Flights.call(flight, event) end   -- a saved crew already spoke
            if OpRebirth.Signals then OpRebirth.Signals.onWork(flight, event) end
            if flight.raid and OpRebirth.Raids then OpRebirth.Raids.onWork(flight, event) end
        end
    elseif flight.state == "work" then
        if orbiting then
            -- aim a little ahead around the circle, at the speed the circle allows
            local around = OpRebirth.atan2(flight.y - flight.ty, flight.x - flight.tx)
            flight.orbit = around
            local lead = around + flight.side * 0.55
            local r = event.radius
            if event.erratic then r = math.max(12, r + math.sin(flight.phaseTime * 1.4) * 14) end
            gx, gy = flight.tx + math.cos(lead) * r, flight.ty + math.sin(lead) * r
            want = Flights.orbitSpeed(event, cruise)
            altWant = event.altitude or ((aircraft.cruise + aircraft.low) / 2)
            if event.erratic then altWant = math.max(18, altWant + math.sin(flight.phaseTime * 1.9) * 8) end
        else
            local px, py = workSpot(flight, event)
            gx, gy = px, py
            local spot = OpRebirth.distance(flight.x, flight.y, px, py)
            want = math.min(cruise * 0.4, Flights.brakingSpeed(spot, flight.speedNow))
            altWant, fx, fy = aircraft.low, flight.tx, flight.ty
            if pattern == "land" and flight.lzX then
                -- settle straight down once over the spot; the clock only runs on the ground
                fx, fy = nil, nil
                if spot < 3 and (flight.speedNow or 0) < 2.5 then altWant = 0 end
                if flight.alt <= 0.4 and spot < 4 then
                    if not flight.landed then
                        flight.landed = true
                        if OpRebirth.Rescue then OpRebirth.Rescue.touchdown(flight, event) end
                        if flight.raid and OpRebirth.Raids then OpRebirth.Raids.touchdown(flight, event) end
                        if (flight.lzOrder or flight.refuelSide or flight.lzAid or flight.lzDiverted) and OpRebirth.LZ then OpRebirth.LZ.touchdown(flight) end
                        if flight.squad and OpRebirth.ALife then pcall(OpRebirth.ALife.touchdown, flight) end
                    end
                    altWant, want = 0, 0
                end
            end
        end
        if not (pattern == "land" and flight.lzX and not flight.landed) then flight.workLeft = flight.workLeft - dt end
        -- a rescue crew that finds nowhere to set down gives up after a short look
        if event.rescue and not flight.lzX and flight.phaseTime > 20 then flight.workLeft = 0 end
        if pattern == "drop" and not flight.dropped and flight.workLeft <= (event.work or 0) * 0.5 then
            flight.dropped = true
            OpRebirth.Actions.drop(flight, event)
        end
        if event.tossInterval then
            flight.tossTimer = (flight.tossTimer or 6) - dt
            if flight.tossTimer <= 0 then
                flight.tossTimer = event.tossInterval
                OpRebirth.Actions.tossJunk(flight, event)
            end
        end
        if event.spotter then
            flight.flashTimer = (flight.flashTimer or 5) - dt
            if flight.flashTimer <= 0 then
                flight.flashTimer = 9
                OpRebirth.broadcast("flash", {x = flight.tx + ZombRandFloat(-15, 15),
                                              y = flight.ty + ZombRandFloat(-15, 15), seconds = 0.6})
            end
        end
        if event.attack then
            flight.attackTimer = flight.attackTimer - dt
            if flight.attackTimer <= 0 then
                flight.attackTimer = event.attack.interval
                OpRebirth.Actions.volley(flight, event)
            end
        end
        if flight.workLeft <= 0 then
            if event.panicHover and not flight.spilled then
                flight.spilled = true
                OpRebirth.Actions.spill(flight, event)
            end
            if event.spotter and not flight.spotted then
                flight.spotted = true
                OpRebirth.Actions.spotterReport(flight, event)
            end
            enter(flight, "leave")
            flight.exitX, flight.exitY = flight.dx, flight.dy
            if flight.landed then flight.liftoff, flight.landed = true, false end
        end
    elseif flight.state == "leave" then
        if event.jettison and (flight.jettisoned or 0) < event.jettison.count then
            local since = flight.lastJettisonX and OpRebirth.distance(flight.x, flight.y, flight.lastJettisonX, flight.lastJettisonY) or math.huge
            if since >= event.jettison.spacing then
                flight.jettisoned = (flight.jettisoned or 0) + 1
                flight.lastJettisonX, flight.lastJettisonY = flight.x, flight.y
                OpRebirth.Actions.jettisonOne(flight, event, flight.jettisoned)
            end
        end
        strafeAlongPass(flight, event, distance, dt)
        if event.ghost and not flight.crashed and distance >= (flight.ghostFailAt or 110)
           and Flights.clearOfPlayers(flight.x, flight.y, 18)
           and not (OpRebirth.NoFly and OpRebirth.NoFly.contains(flight.x, flight.y, 0)) then
            Flights.fail(flight, true)   -- dead pilot: fuel runs dry with no mayday call
            return nil
        end
        -- climb away along the way out, accelerating to a little over cruise (jets pull up into a high-G climb-out)
        local ex, ey = flight.exitX or flight.dx, flight.exitY or flight.dy
        gx, gy = flight.x + ex * 400, flight.y + ey * 400
        want = cruise * 1.1
        if aircraft.jet and (event.gunRun or event.bombs) then altWant = aircraft.cruise + 45 end
        -- off the ground: lift clear of trees and roofs before going forward
        if flight.liftoff and flight.alt < aircraft.low * 0.6 then want = 1.5 end
        -- fly on until it is lost in the distance; the renderer fades it out on the way
        local vanish = aircraft.jet and Flights.JET_VANISH or Flights.VANISH
        if distance > math.max(flight.start + 60, vanish) then return "left" end
    elseif flight.state == "falling" then
        if flight.failKind == "autorotate" then
            -- engine-out autorotation: holds forward glide without violent yaw spinout, steep steady sink
            local drag = math.max(0, 1 - 0.14 * dt)
            flight.vx, flight.vy = (flight.vx or 0) * drag, (flight.vy or 0) * drag
            flight.vz = math.max(-9, (flight.vz or -2) - 2.2 * dt)
            flight.pitch = -0.22
        else
            -- tail rotor gone: the airframe spins up, forward speed bleeds off, the sink rate builds
            flight.spin = math.min(3, (flight.spin or 0.4) + 0.8 * dt)
            local h = heading(flight) + flight.spin * dt
            flight.dx, flight.dy = math.cos(h), math.sin(h)
            local drag = math.max(0, 1 - 0.35 * dt)
            flight.vx, flight.vy = (flight.vx or 0) * drag, (flight.vy or 0) * drag
            flight.vz = math.max(-12, math.min(-2.0, (flight.vz or -2.5) - 4 * dt))
        end
        flight.alt = flight.alt + flight.vz * dt
        flight.x, flight.y = flight.x + flight.vx * dt, flight.y + flight.vy * dt
        flight.speedNow = math.sqrt(flight.vx * flight.vx + flight.vy * flight.vy)
        if flight.debrisTrail and flight.alt > 2 then
            flight.trailTimer = (flight.trailTimer or 0.7) - dt
            if flight.trailTimer <= 0 then
                flight.trailTimer = 0.7
                OpRebirth.Actions.debrisPiece(flight)
            end
        end
        if flight.alt <= 0 then
            flight.alt = 0
            OpRebirth.Actions.crash(flight, event)
            return "crashed"
        end
        return nil
    end

    if flight.crashAfter and flight.state == "work" and not flight.landed then
        flight.crashAfter = flight.crashAfter - dt
        if flight.crashAfter <= 0 then Flights.fail(flight) end
    end
    if flight.duel then fight(flight, dt) end

    makeNoise(flight, event, aircraft, dt)
    sweepBeam(flight, event, distance, dt)
    dropIllum(flight, event, dt)
    if aircraft.jet then
        flight.speedNow = flyJet(flight, aircraft, gx, gy, want, altWant, dt)
    else
        flight.speedNow = flyHeli(flight, gx, gy, want, altWant, fx, fy, dt)
        if flight.alt < 0 then flight.alt, flight.vz = 0, 0 end   -- skids on the ground
    end
    return nil
end

--- A lost crew circling within sight of (x, y), still in the air and not yet helped.
Flights.LOST_SEES = 500
function Flights.findLost(x, y)
    for _, flight in pairs(Flights.list) do
        if flight.event == "lost" and not flight.saved and (flight.state == "approach" or flight.state == "work")
           and OpRebirth.distance(flight.x, flight.y, x, y) < Flights.LOST_SEES then return flight end
    end
    return nil
end

--- Someone fired a flare for a lost crew: it comes down by the flare instead of running dry.
function Flights.saveLost(flight, x, y, player)
    flight.saved, flight.crashAfter, flight.pattern = true, nil, "land"
    flight.fixedX, flight.fixedY, flight.tx, flight.ty, flight.lzX, flight.lzY = x, y, x, y, nil, nil
    flight.workLeft = 35
    enter(flight, "approach")
    Flights.call(flight, Catalog.event(flight.event))
    if OpRebirth.Story and not flight.test then OpRebirth.Story.log("saved", {c = flight.crew, x = x, y = y}) end
    if OpRebirth.Sides and player then OpRebirth.Sides.saved(flight, player) end
    OpRebirth.log("flight " .. flight.id .. " (lost) saw a flare and is coming down at " .. math.floor(x) .. "," .. math.floor(y))
    return flight
end

function Flights.snapshot(flight)
    local bk = flight.bank or flight.roll
    local pt = flight.pitch
    return {id = flight.id, e = flight.event, a = flight.aircraft, x = flight.x, y = flight.y, z = flight.alt,
            dx = flight.dx, dy = flight.dy, s = flight.speedNow or 0, st = flight.state,
            vx = flight.vx or 0, vy = flight.vy or 0, bx = flight.bx, by = flight.by, ld = flight.landed or nil,
            w = flight.leader and 1 or nil, c = flight.crew, sp = flight.sputter or nil,
            dm = flight.damaged or nil, bl = (flight.beamLock ~= nil) or nil,
            bk = bk and (math.floor(bk * 100 + 0.5) / 100) or nil,
            pt = pt and (math.floor(pt * 100 + 0.5) / 100) or nil}
end

function Flights.publish(force, player)
    local list = {}
    for _, flight in pairs(Flights.list) do list[#list + 1] = Flights.snapshot(flight) end
    if #list == 0 and not force then return end
    if player then OpRebirth.sendTo(player, "flights", {list = list})
    else OpRebirth.broadcast("flights", {list = list}) end
end

--- Advance every flight by `dt` seconds of flight time.
function Flights.step(dt)
    OpRebirth.Actions.step(dt)
    if OpRebirth.Specials then OpRebirth.Specials.step(dt) end
    for id, flight in pairs(Flights.list) do
        local ok, finished = pcall(update, flight, dt)
        if not ok then
            OpRebirth.log("flight " .. id .. " failed: " .. tostring(finished))
            Flights.remove(id, "error")
        elseif finished then
            if finished == "downfar" then pcall(OpRebirth.Actions.farCrash, flight, flight.x, flight.y) end
            Flights.remove(id, finished)
        end
    end
    Flights.publishTimer = Flights.publishTimer - dt
    if Flights.publishTimer <= 0 then
        Flights.publishTimer = OpRebirth.isServer() and Flights.PUBLISH_MP or Flights.PUBLISH_SP
        Flights.publish(false)
    end
end

function Flights.onTick()
    if not OpRebirth.isAuthority() then return end
    local now = OpRebirth.nowMs()
    local last = Flights.lastMs or now
    Flights.lastMs = now
    if OpRebirth.isEmpty(Flights.list) and #OpRebirth.Actions.falling == 0 and #OpRebirth.Actions.bombs == 0
       and #OpRebirth.Actions.runs == 0 and OpRebirth.isEmpty(OpRebirth.Actions.lures)
       and #OpRebirth.Actions.followups == 0
       and not (OpRebirth.Specials and OpRebirth.Specials.busy()) then return end
    local dt = OpRebirth.clamp((now - last) / 1000, 0, 0.5) * OpRebirth.speedFactor()
    if dt > 0 then Flights.step(dt) end
end

if not Flights.registered and Events then
    Flights.registered = true
    Events.OnTick.Add(Flights.onTick)
    Events.OnClientCommand.Add(function(module, command, player, args)
        if module ~= OpRebirth.CHANNEL or not player then return end
        if command == "hello" then
            Flights.publish(true, player)
            if OpRebirth.LZ then OpRebirth.LZ.publish(player) end
            if OpRebirth.Market then OpRebirth.Market.publish(player) end
            if OpRebirth.NoFly then OpRebirth.NoFly.publish(player) end
        end
    end)
end

return Flights
