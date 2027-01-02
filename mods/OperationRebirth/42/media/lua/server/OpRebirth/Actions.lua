-- Plytz's Knox Airspace: what flights do to the world (single-player game or server only).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Supply drops and crashes change the world here. Gunfire is announced as a volley: each client then
-- resolves the hits on the zombies it controls and on its own player (see client/OpRebirth/Effects.lua),
-- because in multiplayer zombies and player bodies belong to the clients.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Actions")
local Catalog = require "OpRebirth/Catalog"

local Actions = {}
OpRebirth.Actions = Actions

local function itemExists(fullType)
    local manager = getScriptManager()
    if not manager then return false end
    local ok, found = pcall(function() return manager:FindItem(fullType) end)
    return ok and found ~= nil
end

local function newItem(fullType)
    if not itemExists(fullType) then return nil end
    if type(instanceItem) == "function" then return instanceItem(fullType) end
    return InventoryItemFactory.CreateItem(fullType)
end

Actions.newItem = newItem

local function square(x, y)
    if type(getSquare) == "function" then return getSquare(math.floor(x), math.floor(y), 0) end
    local cell = getCell()
    return cell and cell:getGridSquare(math.floor(x), math.floor(y), 0)
end

local function isWater(sq)
    -- B42 renamed PropertyContainer:Is to :has; keep Is as a fallback for older builds.
    local props = sq:getProperties()
    if not props then return false end
    local ok, water = pcall(function() return props:has(IsoFlagType.water) end)
    if ok then return water == true end
    ok, water = pcall(function() return props:Is(IsoFlagType.water) end)
    return ok and water == true
end

--- Put an item on the ground and make sure multiplayer clients see it.
function Actions.place(sq, item, ox, oy)
    if pcall(function() sq:AddWorldInventoryItem(item, ox, oy, 0, true) end) then return true end
    sq:AddWorldInventoryItem(item, ox, oy, 0)
    if OpRebirth.isServer() then
        pcall(function() item:getWorldItem():transmitCompleteItemToClients() end)
    end
    return true
end

Actions.square = square

--- An outdoor, walkable ground square near (x, y), or nil when that area is not loaded.
function Actions.openGround(x, y, spread)
    for _ = 1, 20 do
        local sq = square(x + ZombRand(-spread, spread + 1), y + ZombRand(-spread, spread + 1))
        if sq and sq:isOutside() and sq:isFree(false) and not isWater(sq) then return sq end
    end
    local sq = square(x, y)
    if sq and sq:isOutside() then return sq end
    return nil
end

--- Fill a bag from a loot table: `rolls` picks weighted by each entry's number.
function Actions.fill(container, loot)
    local pool, total = {}, 0
    local beacons = OpRebirth.setting("StrikeBeacons") ~= false
    for _, entry in ipairs(loot.items) do
        if itemExists(entry[1]) and (beacons or entry[1] ~= Catalog.BEACON_ITEM) then
            pool[#pool + 1] = entry
            total = total + entry[2]
        end
    end
    local added = 0
    if total == 0 then return 0 end
    for _ = 1, loot.rolls do
        local roll = ZombRand(total)
        for _, entry in ipairs(pool) do
            roll = roll - entry[2]
            if roll < 0 then
                if container:AddItem(entry[1]) then added = added + 1 end
                break
            end
        end
    end
    return added
end

Actions.CHUTE_SECONDS = 18   -- real seconds a crate hangs under its parachute
Actions.falling = {}
Actions.nextChute = 0
Actions.lures = {}
Actions.nextLure = 0
Actions.followups = {}
Actions.runs = {}

--- Release the event's supply bags (event.crates, default 1): each drifts down under its own parachute
-- and lands on open ground near the target. A bag only exists in the world once it has landed.
-- Returns the first parachute, or nil when nothing could be dropped.
function Actions.drop(flight, event)
    if OpRebirth.NoFly and not flight.test and OpRebirth.NoFly.contains(flight.tx, flight.ty, 0) then
        OpRebirth.log("flight " .. flight.id .. ": drop skipped inside No-Fly Zone")
        return nil
    end
    if event.sling and Actions.sling(flight) then return true end
    if event.lure then
        local sq = Actions.openGround(flight.tx, flight.ty, 10)
        if not sq then return nil end
        Actions.nextChute = Actions.nextChute % 40000 + 1
        local chute = {id = Actions.nextChute, event = event.id, lure = true,
                       x = sq:getX() + 0.5, y = sq:getY() + 0.5,
                       z = math.max(4, flight.alt or 20), left = Actions.CHUTE_SECONDS}
        chute.rate = chute.z / chute.left
        Actions.falling[#Actions.falling + 1] = chute
        OpRebirth.broadcast("chute", {id = chute.id, x = chute.x, y = chute.y, z = chute.z, rate = chute.rate})
        return chute
    end
    local loot = Catalog.LOOT[event.loot]
    if not loot then return nil end
    local first = nil
    for k = 1, event.crates or 1 do
        local sq = nil
        if OpRebirth.setting("DropCrates") ~= false then
            local cx, cy = Actions.landingZone(flight.tx, flight.ty, 6 + 4 * k, 1)
            sq = cx and square(cx, cy)
        end
        sq = sq or Actions.openGround(flight.tx, flight.ty, 6 + 4 * k)
        if not sq then
            OpRebirth.log("flight " .. flight.id .. ": drop area not loaded, nothing dropped")
            return first
        end
        Actions.nextChute = Actions.nextChute % 40000 + 1   -- renderer ids stay below its other ranges
        local chute = {id = Actions.nextChute, event = event.id, x = sq:getX() + 0.5, y = sq:getY() + 0.5,
                       z = math.max(4, (flight.alt or 20) - k + 1), left = Actions.CHUTE_SECONDS + k - 1}
        chute.rate = chute.z / chute.left
        Actions.falling[#Actions.falling + 1] = chute
        OpRebirth.broadcast("chute", {id = chute.id, x = chute.x, y = chute.y, z = chute.z, rate = chute.rate})
        first = first or chute
    end
    if first and OpRebirth.Story and not flight.test then OpRebirth.Story.log("drop", {c = flight.crew, x = first.x, y = first.y}) end
    return first
end

--- Clear, open ground for a helicopter to set down on within `reach` tiles of (x, y): a patch of
-- outdoor, free, dry squares wide enough for the rotor. Returns its centre, or nil.
--- Sling load: lower a working vehicle onto clear ground by the target, fuelled, with its key in the
-- glovebox (or hotwired when no key can be made). Returns the vehicle, or nil when there is no room
-- or no vehicle can be made (the flight then drops a crate instead).
Actions.SLING_CLEAR = 8   -- tiles from any player
function Actions.sling(flight)
    if type(addVehicleDebug) ~= "function" then return nil end
    -- clear ground near the target, and never on top of a player
    local x, y = nil, nil
    for _ = 1, 12 do
        local lx, ly = Actions.landingZone(flight.tx + ZombRand(-30, 31), flight.ty + ZombRand(-30, 31), 6)
        if lx and OpRebirth.Flights.clearOfPlayers(lx, ly, Actions.SLING_CLEAR) then x, y = lx, ly break end
    end
    local sq = x and square(x, y)
    if not sq then return nil end
    local names = {}
    for _, name in ipairs(Catalog.SLING_VEHICLES) do
        local ok, script = pcall(function() return getScriptManager():getVehicle(name) end)
        if ok and script then names[#names + 1] = name end
    end
    if #names == 0 then return nil end
    local ok, vehicle = pcall(addVehicleDebug, names[ZombRand(#names) + 1], IsoDirections.N, nil, sq)
    if not ok or not vehicle then return nil end
    pcall(function() vehicle:repair() end)
    pcall(function()
        local tank = vehicle:getPartById("GasTank")
        tank:setContainerContentAmount(tank:getContainerCapacity() * ZombRandFloat(0.4, 0.7))
    end)
    local keyed = pcall(function()
        local key = vehicle:createVehicleKey()
        vehicle:getPartById("GloveBox"):getItemContainer():AddItem(key)
    end)
    if not keyed then pcall(function() vehicle:setHotwired(true) end) end
    OpRebirth.broadcast("slung", {x = x, y = y})
    if OpRebirth.Story and not flight.test then OpRebirth.Story.log("drop", {c = flight.crew, x = x, y = y}) end
    OpRebirth.broadcast("call", {id = flight.id, e = "slung", n = keyed and 1 or 2, x = flight.x, y = flight.y, to = flight.target})
    OpRebirth.log("flight " .. flight.id .. " set a vehicle down at " .. x .. "," .. y)
    return vehicle
end

Actions.LZ_HALF = 4
--- Is every square within `half` of (cx, cy) outdoor, free, dry ground? A wide patch is sampled every
-- other square.
function Actions.roomAt(cx, cy, half)
    local step = half > 2 and 2 or 1
    for dx = -half, half, step do
        for dy = -half, half, step do
            local sq = square(cx + dx, cy + dy)
            if not (sq and sq:isOutside() and sq:isFree(false) and not isWater(sq)) then return false end
        end
    end
    return true
end

--- `half` (default LZ_HALF) sets the patch: squares out from its centre in each direction.
function Actions.landingZone(x, y, reach, half)
    half = half or Actions.LZ_HALF
    for try = 1, 40 do
        local spread = (try == 1) and 0 or reach
        local cx = math.floor(x + ZombRand(-spread, spread + 1))
        local cy = math.floor(y + ZombRand(-spread, spread + 1))
        if Actions.roomAt(cx, cy, half) then return cx + 0.5, cy + 0.5 end
    end
    return nil
end

--- Leave a filled bag from loot table `lootId` on the ground near (x, y), or in `hold` (a wreck's or
-- crate's container) when there is one. Returns the bag or nil.
function Actions.leaveBag(lootId, x, y, spread, hold)
    local loot = Catalog.LOOT[lootId]
    local bag = loot and (newItem(loot.container) or newItem(loot.fallback))
    local sq = bag and not hold and Actions.openGround(x, y, spread or 3)
    if not (bag and (hold or sq)) then return nil end
    local inventory = bag.getInventory and bag:getInventory() or bag:getItemContainer()
    Actions.fill(inventory, loot)
    if hold then hold:AddItem(bag) else Actions.place(sq, bag, ZombRandFloat(0.2, 0.8), ZombRandFloat(0.2, 0.8)) end
    return bag
end

---------------------------------------------------------------- our wreck and crate models
--- Set one of our static model vehicles (Catalog.MODELS) down on square `sq`, facing `angle` degrees,
-- with paint `skin`. Returns it, or nil when it can't be made there.
function Actions.model(name, sq, skin, angle)
    if type(addVehicleDebug) ~= "function" or not sq then return nil end
    local ok, script = pcall(function() return getScriptManager():getVehicle(name) end)
    if not ok or not script then return nil end
    local made, vehicle = pcall(addVehicleDebug, name, IsoDirections.N, nil, sq)
    if not made or not vehicle then return nil end
    -- a blocked spot still hands back a vehicle, but one that never entered the world
    local placed, onSquare = pcall(function() return vehicle:getSquare() end)
    if not placed or not onSquare then return nil end
    if skin then pcall(function() vehicle:setSkinIndex(skin) end) end
    if angle then pcall(function() vehicle:setAngles(0, angle, 0) end) end
    return vehicle
end

--- The container of one of our model vehicles, or nil.
function Actions.hold(vehicle, partId)
    if not vehicle then return nil end
    local ok, container = pcall(function() return vehicle:getPartById(partId):getItemContainer() end)
    return ok and container or nil
end

--- Is this one of our model vehicles, `name` being its Catalog.MODELS script name?
function Actions.isModel(vehicle, name)
    local ok, script = pcall(function() return vehicle:getScriptName() end)
    return ok and script ~= nil and (script == name or "Base." .. script == name)
end

--- A crash leaves our wreck on open ground near (x, y), in the aircraft's paint. Returns it or nil.
function Actions.wreck(flight, x, y)
    if OpRebirth.setting("CrashWrecks") == false then return nil end
    local craft = Catalog.aircraft(flight.aircraft)
    if craft and craft.jet then return nil end   -- our wreck is a helicopter's; a jet leaves only debris
    local models = Catalog.MODELS
    local lx, ly = Actions.landingZone(x, y, models.wreckReach)
    if not lx or not OpRebirth.Flights.clearOfPlayers(lx, ly, models.wreckClear) then return nil end
    local skin = models.skins[Catalog.WRECK[flight.aircraft] or ""] or 0
    local vehicle = Actions.model(models.wreck, square(lx, ly), skin, ZombRand(360))
    if vehicle then OpRebirth.log("flight " .. flight.id .. " left its wreck at " .. math.floor(lx) .. "," .. math.floor(ly)) end
    return vehicle
end

--- A supply drop lands as our crate on (x, y) when there is room for it. Returns it or nil.
function Actions.crate(x, y)
    if OpRebirth.setting("DropCrates") == false then return nil end
    local models = Catalog.MODELS
    if not Actions.roomAt(math.floor(x), math.floor(y), 1) then return nil end
    if not OpRebirth.Flights.clearOfPlayers(x, y, models.crateClear) then return nil end
    return Actions.model(models.crate, square(x, y), nil, ZombRand(360))
end

--- Find a vehicle by its id among those loaded.
function Actions.vehicleById(id)
    id = tonumber(id)
    if not id then return nil end
    if type(getVehicleById) == "function" then
        local ok, vehicle = pcall(getVehicleById, id)
        if ok and vehicle then return vehicle end
    end
    local ok, list = pcall(function() return getCell():getVehicles() end)
    if not ok or not list then return nil end
    for i = 0, list:size() - 1 do
        local vehicle = list:get(i)
        if vehicle and vehicle:getId() == id then return vehicle end
    end
    return nil
end

--- A player breaks an empty supply crate down: the crate goes and its planks and nails stay. Returns a
-- translation key to tell them how it went, or nil when it isn't theirs to break.
function Actions.breakCrate(player, vehicle)
    local models = Catalog.MODELS
    if not (player and vehicle and Actions.isModel(vehicle, models.crate)) then return nil end
    local x, y = vehicle:getX(), vehicle:getY()
    if OpRebirth.distance(x, y, player:getX(), player:getY()) > models.breakReach then return nil end
    local hold = Actions.hold(vehicle, models.cratePart)
    if hold and not hold:isEmpty() then return "UI_OpRebirth_CrateNotEmpty" end
    local sq = vehicle:getSquare() or square(x, y)
    if not pcall(function() vehicle:permanentlyRemove() end) then return nil end
    for _, entry in ipairs(models.crateWood) do
        for _ = 1, entry[2] do
            local item = newItem(entry[1])
            if item and sq then Actions.place(sq, item, ZombRandFloat(0.1, 0.9), ZombRandFloat(0.1, 0.9)) end
        end
    end
    return "UI_OpRebirth_CrateBroken"
end

--- The crate touches down: the filled bag appears in our crate model, or on the ground when there is
-- no room for the crate.
function Actions.land(chute)
    local event = Catalog.event(chute.event)
    local sq = square(chute.x, chute.y)
    OpRebirth.broadcast("landed", {id = chute.id, x = chute.x, y = chute.y})
    if chute.lure or (event and event.lure) then
        return sq and Actions.placeLure(sq) or nil
    end
    local lootId = chute.loot or (event and event.loot)
    local loot = lootId and Catalog.LOOT[lootId]
    if not (loot and sq) then return nil end
    local bag = newItem(loot.container) or newItem(loot.fallback)
    if not bag then return nil end
    local inventory = bag.getInventory and bag:getInventory() or bag:getItemContainer()
    local added = Actions.fill(inventory, loot)
    local crate = Actions.crate(chute.x, chute.y)
    local hold = Actions.hold(crate, Catalog.MODELS.cratePart)
    if hold then hold:AddItem(bag) else Actions.place(sq, bag, ZombRandFloat(0.2, 0.8), ZombRandFloat(0.2, 0.8)) end
    if type(addSound) == "function" then addSound(nil, sq:getX(), sq:getY(), 0, 25, 60) end
    OpRebirth.log("supply drop landed with " .. added .. " items at " .. sq:getX() .. "," .. sq:getY() .. (hold and " in a crate" or ""))
    return bag
end

---------------------------------------------------------------- airstrikes
Actions.bombs = {}
Actions.BLAST_NOISE = 220    -- tiles; every zombie for blocks around hears it
Actions.BLAST_FIRE = 35      -- percent chance a blast sets the ground alight

--- Release a stick of bombs along the jet's heading, centred on its target. They burst in turn as
-- the jet passes overhead.
function Actions.bomb(flight, event)
    if OpRebirth.NoFly and not flight.test and OpRebirth.NoFly.contains(flight.tx, flight.ty, 0) then
        OpRebirth.log("flight " .. flight.id .. ": airstrike aborted over No-Fly Zone")
        return 0
    end
    local b = event.bombs
    OpRebirth.broadcast("bomb_warn", {x = flight.tx, y = flight.ty, delay = b.delay})
    for k = 1, b.count do
        local along = (k - (b.count + 1) / 2) * b.spacing
        Actions.bombs[#Actions.bombs + 1] = {
            x = flight.tx + flight.dx * along + ZombRandFloat(-2, 2),
            y = flight.ty + flight.dy * along + ZombRandFloat(-2, 2),
            r = b.radius, left = b.delay + (k - 1) * 0.15, fire = b.fire,
        }
    end
    if OpRebirth.Story and not flight.test then OpRebirth.Story.log("strike", {x = flight.tx, y = flight.ty}) end
    OpRebirth.log("flight " .. flight.id .. " released " .. b.count .. " bombs over " .. math.floor(flight.tx) .. "," .. math.floor(flight.ty))
    return b.count
end

--- A-10 close air support GAU-8 30mm gun run: 12 heavy strafing impacts along the jet's heading,
-- with the iconic rotary-cannon BRRRRT arriving 0.45s after impacts start (real speed-of-sound delay).
function Actions.gunRun(flight, event)
    if OpRebirth.NoFly and not flight.test and OpRebirth.NoFly.contains(flight.tx, flight.ty, 0) then
        OpRebirth.log("flight " .. flight.id .. ": gun run aborted over No-Fly Zone")
        return 0
    end
    local g = event.gunRun or {bursts = 12, spacing = 3.5, radius = 5, delay = 0.7}
    local dx, dy = flight.dx or 1, flight.dy or 0
    for k = 1, g.bursts do
        local along = (k - (g.bursts + 1) / 2) * g.spacing
        Actions.runs[#Actions.runs + 1] = {
            id = flight.id,
            x = flight.tx + dx * along + ZombRandFloat(-1.2, 1.2),
            y = flight.ty + dy * along + ZombRandFloat(-1.2, 1.2),
            ax = flight.x, ay = flight.y, az = flight.alt or 55,
            r = g.radius or 5, left = (g.delay or 0.7) + (k - 1) * 0.065,
        }
    end
    OpRebirth.broadcast("gunrun_brrrt", {x = flight.tx, y = flight.ty, delay = (g.delay or 0.7) + 0.45})
    if type(addSound) == "function" then addSound(nil, math.floor(flight.tx), math.floor(flight.ty), 0, 200, 100) end
    if OpRebirth.Story and not flight.test then OpRebirth.Story.log("strike", {x = flight.tx, y = flight.ty}) end
    OpRebirth.log("flight " .. flight.id .. " began A-10 gun run over " .. math.floor(flight.tx) .. "," .. math.floor(flight.ty))
    return g.bursts
end

--- One bomb bursts: every client resolves the blast on its own zombies and players. `fire` is the
-- percent chance it sets the ground alight (default BLAST_FIRE; firebombs always do).
function Actions.blast(x, y, r, fire)
    OpRebirth.broadcast("blast", {x = x, y = y, r = r})
    if type(addSound) == "function" then addSound(nil, math.floor(x), math.floor(y), 0, Actions.BLAST_NOISE, 100) end
    if ZombRand(100) < (fire or Actions.BLAST_FIRE) then
        local sq = square(x, y)
        if sq and sq:isOutside() then pcall(function() IsoFireManager.StartFire(getCell(), sq, true, 60) end) end
    end
end

--- Advance falling crates, bombs, active acoustic lures and spotter follow-ups.
function Actions.step(dt)
    if #Actions.bombs > 0 then
        local waiting = {}
        for _, bomb in ipairs(Actions.bombs) do
            bomb.left = bomb.left - dt
            if bomb.left <= 0 then Actions.blast(bomb.x, bomb.y, bomb.r, bomb.fire) else waiting[#waiting + 1] = bomb end
        end
        Actions.bombs = waiting
    end
    if #Actions.runs > 0 then
        local waiting = {}
        for _, r in ipairs(Actions.runs) do
            r.left = r.left - dt
            if r.left <= 0 then
                OpRebirth.broadcast("volley", {id = r.id, x = r.x, y = r.y, range = r.r, hit = 85,
                                               players = false, heavy = true, ax = r.ax, ay = r.ay, az = r.az})
            else
                waiting[#waiting + 1] = r
            end
        end
        Actions.runs = waiting
    end
    if #Actions.falling > 0 then
        local keep = {}
        for _, chute in ipairs(Actions.falling) do
            chute.left = chute.left - dt
            chute.z = math.max(0, chute.z - chute.rate * dt)
            if chute.left <= 0 then Actions.land(chute) else keep[#keep + 1] = chute end
        end
        Actions.falling = keep
    end
    if not OpRebirth.isEmpty(Actions.lures) then
        local L = Catalog.LURE
        for id, lure in pairs(Actions.lures) do
            lure.left = lure.left - dt
            lure.wait = lure.wait - dt
            if lure.left <= 0 then
                if lure.item then pcall(function() lure.item:getModData().active = false end) end
                Actions.lures[id] = nil
                OpRebirth.broadcast("lure", {id = id, active = false})
            elseif lure.wait <= 0 then
                lure.wait = L.pulseEvery
                if type(addSound) == "function" then addSound(nil, math.floor(lure.x), math.floor(lure.y), 0, L.noise, 100) end
                OpRebirth.broadcast("lure_pulse", {id = id, x = lure.x, y = lure.y})
            end
        end
    end
    if #Actions.followups > 0 then
        local keep = {}
        for _, job in ipairs(Actions.followups) do
            job.wait = job.wait - dt
            if job.wait <= 0 then
                local player = OpRebirth.findPlayer(job.target) or OpRebirth.players()[1]
                if player and OpRebirth.Flights then
                    OpRebirth.Flights.launch(job.event, {player = player, fixed = {x = job.x, y = job.y},
                                                         noFakeout = true, test = job.test})
                end
            else
                keep[#keep + 1] = job
            end
        end
        Actions.followups = keep
    end
end

---------------------------------------------------------------- 0.11.0 aircraft events
--- True when a ground square is actively burning.
function Actions.isBurning(sq)
    if not sq then return false end
    if sq.burning == true then return true end
    if IsoFlagType and IsoFlagType.burning and sq.has then
        local ok, burning = pcall(sq.has, sq, IsoFlagType.burning)
        if ok and burning == true then return true end
    end
    return false
end

--- Water bomber dump: extinguish fires in a strip along the aircraft's heading and soak the ground.
function Actions.waterDrop(flight, event)
    local w = event.waterDrop or {length = 28, width = 5}
    local dx, dy = flight.dx or 1, flight.dy or 0
    local px, py = -dy, dx
    local halfL, halfW = math.floor(w.length / 2), math.floor(w.width / 2)
    local seen, putOut = {}, 0
    for along = -halfL, halfL do
        for across = -halfW, halfW do
            local gx = math.floor(flight.tx + dx * along + px * across + 0.5)
            local gy = math.floor(flight.ty + dy * along + py * across + 0.5)
            local key = gx .. "," .. gy
            if not seen[key] then
                seen[key] = true
                local sq = square(gx, gy)
                if sq then
                    if Actions.isBurning(sq) then
                        putOut = putOut + 1
                        pcall(function() sq:stopFire() end)
                        pcall(function() sq:transmitStopFire() end)
                        if sq.burning then sq.burning = false end
                    end
                    if SCampfireSystem and SCampfireSystem.putOut then pcall(SCampfireSystem.putOut, sq) end
                end
            end
        end
    end
    OpRebirth.broadcast("waterdrop", {x = flight.tx, y = flight.ty, dx = dx, dy = dy,
                                      length = w.length, width = w.width})
    if type(addSound) == "function" then addSound(nil, math.floor(flight.tx), math.floor(flight.ty), 0, 40, 80) end
    OpRebirth.log("flight " .. flight.id .. " dropped water over " .. math.floor(flight.tx) .. "," .. math.floor(flight.ty)
                  .. " (extinguished " .. putOut .. ")")
    return putOut
end

--- Containment sprayer pass: lay a line of visible smoke/mist clouds along the aircraft's path.
function Actions.spray(flight, event)
    local s = event.spray or {plumes = 8, spacing = 7, radius = 6, seconds = 26}
    local dx, dy = flight.dx or 1, flight.dy or 0
    local placed = 0
    for k = 1, s.plumes do
        local along = (k - (s.plumes + 1) / 2) * s.spacing
        local gx, gy = math.floor(flight.tx + dx * along), math.floor(flight.ty + dy * along)
        local sq = square(gx, gy)
        if sq and sq:isOutside() then
            placed = placed + 1
            if IsoFireManager and IsoFireManager.StartSmoke then
                pcall(function() IsoFireManager.StartSmoke(getCell(), sq, true, 100, 500) end)
            end
        end
    end
    if OpRebirth.setting("SprayerMist") ~= false then
        OpRebirth.broadcast("mist", {x = flight.tx, y = flight.ty, dx = dx, dy = dy,
                                     plumes = s.plumes, spacing = s.spacing, radius = s.radius, seconds = s.seconds})
    end
    OpRebirth.log("flight " .. flight.id .. " sprayed " .. placed .. " mist plumes over "
                  .. math.floor(flight.tx) .. "," .. math.floor(flight.ty))
    return placed
end

--- Pick one weighted item type from a loot table.
local function pickLoose(loot)
    local pool, total = {}, 0
    for _, entry in ipairs(loot.items) do
        if itemExists(entry[1]) then pool[#pool + 1] = entry; total = total + entry[2] end
    end
    if total == 0 then return nil end
    local roll = ZombRand(total)
    for _, entry in ipairs(pool) do
        roll = roll - entry[2]
        if roll < 0 then return entry[1] end
    end
    return pool[#pool][1]
end

--- Panic evac spill: drop a filled suitcase plus loose valuables/meds when yanking away.
function Actions.spill(flight, event)
    local placed = 0
    if Actions.leaveBag(event.loot, flight.x, flight.y, 6) then placed = placed + 1 end
    local loot = Catalog.LOOT[event.loot]
    if loot then
        for _ = 1, event.spillCount or 3 do
            local fullType = pickLoose(loot)
            local item = fullType and newItem(fullType)
            local sq = item and Actions.openGround(flight.x, flight.y, 8)
            if item and sq then
                Actions.place(sq, item, ZombRandFloat(0.1, 0.9), ZombRandFloat(0.1, 0.9))
                placed = placed + 1
            end
        end
    end
    return placed
end

--- Crippled heavy lifter jettison: kick out one parachute drop along its smoking track.
function Actions.jettisonOne(flight, event, index)
    local j = event.jettison
    if not j then return nil end
    local sq = Actions.openGround(flight.x, flight.y, 6)
    if not sq then return nil end
    Actions.nextChute = Actions.nextChute % 40000 + 1
    local chute = {id = Actions.nextChute, event = event.id, loot = j.loot,
                   x = sq:getX() + 0.5, y = sq:getY() + 0.5,
                   z = math.max(4, flight.alt or 24), left = 9 + (index or 1) * 1.2}
    chute.rate = chute.z / chute.left
    Actions.falling[#Actions.falling + 1] = chute
    OpRebirth.broadcast("chute", {id = chute.id, x = chute.x, y = chute.y, z = chute.z, rate = chute.rate})
    return chute
end

--- Midnight blackout smuggler: drop an unmarked duffel straight onto open ground (no chute, no marker).
function Actions.smuggleDrop(flight, event)
    local bag = Actions.leaveBag(event.loot or "smuggler", flight.x, flight.y, 5)
    if not bag then return nil end
    if type(addSound) == "function" then addSound(nil, math.floor(flight.x), math.floor(flight.y), 0, 18, 60) end
    OpRebirth.broadcast("thud", {x = flight.x, y = flight.y})
    OpRebirth.log("flight " .. flight.id .. " dropped unmarked cargo near " .. math.floor(flight.x) .. "," .. math.floor(flight.y))
    return bag
end

--- High-altitude recon jet double sonic boom: shakes the county and trips nearby alarmed vehicles.
function Actions.sonicBoom(flight, event)
    local tx, ty = flight.tx, flight.ty
    OpRebirth.broadcast("sonicboom", {x = tx, y = ty})
    if type(addSound) == "function" then addSound(nil, math.floor(tx), math.floor(ty), 0, 180, 100) end
    local alarms = 0
    if OpRebirth.setting("SonicBoomAlarms") ~= false then
        local ok, list = pcall(function() return getCell():getVehicles() end)
        if ok and list then
            for i = 0, list:size() - 1 do
                if alarms >= 3 then break end
                local v = list:get(i)
                if v then
                    local okDist, near = pcall(function()
                        return OpRebirth.distance(v:getX(), v:getY(), tx, ty) <= 90 and v:isAlarmed() == true
                    end)
                    if okDist and near then
                        if pcall(function() v:triggerAlarm() end) then alarms = alarms + 1 end
                    end
                end
            end
        end
    end
    OpRebirth.log("sonic boom over " .. math.floor(tx) .. "," .. math.floor(ty) .. " (alarms tripped: " .. alarms .. ")")
    return alarms
end

--- Joyrider tossing junk (and occasional useful items) out the door.
function Actions.tossJunk(flight, event)
    local loot = Catalog.LOOT[event.loot or "joyriderJunk"]
    if not loot then return 0 end
    local placed = 0
    for _ = 1, ZombRand(1, 3) do
        local fullType = pickLoose(loot)
        local item = fullType and newItem(fullType)
        local sq = item and Actions.openGround(flight.x, flight.y, 7)
        if item and sq then
            Actions.place(sq, item, ZombRandFloat(0.1, 0.9), ZombRandFloat(0.1, 0.9))
            placed = placed + 1
        end
    end
    return placed
end

--- Mid-air collision burning debris trail: scrap and safe ground embers along the spiral path.
function Actions.debrisPiece(flight)
    local sq = Actions.openGround(flight.x, flight.y, 4)
    if not sq then return false end
    local pieces = {"Base.ScrapMetal", "Base.SmallSheetMetal", "Base.Wire"}
    local item = newItem(pieces[ZombRand(#pieces) + 1])
    if item then Actions.place(sq, item, ZombRandFloat(0.1, 0.9), ZombRandFloat(0.1, 0.9)) end
    local x, y = sq:getX(), sq:getY()
    local clear = OpRebirth.Flights and OpRebirth.Flights.clearOfPlayers(x, y, 16)
    local nearBase = OpRebirth.Base and OpRebirth.setting("BaseNotice") ~= false
                     and OpRebirth.Base.near(x, y, Catalog.RAIDS.noFireNear)
    if clear and not nearBase then
        pcall(function() IsoFireManager.StartFire(getCell(), sq, true, 40) end)
    end
    return true
end

--- Spotter finishes scanning and queues a follow-up gunship sweep or relief drop on the spotted grid.
function Actions.spotterReport(flight, event)
    local Heat = OpRebirth.Heat
    local hx, hy = Heat and Heat.hottest(flight.tx, flight.ty, 120, 12)
    local wait = flight.test and 12 or 65
    local follow, kind
    if hx and OpRebirth.Flights.clearOfPlayers(hx, hy, 30) then
        follow, kind = "cleanup", "strike"
    else
        follow, kind, hx, hy = "relief", "aid", flight.tx, flight.ty
    end
    Actions.followups[#Actions.followups + 1] = {
        event = follow, x = hx, y = hy, target = flight.target, wait = wait, test = flight.test or false,
    }
    local n = ZombRand(Catalog.SPOTTER_CALLS[kind] or 1) + 1
    OpRebirth.broadcast("call", {id = flight.id, e = "spotter_" .. kind, n = n, x = flight.x, y = flight.y, c = flight.crew})
    OpRebirth.log("spotter " .. flight.id .. " marked " .. math.floor(hx) .. "," .. math.floor(hy) .. " for " .. follow)
    return follow
end

---------------------------------------------------------------- acoustic lure pods
--- Place an active acoustic lure pod on `sq` and start its siren pulses.
function Actions.placeLure(sq)
    if not sq then return nil end
    Actions.nextLure = Actions.nextLure + 1
    local id = Actions.nextLure
    local item = newItem(Catalog.LURE_ITEM)
    if item then
        pcall(function()
            local data = item:getModData()
            data.opRebirthLure = id
            data.active = true
        end)
        Actions.place(sq, item, 0.5, 0.5)
    end
    local x, y = sq:getX() + 0.5, sq:getY() + 0.5
    Actions.lures[id] = {id = id, x = x, y = y, left = Catalog.LURE.seconds, wait = 0, item = item}
    OpRebirth.broadcast("lure", {id = id, x = x, y = y, active = true, seconds = Catalog.LURE.seconds})
    OpRebirth.log("acoustic lure pod #" .. id .. " active at " .. math.floor(x) .. "," .. math.floor(y))
    return Actions.lures[id]
end

--- Shut off an active acoustic lure pod when the player is beside it. Returns a translation key or nil.
function Actions.silenceLure(player, lureId)
    if not player then return nil end
    local L = Catalog.LURE
    local lure = lureId and Actions.lures[tonumber(lureId)]
    if not lure then
        -- find nearest active lure within reach
        local best, bestD = nil, L.reach
        for _, entry in pairs(Actions.lures) do
            local d = OpRebirth.distance(player:getX(), player:getY(), entry.x, entry.y)
            if d <= bestD then best, bestD = entry, d end
        end
        lure = best
    end
    if not lure then return nil end
    if OpRebirth.distance(player:getX(), player:getY(), lure.x, lure.y) > L.reach then return nil end
    if lure.item then pcall(function() lure.item:getModData().active = false end) end
    Actions.lures[lure.id] = nil
    OpRebirth.broadcast("lure", {id = lure.id, active = false})
    return "UI_OpRebirth_LureSilenced"
end

local function scanContainerById(container, wanted, expectedType)
    if not (container and container.getItems) then return nil, nil end
    local list = container:getItems()
    for i = 0, list:size() - 1 do
        local it = list:get(i)
        if it then
            if it.getID and it:getID() == wanted then
                local ft = it.getFullType and it:getFullType()
                if not expectedType or ft == expectedType then return it, container end
            end
            local sub = (it.getInventory and it:getInventory()) or nil
            if sub and sub ~= container then
                local found, subC = scanContainerById(sub, wanted, expectedType)
                if found then return found, subC end
            end
        end
    end
    return nil, nil
end

local function findLureItem(player, itemOrId)
    if type(itemOrId) == "table" or type(itemOrId) == "userdata" then return itemOrId, nil, nil end
    local wanted = tonumber(itemOrId)
    if not wanted or not player then return nil, nil, nil end
    local inv = player.getInventory and player:getInventory()
    local carried, cont = scanContainerById(inv, wanted, Catalog.LURE_ITEM)
    if carried then return carried, cont, nil end
    local px, py = math.floor(player:getX()), math.floor(player:getY())
    local r = Catalog.LURE.reach
    for dx = -r, r do
        for dy = -r, r do
            local sq = square(px + dx, py + dy)
            local objs = sq and sq.getWorldObjects and sq:getWorldObjects()
            if objs then
                for i = 0, objs:size() - 1 do
                    local wo = objs:get(i)
                    local it = wo and wo:getItem()
                    if it and it.getID and it:getID() == wanted then return it, nil, {sq = sq, wo = wo} end
                end
            end
        end
    end
    return nil, nil, nil
end

--- Dismantle a silenced acoustic lure pod into battery, electronics scrap and wire.
function Actions.dismantleLure(player, itemOrId)
    if not player then return nil end
    local item, container, worldRef = findLureItem(player, itemOrId)
    if not item then return nil end
    local fullType = item.getFullType and item:getFullType()
    if fullType ~= Catalog.LURE_ITEM then return nil end
    local data = item.getModData and item:getModData() or {}
    if data.active and Actions.lures[data.opRebirthLure] then return "UI_OpRebirth_LureStillOn" end
    if worldRef then
        pcall(function() worldRef.sq:transmitRemoveItemFromSquare(worldRef.wo) end)
    elseif container then
        pcall(function() container:Remove(item) end)
    else
        local c = item.getContainer and item:getContainer()
        if c then pcall(function() c:Remove(item) end)
        else
            local wo = item.getWorldItem and item:getWorldItem()
            local sq = wo and wo.getSquare and wo:getSquare()
            if sq and wo then
                pcall(function() sq:transmitRemoveItemFromSquare(wo) end)
            else
                -- fallback: remove matching world item from nearby ground squares
                local px, py = math.floor(player:getX()), math.floor(player:getY())
                local r = Catalog.LURE.reach
                local removed = false
                for dx = -r, r do
                    for dy = -r, r do
                        local gsq = square(px + dx, py + dy)
                        local objs = gsq and gsq.getWorldObjects and gsq:getWorldObjects()
                        if objs then
                            for i = 0, objs:size() - 1 do
                                local gwo = objs:get(i)
                                if gwo and gwo:getItem() == item then
                                    pcall(function() gsq:transmitRemoveItemFromSquare(gwo) end)
                                    removed = true
                                    break
                                end
                            end
                        end
                        if removed then break end
                    end
                    if removed then break end
                end
            end
        end
    end
    local inv = player.getInventory and player:getInventory()
    for _, entry in ipairs(Catalog.LURE.scrap) do
        for _ = 1, entry[2] do
            local part = newItem(entry[1])
            if part then
                if inv and inv.AddItem then inv:AddItem(part)
                else
                    local sq = square(player:getX(), player:getY())
                    if sq then Actions.place(sq, part, 0.5, 0.5) end
                end
            end
        end
    end
    return "UI_OpRebirth_LureDismantled"
end

function Actions.landAll()
    for _, chute in ipairs(Actions.falling) do Actions.land(chute) end
    Actions.falling = {}
end

if not Actions.registered and Events then
    Actions.registered = true
    Events.OnSave.Add(function() if OpRebirth.isAuthority() then Actions.landAll() end end)
end

--- Announce a burst of fire. The gunner aims into the circle the aircraft flies around, so each burst
-- lands somewhere near the target; `range` is how far from that spot a burst can hit.
function Actions.volley(flight, event)
    local attack = event.attack
    local spread = (event.radius or 20) * 0.4
    local gx = flight.tx + ZombRandFloat(-spread, spread)
    local gy = flight.ty + ZombRandFloat(-spread, spread)
    OpRebirth.broadcast("volley", {id = flight.id, x = gx, y = gy, range = attack.range, hit = attack.hit,
                             players = attack.targets == "all", ax = flight.x, ay = flight.y, az = flight.alt})
end

local function firstOutfit(list)
    return list and list[ZombRand(#list) + 1]
end

--- What can be pulled out of a wreck: airframe parts strewn around it, and the crew's kit in a bag
-- inside the wreck (`hold`), or thrown clear when there is no wreck. Returns the number of items placed.
function Actions.salvage(flight, x, y, hold)
    local placed = 0
    for _, part in ipairs(Catalog.SALVAGE) do
        if ZombRand(100) < part[2] then
            local item = newItem(part[1])
            local spot = Actions.openGround(x, y, 5)
            if item and spot then
                Actions.place(spot, item, ZombRandFloat(0, 1), ZombRandFloat(0, 1))
                placed = placed + 1
            end
        end
    end
    if Actions.leaveBag(Catalog.WRECK[flight.aircraft] or "", x, y, 7, hold) then placed = placed + 1 end
    return placed
end

--- The aircraft hits the ground: fire, a loud bang, debris and its crew rising as zombies.
function Actions.crash(flight, event)
    if not flight or flight.crashed then return false end
    flight.crashed = true
    local cx, cy = flight.x, flight.y
    if OpRebirth.NoFly then
        -- Never explode or drop inaccessible wreckage inside an off-map RV / Vehicle Interior cell!
        if OpRebirth.NoFly.interiorsOn() and OpRebirth.NoFly.isOffMap(cx, cy, 0) then
            OpRebirth.log("flight " .. tostring(flight.id) .. " crash skipped inside off-map interior cell")
            return false
        end
        if OpRebirth.NoFly.contains(cx, cy, 0) then
            cx, cy = OpRebirth.NoFly.safeSpot(cx, cy)
            OpRebirth.log("flight " .. tostring(flight.id) .. " crash diverted outside No-Fly Zone to " .. math.floor(cx) .. "," .. math.floor(cy))
        end
    end
    local sq = Actions.openGround(cx, cy, 3)
    if not sq then
        OpRebirth.broadcast("crash", {id = flight.id, x = cx, y = cy})
        OpRebirth.log("flight " .. flight.id .. " crashed out of sight")
        Actions.later(flight, cx, cy)
        if OpRebirth.Story then OpRebirth.Story.crashed(flight, cx, cy) end
        if OpRebirth.Territory then OpRebirth.Territory.crashed(flight) end
        if OpRebirth.LZ then OpRebirth.LZ.crashed(flight, cx, cy) end
        if OpRebirth.Market and not flight.lzOrder and not flight.refuelSide and not flight.lzAid then
            OpRebirth.Market.onLoss(flight, flight.airWarSide)
        end
        return false
    end
    local x, y = Actions.remains(flight, sq, true)
    if type(addSound) == "function" then addSound(nil, math.floor(x), math.floor(y), 0, 180, 100) end
    -- Broadcast exact final wreck coordinates so map pins land right on the wreck itself
    OpRebirth.broadcast("crash", {id = flight.id, x = x, y = y})
    if OpRebirth.Story then OpRebirth.Story.crashed(flight, x, y) end
    if OpRebirth.Territory then OpRebirth.Territory.crashed(flight) end
    if OpRebirth.LZ then OpRebirth.LZ.crashed(flight, x, y) end
    if OpRebirth.Market and not flight.lzOrder and not flight.refuelSide and not flight.lzAid then
        OpRebirth.Market.onLoss(flight, flight.airWarSide)
    end
    OpRebirth.log("flight " .. flight.id .. " crashed at " .. x .. "," .. y)
    return true
end

--- What a crash leaves on `sq`: the wreck, debris, salvage, the crew. `burning`: it has just come down.
-- Returns where it all is.
function Actions.remains(flight, sq, burning)
    local x, y = sq:getX(), sq:getY()
    -- the wreck comes to rest on open ground nearby; the fire, debris and crew gather round it
    local wreck = Actions.wreck(flight, x, y)
    if wreck then
        local wsq = wreck:getSquare()
        if wsq then sq, x, y = wsq, wsq:getX(), wsq:getY() end
    end
    local hold = Actions.hold(wreck, Catalog.MODELS.wreckPart)
    -- a wreck never sets a base on fire
    local nearBase = OpRebirth.Base and OpRebirth.setting("BaseNotice") ~= false
                     and OpRebirth.Base.near(x, y, Catalog.RAIDS.noFireNear)
    if burning and not nearBase then pcall(function() IsoFireManager.StartFire(getCell(), sq, true, 100) end) end
    for _, debris in ipairs({"Base.ScrapMetal", "Base.SheetMetal", "Base.SmallSheetMetal", "Base.Wire"}) do
        local item = newItem(debris)
        local spot = Actions.openGround(x, y, 4)
        if item and spot then Actions.place(spot, item, ZombRandFloat(0, 1), ZombRandFloat(0, 1)) end
    end
    if OpRebirth.setting("CrashSalvage") then Actions.salvage(flight, x, y, hold) end
    -- brought down by players: what the hostile crew carried is theirs now
    if flight.shotDown then Actions.leaveBag("wreckHostile", x, y, 7, hold) end
    -- ghost flight: untouched pilot gear and a final note aboard the wreck
    if flight.event == "ghost" then
        Actions.leaveBag("ghostPilot", x, y, 7, hold)
        local note = newItem(Catalog.LEAFLET_ITEM)
        if note then
            pcall(function()
                local data = note:getModData()
                data.phase, data.n = "ghost", ZombRand(Catalog.GHOST_NOTES or 3) + 1
            end)
            if hold then hold:AddItem(note) else Actions.place(sq, note, 0.5, 0.5) end
        end
    end
    -- recoverable flight recorder (black box) inside the wreck hold or beside the crash
    if OpRebirth.setting("CrashBlackBoxes") ~= false and ZombRand(100) < (Catalog.BLACKBOX and Catalog.BLACKBOX.chance or 75) then
        local box = newItem(Catalog.BLACKBOX_ITEM)
        if box then
            pcall(function()
                local data = box:getModData()
                data.crew = flight.crew
                data.aircraft = flight.aircraft
                data.event = flight.event
                data.day = OpRebirth.day()
                data.crashX = x
                data.crashY = y
                data.decoded = false
            end)
            if hold then hold:AddItem(box) else Actions.place(sq, box, ZombRandFloat(0.2, 0.8), ZombRandFloat(0.2, 0.8)) end
        end
    end
    local outfit = firstOutfit(Catalog.CREW[flight.aircraft])
    if outfit and type(addZombiesInOutfit) == "function" then
        pcall(addZombiesInOutfit, x + 2, y + 1, 0, ZombRand(1, 4), outfit, 20)
    end
    return x, y
end

---------------------------------------------------------------- crashes nobody saw
-- A crash too far from everyone for the ground to be there is kept, and what it left is set down the
-- first time a player comes near (it has burnt out by then).
local function sites()
    local data = OpRebirth.Scheduler.state()
    data.sites = data.sites or {}
    return data.sites
end
Actions.sites = sites

--- Keep a crash at (x, y) for later (never storing off-map interior cells or No-Fly Zones).
function Actions.later(flight, x, y)
    if not flight or flight.test or not x then return nil end
    if OpRebirth.NoFly then
        if OpRebirth.NoFly.interiorsOn() and OpRebirth.NoFly.isOffMap(x, y, 0) then return nil end
        if OpRebirth.NoFly.contains(x, y, 0) then x, y = OpRebirth.NoFly.safeSpot(x, y) end
    end
    local list = sites()
    while #list >= Catalog.MODELS.sitesKept do table.remove(list, 1) end
    local site = {x = math.floor(x), y = math.floor(y), id = flight.id or 0, event = flight.event,
                  aircraft = flight.aircraft, crew = flight.crew, shotDown = flight.shotDown or nil,
                  day = OpRebirth.day(), decodedByBox = false}
    list[#list + 1] = site
    return site
end

--- An aircraft comes down far from everyone: one boom heard from far off, smoke on the horizon, and
-- the wreck kept for whoever goes looking. `quiet`: not a crew the story follows (an air battle's).
function Actions.farCrash(flight, x, y, quiet)
    if not flight or flight.crashed then return false end
    flight.crashed = true
    x, y = x or flight.x, y or flight.y
    if OpRebirth.NoFly then
        if OpRebirth.NoFly.interiorsOn() and OpRebirth.NoFly.isOffMap(x, y, 0) then return false end
        if OpRebirth.NoFly.contains(x, y, 0) then x, y = OpRebirth.NoFly.safeSpot(x, y) end
    end
    OpRebirth.broadcast("crash", {id = flight.id, x = x, y = y, far = true})
    Actions.later(flight, x, y)
    if OpRebirth.Story and not quiet then OpRebirth.Story.crashed(flight, x, y) end
    if OpRebirth.Territory and not quiet then OpRebirth.Territory.crashed(flight) end
    if OpRebirth.Market then OpRebirth.Market.onLoss(flight, flight.airWarSide) end
    OpRebirth.log("flight " .. tostring(flight.id) .. " came down far off at " .. math.floor(x) .. "," .. math.floor(y))
    return true
end

--- Every ten game minutes: set down what a kept crash left once a player is near enough to see it.
function Actions.tickSites()
    if not OpRebirth.isAuthority() then return 0 end
    local list = sites()
    local today, placed = OpRebirth.day(), 0
    local models = Catalog.MODELS
    for i = #list, 1, -1 do
        local site = list[i]
        if today - (site.day or today) > models.siteDays then
            table.remove(list, i)
        elseif not OpRebirth.Flights.clearOfPlayers(site.x, site.y, models.siteReach) then
            local sq = Actions.openGround(site.x, site.y, 3)
            if sq then
                table.remove(list, i)
                Actions.remains(site, sq, false)
                placed = placed + 1
            end
        end
    end
    return placed
end

---------------------------------------------------------------- flight recorders (black boxes)
local function findPlayerItem(player, itemOrId, expectedType)
    if type(itemOrId) == "table" or type(itemOrId) == "userdata" then
        local ft = itemOrId.getFullType and itemOrId:getFullType()
        if not expectedType or ft == expectedType then return itemOrId end
        return nil
    end
    local wanted = tonumber(itemOrId)
    local inv = player and player.getInventory and player:getInventory()
    if not (wanted and inv) then return nil end
    local found = scanContainerById(inv, wanted, expectedType)
    return found
end

--- Decode a salvaged flight recorder (Black Box): reveals the newest unvisited crash site (never
-- repeating an already-decoded site, and never placing a site in an off-map interior or No-Fly Zone)
-- and pins it straight onto the player's world map.
function Actions.decodeBlackBox(player, itemOrId)
    if not player then return nil end
    local box = findPlayerItem(player, itemOrId, Catalog.BLACKBOX_ITEM)
    if not box then return nil end
    local data = box.getModData and box:getModData() or {}
    if data.decoded then return "UI_OpRebirth_BlackBoxAlready" end
    data.decoded = true

    -- Ensure the source wreck this black box came from is also pinned if it wasn't yet
    if data.crashX and data.crashY then
        local srcLabel = data.crew and (tostring(data.crew) .. " crash") or nil
        OpRebirth.sendTo(player, "mappin", {kind = "crash", x = data.crashX, y = data.crashY, label = srcLabel})
    end

    local px, py = player:getX(), player:getY()
    local NoFly = OpRebirth.NoFly
    -- If the player is decoding inside an RV/vehicle interior, anchor around a valid Knox spot instead
    if NoFly and NoFly.isOffMap(px, py, 0) then px, py = NoFly.safeSpot(px, py) end

    -- Prefer the NEWEST unrevealed crash site (walk backwards so we don't repeat old stale wrecks)
    local targetSite = nil
    local list = sites()
    for i = #list, 1, -1 do
        local s = list[i]
        if s and not s.decodedByBox
           and not (NoFly and NoFly.contains(s.x, s.y, 0))
           and OpRebirth.distance(px, py, s.x, s.y) >= 60 then
            targetSite = s
            break
        end
    end
    if not targetSite then
        local range = Catalog.BLACKBOX and Catalog.BLACKBOX.siteRange or {260, 560}
        local sx, sy = nil, nil
        for _ = 1, 16 do
            local ang = ZombRandFloat(0, math.pi * 2)
            local dist = ZombRandFloat(range[1], range[2])
            local cx, cy = math.floor(px + math.cos(ang) * dist), math.floor(py + math.sin(ang) * dist)
            if not (NoFly and NoFly.contains(cx, cy, 0)) then
                sx, sy = cx, cy
                break
            end
        end
        if not sx then
            local ang = ZombRandFloat(0, math.pi * 2)
            sx, sy = math.floor(px + math.cos(ang) * range[1]), math.floor(py + math.sin(ang) * range[1])
            if NoFly then sx, sy = NoFly.safeSpot(sx, sy) end
        end
        local crafts = {"utility", "civil", "light", "scout"}
        targetSite = Actions.later({id = 0, event = "patrol", aircraft = crafts[ZombRand(#crafts) + 1]}, sx, sy)
    end
    if targetSite then
        targetSite.decodedByBox = true
        local st = OpRebirth.Scheduler.state()
        st.boxSeq = (st.boxSeq or 0) + 1
        local label = (targetSite.crew and (tostring(targetSite.crew) .. " wreck"))
                   or (data.crew and (tostring(data.crew) .. " lead #" .. st.boxSeq))
                   or ("Wreck #" .. tostring(st.boxSeq))
        OpRebirth.sendTo(player, "mappin", {kind = "blackbox", x = targetSite.x, y = targetSite.y, label = label, dedup = 10})
        data.pinX, data.pinY = targetSite.x, targetSite.y
    end
    if OpRebirth.Sides and OpRebirth.setting("Consequences") ~= false and data.event then
        local side = OpRebirth.Sides.side({crew = data.crew, event = data.event})
        if side == "military" or side == "survivors" then
            OpRebirth.Sides.shift(player:getUsername(), side, Catalog.BLACKBOX and Catalog.BLACKBOX.standing or 12)
        end
    end
    return "UI_OpRebirth_BlackBoxDecoded", targetSite
end

return Actions
