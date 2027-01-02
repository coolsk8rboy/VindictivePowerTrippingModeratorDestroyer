-- Plytz's Knox Airspace: tactical Air-Band Radio Scanner, ELT Direction Finder & Sky Market Console (client).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Shown while the player carries a switched-on radio (and has the HUD enabled in Options > Mods).
-- Compact strip displays nearest inbound traffic, 10-bar ELT crash-beacon foxhunt meter, and latest
-- transmission. Clicking [MARKET] (or right-clicking a radio) expands the Two-Way Air-Band Console:
-- live Sky Market structure (Competitive / Oligopoly / Monopoly / Price War), Fuel Index, Game Theory
-- faction tensions, LZ Class, and 1-click radio drop / fire-support orders with private & external cost.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("RadioHUD")
local Catalog = require "OpRebirth/Catalog"
local Visuals = require "OpRebirth/Visuals"

local RadioHUD = {
    lastLine = nil, lastColor = {0.75, 0.92, 1.0}, lastUntil = 0,
    market = nil, expanded = false,
}
OpRebirth.RadioHUD = RadioHUD

RadioHUD.WIDTH = 340
RadioHUD.HEIGHT = 68
RadioHUD.EXPANDED_HEIGHT = 334
RadioHUD.LINE_MS = 24000

local function enabled()
    return Visuals.option("radiohud", true) ~= false
end

--- Record the most recent air-band radio line so it stays readable on the scanner strip.
function RadioHUD.note(text, color)
    if not text or text == "" then return end
    local clean = tostring(text)
    if #clean > 48 then clean = string.sub(clean, 1, 45) .. "..." end
    RadioHUD.lastLine = clean
    RadioHUD.lastColor = color or {0.75, 0.92, 1.0}
    RadioHUD.lastUntil = OpRebirth.nowMs() + RadioHUD.LINE_MS
end

--- Ask the authority for a fresh Sky Market + LZ snapshot.
function RadioHUD.sync()
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, "market_sync", {})
    else
        local player = getSpecificPlayer and getSpecificPlayer(0)
        if player and OpRebirth.Market then RadioHUD.market = OpRebirth.Market.snapshot(player) end
        if OpRebirth.LZ then OpRebirth.LZ.publish() end
    end
end

--- Toggle the expanded Two-Way Air-Band Sky Market & LZ Request Console.
function RadioHUD.toggleMarket()
    RadioHUD.expanded = not RadioHUD.expanded
    if RadioHUD.expanded then RadioHUD.sync() end
    if RadioHUD.panel then
        RadioHUD.panel:setHeight(RadioHUD.expanded and RadioHUD.EXPANDED_HEIGHT or RadioHUD.HEIGHT)
    end
    RadioHUD.updateVisibility()
    return RadioHUD.expanded
end

--- Send a two-way Air-Band radio order for `serviceId` from `side`.
function RadioHUD.order(serviceId, side)
    local player = getSpecificPlayer and getSpecificPlayer(0)
    if not player then return false end
    if OpRebirth.Visuals and OpRebirth.Visuals.playAt then
        OpRebirth.Visuals.playAt("OpRebirth_RadioSquelch", player:getX(), player:getY(), 0.5, 40)
    end
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, "lz_order", {service = serviceId, side = side})
        return true
    end
    if OpRebirth.LZ then
        local key = OpRebirth.LZ.order(player, serviceId, side)
        if key and player.Say then pcall(function() player:Say(getText(key)) end) end
        RadioHUD.sync()
        return key == "UI_OpRebirth_LZ_Ordered"
    end
    return false
end

--- Send a two-way Air-Band faction fuel/supply aid call from the HUD.
function RadioHUD.aid(side, kind)
    local player = getSpecificPlayer and getSpecificPlayer(0)
    if not player then return false end
    if OpRebirth.Visuals and OpRebirth.Visuals.playAt then
        OpRebirth.Visuals.playAt("OpRebirth_RadioSquelch", player:getX(), player:getY(), 0.5, 40)
    end
    if type(isClient) == "function" and isClient() then
        sendClientCommand(OpRebirth.CHANNEL, "lz_aid", {side = side, kind = kind or "fuel"})
        return true
    end
    if OpRebirth.LZ then
        local key = OpRebirth.LZ.aid(player, side, kind or "fuel")
        if key and player.Say then pcall(function() player:Say(getText(key)) end) end
        RadioHUD.sync()
        return key == "UI_OpRebirth_LZ_AidInbound"
    end
    return false
end

OpRebirth.handlers.market = function(args)
    if args then RadioHUD.market = args end
end

--- Compute the current scanner snapshot for `player` (pure logic, also testable offline).
function RadioHUD.status(player)
    local Radio = OpRebirth.Radio
    if not (player and Radio and enabled() and Radio.listening(player)) then return nil end
    local px, py = player:getX(), player:getY()
    local out = {mode = "quiet", status = getText("UI_OpRebirth_HUD_Quiet"), bars = 0}

    -- 1. Nearest non-ambient aircraft within radio range
    local bestFl, bestD = nil, Radio.RANGE
    for _, fl in pairs(Visuals.flights) do
        local ev = Catalog.event(fl.event)
        if ev and not fl.ambient and not fl.wing and ev.silent ~= "none" then
            local d = OpRebirth.distance(px, py, fl.x, fl.y)
            if d <= bestD then bestFl, bestD = fl, d end
        end
    end
    if bestFl then
        local ev = Catalog.event(bestFl.event)
        local dir = Radio.compass(px, py, bestFl.x, bestFl.y)
        local name = bestFl.crew or (ev and getText("UI_OpRebirth_Marker_" .. ev.id)) or "?"
        if ev and (ev.hostile or ev.silent == "unknown") then name = getText("UI_OpRebirth_HUD_Unknown") end
        out.mode = (ev and ev.hostile) and "hostile" or "traffic"
        out.status = string.format("%s  %s  %dm", name, dir, math.floor(bestD))
        out.bars = math.max(1, math.min(10, math.floor((1 - bestD / Radio.RANGE) * 10 + 1)))
    else
        -- 2. Nearest active crash ELT beacon (foxhunt signal strength meter)
        local bestElt, eltD = nil, Radio.ELT_RANGE
        for _, elt in ipairs(Radio.elts or {}) do
            if not elt.found and (elt.left or 0) > 0 then
                local d = OpRebirth.distance(px, py, elt.x, elt.y)
                if d <= eltD then bestElt, eltD = elt, d end
            end
        end
        if bestElt then
            local dir = Radio.compass(px, py, bestElt.x, bestElt.y)
            local strength = OpRebirth.clamp(1 - eltD / Radio.ELT_RANGE, 0.05, 1)
            local bars = math.max(1, math.min(10, math.floor(strength * 10 + 0.5)))
            out.mode = "elt"
            out.bars = bars
            out.meter = string.rep("|", bars) .. string.rep(".", 10 - bars)
            out.status = string.format("ELT [%s] %s %dm", out.meter, dir, math.floor(eltD))
        end
    end

    if RadioHUD.lastLine and OpRebirth.nowMs() < RadioHUD.lastUntil then
        out.line = RadioHUD.lastLine
        out.lineColor = RadioHUD.lastColor
    end
    return out
end

local SHORT_SIDE = {military = "MIL", survivors = "SURV", raiders = "RAID"}
local ROMAN = {[1] = "I", [2] = "II", [3] = "III"}

--- Show the panel ONLY while the player carries a switched-on radio; hide it completely otherwise so
-- Java UIManager never hit-tests an invisible box over clicks, hovers or aiming.
function RadioHUD.updateVisibility()
    local panel = RadioHUD.panel
    if not panel then return false end
    local player = getSpecificPlayer and getSpecificPlayer(0)
    local st = player and not player:isDead() and RadioHUD.status(player)
    local show = st ~= nil
    panel.visibleNow = show
    if not show then panel.dragging = false end
    if panel.setVisible then
        local cur = panel.isVisible and panel:isVisible()
        if cur ~= show then panel:setVisible(show) end
    end
    return show
end

local function makePanel()
    if not ISUIElement then return nil end
    local core = getCore()
    local sw = core and core:getScreenWidth() or 1280
    -- Positioned below the top-of-screen inventory hover bar & clock; starts hidden until radio is on.
    local panel = ISUIElement:new(sw - RadioHUD.WIDTH - 24, 160, RadioHUD.WIDTH, RadioHUD.HEIGHT)
    panel:initialise()
    panel:addToUIManager()
    panel:setAlwaysOnTop(true)
    if panel.setVisible then panel:setVisible(false) end
    panel.visibleNow = false
    panel.dragging = false
    panel.rowHits = {}

    function panel:onRightMouseDown() return false end
    function panel:onMouseDown(x, y)
        if not self.visibleNow then return false end
        -- Top-right [MARKET] toggle button hit box
        if x >= self:getWidth() - 78 and x <= self:getWidth() - 6 and y >= 4 and y <= 22 then
            RadioHUD.toggleMarket()
            return true
        end
        -- Clickable radio order & faction aid rows when expanded
        if RadioHUD.expanded then
            for _, row in ipairs(self.rowHits or {}) do
                if y >= row.y1 and y <= row.y2 and (not row.x1 or (x >= row.x1 and x <= row.x2)) and row.available then
                    if row.aidKind then RadioHUD.aid(row.side, row.aidKind)
                    else RadioHUD.order(row.service, row.side) end
                    return true
                end
            end
        end
        self.dragging = true
        self.dragX, self.dragY = x, y
        return true
    end
    function panel:onMouseMove(dx, dy)
        if not self.dragging then return false end
        self:setX(self:getX() + dx)
        self:setY(self:getY() + dy)
        return true
    end
    function panel:onMouseMoveOutside(dx, dy) return self:onMouseMove(dx, dy) end
    function panel:onMouseUp() self.dragging = false return true end
    function panel:onMouseUpOutside() self.dragging = false end
    function panel:prerender() end
    function panel:render()
        local player = getSpecificPlayer and getSpecificPlayer(0)
        local st = player and not player:isDead() and RadioHUD.status(player)
        self.visibleNow = st ~= nil
        if not st then return end
        local wantH = RadioHUD.expanded and RadioHUD.EXPANDED_HEIGHT or RadioHUD.HEIGHT
        if self:getHeight() ~= wantH then self:setHeight(wantH) end
        local w, h = self:getWidth(), self:getHeight()
        self:drawRect(0, 0, w, h, 0.78, 0.04, 0.08, 0.06)
        self:drawRectBorder(0, 0, w, h, 0.85, 0.28, 0.55, 0.38)
        local dotR, dotG, dotB = 0.3, 0.85, 0.45
        if st.mode == "hostile" then dotR, dotG, dotB = 1.0, 0.25, 0.2
        elseif st.mode == "elt" then
            local blink = math.floor(OpRebirth.nowMs() / 350) % 2 == 0
            dotR, dotG, dotB = 1.0, blink and 0.55 or 0.25, 0.15
        elseif st.mode == "traffic" then dotR, dotG, dotB = 0.95, 0.85, 0.3 end
        self:drawRect(8, 8, 8, 8, 0.95, dotR, dotG, dotB)

        -- [MARKET] toggle button
        local bx = w - 76
        self:drawRect(bx, 4, 70, 18, 0.85, 0.12, 0.26, 0.18)
        self:drawRectBorder(bx, 4, 70, 18, 0.9, 0.35, 0.75, 0.50)

        local tm = getTextManager()
        if not tm then return end
        local ox, oy = self:getX(), self:getY()
        tm:DrawString(UIFont.Small, ox + 22, oy + 5, getText("UI_OpRebirth_HUD_Title"), 0.65, 0.92, 0.72, 0.95)
        tm:DrawString(UIFont.Small, ox + bx + 8, oy + 5, RadioHUD.expanded and "[CLOSE]" or "[MARKET]", 0.82, 0.98, 0.85, 0.95)
        tm:DrawString(UIFont.Small, ox + 10, oy + 25, st.status, dotR, dotG, dotB, 0.95)
        if st.line then
            local c = st.lineColor or {0.8, 0.9, 1.0}
            tm:DrawString(UIFont.Small, ox + 10, oy + 45, st.line, c[1], c[2], c[3], 0.9)
        end

        self.rowHits = {}
        if not RadioHUD.expanded then return end
        local mk = RadioHUD.market
        if not mk then
            RadioHUD.sync()
            tm:DrawString(UIFont.Small, ox + 10, oy + 76, getText("UI_OpRebirth_Market_Syncing"), 0.75, 0.85, 0.75, 0.9)
            return
        end

        -- Divider
        self:drawRect(6, 68, w - 12, 1, 0.6, 0.30, 0.58, 0.40)

        -- Market structure & Fuel index header
        local stKey = "UI_OpRebirth_Market_" .. tostring(mk.structure or "competitive")
        local badge = getText(stKey)
        local br, bg, bb = 0.45, 0.92, 0.55
        if mk.structure == "monopoly" then br, bg, bb = 1.0, 0.35, 0.25
        elseif mk.structure == "pricewar" then br, bg, bb = 0.35, 0.85, 1.0
        elseif mk.structure == "oligopoly" then br, bg, bb = 0.96, 0.82, 0.30 end
        local lzTxt = mk.lz and ("LZ: Class " .. (ROMAN[mk.lz.class] or tostring(mk.lz.class))) or getText("UI_OpRebirth_LZ_ShortNone")
        tm:DrawString(UIFont.Small, ox + 10, oy + 74,
            string.format("%s | Fuel %.1fx | %s", badge, mk.fuelIndex or 1.0, lzTxt), br, bg, bb, 0.95)

        -- Faction Fuel & Fleet reserves line
        local facs = mk.factions or {}
        local mf = facs.military or {}
        local sf = facs.survivors or {}
        local rf = facs.raiders or {}
        tm:DrawString(UIFont.Small, ox + 10, oy + 93,
            string.format("Fuel  MIL:%d%%(%d)  SURV:%d%%(%d)  RAID:%d%%(%d)",
                mf.fuel or 0, mf.fleet or 0, sf.fuel or 0, sf.fleet or 0, rf.fuel or 0, rf.fleet or 0),
            0.78, 0.90, 0.82, 0.92)

        -- Game-Theory faction relations summary line
        local rels = mk.relations or {}
        local mr = rels["military:raiders"] and rels["military:raiders"].posture or "truce"
        local sr = rels["raiders:survivors"] and rels["raiders:survivors"].posture or "truce"
        local ms = rels["military:survivors"] and rels["military:survivors"].posture or "truce"
        tm:DrawString(UIFont.Small, ox + 10, oy + 111,
            string.format("M-R:%s  S-R:%s  M-S:%s", string.upper(mr), string.upper(sr), string.upper(ms)),
            0.72, 0.82, 0.78, 0.88)

        -- Clickable Air-Band Radio Service Rows
        local ry = 132
        for _, srv in ipairs(Catalog.LZ.services) do
            local q = mk.quotes and mk.quotes[srv.id]
            local avail = q and q.available == true
            local rbg = avail and 0.14 or 0.08
            self:drawRect(8, ry, w - 16, 22, 0.72, rbg, avail and 0.22 or 0.09, avail and 0.16 or 0.09)
            self:drawRectBorder(8, ry, w - 16, 22, 0.55, avail and 0.35 or 0.22, avail and 0.65 or 0.24, avail and 0.42 or 0.24)
            local label = getText("UI_OpRebirth_Srv_" .. srv.id)
            local right
            local tr, tg, tb = 0.55, 0.58, 0.56
            if avail then
                tr, tg, tb = 0.88, 0.96, 0.88
                local risk = (q.ripoffChance or 0) >= 15 and " !" or ""
                right = string.format("%s  %d Fuel%s", SHORT_SIDE[q.side] or "?", q.fuelCost or 1, risk)
            elseif q and q.shutdown then
                right = getText("UI_OpRebirth_Market_collapsed")
            else
                right = string.format("Need Class %s", ROMAN[srv.minClass] or tostring(srv.minClass))
            end
            tm:DrawString(UIFont.Small, ox + 14, oy + ry + 3, label, tr, tg, tb, 0.95)
            tm:DrawString(UIFont.Small, ox + w - 112, oy + ry + 3, right,
                          avail and 0.96 or 0.58, avail and 0.86 or 0.55, avail and 0.45 or 0.55, 0.95)
            self.rowHits[#self.rowHits + 1] = {y1 = ry, y2 = ry + 22, service = srv.id, side = q and q.side, available = avail}
            ry = ry + 26
        end

        -- Two-button Faction Aid row (works even when a faction is GROUNDED on fuel!)
        if OpRebirth.setting("LZRefuelAid") ~= false then
            local hasLZ = mk.lz ~= nil
            local bw = math.floor((w - 22) / 2)
            local ay = ry + 6
            for idx, side in ipairs({"survivors", "military"}) do
                local bx0 = 8 + (idx - 1) * (bw + 6)
                self:drawRect(bx0, ay, bw, 22, 0.78, hasLZ and 0.12 or 0.08, hasLZ and 0.24 or 0.09, hasLZ and 0.28 or 0.10)
                self:drawRectBorder(bx0, ay, bw, 22, 0.7, hasLZ and 0.30 or 0.22, hasLZ and 0.78 or 0.24, hasLZ and 0.82 or 0.26)
                local txt = side == "survivors" and getText("UI_OpRebirth_HUD_AidSurv") or getText("UI_OpRebirth_HUD_AidMil")
                tm:DrawString(UIFont.Small, ox + bx0 + 8, oy + ay + 3, txt,
                              hasLZ and 0.72 or 0.50, hasLZ and 0.96 or 0.52, hasLZ and 0.98 or 0.54, 0.95)
                self.rowHits[#self.rowHits + 1] = {
                    x1 = bx0, x2 = bx0 + bw, y1 = ay, y2 = ay + 22,
                    side = side, aidKind = "fuel", available = hasLZ,
                }
            end
        end
    end
    return panel
end
RadioHUD.makePanel = makePanel

--- Reset panel & cached market snapshot when leaving a world / returning to main menu.
function RadioHUD.clear()
    RadioHUD.panel = nil
    RadioHUD.market = nil
    RadioHUD.expanded = false
    RadioHUD.lastLine = nil
    RadioHUD.lastUntil = 0
end

if not RadioHUD.registered and Events then
    RadioHUD.registered = true
    local visTick = 0
    Events.OnGameStart.Add(function()
        if RadioHUD.panel then return end
        local ok, p = pcall(makePanel)
        RadioHUD.panel = ok and p or nil
        pcall(RadioHUD.updateVisibility)
    end)
    if Events.OnMainMenuEnter then Events.OnMainMenuEnter.Add(RadioHUD.clear) end
    if Events.OnDisconnect then Events.OnDisconnect.Add(RadioHUD.clear) end
    Events.OnTick.Add(function()
        if not RadioHUD.panel then return end
        visTick = visTick + 1
        if visTick < 15 then return end
        visTick = 0
        pcall(RadioHUD.updateVisibility)
    end)
end

return RadioHUD
