-- Plytz's Knox Airspace: flight planner (single-player game or server only).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- The world moves through outbreak phases (evacuation, military response, aftermath). Each game day
-- the planner draws that day's flights from a seeded generator: how many from Air traffic, which ones
-- from the Mix weights of the groups active in the current phase, and when from each event's flying
-- hours. Same seed and day, same flights. Every ten game minutes due flights take off if the airspace
-- and weather allow, or circle back an hour later (at most six times). The plan lives in world mod data.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Scheduler")
local Catalog = require "OpRebirth/Catalog"

local Scheduler = {}
OpRebirth.Scheduler = Scheduler

Scheduler.MAX_RETRIES = 6
Scheduler.STALE_HOURS = 30

function Scheduler.state()
    local data = ModData.getOrCreate("OperationRebirth")
    data.plan = data.plan or {}
    data.drawnThrough = data.drawnThrough or -1
    data.seed = data.seed or 0
    return data
end

---------------------------------------------------------------- seeded draws
-- Park-Miller minimal standard generator: exact in Lua's doubles, identical on every machine.
local MODULUS, MULTIPLIER = 2147483647, 16807

function Scheduler.generator(seed, day)
    local state = (math.floor(seed) * 7919 + math.floor(day) * 104729 + 12345) % MODULUS
    if state <= 0 then state = state + MODULUS - 1 end
    for _ = 1, 3 do state = (state * MULTIPLIER) % MODULUS end   -- spread nearby seeds apart
    return function()
        state = (state * MULTIPLIER) % MODULUS
        return state / MODULUS
    end
end

---------------------------------------------------------------- outbreak phases
--- The phase a day of the world falls in, and how far into it; nil once the sky has gone quiet.
function Scheduler.phaseOn(day)
    local start = 0
    for _, phase in ipairs(Catalog.PHASES) do
        local length = math.max(0, math.floor(OpRebirth.setting(phase.days) or 0))
        if phase.open and length == 0 then return phase.id, day - start end
        if day < start + length then return phase.id, day - start end
        start = start + length
    end
    return nil
end

local function belongs(event, phase)
    for _, id in ipairs(event.phases or {}) do
        if id == phase then return true end
    end
    return false
end

--- Events that can fly in a phase, each with its weight: the group's Mix value shared among its members
-- (weighted by each event's optional `weight`, default 1, so rare spectacles don't crowd out core flights).
function Scheduler.roster(phase)
    local extended = OpRebirth.setting("ExtendedEvents") ~= false
    local members = {}
    for _, event in ipairs(Catalog.EVENTS) do
        if belongs(event, phase) and (extended or not event.extended) then
            members[event.group] = members[event.group] or {}
            table.insert(members[event.group], event)
        end
    end
    local roster, total = {}, 0
    for group, events in pairs(members) do
        local mix = math.max(0, OpRebirth.setting(Catalog.GROUPS[group]) or 0)
        if mix > 0 then
            local sum = 0
            for _, event in ipairs(events) do sum = sum + (event.weight or 1) end
            for _, event in ipairs(events) do
                local weight = mix * ((event.weight or 1) / sum)
                roster[#roster + 1] = {event = event, weight = weight}
                total = total + weight
            end
        end
    end
    table.sort(roster, function(a, b) return a.event.id < b.event.id end)   -- stable order for the seed
    return roster, total
end

local function pick(roster, total, draw)
    local point = draw() * total
    for _, entry in ipairs(roster) do
        point = point - entry.weight
        if point < 0 then return entry.event end
    end
    return roster[#roster].event
end

local function takeoffHour(event, draw)
    local from, to = event.hours[1], event.hours[2]
    if to < from then to = to + 24 end   -- a night window runs past midnight
    return from + draw() * math.max(0.5, to - from + 1)
end

---------------------------------------------------------------- air-raid siren
-- The siren sounds once on the first day of the evacuation and once on the first day of the military
-- response, at a seeded hour between 9 and 16. It is a plan entry like a flight, with event "siren".
function Scheduler.planSiren(day, phase)
    if not OpRebirth.setting("AirRaidSiren") then return false end
    if phase ~= "evacuation" and phase ~= "response" then return false end
    if day > 0 and Scheduler.phaseOn(day - 1) == phase then return false end
    local draw = Scheduler.generator((OpRebirth.setting("FlightPlanSeed") or 0) + 500000, day)
    table.insert(Scheduler.state().plan, {event = "siren", due = day * 24 + 9 + draw() * 7, retries = 0})
    return true
end

--- Sound the siren somewhere off in town, 80 to 160 tiles from a player, for every client to hear.
function Scheduler.soundSiren(player)
    local players = OpRebirth.players()
    player = player or players[ZombRand(math.max(1, #players)) + 1]
    if not player then return false end
    local angle = ZombRandFloat(0, math.pi * 2)
    local far = ZombRandFloat(80, 160)
    local x, y = player:getX() + math.cos(angle) * far, player:getY() + math.sin(angle) * far
    OpRebirth.broadcast("siren", {x = x, y = y})
    local level = math.floor(OpRebirth.clamp(OpRebirth.setting("RotorNoise") or 3, 1, #Catalog.NOISE))
    if Catalog.NOISE[level] > 0 and type(addSound) == "function" then
        addSound(nil, math.floor(x), math.floor(y), 0, math.floor(200 * Catalog.NOISE[level]), 100)
    end
    OpRebirth.log("air-raid siren at " .. math.floor(x) .. "," .. math.floor(y))
    return true
end

---------------------------------------------------------------- planning
--- Draw one day's flights into the plan. Returns how many were added.
function Scheduler.drawDay(day)
    local data = Scheduler.state()
    data.drawnThrough = math.max(data.drawnThrough, day)
    local phase = Scheduler.phaseOn(day)
    Scheduler.planSiren(day, phase)
    if day < math.floor(OpRebirth.setting("FirstFlightDay") or 0) then return 0 end
    if not phase then return 0 end
    local roster, total = Scheduler.roster(phase)
    local level = math.floor(OpRebirth.clamp(OpRebirth.setting("AirTraffic") or 3, 1, #Catalog.TRAFFIC))
    local average = Catalog.TRAFFIC[level] * OpRebirth.skyLeft(day)
    if total <= 0 or average <= 0 then return 0 end
    local draw = Scheduler.generator(OpRebirth.setting("FlightPlanSeed") or 0, day)
    local count = math.floor(average)
    if draw() < average - count then count = count + 1 end
    for _ = 1, count do
        local event = pick(roster, total, draw)
        table.insert(data.plan, {event = event.id, due = day * 24 + takeoffHour(event, draw), retries = 0})
    end
    table.sort(data.plan, function(a, b) return a.due < b.due end)
    return count
end

--- Bring the plan up to today. A new seed throws the old plan away first.
function Scheduler.refresh()
    local data = Scheduler.state()
    local seed = OpRebirth.setting("FlightPlanSeed") or 0
    if seed ~= data.seed then
        data.plan = {}
        data.drawnThrough = -1
        data.seed = seed
        OpRebirth.log("new flight plan seed " .. tostring(seed) .. ": plan redrawn")
    end
    local today = OpRebirth.day()
    for day = math.max(data.drawnThrough + 1, today - 1), today do Scheduler.drawDay(day) end
end

---------------------------------------------------------------- the game's own helicopter
--- Turn off the built-in helicopter event when the world setting asks for it. Each game call is tried
-- on its own and guarded, so a renamed one only costs that step. Returns true if the option was set.
function Scheduler.groundVanilla()
    if not OpRebirth.setting("QuietVanillaHelicopter") then return false end
    if SandboxVars then SandboxVars.Helicopter = 1 end
    local done = false
    local options = type(getSandboxOptions) == "function" and getSandboxOptions()
    if options then
        local ok, option = pcall(function() return options:getOptionByName("Helicopter") end)
        if ok and option then
            done = pcall(function() option:asConfigOption():setValueFromObject(1) end)
                or pcall(function() option:setValue(1) end)
        end
    end
    OpRebirth.log("game helicopter " .. (done and "grounded" or "could not be grounded; set Helicopter to Never in the sandbox"))
    return done
end

---------------------------------------------------------------- take-off checks
--- Do rain, fog and wind allow this event to fly, under the Flying weather setting?
function Scheduler.weatherAllows(event)
    if event and event.allWeather then return true end
    local limits = Catalog.WEATHER[OpRebirth.setting("FlyingWeather") or 2]
    if not limits then return true end
    local climate = getClimateManager and getClimateManager()
    if not climate then return true end
    local aircraft = Catalog.aircraft(event.aircraft)
    local tough = aircraft and (aircraft.jet or event.aircraft == "utility" or event.aircraft == "gunship" or event.aircraft == "heavy")
    local limit = tough and limits.tough or limits.light
    return (climate:getRainIntensity() or 0) < limit[1]
       and (climate:getFogIntensity() or 0) < limit[2]
       and (climate:getWindIntensity() or 0) < limit[3]
end

function Scheduler.inHours(event)
    local hour = OpRebirth.hourOfDay()
    local from, to = event.hours[1], event.hours[2]
    if from <= to then return hour >= from and hour <= to end
    return hour >= from or hour <= to
end

--- The kind of land at (x, y) from the game's foraging zones: "town", "forest", "rural", "road" or nil.
function Scheduler.zoneAt(x, y)
    local kind = nil
    pcall(function()
        local grid = getWorld():getMetaGrid()
        local zones = grid:getZonesAt(math.floor(x), math.floor(y), 0)
        for i = 0, zones:size() - 1 do
            local found = Catalog.ZONE_KINDS[zones:get(i):getType()]
            -- a town or road beats the forest or farm zone it sits in
            if found == "town" or found == "road" then kind = found break end
            kind = kind or found
        end
    end)
    return kind
end

--- Swap a planned flight for one that suits the land the player is on (ZoneAware). Draws from the
-- phase's roster, each weight times the zone's bias, among events that can fly right now.
function Scheduler.localize(event, player)
    if not player then return event end
    local px, py = player:getX(), player:getY()
    local kind = OpRebirth.setting("ZoneAware") and Scheduler.zoneAt(px, py)
    local bias = kind and Catalog.ZONE_BIAS[kind]
    -- who holds the sky here steers it too (Territory.lua)
    local Territory = OpRebirth.Territory
    local sky = Territory and Territory.on() and Territory or nil
    if not bias and not sky then return event end
    local phase = Scheduler.phaseOn(OpRebirth.day())
    if not phase then return event end
    local roster = Scheduler.roster(phase)
    local choices, total = {}, 0
    for _, entry in ipairs(roster) do
        local e = entry.event
        if Scheduler.weatherAllows(e) and Scheduler.inHours(e) then
            local weight = entry.weight * ((bias and bias[e.id]) or 1) * (sky and sky.bias(e.id, px, py) or 1)
            if weight > 0 then
                choices[#choices + 1] = {event = e, weight = weight}
                total = total + weight
            end
        end
    end
    if total <= 0 then return event end
    local point = ZombRandFloat(0, total)
    for _, choice in ipairs(choices) do
        point = point - choice.weight
        if point < 0 then return choice.event end
    end
    return choices[#choices].event
end

local function airspaceFull()
    return OpRebirth.Flights.count() >= (OpRebirth.setting("AirspaceLimit") or 2)
end

--- Launch due flights, retry the ones that can't fly yet, drop stale ones. Returns the number launched.
function Scheduler.tick()
    if not OpRebirth.isAuthority() then return 0 end
    Scheduler.refresh()
    local data = Scheduler.state()
    local now = OpRebirth.worldHours()
    local launched, remaining = 0, {}
    for _, entry in ipairs(data.plan) do
        local event = Catalog.event(entry.event)
        if entry.event == "siren" then
            if entry.due > now then remaining[#remaining + 1] = entry
            elseif now - entry.due <= 2 then Scheduler.soundSiren() end
        elseif event and entry.due > now then
            remaining[#remaining + 1] = entry
        elseif event and now - entry.due <= Scheduler.STALE_HOURS then
            if airspaceFull() or not Scheduler.weatherAllows(event) or not Scheduler.inHours(event) then
                entry.retries = (entry.retries or 0) + 1
                if entry.retries <= Scheduler.MAX_RETRIES then
                    entry.due = now + 1
                    remaining[#remaining + 1] = entry
                end
            else
                local players = OpRebirth.NoFly and OpRebirth.NoFly.validPlayers() or OpRebirth.players()
                local player = #players > 0 and players[ZombRand(#players) + 1] or nil
                local chosen = Scheduler.localize(event, player)
                if player and OpRebirth.Flights.launch(chosen.id, {player = player}) then
                    launched = launched + 1
                end
            end
        end
        -- otherwise: an event type that no longer exists, or long past while the world was not running
    end
    data.plan = remaining
    if Scheduler.tickRescue() then launched = launched + 1 end
    if OpRebirth.Specials then launched = launched + OpRebirth.Specials.tick() end
    if OpRebirth.Story then launched = launched + OpRebirth.Story.tick() end
    if OpRebirth.Base then pcall(OpRebirth.Base.tick) end
    if OpRebirth.Raids then
        local ok, sent = pcall(OpRebirth.Raids.tick)
        if ok and sent then launched = launched + sent end
    end
    if OpRebirth.ALife then
        local ok, sent = pcall(OpRebirth.ALife.tick)
        if ok and sent then launched = launched + sent end
    end
    if OpRebirth.Sides then OpRebirth.Sides.drift() end
    if OpRebirth.Territory then pcall(OpRebirth.Territory.tick) end
    if OpRebirth.Market then pcall(OpRebirth.Market.tick) end
    if OpRebirth.Actions and OpRebirth.Actions.tickSites then pcall(OpRebirth.Actions.tickSites) end
    return launched
end

---------------------------------------------------------------- the rescue flight
Scheduler.RESCUE_RETRY_HOURS = 4

--- The day the world's one rescue flight is due: a seeded day in the military response, or early in
-- the aftermath when the response is too short.
function Scheduler.rescueDay()
    local evac = math.max(0, math.floor(OpRebirth.setting("EvacuationDays") or 0))
    local response = math.max(0, math.floor(OpRebirth.setting("ResponseDays") or 0))
    local draw = Scheduler.generator((OpRebirth.setting("FlightPlanSeed") or 0) + 900000, 0)
    if response >= 4 then return evac + 2 + math.floor(draw() * (response - 3)) end
    return evac + response + 1 + math.floor(draw() * 5)
end

--- Launch the rescue flight once it is due, in its hours and weather; it keeps coming back every few
-- hours until it has set down near someone. Returns true when it took off.
function Scheduler.tickRescue()
    if not OpRebirth.setting("RescueFlight") then return false end
    local rescue = Scheduler.state()
    rescue.rescue = rescue.rescue or {}
    rescue = rescue.rescue
    rescue.day = rescue.day or Scheduler.rescueDay()
    local now = OpRebirth.worldHours()
    if rescue.done or rescue.used or OpRebirth.day() < rescue.day then return false end
    if rescue.next and now < rescue.next then return false end
    local event = Catalog.event("rescue")
    if not (event and Scheduler.inHours(event) and Scheduler.weatherAllows(event)) or airspaceFull() then return false end
    local players = OpRebirth.NoFly and OpRebirth.NoFly.validPlayers() or OpRebirth.players()
    local player = #players > 0 and players[ZombRand(#players) + 1] or nil
    if not player then return false end
    rescue.next = now + Scheduler.RESCUE_RETRY_HOURS
    return OpRebirth.Flights.launch("rescue", {player = player, noFakeout = true}) ~= nil
end

--- The next planned flights, for the status report.
function Scheduler.pending(limit)
    local list = {}
    for i, entry in ipairs(Scheduler.state().plan) do
        if i > (limit or 5) then break end
        list[#list + 1] = entry
    end
    return list
end

if not Scheduler.registered and Events then
    Scheduler.registered = true
    Events.EveryTenMinutes.Add(function() Scheduler.tick() end)
    Events.OnInitGlobalModData.Add(function()
        if not OpRebirth.isAuthority() then return end
        Scheduler.refresh()
        Scheduler.groundVanilla()
    end)
end

return Scheduler
