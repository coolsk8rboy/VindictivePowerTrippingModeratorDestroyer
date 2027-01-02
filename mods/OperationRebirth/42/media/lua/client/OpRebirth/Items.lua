-- Plytz's Knox Airspace: right-click actions for signal flares, leaflets, strike beacons and radios.
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.

require "ISUI/ISModalDialog"
local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Items")
local Catalog = require "OpRebirth/Catalog"

local Items = {}
OpRebirth.Items = Items

local function say(player, key)
    if player and player.Say then pcall(function() player:Say(getText(key)) end) end
end

--- Fire a flare from the player's inventory. Outdoors only: it has to be seen from the air.
function Items.fireFlare(item, playerNum)
    local player = getSpecificPlayer(playerNum or 0)
    if not player or not item then return false end
    local sq = player:getCurrentSquare()
    if not (sq and sq:isOutside()) then
        say(player, "UI_OpRebirth_FlareIndoors")
        return false
    end
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, "flare", {item = item:getID()})
    else
        local container = item:getContainer()
        if container then container:Remove(item) end
        if OpRebirth.Signals then OpRebirth.Signals.flare(player) end
    end
    say(player, "UI_OpRebirth_FlareFired")
    return true
end

--- Where a strike beacon held by the player marks its target: straight ahead of them.
Items.STRIKE_AHEAD = 35
function Items.strikeSpot(player)
    local fx, fy = 1, 0
    pcall(function()
        local dir = player:getForwardDirection()
        fx, fy = dir:getX(), dir:getY()
    end)
    local length = math.sqrt(fx * fx + fy * fy)
    if length < 0.01 then fx, fy, length = 1, 0, 1 end
    return player:getX() + fx / length * Items.STRIKE_AHEAD, player:getY() + fy / length * Items.STRIKE_AHEAD
end

--- Key a strike beacon: one airstrike on the spot the player faces. Outdoors only: it needs open sky.
function Items.callStrike(item, playerNum)
    local player = getSpecificPlayer(playerNum or 0)
    if not player or not item then return false end
    local sq = player:getCurrentSquare()
    if not (sq and sq:isOutside()) then
        say(player, "UI_OpRebirth_BeaconIndoors")
        return false
    end
    local x, y = Items.strikeSpot(player)
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, "beacon", {item = item:getID(), x = x, y = y})
    else
        local flight = OpRebirth.Signals and OpRebirth.Signals.strike(player, x, y)
        if not flight then
            say(player, "UI_OpRebirth_BeaconDead")
            return false
        end
        local container = item:getContainer()
        if container then container:Remove(item) end
    end
    say(player, "UI_OpRebirth_BeaconKeyed")
    return true
end

--- The title and text of a leaflet, from the notice it was printed with.
function Items.leafletText(item)
    local data = item and item:getModData() or {}
    if data.demand then   -- a raider's note: what they want, and by when
        return getText("UI_OpRebirth_Demand_Title"),
               getText("UI_OpRebirth_Demand_Text", tostring(data.demand), tostring((tonumber(data.due) or 0) + 1))
    end
    local phase = data.phase or "evacuation"
    local n = tonumber(data.n) or 1
    local base = "UI_OpRebirth_Leaflet_" .. tostring(phase) .. "_" .. n
    return getText(base .. "_Title"), getText(base .. "_Text")
end

function Items.readLeaflet(item)
    local title, text = Items.leafletText(item)
    local ok = pcall(function()
        local modal = ISModalDialog:new(0, 0, 520, 300, title .. "\n\n" .. text, false, nil, nil)
        modal:initialise()
        modal:addToUIManager()
    end)
    return ok
end

--- Is the item on the player (in their inventory or a bag they carry), not on the floor?
function Items.carried(item, playerNum)
    local ok, carried = pcall(function() return item:isInPlayerInventory() end)
    if ok then return carried == true end
    local player = getSpecificPlayer(playerNum or 0)
    return player ~= nil and item:getContainer() == player:getInventory()
end

local function unwrap(entry)
    if type(entry) == "table" and entry.items then return entry.items[1] end
    return entry
end

--- Shut off an active acoustic lure pod on the ground.
function Items.silenceLure(item, playerNum)
    local player = getSpecificPlayer(playerNum or 0)
    if not player or not item then return false end
    local data = item.getModData and item:getModData() or {}
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, "lure_off", {id = data.opRebirthLure})
        return true
    end
    local key = OpRebirth.Actions and OpRebirth.Actions.silenceLure(player, data.opRebirthLure)
    if key then say(player, key) return true end
    return false
end

--- Dismantle a silenced acoustic lure pod into a battery, electronics scrap and wire.
function Items.dismantleLure(item, playerNum)
    local player = getSpecificPlayer(playerNum or 0)
    if not player or not item then return false end
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, "lure_scrap", {item = item:getID()})
        return true
    end
    local key = OpRebirth.Actions and OpRebirth.Actions.dismantleLure(player, item)
    if key then say(player, key) return key == "UI_OpRebirth_LureDismantled" end
    return false
end

--- Decode a salvaged flight recorder (Black Box): pins a forgotten crash site on the world map.
function Items.decodeBlackBox(item, playerNum)
    local player = getSpecificPlayer(playerNum or 0)
    if not player or not item then return false end
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, "blackbox", {item = item:getID()})
        return true
    end
    local key = OpRebirth.Actions and OpRebirth.Actions.decodeBlackBox(player, item)
    if key then say(player, key) return key == "UI_OpRebirth_BlackBoxDecoded" end
    return false
end

local function isLureActive(item)
    local ok, active = pcall(function() return item:getModData().active == true end)
    return ok and active == true
end

function Items.fillMenu(playerNum, context, items)
    local flare, leaflet, beacon, radio, lure, blackbox = nil, nil, nil, nil, nil, nil
    for _, entry in ipairs(items or {}) do
        local item = unwrap(entry)
        local fullType = item and item.getFullType and item:getFullType()
        if item and not radio and OpRebirth.Radio and OpRebirth.Radio.isRadio(item) then radio = item end
        if fullType == Catalog.FLARE_ITEM and not flare then flare = item end
        if fullType == Catalog.LEAFLET_ITEM and not leaflet then leaflet = item end
        if fullType == Catalog.BEACON_ITEM and not beacon then beacon = item end
        if fullType == Catalog.LURE_ITEM and not lure then lure = item end
        if fullType == Catalog.BLACKBOX_ITEM and not blackbox then blackbox = item end
    end
    if flare and Items.carried(flare, playerNum) then
        context:addOption(getText("UI_OpRebirth_FireFlare"), flare, Items.fireFlare, playerNum)
    end
    if beacon and Items.carried(beacon, playerNum) then
        context:addOption(getText("UI_OpRebirth_CallStrike"), beacon, Items.callStrike, playerNum)
    end
    if leaflet then context:addOption(getText("UI_OpRebirth_ReadLeaflet"), leaflet, Items.readLeaflet, playerNum) end
    if blackbox then context:addOption(getText("UI_OpRebirth_DecodeBlackBox"), blackbox, Items.decodeBlackBox, playerNum) end
    if lure then
        if isLureActive(lure) then
            context:addOption(getText("UI_OpRebirth_LureShutOff"), lure, Items.silenceLure, playerNum)
        else
            context:addOption(getText("UI_OpRebirth_LureDismantle"), lure, Items.dismantleLure, playerNum)
        end
        return
    end
    -- any radio: Air-Band Sky Market / LZ radio console + the flight log of what's been heard on the air
    if radio and OpRebirth.RadioHUD and OpRebirth.RadioHUD.toggleMarket then
        context:addOption(getText("UI_OpRebirth_OpenMarket"), playerNum, OpRebirth.RadioHUD.toggleMarket)
    end
    if radio and OpRebirth.Log then context:addOption(getText("UI_OpRebirth_OpenLog"), playerNum, OpRebirth.Log.request) end
end

--- Helper to invoke an LZ action on SP directly or via client command in MP.
local function lzAction(playerNum, cmd, args)
    local player = getSpecificPlayer(playerNum or 0)
    if not player then return false end
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, cmd, args or {})
        return true
    end
    local LZ = OpRebirth.LZ
    if not LZ then return false end
    local key
    if cmd == "lz_mark" then key = LZ.mark(player, args and args.x, args and args.y)
    elseif cmd == "lz_upgrade" then key = LZ.upgrade(player)
    elseif cmd == "lz_lights" then key = LZ.toggleLights(player)
    elseif cmd == "lz_dismantle" then key = LZ.dismantle(player)
    elseif cmd == "lz_aid" then key = LZ.aid(player, args and args.side, args and args.kind) end
    if key then say(player, key) end
    return true
end

local function nfzAction(playerNum, cmd, args)
    local player = getSpecificPlayer(playerNum or 0)
    if not player then return false end
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, cmd, args or {})
        return true
    end
    local NoFly = OpRebirth.NoFly
    if not NoFly then return false end
    local key
    if cmd == "nfz_add" then key = NoFly.add(player, args and args.x, args and args.y)
    elseif cmd == "nfz_remove" then key = NoFly.removeNear(player, args and args.x, args and args.y) end
    if key then say(player, key) end
    return true
end

function Items.markLZ(sq, playerNum)
    local x, y = sq and sq:getX(), sq and sq:getY()
    return lzAction(playerNum, "lz_mark", {x = x, y = y})
end
function Items.upgradeLZ(_, playerNum) return lzAction(playerNum, "lz_upgrade") end
function Items.toggleLZLights(_, playerNum) return lzAction(playerNum, "lz_lights") end
function Items.dismantleLZ(_, playerNum) return lzAction(playerNum, "lz_dismantle") end
function Items.aidLZ(spec, playerNum) return lzAction(playerNum, "lz_aid", spec) end
function Items.addNFZ(sq, playerNum)
    local x, y = sq and sq:getX(), sq and sq:getY()
    return nfzAction(playerNum, "nfz_add", {x = x, y = y})
end
function Items.removeNFZ(sq, playerNum)
    local x, y = sq and sq:getX(), sq and sq:getY()
    return nfzAction(playerNum, "nfz_remove", {x = x, y = y})
end

--- World right-click menu: shut off/dismantle acoustic lures, AND simple 1-click Class I-III Landing Zone controls.
function Items.fillWorldMenu(playerNum, context, worldObjects, test)
    if test then return end
    local lure, clickSq = nil, nil
    for _, obj in ipairs(worldObjects or {}) do
        local sq = obj and obj.getSquare and obj:getSquare()
        if sq and not clickSq then clickSq = sq end
        local wos = sq and sq.getWorldObjects and sq:getWorldObjects()
        if wos then
            for i = 0, wos:size() - 1 do
                local wo = wos:get(i)
                local it = wo and wo.getItem and wo:getItem()
                if it and it.getFullType and it:getFullType() == Catalog.LURE_ITEM then
                    lure = it
                    break
                end
            end
        end
        if lure then break end
    end
    if lure then
        if isLureActive(lure) then
            context:addOption(getText("UI_OpRebirth_LureShutOff"), lure, Items.silenceLure, playerNum)
        else
            context:addOption(getText("UI_OpRebirth_LureDismantle"), lure, Items.dismantleLure, playerNum)
        end
        return
    end

    -- Simple Class I / II / III Landing Zone menu when right-clicking outdoor ground
    if OpRebirth.setting("PlayerLZ") == false or not clickSq then return end
    local outside = false
    pcall(function() outside = clickSq:isOutside() == true end)
    if not outside then return end
    local player = getSpecificPlayer(playerNum or 0)
    if not player then return end
    local pname = player:getUsername()
    local ownLZ = nil
    for _, lz in ipairs((OpRebirth.SkyFX and OpRebirth.SkyFX.lzs) or {}) do
        if lz.owner == pname then ownLZ = lz break end
    end
    if not ownLZ and OpRebirth.LZ and OpRebirth.LZ.of then ownLZ = OpRebirth.LZ.of(pname) end
    local cx, cy = clickSq:getX(), clickSq:getY()
    local nearOwn = ownLZ and OpRebirth.distance(cx, cy, ownLZ.x, ownLZ.y) <= (Catalog.LZ.nearReach or 8)
    if nearOwn then
        if (ownLZ.class or 1) == 1 then
            context:addOption(getText("UI_OpRebirth_LZ_Upgrade2Menu"), ownLZ, Items.upgradeLZ, playerNum)
        elseif ownLZ.class == 2 then
            context:addOption(getText("UI_OpRebirth_LZ_Upgrade3Menu"), ownLZ, Items.upgradeLZ, playerNum)
        elseif ownLZ.class >= 3 then
            context:addOption(getText("UI_OpRebirth_LZ_ToggleLightsMenu"), ownLZ, Items.toggleLZLights, playerNum)
        end
        if OpRebirth.setting("LZRefuelAid") ~= false then
            local aidOpt = context:addOption(getText("UI_OpRebirth_LZ_AidMenu"), nil, nil)
            local sub = context.getNew and context:getNew(context) or nil
            if sub and context.addSubMenu then
                context:addSubMenu(aidOpt, sub)
                sub:addOption(getText("UI_OpRebirth_LZ_AidFuelSurv"), {side = "survivors", kind = "fuel"}, Items.aidLZ, playerNum)
                sub:addOption(getText("UI_OpRebirth_LZ_AidFuelMil"), {side = "military", kind = "fuel"}, Items.aidLZ, playerNum)
                sub:addOption(getText("UI_OpRebirth_LZ_AidSupSurv"), {side = "survivors", kind = "supplies"}, Items.aidLZ, playerNum)
                sub:addOption(getText("UI_OpRebirth_LZ_AidSupMil"), {side = "military", kind = "supplies"}, Items.aidLZ, playerNum)
            else
                context:addOption(getText("UI_OpRebirth_LZ_AidFuelSurv"), {side = "survivors", kind = "fuel"}, Items.aidLZ, playerNum)
                context:addOption(getText("UI_OpRebirth_LZ_AidFuelMil"), {side = "military", kind = "fuel"}, Items.aidLZ, playerNum)
            end
        end
        context:addOption(getText("UI_OpRebirth_LZ_DismantleMenu"), ownLZ, Items.dismantleLZ, playerNum)
    else
        local labelKey = ownLZ and "UI_OpRebirth_LZ_MoveMenu" or "UI_OpRebirth_LZ_MarkMenu"
        context:addOption(getText(labelKey), clickSq, Items.markLZ, playerNum)
    end

    -- No-Fly Zone toggle on any ground tile
    if OpRebirth.setting("NoFlyZones") ~= false then
        local inNFZ = false
        local zones = (OpRebirth.SkyFX and OpRebirth.SkyFX.noFlyZones)
                   or (OpRebirth.NoFly and OpRebirth.NoFly.zones and OpRebirth.NoFly.zones()) or {}
        for _, z in ipairs(zones) do
            if OpRebirth.distance(cx, cy, z.x, z.y) <= (z.r or 180) then inNFZ = true break end
        end
        if inNFZ then
            context:addOption(getText("UI_OpRebirth_NFZ_RemoveMenu"), clickSq, Items.removeNFZ, playerNum)
        else
            context:addOption(getText("UI_OpRebirth_NFZ_AddMenu"), clickSq, Items.addNFZ, playerNum)
        end
    end
end

if not Items.registered and Events and Events.OnFillInventoryObjectContextMenu then
    Items.registered = true
    Events.OnFillInventoryObjectContextMenu.Add(Items.fillMenu)
    if Events.OnFillWorldObjectContextMenu then
        Events.OnFillWorldObjectContextMenu.Add(Items.fillWorldMenu)
    end
end

return Items
