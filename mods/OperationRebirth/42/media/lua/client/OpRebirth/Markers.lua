-- Plytz's Knox Airspace: on-screen markers pointing toward flights, drops and crash sites.
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Each marker is a short label on a ring around the screen centre, placed in the direction of the
-- thing it marks (isometric view), with the distance in metres.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Markers")
local Catalog = require "OpRebirth/Catalog"
local Visuals = require "OpRebirth/Visuals"
local Effects = require "OpRebirth/Effects"

local Markers = {}
OpRebirth.Markers = Markers

Markers.RANGE = 800       -- tiles; farther flights are not marked
Markers.CLOSE = 12        -- tiles; closer than this the label sits just above the player

local MARK_COLORS = {siren = {1, 0.55, 0.2}, drop = {0.35, 0.9, 0.45}, crash = {1.0, 0.45, 0.2}, flare = {1.0, 0.25, 0.2},
                     rescue = {0.3, 1.0, 0.5}, airstrike = {1.0, 0.45, 0.1},
                     smoke = {0.78, 0.72, 0.66}, stand = {1.0, 0.85, 0.3}, lure = {1.0, 0.55, 0.1}}
-- kinds drawn with another kind's icon (events added later, before they have icons of their own)
local ICON_OF = {rescue = "medevac", smoke = "crash", stand = "patrol", lure = "siren"}
-- kinds marked from further off than flights: smoke from a crash far across the county
Markers.FAR = {smoke = 2600}

-- Direction on screen for a world offset in the isometric view.
function Markers.screenDirection(dx, dy)
    local sx, sy = dx - dy, (dx + dy) * 0.5
    local length = math.sqrt(sx * sx + sy * sy)
    if length < 0.0001 then return 0, -1 end
    return sx / length, sy / length
end

-- Viewpoint's first/third-person view: the camera looks the way the character faces, so "ahead" is up.
function Markers.viewpoint3D()
    local loot = Viewpoint and Viewpoint.Loot
    if not loot or not loot.viewOn then return false end
    local ok, on = pcall(loot.viewOn)
    return ok and on == true
end

function Markers.facingDirection(player, dx, dy)
    local ok, fx, fy = pcall(function()
        local f = player:getForwardDirection()
        return f:getX(), f:getY()
    end)
    if not ok or not fx or (fx == 0 and fy == 0) then return Markers.screenDirection(dx, dy) end
    local sx, sy = dx * -fy + dy * fx, -(dx * fx + dy * fy)
    local length = math.sqrt(sx * sx + sy * sy)
    if length < 0.0001 then return 0, -1 end
    return sx / length, sy / length
end

local function label(kind)
    return getText("UI_OpRebirth_Marker_" .. kind)
end

-- Icons from media/textures/OpRebirth/marker_<kind>.png; a kind without one falls back to its text label.
Markers.ICON = 80        -- pixels; doubled from 40 at the owner's request
local icons = {}
local function icon(kind)
    if icons[kind] == nil then
        local ok, tex = pcall(getTexture, "media/textures/OpRebirth/marker_" .. kind .. ".png")
        icons[kind] = (ok and tex) or false
    end
    return icons[kind] or nil
end

-- The ring of markers can be dragged anywhere on screen: grab any marker with the left mouse button.
-- The offset of the ring's centre is kept in the player's mod data, so it survives a reload.
local function modData(player)
    local ok, data = pcall(function() return player:getModData() end)
    return ok and type(data) == "table" and data or nil
end

local function getOffset(player)
    local data = modData(player)
    if not data then return 0, 0 end
    return tonumber(data.OpRebirthMarkerX) or 0, tonumber(data.OpRebirthMarkerY) or 0
end

local function setOffset(player, x, y, width, height)
    local data = modData(player)
    if not data then return end
    data.OpRebirthMarkerX = OpRebirth.clamp(x, -width / 2, width / 2)
    data.OpRebirthMarkerY = OpRebirth.clamp(y, -height / 2, height / 2)
end

-- Invisible UI elements sit over the drawn markers so a click on one is caught by the UI (and does
-- not swing a weapon) and starts a drag. They draw nothing; drawing stays in Markers.render.
Markers.handles = {}
Markers.drag = nil
local used = 0

local function mouse() return getMouseX(), getMouseY() end

local function stopDrag()
    Markers.drag = nil
end

local function makeHandle()
    if not ISUIElement then return nil end
    local handle = ISUIElement:new(0, 0, 1, 1)
    handle:initialise()
    handle:addToUIManager()
    handle:setAlwaysOnTop(true)
    function handle:prerender() end
    function handle:render() end
    function handle:onMouseDown()
        local player = getSpecificPlayer(0)
        if not player then return false end
        local mx, my = mouse()
        local ox, oy = getOffset(player)
        Markers.drag = {mx = mx, my = my, ox = ox, oy = oy}
        return true
    end
    local function move()
        local drag = Markers.drag
        local player = getSpecificPlayer(0)
        if not drag or not player then return end
        local mx, my = mouse()
        local core = getCore()
        setOffset(player, drag.ox + mx - drag.mx, drag.oy + my - drag.my, core:getScreenWidth(), core:getScreenHeight())
    end
    function handle:onMouseMove() move() return Markers.drag ~= nil end
    function handle:onMouseMoveOutside() move() end
    function handle:onMouseUp() stopDrag() return true end
    function handle:onMouseUpOutside() stopDrag() end
    return handle
end

local function placeHandle(x, y, w, h)
    used = used + 1
    local handle = Markers.handles[used]
    if handle == nil then
        local ok, made = pcall(makeHandle)
        handle = (ok and made) or false
        Markers.handles[used] = handle
    end
    if not handle then return end
    handle:setX(x)
    handle:setY(y)
    handle:setWidth(w)
    handle:setHeight(h)
    handle:setVisible(true)
end

local function hideUnusedHandles()
    for i = used + 1, #Markers.handles do
        local handle = Markers.handles[i]
        if handle and handle:isVisible() then handle:setVisible(false) end
    end
end

local function draw(kind, wx, wy, color, player, width, height, blink, extra)
    local px, py = player:getX(), player:getY()
    local distance = OpRebirth.distance(px, py, wx, wy)
    if distance > (Markers.FAR[kind] or Markers.RANGE) then return end
    local ox, oy = getOffset(player)
    local cx, cy = width / 2 + ox, height / 2 + oy
    local x, y
    if distance < Markers.CLOSE then
        x, y = cx, cy - height * 0.12
    else
        local ux, uy
        if Markers.in3D then ux, uy = Markers.facingDirection(player, wx - px, wy - py)
        else ux, uy = Markers.screenDirection(wx - px, wy - py) end
        local ring = math.min(width, height) * 0.42
        x, y = cx + ux * ring, cy + uy * ring
    end
    local alpha = blink and (math.floor(OpRebirth.nowMs() / 300) % 2 == 0 and 1 or 0.35) or 0.9
    local tm = getTextManager()
    local event = Catalog.event(kind)
    local tex = icon(kind) or icon((event and event.icon) or ICON_OF[kind] or kind)
    local size = Markers.ICON
    if tex and pcall(function() UIManager.DrawTexture(tex, x - size / 2, y - size / 2, size, size, alpha) end) then
        local line = (extra and (extra .. "  ") or "") .. math.floor(distance) .. " m"
        local w = tm:MeasureStringX(UIFont.Small, line)
        tm:DrawString(UIFont.Small, x - w / 2 + 1, y + size / 2 + 1, line, 0, 0, 0, alpha * 0.8)
        tm:DrawString(UIFont.Small, x - w / 2, y + size / 2, line, 1, 1, 1, alpha)
        placeHandle(x - size / 2, y - size / 2, size, size)
        return
    end
    local line = label(kind) .. (extra and ("  " .. extra) or "") .. "  " .. math.floor(distance) .. " m"
    local w = tm:MeasureStringX(UIFont.Small, line)
    tm:DrawString(UIFont.Small, x - w / 2 + 1, y + 1, line, 0, 0, 0, alpha * 0.8)
    tm:DrawString(UIFont.Small, x - w / 2, y, line, color[1], color[2], color[3], alpha)
    placeHandle(x - w / 2, y, w, 16)
end

function Markers.render()
    used = 0
    Markers.in3D = Markers.viewpoint3D()
    if Markers.drag and isMouseButtonDown and not isMouseButtonDown(0) then stopDrag() end
    if Visuals.option("markers", true) == false then hideUnusedHandles() return end
    local player = getSpecificPlayer(0)
    if not player or player:isDead() then hideUnusedHandles() return end
    local core = getCore()
    local width, height = core:getScreenWidth(), core:getScreenHeight()
    for _, flight in pairs(Visuals.flights) do
        local event = Catalog.event(flight.event)
        if event and not flight.wing then   -- a formation shows one marker, on its lead
            draw(event.id, flight.x, flight.y, event.color, player, width, height, flight.failing, flight.crew)
        end
    end
    local now, keep = OpRebirth.nowMs(), {}
    for _, mark in ipairs(Effects.marks) do
        if mark.untilMs > now then
            keep[#keep + 1] = mark
            draw(mark.kind, mark.x, mark.y, MARK_COLORS[mark.kind] or {1, 1, 1}, player, width, height, false)
        end
    end
    Effects.marks = keep
    hideUnusedHandles()
end

local function safeRender()
    local ok, err = pcall(Markers.render)
    if not ok and not Markers.reported then
        Markers.reported = true
        OpRebirth.log("markers: " .. tostring(err))
    end
end

-- The markers did not show in Viewpoint's 3D view, where Viewpoint's own HUD is drawn as UI manager
-- elements, so the markers are drawn from an always-on-top element too. OnPostUIDraw stays as a
-- fallback for when that element has not drawn this frame; each frame draws once.
Markers.hostDrawnMs = 0
local function makeHost()
    if not ISUIElement then return nil end
    local host = ISUIElement:new(0, 0, 0, 0)
    host:initialise()
    host:addToUIManager()
    host:setAlwaysOnTop(true)
    function host:prerender() end
    function host:render()
        Markers.hostDrawnMs = OpRebirth.nowMs()
        safeRender()
    end
    function host:onMouseDown() return false end
    return host
end

function Markers.clear()
    Markers.host = nil
    Markers.handles = {}
    Markers.drag = nil
    Markers.hostDrawnMs = 0
end

if not Markers.registered and Events then
    Markers.registered = true
    Events.OnGameStart.Add(function()
        if Markers.host then return end
        local ok, host = pcall(makeHost)
        Markers.host = ok and host or nil
    end)
    Events.OnPostUIDraw.Add(function()
        if Markers.host and OpRebirth.nowMs() - Markers.hostDrawnMs < 200 then return end
        safeRender()
    end)
    if Events.OnMainMenuEnter then Events.OnMainMenuEnter.Add(Markers.clear) end
    if Events.OnDisconnect then Events.OnDisconnect.Add(Markers.clear) end
end

return Markers
