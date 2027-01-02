-- Plytz's Knox Airspace: shared core.
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Small helpers every other file uses: settings, time, players and the message channel between the
-- authority (single-player game or server) and the clients that draw and play the flights.

local OpRebirth = _G.OpRebirth or {}
_G.OpRebirth = OpRebirth

OpRebirth.VERSION = "0.14.1"
OpRebirth.MOD_ID = "OperationRebirth"
OpRebirth.CHANNEL = "OpRebirth"

function OpRebirth.log(message)
    print("[Plytz's Knox Airspace] " .. tostring(message))
end

--- Safety checks. Game calls that can differ between game versions or other mods run inside pcall, so
--- one bad call can't break a flight. Each file swaps in a watched pcall that writes one line to the
--- game log (console.txt) the first time a given failure happens and counts the repeats, so a play
--- session shows what failed without a single error dialog for the player.
OpRebirth.checks = OpRebirth.checks or {failed = 0, kinds = 0, logged = 0, reported = 0, seen = {}}
OpRebirth.CHECK_LOG_LIMIT = 40    -- first-failure lines per session
OpRebirth.CHECK_KIND_LIMIT = 200  -- distinct failures remembered per session
local rawPcall = pcall

local function noteFailure(where, err)
    local checks = OpRebirth.checks
    checks.failed = checks.failed + 1
    local okText, text = rawPcall(tostring, err)
    text = okText and type(text) == "string" and text or "(no message)"
    if #text > 240 then text = string.sub(text, 1, 240) .. "..." end
    local key = tostring(where) .. ": " .. text
    local seen = checks.seen[key]
    if seen then
        checks.seen[key] = seen + 1
        return
    end
    if checks.kinds >= OpRebirth.CHECK_KIND_LIMIT then return end
    checks.kinds = checks.kinds + 1
    checks.seen[key] = 1
    if checks.logged < OpRebirth.CHECK_LOG_LIMIT then
        checks.logged = checks.logged + 1
        OpRebirth.log("check failed in " .. key)
    end
end

function OpRebirth.checkFailed(where, err)
    rawPcall(noteFailure, where, err)   -- noting a failure must never raise one
end

local function passOn(where, ok, ...)
    if not ok then OpRebirth.checkFailed(where, (...)) end
    return ok, ...
end

--- A pcall for one file ("Actions", "Visuals"...): same results as pcall, and failures are noted.
function OpRebirth.watch(where)
    return function(fn, ...)
        return passOn(where, rawPcall(fn, ...))
    end
end

--- One line for the status window.
function OpRebirth.checkSummary()
    local checks = OpRebirth.checks
    if checks.failed == 0 then return "Safety checks: none failed this session" end
    return "Safety checks: " .. checks.failed .. " failed this session (" .. checks.kinds
        .. " kinds; the first of each is in console.txt)"
end

--- Once a game day, if anything new failed, log how often each kind failed (the 3 most frequent).
function OpRebirth.checkReport()
    local checks = OpRebirth.checks
    if checks.failed == checks.reported then return false end
    checks.reported = checks.failed
    local top = {}
    for key, count in pairs(checks.seen) do
        top[#top + 1] = {key = key, count = count}
    end
    table.sort(top, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return a.key < b.key
    end)
    local parts = {}
    for i = 1, math.min(3, #top) do
        parts[#parts + 1] = top[i].count .. "x " .. top[i].key
    end
    OpRebirth.log("checks failed so far: " .. checks.failed .. " (" .. checks.kinds .. " kinds). Most: "
        .. table.concat(parts, " | "))
    return true
end

if Events and Events.EveryDays and not OpRebirth.checksRegistered then
    OpRebirth.checksRegistered = true
    Events.EveryDays.Add(function()
        local ok, err = rawPcall(OpRebirth.checkReport)
        if not ok then OpRebirth.checkFailed("Core", err) end
    end)
end

local pcall = OpRebirth.watch("Core")

--- Sandbox settings with defaults, so a world made before an option existed still works.
OpRebirth.DEFAULTS = {
    AirTraffic = 3, EvacuationDays = 7, ResponseDays = 30, AftermathDays = 0,
    MixCivilian = 5, MixPatrol = 6, MixAid = 4, MixGunship = 3, MixHostile = 2, MixJet = 0,
    FlyingWeather = 2, AirframeCondition = 2, RotorNoise = 3, AirspaceLimit = 2, InboundTiles = 1200,
    FlightPlanSeed = 0, FirstFlightDay = 0, QuietVanillaHelicopter = false, AirRaidSiren = true,
    SkyFadeDays = 120, BackgroundTraffic = 3, FakeoutChance = 20, ZoneAware = true,
    FlareAnswerChance = 60, LeafletChance = 35, CrashSalvage = true, RescueFlight = true,
    ShootDown = true, RotorWash = true, StrikeBeacons = true, IllumFlares = true,
    FinalEvacuation = true, Firebreak = true, VehicleDrops = true, Consequences = true,
    BaseNotice = true, BaseVisibility = 3, BaseRaids = true, Extortion = true, HordeDrags = true, RaidGapDays = 3,
    ALifeSquads = true, ALifeHelicopters = true, CrashWrecks = true, DropCrates = true,
    Territory = true, LastStands = true, AirBattles = 3,
    ExtendedEvents = true, SearchlightLock = true, SonicBoomAlarms = true, SprayerMist = true,
    CrashBlackBoxes = true,
    SkyMarket = true, FuelEconomy = true, PlayerLZ = true, AirWars = 3,
    ProtectVehicleInteriors = true, NoFlyZones = true, NoFlyRadius = 180, LZRefuelAid = true,
}

function OpRebirth.setting(name)
    local vars = SandboxVars and SandboxVars.OpRebirth
    local value = vars and vars[name]
    if value == nil then value = OpRebirth.DEFAULTS[name] end
    return value
end

--- Who runs the simulation: the single-player game or the server, never a multiplayer client.
function OpRebirth.isAuthority()
    return not (type(isClient) == "function" and isClient())
end

function OpRebirth.isServer()
    return type(isServer) == "function" and isServer()
end

function OpRebirth.worldHours()
    return getGameTime():getWorldAgeHours()
end

--- Days since the world started (day 0 is the first day).
function OpRebirth.day()
    return math.floor(OpRebirth.worldHours() / 24)
end

--- How much of the sky's traffic is left on a day, 1 at the outbreak down to 0 after SkyFadeDays
-- (0 = the sky never thins out). Pilots die, fuel runs out and bases fall as the infection spreads.
function OpRebirth.skyLeft(day)
    local fade = tonumber(OpRebirth.setting("SkyFadeDays")) or 0
    if fade <= 0 then return 1 end
    return OpRebirth.clamp(1 - (day or 0) / fade, 0, 1)
end

function OpRebirth.hourOfDay()
    return getGameTime():getHour()
end

local function usable(player)
    return player and not player:isDead() and not (instanceof and instanceof(player, "IsoAnimal"))
end

--- Living human players the authority can target.
function OpRebirth.players()
    local list = {}
    if OpRebirth.isServer() then
        local online = getOnlinePlayers()
        if online then
            for i = 0, online:size() - 1 do
                local player = online:get(i)
                if usable(player) then list[#list + 1] = player end
            end
        end
    else
        for i = 0, 3 do
            local player = getSpecificPlayer(i)
            if usable(player) then list[#list + 1] = player end
        end
    end
    return list
end

function OpRebirth.findPlayer(name)
    for _, player in ipairs(OpRebirth.players()) do
        if player:getUsername() == name then return player end
    end
    return nil
end

function OpRebirth.distance(ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    return math.sqrt(dx * dx + dy * dy)
end

function OpRebirth.clamp(value, low, high)
    if value < low then return low end
    if value > high then return high end
    return value
end

-- Real milliseconds; flights move in real time, sped up with the game's fast-forward.
--- True when a table has no entries. The game's Lua (Kahlua) has no next(), so walk it with pairs.
function OpRebirth.isEmpty(t)
    for _ in pairs(t) do return false end
    return true
end

--- Walk every loaded vehicle in the current cell. Build 42.23 changed IsoCell:getVehicles() from an
-- ArrayList to a java.util.Set (which has iterator()/size(), not get(i)). Handles both Set and
-- indexed List/mock collections. Callback fn(vehicle) may return true to stop early.
function OpRebirth.eachVehicle(fn)
    if type(fn) ~= "function" then return end
    local cell = type(getCell) == "function" and getCell() or nil
    if not cell then return end
    local vehicles = cell.getVehicles and cell:getVehicles() or nil
    if not vehicles then return end
    if vehicles.get ~= nil and vehicles.size ~= nil then
        for i = 0, vehicles:size() - 1 do
            local v = vehicles:get(i)
            if v and fn(v) == true then return end
        end
        return
    end
    if vehicles.iterator ~= nil then
        local it = vehicles:iterator()
        while it and it:hasNext() do
            local v = it:next()
            if v and fn(v) == true then return end
        end
        return
    end
    if ArrayList and ArrayList.new then
        local copy = ArrayList.new(vehicles)
        for i = 0, copy:size() - 1 do
            local v = copy:get(i)
            if v and fn(v) == true then return end
        end
    end
end

--- True for a "zombie" that is really a person. Project A-Life plays its NPCs with zombie bodies, marks
-- them (mod data ProjectALifeOwned) and asks other mods to leave them out of zombie handling. An
-- ordinary zombie's mod data is never created just to check.
function OpRebirth.isNpc(zombie)
    if not zombie then return false end
    local ok, npc = pcall(function()
        if zombie.hasModData and not zombie:hasModData() then return false end
        local data = zombie:getModData()
        return data ~= nil and data.ProjectALifeOwned == true
    end)
    return ok and npc == true
end

--- atan2 that also works if the game's Lua lacks math.atan2.
function OpRebirth.atan2(y, x)
    if math.atan2 then return math.atan2(y, x) end
    if x > 0 then return math.atan(y / x) end
    if x < 0 then return math.atan(y / x) + (y >= 0 and math.pi or -math.pi) end
    if y > 0 then return math.pi / 2 end
    if y < 0 then return -math.pi / 2 end
    return 0
end

function OpRebirth.nowMs()
    return getTimestampMs()
end

-- The game's speed buttons: paused, normal, fast, faster, fastest.
local SPEEDS = {[0] = 0, 1, 5, 20, 40}
function OpRebirth.speedFactor()
    if OpRebirth.isServer() then return 1 end
    -- a multiplayer client has no speed buttons: the server sets the pace, and the game's speed
    -- readings there aren't the player's to change
    if type(isClient) == "function" and isClient() then return 1 end
    if type(isGamePaused) == "function" and isGamePaused() then return 0 end
    if type(getGameSpeed) == "function" then return SPEEDS[getGameSpeed()] or 1 end
    return 1
end

--- Message from the authority to clients. In single player the client half runs in the same game.
OpRebirth.handlers = OpRebirth.handlers or {}
function OpRebirth.broadcast(command, args)
    if OpRebirth.isServer() then
        sendServerCommand(OpRebirth.CHANNEL, command, args)
    else
        local handler = OpRebirth.handlers[command]
        if handler then handler(args) end
    end
end

--- Message from the authority to one player's client.
function OpRebirth.sendTo(player, command, args)
    if OpRebirth.isServer() then
        sendServerCommand(player, OpRebirth.CHANNEL, command, args)
    else
        local handler = OpRebirth.handlers[command]
        if handler then handler(args) end
    end
end

return OpRebirth
