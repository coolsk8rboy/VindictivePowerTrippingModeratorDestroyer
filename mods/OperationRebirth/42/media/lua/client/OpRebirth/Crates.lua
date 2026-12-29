-- Plytz's Knox Airspace: right-click a landed supply crate to break it down once it's empty.
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Supply drops land as our crate model (server/OpRebirth/Actions.lua). Emptied, it would sit there for
-- good, so it can be broken down for its planks and nails. The server does the breaking.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Crates")
local Catalog = require "OpRebirth/Catalog"

local Crates = {}
OpRebirth.Crates = Crates

function Crates.isCrate(vehicle)
    local ok, name = pcall(function() return vehicle:getScriptName() end)
    local crate = Catalog.MODELS.crate
    return ok and name ~= nil and (name == crate or "Base." .. name == crate)
end

function Crates.isEmpty(vehicle)
    local ok, empty = pcall(function()
        return vehicle:getPartById(Catalog.MODELS.cratePart):getItemContainer():isEmpty()
    end)
    return not ok or empty == true
end

local function say(player, key)
    if player and player.Say then pcall(function() player:Say(getText(key)) end) end
end

function Crates.breakDown(player, vehicle)
    if not (player and vehicle) then return end
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, "crate", {id = vehicle:getId()})
    elseif OpRebirth.Actions then
        local key = OpRebirth.Actions.breakCrate(player, vehicle)
        if key then say(player, key) end
    end
end

--- Add "Break down the supply crate" to a crate's right-click menu, greyed out while it holds anything.
function Crates.addOption(player, context, vehicle)
    if not (player and context and vehicle and Crates.isCrate(vehicle)) then return nil end
    local option = context:addOption(getText("UI_OpRebirth_BreakCrate"), player, Crates.breakDown, vehicle)
    if not Crates.isEmpty(vehicle) then
        option.notAvailable = true
        pcall(function()
            local tip = ISToolTip:new()
            tip:initialise()
            tip:setVisible(false)
            tip.description = getText("UI_OpRebirth_CrateNotEmpty")
            option.toolTip = tip
        end)
    end
    return option
end

--- Wrap the game's right-click menu for vehicles once every client file has loaded.
function Crates.hook()
    if Crates.hooked or not (ISVehicleMenu and ISVehicleMenu.FillMenuOutsideVehicle) then return end
    Crates.hooked = true
    local original = ISVehicleMenu.FillMenuOutsideVehicle
    ISVehicleMenu.FillMenuOutsideVehicle = function(player, context, vehicle, test)
        local result = original(player, context, vehicle, test)
        if not test then pcall(Crates.addOption, player, context, vehicle) end
        return result
    end
end

if Events and Events.OnGameStart and not Crates.registered then
    Crates.registered = true
    Events.OnGameStart.Add(Crates.hook)
end

return Crates
