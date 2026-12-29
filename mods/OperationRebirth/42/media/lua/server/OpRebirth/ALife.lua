-- Plytz's Knox Airspace: working with Project A-Life (single-player game or server only).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- When Project A-Life is running, the people Knox Airspace's flights carry are A-Life NPCs:
--  * A-Life's helicopter arrivals (its scheduled flights, its stand-in for the game's helicopter and
--    its passes) are flown by Knox crews, so the world has one helicopter system. The squad A-Life
--    meant to bring gets out when the Knox helicopter touches down.
--  * A crew that walks away from a crash is an A-Life squad of the matching faction, holding at the
--    wreck. If one of them is still alive after three days, the crew flies again; if they all die,
--    it's gone.
--  * In the military response, troop carriers set Guard squads down near big crowds of the dead.
--  * Killing A-Life people changes a player's standing with Knox's sides, and shooting down a Knox
--    military helicopter turns A-Life's military against them, as shooting down its own does.
-- A-Life announces its NPCs' deaths (ProjectALife.Interop) but has no published way to place them, so
-- its own encounter spawner is called with every call guarded: if anything about it has changed,
-- nothing happens and Knox Airspace carries on as if A-Life weren't there. Knox Airspace never puts a
-- hostile squad down near a player's base.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("ALife")
local Catalog = require "OpRebirth/Catalog"

local ALife = {}
OpRebirth.ALife = ALife

local A = Catalog.ALIFE

--- Project A-Life's table, or nil when it isn't running.
function ALife.api()
    local P = ProjectALife
    if type(P) ~= "table" then return nil end
    return P
end

local function spawner()
    local P = ALife.api()
    local service = P and P.DebugService
    if service and type(service.spawnEncounter) == "function" then return service end
    return nil
end

function ALife.active() return spawner() ~= nil end
function ALife.squadsOn() return OpRebirth.setting("ALifeSquads") ~= false and ALife.active() end
function ALife.helicoptersOn() return OpRebirth.setting("ALifeHelicopters") ~= false and ALife.active() end

function ALife.state()
    local data = OpRebirth.Scheduler.state()
    data.alife = data.alife or {}
    local s = data.alife
    s.stranded = s.stranded or {}   -- crew name -> {day, x, y, side, was, uids = {uid = true}, alive, known}
    s.uidCrew = s.uidCrew or {}     -- A-Life uid -> crew name
    s.seq = s.seq or 0
    return s
end

---------------------------------------------------------------- who and how
--- An A-Life setting, or `default` when A-Life doesn't have it.
local function alifeSetting(name, default)
    local vars = SandboxVars and SandboxVars.ALife
    local value = vars and vars[name]
    if value == nil then return default end
    return value
end

--- How a player's standing with a side sets the squad's attitude to them.
function ALife.stanceFor(name, side)
    local standing = (OpRebirth.Sides and name) and OpRebirth.Sides.get(name, side) or 0
    if side == "raiders" then
        return standing >= A.raiderTruce and "careful" or "hostile"
    end
    if standing >= A.stance.friendly then return "friendly" end
    if standing >= A.stance.neutral then return "neutral" end
    if standing >= A.stance.careful then return "careful" end
    return "hostile"
end

--- The A-Life factions that can stand in for a crew pool, best first.
function ALife.factionsFor(pool) return A.factions[pool] or A.factions.civil end

--- Which Knox side an A-Life faction is on: our own picks first, then A-Life's bloc for it, then the
-- faction's name. Unknown factions are survivors.
function ALife.sideOfFaction(factionId)
    if not factionId then return nil end
    factionId = tostring(factionId)
    for pool, list in pairs(A.factions) do
        for _, id in ipairs(list) do
            if id == factionId then
                return pool == "rogue" and "raiders" or Catalog.SIDE_OF_POOL[pool] or "survivors"
            end
        end
    end
    local words = factionId
    local P = ALife.api()
    local service = P and P.DebugService
    if service and type(service.blocOf) == "function" then
        local ok, bloc = pcall(service.blocOf, factionId)
        if ok and bloc then words = tostring(bloc) .. " " .. words end
    end
    words = string.lower(words)
    for _, word in ipairs(A.raiderWords) do
        if string.find(words, word, 1, true) then return "raiders" end
    end
    for _, word in ipairs(A.militaryWords) do
        if string.find(words, word, 1, true) then return "military" end
    end
    return "survivors"
end

local function factionOfBody(body, uid)
    local faction
    pcall(function() faction = body:getModData().ProjectALifeFactionId end)
    if faction then return faction end
    local P = ALife.api()
    local interop = P and P.Interop
    if interop and type(interop.actorOf) == "function" and uid then
        pcall(function()
            local actor = interop.actorOf(uid)
            faction = actor and actor.factionId
        end)
    end
    return faction
end

local function nearestPlayer(x, y, within)
    local best, bestDistance = nil, within or math.huge
    for _, player in ipairs(OpRebirth.players()) do
        local d = OpRebirth.distance(x, y, player:getX(), player:getY())
        if d < bestDistance then best, bestDistance = player, d end
    end
    return best
end

local function hostileNearBase(stance, x, y)
    return stance == "hostile" and OpRebirth.Base and OpRebirth.Base.near(x, y, A.noHostileNear) ~= nil
end

---------------------------------------------------------------- putting people on the ground
--- A spawn finished, or A-Life told us who it made. Records a stranded crew's people.
function ALife.spawned(tag, outcome)
    if type(tag) ~= "table" or tag.kind ~= "crew" or type(outcome) ~= "table" then return end
    local uids = outcome.actorUids
    if type(uids) ~= "table" then return end
    local data = ALife.state()
    local group = data.stranded[tag.crew]
    if not group then return end
    for _, uid in pairs(uids) do
        uid = tostring(uid)
        if not group.uids[uid] then
            group.uids[uid], group.alive, group.known = true, group.alive + 1, true
            data.uidCrew[uid] = tag.crew
        end
    end
end

--- Ask A-Life for a squad at (x, y): the first of `factions` that has people. `stance` is the squad's
-- attitude to players (nil: the faction's own). Returns the faction used, or nil.
function ALife.spawn(player, x, y, factions, count, mode, stance, tag)
    local service = spawner()
    if not (service and player) then return nil end
    local data = ALife.state()
    for _, factionId in ipairs(factions or {}) do
        data.seq = data.seq + 1
        local requestId = "knoxairspace_" .. tostring(data.seq)
        local args = {requestId = requestId, origin = "director", count = count, x = x, y = y, z = 0,
                      radius = A.spawnRadius, factionId = factionId, mode = mode or "guard", anchor = true,
                      arrival = "ground", adminPick = true, playerStance = stance}
        if stance == "hostile" then args.hostileOverride = true
        elseif stance == "friendly" then args.hostileOverride = false end
        if type(service.watchGroup) == "function" then
            pcall(service.watchGroup, requestId, function(outcome)
                if type(outcome) == "table" and outcome.ok ~= false then ALife.spawned(tag, outcome) end
            end)
        end
        local called, ok = pcall(service.spawnEncounter, player, args, true, function(done, _, final)
            if done then ALife.spawned(tag, final) end
        end)
        if called and ok then return factionId end
        -- that faction has nobody to send (or A-Life said no): try the next
    end
    return nil
end

--- A Knox troop carrier touched down: its squad gets out.
function ALife.touchdown(flight)
    local squad = flight and flight.squad
    if not squad or squad.out or flight.test then return nil end
    squad.out = true
    local x, y = (flight.lzX or flight.tx) + 3, (flight.lzY or flight.ty) + 2
    local player = OpRebirth.findPlayer(squad.player) or nearestPlayer(x, y)
    if not player then return nil end
    local count = squad.count or ZombRand(A.dropSquad[1], A.dropSquad[2] + 1)
    local faction = ALife.spawn(player, x, y, squad.factions, count, squad.mode, squad.stance, {kind = "drop"})
    if faction and OpRebirth.Story then OpRebirth.Story.log("inserted", {c = flight.crew, x = x, y = y}) end
    return faction
end

--- Launch a Knox troop carrier that sets a squad down near (x, y).
function ALife.insert(player, x, y, squad, opts)
    opts = opts or {}
    local flight = OpRebirth.Flights.launch("insertion", {player = player, fixed = {x = x, y = y}, noFakeout = true,
                                                          aircraft = opts.aircraft, pool = opts.pool})
    if flight then
        squad.player = player:getUsername()
        flight.squad = squad
    end
    return flight
end

---------------------------------------------------------------- A-Life's helicopter calls
--- A-Life wants a helicopter to bring one of its squads to `player`. Knox flies it when it can.
-- Returns true when a Knox flight took the job.
function ALife.flyCall(player, kind, variant, ambient, factionId)
    if not (ALife.helicoptersOn() and player and instanceof(player, "IsoPlayer")) then return false end
    local event = Catalog.event("insertion")
    if OpRebirth.Flights.count() > (OpRebirth.setting("AirspaceLimit") or 2) then return false end
    if not OpRebirth.Scheduler.weatherAllows(event) then return false end
    if not factionId then
        local weights = (variant == "blackhawk") and A.callFactions.blackhawk or A.callFactions.huey
        local total = 0
        for _, pick in ipairs(weights) do total = total + pick[2] end
        local roll = ZombRandFloat(0, total)
        for _, pick in ipairs(weights) do
            roll = roll - pick[2]
            if roll <= 0 then factionId = pick[1]; break end
        end
        factionId = factionId or weights[1][1]
    end
    local angle = ZombRandFloat(0, math.pi * 2)
    local d = ZombRandFloat(A.callDistance[1], A.callDistance[2])
    local x, y = player:getX() + math.cos(angle) * d, player:getY() + math.sin(angle) * d
    local flight = ALife.insert(player, x, y, {factions = {factionId}, mode = "guard", source = "alife", kind = kind},
                                {aircraft = A.aircraft[factionId], pool = A.callPool[factionId]})
    return flight ~= nil
end

--- Put Knox in front of A-Life's helicopter launcher (once). A-Life's own launcher still runs when
-- Knox can't fly the job, or when "Fly A-Life's helicopters" is off.
function ALife.install()
    local P = ALife.api()
    local arrival = P and P.HeliArrival
    if not (arrival and type(arrival.launch) == "function") then return false end
    if arrival.launch == ALife.wrapper then return true end
    local original = arrival.launch
    ALife.original = original
    ALife.wrapper = function(...)
        local args = {...}
        local first = 1
        if args[1] == arrival then first = 2 end   -- called as HeliArrival:launch(...)
        local ok, flew = pcall(ALife.flyCall, args[first], args[first + 1], args[first + 2], args[first + 3], args[first + 4])
        if ok and flew then return true, "knox_airspace" end
        return original(...)
    end
    arrival.launch = ALife.wrapper
    OpRebirth.log("Project A-Life found: its helicopter calls go to Knox crews")
    return true
end

---------------------------------------------------------------- crashes, deaths, standing
--- A Knox aircraft hit the ground at (x, y). Some crews walk away as an A-Life squad. `side` is who
-- the crew flew for, worked out before the crash changed its record. Returns true if they got out.
function ALife.crashed(flight, x, y, side)
    if not ALife.squadsOn() or flight.test or not flight.crew then return false end
    local aircraft = Catalog.aircraft(flight.aircraft)
    if aircraft and aircraft.jet then return false end
    local crew = OpRebirth.Story and OpRebirth.Story.crew(flight.crew)
    if not crew then return false end
    local player = nearestPlayer(x, y, A.surviveNear)
    if not player then return false end
    local chance = tonumber(alifeSetting("Helicopter_CrashSurvivorPercent", A.survivePercent)) or A.survivePercent
    if ZombRandFloat(0, 100) >= chance then return false end
    side = side or "military"
    local stance = ALife.stanceFor(player:getUsername(), side)
    if hostileNearBase(stance, x, y) then return false end
    local pool = (side == "raiders") and "rogue" or crew.pool
    local size = A.crewSize[flight.aircraft] or A.crewSize.utility
    local data = ALife.state()
    data.stranded[flight.crew] = {day = OpRebirth.day(), x = x, y = y, side = side, was = crew.status,
                                  uids = {}, alive = 0, known = false}
    local faction = ALife.spawn(player, x + 2, y + 2, ALife.factionsFor(pool), ZombRand(size[1], size[2] + 1),
                                "guard", stance, {kind = "crew", crew = flight.crew})
    if not faction then
        data.stranded[flight.crew] = nil
        return false
    end
    data.stranded[flight.crew].faction = faction
    crew.status = "stranded"
    return true
end

--- Shooting down a Knox military helicopter turns A-Life's military against the player too.
function ALife.downed(flight, player)
    if not (flight and player) or flight.test or not ALife.squadsOn() then return end
    if alifeSetting("Helicopter_ShotReputation", true) == false then return end
    local side = OpRebirth.Sides and OpRebirth.Sides.side(flight)
    if side ~= "military" then return end
    local P = ALife.api()
    local reputation = P and P.Reputation
    if not (reputation and type(reputation.escalate) == "function") then return end
    local crew = OpRebirth.Story and OpRebirth.Story.crew(flight.crew)
    local faction = ALife.factionsFor(crew and crew.pool or "army")[1]
    pcall(reputation.escalate, player, faction, "kill")
end

--- Project A-Life says one of its people died. A stranded crew loses a member; a player who did it
-- answers for it with the side the dead one was on.
function ALife.onNpcDied(body, uid, killer)
    if not OpRebirth.isAuthority() then return end
    local data = ALife.state()
    uid = uid and tostring(uid)
    local crewName = uid and data.uidCrew[uid]
    local group = crewName and data.stranded[crewName]
    if crewName then
        data.uidCrew[uid] = nil
        if group and group.uids[uid] then
            group.uids[uid] = nil
            group.alive = math.max(0, group.alive - 1)
        end
    end
    if not (killer and instanceof(killer, "IsoPlayer")) then return end
    if OpRebirth.setting("Consequences") == false or not OpRebirth.Sides then return end
    local side = (group and group.side) or ALife.sideOfFaction(factionOfBody(body, uid))
    local shifts = side and A.killed[side]
    if not shifts then return end
    local name = killer:getUsername()
    for which, amount in pairs(shifts) do
        OpRebirth.Sides.shift(name, which, amount * ((group and A.killedCrewFactor) or 1))
    end
end

--- Daily: stranded crews that made it fly again; crews whose people all died are gone.
function ALife.tickStranded()
    local data = ALife.state()
    local today = OpRebirth.day()
    for name, group in pairs(data.stranded) do
        local crew = OpRebirth.Story and OpRebirth.Story.crew(name)
        if group.known and group.alive <= 0 then
            if crew then crew.status = group.was or "down" end
            if OpRebirth.Story then OpRebirth.Story.log("lost", {c = name, x = group.x, y = group.y}) end
            data.stranded[name] = nil
        elseif today - group.day >= A.homeDays then
            if crew then crew.status = (group.side == "raiders" and crew.pool ~= "rogue") and "rogue" or "active" end
            if OpRebirth.Story then OpRebirth.Story.log("home", {c = name}) end
            for uid in pairs(group.uids) do data.uidCrew[uid] = nil end
            data.stranded[name] = nil
        end
    end
end

---------------------------------------------------------------- troop drops
--- In the military response, now and then a carrier puts a Guard squad down near a big crowd of the
-- dead close to a player. Returns 1 when one took off.
function ALife.tickDrops()
    if not ALife.squadsOn() then return 0 end
    local today = OpRebirth.day()
    if OpRebirth.Scheduler.phaseOn(today) ~= "response" then return 0 end
    local hour = OpRebirth.hourOfDay()
    if hour < A.dropHours[1] or hour >= A.dropHours[2] then return 0 end
    local data = ALife.state()
    if data.lastDrop and today - data.lastDrop < A.dropGapDays then return 0 end
    local now = math.floor(OpRebirth.worldHours())
    if data.dropLook == now then return 0 end
    data.dropLook = now
    if ZombRandFloat(0, 100) >= A.dropChance then return 0 end
    if OpRebirth.Flights.count() >= (OpRebirth.setting("AirspaceLimit") or 2) then return 0 end
    if not OpRebirth.Scheduler.weatherAllows(Catalog.event("insertion")) then return 0 end
    local players = OpRebirth.players()
    if #players == 0 then return 0 end
    local player = players[ZombRand(#players) + 1]
    local px, py = player:getX(), player:getY()
    local hx, hy = OpRebirth.Heat.hottest(px, py, A.dropRange, A.dropHorde)
    if not hx then return 0 end
    -- set down between the crowd and the player, short of the crowd
    local d = math.max(1, OpRebirth.distance(hx, hy, px, py))
    local step = math.min(A.dropOffset, d * 0.5)
    local x, y = hx + (px - hx) / d * step, hy + (py - hy) / d * step
    local stance = ALife.stanceFor(player:getUsername(), "military")
    if hostileNearBase(stance, x, y) then return 0 end
    local flight = ALife.insert(player, x, y, {factions = ALife.factionsFor("army"), mode = "guard", stance = stance,
                                               source = "knox"})
    if not flight then return 0 end
    data.lastDrop = today
    return 1
end

--- Every ten minutes (Scheduler.tick). Returns the number of flights launched.
function ALife.tick()
    if not OpRebirth.isAuthority() or not ALife.active() then return 0 end
    ALife.install()
    local data = ALife.state()
    local today = OpRebirth.day()
    if (data.strandedDay or -1) < today then
        data.strandedDay = today
        ALife.tickStranded()
    end
    return ALife.tickDrops()
end

if not ALife.registered and Events then
    ALife.registered = true
    if Events.ProjectALife_NpcDied and Events.ProjectALife_NpcDied.Add then
        Events.ProjectALife_NpcDied.Add(function(body, uid, killer) pcall(ALife.onNpcDied, body, uid, killer) end)
    end
    local function start() if OpRebirth.isAuthority() and ALife.active() then pcall(ALife.install) end end
    if Events.OnGameStart then Events.OnGameStart.Add(start) end
    if Events.OnServerStarted then Events.OnServerStarted.Add(start) end
end

return ALife
