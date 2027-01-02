-- Plytz's Knox Airspace: landings and the rescue flight (single-player game or server only).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Helicopters with the "land" pattern set down on clear ground. An air ambulance crew leaves a
-- medical bag by its landing spot. Once per world a rescue helicopter lands near a player and waits:
-- one player can board it and be flown to the newest marker on their map. It is planned for a seeded
-- day in the military response (Scheduler.tickRescue). Boarding is allowed once per world in all,
-- test flights included, so the options page can't be used as a free taxi.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Rescue")
local Catalog = require "OpRebirth/Catalog"

local Rescue = {}
OpRebirth.Rescue = Rescue

Rescue.BOARD_RANGE = 9        -- tiles from the landed helicopter a player can board from
Rescue.WORLD_LIMIT = 40000    -- map coordinates beyond this are refused
Rescue.SET_DOWN = 5           -- seconds the helicopter sits at the destination before lifting off

function Rescue.state()
    local data = OpRebirth.Scheduler.state()
    data.rescue = data.rescue or {}
    return data.rescue
end

--- A landing flight has touched down.
function Rescue.touchdown(flight, event)
    if event.loot and not event.rescue then
        OpRebirth.Actions.leaveBag(event.loot, flight.x, flight.y, 4)
    end
    if not event.rescue then return end
    local state = Rescue.state()
    if not flight.test then state.done = true end
    flight.boardable = not state.used
    OpRebirth.broadcast("rescue", {id = flight.id, x = flight.x, y = flight.y, wait = math.floor(flight.workLeft or 0),
                                   open = flight.boardable})
    OpRebirth.log("rescue flight " .. flight.id .. " landed at " .. math.floor(flight.x) .. "," .. math.floor(flight.y))
end

--- The landed rescue flight near a player, or nil.
function Rescue.near(player)
    for _, flight in pairs(OpRebirth.Flights.list) do
        local event = Catalog.event(flight.event)
        if event and event.rescue and flight.landed and flight.state == "work"
           and OpRebirth.distance(flight.x, flight.y, player:getX(), player:getY()) <= Rescue.BOARD_RANGE then
            return flight
        end
    end
    return nil
end

--- A player asks to board and be flown to (x, y). Returns a translation key for the answer; on
-- success the player's client is told to fly them there.
function Rescue.board(player, x, y)
    x, y = tonumber(x), tonumber(y)
    if not player then return "UI_OpRebirth_RescueGone" end
    if not (x and y) or x ~= x or y ~= y or x < 0 or y < 0 or x > Rescue.WORLD_LIMIT or y > Rescue.WORLD_LIMIT then
        return "UI_OpRebirth_RescueNoMarker"
    end
    if OpRebirth.NoFly and OpRebirth.NoFly.isOffMap(x, y, 0) then
        return "UI_OpRebirth_RescueNoMarker"
    end
    local flight = Rescue.near(player)
    if not flight then return "UI_OpRebirth_RescueGone" end
    local state = Rescue.state()
    if state.used or not flight.boardable then return "UI_OpRebirth_RescueUsed" end
    state.used, state.done = true, true
    flight.boardable = false
    -- the helicopter makes the trip: it sets down beside the destination, then leaves from there
    flight.x, flight.y = x + 6, y + 4
    flight.vx, flight.vy, flight.vz = 0, 0, 0
    flight.fixedX, flight.fixedY, flight.tx, flight.ty = x + 6, y + 4, x + 6, y + 4
    flight.lzX, flight.lzY = x + 6, y + 4
    flight.workLeft = Rescue.SET_DOWN
    flight.start = 0
    OpRebirth.sendTo(player, "boarded", {x = x, y = y})
    OpRebirth.log("rescue flight " .. flight.id .. " carried " .. tostring(player:getUsername()) .. " to " .. math.floor(x) .. "," .. math.floor(y))
    return "UI_OpRebirth_RescueBoarded"
end

return Rescue
