-- Plytz's Knox Airspace: your base, and how visible it is from the air (single-player game or server only).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Where a player spends their nights, indoors or asleep, becomes their base after about three nights.
-- Players whose homes are close share one. Each game hour the base earns signature from what a crew
-- overhead could see or hear: lit windows at night, a running generator, fire and smoke, gunfire,
-- engines. Signature fades by about a third a day, so a quiet base goes back to hiding. A base that
-- stands out gets talked about: crews passing by mention it on the radio, the morning report says so,
-- and raiders listening on the same frequency remember the place.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Base")
local Catalog = require "OpRebirth/Catalog"

local Base = {}
OpRebirth.Base = Base

Base.CAUSES = {"lights", "generator", "fire", "shots", "engine", "lz"}

function Base.state()
    local data = OpRebirth.Scheduler.state()
    data.homes = data.homes or {}
    data.bases = data.bases or {}
    data.baseSeq = data.baseSeq or 0
    return data
end

local function enabled() return OpRebirth.setting("BaseNotice") ~= false end

-- b to the power e (b > 0), without the ^ operator
local function power(b, e) return math.exp(e * math.log(b)) end

function Base.isNight(hour)
    local b = Catalog.BASE
    return hour >= b.nightFrom or hour < b.nightTo
end

---------------------------------------------------------------- homes
--- Is the player at home for the night: indoors or asleep, not in a vehicle?
function Base.atHome(player)
    local inVehicle, asleep, indoors = false, false, false
    pcall(function() inVehicle = player:getVehicle() ~= nil end)
    if inVehicle then return false end
    pcall(function() asleep = player:isAsleep() == true end)
    pcall(function()
        local sq = player:getCurrentSquare()
        indoors = sq ~= nil and not sq:isOutside()
    end)
    return asleep or indoors
end

--- Count a night hour where the player is.
function Base.noteNight(player)
    local size = Catalog.BASE.cell
    local x, y = player:getX(), player:getY()
    local key = math.floor(x / size) .. "," .. math.floor(y / size)
    local homes = Base.state().homes
    local name = player:getUsername()
    homes[name] = homes[name] or {}
    local cell = homes[name][key] or {w = 0, sx = 0, sy = 0}
    cell.w, cell.sx, cell.sy = cell.w + 1, cell.sx + x, cell.sy + y
    homes[name][key] = cell
end

--- Older nights count for less; squares nobody sleeps in any more are forgotten.
function Base.fadeHomes(days)
    local factor = power(Catalog.BASE.homeDecay, days)
    for name, cells in pairs(Base.state().homes) do
        local keep = {}
        local any = false
        for key, cell in pairs(cells) do
            cell.w, cell.sx, cell.sy = cell.w * factor, cell.sx * factor, cell.sy * factor
            if cell.w >= 0.5 then keep[key], any = cell, true end
        end
        Base.state().homes[name] = any and keep or nil
    end
end

--- Where a player lives: the middle of the nights they spent in their most-slept square, or nil.
function Base.home(name)
    local cells = Base.state().homes[tostring(name)]
    local best = nil
    for _, cell in pairs(cells or {}) do
        if cell.w >= Catalog.BASE.homeMin and (not best or cell.w > best.w) then best = cell end
    end
    if not best then return nil end
    return best.sx / best.w, best.sy / best.w, best.w
end

---------------------------------------------------------------- bases
--- The base a player belongs to, or nil.
function Base.of(name)
    for _, base in ipairs(Base.state().bases) do
        if base.owners[tostring(name)] then return base end
    end
    return nil
end

--- The nearest base within `within` tiles of (x, y), or nil.
function Base.near(x, y, within)
    local best, bestDistance = nil, within or math.huge
    for _, base in ipairs(Base.state().bases) do
        local d = OpRebirth.distance(x, y, base.x, base.y)
        if d <= bestDistance then best, bestDistance = base, d end
    end
    return best
end

--- Match each player's home to a base (sharing one with players living close by), and forget bases
-- nobody has slept at for a while.
function Base.update()
    local data = Base.state()
    local today = OpRebirth.day()
    for name in pairs(data.homes) do
        local hx, hy = Base.home(name)
        if hx then
            local base = Base.near(hx, hy, Catalog.BASE.share)
            if not base then
                data.baseSeq = data.baseSeq + 1
                base = {id = data.baseSeq, x = hx, y = hy, sig = 0, owners = {}, known = {}, shots = 0, points = {}}
                data.bases[#data.bases + 1] = base
            end
            for _, other in ipairs(data.bases) do
                if other ~= base then other.owners[name] = nil end
            end
            base.owners[name] = today
        end
    end
    local keep = {}
    for _, base in ipairs(data.bases) do
        local sx, sy, n, anyone = 0, 0, 0, false
        for name, day in pairs(base.owners) do
            if today - day > Catalog.BASE.forgetDays then base.owners[name] = nil
            else
                anyone = true
                local hx, hy = Base.home(name)
                if hx then sx, sy, n = sx + hx, sy + hy, n + 1 end
            end
        end
        if n > 0 then base.x, base.y = sx / n, sy / n end
        if anyone then keep[#keep + 1] = base end
    end
    data.bases = keep
end

---------------------------------------------------------------- signature
--- The tier a signature puts a base in: hidden, seen, known or landmark.
function Base.tier(sig)
    local id = "hidden"
    for _, tier in ipairs(Catalog.SIGNATURE.tiers) do
        if (sig or 0) >= tier.from then id = tier.id end
    end
    return id
end

function Base.tierRank(id)
    for i, tier in ipairs(Catalog.SIGNATURE.tiers) do
        if tier.id == id then return i end
    end
    return 1
end

local function powered(sq)
    local on = false
    pcall(function() if sq:haveElectricity() then on = true end end)
    if not on then pcall(function() if sq:hasGridPower() then on = true end end) end
    if not on then pcall(function() if getWorld():isHydroPowerOn() then on = true end end) end
    return on
end

--- Can light from this room be seen outside: a window with no closed curtain, sheet or boards?
-- A room with no windows hides its lights; if the game won't say, the light shows.
local function showsLight(room)
    local shows, known = false, false
    pcall(function()
        local windows = room:getWindows()
        known = true
        for i = 0, windows:size() - 1 do
            local w = windows:get(i)
            local covered = false
            pcall(function()
                local curtain = w:HasCurtains()
                if curtain and not curtain:IsOpen() then covered = true end
            end)
            if not covered then pcall(function() if w:isBarricaded() then covered = true end end) end
            if not covered then shows = true end
        end
    end)
    return shows or not known
end

local function isA(obj, class) return instanceof(obj, class) end

local function isLit(obj)
    local lit = false
    pcall(function() lit = obj:isLit() == true end)
    return lit
end

--- What can be seen and heard at a base this hour. Returns {cause = points}.
function Base.measure(base, hour)
    local s, b = Catalog.SIGNATURE, Catalog.BASE
    local found = {lights = 0, generator = 0, fire = 0, shots = 0, engine = 0, lz = 0}
    local night = Base.isNight(hour)
    local cx, cy = math.floor(base.x), math.floor(base.y)
    local rooms, outsideGen = {}, false
    local ok = pcall(function()
        local cell = getCell()
        for z = 0, 1 do
            for x = cx - b.scan, cx + b.scan do
                for y = cy - b.scan, cy + b.scan do
                    local sq = cell:getGridSquare(x, y, z)
                    if sq then
                        pcall(function() if sq:haveFire() then found.fire = 1 end end)
                        local objects = sq:getObjects()
                        for i = 0, objects:size() - 1 do
                            local obj = objects:get(i)
                            if isA(obj, "IsoGenerator") then
                                local on = false
                                pcall(function() on = obj:isActivated() == true end)
                                if on then
                                    found.generator = 1
                                    if sq:isOutside() then outsideGen = true end
                                end
                            elseif isA(obj, "IsoFire") or ((isA(obj, "IsoFireplace") or isA(obj, "IsoBarbecue")) and isLit(obj)) then
                                found.fire = 1
                            elseif night and isA(obj, "IsoLightSwitch") then
                                local on = false
                                pcall(function() on = obj:isActivated() == true end)
                                local room = on and powered(sq) and sq:getRoom()
                                if room and rooms[room] == nil then rooms[room] = showsLight(room) end
                            end
                        end
                    end
                end
            end
        end
    end)
    if not ok then OpRebirth.log("base " .. tostring(base.id) .. ": the area couldn't be looked at") end
    for _, shows in pairs(rooms) do
        if shows then found.lights = s.lights end
    end
    if found.generator > 0 then found.generator = s.generator + (outsideGen and s.generatorOutside or 0) end
    if found.fire > 0 then found.fire = night and s.fireNight or s.fireDay end
    found.shots = math.min(s.shotsMax, math.floor((base.shots or 0) / s.shotsPerPoint))
    pcall(function()
        local vehicles = getCell():getVehicles()
        for i = 0, vehicles:size() - 1 do
            local v = vehicles:get(i)
            if v:isEngineRunning() and OpRebirth.distance(v:getX(), v:getY(), base.x, base.y) <= b.sources then
                found.engine = s.engine
            end
        end
    end)
    if OpRebirth.LZ and OpRebirth.LZ.signatureNear then
        found.lz = OpRebirth.LZ.signatureNear(base.x, base.y, night)
    end
    return found
end

--- Gunshots near a base (Combat.lua counts them on the shooter's client).
function Base.shots(player, n, x, y)
    if not enabled() then return nil end
    n = OpRebirth.clamp(math.floor(tonumber(n) or 0), 0, 30)
    x, y = tonumber(x) or (player and player:getX()), tonumber(y) or (player and player:getY())
    if n <= 0 or not x then return nil end
    local base = Base.near(x, y, Catalog.BASE.sources)
    if base then base.shots = (base.shots or 0) + n end
    return base
end

local function ownerNear(base)
    for _, player in ipairs(OpRebirth.players()) do
        if OpRebirth.distance(player:getX(), player:getY(), base.x, base.y) <= Catalog.BASE.near then return true end
    end
    return false
end

--- An hour passes at a base: its signature fades, then earns what can be seen and heard now
-- (only while one of its people is close enough for the area to be loaded).
function Base.hourly(base, hours, hour)
    local s = Catalog.SIGNATURE
    base.sig = (base.sig or 0) * power(s.decay, OpRebirth.clamp(hours or 1, 1, 48))
    if ownerNear(base) then
        local level = math.floor(OpRebirth.clamp(tonumber(OpRebirth.setting("BaseVisibility")) or 3, 1, #s.sensitivity))
        local found = Base.measure(base, hour)
        local total, top, topPoints = 0, nil, 0
        for _, cause in ipairs(Base.CAUSES) do
            local points = found[cause] or 0
            total = total + points
            if points > topPoints then top, topPoints = cause, points end
        end
        base.sig = base.sig + total * s.sensitivity[level]
        base.points = found
        if top then base.cause = top end
    end
    base.shots = 0
    base.sig = OpRebirth.clamp(base.sig, 0, s.max)
    local tier = Base.tier(base.sig)
    if Base.tierRank(tier) > Base.tierRank(base.best or "hidden") then
        base.best = tier
        if tier == "known" or tier == "landmark" then
            if OpRebirth.Story then OpRebirth.Story.log("talk", {x = base.x, y = base.y, w = tier}) end
        end
    end
    base.tierNow = tier
    return base.sig
end

---------------------------------------------------------------- being noticed
--- A crew flying past a base that stands out talks about it on the radio. Raiders do too, among
-- themselves, and they remember the place. Returns how many bases were noticed.
function Base.noticed()
    local now = OpRebirth.worldHours()
    local b = Catalog.BASE
    local count = 0
    for _, base in ipairs(Base.state().bases) do
        if Base.tier(base.sig) ~= "hidden" and now - (base.seenAt or -1000) >= b.seenGap then
            for _, flight in pairs(OpRebirth.Flights.list) do
                if flight.crew and not flight.test and not flight.leader and not flight.raid and flight.state ~= "falling"
                   and OpRebirth.distance(flight.x, flight.y, base.x, base.y) <= b.seenNear then
                    base.seenAt = now
                    local side = OpRebirth.Sides and OpRebirth.Sides.side(flight) or "military"
                    base.known = base.known or {}
                    base.known[side] = OpRebirth.day()
                    local cause = base.cause or "lights"
                    local key, lines = "seen_" .. cause, Catalog.SEEN_CALLS
                    if side == "raiders" then key, lines = "eyed", Catalog.EYED_CALLS end
                    OpRebirth.broadcast("call", {id = flight.id, e = key, n = ZombRand(lines) + 1, x = flight.x, y = flight.y,
                                                 c = flight.crew})
                    if OpRebirth.Story then
                        OpRebirth.Story.log(side == "raiders" and "eyed" or "seen", {c = flight.crew, x = base.x, y = base.y, w = cause})
                    end
                    count = count + 1
                    break
                end
            end
        end
    end
    return count
end

--- What the flight log and the morning report say about a player's base, or nil.
function Base.summary(name)
    local base = Base.of(name)
    if not base then return nil end
    return {x = base.x, y = base.y, sig = math.floor(base.sig or 0), tier = Base.tier(base.sig), cause = base.cause,
            points = base.points, known = base.known, people = (function()
                local n = 0
                for _ in pairs(base.owners) do n = n + 1 end
                return n
            end)()}
end

--- Every ten game minutes: crews notice bases; on the hour, nights are counted and signatures move.
function Base.tick()
    if not OpRebirth.isAuthority() or not enabled() then return 0 end
    local data = Base.state()
    local nowHour = math.floor(OpRebirth.worldHours())
    local noticed = Base.noticed()
    if data.baseHour == nil then data.baseHour = nowHour - 1 end
    local hours = nowHour - data.baseHour
    if hours <= 0 then return noticed end
    data.baseHour = nowHour
    local today = OpRebirth.day()
    if data.homeDay == nil then data.homeDay = today end
    if today > data.homeDay then
        Base.fadeHomes(today - data.homeDay)
        data.homeDay = today
    end
    local hour = OpRebirth.hourOfDay()
    if Base.isNight(hour) then
        for _, player in ipairs(OpRebirth.players()) do
            if Base.atHome(player) then Base.noteNight(player) end
        end
    end
    Base.update()
    for _, base in ipairs(data.bases) do Base.hourly(base, hours, hour) end
    return noticed
end

return Base
