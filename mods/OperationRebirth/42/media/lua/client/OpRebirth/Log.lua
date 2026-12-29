-- Plytz's Knox Airspace: the flight log (client).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Right-click a radio (or use the button on the options page) to open the flight log: how visible
-- your base is from the air and what gives it away, where you stand with the military, the survivors
-- and the raiders, the crews you've heard of and what became of them, and the latest news.

require "ISUI/ISModalDialog"
require "ISUI/ISModalRichText"
local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Log")
local Radio = require "OpRebirth/Radio"

local Log = {}
OpRebirth.Log = Log

Log.WIDTH, Log.HEIGHT = 620, 560

--- Ask for the log: single player builds it at once, a multiplayer client asks the server.
function Log.request(playerNum)
    local player = getSpecificPlayer(playerNum or 0)
    if not player then return false end
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, "log", {})
        return true
    end
    if not OpRebirth.Commands then return false end
    return Log.show(OpRebirth.Commands.log(player), player)
end

local function text(key, ...)
    local value = getText(key, ...)
    if not value or value == key then return nil end
    return value
end

local function standingWord(value)
    if value >= 25 then return getText("UI_OpRebirth_Mood_friendly") end
    if value <= -25 then return getText("UI_OpRebirth_Mood_hostile") end
    return getText("UI_OpRebirth_Mood_neutral")
end

--- The log as lines: {text, heading = true for a section's title}.
function Log.lines(data, player)
    local lines = {}
    local function add(line, heading) if line then lines[#lines + 1] = {text = line, heading = heading} end end
    add(getText("UI_OpRebirth_Log_Title", tostring(data.day or 1)), true)

    if data.baseOn then
        add(getText("UI_OpRebirth_Log_Base"), true)
        local base = data.base
        if base then
            add(text("UI_OpRebirth_Log_Tier_" .. tostring(base.tier)))
            add(getText("UI_OpRebirth_Log_Visibility", tostring(base.sig or 0)))
            if base.cause and base.tier ~= "hidden" then add(text("UI_OpRebirth_Log_Cause_" .. base.cause)) end
            local known = {}
            for _, side in ipairs({"military", "survivors", "raiders"}) do
                if base.known and base.known[side] then known[#known + 1] = getText("UI_OpRebirth_Side_" .. side) end
            end
            if #known > 0 then add(getText("UI_OpRebirth_Log_KnownBy", table.concat(known, ", "))) end
            if (base.people or 0) > 1 then add(getText("UI_OpRebirth_Log_People", tostring(base.people))) end
            local raid = data.raid
            if raid and raid.posture then
                local where = (raid.x and player) and Radio.where(player:getX(), player:getY(), raid.x, raid.y) or ""
                local day = raid.dueDay or raid.untilDay
                add(text("UI_OpRebirth_Log_Raid_" .. raid.posture, raid.crew or getText("UI_OpRebirth_Report_Someone"),
                         tostring(raid.n or ""), where, tostring((day or 0) + 1)))
            end
        else
            add(getText("UI_OpRebirth_Log_NoBase"))
        end
    end

    if data.standing then
        add(getText("UI_OpRebirth_Log_Standing"), true)
        for _, side in ipairs({"military", "survivors", "raiders"}) do
            local value = math.floor(data.standing[side] or 0)
            add(getText("UI_OpRebirth_Log_StandingLine", getText("UI_OpRebirth_Side_" .. side), tostring(value), standingWord(value)))
        end
    end

    if data.territory then
        local sky = data.territory
        local function owner(o) return getText("UI_OpRebirth_Owner_" .. tostring(o)) end
        add(getText("UI_OpRebirth_Log_Territory"), true)
        add(getText("UI_OpRebirth_Log_SectorHere", tostring(sky.label), owner(sky.o)))
        for _, near in ipairs(sky.around or {}) do
            add(getText("UI_OpRebirth_Log_SectorAround", tostring(near.dir), tostring(near.label), owner(near.o)))
        end
        if sky.stand then
            add(getText("UI_OpRebirth_Log_Stand", tostring(sky.stand.label), owner(sky.stand.side), tostring(sky.stand.hold)))
        end
    end

    add(getText("UI_OpRebirth_Log_Crews"), true)
    if not data.crews or #data.crews == 0 then add(getText("UI_OpRebirth_Log_NoCrews")) end
    for _, crew in ipairs(data.crews or {}) do
        local status = getText("UI_OpRebirth_Log_Status_" .. tostring(crew.status), tostring((crew.day or 0) + 1))
        add(getText("UI_OpRebirth_Log_CrewLine", crew.c, getText("UI_OpRebirth_Side_" .. tostring(crew.side)),
                    getText("UI_OpRebirth_Trait_" .. tostring(crew.trait)), status))
    end

    add(getText("UI_OpRebirth_Log_News"), true)
    local px, py = player and player:getX() or 0, player and player:getY() or 0
    local any = false
    for _, item in ipairs(data.news or {}) do
        local said = Radio.itemText(item, px, py)
        if said then
            said = said:gsub("^%[Radio%]%s*", "")
            add(getText("UI_OpRebirth_Log_NewsLine", tostring((item.d or 0) + 1), said))
            any = true
        end
    end
    if not any then add(getText("UI_OpRebirth_Log_NoNews")) end
    return lines
end

--- Show the log in a window: rich text where the game has it, a plain dialog otherwise.
function Log.show(data, player)
    if not data then return false end
    local lines = Log.lines(data, player or getPlayer())
    local rich, plain = {}, {}
    for _, line in ipairs(lines) do
        if line.heading then
            rich[#rich + 1] = " <LINE> <RGB:1,0.82,0.45> " .. line.text .. " <RGB:0.9,0.9,0.9> "
            plain[#plain + 1] = "\n" .. string.upper(line.text)
        else
            rich[#rich + 1] = " <LINE> " .. line.text
            plain[#plain + 1] = line.text
        end
    end
    local shown = false
    if ISModalRichText then
        shown = pcall(function()
            local modal = ISModalRichText:new(0, 0, Log.WIDTH, Log.HEIGHT, table.concat(rich, ""), false, nil, nil, 0)
            modal:initialise()
            modal:addToUIManager()
        end)
    end
    if not shown then
        shown = pcall(function()
            local modal = ISModalDialog:new(0, 0, Log.WIDTH, Log.HEIGHT, table.concat(plain, "\n"), false, nil, nil)
            modal:initialise()
            modal:addToUIManager()
        end)
    end
    return shown
end

OpRebirth.handlers.log = function(args) Log.show(args, getPlayer()) end

return Log
