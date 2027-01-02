-- Plytz's Knox Airspace: the air-band radio (client).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- A player carrying a radio that is switched on hears the sky: inbound traffic is called out once with
-- its bearing and how far out it is, and crews' radio calls carry much further than a loudspeaker
-- (Effects.call). Hostile crews don't answer hails, so they are only "unidentified". A wreck's
-- emergency beacon keeps calling its bearing and distance for a while, so it can be found. Each
-- morning the radio tells what happened since the last report, and where from the listener.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Radio")
local Catalog = require "OpRebirth/Catalog"
local Visuals = require "OpRebirth/Visuals"

local Radio = {heard = {}, cache = {}, timer = 0}
OpRebirth.Radio = Radio

Radio.RANGE = 1600      -- tiles; inbound traffic closer than this is called out
Radio.CHATTER = 700     -- tiles; crew calls carry this far over the radio
Radio.CHECK_MS = 2000   -- how often a player's inventory is looked through for a radio
Radio.INTERVAL = 1      -- seconds between looks at the sky
Radio.DIRECTIONS = {"N", "NE", "E", "SE", "S", "SW", "W", "NW"}
Radio.ELT_RANGE = 2500   -- tiles; a crash's emergency beacon is heard this far
Radio.ELT_EVERY = 25     -- seconds between its calls
Radio.ELT_SECONDS = 480  -- how long it calls (real seconds)
Radio.ELT_FOUND = 15     -- tiles; a player this close has found the wreck, and the beacon goes quiet
Radio.elts = {}
Radio.REPORT_GAP = 6     -- seconds between the lines of the morning report
Radio.lines = {}         -- report lines still to be shown: {i = player index, text}
Radio.lineTimer = 0

function Radio.isRadio(item)
    if not item then return false end
    if type(instanceof) == "function" then
        if instanceof(item, "Radio") then return true end
        -- In-game Java items are userdata: every real radio/walkie-talkie is a Radio instance.
        -- Reject InventoryItem / Literature items like Base.RadioReceiver, Base.RadioTransmitter,
        -- or RadioMag1..3 whose type name contains "Radio" but have no DeviceData.
        if type(item) ~= "table" then return false end
    end
    if item.getDeviceData == nil then return false end
    local ok, fullType = pcall(function() return item:getType() end)
    return ok and type(fullType) == "string"
        and (fullType:find("Radio", 1, true) or fullType:find("WalkieTalkie", 1, true)) ~= nil
end

local function switchedOn(item)
    if not item or not Radio.isRadio(item) then return false end
    local ok, on = pcall(function()
        local dd = item.getDeviceData and item:getDeviceData()
        return dd ~= nil and dd.getIsTurnedOn ~= nil and dd:getIsTurnedOn() == true
    end)
    return ok and on == true
end

--- Is the player carrying a radio that is switched on: in hand, on the belt or in the main inventory?
-- (A dead battery switches a radio off, so it goes quiet too.)
function Radio.listening(player)
    if not player or Visuals.option("radio", true) == false then return false end
    local name = tostring(player:getUsername())
    local now = OpRebirth.nowMs()
    local cached = Radio.cache[name]
    if cached and now - cached.at < Radio.CHECK_MS then return cached.on end
    local on = false
    pcall(function()
        if switchedOn(player:getPrimaryHandItem()) or switchedOn(player:getSecondaryHandItem()) then
            on = true
            return
        end
        local items = player:getInventory():getItems()
        for i = 0, items:size() - 1 do
            if switchedOn(items:get(i)) then
                on = true
                return
            end
        end
    end)
    Radio.cache[name] = {at = now, on = on}
    return on
end

--- Compass point of (x, y) seen from (px, py): north is up the map (-y), east is +x.
function Radio.compass(px, py, x, y)
    local bearing = math.deg(OpRebirth.atan2(x - px, py - y))   -- clockwise from north
    if bearing < 0 then bearing = bearing + 360 end
    return Radio.DIRECTIONS[math.floor((bearing + 22.5) / 45) % 8 + 1]
end

--- "about 40 seconds" / "about 2 minutes" out, at the aircraft's cruising speed.
function Radio.eta(distance, speed)
    local seconds = distance / math.max(speed or 0, 10)
    if seconds < 50 then
        return getText("UI_OpRebirth_Radio_Seconds", tostring(math.max(10, math.floor(seconds / 10 + 0.5) * 10)))
    end
    return getText("UI_OpRebirth_Radio_Minutes", tostring(math.max(1, math.floor(seconds / 60 + 0.5))))
end

--- The line a player hears about a flight on its way in.
function Radio.inbound(flight, player)
    local event = Catalog.event(flight.event)
    if not event or event.silent == "none" then return nil end
    local aircraft = Catalog.aircraft(flight.aircraft) or {}
    local px, py = player:getX(), player:getY()
    local key = "UI_OpRebirth_Radio_Inbound"
    if event.hostile or event.silent == "unknown" then key = "UI_OpRebirth_Radio_Unknown"
    elseif aircraft.jet then key = "UI_OpRebirth_Radio_Fast" end
    local name = getText("UI_OpRebirth_Marker_" .. event.id)
    if flight.crew then name = flight.crew .. ", " .. name end
    return getText(key, name,
                   getText("UI_OpRebirth_Dir_" .. Radio.compass(px, py, flight.x, flight.y)),
                   Radio.eta(OpRebirth.distance(px, py, flight.x, flight.y), aircraft.speed))
end

local function halo(player, text, color)
    pcall(function()
        player:setHaloNote(text, math.floor(color[1] * 255), math.floor(color[2] * 255), math.floor(color[3] * 255), 500)
    end)
    if OpRebirth.RadioHUD then OpRebirth.RadioHUD.note(text, color) end
    Visuals.playAt("OpRebirth_RadioSquelch", player:getX(), player:getY(), 0.45, 40)
end

--- A wreck's emergency locator beacon starts calling.
function Radio.elt(x, y)
    Radio.elts[#Radio.elts + 1] = {x = x, y = y, left = Radio.ELT_SECONDS, wait = 4}
    local p = getSpecificPlayer and getSpecificPlayer(0)
    if p and OpRebirth.MapPins and Radio.listening(p) then OpRebirth.MapPins.add("crash", x, y) end
end

--- Emergency beacons call their bearing and distance to listening players every ELT_EVERY seconds,
-- until they run out or someone reaches the wreck. Returns how many lines were shown.
function Radio.tickElts(step)
    local keep, shown = {}, 0
    for _, elt in ipairs(Radio.elts) do
        elt.left, elt.wait = elt.left - step, elt.wait - step
        if elt.left > 0 and not elt.found then
            if elt.wait <= 0 then
                elt.wait = Radio.ELT_EVERY
                for i = 0, 3 do
                    local player = getSpecificPlayer(i)
                    if player and not player:isDead() then
                        local d = OpRebirth.distance(player:getX(), player:getY(), elt.x, elt.y)
                        if d <= Radio.ELT_FOUND then elt.found = true
                        elseif d <= Radio.ELT_RANGE and Radio.listening(player) then
                            halo(player, getText("UI_OpRebirth_Radio_Beacon",
                                 getText("UI_OpRebirth_Dir_" .. Radio.compass(player:getX(), player:getY(), elt.x, elt.y)),
                                 tostring(math.max(50, math.floor(d / 50 + 0.5) * 50))), {1.0, 0.45, 0.2})
                            shown = shown + 1
                        end
                    end
                end
            end
            if not elt.found then keep[#keep + 1] = elt end
        end
    end
    Radio.elts = keep
    return shown
end

--- "about 2 km northeast of you" / "about 300 m south of you"
function Radio.where(px, py, x, y)
    local d = OpRebirth.distance(px, py, x, y)
    local dir = getText("UI_OpRebirth_Dir_" .. Radio.compass(px, py, x, y))
    if d >= 1000 then return getText("UI_OpRebirth_Where_Km", tostring(math.floor(d / 500 + 0.5) / 2), dir) end
    return getText("UI_OpRebirth_Where_M", tostring(math.max(50, math.floor(d / 50 + 0.5) * 50)), dir)
end

--- One piece of news as a listener at (px, py) hears it, or nil when it has no words. A detail
-- (`w`: what was seen, how well known a place is) picks a more particular line when there is one.
function Radio.itemText(item, px, py)
    local where = item.x and Radio.where(px, py, item.x, item.y) or ""
    local who = item.c or getText("UI_OpRebirth_Report_Someone")
    local keys = {"UI_OpRebirth_Report_" .. tostring(item.k)}
    if item.w then table.insert(keys, 1, keys[1] .. "_" .. tostring(item.w)) end
    for _, key in ipairs(keys) do
        local text = getText(key, who, where)
        if text and text ~= key then return text end
    end
    return nil
end

--- The morning report as one player hears it: who, what and where from them, then what the sky is
-- saying about them: how well known their base is, and the side they stand out with.
function Radio.reportLines(args, player)
    local px, py = player:getX(), player:getY()
    local lines = {getText("UI_OpRebirth_Report_Open_" .. tostring(args.phase), tostring(args.day))}
    for _, item in ipairs(args.items or {}) do
        local text = Radio.itemText(item, px, py)
        if text then lines[#lines + 1] = text end
    end
    if #lines == 1 then lines[2] = getText("UI_OpRebirth_Report_Quiet") end
    local mine = args.players and args.players[player:getUsername()]
    if mine then
        local keys = {}
        if mine.tier and mine.tier ~= "hidden" then keys[#keys + 1] = "UI_OpRebirth_Report_Base_" .. mine.tier end
        if mine.side then keys[#keys + 1] = "UI_OpRebirth_Report_Side_" .. mine.side .. "_" .. tostring(mine.mood) end
        if mine.raid then keys[#keys + 1] = "UI_OpRebirth_Report_Raid_" .. mine.raid end
        for _, key in ipairs(keys) do
            local text = getText(key)
            if text and text ~= key then lines[#lines + 1] = text end
        end
    end
    return lines
end

--- The morning report reaches every local player carrying a switched-on radio, a line at a time.
function Radio.report(args)
    local queued = 0
    for i = 0, 3 do
        local player = getSpecificPlayer(i)
        if player and not player:isDead() and Radio.listening(player) then
            for _, text in ipairs(Radio.reportLines(args, player)) do
                Radio.lines[#Radio.lines + 1] = {i = i, text = text}
                queued = queued + 1
            end
        end
    end
    return queued
end
OpRebirth.handlers.report = function(args) Radio.report(args) end

--- Look at the sky: each flight on its way in is called out once, to the players listening. Returns
-- how many lines were shown.
function Radio.tick(dt)
    Radio.timer = Radio.timer - dt
    if Radio.timer > 0 then return 0 end
    Radio.timer = Radio.INTERVAL
    if #Radio.elts > 0 then Radio.tickElts(Radio.INTERVAL) end
    Radio.lineTimer = Radio.lineTimer - Radio.INTERVAL
    if #Radio.lines > 0 and Radio.lineTimer <= 0 then
        local line = table.remove(Radio.lines, 1)
        local player = getSpecificPlayer(line.i)
        if player then halo(player, line.text, {0.7, 0.9, 1.0}) end
        Radio.lineTimer = Radio.REPORT_GAP
        return 0   -- the report has the air; inbound calls wait for the next look
    end
    for id in pairs(Radio.heard) do
        if not Visuals.flights[id] then Radio.heard[id] = nil end
    end
    local shown = 0
    for i = 0, 3 do
        local player = getSpecificPlayer(i)
        if player and not player:isDead() then
            for id, flight in pairs(Visuals.flights) do
                if not flight.ambient and not flight.wing and not Radio.heard[id] and flight.state == "approach"
                   and OpRebirth.distance(player:getX(), player:getY(), flight.x, flight.y) <= Radio.RANGE
                   and Radio.listening(player) then
                    Radio.heard[id] = true
                    local text = Radio.inbound(flight, player)
                    local color = (Catalog.event(flight.event) or {}).color or {1, 1, 1}
                    if text then
                        halo(player, text, color)
                        shown = shown + 1
                        break   -- one line at a time; the next flight is called out on the next look
                    end
                end
            end
        end
    end
    return shown
end

if not Radio.registered and Events then
    Radio.registered = true
    local last = nil
    Events.OnTick.Add(function()
        local now = OpRebirth.nowMs()
        local dt = OpRebirth.clamp((now - (last or now)) / 1000, 0, 0.5)
        last = now
        pcall(Radio.tick, dt)
    end)
end

return Radio
