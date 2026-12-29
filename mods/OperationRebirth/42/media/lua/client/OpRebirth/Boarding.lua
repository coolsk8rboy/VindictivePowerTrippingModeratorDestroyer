-- Plytz's Knox Airspace: boarding the rescue helicopter (each client, and single player).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- When the rescue helicopter has landed, a player who walks up to it is asked whether to board. The
-- destination is the newest marker on their world map. Once the authority agrees, the screen fades
-- out, the player is set down at the marker, and the screen fades back in.

require "ISUI/ISModalDialog"
local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Boarding")
local Visuals = require "OpRebirth/Visuals"

local Boarding = {landed = nil, asking = false, pending = nil, askedMs = 0}
OpRebirth.Boarding = Boarding

Boarding.ASK_RANGE = 6          -- tiles from the helicopter where the player is asked
Boarding.ASK_AGAIN_MS = 8000    -- after a "no", ask again only once they've stepped away this long
Boarding.FADE_MS = 2500

local function note(player, key)
    if player and player.Say then pcall(function() player:Say(getText(key)) end) end
end

--- The newest marker the player has put on their world map, or nil. The map's markers are only
-- known once the map has been opened this session.
function Boarding.mapMarker()
    local map = ISWorldMap_instance
    if not (map and map.mapAPI) then return nil end
    local api = nil
    pcall(function() api = map.mapAPI:getSymbolsAPIv2() end)
    if not api then pcall(function() api = map.mapAPI:getSymbolsAPI() end) end
    if not api then return nil end
    local count = 0
    pcall(function() count = api:getSymbolCount() end)
    if not count or count <= 0 then return nil end
    local x, y = nil, nil
    pcall(function()
        local symbol = api:getSymbolByIndex(count - 1)
        x, y = symbol:getWorldX(), symbol:getWorldY()
    end)
    return x, y
end

--- Ask the authority to fly this player to (x, y).
function Boarding.request(player, x, y)
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, "board", {x = x, y = y})
        return nil
    end
    local key = OpRebirth.Rescue and OpRebirth.Rescue.board(player, x, y)
    if key and key ~= "UI_OpRebirth_RescueBoarded" then note(player, key) end
    return key
end

function Boarding.answer(target, button)
    Boarding.asking = false
    Boarding.askedMs = OpRebirth.nowMs()
    if not (button and button.internal == "YES") then return end
    local player = getPlayer()
    if not player then return end
    local x, y = Boarding.mapMarker()
    if not x then
        -- the map's markers are only known once it has been opened: open it for them
        note(player, "UI_OpRebirth_RescueNoMarker")
        pcall(function() ISWorldMap.ShowWorldMap(0) end)
        return
    end
    Boarding.request(player, x, y)
end

local function mapOpen()
    local open = false
    pcall(function() open = ISWorldMap_instance ~= nil and ISWorldMap_instance:getIsVisible() == true end)
    return open
end

function Boarding.ask()
    Boarding.asking = true
    local ok = pcall(function()
        local modal = ISModalDialog:new(0, 0, 420, 160, getText("UI_OpRebirth_RescueAsk"), true, nil, Boarding.answer, 0)
        modal:initialise()
        modal:addToUIManager()
    end)
    if not ok then Boarding.asking = false end
end

--- Each tick: offer a seat to a player standing by the landed helicopter, and finish a flight in progress.
function Boarding.tick()
    local now = OpRebirth.nowMs()
    local player = getPlayer()
    if Boarding.pending and now >= Boarding.pending.at then
        local spot = Boarding.pending
        Boarding.pending = nil
        if player then
            pcall(function()
                player:setX(spot.x); player:setY(spot.y); player:setZ(0)
                player:setLx(spot.x); player:setLy(spot.y); player:setLz(0)
            end)
            pcall(function() UIManager.FadeIn(1.5) end)
            note(player, "UI_OpRebirth_RescueArrived")
        end
        return
    end
    local landed = Boarding.landed
    if not (landed and landed.open and player) then return end
    local flight = Visuals.flights[landed.id]
    if not flight or not flight.landed then
        if now > landed.untilMs then Boarding.landed = nil end
        return
    end
    if Boarding.asking or now - Boarding.askedMs < Boarding.ASK_AGAIN_MS or mapOpen() then return end
    if player:getVehicle() then return end
    if OpRebirth.distance(player:getX(), player:getY(), flight.x, flight.y) <= Boarding.ASK_RANGE then Boarding.ask() end
end

OpRebirth.handlers.rescue = function(args)
    Boarding.landed = {id = args.id, x = args.x, y = args.y, open = args.open,
                       untilMs = OpRebirth.nowMs() + ((args.wait or 120) + 30) * 1000}
    if OpRebirth.Effects then OpRebirth.Effects.mark("rescue", args.x, args.y, args.wait or 120) end
    local player = getPlayer()
    if player and args.open and OpRebirth.distance(player:getX(), player:getY(), args.x, args.y) < 300 then
        note(player, "UI_OpRebirth_RescueLanded")
    end
end

OpRebirth.handlers.boarded = function(args)
    Boarding.landed = nil
    Boarding.pending = {x = args.x, y = args.y, at = OpRebirth.nowMs() + Boarding.FADE_MS}
    pcall(function() UIManager.FadeOut(1.5) end)
    local player = getPlayer()
    note(player, "UI_OpRebirth_RescueBoarded")
end

if not Boarding.registered and Events then
    Boarding.registered = true
    Events.OnTick.Add(function() pcall(Boarding.tick) end)
end

return Boarding
