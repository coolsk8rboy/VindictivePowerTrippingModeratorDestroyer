-- Plytz's Knox Airspace: automatic world-map pins for crashes, drops, lures and black boxes (client).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Places clean, deduplicated map symbols onto the player's world map via Build 42's WorldMapSymbols API.
-- If the world map hasn't been opened yet this session, pins wait in a queue and apply as soon as it opens.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("MapPins")
local Visuals = require "OpRebirth/Visuals"

local MapPins = {queue = {}, pinned = {}, timer = 0}
OpRebirth.MapPins = MapPins

MapPins.DEDUP = 25   -- tiles; never place two pins of the same kind closer than this

-- Verified Build 42 vanilla map symbol IDs (MapSymbolDefinitions) and RGB colors.
MapPins.STYLES = {
    crash    = {symbol = "Cross",       r = 0.92, g = 0.24, b = 0.18, key = "UI_OpRebirth_Pin_crash"},
    blackbox = {symbol = "Cross",       r = 1.0,  g = 0.55, b = 0.12, key = "UI_OpRebirth_Pin_blackbox"},
    drop     = {symbol = "Asterisk",    r = 0.22, g = 0.78, b = 0.34, key = "UI_OpRebirth_Pin_drop"},
    lure     = {symbol = "Exclamation", r = 0.96, g = 0.62, b = 0.14, key = "UI_OpRebirth_Pin_lure"},
    stand    = {symbol = "Lightning",   r = 0.95, g = 0.82, b = 0.22, key = "UI_OpRebirth_Pin_stand"},
    lz       = {symbol = "Circle",      r = 0.25, g = 0.90, b = 0.85, key = "UI_OpRebirth_Pin_lz"},
    airwar   = {symbol = "Lightning",   r = 1.0,  g = 0.35, b = 0.18, key = "UI_OpRebirth_Pin_airwar"},
}

local function enabled()
    return Visuals.option("mappins", true) ~= false
end

local function symbolsApi()
    local map = ISWorldMap_instance
    if not (map and map.mapAPI) then return nil end
    local api = nil
    pcall(function() api = map.mapAPI:getSymbolsAPIv2() end)
    if not api then pcall(function() api = map.mapAPI:getSymbolsAPI() end) end
    return api
end

local function alreadyPinned(kind, x, y)
    for _, p in ipairs(MapPins.pinned) do
        if p.kind == kind and OpRebirth.distance(p.x, p.y, x, y) <= MapPins.DEDUP then return true end
    end
    return false
end

--- Apply one pin directly to `api`. Returns true on success.
local function applyPin(api, pin)
    local style = MapPins.STYLES[pin.kind] or MapPins.STYLES.crash
    local scale = (ISMap and ISMap.SCALE) or 0.666
    local ok = pcall(function()
        local sym = api:addTexture(style.symbol, pin.x, pin.y)
        if sym then
            sym:setRGBA(style.r, style.g, style.b, 1.0)
            sym:setAnchor(0.5, 0.5)
            sym:setScale(scale)
        end
        if pin.label and pin.label ~= "" and api.addUntranslatedText then
            local layer = (api.getDefaultTextLayerID and api:getDefaultTextLayerID()) or "text-note"
            local txt = api:addUntranslatedText(pin.label, layer, pin.x + 18, pin.y + 18)
            if txt then
                txt:setRGBA(style.r, style.g, style.b, 1.0)
                txt:setAnchor(0.0, 0.5)
                txt:setScale(scale * 0.85)
            end
        end
    end)
    return ok
end

--- Queue (or immediately place) a world map pin at (x, y). Returns true when accepted.
function MapPins.add(kind, x, y, label)
    if not enabled() or not x or not y then return false end
    if alreadyPinned(kind, x, y) then return false end
    local style = MapPins.STYLES[kind] or MapPins.STYLES.crash
    local text = label or (style.key and getText(style.key)) or ""
    local pin = {kind = kind, x = math.floor(x), y = math.floor(y), label = text}
    MapPins.pinned[#MapPins.pinned + 1] = pin
    local api = symbolsApi()
    if api and applyPin(api, pin) then return true end
    MapPins.queue[#MapPins.queue + 1] = pin
    return true
end

--- Flush queued pins onto the world map once ISWorldMap_instance is available.
function MapPins.flush()
    if #MapPins.queue == 0 then return 0 end
    local api = symbolsApi()
    if not api then return 0 end
    local applied = 0
    local remaining = {}
    for _, pin in ipairs(MapPins.queue) do
        if applyPin(api, pin) then applied = applied + 1
        else remaining[#remaining + 1] = pin end
    end
    MapPins.queue = remaining
    return applied
end

OpRebirth.handlers.mappin = function(args)
    if args and args.x and args.y then MapPins.add(args.kind or "blackbox", args.x, args.y, args.label) end
end

function MapPins.clear()
    MapPins.queue = {}
    MapPins.pinned = {}
    MapPins.timer = 0
end

if not MapPins.registered and Events then
    MapPins.registered = true
    Events.OnTick.Add(function()
        if #MapPins.queue == 0 then return end
        MapPins.timer = MapPins.timer + 1
        if MapPins.timer < 30 then return end
        MapPins.timer = 0
        pcall(MapPins.flush)
    end)
    if Events.OnMainMenuEnter then Events.OnMainMenuEnter.Add(MapPins.clear) end
    if Events.OnDisconnect then Events.OnDisconnect.Add(MapPins.clear) end
end

return MapPins
