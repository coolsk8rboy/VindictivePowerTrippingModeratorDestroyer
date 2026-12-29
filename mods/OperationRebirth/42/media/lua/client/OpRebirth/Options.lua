-- Plytz's Knox Airspace: Options > Mods page (per player, saved by the game).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.

require "PZAPI/ModOptions"
require "ISUI/ISModalDialog"
local OpRebirth = require "OpRebirth/Core"
local Catalog = require "OpRebirth/Catalog"
local Visuals = require "OpRebirth/Visuals"

local Options = {}
OpRebirth.Options = Options

function Options.show(text)
    local modal = ISModalDialog:new(0, 0, 560, 220, text, false, nil, nil)
    modal:initialise()
    modal:addToUIManager()
end

OpRebirth.handlers.message = function(args) if args and args.text then Options.show(args.text) end end

local function inWorld() return getPlayer() ~= nil end

local function selectedEvent(page)
    local option = page:getOption("testEvent")
    local index = option and option:getValue() or 1
    local event = Catalog.EVENTS[index]
    return event and event.id
end

local function run(command, args)
    if not inWorld() then Options.show(getText("UI_OpRebirth_NeedWorld")) return end
    if isClient() then
        sendClientCommand(OpRebirth.CHANNEL, command, args or {})
        return
    end
    local commands = OpRebirth.Commands
    if not commands then Options.show(getText("UI_OpRebirth_NeedWorld")) return end
    if command == "test" then Options.show(getText(commands.test(getPlayer(), args.event)) .. "\n\n" .. Visuals.status())
    elseif command == "stop" then Options.show(getText(commands.stop(getPlayer())))
    elseif command == "siren" then Options.show(getText(commands.siren(getPlayer())))
    elseif command == "finale" then Options.show(getText(commands.finale(getPlayer())))
    elseif command == "report" then Options.show(commands.report() .. "\n\n" .. Visuals.status())
    elseif command == "log" and OpRebirth.Log then OpRebirth.Log.request(0) end
end

local page = PZAPI.ModOptions:getOptions(OpRebirth.MOD_ID)
if not page then
    page = PZAPI.ModOptions:create(OpRebirth.MOD_ID, getText("UI_OpRebirth_Title"))
    page:addDescription(getText("UI_OpRebirth_Description"))
    page:addTickBox("markers", getText("UI_OpRebirth_Markers"), true, getText("UI_OpRebirth_MarkersTooltip"))
    page:addTickBox("calls", getText("UI_OpRebirth_Calls"), false, getText("UI_OpRebirth_CallsTooltip"))
    page:addTickBox("radio", getText("UI_OpRebirth_Radio"), true, getText("UI_OpRebirth_RadioTooltip"))
    page:addTickBox("models", getText("UI_OpRebirth_Models"), true, getText("UI_OpRebirth_ModelsTooltip"))
    page:addTickBox("skyfx", getText("UI_OpRebirth_SkyFX"), true, getText("UI_OpRebirth_SkyFXTooltip"))
    page:addTickBox("mappins", getText("UI_OpRebirth_MapPins"), true, getText("UI_OpRebirth_MapPinsTooltip"))
    page:addTickBox("radiohud", getText("UI_OpRebirth_RadioHUD"), true, getText("UI_OpRebirth_RadioHUDTooltip"))
    page:addTickBox("background", getText("UI_OpRebirth_Background"), true, getText("UI_OpRebirth_BackgroundTooltip"))
    local volume = page:addComboBox("volume", getText("UI_OpRebirth_Volume"), getText("UI_OpRebirth_VolumeTooltip"))
    for level = 0, 10 do volume:addItem(tostring(level * 10), level == 8) end   -- no "%": the game formats item text
    local events = page:addComboBox("testEvent", getText("UI_OpRebirth_TestEvent"), getText("UI_OpRebirth_TestEventTooltip"))
    for index, event in ipairs(Catalog.EVENTS) do events:addItem(getText("UI_OpRebirth_Marker_" .. event.id), index == 1) end
    page:addButton("test", getText("UI_OpRebirth_Test"), getText("UI_OpRebirth_TestTooltip"), function()
        run("test", {event = selectedEvent(page)})
    end)
    page:addButton("siren", getText("UI_OpRebirth_Siren"), getText("UI_OpRebirth_SirenTooltip"), function() run("siren") end)
    page:addButton("finale", getText("UI_OpRebirth_Finale"), getText("UI_OpRebirth_FinaleTooltip"), function() run("finale") end)
    page:addButton("stop", getText("UI_OpRebirth_Stop"), getText("UI_OpRebirth_StopTooltip"), function() run("stop") end)
    page:addButton("report", getText("UI_OpRebirth_Report"), getText("UI_OpRebirth_ReportTooltip"), function() run("report") end)
    page:addButton("log", getText("UI_OpRebirth_LogButton"), getText("UI_OpRebirth_LogTooltip"), function() run("log") end)
end

-- The volume box stores the index of the chosen entry (1 = 0% ... 11 = 100%); Visuals wants 0..10.
local baseOption = Visuals.option
function Visuals.option(name, default)
    local value = baseOption(name, nil)
    if name == "volume" then
        if type(value) == "number" then return value - 1 end
        return default
    end
    if value == nil then return default end
    return value
end

return Options
