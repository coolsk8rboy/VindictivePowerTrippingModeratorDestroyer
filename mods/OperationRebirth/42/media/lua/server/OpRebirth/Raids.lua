-- Plytz's Knox Airspace: raiders come for bases (single-player game or server only).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- In the aftermath, a base that stands out from the air (Base.lua) may get a visit from a raider
-- lookout. It circles the place for a minute or so and flies home; shoot it down before it gets far
-- and the raiders never hear about you. If it does get home, a day or so later a raider drops a note
-- by the base asking for a few cans of food, left at the spot where the note fell, by dusk the next
-- day. At dusk the collector lands there:
--   * pay, and they leave you alone for a week, then ask again;
--   * leave nothing, and they lead a crowd of the dead to your door with a loudspeaker;
--   * shoot the collector down, and its cargo is yours, but the raiders want you.
-- Raiders who have lost enough people to a base keep their distance. A base that stays hidden for a
-- week is forgotten. Raids never damage the base itself: no bombs, no fire, no broken walls. They only
-- come while someone is home, and they warn you first.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Raids")
local Catalog = require "OpRebirth/Catalog"

local Raids = {}
OpRebirth.Raids = Raids

local function on(name) return OpRebirth.setting(name) ~= false end
local function enabled() return on("BaseNotice") and on("BaseRaids") end

local function between(range) return ZombRandFloat(range[1], range[2]) end

--- A base's dealings with the raiders, made on first use.
function Raids.of(base)
    base.raid = base.raid or {}
    return base.raid
end

function Raids.base(id)
    for _, base in ipairs(OpRebirth.Base.state().bases) do
        if base.id == id then return base end
    end
    return nil
end

--- Someone close enough to the base for raiders to come (and for the area to be loaded), or nil.
function Raids.home(base)
    if OpRebirth.NoFly and OpRebirth.NoFly.contains(base.x, base.y, 0) then return nil end
    local best, bestDistance = nil, Catalog.RAIDS.homeRange
    local list = OpRebirth.NoFly and OpRebirth.NoFly.validPlayers() or OpRebirth.players()
    for _, player in ipairs(list) do
        local d = OpRebirth.distance(player:getX(), player:getY(), base.x, base.y)
        if d <= bestDistance then best, bestDistance = player, d end
    end
    return best
end

--- The base's people: the raiders judge a base by whoever they hate most there.
local function worstStanding(base)
    local worst = nil
    if not OpRebirth.Sides then return 0 end
    for name in pairs(base.owners or {}) do
        local value = OpRebirth.Sides.get(name, "raiders")
        if not worst or value < worst then worst = value end
    end
    return worst or 0
end

local function shiftOwners(base, side, amount)
    if not OpRebirth.Sides or OpRebirth.setting("Consequences") == false then return end
    for name in pairs(base.owners or {}) do OpRebirth.Sides.shift(name, side, amount) end
end

--- Where the raiders stand with a base: unknown, watching (scouted), demanding, tribute (paid),
-- pressuring (refused or ambushed) or wary (they've lost too many people to it).
function Raids.posture(base)
    local raid = Raids.of(base)
    if not raid.known then return "unknown" end
    if worstStanding(base) <= Catalog.RAIDS.wary then return "wary" end
    if raid.demand and raid.demand.noted then return "demanding" end
    if raid.paidUntil and OpRebirth.worldHours() < raid.paidUntil then return "tribute" end
    if raid.dragAt or raid.refused then return "pressuring" end
    return "watching"
end

local function log(kind, fields)
    if OpRebirth.Story then OpRebirth.Story.log(kind, fields) end
end

local function call(flight, key, a1)
    local count = Catalog.RAID_CALLS[key] or 0
    if count <= 0 then return end
    OpRebirth.broadcast("call", {id = flight.id, e = key, n = ZombRand(count) + 1, x = flight.x, y = flight.y,
                                 c = flight.crew, a1 = a1})
end

---------------------------------------------------------------- sending raiders
--- Send a raider flight of `kind` (scout, demand, collect, drag, strafe) to a base. Returns the flight,
-- or nil when nobody is home to see it.
function Raids.send(base, kind, opts)
    local player = Raids.home(base)
    if not player then return nil end
    local raid = Raids.of(base)
    opts = opts or {}
    local eventId = ({scout = "lookout", demand = "lookout", collect = "collector", drag = "herder", strafe = "hijackers"})[kind]
    local spot = opts.spot or {x = base.x, y = base.y}
    local crew = raid.crew
    if kind == "drag" and OpRebirth.Story then
        -- Black Dog herds the dead when he's still flying; otherwise whoever has the base
        for _, name in ipairs(OpRebirth.Story.candidates(Catalog.event("herder"))) do
            if name == "Black Dog" then crew = name end
        end
    end
    local flight = OpRebirth.Flights.launch(eventId, {player = player, fixed = spot, noFakeout = true,
                                                      distance = opts.distance or 700, crew = crew})
    if not flight then return nil end
    flight.answer = nil   -- not answering a flare: the raid says its own lines
    flight.crashAfter = nil
    flight.raid = {kind = kind, base = base.id}
    -- the band's crew that knows the base went down: whoever flies for them now speaks for them
    if kind ~= "drag" and flight.crew then raid.crew = flight.crew end
    if kind == "scout" then
        flight.workLeft = ZombRandFloat(60, 90)
        flight.quiet = ZombRand(100) < Catalog.RAIDS.quietPercent
    elseif kind == "demand" then
        flight.workLeft = 25
    end
    raid.lastSent = OpRebirth.worldHours()
    OpRebirth.log("raid on base " .. base.id .. ": " .. kind .. " (flight " .. flight.id .. ")")
    return flight
end

--- What a raid flight says as it starts working. Returns true when it spoke.
function Raids.call(flight, event)
    local kind = flight.raid and flight.raid.kind
    local base = flight.raid and Raids.base(flight.raid.base)
    if kind == "demand" then
        local demand = base and Raids.of(base).demand
        call(flight, "demand", demand and tostring(demand.n) or "3")
        return true
    end
    return false   -- the event's own lines
end

---------------------------------------------------------------- the demand
--- Is this item a can of food the raiders will take: unopened tins of anything.
function Raids.isCan(item)
    local fullType = nil
    pcall(function() fullType = item:getFullType() end)
    if type(fullType) ~= "string" then return false end
    local t = fullType:match("%.([^%.]+)$") or fullType
    if t:find("Open", 1, true) or t:find("Empty", 1, true) then return false end
    return t:find("^Canned") ~= nil or t:find("^Tinned") ~= nil or t:find("Tin$") ~= nil or t == "Dogfood"
end

local function eachGroundItem(x, y, r, fn)
    for gx = math.floor(x) - r, math.floor(x) + r do
        for gy = math.floor(y) - r, math.floor(y) + r do
            local sq = getSquare(gx, gy, 0)
            if sq then
                pcall(function()
                    local objects = sq:getWorldObjects()
                    for i = objects:size() - 1, 0, -1 do
                        local obj = objects:get(i)
                        local item = obj:getItem()
                        if item and fn(sq, obj, item) == "stop" then return end
                    end
                end)
            end
        end
    end
end

local function removeFromGround(sq, obj)
    if pcall(function() sq:transmitRemoveItemFromSquare(obj) end) then return true end
    return pcall(function()
        obj:removeFromWorld()
        obj:removeFromSquare()
    end)
end

local function bagItems(item)
    local inventory = nil
    pcall(function() inventory = item:getInventory() end)
    if not inventory then pcall(function() inventory = item:getItemContainer() end) end
    return inventory
end

--- Count the cans left within `r` tiles of (x, y), on the ground or in a bag there. With `take`, the
-- collector loads up to that many. Returns how many there are (or were taken).
function Raids.cansAt(x, y, r, take)
    local count = 0
    eachGroundItem(x, y, r, function(sq, obj, item)
        if take and count >= take then return "stop" end
        if Raids.isCan(item) then
            if not take or removeFromGround(sq, obj) then count = count + 1 end
            return nil
        end
        local inventory = bagItems(item)
        if inventory then
            pcall(function()
                local items = inventory:getItems()
                for i = items:size() - 1, 0, -1 do
                    if take and count >= take then return end
                    local inner = items:get(i)
                    if Raids.isCan(inner) then
                        if take then inventory:Remove(inner) end
                        count = count + 1
                    end
                end
            end)
        end
        return nil
    end)
    return count
end

--- How many cans the raiders ask for this time: a few at first, a little more each time after.
function Raids.ask(raid)
    local c = Catalog.RAIDS.cans
    return math.min(c[2], c[1] + (raid.demands or 0))
end

--- The note lands where they want the cans. Returns the note, or nil when it couldn't be placed.
function Raids.dropNote(base, flight)
    local raid = Raids.of(base)
    local demand = raid.demand
    if not demand then return nil end
    local sq = getSquare(math.floor(demand.x), math.floor(demand.y), 0)
    local note = OpRebirth.Actions.newItem(Catalog.LEAFLET_ITEM)
    if not (sq and note) then return nil end
    local data = note:getModData()
    data.demand, data.due = demand.n, demand.dueDay
    pcall(function()
        local title = getText("UI_OpRebirth_Demand_Title")
        if title and title ~= "UI_OpRebirth_Demand_Title" then note:setName(title) end
    end)
    OpRebirth.Actions.place(sq, note, 0.5, 0.5)
    return note
end

--- The raiders send their demand: a spot near the base and a number of cans, due at dusk tomorrow.
function Raids.demand(base)
    local raid = Raids.of(base)
    local r = Catalog.RAIDS
    local angle = ZombRandFloat(0, math.pi * 2)
    local reach = between(r.dropSpread)
    local x, y = base.x + math.cos(angle) * reach, base.y + math.sin(angle) * reach
    local sq = OpRebirth.Actions.openGround(x, y, 4)
    if sq then x, y = sq:getX() + 0.5, sq:getY() + 0.5 end
    local dueDay = OpRebirth.day() + 1
    raid.demand = {n = Raids.ask(raid), x = x, y = y, dueDay = dueDay, due = dueDay * 24 + r.dueHour}
    raid.demandAt = nil
    return raid.demand
end

--- The collector is on the ground: it takes what was left, or decides you refused.
function Raids.collect(flight)
    local base = Raids.base(flight.raid.base)
    local raid = base and Raids.of(base)
    local demand = raid and raid.demand
    if not demand or flight.raid.done then return nil end
    flight.raid.done = true
    local r = Catalog.RAIDS
    local now = OpRebirth.worldHours()
    raid.demand, raid.collecting = nil, nil
    raid.demands = (raid.demands or 0) + 1
    local paidByFuel = OpRebirth.Market and OpRebirth.Market.fuelOn()
                       and OpRebirth.Market.fuelAt(demand.x, demand.y, r.pickup) >= demand.n
    if paidByFuel or Raids.cansAt(demand.x, demand.y, r.pickup) >= demand.n then
        if paidByFuel then
            OpRebirth.Market.fuelAt(demand.x, demand.y, r.pickup, demand.n)
            OpRebirth.Market.onTrade("raiders", "fuel", demand.n)
        else
            Raids.cansAt(demand.x, demand.y, r.pickup, demand.n)
        end
        raid.paidUntil, raid.refused, raid.dragAt = now + r.tributeDays * 24, nil, nil
        raid.demandAt = raid.paidUntil
        shiftOwners(base, "raiders", 15)
        shiftOwners(base, "survivors", -5)
        call(flight, "paid")
        log("paid", {c = flight.crew, x = base.x, y = base.y})
        return "paid"
    end
    Raids.refuse(base, flight.crew)
    call(flight, "refused")
    return "refused"
end

--- Nothing was left for them (or nobody was home to leave it): they'll be back with the dead.
function Raids.refuse(base, crew)
    local raid = Raids.of(base)
    local r = Catalog.RAIDS
    raid.demand, raid.collecting, raid.paidUntil = nil, nil, nil
    raid.refused = true
    raid.dragAt = OpRebirth.worldHours() + between(r.dragAfter)
    shiftOwners(base, "raiders", -10)
    shiftOwners(base, "survivors", 5)
    log("refused", {c = crew, x = base.x, y = base.y})
end

---------------------------------------------------------------- flights in the air
--- Every update of a raid flight: lookouts report once they're well on their way home; the herder
-- leads its crowd from where it found it to the base, loudspeaker blaring, then circles the base.
function Raids.update(flight, event, dt)
    local raid = flight.raid
    local base = Raids.base(raid.base)
    if not base then return end
    local r = Catalog.RAIDS
    if raid.kind == "scout" then
        if flight.state == "leave" and not raid.reported
           and OpRebirth.distance(flight.x, flight.y, base.x, base.y) >= r.reportAt then
            raid.reported = true
            Raids.reported(base, flight)
        end
        return
    end
    if raid.kind ~= "drag" or flight.state ~= "work" then return end
    raid.noise = (raid.noise or 0) - dt
    if raid.noise <= 0 then
        raid.noise = 3
        if type(addSound) == "function" then
            addSound(nil, math.floor(flight.x), math.floor(flight.y), 0, r.loudspeaker, 100)
        end
    end
    raid.stage = raid.stage or "loiter"
    raid.t = (raid.t or 0) + dt
    if raid.stage ~= "done" then flight.workLeft = math.max(flight.workLeft, 30) end
    if raid.stage == "loiter" and raid.t >= r.dragLoiter then
        raid.stage, raid.t = "lead", 0
    elseif raid.stage == "lead" then
        local d = OpRebirth.distance(flight.tx, flight.ty, base.x, base.y)
        local step = r.dragSpeed * dt
        if d <= step + 1 then
            flight.tx, flight.ty, flight.fixedX, flight.fixedY = base.x, base.y, base.x, base.y
            raid.stage, raid.t = "circle", 0
            call(flight, "herding")
        else
            local nx = flight.tx + (base.x - flight.tx) / d * step
            local ny = flight.ty + (base.y - flight.ty) / d * step
            flight.tx, flight.ty, flight.fixedX, flight.fixedY = nx, ny, nx, ny
        end
    elseif raid.stage == "circle" and raid.t >= r.dragCircle then
        raid.stage = "done"
        flight.workLeft = 0
    end
end

--- A raid flight starts working over its spot.
function Raids.onWork(flight, event)
    local base = Raids.base(flight.raid.base)
    if not base then return end
    if flight.raid.kind == "demand" then
        local raid = Raids.of(base)
        if raid.demand and not raid.demand.noted then
            Raids.dropNote(base, flight)
            raid.demand.noted = true
            log("demand", {c = flight.crew, x = raid.demand.x, y = raid.demand.y})
        end
    end
end

--- A raid flight set down (the collector at the drop spot).
function Raids.touchdown(flight, event)
    if flight.raid and flight.raid.kind == "collect" then return Raids.collect(flight) end
    return nil
end

--- The lookout got home: the raiders know the base now, and they'll be in touch.
function Raids.reported(base, flight)
    local raid = Raids.of(base)
    raid.known, raid.crew = OpRebirth.day(), flight.crew or raid.crew
    raid.demandAt = OpRebirth.worldHours() + between(Catalog.RAIDS.demandAfter)
    log("scouted", {c = flight.crew, x = base.x, y = base.y})
end

--- A raid flight came down. A lookout takes what it saw with it; a collector's cargo is yours.
function Raids.crashed(flight, x, y)
    local base = Raids.base(flight.raid.base)
    if not base then return end
    local raid = Raids.of(base)
    if flight.raid.kind == "collect" and not flight.raid.done then
        flight.raid.done = true
        raid.demand, raid.collecting = nil, nil
        raid.refused = true
        raid.dragAt = OpRebirth.worldHours() + between(Catalog.RAIDS.dragAfter)
        if flight.shotDown then
            OpRebirth.Actions.leaveBag("tribute", x, y, 6)
            log("ambush", {c = flight.crew, x = x, y = y})
        end
    elseif flight.raid.kind == "demand" and raid.demand and not raid.demand.noted then
        -- the note never arrived: they'll try again tomorrow
        raid.demand, raid.demandAt = nil, OpRebirth.worldHours() + 24
    end
end

---------------------------------------------------------------- the clock
local function forget(base)
    local raid = Raids.of(base)
    if raid.known then log("forgot", {x = base.x, y = base.y}) end
    base.raid = {day = raid.day, hidden = raid.hidden, demands = raid.demands}
end

--- Every ten game minutes, for each base: the day's bookkeeping, then whatever is due.
-- Returns how many raid flights were sent.
function Raids.tick()
    if not OpRebirth.isAuthority() or not enabled() or not OpRebirth.Base then return 0 end
    if OpRebirth.Scheduler.phaseOn(OpRebirth.day()) ~= "aftermath" then return 0 end
    local r = Catalog.RAIDS
    local now, today = OpRebirth.worldHours(), OpRebirth.day()
    local sent = 0
    for _, base in ipairs(OpRebirth.Base.state().bases) do
        local raid = Raids.of(base)
        if (raid.day or -1) < today then
            raid.day = today
            raid.hidden = (OpRebirth.Base.tier(base.sig) == "hidden") and (raid.hidden or 0) + 1 or 0
            if raid.known and raid.hidden >= r.forgetDays then
                forget(base)
                raid = Raids.of(base)
            end
            raid.rollAt = today * 24 + ZombRandFloat(9, 17)   -- when today's lookout might come
        end
        local posture = Raids.posture(base)
        if posture == "unknown" then
            if raid.rollAt and now >= raid.rollAt then
                raid.rollAt = nil
                local tier = OpRebirth.Base.tier(base.sig)
                local chance = (r.scoutChance[tier] or 0) * ((base.known and base.known.raiders) and r.eyedBonus or 1)
                local sky = OpRebirth.Territory
                if sky then chance = chance * sky.raidFactor(base.x, base.y) end   -- raiders hunt where they hold the sky
                if ZombRandFloat(0, 100) < chance and Raids.send(base, "scout") then sent = sent + 1 end
            end
        elseif posture ~= "wary" then
            local demand = raid.demand
            if raid.demandAt and now >= raid.demandAt and not demand then
                if on("Extortion") then
                    if Raids.home(base) then
                        Raids.demand(base)
                        if Raids.send(base, "demand", {distance = 500}) then sent = sent + 1
                        else raid.demand, raid.demandAt = nil, now + 6 end
                    else
                        raid.demandAt = now + 6   -- nobody home: they'll come back
                    end
                else
                    raid.demandAt, raid.refused = nil, true
                    raid.dragAt = now + between(r.dragAfter)
                end
            elseif demand and not demand.noted and now >= demand.due then
                raid.demand, raid.demandAt = nil, now + 6   -- the note never arrived: ask again
            elseif demand and not raid.collecting and now >= demand.due then
                if Raids.send(base, "collect", {spot = {x = demand.x, y = demand.y}}) then
                    raid.collecting = true
                    sent = sent + 1
                elseif now >= demand.due + 2 then
                    Raids.refuse(base, raid.crew)   -- they came and nobody had left anything
                end
            elseif raid.collecting and demand and now >= demand.due + 3 then
                raid.collecting = nil   -- the collector never made it: it'll be sent again
            elseif raid.dragAt and now >= raid.dragAt then
                local gap = math.max(1, tonumber(OpRebirth.setting("RaidGapDays")) or 3)
                if raid.lastRaid and now - raid.lastRaid < gap * 24 then
                    raid.dragAt = raid.lastRaid + gap * 24
                elseif Raids.home(base) then
                    local flight = nil
                    local hx, hy, count = nil, nil, 0
                    if on("HordeDrags") and OpRebirth.Heat then
                        hx, hy, count = OpRebirth.Heat.hottest(base.x, base.y, r.dragReach, r.dragLeast)
                    end
                    if hx then flight = Raids.send(base, "drag", {spot = {x = hx, y = hy}})
                    else flight = Raids.send(base, "strafe") end
                    if flight then
                        sent = sent + 1
                        raid.lastRaid, raid.dragAt = now, nil
                        raid.demandAt = now + gap * 24   -- and then they ask again
                        log(hx and "drag" or "strafe", {c = flight.crew, x = base.x, y = base.y})
                    end
                elseif now - raid.dragAt > r.retryHours then
                    raid.dragAt = now + 24   -- nobody home for days: try another day
                end
            end
        end
    end
    return sent
end

--- What the flight log says about the raiders and a player's base.
function Raids.summary(base)
    if not (base and enabled()) then return nil end
    local raid = Raids.of(base)
    local out = {posture = Raids.posture(base), crew = raid.crew}
    if raid.demand then out.n, out.x, out.y, out.dueDay = raid.demand.n, raid.demand.x, raid.demand.y, raid.demand.dueDay end
    if raid.paidUntil then out.untilDay = math.floor(raid.paidUntil / 24) end
    return out
end

return Raids
