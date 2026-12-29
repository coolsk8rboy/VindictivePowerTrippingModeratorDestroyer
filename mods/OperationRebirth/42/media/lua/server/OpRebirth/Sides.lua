-- Plytz's Knox Airspace: the three sides in the sky and where each player stands with them
-- (single-player game or server only).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Every crew flies for the military, for the survivors or, once it goes rogue, for the raiders. Each
-- player has a standing with each side, from -100 to 100. Firing at a side's aircraft costs standing
-- with it; bringing a raider down earns it with the others; guiding a lost crew down with a flare
-- earns a lot with the survivors. Standing drifts slowly back toward where it started. A side that
-- likes you answers your flares more often; a side that doesn't won't come to them at all. Part of
-- the "Crews remember" sandbox option.

local OpRebirth = require "OpRebirth/Core"
local Catalog = require "OpRebirth/Catalog"

local Sides = {}
OpRebirth.Sides = Sides

local function remembers() return OpRebirth.setting("Consequences") ~= false end

function Sides.state()
    local data = OpRebirth.Scheduler.state()
    data.standing = data.standing or {}
    return data
end

--- A player's standings ({military, survivors, raiders}), made on first use.
function Sides.of(name)
    name = tostring(name or "")
    local all = Sides.state().standing
    if not all[name] then
        local start = Catalog.STANDING.start
        all[name] = {military = start.military, survivors = start.survivors, raiders = start.raiders}
    end
    return all[name]
end

function Sides.get(name, side)
    return Sides.of(name)[side] or 0
end

--- Change a player's standing with a side. Returns the new standing.
function Sides.shift(name, side, amount)
    local standing = Sides.of(name)
    if standing[side] == nil then return 0 end
    standing[side] = OpRebirth.clamp(standing[side] + (tonumber(amount) or 0), -100, 100)
    return standing[side]
end

--- Which side a flight flies for: its crew's (a rogue crew flies with the raiders), else its event's.
function Sides.side(flight)
    if not flight then return nil end
    local crew = flight.crew and OpRebirth.Story and OpRebirth.Story.crew(flight.crew)
    if crew and crew.status == "rogue" then return "raiders" end
    local pool = (crew and crew.pool) or Catalog.CREW_POOL[flight.event]
    if pool then return Catalog.SIDE_OF_POOL[pool] end
    local event = Catalog.event(flight.event)
    if event and event.hostile then return "raiders" end
    return "military"
end

--- A crew's character, for the flight log and the features that use it.
function Sides.trait(name, pool)
    local crew = OpRebirth.Story and OpRebirth.Story.crew(name)
    if crew and crew.status == "rogue" and crew.pool ~= "rogue" then return "exmilitary" end
    return Catalog.TRAITS[name] or Catalog.POOL_TRAITS[pool or (crew and crew.pool) or ""] or "scrounger"
end

--- A player fired at a flight and the round found it. Counts once per flight per player.
-- Returns the side that noticed, or nil.
function Sides.firedAt(flight, player)
    if not (flight and player) or flight.test or not remembers() then return nil end
    local name = player:getUsername()
    flight.firedBy = flight.firedBy or {}
    if flight.firedBy[name] then return nil end
    flight.firedBy[name] = true
    local side = Sides.side(flight)
    if not side then return nil end
    Sides.shift(name, side, side == "raiders" and Catalog.STANDING.firedAtRaiders or Catalog.STANDING.firedAt)
    if OpRebirth.Territory then OpRebirth.Territory.push(flight.x, flight.y, side, Catalog.TERRITORY.push.firedAt) end
    return side
end

--- A raider brought down by a player: the raiders want them, everyone else owes them.
function Sides.downed(flight, name)
    if not (flight and name) or flight.test or not remembers() then return end
    if Sides.side(flight) ~= "raiders" then return end
    for side, amount in pairs(Catalog.STANDING.downedRaiders) do Sides.shift(name, side, amount) end
    if OpRebirth.Territory then OpRebirth.Territory.push(flight.x, flight.y, "raiders", Catalog.TERRITORY.push.downed) end
end

--- A lost crew came down safe on a player's flare.
function Sides.saved(flight, player)
    if not (flight and player) or flight.test or not remembers() then return end
    for side, amount in pairs(Catalog.STANDING.saved) do Sides.shift(player:getUsername(), side, amount) end
    if OpRebirth.Territory then OpRebirth.Territory.push(flight.x, flight.y, "survivors", Catalog.TERRITORY.push.saved) end
end

--- Is the side friendly to the player (answers more), hostile (won't come), or neither?
function Sides.mood(name, side)
    local value = Sides.get(name, side)
    if value >= Catalog.STANDING.friendly then return "friendly" end
    if value <= Catalog.STANDING.hostile then return "hostile" end
    return "neutral"
end

--- Weight for a side's flights answering this player's flare: 0 when the side won't come.
function Sides.answerWeight(name, side)
    if not (name and side) or not remembers() then return 1 end
    local mood = Sides.mood(name, side)
    if side == "raiders" then
        -- raiders who hate you come looking; raiders you pay off leave you be (later features)
        if mood == "hostile" then return 1.5 end
        return 1
    end
    if mood == "hostile" then return 0 end
    if mood == "friendly" then return 1.5 end
    return 1
end

--- Daily: standings drift back toward where they started.
function Sides.drift()
    local data = Sides.state()
    local today = OpRebirth.day()
    if (data.standingDay or today) >= today then
        data.standingDay = today
        return 0
    end
    local days = today - data.standingDay
    data.standingDay = today
    local step = Catalog.STANDING.drift * days
    local start = Catalog.STANDING.start
    for _, standing in pairs(data.standing) do
        for _, side in ipairs(Catalog.SIDES) do
            local home, value = start[side], standing[side] or start[side]
            if value > home then standing[side] = math.max(home, value - step)
            elseif value < home then standing[side] = math.min(home, value + step) end
        end
    end
    return days
end

--- The side a player stands out with the most (furthest from neutral, beyond the friendly or
-- hostile line), as {side, mood}, or nil.
function Sides.notable(name)
    if not remembers() then return nil end
    local best, bestBy = nil, 0
    for _, side in ipairs(Catalog.SIDES) do
        local mood = Sides.mood(name, side)
        local by = math.abs(Sides.get(name, side))
        if mood ~= "neutral" and by > bestBy then best, bestBy = {side = side, mood = mood}, by end
    end
    return best
end

return Sides
