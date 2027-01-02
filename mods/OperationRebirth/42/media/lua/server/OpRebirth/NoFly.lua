-- Plytz's Knox Airspace: No-Fly Zones & automatic Vehicle Interior protection (single-player or server).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Protects players inside off-map Vehicle Interiors (RV Interior / Vehicle Interior mods / basements)
-- and any player-marked No-Fly Zones (set by right-clicking the ground or labeling a map note "NFZ" /
-- "No-Fly"). Flights never target, crash, drop crates, or firebomb inside protected zones, and Black Box
-- wreck sites never generate inside them.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("NoFly")

local NoFly = {}
OpRebirth.NoFly = NoFly

-- Classic RV Interior cell band (cells 75..86, 39..47 -> x=22500..26100, y=11700..14400).
-- Any Vehicle Interior mod placed inside normal map bounds (e.g. near Rosewood) is also caught by
-- NoFly.isInteriorPlayer()'s room/modData check and void-surrounded room check, plus MetaGrid bounds.
NoFly.RV_BAND = {minX = 22500, maxX = 26100, minY = 11700, maxY = 14400}
NoFly.SAFE_BOUNDS = {minX = 2000, maxX = 14500, minY = 1500, maxY = 13800}
NoFly.MAX_ZONES = 24
NoFly.INTERIOR_WORDS = {"rvinterior", "vehicleinterior", "carinterior", "trailerinterior", "businterior", "boatinterior"}

function NoFly.zonesOn() return OpRebirth.setting("NoFlyZones") ~= false end
function NoFly.interiorsOn() return OpRebirth.setting("ProtectVehicleInteriors") ~= false end

function NoFly.defaultRadius()
    return OpRebirth.clamp(math.floor(tonumber(OpRebirth.setting("NoFlyRadius")) or 180), 50, 600)
end

function NoFly.state()
    local data = OpRebirth.Scheduler.state()
    data.noFlyZones = data.noFlyZones or {}
    data.noFlySeq = data.noFlySeq or 0
    return data
end

function NoFly.zones()
    return NoFly.state().noFlyZones
end

--- True when (x, y, z) lies underground (z < 0), negative void, classic RV Interior band, or outside
-- the loaded MetaGrid map bounds.
function NoFly.isOffMap(x, y, z)
    x, y = tonumber(x), tonumber(y)
    if not (x and y) then return false end
    if z and tonumber(z) and tonumber(z) < 0 then return true end
    if x < 0 or y < 0 then return true end
    local R = NoFly.RV_BAND
    if x >= R.minX and x <= R.maxX and y >= R.minY and y <= R.maxY then return true end
    local outsideMeta = false
    if type(getWorld) == "function" then
        pcall(function()
            local grid = getWorld() and getWorld().getMetaGrid and getWorld():getMetaGrid()
            if grid and grid.getMinX and grid.getMaxX and grid.getMinY and grid.getMaxY then
                local minX, maxX = grid:getMinX() * 300, (grid:getMaxX() + 1) * 300
                local minY, maxY = grid:getMinY() * 300, (grid:getMaxY() + 1) * 300
                if maxX > minX and maxY > minY then
                    if x < minX or x > maxX or y < minY or y > maxY then outsideMeta = true end
                end
            end
        end)
    end
    return outsideMeta
end

local function sqAt(x, y, z)
    if OpRebirth.Actions and OpRebirth.Actions.square and (not z or z == 0) then
        return OpRebirth.Actions.square(x, y)
    end
    if type(getSquare) == "function" then return getSquare(math.floor(x), math.floor(y), z or 0) end
    local cell = type(getCell) == "function" and getCell()
    return cell and cell:getGridSquare(math.floor(x), math.floor(y), z or 0) or nil
end

local function looksLikeInteriorName(str)
    if type(str) ~= "string" or str == "" then return false end
    local low = string.lower(str)
    for _, word in ipairs(NoFly.INTERIOR_WORDS) do
        if string.find(low, word, 1, true) then return true end
    end
    return false
end

--- True when `player` appears to be inside a Vehicle Interior / RV Interior mod cell or underground.
function NoFly.isInteriorPlayer(player)
    if not (player and NoFly.interiorsOn()) then return false end
    local px, py, pz = player:getX(), player:getY(), (player.getZ and player:getZ()) or 0
    if NoFly.isOffMap(px, py, pz) then return true end

    local flagged = false
    pcall(function()
        if player.hasModData and player:hasModData() then
            local md = player:getModData()
            if md and (md.RVInterior or md.rvInterior or md.vehicleInterior or md.InVehicleInterior) then
                flagged = true
                return
            end
        end
        local sq = player:getCurrentSquare()
        if not sq then return end
        local room = sq.getRoom and sq:getRoom()
        local rname = room and room.getName and room:getName()
        if looksLikeInteriorName(rname) then flagged = true return end
        local bdef = room and room.getBuilding and room:getBuilding()
        local bname = bdef and bdef.getDef and bdef:getDef() and bdef:getDef().getName and bdef:getDef():getName()
        if looksLikeInteriorName(bname) then flagged = true return end

        -- Floating void-cell interior heuristic (real PZ game world only): player is inside a room
        -- with zero MetaGrid map zones and surrounded on all sides by unloaded void (all 16 probes nil).
        local hasMeta = type(getWorld) == "function" and getWorld() and getWorld().getMetaGrid
        if not sq:isOutside() and room ~= nil and hasMeta then
            local noZones = true
            pcall(function()
                local zones = getWorld():getMetaGrid():getZonesAt(math.floor(px), math.floor(py), 0)
                if zones and zones:size() > 0 then noZones = false end
            end)
            if noZones then
                local dirs = {{1, 0}, {-1, 0}, {0, 1}, {0, -1}, {1, 1}, {-1, 1}, {1, -1}, {-1, -1}}
                local nilCount, outsideCount = 0, 0
                for _, d in ipairs(dirs) do
                    for _, dist in ipairs({14, 22}) do
                        local probe = sqAt(px + d[1] * dist, py + d[2] * dist, 0)
                        if not probe then
                            nilCount = nilCount + 1
                        elseif probe.isOutside and probe:isOutside() then
                            outsideCount = outsideCount + 1
                        end
                    end
                end
                if outsideCount == 0 and nilCount == 16 then flagged = true end
            end
        end
    end)
    return flagged
end

--- True when (x, y, z) falls inside any player-marked No-Fly Zone or an off-map interior cell.
function NoFly.contains(x, y, z)
    x, y = tonumber(x), tonumber(y)
    if not (x and y) then return false end
    if NoFly.interiorsOn() and NoFly.isOffMap(x, y, z) then return true end
    if not NoFly.zonesOn() then return false end
    for _, zone in ipairs(NoFly.zones()) do
        if OpRebirth.distance(x, y, zone.x, zone.y) <= (zone.r or NoFly.defaultRadius()) then
            return true, zone
        end
    end
    return false
end

--- True when `player` is currently inside a No-Fly Zone or a protected Vehicle Interior.
function NoFly.isBlockedPlayer(player)
    if not player then return true end
    if NoFly.isInteriorPlayer(player) then return true end
    local px, py, pz = player:getX(), player:getY(), (player.getZ and player:getZ()) or 0
    return NoFly.contains(px, py, pz) == true
end

--- Living human players who are NOT inside a Vehicle Interior or No-Fly Zone.
function NoFly.validPlayers()
    local out = {}
    for _, player in ipairs(OpRebirth.players()) do
        if not NoFly.isBlockedPlayer(player) then out[#out + 1] = player end
    end
    return out
end

--- Broadcast active No-Fly Zones to clients for visual indicators & context menus.
function NoFly.publish(player)
    local list = {}
    for _, z in ipairs(NoFly.zones()) do
        list[#list + 1] = {id = z.id, x = z.x, y = z.y, r = z.r, owner = z.owner, label = z.label, source = z.source}
    end
    if player then OpRebirth.sendTo(player, "nofly", {list = list})
    else OpRebirth.broadcast("nofly", {list = list}) end
end

--- Add a No-Fly Zone centered at (x, y) with radius `r`. Returns translation key, zone.
function NoFly.add(player, x, y, r, label, source)
    if not NoFly.zonesOn() then return "UI_OpRebirth_NFZ_Disabled", nil end
    x = math.floor(tonumber(x) or (player and player:getX()) or 0) + 0.5
    y = math.floor(tonumber(y) or (player and player:getY()) or 0) + 0.5
    r = OpRebirth.clamp(math.floor(tonumber(r) or NoFly.defaultRadius()), 50, 600)
    local st = NoFly.state()
    for _, z in ipairs(st.noFlyZones) do
        if OpRebirth.distance(x, y, z.x, z.y) <= math.min(r, z.r or r) * 0.45 then
            z.r = math.max(z.r or r, r)
            NoFly.publish()
            return "UI_OpRebirth_NFZ_Updated", z
        end
    end
    while #st.noFlyZones >= NoFly.MAX_ZONES do table.remove(st.noFlyZones, 1) end
    st.noFlySeq = st.noFlySeq + 1
    local zone = {
        id = st.noFlySeq, x = x, y = y, r = r,
        owner = player and player:getUsername() or "",
        label = label or "NFZ",
        source = source or "ground",
    }
    st.noFlyZones[#st.noFlyZones + 1] = zone
    NoFly.publish()
    if player and source ~= "map" then
        OpRebirth.sendTo(player, "mappin", {kind = "nofly", x = x, y = y, label = "NFZ (" .. tostring(r) .. "m)"})
    end
    OpRebirth.log("No-Fly Zone #" .. zone.id .. " set at " .. math.floor(x) .. "," .. math.floor(y) .. " (r=" .. r .. ")")
    return "UI_OpRebirth_NFZ_Added", zone
end

--- Remove any No-Fly Zone covering (x, y). Returns translation key, removedCount.
function NoFly.removeNear(player, x, y)
    x = tonumber(x) or (player and player:getX()) or 0
    y = tonumber(y) or (player and player:getY()) or 0
    local st = NoFly.state()
    local keep, removed = {}, 0
    for _, z in ipairs(st.noFlyZones) do
        if OpRebirth.distance(x, y, z.x, z.y) <= (z.r or NoFly.defaultRadius()) then
            removed = removed + 1
        else
            keep[#keep + 1] = z
        end
    end
    if removed == 0 then return "UI_OpRebirth_NFZ_None", 0 end
    st.noFlyZones = keep
    NoFly.publish()
    OpRebirth.log("Removed " .. removed .. " No-Fly Zone(s) near " .. math.floor(x) .. "," .. math.floor(y))
    return "UI_OpRebirth_NFZ_Removed", removed
end

--- Sync player-placed "NFZ" / "No-Fly" world-map annotations into active No-Fly Zones.
function NoFly.syncMapZones(player, entries)
    if not (player and NoFly.zonesOn()) then return 0 end
    local owner = player:getUsername()
    local st = NoFly.state()
    local keep = {}
    for _, z in ipairs(st.noFlyZones) do
        if not (z.source == "map" and z.owner == owner) then keep[#keep + 1] = z end
    end
    st.noFlyZones = keep
    local added = 0
    for _, e in ipairs(entries or {}) do
        local ex, ey = tonumber(e.x), tonumber(e.y)
        if ex and ey and not NoFly.isOffMap(ex, ey, 0) then
            local er = OpRebirth.clamp(math.floor(tonumber(e.r) or NoFly.defaultRadius()), 50, 600)
            local dup = false
            for _, z in ipairs(st.noFlyZones) do
                if OpRebirth.distance(ex, ey, z.x, z.y) <= 30 then dup = true break end
            end
            if not dup and #st.noFlyZones < NoFly.MAX_ZONES then
                st.noFlySeq = st.noFlySeq + 1
                st.noFlyZones[#st.noFlyZones + 1] = {
                    id = st.noFlySeq, x = math.floor(ex) + 0.5, y = math.floor(ey) + 0.5, r = er,
                    owner = owner, label = tostring(e.label or "NFZ"), source = "map",
                }
                added = added + 1
            end
        end
    end
    NoFly.publish()
    return added
end

--- Push (x, y) safely outside every No-Fly Zone and inside Knox County bounds. Returns x, y, shifted.
function NoFly.safeSpot(x, y)
    x, y = tonumber(x), tonumber(y)
    if not (x and y) then return nil, nil, false end
    local shifted = false
    local B = NoFly.SAFE_BOUNDS
    if NoFly.interiorsOn() and NoFly.isOffMap(x, y, 0) then
        -- Clamp inside playable Knox County so off-map crashes/wrecks stay reachable
        x = OpRebirth.clamp(x, B.minX, B.maxX)
        y = OpRebirth.clamp(y, B.minY, B.maxY)
        shifted = true
    end
    if NoFly.zonesOn() then
        for _ = 1, 4 do
            local hit, zone = NoFly.contains(x, y, 0)
            if not hit or not zone then break end
            local dx, dy = x - zone.x, y - zone.y
            local d = math.sqrt(dx * dx + dy * dy)
            if d < 1 then
                local a = ZombRandFloat(0, math.pi * 2)
                dx, dy, d = math.cos(a), math.sin(a), 1
            end
            local out = (zone.r or NoFly.defaultRadius()) + 35
            x = OpRebirth.clamp(zone.x + dx / d * out, B.minX, B.maxX)
            y = OpRebirth.clamp(zone.y + dy / d * out, B.minY, B.maxY)
            shifted = true
        end
    end
    return math.floor(x) + 0.5, math.floor(y) + 0.5, shifted
end

return NoFly
