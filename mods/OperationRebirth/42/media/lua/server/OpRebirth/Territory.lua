-- Plytz's Knox Airspace: who holds the sky over each part of the county (single-player game or server only).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- The county is split into square sectors on a military grid ("C4"). At first the army holds every
-- one of them: Knox County is under quarantine. Through the military response the army loses them one
-- by one, Louisville first, and never wins one back. A lost sector goes to the survivors, to the
-- raiders or to nobody at all, and from then on the sides fight over it every week or two.
--
-- A sector's owner steers which flights come over it, how often raiders come looking for a base in
-- it, and what the morning report says. When a fight for the sector a player is in comes due, it
-- isn't settled out of sight: a squad holds a building there (a last stand), the noise draws every
-- zombie for miles once a player gets close, and whether it holds depends on the dead around it and
-- on who comes to help. Last stands are rare, and away from the player: nothing comes of one unless
-- the player goes there. A few times a game week, rival aircraft fight somewhere in the county, most
-- of them far off (air battles).
-- Firing at a side's aircraft, bringing one down, being answered by one and saving a lost crew all
-- push that side's hold on the sector a little.
--
-- Sectors are only kept for the parts of the map players have been to (and their bases); the rest
-- follow a seeded history, the same on every machine for the same seed.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Territory")
local Catalog = require "OpRebirth/Catalog"

local Territory = {}
OpRebirth.Territory = Territory

local T = Catalog.TERRITORY
local S = Catalog.TERRITORY.stand
local B = Catalog.TERRITORY.battle

function Territory.on() return OpRebirth.setting("Territory") ~= false end
function Territory.standsOn() return Territory.on() and OpRebirth.setting("LastStands") ~= false end

function Territory.state()
    local data = OpRebirth.Scheduler.state()
    data.territory = data.territory or {}
    local state = data.territory
    state.sectors = state.sectors or {}
    state.day = state.day or -1
    return state
end

---------------------------------------------------------------- the grid
local LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"

function Territory.cellOf(x, y)
    return math.max(0, math.floor((tonumber(x) or 0) / T.size)), math.max(0, math.floor((tonumber(y) or 0) / T.size))
end
function Territory.key(gx, gy) return gx .. ":" .. gy end
function Territory.center(gx, gy) return (gx + 0.5) * T.size, (gy + 0.5) * T.size end
function Territory.parse(key)
    key = tostring(key)
    local at = string.find(key, ":", 1, true)
    if not at then return nil, nil end
    return tonumber(string.sub(key, 1, at - 1)), tonumber(string.sub(key, at + 1))
end

--- The nearest town to a sector's centre, if one is close enough to name it by.
function Territory.town(gx, gy)
    local cx, cy = Territory.center(gx, gy)
    local best, bestDistance = nil, T.townReach
    for _, town in ipairs(Catalog.TOWNS) do
        local d = OpRebirth.distance(cx, cy, town.x, town.y)
        if d < bestDistance then best, bestDistance = town, d end
    end
    return best
end

--- "C4", or "C4 (Muldraugh)" when a town is close by.
function Territory.label(gx, gy)
    local col = (gx % 26) + 1
    local letter = string.sub(LETTERS, col, col)
    if gx >= 26 then letter = letter .. letter end
    local name = letter .. tostring(gy + 1)
    local town = Territory.town(gx, gy)
    if town then name = name .. " (" .. town.name .. ")" end
    return name
end

---------------------------------------------------------------- the seeded history
local function draws(gx, gy, salt)
    local seed = (tonumber(OpRebirth.setting("FlightPlanSeed")) or 0) + 700000 + (salt or 0) * 1000
    return OpRebirth.Scheduler.generator(seed, gx * 977 + gy * 131 + 1)
end

local function weighted(list, r)
    local total = 0
    for _, entry in ipairs(list) do total = total + entry[2] end
    local point = r * total
    for _, entry in ipairs(list) do
        point = point - entry[2]
        if point < 0 then return entry[1] end
    end
    return list[#list][1]
end

local function days(name) return math.max(0, math.floor(tonumber(OpRebirth.setting(name)) or 0)) end

local function between(range, r) return range[1] + math.floor(r * (range[2] - range[1] + 1)) end

--- The day the army loses a sector, unless it holds on (Louisville falls first).
function Territory.fallDay(gx, gy)
    local draw = draws(gx, gy, 1)
    local evac, response = days("EvacuationDays"), days("ResponseDays")
    local town = Territory.town(gx, gy)
    local cx, cy = Territory.center(gx, gy)
    for _, city in ipairs(Catalog.TOWNS) do
        if city.city and OpRebirth.distance(cx, cy, city.x, city.y) <= T.cityReach then
            return evac + between(T.cityFall, draw())
        end
    end
    local from = evac + math.floor(response * T.fallFrom)
    local span = math.max(4, math.floor(response * (T.fallTo - T.fallFrom)))
    local day = from + math.floor(draw() * (span + 1))
    if town then day = day + T.townLater end   -- towns have garrisons; the woods go first
    return day
end

--- Who comes after the army, and who fights whom later.
function Territory.successor(r) return weighted(T.successor, r) end
function Territory.challenger(owner, r)
    if owner == "survivors" then return "raiders" end
    if owner == "raiders" then return "survivors" end
    return weighted(T.claimers, r)
end

--- A sector's history up to `upTo` from the seed alone: {o = owner, since, next = next fight's day, fall}.
function Territory.simulate(gx, gy, upTo)
    local s = {o = "military", since = 0, fall = Territory.fallDay(gx, gy), p = {}}
    if upTo < s.fall then
        s.next = s.fall
        return s
    end
    local draw = draws(gx, gy, 2)
    s.o, s.since = Territory.successor(draw()), s.fall
    local day = s.fall
    for _ = 1, 400 do
        day = day + between(T.contestDays, draw())
        if day > upTo then break end
        local challenger = Territory.challenger(s.o, draw())
        if draw() * 100 >= T.holdChance then s.o, s.since = challenger, day end
    end
    s.next = day
    return s
end

--- A kept sector (made from its seeded history the first time), or nil if it isn't kept and `create`
-- isn't set.
function Territory.sector(gx, gy, create)
    local sectors = Territory.state().sectors
    local key = Territory.key(gx, gy)
    if not sectors[key] and create then sectors[key] = Territory.simulate(gx, gy, OpRebirth.day()) end
    return sectors[key], key
end

--- Who holds the sky at (x, y): "military", "survivors", "raiders" or "none".
function Territory.ownerAt(x, y)
    local gx, gy = Territory.cellOf(x, y)
    local s = Territory.sector(gx, gy, false) or Territory.simulate(gx, gy, OpRebirth.day())
    return s.o, s
end

--- The side an event's flights fly for (as Sides.side, without a crew).
function Territory.sideOf(eventId)
    local pool = Catalog.CREW_POOL[eventId]
    if pool then return Catalog.SIDE_OF_POOL[pool] end
    local event = Catalog.event(eventId)
    if event and event.hostile then return "raiders" end
    return "military"
end

--- How much more (or less) an event's flights come over (x, y), from who holds it.
function Territory.bias(eventId, x, y)
    if not Territory.on() then return 1 end
    local owner = Territory.ownerAt(x, y)
    local row = T.bias[owner]
    return (row and row[Territory.sideOf(eventId)]) or 1
end

--- Raiders come looking for a base more often where they hold the sky, rarely where the army does.
function Territory.raidFactor(x, y)
    if not Territory.on() then return 1 end
    return T.raidFactor[(Territory.ownerAt(x, y))] or 1
end

---------------------------------------------------------------- pushing the balance
--- Something a player did for or against `side` at (x, y): it shifts that side's hold on the sector.
function Territory.push(x, y, side, amount)
    if not Territory.on() or not side or not x then return nil end
    local gx, gy = Territory.cellOf(x, y)
    local s = Territory.sector(gx, gy, true)
    s.p = s.p or {}
    s.p[side] = OpRebirth.clamp((s.p[side] or 0) + (tonumber(amount) or 0), -T.pressureMax, T.pressureMax)
    return s.p[side]
end

--- Chance in percent that `defender` keeps the sector against `challenger`.
function Territory.holdChance(s, defender, challenger)
    local p = s.p or {}
    local base = defender == "military" and T.armyHold or T.holdChance
    local lean = ((p[defender] or 0) - (p[challenger] or 0)) * T.pressureWeight
    return OpRebirth.clamp(base + lean, 5, 95)
end

local function decay(state, gone)
    local keep = 1
    for _ = 1, math.min(gone, 30) do keep = keep * T.pressureDecay end
    for _, s in pairs(state.sectors) do
        for side, value in pairs(s.p or {}) do
            local v = value * keep
            if math.abs(v) < 0.5 then v = 0 end
            s.p[side] = v
        end
    end
end

---------------------------------------------------------------- who hears about it
local function playersNear(x, y, within)
    local list = {}
    for _, player in ipairs(OpRebirth.players()) do
        if OpRebirth.distance(x, y, player:getX(), player:getY()) <= within then list[#list + 1] = player end
    end
    return list
end

local function inSector(player, gx, gy)
    local px, py = Territory.cellOf(player:getX(), player:getY())
    return px == gx and py == gy
end

local function hasBase(gx, gy)
    if not (OpRebirth.Base and OpRebirth.setting("BaseNotice") ~= false) then return false end
    for _, base in ipairs(OpRebirth.Base.state().bases or {}) do
        local bx, by = Territory.cellOf(base.x, base.y)
        if bx == gx and by == gy then return true end
    end
    return false
end

local function news(kind, gx, gy, side)
    if not OpRebirth.Story then return end
    local cx, cy = Territory.center(gx, gy)
    if #playersNear(cx, cy, T.newsReach) == 0 and not hasBase(gx, gy) then return end
    OpRebirth.Story.log(kind, {c = Territory.label(gx, gy), x = cx, y = cy, w = side})
end

--- Radio lines to every player within reach of (x, y), whether or not their radio is on.
local function tell(e, count, x, y, a1)
    if count <= 0 then return 0 end
    local n = ZombRand(count) + 1
    local told = 0
    for _, player in ipairs(playersNear(x, y, S.callReach)) do
        OpRebirth.broadcast("call", {e = e, n = n, x = x, y = y, to = player:getUsername(), a1 = a1})
        told = told + 1
    end
    return told
end

---------------------------------------------------------------- a sector changes hands
function Territory.flip(key, s, newOwner)
    local gx, gy = Territory.parse(key)
    local old = s.o
    s.o, s.since = newOwner, OpRebirth.day()
    s.next = OpRebirth.day() + between(T.contestDays, ZombRandFloat(0, 1))
    if s.p then s.p[old] = 0 end
    news(old == "military" and "armylost" or "taken", gx, gy, newOwner)
    OpRebirth.log("sector " .. Territory.label(gx, gy) .. ": " .. tostring(old) .. " -> " .. tostring(newOwner))
    return s
end

--- A fight for a sector, settled out of sight (or by a last stand: `held` given).
function Territory.resolve(key, s, defender, challenger, held)
    if held == nil then held = ZombRandFloat(0, 100) < Territory.holdChance(s, defender, challenger) end
    local today = OpRebirth.day()
    if defender == "military" and today >= (s.fall or 0) + T.armyMaxDelay then held = false end
    if held then
        s.held = (s.held or 0) + 1
        s.next = today + between(defender == "military" and T.armyDelay or T.contestDays, ZombRandFloat(0, 1))
        return true
    end
    Territory.flip(key, s, challenger)
    return false
end

---------------------------------------------------------------- last stands
--- A building some way from the player (stand.from-to tiles) for the squad to hold, or open ground.
function Territory.holdout(player)
    local px, py = player:getX(), player:getY()
    local Actions = OpRebirth.Actions
    for _ = 1, 40 do
        local a = ZombRandFloat(0, math.pi * 2)
        local d = ZombRandFloat(S.from, S.to)
        local x, y = math.floor(px + math.cos(a) * d), math.floor(py + math.sin(a) * d)
        local sq = Actions and Actions.square(x, y)
        local inside = false
        if sq then pcall(function() inside = sq:getBuilding() ~= nil end) end
        if inside then return x, y, true end
    end
    local a = ZombRandFloat(0, math.pi * 2)
    return math.floor(px + math.cos(a) * S.from), math.floor(py + math.sin(a) * S.from), false
end

--- Start a last stand for sector `key` near `player`. Returns the stand.
function Territory.startStand(key, s, defender, challenger, player)
    local state = Territory.state()
    local gx, gy = Territory.parse(key)
    local x, y, building = Territory.holdout(player)
    local now = OpRebirth.worldHours()
    local stand = {key = key, x = x, y = y, building = building, defender = defender, challenger = challenger,
                   hold = 100, started = now, ends = now + S.length, helpers = {}, spawned = 0, ticks = 0,
                   label = Territory.label(gx, gy)}
    state.stand = stand
    state.lastStand = OpRebirth.day()
    s.standing = true
    tell("standcall_" .. defender, S.callLines, x, y, stand.label)
    OpRebirth.broadcast("stand", {x = x, y = y, seconds = S.markSeconds, side = defender})
    Territory.sortie(stand, player)
    OpRebirth.log("last stand in " .. stand.label .. " at " .. x .. "," .. y .. ": " .. defender .. " against " .. challenger)
    return stand
end

--- Send (or send again) the defenders' aircraft over the stand, and raiders at a survivors' stand.
function Territory.sortie(stand, player)
    local Flights = OpRebirth.Flights
    if not (Flights and player) then return nil end
    local flight = stand.flight and Flights.list[stand.flight]
    if flight then return flight end
    flight = Flights.launch("stand_" .. stand.defender, {player = player, fixed = {x = stand.x, y = stand.y},
                                                         pool = T.pools[stand.defender], noFakeout = true,
                                                         distance = S.inbound})
    stand.flight = flight and flight.id or nil
    if stand.challenger == "raiders" and not stand.gunRun and stand.ticks >= S.gunRunAt then
        stand.gunRun = true
        if not Territory.clash(stand.key, stand.defender, "raiders", player, stand.x, stand.y) then
            Flights.launch("hijackers", {player = player, fixed = {x = stand.x, y = stand.y}, noFakeout = true,
                                         distance = S.inbound + 150})
        end
    end
    return flight
end

local function zombiesAround(x, y, radius)
    local n = 0
    if OpRebirth.Heat then
        for _, bin in ipairs(OpRebirth.Heat.sample(x, y, radius)) do n = n + bin.count end
    end
    return n
end

local function spawnAttackers(stand)
    if stand.challenger == "survivors" or type(addZombiesInOutfit) ~= "function" then return 0 end
    if stand.spawned >= S.attackers then return 0 end
    local n = math.min(S.attackers - stand.spawned, ZombRand(S.attackerBatch[1], S.attackerBatch[2] + 1))
    local a = ZombRandFloat(0, math.pi * 2)
    local d = ZombRandFloat(S.attackerFrom, S.attackerTo)
    local outfit = S.attackerOutfits[ZombRand(#S.attackerOutfits) + 1]
    pcall(addZombiesInOutfit, math.floor(stand.x + math.cos(a) * d), math.floor(stand.y + math.sin(a) * d), 0, n, outfit, 50)
    stand.spawned = stand.spawned + n
    return n
end

--- Every ten game minutes while a stand is on: noise, the dead coming, help arriving, the hold.
function Territory.stepStand()
    local state = Territory.state()
    local stand = state.stand
    if not stand then return nil end
    stand.ticks = stand.ticks + 1
    local nearby = playersNear(stand.x, stand.y, S.loaded)
    local helpers = playersNear(stand.x, stand.y, S.help)
    for _, player in ipairs(helpers) do stand.helpers[player:getUsername()] = true end
    if #nearby > 0 then
        stand.seen = true
        if type(addSound) == "function" then addSound(nil, stand.x, stand.y, 0, S.noise, 100) end
        spawnAttackers(stand)
        local z = zombiesAround(stand.x, stand.y, S.radius)
        local drain = math.min(S.drainCap, S.drainBase + z * S.drainPerZombie)
        if #helpers > 0 then
            if stand.defender == "raiders" then
                drain = drain + S.assaultPerHelper * #helpers   -- you're with the survivors storming it
            else
                drain = drain * S.helpCut
                stand.hold = math.min(100, stand.hold + S.helpBonus * #helpers)
            end
        end
        stand.hold = stand.hold - drain
        if stand.ticks % S.sortieEvery == 0 then Territory.sortie(stand, nearby[1]) end
        OpRebirth.broadcast("stand", {x = stand.x, y = stand.y, seconds = S.markSeconds, side = stand.defender,
                                      hold = math.max(0, math.floor(stand.hold))})
    end
    local now = OpRebirth.worldHours()
    if stand.hold <= 0 then return Territory.endStand(false) end
    if now >= stand.ends then
        if stand.seen then return Territory.endStand(stand.hold > 0) end
        local s = state.sectors[stand.key]
        return Territory.endStand(ZombRandFloat(0, 100) < Territory.holdChance(s or {}, stand.defender, stand.challenger))
    end
    return nil
end

--- The stand is over: the sector stays or changes hands, and whoever helped is remembered.
function Territory.endStand(held)
    local state = Territory.state()
    local stand = state.stand
    if not stand then return nil end
    state.stand = nil
    local s = state.sectors[stand.key]
    local gx, gy = Territory.parse(stand.key)
    -- the side the helpers fought for: the defenders, or the survivors storming a raider hold
    local helped = stand.defender == "raiders" and "survivors" or stand.defender
    local Actions = OpRebirth.Actions
    if s then
        s.standing = nil
        held = Territory.resolve(stand.key, s, stand.defender, stand.challenger, held)   -- the army can only hold so long
    end
    local won = (stand.defender == "raiders") ~= held   -- did the helpers' side win?
    local nearby = #playersNear(stand.x, stand.y, S.loaded) > 0
    if held then
        tell("standheld_" .. stand.defender, S.endLines, stand.x, stand.y, stand.label)
        news("standheld", gx, gy, stand.defender)
        if won and Actions and not OpRebirth.isEmpty(stand.helpers) and T.reward[helped] then
            Actions.leaveBag(T.reward[helped], stand.x, stand.y, 4)
        end
    else
        tell("standfell_" .. stand.defender, S.endLines, stand.x, stand.y, stand.label)
        news("standfell", gx, gy, stand.defender)
        if nearby and type(addZombiesInOutfit) == "function" then
            pcall(addZombiesInOutfit, stand.x, stand.y, 0, ZombRand(2, 5), T.fallen[stand.defender], 30)
        end
        if Actions then Actions.leaveBag(T.gear[stand.defender], stand.x, stand.y, 4) end
    end
    if OpRebirth.Sides and OpRebirth.setting("Consequences") ~= false then
        for name in pairs(stand.helpers) do
            OpRebirth.Sides.shift(name, helped, S.standing)
            if stand.defender == "raiders" then OpRebirth.Sides.shift(name, "raiders", -S.standing) end
        end
    end
    OpRebirth.broadcast("stand", {x = stand.x, y = stand.y, seconds = 0, side = stand.defender, done = true})
    OpRebirth.log("last stand in " .. stand.label .. (held and " held" or " fell"))
    return held and "held" or "fell"
end

---------------------------------------------------------------- air battles
-- A few times a game week (the Air battles option), two sides' aircraft fight somewhere in the county.
-- Most fights are far off: gunfire on the wind, maybe a jet tearing past on its way there, one boom,
-- then smoke on the horizon and a wreck out there (its emergency beacon on the radio) for whoever goes
-- looking. Now and then one comes close enough to watch. The winner's side gains ground in the sector;
-- a player who brings the would-be winner down first turns it around.

local function lean(s, defender, challenger)
    local p = (s and s.p) or {}
    return OpRebirth.clamp(50 + ((p[defender] or 0) - (p[challenger] or 0)) * T.pressureWeight, 20, 80)
end

--- Radio traffic about a fight over (x, y): radios pick it up from much further than crew calls.
function Territory.chatter(kind, x, y, label)
    OpRebirth.broadcast("call", {e = "battle_" .. kind, n = ZombRand(B.lines) + 1, x = x, y = y, a1 = label, far = true})
end

--- Follow a close fight until somebody is down.
function Territory.watch(kind, key, x, y, prey, hunter, loser, winner, preySide, hunterSide)
    local state = Territory.state()
    state.clash = {kind = kind, key = key, x = x, y = y, prey = prey.id, hunter = hunter.id, loser = loser.id,
                   winner = winner.id, sides = {[prey.id] = preySide, [hunter.id] = hunterSide},
                   started = OpRebirth.worldHours()}
    local label = Territory.label(Territory.parse(key))
    Territory.chatter(kind, x, y, label)
    OpRebirth.log("air battle (" .. kind .. ") over " .. label .. ": " .. preySide .. " against " .. hunterSide)
    return state.clash
end

--- Two rival helicopter crews fight over (x, y) near `player`, one hunting the other. Returns the clash.
function Territory.clash(key, defender, challenger, player, x, y, preyWins)
    local Flights = OpRebirth.Flights
    if not (Flights and player and x) or defender == "none" or challenger == "none" or defender == challenger then
        return nil
    end
    local state = Territory.state()
    if state.clash then return nil end
    local prey = Flights.launch("stand_" .. defender, {player = player, fixed = {x = x, y = y}, pool = T.pools[defender],
                                                       noFakeout = true, distance = B.inbound})
    if not prey then return nil end
    local hunter = Flights.launch("stand_" .. challenger, {player = player, chase = prey.id, pool = T.pools[challenger],
                                                           noFakeout = true, distance = B.inbound + 120})
    if not hunter then
        Flights.remove(prey.id, "clash")
        return nil
    end
    -- who goes down: an even fight, leaning toward the side that holds more of the sector
    if preyWins == nil then preyWins = ZombRandFloat(0, 100) < lean(state.sectors[key], defender, challenger) end
    local loser, winner = hunter, prey
    if not preyWins then loser, winner = prey, hunter end
    prey.crashAfter, hunter.crashAfter = nil, nil
    hunter.duel = {with = prey.id, range = B.heliRange, after = ZombRandFloat(B.duel[1], B.duel[2]), kill = loser.id}
    return Territory.watch("heli", key, x, y, prey, hunter, loser, winner, defender, challenger)
end

--- A military jet runs down a raider gunship over (x, y).
function Territory.intercept(key, player, x, y)
    local Flights = OpRebirth.Flights
    if not (Flights and player) or Territory.state().clash then return nil end
    local prey = Flights.launch("stand_raiders", {player = player, fixed = {x = x, y = y}, pool = T.pools.raiders,
                                                  noFakeout = true, distance = B.inbound})
    if not prey then return nil end
    local jet = Flights.launch("intercept", {player = player, fixed = {x = x, y = y}, noFakeout = true,
                                             distance = B.jetInbound})
    if not jet then
        Flights.remove(prey.id, "clash")
        return nil
    end
    prey.crashAfter = nil
    jet.duel = {with = prey.id, range = B.jetRange, after = 0.5, kill = prey.id}
    return Territory.watch("intercept", key, x, y, prey, jet, prey, jet, "raiders", "military")
end

--- Two deserter jets fight as they tear over `player`; the one hit trails away and goes down far off.
function Territory.rogueDuel(key, player)
    local Flights = OpRebirth.Flights
    if not (Flights and player) or Territory.state().clash then return nil end
    local angle = ZombRandFloat(0, math.pi * 2)
    local a, d = ZombRandFloat(0, math.pi * 2), ZombRandFloat(20, 60)
    local spot = {x = player:getX() + math.cos(a) * d, y = player:getY() + math.sin(a) * d}
    local lead = Flights.launch("roguejet", {player = player, fixed = spot, angle = angle, noFakeout = true,
                                             distance = B.jetInbound})
    if not lead then return nil end
    local chaser = Flights.launch("roguejet", {player = player, fixed = spot, angle = angle, noFakeout = true,
                                               distance = B.jetInbound + 45})
    if not chaser then
        Flights.remove(lead.id, "clash")
        return nil
    end
    local loser, winner = lead, chaser
    if ZombRand(2) == 0 then loser, winner = chaser, lead end
    chaser.duel = {with = lead.id, range = 90, after = 2.5, kill = loser.id, near = B.rogueNear, far = B.rogueFall}
    return Territory.watch("rogue", key, spot.x, spot.y, lead, chaser, loser, winner, "raiders", "raiders")
end

--- A fight far off over (x, y): heard, not seen, until the boom and the smoke.
function Territory.farBattle(kind, key, x, y, player, winner, loser)
    local state = Territory.state()
    local label = Territory.label(Territory.parse(key))
    state.battle = {kind = kind, key = key, x = x, y = y, winner = winner, loser = loser,
                    downAt = OpRebirth.worldHours() + ZombRand(B.downAfter[1], B.downAfter[2] + 1) / 6}
    OpRebirth.broadcast("battle", {x = x, y = y, jet = kind ~= "heli", bursts = ZombRand(B.bursts[1], B.bursts[2] + 1)})
    Territory.chatter(kind, x, y, label)
    if kind ~= "heli" and OpRebirth.Flights and player then
        -- a jet on its way there tears past within sight
        local px, py = player:getX(), player:getY()
        local toward = OpRebirth.atan2(y - py, x - px)
        local d = ZombRandFloat(B.jetPass[1], B.jetPass[2])
        local off = toward + ZombRandFloat(-0.6, 0.6)
        OpRebirth.Flights.launch(kind == "intercept" and "intercept" or "roguejet",
                                 {player = player, fixed = {x = px + math.cos(off) * d, y = py + math.sin(off) * d},
                                  angle = toward + math.pi, noFakeout = true, distance = B.jetInbound})
    end
    OpRebirth.log("air battle (" .. kind .. ", far) over " .. label .. ": " .. tostring(winner) .. " beat " .. tostring(loser))
    return state.battle
end

--- A fight is over: the winners gain ground in the sector, and it may make the morning report.
function Territory.settle(kind, key, winner, loser)
    local gx, gy = Territory.parse(key)
    if kind == "rogue" then
        news("roguejets", gx, gy)
        return winner
    end
    local cx, cy = Territory.center(gx, gy)
    Territory.push(cx, cy, winner, T.push.clash)
    Territory.push(cx, cy, loser, -T.push.clash)
    news("battle", gx, gy, winner)
    return winner
end

--- The far fight's kill: one boom, smoke on the horizon, and the wreck left for later.
function Territory.stepBattle()
    local state = Territory.state()
    local b = state.battle
    if not b or OpRebirth.worldHours() < b.downAt then return nil end
    state.battle = nil
    local aircraft = b.kind == "rogue" and "jet" or (T.aircraft[b.loser] or "utility")
    local event = b.kind == "rogue" and "roguejet" or ("stand_" .. b.loser)
    if OpRebirth.Actions then
        OpRebirth.Actions.farCrash({id = 0, event = event, aircraft = aircraft},
                                   b.x + ZombRandFloat(-60, 60), b.y + ZombRandFloat(-60, 60), true)
    end
    return Territory.settle(b.kind, b.key, b.winner, b.loser)
end

--- An aircraft came down (Actions): if it was in a close fight, the fight is over.
function Territory.crashed(flight)
    local state = Territory.state()
    local c = state.clash
    if not (c and flight and flight.id) then return nil end
    local won, lost
    if flight.id == c.loser then won, lost = c.sides[c.winner], c.sides[c.loser]
    elseif flight.id == c.winner then won, lost = c.sides[c.loser], c.sides[c.winner]   -- brought down first
    else return nil end
    local Flights = OpRebirth.Flights
    for _, id in ipairs({c.prey, c.hunter}) do
        local other = Flights and Flights.list[id]
        if other then other.duel, other.crashAfter = nil, nil end
    end
    state.clash = nil
    return Territory.settle(c.kind, c.key, won, lost)
end

--- A close fight nobody finished (both gone, or too long) is called off.
function Territory.stepClash()
    local state = Territory.state()
    local c = state.clash
    if not c then return nil end
    local Flights = OpRebirth.Flights
    local gone = not (Flights and (Flights.list[c.prey] or Flights.list[c.hunter]))
    if gone or OpRebirth.worldHours() - c.started > B.giveUpHours then state.clash = nil end
    return nil
end

--- % chance of an air battle on a given day, by the Air battles option.
function Territory.battleChance()
    local level = math.floor(tonumber(OpRebirth.setting("AirBattles")) or 3)
    return B.chance[level] or 0
end

--- Start an air battle somewhere around `player`: usually far off, now and then close.
function Territory.startBattle(player, today)
    local phase = OpRebirth.Scheduler.phaseOn(today)
    if not phase or phase == "evacuation" or not player then return nil end
    local close = ZombRandFloat(0, 100) < B.closeChance
    local range = close and B.close or B.far
    local a, d = ZombRandFloat(0, math.pi * 2), ZombRandFloat(range[1], range[2])
    local x = math.max(60, math.floor(player:getX() + math.cos(a) * d))
    local y = math.max(60, math.floor(player:getY() + math.sin(a) * d))
    local gx, gy = Territory.cellOf(x, y)
    local s, key = Territory.sector(gx, gy, true)
    local r = ZombRandFloat(0, 100)
    local kind = "heli"
    if phase == "aftermath" and r < B.rogueShare then kind = "rogue"
    elseif phase ~= "aftermath" and r < B.interceptShare then kind = "intercept" end
    local defender = s.o == "none" and "survivors" or s.o
    local challenger = defender == "military" and "raiders" or Territory.challenger(defender, ZombRandFloat(0, 1))
    if close then
        if kind == "heli" then return Territory.clash(key, defender, challenger, player, x, y) end
        if kind == "intercept" then return Territory.intercept(key, player, x, y) end
        return Territory.rogueDuel(key, player)
    end
    local winner, loser = "military", "raiders"
    if kind == "rogue" then winner, loser = "raiders", "raiders"
    elseif kind == "heli" then
        if ZombRandFloat(0, 100) < lean(s, defender, challenger) then winner, loser = defender, challenger
        else winner, loser = challenger, defender end
    end
    return Territory.farBattle(kind, key, x, y, player, winner, loser)
end

--- Once a game day: maybe a battle, at a random hour (it waits while another fight is on).
function Territory.rollBattle(player, today)
    local state = Territory.state()
    if state.battleDay ~= today then
        state.battleDay, state.battleAt = today, nil
        local chance = Territory.battleChance() * math.max(0.4, OpRebirth.skyLeft(today))
        if ZombRandFloat(0, 100) < chance then state.battleAt = today * 24 + ZombRandFloat(B.hours[1], B.hours[2]) end
    end
    if not state.battleAt or OpRebirth.worldHours() < state.battleAt then return nil end
    if state.battle or state.clash then return nil end
    state.battleAt = nil
    return Territory.startBattle(player, today)
end

---------------------------------------------------------------- the clock
--- A sector's fight is due: sometimes a last stand if a player is there, otherwise settled quietly.
local function due(key, s, here, today)
    local defender = s.o
    if defender == "none" then
        -- nobody to fight: someone simply moves in, unless the player keeps everyone out
        local claimer = Territory.challenger("none", ZombRandFloat(0, 1))
        if ZombRandFloat(0, 100) < T.claimChance then Territory.flip(key, s, claimer)
        else s.next = today + between(T.contestDays, ZombRandFloat(0, 1)) end
        return
    end
    local challenger = defender == "military" and Territory.successor(ZombRandFloat(0, 1))
                       or Territory.challenger(defender, ZombRandFloat(0, 1))
    local gx, gy = Territory.parse(key)
    local state = Territory.state()
    if Territory.standsOn() and here and not state.stand then
        if s.standRoll == nil then
            s.standRoll = ZombRandFloat(0, 100) < S.chance and today >= (state.lastStand or -99) + S.gapDays
        end
        if s.standRoll then
            local hour = OpRebirth.hourOfDay()
            if hour >= S.hours[1] and hour <= S.hours[2] then
                s.standRoll = nil
                Territory.startStand(key, s, defender, challenger, here)
                return
            end
            if today <= s.next then return end   -- wait for daylight
        end
    elseif Territory.standsOn() and hasBase(gx, gy) and today < s.next + S.baseWait then
        return   -- a fight at someone's home waits a little for them to be there
    end
    s.standRoll = nil
    Territory.resolve(key, s, defender, challenger)
end

--- Every ten game minutes (from the planner).
function Territory.tick()
    if not OpRebirth.isAuthority() or not Territory.on() then return 0 end
    local state = Territory.state()
    local today = OpRebirth.day()
    if state.day < today then
        if state.day >= 0 then decay(state, today - state.day) end
        state.day = today
    end
    -- keep the sectors players are in, and their bases'
    local here = {}
    local players = OpRebirth.NoFly and OpRebirth.NoFly.validPlayers() or OpRebirth.players()
    for _, player in ipairs(players) do
        local gx, gy = Territory.cellOf(player:getX(), player:getY())
        local _, key = Territory.sector(gx, gy, true)
        here[key] = here[key] or player
    end
    if OpRebirth.Base and OpRebirth.setting("BaseNotice") ~= false then
        for _, base in ipairs(OpRebirth.Base.state().bases or {}) do
            local gx, gy = Territory.cellOf(base.x, base.y)
            Territory.sector(gx, gy, true)
        end
    end
    if state.stand then Territory.stepStand() end
    if state.clash then Territory.stepClash() end
    if state.battle then Territory.stepBattle() end
    local keys = {}
    for key in pairs(state.sectors) do keys[#keys + 1] = key end
    table.sort(keys)
    local changed = 0
    for _, key in ipairs(keys) do
        local s = state.sectors[key]
        if s and not s.standing and today >= (s.next or 0) then
            local before = s.o
            due(key, s, here[key], today)
            if s.o ~= before then changed = changed + 1 end
        end
    end
    if #players > 0 then Territory.rollBattle(players[ZombRand(#players) + 1], today) end
    return changed
end

---------------------------------------------------------------- what the flight log shows
local AROUND = {{0, -1, "N"}, {1, -1, "NE"}, {1, 0, "E"}, {1, 1, "SE"}, {0, 1, "S"}, {-1, 1, "SW"}, {-1, 0, "W"}, {-1, -1, "NW"}}

function Territory.summary(player)
    if not (Territory.on() and player) then return nil end
    local gx, gy = Territory.cellOf(player:getX(), player:getY())
    local owner, s = Territory.ownerAt(player:getX(), player:getY())
    local out = {label = Territory.label(gx, gy), o = owner, since = s.since, around = {}}
    for _, step in ipairs(AROUND) do
        local nx, ny = gx + step[1], gy + step[2]
        if nx >= 0 and ny >= 0 then
            local ns = Territory.sector(nx, ny, false) or Territory.simulate(nx, ny, OpRebirth.day())
            out.around[#out.around + 1] = {dir = step[3], label = Territory.label(nx, ny), o = ns.o}
        end
    end
    local stand = Territory.state().stand
    if stand then
        out.stand = {label = stand.label, side = stand.defender, hold = math.max(0, math.floor(stand.hold)),
                     x = stand.x, y = stand.y}
    end
    return out
end

return Territory
