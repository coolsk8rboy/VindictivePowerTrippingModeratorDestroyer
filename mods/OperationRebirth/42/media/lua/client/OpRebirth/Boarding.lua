-- Plytz's Knox Airspace: boarding the rescue helicopter (each client, and single player).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- When the rescue helicopter has landed, a player who walks up to it is asked whether to board. The
-- destination is the newest manual marker on their world map (skipping vanilla default town labels,
-- No-Fly Zone notes and Knox Airspace's own auto-placed pins). Once the authority agrees, the screen
-- fades out, the player is flown to the marker via Build 42's teleportTo API, and the screen fades in.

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

local function fadeOut(seconds)
    if not UIManager then return end
    if pcall(function() UIManager.FadeOut(0, seconds) end) then return end
    pcall(function() UIManager.FadeOut(seconds) end)
end

local function fadeIn(seconds)
    if not UIManager then return end
    if pcall(function() UIManager.FadeIn(0, seconds) end) then return end
    pcall(function() UIManager.FadeIn(seconds) end)
end

local function movePlayer(player, x, y)
    if not player then return false end
    if player.teleportTo and pcall(function() player:teleportTo(x, y, 0) end) then return true end
    return pcall(function()
        player:setX(x); player:setY(y); player:setZ(0)
        if player.setLastX then player:setLastX(x); player:setLastY(y); player:setLastZ(0) end
    end)
end

local function symbolsApi()
    if OpRebirth.MapPins and OpRebirth.MapPins.symbolsApi then
        local api = OpRebirth.MapPins.symbolsApi()
        if api then return api end
    end
    local map = ISWorldMap_instance
    if not (map and map.mapAPI) then return nil end
    local api = nil
    pcall(function() api = map.mapAPI:getSymbolsAPIv2() end)
    if not api then pcall(function() api = map.mapAPI:getSymbolsAPI() end) end
    return api
end

local function isPlayerManualSymbol(sym)
    if not sym then return false end
    -- Skip vanilla built-in town labels and Knox Airspace's own non-user-defined auto-pins
    if sym.isUserDefined then
        local ok, userDef = pcall(function() return sym:isUserDefined() end)
        if ok and userDef == false then return false end
    end
    -- In multiplayer, only trust markers created by the local player
    if sym.isAuthorLocalPlayer then
        local ok, own = pcall(function() return sym:isAuthorLocalPlayer() end)
        if ok and own == false then return false end
    end
    -- Skip "NFZ" / "No-Fly" notes so the rescue heli never flies you into a No-Fly Zone label
    if sym.isText then
        local okT, isTxt = pcall(function() return sym:isText() end)
        if okT and isTxt then
            local txt = ""
            pcall(function()
                txt = (sym.getUntranslatedText and sym:getUntranslatedText())
                   or (sym.getTranslatedText and sym:getTranslatedText()) or ""
            end)
            if OpRebirth.MapPins and OpRebirth.MapPins.isNFZText and OpRebirth.MapPins.isNFZText(txt) then
                return false
            end
        end
    end
    local sx, sy = nil, nil
    pcall(function() sx, sy = sym:getWorldX(), sym:getWorldY() end)
    if not (sx and sy) or sx ~= sx or sy ~= sy or sx < 0 or sy < 0 then return false end
    if OpRebirth.MapPins and OpRebirth.MapPins.isOwnPin and OpRebirth.MapPins.isOwnPin(sx, sy) then
        return false
    end
    return true, sx, sy
end

--- The newest manual marker the player has put on their world map, or nil.
function Boarding.mapMarker()
    local api = symbolsApi()
    if not api then return nil end
    local count = 0
    pcall(function() count = api:getSymbolCount() end)
    if not count or count <= 0 then return nil end
    for i = count - 1, 0, -1 do
        local sym = nil
        pcall(function() sym = api:getSymbolByIndex(i) end)
        local ok, x, y = isPlayerManualSymbol(sym)
        if ok and x and y then return x, y end
    end
    return nil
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
        pcall(function() if ISWorldMap and ISWorldMap.ShowWorldMap then ISWorldMap.ShowWorldMap(0) end end)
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
        local modal = ISModalDialog:new(0, 0, 460, 170, getText("UI_OpRebirth_RescueAsk"), true, nil, Boarding.answer, nil)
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
            movePlayer(player, spot.x, spot.y)
            fadeIn(1.5)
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

function Boarding.clear()
    Boarding.landed = nil
    Boarding.asking = false
    Boarding.pending = nil
    Boarding.askedMs = 0
end

OpRebirth.handlers.rescue = function(args)
    if not args then return end
    Boarding.landed = {id = args.id, x = args.x, y = args.y, open = args.open,
                       untilMs = OpRebirth.nowMs() + ((args.wait or 120) + 30) * 1000}
    if OpRebirth.Effects then OpRebirth.Effects.mark("rescue", args.x, args.y, args.wait or 120) end
    local player = getPlayer()
    if player and args.open and OpRebirth.distance(player:getX(), player:getY(), args.x, args.y) < 300 then
        note(player, "UI_OpRebirth_RescueLanded")
    end
end

OpRebirth.handlers.boarded = function(args)
    if not (args and args.x and args.y) then return end
    Boarding.landed = nil
    Boarding.pending = {x = args.x, y = args.y, at = OpRebirth.nowMs() + Boarding.FADE_MS}
    fadeOut(1.5)
    local player = getPlayer()
    note(player, "UI_OpRebirth_RescueBoarded")
end

if not Boarding.registered and Events then
    Boarding.registered = true
    Events.OnTick.Add(function() pcall(Boarding.tick) end)
    if Events.OnMainMenuEnter then Events.OnMainMenuEnter.Add(Boarding.clear) end
    if Events.OnDisconnect then Events.OnDisconnect.Add(Boarding.clear) end
end

return Boarding
