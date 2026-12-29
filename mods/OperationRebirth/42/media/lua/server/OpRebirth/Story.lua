-- Plytz's Knox Airspace: crews, consequences and the morning report (single-player game or server only).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Every flight is flown by a named crew, and the same crews come back day after day. A crew that goes
-- down is gone for good, and a search-and-rescue flight goes looking for it. Shoot a hostile crew down
-- and its friends come for you; fire a flare that brings raiders and they remember the place. When
-- the aftermath begins, some military crews stop answering orders and come back as raiders. Each
-- morning, players carrying a radio hear what happened yesterday, and where (Radio.lua).

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Story")
local Catalog = require "OpRebirth/Catalog"

local Story = {}
OpRebirth.Story = Story

Story.MAX_LOG = 40          -- entries kept for the morning report
Story.REPORT_HOUR = 7       -- game hour of the morning report
Story.REPORT_ITEMS = 4      -- the most events one report tells
Story.STALE_HOURS = 30      -- a follow-up this late (the world wasn't running) is dropped
Story.MAX_TRIES = 12        -- hourly retries for a follow-up that can't start yet
Story.COMEBACK_NEAR = 300   -- tiles; raiders come back to a flare spot only when a player is this close

function Story.state()
    local data = OpRebirth.Scheduler.state()
    data.crews = data.crews or {}
    data.story = data.story or {}
    data.follow = data.follow or {}
    data.storySeq = data.storySeq or 0
    data.reportSeq = data.reportSeq or 0
    return data
end

local function consequences() return OpRebirth.setting("Consequences") ~= false end

---------------------------------------------------------------- crews
--- A crew's record ({pool, status = active / down / shot / rogue, day, x, y}), made on first use.
function Story.crew(name)
    if not name then return nil end
    local crews = Story.state().crews
    if not crews[name] then
        for pool, names in pairs(Catalog.CALLSIGNS) do
            for _, n in ipairs(names) do
                if n == name then crews[name] = {pool = pool, status = "active"} end
            end
        end
    end
    return crews[name]
end

--- Callsigns that can fly an event now: its pool's crews still flying. Hostile flights are flown by
-- crews that went rogue, or by raiders who were never anyone's crew.
function Story.candidates(event, pool)
    pool = pool or (event and Catalog.CREW_POOL[event.id])
    if not pool then return {} end
    local list = {}
    for _, name in ipairs(Catalog.CALLSIGNS[pool] or {}) do
        if Story.crew(name).status == "active" then list[#list + 1] = name end
    end
    if pool == "rogue" then
        for name, crew in pairs(Story.state().crews) do
            if crew.status == "rogue" then list[#list + 1] = name end
        end
    end
    table.sort(list)
    return list
end

--- The crew for a flight of `event`: `wanted` if it can still fly it, otherwise one of the candidates
-- (from `pool` when given, else the event's own crews).
function Story.assign(event, wanted, pool)
    local list = Story.candidates(event, pool)
    for _, name in ipairs(list) do
        if name == wanted then return wanted end
    end
    if #list == 0 then return nil end
    return list[ZombRand(#list) + 1]
end

---------------------------------------------------------------- what happened
function Story.log(kind, fields)
    local data = Story.state()
    data.storySeq = data.storySeq + 1
    local entry = {k = kind, n = data.storySeq, d = OpRebirth.day()}
    for key, value in pairs(fields or {}) do entry[key] = value end
    data.story[#data.story + 1] = entry
    while #data.story > Story.MAX_LOG do table.remove(data.story, 1) end
    return entry
end

--- Something to happen `hours` game hours from now (Story.run).
function Story.follow(kind, hours, fields)
    local data = Story.state()
    data.follow[#data.follow + 1] = {k = kind, due = OpRebirth.worldHours() + hours, f = fields or {}}
end

--- An aircraft hit the ground. Its crew is gone for good; what comes next depends on who they were.
function Story.crashed(flight, x, y)
    if flight.test then return end
    local side = OpRebirth.Sides and OpRebirth.Sides.side(flight)   -- before the crash changes the record
    local crew = Story.crew(flight.crew)
    if crew then crew.status, crew.day, crew.x, crew.y = flight.shotDown and "shot" or "down", OpRebirth.day(), x, y end
    -- with Project A-Life, the crew may walk away from it
    local walked = false
    if OpRebirth.ALife then
        local ok, result = pcall(OpRebirth.ALife.crashed, flight, x, y, side)
        walked = ok and result == true
    end
    Story.log(flight.shotDown and "shot" or "crash", {c = flight.crew, x = x, y = y, e = flight.event, w = walked and "walked" or nil})
    if flight.raid and OpRebirth.Raids then OpRebirth.Raids.crashed(flight, x, y) end
    if not consequences() or flight.quiet then return end   -- a quiet lookout never got a word out
    if flight.shotDown and flight.shotBy then
        -- their friends want whoever did it
        Story.follow("revenge", ZombRandFloat(6, 20), {p = flight.shotBy, c = flight.crew})
    elseif crew and Catalog.SEARCHED[crew.pool] then
        Story.follow("sar", ZombRandFloat(2, 8), {c = flight.crew, x = x, y = y})
    end
end

--- A flare brought raiders: they remember the spot and come back to it.
function Story.flareAnswered(flight, x, y)
    local event = flight and Catalog.event(flight.event)
    if not (event and event.hostile and consequences()) or flight.test then return end
    Story.follow("comeback", ZombRandFloat(18, 40), {c = flight.crew, x = x, y = y})
end

local function nearestPlayer(x, y, within)
    local best, bestDistance = nil, within or math.huge
    for _, player in ipairs(OpRebirth.players()) do
        local d = OpRebirth.distance(x, y, player:getX(), player:getY())
        if d < bestDistance then best, bestDistance = player, d end
    end
    return best
end

--- Carry out a follow-up. Returns true when it is done (or can never happen), false to try later.
function Story.run(entry)
    local f = entry.f
    if entry.k == "sar" then
        local event = Catalog.event("sar")
        if not (OpRebirth.Scheduler.inHours(event) and OpRebirth.Scheduler.weatherAllows(event)) then return false end
        local player = nearestPlayer(f.x, f.y)
        if not player then return false end
        local flight = OpRebirth.Flights.launch("sar", {player = player, fixed = {x = f.x, y = f.y}, noFakeout = true,
                                                        distance = 600})
        if flight then flight.searchFor = f.c end
        return flight ~= nil
    elseif entry.k == "revenge" then
        local player = OpRebirth.findPlayer(f.p)
        if not player then return false end
        local id = (ZombRand(2) == 0) and "hijackers" or "deserters"
        if #Story.candidates(Catalog.event(id)) == 0 then return true end   -- nobody left to come
        local flight = OpRebirth.Flights.launch(id, {player = player, noFakeout = true})
        if flight then flight.avenging = f.c or "" end
        return flight ~= nil
    elseif entry.k == "comeback" then
        local player = nearestPlayer(f.x, f.y, Story.COMEBACK_NEAR)
        if not player then return false end   -- they come back when someone is home
        local event = Catalog.event("hijackers")
        if #Story.candidates(event) == 0 then return true end
        local flight = OpRebirth.Flights.launch("hijackers", {player = player, fixed = {x = f.x, y = f.y}, noFakeout = true,
                                                              crew = f.c})
        if flight then flight.comeback = true end
        return flight ~= nil
    end
    return true
end

--- The aftermath begins: some military crews stop answering orders.
function Story.defect()
    local data = Story.state()
    if data.defected then return 0 end
    data.defected = true
    if not consequences() then return 0 end
    local list = {}
    for _, pool in ipairs({"army", "gunship"}) do
        for _, name in ipairs(Catalog.CALLSIGNS[pool]) do
            if Story.crew(name).status == "active" then list[#list + 1] = name end
        end
    end
    local turned = 0
    for _ = 1, Catalog.DEFECTORS do
        if #list == 0 then break end
        local name = table.remove(list, ZombRand(#list) + 1)
        Story.crew(name).status = "rogue"
        Story.log("defect", {c = name})
        turned = turned + 1
    end
    return turned
end

--- The morning report: what happened since the last one, sent to every client; players carrying a
-- radio hear it, told from where they stand.
function Story.report()
    local data = Story.state()
    local items = {}
    for _, entry in ipairs(data.story) do
        if entry.n > data.reportSeq then items[#items + 1] = {k = entry.k, c = entry.c, x = entry.x, y = entry.y, w = entry.w} end
    end
    while #items > Story.REPORT_ITEMS do table.remove(items, 1) end   -- the latest news
    data.reportSeq = data.storySeq
    -- and for each player: how well known their base is, and the side they stand out with
    local players = {}
    for _, player in ipairs(OpRebirth.players()) do
        local name = player:getUsername()
        local mine = {}
        local base = OpRebirth.Base and OpRebirth.setting("BaseNotice") ~= false and OpRebirth.Base.summary(name)
        if base then mine.tier = base.tier end
        local raid = base and OpRebirth.Raids and OpRebirth.Raids.summary(OpRebirth.Base.of(name))
        if raid and (raid.posture == "demanding" or raid.posture == "pressuring") then mine.raid = raid.posture end
        local notable = OpRebirth.Sides and OpRebirth.Sides.notable(name)
        if notable then mine.side, mine.mood = notable.side, notable.mood end
        players[name] = mine
    end
    local phase = OpRebirth.Scheduler.phaseOn(OpRebirth.day())
    OpRebirth.broadcast("report", {day = OpRebirth.day() + 1, phase = phase or "aftermath", items = items, players = players})
    return #items
end

--- Hourly: follow-ups that are due, defections, the morning report.
function Story.tick()
    if not OpRebirth.isAuthority() then return 0 end
    local data = Story.state()
    local now, done = OpRebirth.worldHours(), 0
    local list = data.follow
    data.follow = {}
    local keep = {}
    for _, entry in ipairs(list) do
        if entry.due > now then keep[#keep + 1] = entry
        elseif now - entry.due <= Story.STALE_HOURS then
            local ok, finished = pcall(Story.run, entry)
            if ok and finished then done = done + 1
            else
                entry.tries = (entry.tries or 0) + 1
                if entry.tries < Story.MAX_TRIES then
                    entry.due = now + 1
                    keep[#keep + 1] = entry
                end
            end
        end
    end
    for _, entry in ipairs(data.follow) do keep[#keep + 1] = entry end   -- added while running
    data.follow = keep
    if OpRebirth.Scheduler.phaseOn(OpRebirth.day()) == "aftermath" then Story.defect() end
    local today = OpRebirth.day()
    if (data.reportDay or -1) < today and OpRebirth.hourOfDay() >= Story.REPORT_HOUR then
        data.reportDay = today
        if #OpRebirth.players() > 0 then Story.report() end
    end
    return done
end

return Story
