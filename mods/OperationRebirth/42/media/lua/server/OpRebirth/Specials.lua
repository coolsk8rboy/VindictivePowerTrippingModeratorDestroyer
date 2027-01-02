-- Plytz's Knox Airspace: set pieces that come once per world (single-player game or server only).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- The last evacuation: on the evening the evacuation ends, the siren sounds, every player hears the
-- final notice and finds leaflets at their feet, and the sky fills with formation after formation and
-- jets overhead. Then it's over. Firebreak: on the last day of the military response, three jets
-- firebomb the biggest crowds of the dead well away from any player. Sling load: on one day of the
-- response, a heavy lifter sets a working vehicle down near a player.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Specials")
local Catalog = require "OpRebirth/Catalog"

local Specials = {running = {}}
OpRebirth.Specials = Specials

Specials.RETRY_HOURS = 3   -- game hours before a set piece that couldn't start tries again
-- hour: the earliest hour of its day it starts; late: days after its day it may still come
Specials.LIST = {
    {id = "finale",    option = "FinalEvacuation", hour = 17, late = 1},
    {id = "firebreak", option = "Firebreak",       hour = 12, late = 2},
    {id = "sling",     option = "VehicleDrops",    hour = 10, late = 4},
}

-- The last evacuation, in real seconds from its start.
Specials.FINALE = {
    {at = 0, act = "siren"},
    {at = 3, act = "notice"},
    {at = 8, act = "launch", event = "exodus"},
    {at = 30, act = "launch", event = "jets"},
    {at = 45, act = "launch", event = "exodus"},
    {at = 62, act = "launch", event = "news"},
    {at = 75, act = "launch", event = "jets"},
    {at = 90, act = "launch", event = "exodus"},
    {at = 100, act = "siren"},
}
-- The second and third firebreak jets, after the first.
Specials.FIREBREAK = {
    {at = 7, act = "launch", event = "firebreak"},
    {at = 14, act = "launch", event = "firebreak"},
}
Specials.LEAFLETS = 4      -- final notices dropped around each player
Specials.LEAFLET_SPREAD = 10

local function days(name) return math.max(0, math.floor(tonumber(OpRebirth.setting(name)) or 0)) end

--- The day a set piece is due, or nil when the outbreak settings leave no room for it.
function Specials.day(id)
    local evac, response = days("EvacuationDays"), days("ResponseDays")
    if id == "finale" then return evac > 0 and evac - 1 or nil end
    if id == "firebreak" then return response >= 2 and evac + response - 1 or nil end
    if id == "sling" then
        if response < 1 then return nil end
        local draw = OpRebirth.Scheduler.generator((OpRebirth.setting("FlightPlanSeed") or 0) + 910000, 0)
        return evac + 1 + math.floor(draw() * math.max(1, response - 2))
    end
    return nil
end

function Specials.state()
    local data = OpRebirth.Scheduler.state()
    data.specials = data.specials or {}
    return data.specials
end

function Specials.busy() return #Specials.running > 0 end

local function queue(steps)
    Specials.running[#Specials.running + 1] = {t = 0, next = 1, turn = 0, steps = steps}
end

--- Drop the final notice around a player.
function Specials.leaflets(player)
    local dropped = 0
    for _ = 1, Specials.LEAFLETS do
        local item = OpRebirth.Actions.newItem(Catalog.LEAFLET_ITEM)
        local sq = item and OpRebirth.Actions.openGround(player:getX(), player:getY(), Specials.LEAFLET_SPREAD)
        if sq then
            local data = item:getModData()
            data.phase, data.n = "final", 1
            if OpRebirth.Signals then OpRebirth.Signals.nameLeaflet(item, "final", 1) end
            OpRebirth.Actions.place(sq, item, ZombRandFloat(0, 1), ZombRandFloat(0, 1))
            dropped = dropped + 1
        end
    end
    return dropped
end

--- One step of a running set piece. Launches go to each player in turn.
function Specials.act(run, step)
    local players = OpRebirth.NoFly and OpRebirth.NoFly.validPlayers() or OpRebirth.players()
    if #players == 0 then return end
    run.turn = run.turn + 1
    local player = players[(run.turn - 1) % #players + 1]
    if step.act == "siren" then
        OpRebirth.Scheduler.soundSiren(player)
    elseif step.act == "notice" then
        for _, p in ipairs(players) do
            OpRebirth.broadcast("call", {id = 0, e = "finale", n = ZombRand(Catalog.FINALE_CALLS) + 1,
                                         x = p:getX(), y = p:getY(), to = p:getUsername()})
            Specials.leaflets(p)
        end
    elseif step.act == "launch" then
        OpRebirth.Flights.launch(step.event, {player = player, noFakeout = true})
    end
end

--- Advance running set pieces; called with the flight engine's time step.
function Specials.step(dt)
    if #Specials.running == 0 then return end
    local keep = {}
    for _, run in ipairs(Specials.running) do
        run.t = run.t + dt
        while run.steps[run.next] and run.steps[run.next].at <= run.t do
            local ok, err = pcall(Specials.act, run, run.steps[run.next])
            if not ok then OpRebirth.log("set piece step failed: " .. tostring(err)) end
            run.next = run.next + 1
        end
        if run.steps[run.next] then keep[#keep + 1] = run end
    end
    Specials.running = keep
end

--- Start a set piece now. Returns true when it started.
function Specials.start(id, player)
    local players = OpRebirth.NoFly and OpRebirth.NoFly.validPlayers() or OpRebirth.players()
    player = player or (#players > 0 and players[ZombRand(#players) + 1]) or nil
    if not player then return false end
    if id == "finale" then
        queue(Specials.FINALE)
        OpRebirth.log("the last evacuation begins")
        return true
    elseif id == "firebreak" then
        -- the first jet looks for a crowd far enough from everyone; with none in sight, try again later
        local first = OpRebirth.Flights.launch("firebreak", {player = player, noFakeout = true})
        if not first then return false end
        if first.noBombs then
            OpRebirth.Flights.remove(first.id, "no crowd to bomb")
            return false
        end
        queue(Specials.FIREBREAK)
        OpRebirth.log("firebreak begins")
        return true
    elseif id == "sling" then
        return OpRebirth.Flights.launch("sling", {player = player, noFakeout = true}) ~= nil
    end
    return false
end

--- Start the set pieces that are due. Each comes once: on its day from its hour, or a little later if
-- it couldn't start then; a world loaded long after a set piece's day never gets it.
function Specials.tick()
    if not OpRebirth.isAuthority() then return 0 end
    local today, hour, now = OpRebirth.day(), OpRebirth.hourOfDay(), OpRebirth.worldHours()
    local state, started = Specials.state(), 0
    for _, special in ipairs(Specials.LIST) do
        local entry = state[special.id] or {}
        state[special.id] = entry
        if OpRebirth.setting(special.option) ~= false and not entry.done then
            entry.day = entry.day or Specials.day(special.id)
            if entry.day and today > entry.day + special.late then
                entry.done = "missed"
            elseif entry.day and today >= entry.day and (today > entry.day or hour >= special.hour)
                   and (not entry.next or now >= entry.next) then
                entry.next = now + Specials.RETRY_HOURS
                if Specials.start(special.id) then
                    entry.done = true
                    started = started + 1
                end
            end
        end
    end
    return started
end

return Specials
