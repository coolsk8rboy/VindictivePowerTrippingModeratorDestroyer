-- Plytz's Knox Airspace: sky economy, real fuel reserves and game-theory faction rivalry
-- (single-player game or server only).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Fuel is the real post-apocalypse commodity. Each air faction (military, survivors, raiders) flies
-- sorties out of finite fuel reserves and active airframes, siphoning real gas station pumps when
-- reserves dip (never touching parked cars). Backend supply/demand curves shift with crashes, fuel
-- scarcity, weather, LZ class and trade saturation, while market structure (Competitive, Oligopoly,
-- Monopoly) sets markups and moral-hazard rip-off risk. Every half-day, competing carriers play a
-- Repeated Prisoner's Dilemma: cooperating in a high-price cartel, or defecting via Bertrand price
-- undercuts and pump poaching—driving tensions that erupt into multi-ship Air Wars.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Market")
local Catalog = require "OpRebirth/Catalog"

local Market = {}
OpRebirth.Market = Market

local M = Catalog.MARKET
local PAIRS = {
    {"military", "raiders"},
    {"military", "survivors"},
    {"survivors", "raiders"},
}

function Market.on() return OpRebirth.setting("SkyMarket") ~= false end
function Market.fuelOn() return OpRebirth.setting("FuelEconomy") ~= false end

function Market.pairKey(a, b)
    if a < b then return a .. ":" .. b end
    return b .. ":" .. a
end

function Market.state()
    local data = OpRebirth.Scheduler.state()
    if not data.market then
        local factions = {}
        for _, side in ipairs(Catalog.SIDES) do
            factions[side] = {
                fuel = M.startFuel[side] or 50,
                fleet = M.startFleet[side] or 4,
                strategy = M.strategy[side] or "generous",
                undercutUntil = 0,
                cheatedPlayer = 0,
                playerBetrayed = 0,
                saturation = {},
            }
        end
        local relations = {}
        for _, pair in ipairs(PAIRS) do
            local key = Market.pairKey(pair[1], pair[2])
            -- Raiders start tense with everyone; Military & Survivors begin in uneasy truce
            local base = (pair[1] == "raiders" or pair[2] == "raiders") and 25 or 8
            relations[key] = {tension = base, betrayals = 0, lastMove = "cooperate", lastActor = nil}
        end
        data.market = {
            factions = factions,
            relations = relations,
            lastStepHour = -999,
            lastDay = -1,
            lastRefuelHour = -999,
            lastWarHour = -999,
            lastHeadline = nil,
            shockNote = nil,
        }
    end
    return data.market
end

---------------------------------------------------------------- real Build 42 fuel containers & pumps
--- Liters of Petrol inside an item (Build 42 FluidContainer, with offline/mock fallback).
function Market.fuelLiters(item)
    if not item then return 0 end
    local liters = 0
    local checkedFluid = false
    pcall(function()
        if item.getFluidContainer then
            local fc = item:getFluidContainer()
            if fc then
                checkedFluid = true
                local hasPetrol = false
                if Fluid and Fluid.Petrol and fc.contains then
                    hasPetrol = fc:contains(Fluid.Petrol) == true
                elseif fc.getPrimaryFluid then
                    local pf = fc:getPrimaryFluid()
                    local name = pf and pf.getFluidTypeString and pf:getFluidTypeString()
                    hasPetrol = (name == "Petrol")
                end
                if hasPetrol and fc.getAmount then
                    liters = tonumber(fc:getAmount()) or 0
                end
            end
        end
    end)
    if checkedFluid then return liters end
    -- Fallback for older drainable cans or offline test stand-ins
    local ft = nil
    pcall(function() ft = item:getFullType() end)
    if ft == "Base.PetrolCan" or ft == "Base.JerryCan" then
        if type(item.fuelLiters) == "number" then return item.fuelLiters end
        local ok, delta = pcall(function() return item.getCurrentUsesFloat and item:getCurrentUsesFloat() or (item.getUsedDelta and item:getUsedDelta()) end)
        if ok and tonumber(delta) then return tonumber(delta) * 5.0 end
        return 5.0
    end
    return 0
end

--- True when `item` holds enough Petrol to count as 1 tradeable fuel unit.
function Market.isFuelCan(item)
    return Market.fuelLiters(item) >= (M.minFuelLiters or 1.5)
end

--- Drain petrol out of a container (leaving the empty gas can behind for the player!).
function Market.drainFuelCan(item)
    if not item then return false end
    local drained = false
    pcall(function()
        if item.getFluidContainer then
            local fc = item:getFluidContainer()
            if fc and fc.removeFluid then
                fc:removeFluid()
                drained = true
            end
        end
    end)
    if drained then return true end
    if type(item.fuelLiters) == "number" then
        item.fuelLiters = 0
        return true
    end
    pcall(function()
        if item.setCurrentUses then item:setCurrentUses(0); drained = true
        elseif item.setUsedDelta then item:setUsedDelta(0); drained = true end
    end)
    return drained
end

--- Count (or drain, when `take` is given) tradeable fuel cans on the ground or in bags within `r` tiles of (x, y).
function Market.fuelAt(x, y, r, take)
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
                        if item then
                            if Market.isFuelCan(item) then
                                if not take or Market.drainFuelCan(item) then count = count + 1 end
                            else
                                local inv = (item.getInventory and item:getInventory()) or (item.getItemContainer and item:getItemContainer())
                                if inv and inv.getItems then
                                    local inner = inv:getItems()
                                    for j = inner:size() - 1, 0, -1 do
                                        if take and count >= take then break end
                                        local sub = inner:get(j)
                                        if Market.isFuelCan(sub) then
                                            if not take or Market.drainFuelCan(sub) then count = count + 1 end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end)
            end
            if take and count >= take then return count end
        end
    end
    return count
end

--- Find a loaded real gas station pump with piped fuel near (x, y). Strictly never touches parked vehicles.
function Market.findPumpNear(x, y, radius)
    local rad = math.min(radius or M.pumpScan, 65)
    local cx, cy = math.floor(x), math.floor(y)
    local bestObj, bestX, bestY, bestAmt = nil, nil, nil, 20
    local getSq = (OpRebirth.Actions and OpRebirth.Actions.square) or function(gx, gy)
        if type(getSquare) == "function" then return getSquare(gx, gy, 0) end
        local cell = type(getCell) == "function" and getCell()
        return cell and cell.getGridSquare and cell:getGridSquare(gx, gy, 0) or nil
    end
    for gx = cx - rad, cx + rad, 2 do
        for gy = cy - rad, cy + rad, 2 do
            local sq = getSq(gx, gy)
            if sq and sq.getObjects then
                pcall(function()
                    local objs = sq:getObjects()
                    for i = 0, objs:size() - 1 do
                        local obj = objs:get(i)
                        if obj and obj.getPipedFuelAmount then
                            local amt = tonumber(obj:getPipedFuelAmount()) or 0
                            if amt > bestAmt then
                                bestObj, bestX, bestY, bestAmt = obj, gx + 0.5, gy + 0.5, amt
                            end
                        end
                    end
                end)
            end
        end
    end
    if not bestObj then return nil end
    return bestObj, bestX, bestY, bestAmt
end

--- Siphon real piped fuel from a pump when a refuel chopper touches down nearby.
function Market.siphonPump(x, y, side)
    local pump, px, py, amt = Market.findPumpNear(x, y, 22)
    local gained = M.pumpGain
    if pump and amt then
        local take = math.min(amt, M.pumpDrain)
        pcall(function() pump:setPipedFuelAmount(math.max(0, amt - take)) end)
        gained = math.max(6, math.floor(M.pumpGain * (take / M.pumpDrain)))
    end
    local f = Market.state().factions[side]
    if f then f.fuel = OpRebirth.clamp((f.fuel or 0) + gained, 0, 100) end
    return gained, pump ~= nil
end

---------------------------------------------------------------- microeconomics: supply, demand & market structure
--- Variable cost per sortie for `side` (Cost of Production: rises with fuel scarcity & fleet attrition).
function Market.marginalCost(side)
    local f = Market.state().factions[side]
    if not f then return 99 end
    local startFleet = M.startFleet[side] or 4
    local attrition = math.max(0, startFleet - (f.fleet or 0)) * 0.16
    local fuelStress = math.max(0, (55 - (f.fuel or 0)) * 0.015)
    return 1.0 + attrition + fuelStress
end

--- Shutdown rule (P < AVC): true when a carrier suspends operations rather than flying at a fuel loss.
function Market.isShutdown(side)
    local f = Market.state().factions[side]
    if not f or (f.fleet or 0) <= 0 then return true end
    if Market.fuelOn() and (f.fuel or 0) < (M.shutdownFuel or 12) then return true end
    return false
end

--- Factions currently able to fly & compete in the sector around (x, y).
function Market.activeCarriers(x, y)
    local st = Market.state()
    local phase = OpRebirth.Scheduler.phaseOn(OpRebirth.day())
    local list = {}
    for _, side in ipairs(Catalog.SIDES) do
        local f = st.factions[side]
        local ok = f and not Market.isShutdown(side)
        -- In late aftermath, military can only operate if it still holds a nearby sector or has >= 2 airframes
        if ok and side == "military" and phase == "aftermath" and (f.fleet or 0) <= 1 then
            local owner = (x and OpRebirth.Territory and OpRebirth.Territory.on()) and OpRebirth.Territory.ownerAt(x, y) or nil
            if owner ~= "military" then ok = false end
        end
        if ok then list[#list + 1] = side end
    end
    return list
end

--- Live market equilibrium (P*, Q*) and deadweight loss estimate for `good` around (x, y).
function Market.equilibrium(good, x, y)
    local struct, carriers = Market.structure(x, y)
    local ed = (M.elasticity and M.elasticity[good]) or 1.0
    local qs = 0
    local mcSum = 0
    for _, side in ipairs(carriers) do
        local f = Market.state().factions[side]
        local ca = (M.comparative and M.comparative[side] and M.comparative[side][good]) or 1.0
        qs = qs + ((f and f.fleet) or 0) / math.max(0.5, ca)
        mcSum = mcSum + Market.marginalCost(side) * ca
    end
    local avgMC = #carriers > 0 and (mcSum / #carriers) or 2.2
    -- Lerner-style markup: under monopoly, lower elasticity |Ed| drives sharper price markup & deadweight loss
    local lerner = 0
    if struct == "monopoly" then lerner = OpRebirth.clamp(0.32 / math.max(0.35, ed), 0.25, 0.95)
    elseif struct == "oligopoly" then lerner = OpRebirth.clamp(0.14 / math.max(0.35, ed), 0.12, 0.45)
    elseif struct == "pricewar" then lerner = -0.22 end
    local eqPrice = math.max(0.6, avgMC * (1 + lerner))
    local qd = math.max(0, 10 / math.exp(ed * math.log(math.max(0.5, eqPrice))))
    local eqQty = math.min(qs, qd)
    local dwl = (lerner > 0) and math.floor(lerner * (qs - eqQty + 1) * 10 + 0.5) / 10 or 0
    return {
        good = good, structure = struct, carriers = #carriers,
        elasticity = ed, marginalCost = math.floor(avgMC * 100 + 0.5) / 100,
        price = math.floor(eqPrice * 100 + 0.5) / 100,
        quantity = math.floor(eqQty * 10 + 0.5) / 10,
        deadweightLoss = dwl,
    }
end

--- True when any active carrier is currently waging a Bertrand price war.
function Market.inPriceWar()
    local now = OpRebirth.worldHours()
    for _, f in pairs(Market.state().factions) do
        if (f.undercutUntil or 0) > now then return true end
    end
    return false
end

--- Current market structure around (x, y): "competitive", "oligopoly", "monopoly", "pricewar" or "collapsed".
function Market.structure(x, y)
    local carriers = Market.activeCarriers(x, y)
    local n = #carriers
    if n == 0 then return "collapsed", carriers end
    if n == 1 then return "monopoly", carriers end
    if Market.inPriceWar() then return "pricewar", carriers end
    if n == 2 then return "oligopoly", carriers end
    return "competitive", carriers
end

--- Global fuel scarcity index (0.75 = abundant, 1.0 = normal, up to 2.4 = severe shortage).
function Market.fuelIndex()
    if not Market.fuelOn() then return 1.0 end
    local st = Market.state()
    local sum, n = 0, 0
    for _, side in ipairs(Catalog.SIDES) do
        local f = st.factions[side]
        if f and (f.fleet or 0) > 0 then
            sum = sum + (f.fuel or 0)
            n = n + 1
        end
    end
    if n == 0 then return 2.4 end
    local avgFuel = sum / n   -- 0..100
    -- Inverse scarcity curve: at 65% avg fuel -> 1.0; at 15% avg fuel -> ~2.1
    local raw = 1.0 + (65 - avgFuel) * 0.022
    return OpRebirth.clamp(raw, 0.75, 2.4)
end

--- Current posture between two factions: "truce", "pricewar" or "war".
function Market.posture(sideA, sideB)
    local rel = Market.state().relations[Market.pairKey(sideA, sideB)]
    local t = rel and rel.tension or 0
    if t >= M.thresholds.war then return "war", t end
    if t >= M.thresholds.pricewar then return "pricewar", t end
    return "truce", t
end

--- Find a service definition in Catalog.LZ.services by id.
function Market.service(serviceId)
    for _, s in ipairs(Catalog.LZ.services) do
        if s.id == serviceId then return s end
    end
    return nil
end

--- Microeconomics quote for ordering `serviceId` from `side`.
-- Returns {available, denyKey, fuelCost, markup, structure, ripoffChance, reason, fuelIndex}.
function Market.quote(side, serviceId, opts)
    opts = opts or {}
    local srv = Market.service(serviceId)
    if not srv then return {available = false, denyKey = "UI_OpRebirth_LZ_BadService"} end
    local st = Market.state()
    local f = st.factions[side]
    if not f then return {available = false, denyKey = "UI_OpRebirth_LZ_NoCarrier"} end

    local lzClass = math.floor(opts.lzClass or 1)
    if lzClass < srv.minClass then
        return {available = false, denyKey = "UI_OpRebirth_LZ_NeedClass", needClass = srv.minClass}
    end
    if Market.isShutdown(side) then
        return {available = false, denyKey = (f.fleet or 0) <= 0 and "UI_OpRebirth_LZ_NoFleet" or "UI_OpRebirth_LZ_NoFuel", shutdown = true}
    end

    -- Standing check
    local standing = 0
    if opts.playerName and OpRebirth.Sides then
        standing = OpRebirth.Sides.get(opts.playerName, side)
    end
    if side ~= "raiders" and standing < (srv.minStanding or -25) then
        return {available = false, denyKey = "UI_OpRebirth_LZ_LowStanding"}
    end

    local struct, carriers = Market.structure(opts.x, opts.y)
    local now = OpRebirth.worldHours()
    local undercutting = (f.undercutUntil or 0) > now
    -- Price elasticity |Ed| + Lerner monopoly markup: inelastic meds/ammo surge harder under monopoly than elastic food!
    local elasticity = (M.elasticity and M.elasticity[srv.good]) or 1.0
    local structMult = undercutting and M.markup.pricewar or (M.markup[struct] or 1.0)
    if not undercutting and struct == "monopoly" then
        structMult = 1.0 + OpRebirth.clamp(0.45 / math.max(0.35, elasticity), 0.35, 1.15)
    elseif not undercutting and struct == "oligopoly" then
        structMult = 1.0 + OpRebirth.clamp(0.20 / math.max(0.35, elasticity), 0.15, 0.55)
    end

    -- Comparative advantage: each faction has lower opportunity cost on its specialty goods!
    local compAdv = (M.comparative and M.comparative[side] and M.comparative[side][srv.good]) or 1.0

    -- Cost of production: marginal cost rises with airframe attrition & fuel stress
    local mc = Market.marginalCost(side)
    local startFleet = M.startFleet[side] or 4
    local lost = math.max(0, startFleet - (f.fleet or 0))

    -- LZ Class surcharge / discount
    local cls = Catalog.LZ.classes[lzClass] or Catalog.LZ.classes[1]
    local padMult = cls.surcharge or 1.0

    -- Hazard premium (night / storm on non-Class-III pads)
    local hazard = 1.0
    if not cls.nightOk and OpRebirth.Flights and OpRebirth.Flights.night() then hazard = hazard + 0.2 end
    if not cls.weatherOk then
        local rain = 0
        pcall(function() rain = getClimateManager():getRainIntensity() or 0 end)
        if rain > 0.45 then hazard = hazard + 0.2 end
    end

    -- Fuel scarcity effect:
    -- For physical GOODS trades, higher fuel scarcity makes the player's fuel MORE valuable (slightly lowers fuel cans needed),
    -- while for pure AIR SUPPORT sorties (gunrun / water drop), fuel scarcity raises the fuel charge!
    local fuelIdx = Market.fuelIndex()
    local scarcityMult = (srv.good == "support") and math.min(1.6, 0.7 + fuelIdx * 0.35) or math.max(0.75, 1.3 - fuelIdx * 0.25)

    -- Diminishing marginal utility / repeat-order saturation
    local sat = (f.saturation and f.saturation[srv.good]) or 0
    local satMult = 1.0 + math.min(0.45, sat * 0.12)

    -- Standing adjustment (-20% friendly .. +25% disliked)
    local standMult = OpRebirth.clamp(1.0 - standing * 0.004, 0.78, 1.25)

    local totalMult = structMult * compAdv * mc * padMult * hazard * scarcityMult * satMult * standMult
    local fuelCost = math.max(1, math.min(6, math.floor(srv.baseFuel * totalMult + 0.5)))

    -- Negative externality (social cost: rotor noise, horde draw & base visibility heat paid by player, not carrier)
    local extLevel = (M.externality and M.externality[srv.aircraft]) or 2
    if side == "raiders" then extLevel = math.min(5, extLevel + 1) end

    -- Game-Theory Moral Hazard: probability that this carrier cheats/rips off the player on delivery!
    local ripoff = M.ripoffBase[side] or 0
    if struct == "monopoly" then ripoff = ripoff + 18 end       -- no rival to switch to!
    if struct == "competitive" then ripoff = ripoff - 10 end    -- shadow of the future keeps firms honest
    if Market.fuelOn() and (f.fuel or 50) < 25 then ripoff = ripoff + 12 end   -- desperate fuel crunch
    if (f.playerBetrayed or 0) > 0 then ripoff = ripoff + 20 end               -- tit-for-tat against player ambush
    if standing >= Catalog.STANDING.friendly then ripoff = ripoff - 15 end
    if undercutting then ripoff = ripoff - 5 end                -- trying to win your loyalty in a price war
    ripoff = OpRebirth.clamp(math.floor(ripoff + 0.5), 0, 65)
    -- Honest delivery guarantee for friendly military/survivors in competitive market with clean record
    if side ~= "raiders" and struct == "competitive" and standing >= 15 and (f.playerBetrayed or 0) == 0 then
        ripoff = 0
    end

    local reason = "fair"
    if undercutting then reason = "pricewar"
    elseif struct == "monopoly" then reason = "monopoly"
    elseif lost >= 2 then reason = "losses"
    elseif hazard > 1.05 then reason = "hazard"
    elseif fuelIdx >= 1.45 then reason = "scarcity"
    elseif lzClass == 1 then reason = "rough_lz"
    elseif lzClass == 3 then reason = "tactical_lz" end

    return {
        available = true,
        side = side,
        service = serviceId,
        fuelCost = fuelCost,
        markup = math.floor(totalMult * 100 + 0.5) / 100,
        structure = struct,
        carriers = #carriers,
        ripoffChance = ripoff,
        fuelIndex = math.floor(fuelIdx * 100 + 0.5) / 100,
        elasticity = elasticity,
        comparative = compAdv,
        marginalCost = math.floor(mc * 100 + 0.5) / 100,
        externality = extLevel,
        reason = reason,
    }
end

---------------------------------------------------------------- supply & demand shocks from live events
--- Record a sortie burning fuel.
function Market.onFlight(flight)
    if not (Market.on() and Market.fuelOn() and flight) or flight.test or flight.leader then return end
    local side = OpRebirth.Sides and OpRebirth.Sides.side(flight)
    local f = side and Market.state().factions[side]
    if not f then return end
    f.fuel = math.max(0, (f.fuel or 0) - M.burnPerFlight)
end

--- Record a crashed or shot-down aircraft: shifts that side's supply curve left!
function Market.onLoss(flight, side)
    if not Market.on() then return end
    side = side or (flight and OpRebirth.Sides and OpRebirth.Sides.side(flight))
    if not side then return end
    local st = Market.state()
    local f = st.factions[side]
    if not f then return end
    f.fleet = math.max(0, (f.fleet or 1) - 1)
    st.shockNote = side .. "_loss"
    OpRebirth.log("market supply shock: " .. side .. " lost an airframe (fleet=" .. f.fleet .. ")")
    Market.publish()
end

--- Record a completed honest trade on an LZ: carrier gains fuel, saturation rises.
function Market.onTrade(side, good, fuelPaid)
    local st = Market.state()
    local f = st.factions[side]
    if not f then return end
    f.fuel = OpRebirth.clamp((f.fuel or 0) + (fuelPaid or 1) * 6, 0, 100)
    f.saturation = f.saturation or {}
    f.saturation[good or "food"] = (f.saturation[good or "food"] or 0) + 1
    Market.publish()
end

--- Record player fuel or supply aid delivered to a faction on a Landing Zone.
-- Restores fuel reserves (bringing grounded factions back into the sky!), eases saturation,
-- repairs a downed airframe on generous donations, and boosts standing + sector hold.
function Market.onAid(side, kind, amount, playerName, x, y)
    local st = Market.state()
    local f = st.factions[side]
    if not f then return 0, false end
    amount = math.max(1, math.floor(tonumber(amount) or 1))
    local phase = OpRebirth.Scheduler and OpRebirth.Scheduler.phaseOn(OpRebirth.day())
    local startFleet = M.startFleet[side] or 4
    local fuelAdded = 0
    local repaired = false

    if kind == "fuel" then
        fuelAdded = amount * 15
        f.fuel = OpRebirth.clamp((f.fuel or 0) + fuelAdded, 0, 100)
        -- Generous fuel donation (>= 3 cans) helps a battered side get a downed hull back in the air
        -- (Rule 11: army never recovers strength in the aftermath)
        if amount >= 3 and (f.fleet or 0) < startFleet and (side ~= "military" or phase ~= "aftermath") then
            f.fleet = (f.fleet or 0) + 1
            repaired = true
        end
    else
        fuelAdded = 8
        f.fuel = OpRebirth.clamp((f.fuel or 0) + fuelAdded, 0, 100)
        for good, val in pairs(f.saturation or {}) do
            f.saturation[good] = val * 0.5
        end
        if amount >= 4 and (f.fleet or 0) < startFleet and (side ~= "military" or phase ~= "aftermath")
           and ZombRand(100) < 40 then
            f.fleet = (f.fleet or 0) + 1
            repaired = true
        end
    end

    if (f.playerBetrayed or 0) > 0 and amount >= 2 then
        f.playerBetrayed = math.max(0, f.playerBetrayed - 1)
    end
    if playerName and OpRebirth.Sides then
        local gain = (kind == "fuel") and math.min(40, amount * 12) or math.min(28, 10 + amount * 2)
        OpRebirth.Sides.shift(playerName, side, gain)
    end
    if x and y and OpRebirth.Territory and OpRebirth.Territory.on() then
        OpRebirth.Territory.push(x, y, side, 2)
    end
    if OpRebirth.Story then
        OpRebirth.Story.log("aid", {c = side, x = x, y = y, w = kind})
    end
    OpRebirth.log("player aid to " .. tostring(side) .. " (" .. tostring(kind) .. " x" .. amount
                  .. "): +" .. fuelAdded .. " fuel (now " .. math.floor(f.fuel) .. "), fleet=" .. tostring(f.fleet))
    Market.publish()
    return fuelAdded, repaired
end

--- Record player defection (ambushing a carrier on their own LZ).
function Market.onPlayerBetray(side)
    local f = Market.state().factions[side]
    if not f then return end
    f.playerBetrayed = (f.playerBetrayed or 0) + 1
    Market.publish()
end

---------------------------------------------------------------- game theory: Repeated Prisoner's Dilemma
local function broadcastMarketCall(key, a1, a2)
    OpRebirth.broadcast("call", {e = key, n = 1, a1 = a1, a2 = a2, far = true})
end

--- Shift tension between two factions and return the new posture.
function Market.shiftTension(sideA, sideB, delta, move, actor)
    local key = Market.pairKey(sideA, sideB)
    local rel = Market.state().relations[key]
    if not rel then return "truce", 0 end
    rel.tension = OpRebirth.clamp((rel.tension or 0) + delta, 0, 100)
    if move then rel.lastMove = move end
    if actor then rel.lastActor = actor end
    if delta > 0 then rel.betrayals = (rel.betrayals or 0) + 1 end
    return Market.posture(sideA, sideB)
end

--- Decide whether `actor` defects against `other` this round under its game-theory strategy.
function Market.decideMove(actor, other)
    local st = Market.state()
    local fa, fb = st.factions[actor], st.factions[other]
    local rel = st.relations[Market.pairKey(actor, other)]
    if not (fa and fb and rel) then return "cooperate" end
    local strat = fa.strategy or "generous"

    -- Grim Trigger (Military): once betrayed, never goes back to soft truce
    if strat == "grim" and (rel.betrayals or 0) >= 1 and rel.lastActor == other then
        return (fa.fuel or 50) < 35 and "poach" or "undercut"
    end
    -- Generous Tit-for-Tat (Survivors): forgives first slip, retaliates on repeat cheating
    if strat == "generous" and (rel.betrayals or 0) >= 2 and rel.lastActor == other then
        return "undercut"
    end
    -- Opportunistic Defector (Raiders) or fuel-starved carrier temptation
    local temptation = 8
    if strat == "opportunist" then temptation = temptation + 26 end
    if (fa.fuel or 50) < 35 then temptation = temptation + 24 end
    if (fb.fleet or 4) <= 2 then temptation = temptation + 15 end
    if (rel.tension or 0) >= M.thresholds.pricewar then temptation = temptation + 14 end

    if ZombRandFloat(0, 100) < temptation then
        return ((fa.fuel or 50) < 40 or strat == "opportunist") and (ZombRand(2) == 0 and "poach" or "undercut") or "undercut"
    end
    return "cooperate"
end

--- Launch a visible multi-ship Air War engagement between `sideA` and `sideB` near `player`!
function Market.triggerAirWar(sideA, sideB, player)
    local level = math.floor(tonumber(OpRebirth.setting("AirWars")) or 3)
    if level <= 1 or not player then return nil end
    local Territory = OpRebirth.Territory
    local Flights = OpRebirth.Flights
    if not Flights then return nil end
    local st = Market.state()
    local now = OpRebirth.worldHours()
    if now - (st.lastWarHour or -999) < 8 then return nil end
    st.lastWarHour = now

    local px, py = player:getX(), player:getY()
    local a, d = ZombRandFloat(0, math.pi * 2), ZombRandFloat(65, 130)
    local tx, ty = math.floor(px + math.cos(a) * d), math.floor(py + math.sin(a) * d)
    local gx, gy = Territory and Territory.cellOf(tx, ty) or 0, 0
    if Territory then gx, gy = Territory.cellOf(tx, ty) end
    local key = Territory and Territory.key(gx, gy) or "0:0"

    -- Jet-vs-jet turning Air War when Military is involved (or 40% chance), else multi-ship gunship clash!
    local jetFight = (sideA == "military" or sideB == "military") or (ZombRand(100) < 40)
    if jetFight then
        local lead = Flights.launch("airwar_jet", {player = player, fixed = {x = tx, y = ty}, angle = a,
                                                   distance = 650, noFakeout = true})
        if not lead then return nil end
        local rival = Flights.launch("airwar_jet", {player = player, chase = lead.id, angle = a + math.pi * 0.7,
                                                    distance = 720, noFakeout = true})
        if not rival then
            Flights.remove(lead.id, "airwar")
            return nil
        end
        lead.airWarSide, rival.airWarSide = sideA, sideB
        local loser = (ZombRand(2) == 0) and lead or rival
        rival.duel = {with = lead.id, range = 140, after = ZombRandFloat(16, 28), kill = loser.id, flares = true}
        lead.duel = {with = rival.id, range = 140, after = 999, kill = rival.id, flares = true}
        broadcastMarketCall("market_airwar", sideA, sideB)
        OpRebirth.broadcast("mappin", {kind = "airwar", x = tx, y = ty})
        if OpRebirth.Story then OpRebirth.Story.log("airwar", {c = sideA .. " vs " .. sideB, x = tx, y = ty, w = sideA}) end
        OpRebirth.log("Air War (jets) erupted: " .. sideA .. " vs " .. sideB .. " over " .. tx .. "," .. ty)
        return {kind = "jet", lead = lead.id, rival = rival.id, sideA = sideA, sideB = sideB}
    end
    if Territory and Territory.clash then
        local clash = Territory.clash(key, sideA, sideB, player, tx, ty)
        if clash then
            broadcastMarketCall("market_airwar", sideA, sideB)
            OpRebirth.broadcast("mappin", {kind = "airwar", x = tx, y = ty})
            return clash
        end
    end
    return nil
end

--- Launch a real gas-station refuel raid near `player` for `side`.
function Market.refuelRaid(side, player)
    if not (Market.fuelOn() and player and OpRebirth.Flights) then return nil end
    local pump, px, py = Market.findPumpNear(player:getX(), player:getY(), M.pumpScan)
    if not pump then return nil end
    local flight = OpRebirth.Flights.launch("refuel", {player = player, fixed = {x = px, y = py},
                                                       distance = 520, noFakeout = true})
    if not flight then return nil end
    flight.refuelSide = side
    Market.state().lastRefuelHour = OpRebirth.worldHours()
    OpRebirth.log("gas-station refuel raid (" .. side .. ") inbound to pump at " .. math.floor(px) .. "," .. math.floor(py))
    return flight
end

--- Run one Game Theory step across all active faction pairs. Returns number of defections/events.
function Market.stepGameTheory()
    if not Market.on() then return 0 end
    local st = Market.state()
    local now = OpRebirth.worldHours()
    st.lastStepHour = now
    local events = 0
    local players = OpRebirth.players()
    local player = #players > 0 and players[ZombRand(#players) + 1] or nil

    for _, pair in ipairs(PAIRS) do
        local a, b = pair[1], pair[2]
        local fa, fb = st.factions[a], st.factions[b]
        if fa and fb and (fa.fleet or 0) > 0 and (fb.fleet or 0) > 0 then
            local moveA = Market.decideMove(a, b)
            local moveB = Market.decideMove(b, a)
            if moveA == "cooperate" and moveB == "cooperate" then
                local rel = st.relations[Market.pairKey(a, b)]
                if rel then
                    rel.tension = math.max(0, (rel.tension or 0) - M.tensionDecay)
                    rel.lastMove = "cooperate"
                end
            else
                local actor, victim, move = a, b, moveA
                if moveA == "cooperate" then actor, victim, move = b, a, moveB end
                events = events + 1
                if move == "undercut" then
                    st.factions[actor].undercutUntil = now + M.undercutHours
                    local posture = Market.shiftTension(actor, victim, 22, "undercut", actor)
                    st.lastHeadline = "undercut:" .. actor .. ":" .. victim
                    broadcastMarketCall("market_undercut", actor, victim)
                    if OpRebirth.Story then OpRebirth.Story.log("undercut", {c = actor, w = victim}) end
                    if posture == "war" and player then
                        local ch = M.airWarChance[math.floor(tonumber(OpRebirth.setting("AirWars")) or 3)] or 0
                        if ZombRandFloat(0, 100) < ch then Market.triggerAirWar(actor, victim, player) end
                    end
                elseif move == "poach" then
                    local stolen = math.min(8, st.factions[victim].fuel or 0)
                    st.factions[victim].fuel = math.max(0, (st.factions[victim].fuel or 0) - stolen)
                    st.factions[actor].fuel = OpRebirth.clamp((st.factions[actor].fuel or 0) + stolen, 0, 100)
                    local posture = Market.shiftTension(actor, victim, 32, "poach", actor)
                    st.lastHeadline = "poach:" .. actor .. ":" .. victim
                    broadcastMarketCall("market_poach", actor, victim)
                    if OpRebirth.Story then OpRebirth.Story.log("poach", {c = actor, w = victim}) end
                    if player and now - (st.lastRefuelHour or -999) >= 18 then
                        Market.refuelRaid(actor, player)
                    end
                    if posture == "war" and player then
                        local ch = M.airWarChance[math.floor(tonumber(OpRebirth.setting("AirWars")) or 3)] or 0
                        if ZombRandFloat(0, 100) < ch then Market.triggerAirWar(actor, victim, player) end
                    end
                end
            end
        end
    end
    Market.publish()
    return events
end

--- Daily bookkeeping: decay trade saturation, prevent permanent Day-25 fuel deadlock via off-screen
-- scavenging, and slow civilian/raider salvage recovery (army never wins back strength in aftermath).
function Market.daily(days)
    local st = Market.state()
    local phase = OpRebirth.Scheduler.phaseOn(OpRebirth.day())
    for side, f in pairs(st.factions) do
        for good, val in pairs(f.saturation or {}) do
            local nv = val * (M.saturationDecay or 0.82)
            f.saturation[good] = nv >= 0.2 and nv or nil
        end
        -- Early depot trickle during evacuation, plus modest low-fuel scavenging later so factions
        -- stay pressured by fuel scarcity without locking permanently grounded around day 25.
        if phase == "evacuation" and (f.fuel or 0) < 90 then
            f.fuel = math.min(95, (f.fuel or 0) + 3 * days)
        elseif side == "military" then
            if phase == "response" and (f.fuel or 0) < 34 then
                f.fuel = math.min(40, (f.fuel or 0) + 3 * days)
            elseif phase == "aftermath" and (f.fleet or 0) > 0 and (f.fuel or 0) < 20 then
                f.fuel = math.min(22, (f.fuel or 0) + 1 * days)
            end
        else
            if (f.fuel or 0) < 34 then
                f.fuel = math.min(42, (f.fuel or 0) + 4 * days)
            end
        end
        -- Survivors & raiders can slowly repair a downed hull if they have fuel; army NEVER wins back strength
        if side ~= "military" and (f.fuel or 0) >= 35 and (f.fleet or 0) < (M.startFleet[side] or 4) then
            if ZombRand(100) < 25 then f.fleet = f.fleet + 1 end
        end
    end
end

--- Snapshot for clients (RadioHUD market ticker & two-way order quotes).
function Market.snapshot(player)
    local st = Market.state()
    local px, py = player and player:getX() or nil, player and player:getY() or nil
    local pname = player and player:getUsername() or nil
    local struct, carriers = Market.structure(px, py)
    local lz = player and OpRebirth.LZ and OpRebirth.LZ.of(pname) or nil
    local lzClass = lz and lz.class or 0
    local out = {
        on = Market.on(),
        structure = struct,
        carriers = #carriers,
        fuelIndex = math.floor(Market.fuelIndex() * 100 + 0.5) / 100,
        factions = {},
        relations = {},
        lz = lz and {id = lz.id, x = lz.x, y = lz.y, class = lz.class, lights = lz.lights} or nil,
        quotes = {},
    }
    for _, side in ipairs(Catalog.SIDES) do
        local f = st.factions[side]
        out.factions[side] = {
            fuel = math.floor((f and f.fuel) or 0),
            fleet = (f and f.fleet) or 0,
            undercut = f and ((f.undercutUntil or 0) > OpRebirth.worldHours()) or false,
            standing = (pname and OpRebirth.Sides) and OpRebirth.Sides.get(pname, side) or 0,
        }
    end
    for _, pair in ipairs(PAIRS) do
        local key = Market.pairKey(pair[1], pair[2])
        local posture, tension = Market.posture(pair[1], pair[2])
        out.relations[key] = {posture = posture, tension = math.floor(tension)}
    end
    if lzClass >= 1 then
        for _, srv in ipairs(Catalog.LZ.services) do
            -- Pick best available side for each service to show on HUD
            local best = nil
            for _, side in ipairs(srv.sides) do
                local q = Market.quote(side, srv.id, {lzClass = lzClass, x = lz.x, y = lz.y, playerName = pname})
                if q.available and (not best or q.fuelCost < best.fuelCost) then best = q end
            end
            if not best then
                best = Market.quote(srv.sides[1], srv.id, {lzClass = lzClass, x = lz.x, y = lz.y, playerName = pname})
            end
            out.quotes[srv.id] = best
        end
    end
    return out
end

function Market.publish(player)
    if not OpRebirth.isAuthority() then return end
    if player then
        OpRebirth.sendTo(player, "market", Market.snapshot(player))
        return
    end
    for _, p in ipairs(OpRebirth.players()) do
        OpRebirth.sendTo(p, "market", Market.snapshot(p))
    end
end

--- Every ten game minutes (called from Scheduler.tick).
function Market.tick()
    if not OpRebirth.isAuthority() or not Market.on() then return 0 end
    local st = Market.state()
    local today = OpRebirth.day()
    if (st.lastDay or -1) < today then
        if (st.lastDay or -1) >= 0 then Market.daily(today - st.lastDay) end
        st.lastDay = today
    end
    local now = OpRebirth.worldHours()
    -- Proactively dispatch a real gas-station refuel chopper when any active carrier runs low on fuel
    if Market.fuelOn() and now - (st.lastRefuelHour or -999) >= 12 then
        local needy = nil
        for _, side in ipairs(Catalog.SIDES) do
            local f = st.factions[side]
            if f and (f.fleet or 0) > 0 and (f.fuel or 0) < 26 then needy = side break end
        end
        if needy then
            local players = OpRebirth.NoFly and OpRebirth.NoFly.validPlayers() or OpRebirth.players()
            local p = #players > 0 and players[ZombRand(#players) + 1] or nil
            if p then Market.refuelRaid(needy, p) end
        end
    end
    if now - (st.lastStepHour or -999) >= M.stepHours then
        return Market.stepGameTheory()
    end
    return 0
end

return Market
