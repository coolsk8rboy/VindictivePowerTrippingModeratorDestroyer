-- Plytz's Knox Airspace: test flights and schedule reports asked for from the options page.
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Single player calls these directly. In multiplayer only admins may launch or stop test flights;
-- anyone may fire the signal flares they carry.

local OpRebirth = require "OpRebirth/Core"
local Catalog = require "OpRebirth/Catalog"

local Commands = {}
OpRebirth.Commands = Commands

local function allowed(player)
    if not OpRebirth.isServer() then return true end
    local access = player and player:getAccessLevel()
    return access ~= nil and access ~= "" and access ~= "None" and access ~= "none"
end

--- Launch a test flight of `eventId` toward `player`. Returns a translation key for the result.
function Commands.test(player, eventId)
    if not allowed(player) then return "UI_OpRebirth_TestNotAllowed" end
    if not Catalog.event(eventId) then return "UI_OpRebirth_TestUnknown" end
    for _, flight in pairs(OpRebirth.Flights.list) do
        if flight.test and flight.target == player:getUsername() then return "UI_OpRebirth_TestBusy" end
    end
    if OpRebirth.Flights.launch(eventId, {player = player, test = true}) then return "UI_OpRebirth_TestStarted" end
    return "UI_OpRebirth_TestFailed"
end

function Commands.siren(player)
    if not allowed(player) then return "UI_OpRebirth_TestNotAllowed" end
    if OpRebirth.Scheduler.soundSiren(player) then return "UI_OpRebirth_SirenStarted" end
    return "UI_OpRebirth_TestFailed"
end

--- Start the last evacuation now, to see it without waiting for the evacuation's last evening.
function Commands.finale(player)
    if not allowed(player) then return "UI_OpRebirth_TestNotAllowed" end
    if OpRebirth.Specials and OpRebirth.Specials.start("finale", player) then return "UI_OpRebirth_FinaleStarted" end
    return "UI_OpRebirth_TestFailed"
end

function Commands.stop(player)
    if not allowed(player) then return "UI_OpRebirth_TestNotAllowed" end
    for id, flight in pairs(OpRebirth.Flights.list) do
        if flight.test then OpRebirth.Flights.remove(id, "stopped") end
    end
    return "UI_OpRebirth_TestStopped"
end

--- A plain-text report of the flights in the air and the next scheduled events.
function Commands.report()
    local lines = {}
    lines[#lines + 1] = "Day " .. OpRebirth.day() .. ", " .. string.format("%02d:00", OpRebirth.hourOfDay())
    local phase, into = OpRebirth.Scheduler.phaseOn(OpRebirth.day())
    lines[#lines + 1] = phase and string.format("Phase: %s, day %d of it", getText("UI_OpRebirth_Phase_" .. phase), into + 1)
        or getText("UI_OpRebirth_Phase_quiet")
    for _, flight in pairs(OpRebirth.Flights.list) do
        lines[#lines + 1] = string.format("In the air: %s (%s), %s", getText("UI_OpRebirth_Marker_" .. flight.event),
            flight.state, flight.test and "test" or tostring(flight.target))
    end
    local now = OpRebirth.worldHours()
    local pending = OpRebirth.Scheduler.pending(6)
    if #pending == 0 then lines[#lines + 1] = getText("UI_OpRebirth_NothingPlanned") end
    for _, entry in ipairs(pending) do
        local hours = entry.due - now
        lines[#lines + 1] = string.format("Planned: %s in %.1f game hours", getText("UI_OpRebirth_Marker_" .. entry.event), math.max(0, hours))
    end
    return table.concat(lines, "\n")
end

--- The flight log: the player's base, where they stand with each side, the crews they've heard of
-- and the latest news. Plain data; the client words it (Log.lua).
Commands.LOG_NEWS = 8
function Commands.log(player)
    local name = player and player:getUsername() or ""
    local out = {day = OpRebirth.day() + 1, phase = OpRebirth.Scheduler.phaseOn(OpRebirth.day()) or "aftermath"}
    if OpRebirth.Base and OpRebirth.setting("BaseNotice") ~= false then
        out.baseOn = true
        out.base = OpRebirth.Base.summary(name)
        if out.base and OpRebirth.Raids then out.raid = OpRebirth.Raids.summary(OpRebirth.Base.of(name)) end
    end
    if OpRebirth.Sides then
        local standing = OpRebirth.Sides.of(name)
        out.standing = {military = standing.military, survivors = standing.survivors, raiders = standing.raiders}
    end
    local Story = OpRebirth.Story
    if Story then
        local crews = {}
        for crewName, crew in pairs(Story.state().crews) do
            crews[#crews + 1] = {c = crewName, pool = crew.pool, status = crew.status, day = crew.day,
                                 side = OpRebirth.Sides and OpRebirth.Sides.side({crew = crewName, event = ""}) or nil,
                                 trait = OpRebirth.Sides and OpRebirth.Sides.trait(crewName, crew.pool) or nil}
        end
        table.sort(crews, function(a, b) return a.c < b.c end)
        out.crews = crews
        local news = {}
        local story = Story.state().story
        for i = #story, math.max(1, #story - Commands.LOG_NEWS + 1), -1 do
            local e = story[i]
            news[#news + 1] = {k = e.k, c = e.c, x = e.x, y = e.y, d = e.d, w = e.w, t = e.t}
        end
        out.news = news
    end
    if OpRebirth.Territory then
        local ok, sky = pcall(OpRebirth.Territory.summary, player)
        if ok then out.territory = sky end
    end
    return out
end

if not Commands.registered and Events then
    Commands.registered = true
    Events.OnClientCommand.Add(function(module, command, player, args)
        if module ~= OpRebirth.CHANNEL or not player then return end
        if command == "flare" then
            if OpRebirth.Signals then OpRebirth.Signals.fireFrom(player, args and args.item) end
            return
        end
        if command == "beacon" then
            if OpRebirth.Signals and args then OpRebirth.Signals.beaconFrom(player, args.item, args.x, args.y) end
            return
        end
        if command == "shots" then
            if OpRebirth.Base and args then OpRebirth.Base.shots(player, args.n, args.x, args.y) end
            return
        end
        if command == "log" then
            OpRebirth.sendTo(player, "log", Commands.log(player))
            return
        end
        if command == "crate" then
            local vehicle = args and OpRebirth.Actions.vehicleById(args.id)
            local key = vehicle and OpRebirth.Actions.breakCrate(player, vehicle)
            if key then sendServerCommand(player, OpRebirth.CHANNEL, "message", {text = getText(key)}) end
            return
        end
        if command == "lure_off" then
            local key = OpRebirth.Actions.silenceLure(player, args and args.id)
            if key then sendServerCommand(player, OpRebirth.CHANNEL, "message", {text = getText(key)}) end
            return
        end
        if command == "lure_scrap" then
            local key = args and OpRebirth.Actions.dismantleLure(player, args.item)
            if key then sendServerCommand(player, OpRebirth.CHANNEL, "message", {text = getText(key)}) end
            return
        end
        if command == "blackbox" then
            local key = args and OpRebirth.Actions.decodeBlackBox(player, args.item)
            if key then sendServerCommand(player, OpRebirth.CHANNEL, "message", {text = getText(key)}) end
            return
        end
        if command == "lz_mark" and OpRebirth.LZ then
            local key = OpRebirth.LZ.mark(player, args and args.x, args and args.y)
            if key then sendServerCommand(player, OpRebirth.CHANNEL, "message", {text = getText(key)}) end
            return
        end
        if command == "lz_upgrade" and OpRebirth.LZ then
            local key = OpRebirth.LZ.upgrade(player)
            if key then sendServerCommand(player, OpRebirth.CHANNEL, "message", {text = getText(key)}) end
            return
        end
        if command == "lz_lights" and OpRebirth.LZ then
            local key = OpRebirth.LZ.toggleLights(player)
            if key then sendServerCommand(player, OpRebirth.CHANNEL, "message", {text = getText(key)}) end
            return
        end
        if command == "lz_dismantle" and OpRebirth.LZ then
            local key = OpRebirth.LZ.dismantle(player)
            if key then sendServerCommand(player, OpRebirth.CHANNEL, "message", {text = getText(key)}) end
            return
        end
        if command == "lz_order" and OpRebirth.LZ then
            local key = OpRebirth.LZ.order(player, args and args.service, args and args.side)
            if key then sendServerCommand(player, OpRebirth.CHANNEL, "message", {text = getText(key)}) end
            return
        end
        if command == "lz_aid" and OpRebirth.LZ then
            local key = OpRebirth.LZ.aid(player, args and args.side, args and args.kind)
            if key then sendServerCommand(player, OpRebirth.CHANNEL, "message", {text = getText(key)}) end
            return
        end
        if command == "nfz_add" and OpRebirth.NoFly then
            local key = OpRebirth.NoFly.add(player, args and args.x, args and args.y, args and args.r)
            if key then sendServerCommand(player, OpRebirth.CHANNEL, "message", {text = getText(key)}) end
            return
        end
        if command == "nfz_remove" and OpRebirth.NoFly then
            local key = OpRebirth.NoFly.removeNear(player, args and args.x, args and args.y)
            if key then sendServerCommand(player, OpRebirth.CHANNEL, "message", {text = getText(key)}) end
            return
        end
        if command == "nfz_sync" and OpRebirth.NoFly then
            OpRebirth.NoFly.syncMapZones(player, args and args.list)
            return
        end
        if command == "market_sync" then
            if OpRebirth.LZ then OpRebirth.LZ.publish(player) end
            if OpRebirth.Market then OpRebirth.Market.publish(player) end
            if OpRebirth.NoFly then OpRebirth.NoFly.publish(player) end
            return
        end
        if command == "hit" then
            if args and args.id then OpRebirth.Flights.hit(tonumber(args.id), player, args.p) end
            return
        end
        local reply
        if command == "board" and OpRebirth.Rescue then
            local key = OpRebirth.Rescue.board(player, args and args.x, args and args.y)
            if key ~= "UI_OpRebirth_RescueBoarded" then reply = getText(key) end
        end
        if command == "test" then reply = getText(Commands.test(player, args and args.event))
        elseif command == "stop" then reply = getText(Commands.stop(player))
        elseif command == "siren" then reply = getText(Commands.siren(player))
        elseif command == "finale" then reply = getText(Commands.finale(player))
        elseif command == "report" then reply = Commands.report() end
        if reply then sendServerCommand(player, OpRebirth.CHANNEL, "message", {text = reply}) end
    end)
end

return Commands
