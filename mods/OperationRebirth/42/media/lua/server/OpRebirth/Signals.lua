-- Plytz's Knox Airspace: signal flares, leaflets and strike beacons (single-player game or server only).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- A player fires a signal flare: it burns red for a minute, zombies hear it, and an aircraft in the
-- sky may come to the spot it was fired from. Who comes depends on the outbreak phase, and late in
-- the outbreak that can be a crew you would rather not meet. Some flights throw leaflets out while
-- they work; each leaflet carries one of the phase's notices (read on the client, Items.lua). A strike
-- beacon pulled from a military wreck calls one airstrike on the spot it's pointed at.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Signals")
local Catalog = require "OpRebirth/Catalog"

local Signals = {lastFlare = {}}
OpRebirth.Signals = Signals

Signals.COOLDOWN_HOURS = 2     -- game hours before the same player's next flare can be answered
Signals.NOISE = 45             -- tiles; the pop and hiss of the flare
Signals.BURN_SECONDS = 60
Signals.ANSWER_DISTANCE = 600  -- tiles out the answering aircraft starts (or Inbound distance, if less)
Signals.LEAFLET_SPREAD = 14

--- Which flight sees a flare fired now, or nil when no one is up there to see it.
-- A side that likes the player comes more often; a side that doesn't won't come at all (Sides.lua).
function Signals.answerer(day, name)
    local phase = OpRebirth.Scheduler.phaseOn(day)
    local weights = phase and Catalog.FLARE_ANSWER[phase]
    if not weights then return nil end
    local choices, total = {}, 0
    for id, base in pairs(weights) do
        local event = Catalog.event(id)
        local mix = event and (tonumber(OpRebirth.setting(Catalog.GROUPS[event.group])) or 0)
        local weight = base
        if event and name and OpRebirth.Sides then
            weight = base * OpRebirth.Sides.answerWeight(name, OpRebirth.Sides.side({event = id}))
        end
        if mix and mix > 0 and weight > 0 and OpRebirth.Scheduler.weatherAllows(event) then
            choices[#choices + 1] = {id = id, weight = weight}
            total = total + weight
        end
    end
    if total <= 0 then return nil end
    table.sort(choices, function(a, b) return a.id < b.id end)
    local point = ZombRandFloat(0, total)
    for _, choice in ipairs(choices) do
        point = point - choice.weight
        if point < 0 then return choice.id end
    end
    return choices[#choices].id
end

--- A player fired a flare where they stand. Returns the answering flight, or nil.
function Signals.flare(player)
    if not player then return nil end
    local x, y = math.floor(player:getX()) + 0.5, math.floor(player:getY()) + 0.5
    OpRebirth.broadcast("flare", {x = x, y = y, seconds = Signals.BURN_SECONDS})
    if type(addSound) == "function" then addSound(player, math.floor(x), math.floor(y), 0, Signals.NOISE, 60) end

    -- a lost crew circling nearby sees it first, whatever else is up there
    local lost = OpRebirth.Flights.findLost and OpRebirth.Flights.findLost(x, y)
    if lost then return OpRebirth.Flights.saveLost(lost, x, y, player) end

    local name = player:getUsername()
    local now = OpRebirth.worldHours()
    local last = Signals.lastFlare[name]
    if last and now - last < Signals.COOLDOWN_HOURS then return nil end
    Signals.lastFlare[name] = now

    local day = OpRebirth.day()
    local chance = (tonumber(OpRebirth.setting("FlareAnswerChance")) or 0) * OpRebirth.skyLeft(day)
    if ZombRandFloat(0, 100) >= chance then
        OpRebirth.log("flare at " .. x .. "," .. y .. ": nobody saw it")
        return nil
    end
    if OpRebirth.Flights.count() >= (OpRebirth.setting("AirspaceLimit") or 2) + 1 then return nil end
    local id = Signals.answerer(day, name)
    if not id then return nil end
    local distance = math.min(Signals.ANSWER_DISTANCE, OpRebirth.setting("InboundTiles") or Signals.ANSWER_DISTANCE)
    local flight = OpRebirth.Flights.launch(id, {player = player, noFakeout = true, distance = distance,
                                                 fixed = {x = x, y = y}})
    if flight then
        OpRebirth.log("flare at " .. x .. "," .. y .. " answered by " .. id)
        if OpRebirth.Story then OpRebirth.Story.flareAnswered(flight, x, y) end
        local sky = OpRebirth.Territory
        if sky then sky.push(x, y, sky.sideOf(id), Catalog.TERRITORY.push.flare) end
    end
    return flight
end

--- Name a leaflet after its notice, so a stack of them in an inventory can be told apart:
-- "Leaflet: Evacuation Route".
function Signals.nameLeaflet(item, phase, n)
    pcall(function()
        local key = "UI_OpRebirth_Leaflet_" .. phase .. "_" .. n .. "_Title"
        local title = getText(key)
        if not title or title == key then return end
        -- one capture-free pattern: the game's gsub hands a replacement function only its first capture
        title = string.gsub(string.lower(title), "%a[%w']*", function(word)
            return string.upper(string.sub(word, 1, 1)) .. string.sub(word, 2)
        end)
        item:setName(item:getDisplayName() .. ": " .. title)
    end)
end

--- A flight starts working: some crews throw leaflets out over the area. Returns how many landed.
function Signals.onWork(flight, event)
    if not Catalog.LEAFLET_EVENTS[event.id] then return 0 end
    local chance = tonumber(OpRebirth.setting("LeafletChance")) or 0
    if ZombRandFloat(0, 100) >= chance then return 0 end
    local phase = OpRebirth.Scheduler.phaseOn(OpRebirth.day())
    local texts = phase and Catalog.LEAFLETS[phase]
    if not texts then return 0 end
    local n = ZombRand(texts) + 1           -- one notice per bundle, as a print run would be
    local dropped = 0
    for _ = 1, ZombRand(3, 7) do
        local item = OpRebirth.Actions.newItem(Catalog.LEAFLET_ITEM)
        local sq = item and OpRebirth.Actions.openGround(flight.tx, flight.ty, Signals.LEAFLET_SPREAD)
        if sq then
            local data = item:getModData()
            data.phase, data.n = phase, n
            Signals.nameLeaflet(item, phase, n)
            OpRebirth.Actions.place(sq, item, ZombRandFloat(0, 1), ZombRandFloat(0, 1))
            dropped = dropped + 1
        end
    end
    if dropped > 0 then OpRebirth.log("flight " .. flight.id .. " threw out " .. dropped .. " leaflets") end
    return dropped
end

---------------------------------------------------------------- strike beacon
Signals.STRIKE_REACH = 90       -- tiles; the farthest from the caller a beacon can mark a target
Signals.STRIKE_DISTANCE = 2200  -- tiles out the jet starts: about a quarter of a minute away
Signals.STRIKE_MARK = 20        -- seconds the target shows as a marker

--- A player keys a strike beacon at (x, y). A jet comes from far out and bombs the spot, unless a
-- player is under it at the moment of release. Returns the strike flight, or nil.
function Signals.strike(player, x, y)
    if not player or not x or not y then return nil end
    if OpRebirth.setting("StrikeBeacons") == false then return nil end
    local px, py = player:getX(), player:getY()
    if OpRebirth.distance(px, py, x, y) > Signals.STRIKE_REACH then return nil end
    local flight = OpRebirth.Flights.launch("airstrike", {player = player, fixed = {x = x, y = y}, noFakeout = true,
                                                          distance = Signals.STRIKE_DISTANCE})
    if not flight then return nil end
    flight.beacon = true
    OpRebirth.broadcast("strike", {x = x, y = y, seconds = Signals.STRIKE_MARK})
    OpRebirth.broadcast("call", {id = flight.id, e = "beacon", n = ZombRand(Catalog.BEACON_CALLS) + 1, x = px, y = py,
                                 to = player:getUsername()})
    OpRebirth.log("strike beacon from " .. tostring(player:getUsername()) .. " on " .. math.floor(x) .. "," .. math.floor(y))
    return flight
end

local function takeItem(player, itemId, fullType)
    local inventory = player and player:getInventory()
    if not inventory or not itemId then return false end
    local item = nil
    pcall(function() item = inventory:getItemWithIDRecursiv(itemId) end)
    if not item then pcall(function() item = inventory:getItemById(itemId) end) end
    if not item or item:getFullType() ~= fullType then return false end
    local container = item:getContainer() or inventory
    container:Remove(item)
    if type(sendRemoveItemFromContainer) == "function" then pcall(sendRemoveItemFromContainer, container, item) end
    return true
end

--- Multiplayer: the client asks to key the beacon it carries; the server takes it and calls the strike.
function Signals.beaconFrom(player, itemId, x, y)
    x, y = tonumber(x), tonumber(y)
    if not x or not y or not player then return nil end
    if OpRebirth.distance(player:getX(), player:getY(), x, y) > Signals.STRIKE_REACH then return nil end
    if not takeItem(player, itemId, Catalog.BEACON_ITEM) then return nil end
    return Signals.strike(player, x, y)
end

--- Multiplayer: the client asks to fire the flare it holds; the server takes it from their inventory.
function Signals.fireFrom(player, itemId)
    if not takeItem(player, itemId, Catalog.FLARE_ITEM) then return nil end
    return Signals.flare(player)
end

return Signals
