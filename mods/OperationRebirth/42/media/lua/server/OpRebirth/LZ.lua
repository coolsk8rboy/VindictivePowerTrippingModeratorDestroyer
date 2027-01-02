-- Plytz's Knox Airspace: Class I / II / III player Landing Zones & two-way Air-Band Radio orders
-- (single-player game or server only).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Marking an LZ is intentionally simple: right-click any clear outdoor patch to establish a Class I
-- Field LZ (free; only desperate survivors, scouts and smugglers will risk landing there). With Metal
-- Sheets and a Welding Torch, upgrade it right on the pad to Class II (Steel Helipad: Black Hawks,
-- medevacs and utility haulers) and Class III (Tactical Helipad: heavy-lift, night/bad-weather ops,
-- priority military support and lower market fees). Higher classes are also more visible from the
-- air—a true double-edged sword.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("LZ")
local Catalog = require "OpRebirth/Catalog"

local LZ = {}
OpRebirth.LZ = LZ

local L = Catalog.LZ

function LZ.on() return OpRebirth.setting("PlayerLZ") ~= false end

function LZ.state()
    local data = OpRebirth.Scheduler.state()
    data.lzs = data.lzs or {}
    data.lzSeq = data.lzSeq or 0
    return data
end

function LZ.of(playerName)
    local name = tostring(playerName or "")
    for _, lz in ipairs(LZ.state().lzs) do
        if lz.owner == name then return lz end
    end
    return nil
end

function LZ.byId(id)
    for _, lz in ipairs(LZ.state().lzs) do
        if lz.id == id then return lz end
    end
    return nil
end

function LZ.near(x, y, within)
    local best, bestD = nil, within or L.nearReach
    for _, lz in ipairs(LZ.state().lzs) do
        local d = OpRebirth.distance(x, y, lz.x, lz.y)
        if d <= bestD then best, bestD = lz, d end
    end
    return best
end

--- Broadcast all active LZs to clients so SkyFX renders the pads on the ground.
function LZ.publish(player)
    local list = {}
    for _, lz in ipairs(LZ.state().lzs) do
        list[#list + 1] = {id = lz.id, owner = lz.owner, x = lz.x, y = lz.y, class = lz.class, lights = lz.lights == true}
    end
    if player then OpRebirth.sendTo(player, "lzs", {list = list})
    else OpRebirth.broadcast("lzs", {list = list}) end
end

--- Is the ground at (x, y) clear outdoor terrain suitable for marking a Class I Field LZ?
function LZ.isClear(x, y)
    local Actions = OpRebirth.Actions
    local cx, cy = math.floor(x), math.floor(y)
    local sq0 = Actions and Actions.square(cx, cy) or (type(getSquare) == "function" and getSquare(cx, cy, 0))
    if not sq0 then return true end   -- unloaded or headless test stand-in
    local outside, free = false, false
    pcall(function() outside = sq0:isOutside() == true end)
    pcall(function() free = sq0:isFree(false) == true end)
    if not (outside and free) then return false end
    local r = math.max(1, (L.clearRadius or 3) - 1)
    local blocked = 0
    for gx = cx - r, cx + r do
        for gy = cy - r, cy + r do
            local sq = Actions and Actions.square(gx, gy) or (type(getSquare) == "function" and getSquare(gx, gy, 0))
            if sq then
                local okOut = false
                pcall(function() okOut = sq:isOutside() == true end)
                if not okOut then blocked = blocked + 1 end
            end
        end
    end
    return blocked <= 2
end

--- Mark (or relocate) a player's Class I Field LZ at (x, y). Returns translation key, lz.
function LZ.mark(player, x, y)
    if not LZ.on() then return "UI_OpRebirth_LZ_Disabled", nil end
    if not player then return "UI_OpRebirth_TestFailed", nil end
    x = math.floor(tonumber(x) or player:getX()) + 0.5
    y = math.floor(tonumber(y) or player:getY()) + 0.5
    if not LZ.isClear(x, y) then return "UI_OpRebirth_LZ_NotClear", nil end

    local st = LZ.state()
    local name = player:getUsername()
    local existing = LZ.of(name)
    if existing then
        existing.x, existing.y = x, y
        LZ.publish()
        OpRebirth.sendTo(player, "mappin", {kind = "lz", x = x, y = y, label = "LZ Class " .. tostring(existing.class)})
        if OpRebirth.Market then OpRebirth.Market.publish(player) end
        OpRebirth.log("LZ #" .. existing.id .. " relocated by " .. name .. " to " .. math.floor(x) .. "," .. math.floor(y))
        return "UI_OpRebirth_LZ_Moved", existing
    end

    st.lzSeq = st.lzSeq + 1
    local lz = {
        id = st.lzSeq, owner = name, x = x, y = y, class = 1, lights = false,
        createdDay = OpRebirth.day(), lastOrderAt = -999,
    }
    st.lzs[#st.lzs + 1] = lz
    LZ.publish()
    OpRebirth.sendTo(player, "mappin", {kind = "lz", x = x, y = y, label = "LZ Class I"})
    if OpRebirth.Market then OpRebirth.Market.publish(player) end
    OpRebirth.log("Class I LZ #" .. lz.id .. " marked by " .. name .. " at " .. math.floor(x) .. "," .. math.floor(y))
    return "UI_OpRebirth_LZ_Marked", lz
end

--- Walk a player's inventory (and carried bags) collecting matching items.
local function findCarried(player, pred)
    local out = {}
    local function scan(container)
        if not (container and container.getItems) then return end
        local items = container:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if it then
                if pred(it) then out[#out + 1] = {item = it, container = container} end
                local sub = (it.getInventory and it:getInventory()) or nil
                if sub and sub ~= container then scan(sub) end
            end
        end
    end
    pcall(function() scan(player:getInventory()) end)
    return out
end

local function torchUses(item)
    local uses = 0
    pcall(function()
        if item.getCurrentUses then uses = tonumber(item:getCurrentUses()) or 0
        elseif item.getUsedDelta then uses = math.floor((tonumber(item:getUsedDelta()) or 0) * 10 + 0.5) end
    end)
    return uses
end

local function drainTorch(item, amount)
    pcall(function()
        if item.setCurrentUses then
            item:setCurrentUses(math.max(0, torchUses(item) - amount))
        elseif item.setUsedDelta then
            local cur = tonumber(item:getUsedDelta()) or 0
            item:setUsedDelta(math.max(0, cur - amount * 0.1))
        end
    end)
end

--- Upgrade the player's LZ to the next Helipad Class using Metal Sheets + Welding Torch.
function LZ.upgrade(player)
    if not LZ.on() then return "UI_OpRebirth_LZ_Disabled", nil end
    if not player then return "UI_OpRebirth_TestFailed", nil end
    local lz = LZ.of(player:getUsername())
    if not lz then return "UI_OpRebirth_LZ_None", nil end
    if OpRebirth.distance(player:getX(), player:getY(), lz.x, lz.y) > L.nearReach + 2 then
        return "UI_OpRebirth_LZ_TooFar", lz
    end
    local nextClass = (lz.class or 1) + 1
    local spec = L.classes[nextClass]
    if not spec then return "UI_OpRebirth_LZ_MaxClass", lz end

    -- Check Metal Sheets (Base.SheetMetal)
    local sheets = findCarried(player, function(it)
        local ft = it.getFullType and it:getFullType() or ""
        return ft == "Base.SheetMetal"
    end)
    if #sheets < spec.sheets then return "UI_OpRebirth_LZ_NeedSheets", lz end

    -- Check Welding Torch (Base.BlowTorch) with enough propane uses
    local torches = findCarried(player, function(it)
        local ft = it.getFullType and it:getFullType() or ""
        local tp = it.getType and it:getType() or ""
        return (ft == "Base.BlowTorch" or tp == "BlowTorch") and torchUses(it) >= spec.torchUses
    end)
    if #torches == 0 then return "UI_OpRebirth_LZ_NeedTorch", lz end

    -- Consume materials
    for i = 1, spec.sheets do
        pcall(function() sheets[i].container:Remove(sheets[i].item) end)
    end
    drainTorch(torches[1].item, spec.torchUses)

    lz.class = nextClass
    if nextClass >= 3 then lz.lights = true end
    LZ.publish()
    local roman = nextClass == 2 and "II" or "III"
    OpRebirth.sendTo(player, "mappin", {kind = "lz", x = lz.x, y = lz.y, label = "LZ Class " .. roman})
    if OpRebirth.Market then OpRebirth.Market.publish(player) end
    OpRebirth.log("LZ #" .. lz.id .. " upgraded to Class " .. nextClass .. " by " .. player:getUsername())
    return "UI_OpRebirth_LZ_Upgraded" .. tostring(nextClass), lz
end

--- Toggle perimeter landing lights on a Class III Tactical Helipad (reduces night visibility when off).
function LZ.toggleLights(player)
    local lz = player and LZ.of(player:getUsername())
    if not lz then return "UI_OpRebirth_LZ_None", nil end
    if (lz.class or 1) < 3 then return "UI_OpRebirth_LZ_NeedClass", lz end
    lz.lights = not lz.lights
    LZ.publish()
    if OpRebirth.Market then OpRebirth.Market.publish(player) end
    return lz.lights and "UI_OpRebirth_LZ_LightsOn" or "UI_OpRebirth_LZ_LightsOff", lz
end

--- Dismantle the player's LZ (refunding half the invested Metal Sheets for Class II / III pads).
function LZ.dismantle(player)
    if not player then return "UI_OpRebirth_TestFailed", false end
    local name = player:getUsername()
    local st = LZ.state()
    local removed = nil
    local keep = {}
    for _, lz in ipairs(st.lzs) do
        if lz.owner == name and not removed then removed = lz
        else keep[#keep + 1] = lz end
    end
    if not removed then return "UI_OpRebirth_LZ_None", false end
    st.lzs = keep
    local refund = 0
    if removed.class == 2 then refund = 2
    elseif removed.class >= 3 then refund = 5 end
    if refund > 0 then
        pcall(function()
            local inv = player:getInventory()
            for _ = 1, refund do inv:AddItem("Base.SheetMetal") end
        end)
    end
    LZ.publish()
    if OpRebirth.Market then OpRebirth.Market.publish(player) end
    OpRebirth.log("LZ #" .. removed.id .. " dismantled by " .. name .. " (refunded " .. refund .. " sheets)")
    return "UI_OpRebirth_LZ_Dismantled", true
end

--- Extra base signature contributed by a nearby LZ (double-edged sword: nicer pads attract more eyes!).
function LZ.signatureNear(x, y, night)
    if not LZ.on() then return 0 end
    local lz = LZ.near(x, y, 45)
    if not lz then return 0 end
    local cls = L.classes[lz.class or 1] or L.classes[1]
    local pts = cls.sigBonus or 0
    if night and lz.lights and (cls.sigLights or 0) > 0 then pts = pts + cls.sigLights end
    return pts
end

--- Consume `need` fuel units from ground near LZ first, then player's carried inventory. Returns count drained.
local function consumeFuel(player, lz, need)
    local Market = OpRebirth.Market
    if not Market then return 0 end
    local onPad = Market.fuelAt(lz.x, lz.y, L.nearReach)
    local carried = findCarried(player, function(it) return Market.isFuelCan(it) end)
    if onPad + #carried < need then return 0 end
    local taken = Market.fuelAt(lz.x, lz.y, L.nearReach, math.min(onPad, need))
    for i = 1, need - taken do
        if carried[i] and Market.drainFuelCan(carried[i].item) then taken = taken + 1 end
    end
    return taken
end

--- Place a radio order on the Air-Band frequency for `serviceId` from `side`.
-- Returns translation key, flight (or nil).
function LZ.order(player, serviceId, side, opts)
    opts = opts or {}
    if not LZ.on() then return "UI_OpRebirth_LZ_Disabled", nil end
    if not (player and OpRebirth.Market and OpRebirth.Flights) then return "UI_OpRebirth_TestFailed", nil end
    local name = player:getUsername()
    local lz = LZ.of(name)
    if not lz then return "UI_OpRebirth_LZ_None", nil end

    local srv = OpRebirth.Market.service(serviceId)
    if not srv then return "UI_OpRebirth_LZ_BadService", nil end
    side = side or srv.sides[1]
    local validSide = false
    for _, s in ipairs(srv.sides) do if s == side then validSide = true break end end
    if not validSide then side = srv.sides[1] end

    local now = OpRebirth.worldHours()
    if not opts.ignoreCooldown and now - (lz.lastOrderAt or -999) < L.orderCooldownHours then
        return "UI_OpRebirth_LZ_Cooldown", nil
    end

    local quote = OpRebirth.Market.quote(side, serviceId, {lzClass = lz.class, x = lz.x, y = lz.y, playerName = name})
    if not quote.available then return quote.denyKey or "UI_OpRebirth_LZ_NoCarrier", nil end

    -- Check fuel payment availability
    local onPad = OpRebirth.Market.fuelAt(lz.x, lz.y, L.nearReach)
    local carried = findCarried(player, function(it) return OpRebirth.Market.isFuelCan(it) end)
    if onPad + #carried < quote.fuelCost then
        return "UI_OpRebirth_LZ_NeedFuel", nil
    end

    -- Double-edged sword: radio traffic + pad use raises base visibility!
    if OpRebirth.Base then
        local base = OpRebirth.Base.near(lz.x, lz.y, 60) or OpRebirth.Base.of(name)
        if base then base.sig = OpRebirth.clamp((base.sig or 0) + 6, 0, Catalog.SIGNATURE.max) end
    end

    -- Support sorties (Water Bomber / A-10 Gun Run): verify target first so fuel is never wasted on a dry pass!
    if srv.event then
        local fixedSpot = nil
        if srv.event == "gunrun" and OpRebirth.Heat then
            local aim = Catalog.AIM.gunrun or {reach = 200, clear = 35, least = 5}
            local best = nil
            for _, bin in ipairs(OpRebirth.Heat.sample(player:getX(), player:getY(), aim.reach or 200)) do
                if bin.count >= (aim.least or 5) and (not best or bin.count > best.count)
                   and OpRebirth.Flights.clearOfPlayers(bin.x, bin.y, aim.clear or 35) then
                    best = bin
                end
            end
            if not best then return "UI_OpRebirth_LZ_NoTargets", nil end
            fixedSpot = {x = best.cx or best.x, y = best.cy or best.y}
        end
        local paid = consumeFuel(player, lz, quote.fuelCost)
        if paid < quote.fuelCost then return "UI_OpRebirth_LZ_NeedFuel", nil end
        local flight = OpRebirth.Flights.launch(srv.event, {player = player, fixed = fixedSpot, distance = 420, noFakeout = true})
        if not flight then return "UI_OpRebirth_TestFailed", nil end
        lz.lastOrderAt = now
        OpRebirth.Market.onTrade(side, srv.good, quote.fuelCost)
        if OpRebirth.Sides then OpRebirth.Sides.shift(name, side, 4) end
        OpRebirth.log("Air-Band order: " .. name .. " called " .. srv.event .. " from " .. side .. " (" .. quote.fuelCost .. " fuel)")
        return "UI_OpRebirth_LZ_Ordered", flight
    end

    -- Landing trade delivery (`lz_trade`): choose aircraft matching service & LZ class
    local pool = Catalog.TERRITORY.pools[side] or "civil"
    local flight = OpRebirth.Flights.launch("lz_trade", {
        player = player, fixed = {x = lz.x, y = lz.y}, aircraft = srv.aircraft,
        pool = pool, distance = 420, noFakeout = true, allowNoFly = true,
    })
    if not flight then return "UI_OpRebirth_TestFailed", nil end
    flight.lzOrder = {
        lzId = lz.id, owner = name, side = side, service = srv.id, good = srv.good,
        loot = srv.loot, crates = srv.crates or 1, fuelCost = quote.fuelCost,
        ripoffChance = quote.ripoffChance, done = false,
    }
    -- Lock LZ spot directly so the chopper touches down right on the player's pad
    flight.lzX, flight.lzY = lz.x, lz.y
    lz.lastOrderAt = now
    OpRebirth.Market.publish(player)
    OpRebirth.log("Air-Band LZ order: " .. name .. " ordered " .. srv.id .. " from " .. side
                  .. " (Class " .. lz.class .. ", cost " .. quote.fuelCost .. " fuel, ripoff " .. quote.ripoffChance .. "%)")
    return "UI_OpRebirth_LZ_Ordered", flight
end

--- True when an item counts as useful food/medical supplies for a faction aid donation.
function LZ.isSupplyItem(item)
    if not item then return false end
    if OpRebirth.Raids and OpRebirth.Raids.isCan and OpRebirth.Raids.isCan(item) then return true end
    local ft = ""
    pcall(function() ft = tostring(item:getFullType() or "") end)
    if ft == "" then return false end
    if ft:find("Open", 1, true) or ft:find("Empty", 1, true) or ft:find("Dirty", 1, true) then return false end
    return ft == "Base.Bandage" or ft == "Base.AlcoholBandage" or ft == "Base.FirstAidKit"
        or ft == "Base.Antibiotics" or ft == "Base.Disinfectant" or ft == "Base.Pills"
        or ft == "Base.PillsBeta" or ft == "Base.SutureNeedle" or ft == "Base.AlcoholWipes"
        or ft == "Base.WaterBottleFull" or ft == "Base.MRE"
end

--- Count (or remove up to `take`) supply items sitting on the ground around (x, y).
function LZ.suppliesAt(x, y, r, take)
    local count = 0
    local cx, cy = math.floor(x), math.floor(y)
    for gx = cx - r, cx + r do
        for gy = cy - r, cy + r do
            local sq = OpRebirth.Actions and OpRebirth.Actions.square(gx, gy) or (type(getSquare) == "function" and getSquare(gx, gy, 0))
            if sq then
                pcall(function()
                    local objects = sq:getWorldObjects()
                    for i = objects:size() - 1, 0, -1 do
                        if take and count >= take then return end
                        local obj = objects:get(i)
                        local item = obj and obj:getItem()
                        if item and LZ.isSupplyItem(item) then
                            if take then
                                local ok = pcall(function() sq:transmitRemoveItemFromSquare(obj) end)
                                if not ok then pcall(function() obj:removeFromWorld(); obj:removeFromSquare() end) end
                            end
                            count = count + 1
                        end
                    end
                end)
            end
            if take and count >= take then return count end
        end
    end
    return count
end

--- Donate fuel cans or food/medical supplies on your LZ to help a faction (Military or Survivors).
-- Works at any LZ Class and even when that faction is grounded on fuel! Restores faction fuel
-- reserves, boosts standing + sector hold, and can repair downed hulls on generous donations.
function LZ.aid(player, side, kind, opts)
    opts = opts or {}
    if not LZ.on() or OpRebirth.setting("LZRefuelAid") == false then return "UI_OpRebirth_LZ_Disabled", nil end
    if not (player and OpRebirth.Market and OpRebirth.Flights) then return "UI_OpRebirth_TestFailed", nil end
    local name = player:getUsername()
    local lz = LZ.of(name)
    if not lz then return "UI_OpRebirth_LZ_None", nil end
    if side ~= "military" and side ~= "survivors" then side = "survivors" end
    kind = (kind == "supplies") and "supplies" or "fuel"

    local now = OpRebirth.worldHours()
    if not opts.ignoreCooldown and now - (lz.lastAidAt or -999) < 3 then
        return "UI_OpRebirth_LZ_Cooldown", nil
    end

    if kind == "fuel" then
        local onPad = OpRebirth.Market.fuelAt(lz.x, lz.y, L.nearReach)
        local carried = findCarried(player, function(it) return OpRebirth.Market.isFuelCan(it) end)
        if onPad + #carried < 1 then return "UI_OpRebirth_LZ_AidNeedFuel", nil end
    else
        local onPad = LZ.suppliesAt(lz.x, lz.y, L.nearReach)
        local carried = findCarried(player, LZ.isSupplyItem)
        if onPad + #carried < 3 then return "UI_OpRebirth_LZ_AidNeedSupplies", nil end
    end

    local pool = Catalog.TERRITORY.pools[side] or "civil"
    local craft = (side == "military") and "utility" or "light"
    local flight = OpRebirth.Flights.launch("lz_trade", {
        player = player, fixed = {x = lz.x, y = lz.y}, aircraft = craft,
        pool = pool, distance = 400, noFakeout = true, allowNoFly = true,
    })
    if not flight then return "UI_OpRebirth_TestFailed", nil end
    flight.lzAid = {lzId = lz.id, owner = name, side = side, kind = kind, done = false}
    flight.lzX, flight.lzY = lz.x, lz.y
    lz.lastAidAt = now
    OpRebirth.log("Faction aid pickup (" .. side .. ", " .. kind .. ") inbound to LZ #" .. lz.id)
    return "UI_OpRebirth_LZ_AidInbound", flight
end

--- Low-fuel `lost` or `stragglers` choppers spot fuel cans sitting on a nearby player LZ and divert
-- to land and refuel there instead of running dry and crashing!
LZ.DIVERT_RANGE = 220
function LZ.tryEmergencyDivert(flight, event)
    if not (LZ.on() and OpRebirth.setting("LZRefuelAid") ~= false and flight and event) then return false end
    if event.id ~= "lost" and event.id ~= "stragglers" then return false end
    if not OpRebirth.Market then return false end
    local night = OpRebirth.Flights and OpRebirth.Flights.night()
    for _, lz in ipairs(LZ.state().lzs) do
        if OpRebirth.distance(flight.x, flight.y, lz.x, lz.y) <= LZ.DIVERT_RANGE
           and (not night or lz.lights)
           and OpRebirth.Market.fuelAt(lz.x, lz.y, L.nearReach) >= 1 then
            local side = (OpRebirth.Sides and OpRebirth.Sides.side(flight)) or "survivors"
            flight.lzDiverted = {lzId = lz.id, owner = lz.owner, side = side, done = false}
            flight.saved = true
            flight.crashAfter = nil
            flight.pattern = "land"
            flight.fixedX, flight.fixedY, flight.tx, flight.ty = lz.x, lz.y, lz.x, lz.y
            flight.lzX, flight.lzY = lz.x, lz.y
            flight.workLeft = 32
            flight.allowNoFly = true
            OpRebirth.broadcast("call", {id = flight.id, e = "lz_divert", n = 1, x = flight.x, y = flight.y, c = flight.crew})
            OpRebirth.log("low-fuel flight " .. flight.id .. " (" .. event.id .. ") diverted to refuel at LZ #" .. lz.id)
            return true
        end
    end
    return false
end

--- Drop ordered loot bag(s) on the LZ pad.
local function deliverLoot(x, y, lootName, crates)
    local Actions = OpRebirth.Actions
    if not Actions then return end
    for _ = 1, (crates or 1) do
        Actions.leaveBag(lootName, x, y, 2)
    end
end

--- Called when an `lzOrder`, `lzAid`, `lzDiverted` or `refuel` flight touches down on the ground.
function LZ.touchdown(flight)
    if not flight then return nil end
    -- Emergency low-fuel divert landing: top off from 1-2 fuel cans on the pad and leave thanks!
    if flight.lzDiverted and not flight.lzDiverted.done then
        local d = flight.lzDiverted
        d.done = true
        local lz = LZ.byId(d.lzId)
        local tx, ty = lz and lz.x or flight.x, lz and lz.y or flight.y
        local taken = OpRebirth.Market and OpRebirth.Market.fuelAt(tx, ty, L.nearReach, 2) or 0
        if taken > 0 then
            if OpRebirth.Market then OpRebirth.Market.onAid(d.side, "fuel", taken, d.owner, tx, ty) end
            if OpRebirth.Sides then OpRebirth.Sides.shift(d.owner, d.side, 6) end
            deliverLoot(tx, ty, "lostThanks", 1)
            OpRebirth.broadcast("call", {id = flight.id, e = "lz_divert_thanks", n = 1, x = tx, y = ty, c = flight.crew})
            return "divert_refueled"
        end
        OpRebirth.broadcast("call", {id = flight.id, e = "lz_nofuel", n = 1, x = tx, y = ty, c = flight.crew})
        flight.workLeft = 0
        return "unpaid"
    end

    -- Player-called faction fuel / supply aid pickup!
    if flight.lzAid and not flight.lzAid.done then
        local aid = flight.lzAid
        aid.done = true
        local lz = LZ.byId(aid.lzId)
        local tx, ty = lz and lz.x or flight.x, lz and lz.y or flight.y
        local player = OpRebirth.findPlayer(aid.owner)
        local taken = 0
        if aid.kind == "fuel" then
            if OpRebirth.Market then
                taken = OpRebirth.Market.fuelAt(tx, ty, L.nearReach, 4)
                if taken < 4 and player and OpRebirth.distance(player:getX(), player:getY(), tx, ty) <= L.nearReach then
                    local carried = findCarried(player, function(it) return OpRebirth.Market.isFuelCan(it) end)
                    for _, entry in ipairs(carried) do
                        if taken >= 4 then break end
                        if OpRebirth.Market.drainFuelCan(entry.item) then taken = taken + 1 end
                    end
                end
            end
        else
            taken = LZ.suppliesAt(tx, ty, L.nearReach, 6)
            if taken < 6 and player and OpRebirth.distance(player:getX(), player:getY(), tx, ty) <= L.nearReach then
                local carried = findCarried(player, LZ.isSupplyItem)
                for _, entry in ipairs(carried) do
                    if taken >= 6 then break end
                    pcall(function() entry.container:Remove(entry.item) end)
                    taken = taken + 1
                end
            end
        end
        if taken <= 0 then
            OpRebirth.broadcast("call", {id = flight.id, e = "lz_nofuel", n = 1, x = tx, y = ty, c = flight.crew})
            flight.workLeft = 0
            return "unpaid"
        end
        local _, repaired = OpRebirth.Market.onAid(aid.side, aid.kind, taken, aid.owner, tx, ty)
        if (aid.kind == "fuel" and taken >= 3) or (aid.kind == "supplies" and taken >= 5) then
            deliverLoot(tx, ty, "lostThanks", 1)
        end
        local callKey = repaired and "lz_aid_repair" or ("lz_aid_" .. aid.kind)
        OpRebirth.broadcast("call", {id = flight.id, e = callKey, n = 1, x = tx, y = ty, c = flight.crew})
        return "aided"
    end

    -- Gas-station refuel raid touchdown
    if flight.refuelSide and not flight.refuelDone then
        flight.refuelDone = true
        if OpRebirth.Market then
            local gained, realPump = OpRebirth.Market.siphonPump(flight.x, flight.y, flight.refuelSide)
            OpRebirth.broadcast("call", {id = flight.id, e = "refuel", n = 1, x = flight.x, y = flight.y, c = flight.crew})
            OpRebirth.log("refuel raid (" .. flight.refuelSide .. ") siphoned +" .. gained .. " fuel"
                          .. (realPump and " from real pump" or ""))
            OpRebirth.Market.publish()
        end
        return "refueled"
    end

    local order = flight.lzOrder
    if not order or order.done then return nil end
    order.done = true
    local lz = LZ.byId(order.lzId)
    local tx, ty = lz and lz.x or flight.x, lz and lz.y or flight.y
    local player = OpRebirth.findPlayer(order.owner)

    -- Collect fuel cans left on the pad (or carried by owner standing right next to the pad)
    local paid = 0
    if OpRebirth.Market then
        paid = OpRebirth.Market.fuelAt(tx, ty, L.nearReach, order.fuelCost)
        if paid < order.fuelCost and player and OpRebirth.distance(player:getX(), player:getY(), tx, ty) <= L.nearReach then
            local carried = findCarried(player, function(it) return OpRebirth.Market.isFuelCan(it) end)
            for _, entry in ipairs(carried) do
                if paid >= order.fuelCost then break end
                if OpRebirth.Market.drainFuelCan(entry.item) then paid = paid + 1 end
            end
        end
    end

    if paid < order.fuelCost then
        -- Player removed the fuel before touchdown: pilot leaves angry!
        if OpRebirth.Sides then OpRebirth.Sides.shift(order.owner, order.side, -12) end
        if OpRebirth.Market then OpRebirth.Market.onPlayerBetray(order.side) end
        OpRebirth.broadcast("call", {id = flight.id, e = "lz_nofuel", n = 1, x = flight.x, y = flight.y, c = flight.crew})
        flight.workLeft = 0
        return "unpaid"
    end

    if OpRebirth.Market then OpRebirth.Market.onTrade(order.side, order.good, order.fuelCost) end

    -- Game-Theory Rip-Off check (monopoly / low-trust / desperate fuel crunch moral hazard!)
    if (order.ripoffChance or 0) > 0 and ZombRandFloat(0, 100) < order.ripoffChance then
        deliverLoot(tx, ty, "ripoff", 1)
        local f = OpRebirth.Market and OpRebirth.Market.state().factions[order.side]
        if f then f.cheatedPlayer = (f.cheatedPlayer or 0) + 1 end
        OpRebirth.broadcast("call", {id = flight.id, e = "lz_ripoff", n = 1, x = flight.x, y = flight.y, c = flight.crew})
        if OpRebirth.Story then OpRebirth.Story.log("ripoff", {c = flight.crew or order.side, x = tx, y = ty, w = order.side}) end
        flight.workLeft = 2   -- peel off fast before the player opens fire!
        return "ripoff"
    end

    -- Honest delivery!
    deliverLoot(tx, ty, order.loot, order.crates)
    if OpRebirth.Sides then OpRebirth.Sides.shift(order.owner, order.side, 6) end
    OpRebirth.broadcast("call", {id = flight.id, e = "lz_delivered", n = 1, x = flight.x, y = flight.y, c = flight.crew})
    if OpRebirth.Story then OpRebirth.Story.log("trade", {c = flight.crew or order.side, x = tx, y = ty, w = order.side}) end
    return "delivered"
end

--- Called when a trade or refuel chopper crashes / gets ambushed.
function LZ.crashed(flight, x, y)
    if not flight then return end
    if flight.refuelSide and OpRebirth.Actions then
        OpRebirth.Actions.leaveBag("fuelCargo", x, y, 4)
        if OpRebirth.Market then OpRebirth.Market.onLoss(flight, flight.refuelSide) end
        return
    end
    local order = flight.lzOrder
    if not order then return end
    if not order.done then
        order.done = true
        deliverLoot(x, y, order.loot, order.crates)
    end
    if flight.shotDown then
        if OpRebirth.Sides then OpRebirth.Sides.shift(order.owner, order.side, -35) end
        if OpRebirth.Market then
            OpRebirth.Market.onPlayerBetray(order.side)
            OpRebirth.Market.onLoss(flight, order.side)
        end
        if OpRebirth.Story then OpRebirth.Story.log("ambush", {c = flight.crew or order.side, x = x, y = y, w = order.side}) end
    end
end

return LZ
