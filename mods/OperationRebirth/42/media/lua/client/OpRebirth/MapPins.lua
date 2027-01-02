-- Plytz's Knox Airspace: automatic world-map pins for crashes, drops, lures, LZs, black boxes and NFZs (client).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Places clean, deduplicated map symbols onto the player's world map via Build 42's WorldMapSymbols API
-- (using ISWorldMap_instance or the minimap's shared mapAPI when the full map hasn't been opened yet).
-- Queued pins persist in ModData so pins added before opening the map survive save/reload.
-- Also scans user map notes labeled "NFZ" / "No-Fly" and syncs them as No-Fly Zones.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("MapPins")
local Visuals = require "OpRebirth/Visuals"

local MapPins = {queue = {}, pinned = {}, timer = 0, nfzHash = "", loaded = false}
OpRebirth.MapPins = MapPins

MapPins.DEDUP = 25   -- tiles; default minimum gap between two pins of the same kind

-- Verified Build 42 vanilla map symbol IDs (MapSymbolDefinitions) and RGB colors.
MapPins.STYLES = {
    crash    = {symbol = "Cross",       r = 0.92, g = 0.24, b = 0.18, key = "UI_OpRebirth_Pin_crash"},
    blackbox = {symbol = "Cross",       r = 1.0,  g = 0.55, b = 0.12, key = "UI_OpRebirth_Pin_blackbox"},
    drop     = {symbol = "Asterisk",    r = 0.22, g = 0.78, b = 0.34, key = "UI_OpRebirth_Pin_drop"},
    lure     = {symbol = "Exclamation", r = 0.96, g = 0.62, b = 0.14, key = "UI_OpRebirth_Pin_lure"},
    stand    = {symbol = "Lightning",   r = 0.95, g = 0.82, b = 0.22, key = "UI_OpRebirth_Pin_stand"},
    lz       = {symbol = "Circle",      r = 0.25, g = 0.90, b = 0.85, key = "UI_OpRebirth_Pin_lz"},
    airwar   = {symbol = "Lightning",   r = 1.0,  g = 0.35, b = 0.18, key = "UI_OpRebirth_Pin_airwar"},
    nofly    = {symbol = "Cross",       r = 0.95, g = 0.15, b = 0.25, key = "UI_OpRebirth_Pin_nofly"},
}

local function enabled()
    return Visuals.option("mappins", true) ~= false
end

local function store()
    if not (ModData and ModData.getOrCreate) then return nil end
    local ok, data = pcall(function() return ModData.getOrCreate("OpRebirthMapPins") end)
    if not ok or type(data) ~= "table" then return nil end
    data.queue = data.queue or {}
    data.pinned = data.pinned or {}
    return data
end

local function ensureLoaded()
    if MapPins.loaded then return end
    MapPins.loaded = true
    local data = store()
    if not data then return end
    if #MapPins.queue == 0 and #data.queue > 0 then
        for _, p in ipairs(data.queue) do MapPins.queue[#MapPins.queue + 1] = p end
    end
    if #MapPins.pinned == 0 and #data.pinned > 0 then
        for _, p in ipairs(data.pinned) do MapPins.pinned[#MapPins.pinned + 1] = p end
    end
end

local function persist()
    local data = store()
    if not data then return end
    data.queue = MapPins.queue
    -- Cap persisted pinned history so ModData stays tiny
    while #MapPins.pinned > 250 do table.remove(MapPins.pinned, 1) end
    data.pinned = MapPins.pinned
end

--- Return the WorldMapSymbols API (V2 preferred, V1 fallback) plus a boolean `isV2`.
-- Checks ISWorldMap_instance first, then falls back to the minimap's shared WorldMap API so pins
-- apply immediately even before the player presses M.
function MapPins.symbolsApi()
    local candidates = {}
    if ISWorldMap_instance and ISWorldMap_instance.mapAPI then
        candidates[#candidates + 1] = ISWorldMap_instance.mapAPI
    end
    if type(getPlayerMiniMap) == "function" then
        local ok, mm = pcall(getPlayerMiniMap, 0)
        if ok and mm then
            local inner = mm.inner or mm
            if inner and inner.mapAPI then candidates[#candidates + 1] = inner.mapAPI end
        end
    end
    for _, mapAPI in ipairs(candidates) do
        local api = nil
        pcall(function() api = mapAPI:getSymbolsAPIv2() end)
        if api then return api, true end
        pcall(function() api = mapAPI:getSymbolsAPI() end)
        if api then return api, false end
    end
    return nil, false
end

--- True when (x, y) is near a pin placed automatically by Knox Airspace (so Rescue Boarding won't
-- mistake an auto-placed crash/drop/LZ/NFZ pin for the player's own manual destination marker).
function MapPins.isOwnPin(x, y)
    ensureLoaded()
    if not (x and y) then return false end
    for _, p in ipairs(MapPins.pinned) do
        if OpRebirth.distance(p.x, p.y, x, y) <= 28 then return true end
    end
    return false
end

local function alreadyPinned(kind, x, y, dedup)
    local gap = dedup or MapPins.DEDUP
    for _, p in ipairs(MapPins.pinned) do
        if p.kind == kind and OpRebirth.distance(p.x, p.y, x, y) <= gap then return true end
    end
    return false
end

--- Apply one pin directly to `api`. Returns true on success.
local function applyPin(api, isV2, pin)
    local style = MapPins.STYLES[pin.kind] or MapPins.STYLES.crash
    local scale = (ISMap and ISMap.SCALE) or 0.666
    local ok = pcall(function()
        local sym = api:addTexture(style.symbol, pin.x, pin.y)
        if sym then
            sym:setRGBA(style.r, style.g, style.b, 1.0)
            sym:setAnchor(0.5, 0.5)
            sym:setScale(scale)
            if sym.setUserDefined then pcall(function() sym:setUserDefined(false) end) end
        end
        if pin.label and pin.label ~= "" and api.addUntranslatedText then
            local txt = nil
            if isV2 then
                local layer = (api.getDefaultTextLayerID and api:getDefaultTextLayerID()) or "text-note"
                txt = api:addUntranslatedText(pin.label, layer, pin.x + 18, pin.y + 18)
            else
                local font = (UIFont and UIFont.Small) or "Small"
                txt = api:addUntranslatedText(pin.label, font, pin.x + 18, pin.y + 18)
            end
            if txt then
                txt:setRGBA(style.r, style.g, style.b, 1.0)
                txt:setAnchor(0.0, 0.5)
                txt:setScale(scale * 0.85)
                if txt.setUserDefined then pcall(function() txt:setUserDefined(false) end) end
            end
        end
    end)
    return ok
end

--- Queue (or immediately place) a world map pin at (x, y). Returns true when accepted.
function MapPins.add(kind, x, y, label, opts)
    ensureLoaded()
    if not enabled() or not x or not y then return false end
    x, y = tonumber(x), tonumber(y)
    if not (x and y) or x ~= x or y ~= y then return false end
    local dedup = (opts and opts.dedup) or (kind == "blackbox" and 10 or MapPins.DEDUP)
    if alreadyPinned(kind, x, y, dedup) then return false end
    local style = MapPins.STYLES[kind] or MapPins.STYLES.crash
    local text = label or (style.key and getText(style.key)) or ""
    local pin = {kind = kind, x = math.floor(x), y = math.floor(y), label = text}
    local api, isV2 = MapPins.symbolsApi()
    if api and applyPin(api, isV2, pin) then
        MapPins.pinned[#MapPins.pinned + 1] = pin
        persist()
        return true
    end
    MapPins.pinned[#MapPins.pinned + 1] = pin
    MapPins.queue[#MapPins.queue + 1] = pin
    persist()
    return true
end

--- Flush queued pins onto the world map once ISWorldMap_instance or minimap is available.
function MapPins.flush()
    ensureLoaded()
    if #MapPins.queue == 0 then return 0 end
    local api, isV2 = MapPins.symbolsApi()
    if not api then return 0 end
    local applied = 0
    local remaining = {}
    for _, pin in ipairs(MapPins.queue) do
        if applyPin(api, isV2, pin) then applied = applied + 1
        else remaining[#remaining + 1] = pin end
    end
    MapPins.queue = remaining
    if applied > 0 then persist() end
    return applied
end

--- True when a map note's text marks a player No-Fly Zone ("NFZ", "No-Fly", "No Fly").
function MapPins.isNFZText(text)
    if type(text) ~= "string" or text == "" then return false end
    local low = string.lower(text)
    return string.find(low, "nfz", 1, true) ~= nil
        or string.find(low, "no-fly", 1, true) ~= nil
        or string.find(low, "no fly", 1, true) ~= nil
end

--- Scan player-written world-map notes for "NFZ" / "No-Fly" labels and sync them to NoFly.lua.
function MapPins.scanMapNFZ()
    if OpRebirth.setting("NoFlyZones") == false then return 0 end
    local api = MapPins.symbolsApi()
    if not api then return 0 end
    local count = 0
    pcall(function() count = api:getSymbolCount() end)
    if not count or count <= 0 then return 0 end
    local found, parts = {}, {}
    for i = 0, count - 1 do
        pcall(function()
            local sym = api:getSymbolByIndex(i)
            if not sym then return end
            if sym.isUserDefined and sym:isUserDefined() == false then return end
            if sym.isText and sym:isText() then
                local txt = (sym.getUntranslatedText and sym:getUntranslatedText())
                         or (sym.getTranslatedText and sym:getTranslatedText()) or ""
                if MapPins.isNFZText(txt) then
                    local sx, sy = math.floor(sym:getWorldX()), math.floor(sym:getWorldY())
                    if not MapPins.isOwnPin(sx, sy) then
                        found[#found + 1] = {x = sx, y = sy, label = txt}
                        parts[#parts + 1] = sx .. "," .. sy .. ":" .. txt
                    end
                end
            end
        end)
    end
    local hash = table.concat(parts, ";")
    if hash == MapPins.nfzHash then return 0 end
    MapPins.nfzHash = hash
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, "nfz_sync", {list = found})
    else
        local player = getSpecificPlayer and getSpecificPlayer(0) or (getPlayer and getPlayer())
        if player and OpRebirth.NoFly then OpRebirth.NoFly.syncMapZones(player, found) end
    end
    return #found
end

OpRebirth.handlers.mappin = function(args)
    if args and args.x and args.y then
        MapPins.add(args.kind or "blackbox", args.x, args.y, args.label, {dedup = args.dedup})
    end
end

function MapPins.clear()
    MapPins.queue = {}
    MapPins.pinned = {}
    MapPins.timer = 0
    MapPins.nfzHash = ""
    MapPins.loaded = false
end

if not MapPins.registered and Events then
    MapPins.registered = true
    local scanTick = 0
    Events.OnTick.Add(function()
        if #MapPins.queue > 0 then
            MapPins.timer = MapPins.timer + 1
            if MapPins.timer >= 30 then
                MapPins.timer = 0
                pcall(MapPins.flush)
            end
        end
        scanTick = scanTick + 1
        if scanTick >= 180 then
            scanTick = 0
            pcall(MapPins.scanMapNFZ)
        end
    end)
    if Events.OnGameStart then Events.OnGameStart.Add(function() pcall(ensureLoaded); pcall(MapPins.flush) end) end
    if Events.OnMainMenuEnter then Events.OnMainMenuEnter.Add(MapPins.clear) end
    if Events.OnDisconnect then Events.OnDisconnect.Add(MapPins.clear) end
end

return MapPins
