-- Plytz's Knox Airspace: world-space visual effects (clients, and single player).
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Draws ground shadows with spinning rotor blur, volumetric night searchlight cones, tracer streaks,
-- damage smoke and fire trails, falling bomb streaks, explosion shockwaves, hull-hit sparks, water
-- drop cascades, containment mist puffs, rotor-wash dust and base-mod descending parachutes.
-- Works in both single player and multiplayer without requiring the optional 3D add-on.

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("SkyFX")
local Catalog = require "OpRebirth/Catalog"
local Visuals = require "OpRebirth/Visuals"

local SkyFX = {
    tracers = {},
    particles = {},
    bombs = {},
    wrecks = {},
    lzs = {},
    noFlyZones = {},
    shake = 0,
    shakeX = 0,
    shakeY = 0,
    smokeClock = 0,
    washClock = 0,
    wreckClock = 0,
    trailClock = 0,
}
OpRebirth.SkyFX = SkyFX

SkyFX.MAX_PARTICLES = 180
SkyFX.MAX_TRACERS = 48
SkyFX.SHADOW_RANGE = 95    -- tiles from player where aircraft shadows & cones draw
SkyFX.WRECK_SECONDS = 180  -- crash smoke column persists on client this long

local textures = {}
local function tex(name)
    if textures[name] == nil then
        local ok, t = pcall(getTexture, "media/textures/OpRebirth/" .. name .. ".png")
        textures[name] = (ok and t) or false
    end
    return textures[name] or nil
end

local function enabled()
    return Visuals.option("skyfx", true) ~= false
end

local function inViewpoint3D()
    return OpRebirth.Markers and OpRebirth.Markers.viewpoint3D and OpRebirth.Markers.viewpoint3D()
end

--- Project world coordinates (wx, wy, wz) to screen pixels, including any active shockwave shake.
function SkyFX.project(wx, wy, wz)
    if type(isoToScreenX) ~= "function" or type(isoToScreenY) ~= "function" then return nil, nil end
    local ok, sx, sy = pcall(function()
        return isoToScreenX(0, wx, wy, wz or 0), isoToScreenY(0, wx, wy, wz or 0)
    end)
    if not ok or not sx or not sy then return nil, nil end
    return sx + SkyFX.shakeX, sy + SkyFX.shakeY
end

--- Current camera zoom scale (1.0 at default zoom; larger when zoomed in).
function SkyFX.zoomScale()
    local zoom = 1
    pcall(function() zoom = getCore():getZoom(0) end)
    if not zoom or zoom <= 0.05 then zoom = 1 end
    return 1 / zoom
end

--- Trigger a brief screen micro-shake (intensity in pixels, decays quickly).
function SkyFX.addShake(amount)
    SkyFX.shake = math.min(14, math.max(SkyFX.shake, tonumber(amount) or 0))
end

local function addParticle(p)
    if #SkyFX.particles >= SkyFX.MAX_PARTICLES then table.remove(SkyFX.particles, 1) end
    SkyFX.particles[#SkyFX.particles + 1] = p
end

--- Spawn a glowing tracer streak from aircraft sky position to ground impact.
function SkyFX.addTracer(ax, ay, az, gx, gy, color, width)
    if #SkyFX.tracers >= SkyFX.MAX_TRACERS then table.remove(SkyFX.tracers, 1) end
    local dur = ZombRandFloat(0.16, 0.28)
    SkyFX.tracers[#SkyFX.tracers + 1] = {
        ax = ax, ay = ay, az = math.min(az or 18, 22),
        gx = gx, gy = gy, t = 0, dur = dur,
        r = color and color[1] or 1.0, g = color and color[2] or 0.78, b = color and color[3] or 0.3,
        w = width or 2, impacted = false,
    }
end

--- Spawn a volley of tracer streaks toward (gx, gy).
function SkyFX.volleyFX(args)
    if not enabled() then return 0 end
    local count = args.heavy and 6 or 3
    local spread = math.min(args.range or 10, 12) * 0.45
    local ax = args.ax or (args.x + 12)
    local ay = args.ay or (args.y - 12)
    local az = math.min(args.az or 16, 20)
    local color = args.heavy and {1.0, 0.92, 0.55} or {1.0, 0.72, 0.25}
    for _ = 1, count do
        SkyFX.addTracer(ax, ay, az, args.x + ZombRandFloat(-spread, spread),
                        args.y + ZombRandFloat(-spread, spread), color, args.heavy and 3 or 2)
    end
    return count
end

--- Spawn bright hull-hit sparks when a player's bullet strikes an aircraft.
function SkyFX.hitSpark(x, y, z)
    if not enabled() then return 0 end
    local wz = math.min(z or 12, 18)
    addParticle({kind = "flash", x = x, y = y, z = wz, vx = 0, vy = 0, vz = 0,
                 size = 36, grow = 28, left = 0.22, total = 0.22, r = 1.0, g = 0.92, b = 0.55, a = 0.95})
    for _ = 1, 4 do
        addParticle({kind = "smoke", x = x + ZombRandFloat(-0.6, 0.6), y = y + ZombRandFloat(-0.6, 0.6), z = wz,
                     vx = ZombRandFloat(-2, 2), vy = ZombRandFloat(-2, 2), vz = ZombRandFloat(-0.5, 1.2),
                     size = 16, grow = 22, left = 0.9, total = 0.9, r = 0.45, g = 0.45, b = 0.45, a = 0.6})
    end
    return 1
end

--- Spawn a visible blast shockwave + smoke fireball at (x, y).
function SkyFX.blastFX(x, y, radius)
    if not enabled() then return 0 end
    local r = radius or 5
    addParticle({kind = "flash", x = x, y = y, z = 0.6, vx = 0, vy = 0, vz = 0,
                 size = r * 14, grow = r * 42, left = 0.35, total = 0.35, r = 1.0, g = 0.72, b = 0.25, a = 0.95})
    for _ = 1, 8 do
        local a = ZombRandFloat(0, math.pi * 2)
        local spd = ZombRandFloat(1.5, 4.5)
        addParticle({kind = "smoke", x = x + math.cos(a), y = y + math.sin(a), z = 0.4,
                     vx = math.cos(a) * spd, vy = math.sin(a) * spd, vz = ZombRandFloat(1.8, 4.0),
                     size = 28, grow = 36, left = 2.4, total = 2.4, r = 0.22, g = 0.2, b = 0.18, a = 0.78})
    end
    local player = getSpecificPlayer and getSpecificPlayer(0)
    if player then
        local d = OpRebirth.distance(player:getX(), player:getY(), x, y)
        if d < 90 then SkyFX.addShake(OpRebirth.clamp((1 - d / 90) * 10, 2, 10)) end
    end
    return 1
end

--- Register a persistent rising smoke column over a recent crash site.
function SkyFX.crashSmoke(x, y)
    SkyFX.wrecks[#SkyFX.wrecks + 1] = {x = x, y = y, left = SkyFX.WRECK_SECONDS}
    SkyFX.blastFX(x, y, 7)
end

--- Spawn a diving falling-bomb visual streak timed to `delay` seconds.
function SkyFX.bombStreak(x, y, delay)
    if not enabled() then return end
    SkyFX.bombs[#SkyFX.bombs + 1] = {x = x, y = y, left = delay or 1.4, total = delay or 1.4}
end

--- Spawn falling blue-white water torrent plumes along a water bomber's drop strip.
function SkyFX.waterDropFX(args)
    if not enabled() then return 0 end
    local dx, dy = args.dx or 1, args.dy or 0
    local px, py = -dy, dx
    local len = args.length or 28
    local wid = args.width or 5
    for k = 1, 22 do
        local along = ((k - 11.5) / 11) * (len * 0.5)
        local across = ZombRandFloat(-wid * 0.45, wid * 0.45)
        addParticle({kind = "smoke", x = args.x + dx * along + px * across, y = args.y + dy * along + py * across,
                     z = ZombRandFloat(2.5, 6.0), vx = dx * 2, vy = dy * 2, vz = -4.2,
                     size = 26, grow = 34, left = 1.6, total = 1.6, r = 0.72, g = 0.88, b = 1.0, a = 0.7})
    end
    return 22
end

--- Spawn lingering pale-green containment mist clouds along a sprayer's strip.
function SkyFX.sprayMistFX(args)
    if not enabled() then return 0 end
    local dx, dy = args.dx or 1, args.dy or 0
    local plumes = args.plumes or 8
    local spacing = args.spacing or 7
    for k = 1, plumes do
        local along = (k - (plumes + 1) / 2) * spacing
        local cx, cy = args.x + dx * along, args.y + dy * along
        for _ = 1, 3 do
            addParticle({kind = "smoke", x = cx + ZombRandFloat(-2.5, 2.5), y = cy + ZombRandFloat(-2.5, 2.5),
                         z = ZombRandFloat(0.2, 1.5), vx = ZombRandFloat(-0.3, 0.5), vy = ZombRandFloat(-0.4, 0.3), vz = 0.15,
                         size = 44, grow = 22, left = math.min(args.seconds or 22, 22), total = math.min(args.seconds or 22, 22),
                         r = 0.72, g = 0.92, b = 0.55, a = 0.34})
        end
    end
    return plumes * 3
end

--- Burst bright incandescent countermeasure decoy flares behind a dogfighting aircraft!
function SkyFX.decoyFlares(args)
    if not enabled() or not args or not args.x then return 0 end
    local dx, dy = args.dx or 1, args.dy or 0
    local px, py = -dy, dx
    local wz = math.min(args.z or 18, 22)
    for k = 1, 5 do
        local side = (k % 2 == 0) and 1 or -1
        addParticle({kind = "flash", x = args.x - dx * k * 1.1 + px * side * 0.8, y = args.y - dy * k * 1.1 + py * side * 0.8,
                     z = wz, vx = -dx * 3 + px * side * 3.5, vy = -dy * 3 + py * side * 3.5, vz = -3.8,
                     size = 24, grow = 10, left = 1.6, total = 1.6, r = 1.0, g = 0.94, b = 0.65, a = 0.95})
        addParticle({kind = "smoke", x = args.x - dx * k * 1.2, y = args.y - dy * k * 1.2,
                     z = wz, vx = px * side * 2.0, vy = py * side * 2.0, vz = -1.6,
                     size = 18, grow = 26, left = 2.6, total = 2.6, r = 0.92, g = 0.92, b = 0.90, a = 0.55})
    end
    return 5
end

OpRebirth.handlers.flares = function(args) SkyFX.decoyFlares(args) end
OpRebirth.handlers.lzs = function(args) SkyFX.lzs = (args and args.list) or {} end
OpRebirth.handlers.nofly = function(args) SkyFX.noFlyZones = (args and args.list) or {} end

--- Advance tracers, falling bombs, particles, crash smoke columns and screen shake.
function SkyFX.step(dt)
    if SkyFX.shake > 0 then
        SkyFX.shake = math.max(0, SkyFX.shake - dt * 18)
        SkyFX.shakeX = ZombRandFloat(-SkyFX.shake, SkyFX.shake)
        SkyFX.shakeY = ZombRandFloat(-SkyFX.shake, SkyFX.shake)
    else
        SkyFX.shakeX, SkyFX.shakeY = 0, 0
    end

    if #SkyFX.tracers > 0 then
        local keep = {}
        for _, tr in ipairs(SkyFX.tracers) do
            tr.t = tr.t + dt
            if tr.t < tr.dur then
                keep[#keep + 1] = tr
            elseif not tr.impacted then
                tr.impacted = true
                addParticle({kind = "flash", x = tr.gx, y = tr.gy, z = 0.2, vx = 0, vy = 0, vz = 0,
                             size = 18, grow = 14, left = 0.14, total = 0.14, r = 1.0, g = 0.8, b = 0.35, a = 0.9})
                addParticle({kind = "smoke", x = tr.gx, y = tr.gy, z = 0.2, vx = ZombRandFloat(-0.6, 0.6),
                             vy = ZombRandFloat(-0.6, 0.6), vz = 0.9, size = 14, grow = 18,
                             left = 0.75, total = 0.75, r = 0.68, g = 0.65, b = 0.58, a = 0.45})
            end
        end
        SkyFX.tracers = keep
    end

    if #SkyFX.bombs > 0 then
        local keep = {}
        for _, b in ipairs(SkyFX.bombs) do
            b.left = b.left - dt
            if b.left > 0 then keep[#keep + 1] = b end
        end
        SkyFX.bombs = keep
    end

    if #SkyFX.particles > 0 then
        local keep = {}
        for _, p in ipairs(SkyFX.particles) do
            p.left = p.left - dt
            if p.left > 0 then
                p.x = p.x + (p.vx or 0) * dt
                p.y = p.y + (p.vy or 0) * dt
                p.z = math.max(0, (p.z or 0) + (p.vz or 0) * dt)
                keep[#keep + 1] = p
            end
        end
        SkyFX.particles = keep
    end

    -- Emit smoke/fire trails from smoking, damaged or falling flights + rotor wash dust from low hovers
    local player = getSpecificPlayer and getSpecificPlayer(0)
    if player and not player:isDead() then
        local px, py = player:getX(), player:getY()
        SkyFX.smokeClock = SkyFX.smokeClock - dt
        if SkyFX.smokeClock <= 0 then
            SkyFX.smokeClock = 0.14
            if enabled() then
                for _, fl in pairs(Visuals.flights) do
                    if not fl.ambient and (fl.failing or fl.damaged or fl.state == "falling")
                       and OpRebirth.distance(px, py, fl.x, fl.y) < SkyFX.SHADOW_RANGE then
                        local wz = math.min(fl.z or 14, 18)
                        local dark = (fl.failing or fl.state == "falling") and 0.16 or 0.45
                        addParticle({kind = "smoke", x = fl.x, y = fl.y, z = wz,
                                     vx = -(fl.vx or 0) * 0.08 + ZombRandFloat(-0.6, 0.6),
                                     vy = -(fl.vy or 0) * 0.08 + ZombRandFloat(-0.6, 0.6), vz = 0.4,
                                     size = 24, grow = 36, left = 2.2, total = 2.2, r = dark, g = dark, b = dark, a = 0.72})
                        if fl.state == "falling" then
                            addParticle({kind = "flash", x = fl.x, y = fl.y, z = wz, vx = 0, vy = 0, vz = 0.3,
                                         size = 22, grow = 12, left = 0.25, total = 0.25, r = 1.0, g = 0.48, b = 0.12, a = 0.85})
                        end
                    end
                end
            end
        end

        SkyFX.trailClock = (SkyFX.trailClock or 0) - dt
        if SkyFX.trailClock <= 0 then
            SkyFX.trailClock = 0.16
            if enabled() then
                for _, fl in pairs(Visuals.flights) do
                    local craft = Catalog.aircraft(fl.aircraft)
                    if craft and craft.jet and not fl.ambient
                       and OpRebirth.distance(px, py, fl.x, fl.y) < SkyFX.SHADOW_RANGE * 1.4 then
                        local dx, dy = fl.dx or 1, fl.dy or 0
                        local wx, wy = -dy * 1.4, dx * 1.4
                        local wz = math.min(fl.z or 20, 22)
                        for _, s in ipairs({-1, 1}) do
                            addParticle({kind = "smoke", x = fl.x + wx * s, y = fl.y + wy * s, z = wz,
                                         vx = 0, vy = 0, vz = 0, size = 14, grow = 28,
                                         left = 3.2, total = 3.2, r = 0.94, g = 0.96, b = 1.0, a = 0.36})
                        end
                    end
                end
            end
        end

        SkyFX.washClock = SkyFX.washClock - dt
        if SkyFX.washClock <= 0 then
            SkyFX.washClock = 0.22
            if enabled() then
                for _, fl in pairs(Visuals.flights) do
                    local craft = Catalog.aircraft(fl.aircraft)
                    if craft and not craft.jet and not fl.ambient and (fl.z or 99) < 10
                       and OpRebirth.distance(px, py, fl.x, fl.y) < SkyFX.SHADOW_RANGE then
                        local a = ZombRandFloat(0, math.pi * 2)
                        addParticle({kind = "smoke", x = fl.x + math.cos(a) * 1.5, y = fl.y + math.sin(a) * 1.5, z = 0.1,
                                     vx = math.cos(a) * 4.5, vy = math.sin(a) * 4.5, vz = 0.35,
                                     size = 18, grow = 28, left = 0.9, total = 0.9, r = 0.76, g = 0.72, b = 0.62, a = 0.34})
                    end
                end
            end
        end

        if #SkyFX.wrecks > 0 then
            SkyFX.wreckClock = SkyFX.wreckClock - dt
            local emit = SkyFX.wreckClock <= 0
            if emit then SkyFX.wreckClock = 0.55 end
            local canEmit = emit and enabled()
            local keep = {}
            for _, w in ipairs(SkyFX.wrecks) do
                w.left = w.left - dt
                if w.left > 0 then
                    if canEmit and OpRebirth.distance(px, py, w.x, w.y) < SkyFX.SHADOW_RANGE then
                        addParticle({kind = "smoke", x = w.x + ZombRandFloat(-0.8, 0.8), y = w.y + ZombRandFloat(-0.8, 0.8),
                                     z = 0.6, vx = 0.45, vy = -0.25, vz = 1.6, size = 24, grow = 42,
                                     left = 3.2, total = 3.2, r = 0.18, g = 0.17, b = 0.16, a = 0.55})
                    end
                    keep[#keep + 1] = w
                end
            end
            SkyFX.wrecks = keep
        end
    end
end

--- Project a world-space oriented rectangle onto isometric screen coordinates and draw `texture`.
local function drawGroundQuad(canvas, texture, cx, cy, dx, dy, halfL, halfW, r, g, b, a)
    if not (canvas and texture) then return false end
    local px, py = -dy, dx
    local tlx, tly = SkyFX.project(cx - dx * halfL - px * halfW, cy - dy * halfL - py * halfW, 0)
    local trx, try = SkyFX.project(cx + dx * halfL - px * halfW, cy + dy * halfL - py * halfW, 0)
    local brx, bry = SkyFX.project(cx + dx * halfL + px * halfW, cy + dy * halfL + py * halfW, 0)
    local blx, bly = SkyFX.project(cx - dx * halfL + px * halfW, cy - dy * halfL + py * halfW, 0)
    if not (tlx and trx and brx and blx) then return false end
    pcall(function() canvas:drawTextureAllPoint(texture, tlx, tly, trx, try, brx, bry, blx, bly, r, g, b, a) end)
    return true
end

--- Render all world-space visual effects onto `canvas`.
function SkyFX.render(canvas)
    if not enabled() or inViewpoint3D() or not canvas then return end
    local Effects = OpRebirth.Effects
    if #SkyFX.lzs == 0 and #SkyFX.tracers == 0 and #SkyFX.particles == 0 and #SkyFX.bombs == 0
       and OpRebirth.isEmpty(Visuals.flights) and not (Effects and not OpRebirth.isEmpty(Effects.chutes)) then
        return
    end
    local player = getSpecificPlayer and getSpecificPlayer(0)
    if not player or player:isDead() then return end
    local px, py = player:getX(), player:getY()
    local scale = SkyFX.zoomScale()
    local now = OpRebirth.nowMs()

    -- Shadow darkness softens at night or in thick fog
    local hour = OpRebirth.hourOfDay and OpRebirth.hourOfDay() or 12
    local nightDim = (hour >= 20 or hour < 6) and 0.45 or 1.0
    local fog = 0
    pcall(function() fog = getClimateManager():getFogIntensity() or 0 end)
    local shadowVis = nightDim * (1 - fog * 0.65)

    -- 0. Player Class I / II / III Landing Zones (ground markings & Class III night perimeter beacons)
    local flashSprite = tex("fx_flash")
    local isNight = (hour >= 20 or hour < 6)
    for _, lz in ipairs(SkyFX.lzs or {}) do
        if OpRebirth.distance(px, py, lz.x, lz.y) < SkyFX.SHADOW_RANGE then
            local cls = lz.class or 1
            local r = (cls == 1 and 2.5) or (cls == 2 and 3.4) or 4.0
            local c1x, c1y = SkyFX.project(lz.x - r, lz.y - r, 0)
            local c2x, c2y = SkyFX.project(lz.x + r, lz.y - r, 0)
            local c3x, c3y = SkyFX.project(lz.x + r, lz.y + r, 0)
            local c4x, c4y = SkyFX.project(lz.x - r, lz.y + r, 0)
            if c1x and c2x and c3x and c4x then
                local cr, cg, cb, ca = 0.85, 0.85, 0.72, 0.55
                if cls == 2 then cr, cg, cb, ca = 0.95, 0.82, 0.25, 0.85
                elseif cls >= 3 then cr, cg, cb, ca = 0.30, 0.95, 0.78, 0.92 end
                pcall(function()
                    canvas:drawLine2(c1x, c1y, c2x, c2y, ca, cr, cg, cb)
                    canvas:drawLine2(c2x, c2y, c3x, c3y, ca, cr, cg, cb)
                    canvas:drawLine2(c3x, c3y, c4x, c4y, ca, cr, cg, cb)
                    canvas:drawLine2(c4x, c4y, c1x, c1y, ca, cr, cg, cb)
                    -- Ground "H" helipad emblem
                    local hr = r * 0.45
                    local hl1x, hl1y = SkyFX.project(lz.x - hr, lz.y - hr, 0)
                    local hl2x, hl2y = SkyFX.project(lz.x - hr, lz.y + hr, 0)
                    local hr1x, hr1y = SkyFX.project(lz.x + hr, lz.y - hr, 0)
                    local hr2x, hr2y = SkyFX.project(lz.x + hr, lz.y + hr, 0)
                    local hm1x, hm1y = SkyFX.project(lz.x - hr, lz.y, 0)
                    local hm2x, hm2y = SkyFX.project(lz.x + hr, lz.y, 0)
                    if hl1x and hr2x then
                        canvas:drawLine2(hl1x, hl1y, hl2x, hl2y, ca, cr, cg, cb)
                        canvas:drawLine2(hr1x, hr1y, hr2x, hr2y, ca, cr, cg, cb)
                        canvas:drawLine2(hm1x, hm1y, hm2x, hm2y, ca, cr, cg, cb)
                    end
                    -- Class III pulsing night perimeter landing beacons
                    if cls >= 3 and lz.lights and flashSprite then
                        local pulse = 0.55 + 0.4 * math.sin(now / 260)
                        local bsz = (isNight and 26 or 14) * scale
                        for _, pt in ipairs({{c1x, c1y}, {c2x, c2y}, {c3x, c3y}, {c4x, c4y}}) do
                            canvas:drawTextureScaled(flashSprite, pt[1] - bsz * 0.5, pt[2] - bsz * 0.5, bsz, bsz,
                                                     pulse, 0.35, 1.0, 0.72)
                        end
                    end
                end)
            end
        end
    end

    -- 1. Aircraft ground shadows + spinning rotor blur + volumetric night searchlight cones
    local heliTex = tex("fx_shadow_heli")
    local jetTex = tex("fx_shadow_jet")
    local rotorTex = tex("fx_rotor_blur")
    local coneTex = tex("fx_beam_cone")
    for _, fl in pairs(Visuals.flights) do
        if not fl.ambient and OpRebirth.distance(px, py, fl.x, fl.y) < SkyFX.SHADOW_RANGE then
            local craft = Catalog.aircraft(fl.aircraft)
            local alt = fl.z or 25
            local off = math.min(alt * 0.22, 12)
            local sx, sy = fl.x + off, fl.y + off * 0.6
            local dx, dy = fl.dx or 1, fl.dy or 0
            local len = math.sqrt(dx * dx + dy * dy)
            if len > 0.01 then dx, dy = dx / len, dy / len else dx, dy = 1, 0 end
            local alpha = OpRebirth.clamp((0.52 - alt * 0.0025) * shadowVis, 0.08, 0.52)
            local bankCos = math.max(0.35, math.abs(math.cos(fl.bank or 0)))
            local pitchScale = 1 - math.min(0.28, math.abs(fl.pitch or 0) * 0.5)
            if craft and craft.jet then
                drawGroundQuad(canvas, jetTex, sx, sy, dx, dy, 10.5 * pitchScale, 9.5 * bankCos, 0, 0, 0, alpha)
            else
                local size = 7.2 + math.min(alt, 60) * 0.035
                drawGroundQuad(canvas, heliTex, sx, sy, dx, dy, size * pitchScale, size * 0.55 * bankCos, 0, 0, 0, alpha)
                local rot = (now * 0.022 + fl.id) % (math.pi * 2)
                drawGroundQuad(canvas, rotorTex, sx + dx * 0.8, sy + dy * 0.8,
                               math.cos(rot), math.sin(rot), size * 0.92, size * 0.92, 0, 0, 0, alpha * 0.85)
            end

            -- Blinking red/green anti-collision wingtip navigation strobes at night
            if isNight and flashSprite then
                local strobe = ((now + fl.id * 173) % 1100) < 150
                if strobe then
                    local wx, wy = -dy * 2.2, dx * 2.2
                    local wz = math.min(alt * 0.55, 18)
                    local lx, ly = SkyFX.project(fl.x - wx, fl.y - wy, wz)
                    local rx, ry = SkyFX.project(fl.x + wx, fl.y + wy, wz)
                    local ssz = 18 * scale
                    if lx then pcall(function() canvas:drawTextureScaled(flashSprite, lx - ssz * 0.5, ly - ssz * 0.5, ssz, ssz, 0.9, 1.0, 0.2, 0.15) end) end
                    if rx then pcall(function() canvas:drawTextureScaled(flashSprite, rx - ssz * 0.5, ry - ssz * 0.5, ssz, ssz, 0.9, 0.2, 1.0, 0.35) end) end
                end
            end

            -- Volumetric night searchlight cone from helicopter down to ground light pool
            if fl.bx and fl.by and coneTex then
                local ax, ay = SkyFX.project(fl.x, fl.y, math.min(alt * 0.55, 16))
                local gx, gy = SkyFX.project(fl.bx, fl.by, 0)
                if ax and gx then
                    local vx, vy = gx - ax, gy - ay
                    local vlen = math.sqrt(vx * vx + vy * vy)
                    if vlen > 6 then
                        local ux, uy = -vy / vlen, vx / vlen
                        local topW = 10 * scale
                        local botW = (fl.beamLock and 76 or 62) * scale
                        local pulse = fl.beamLock and (0.28 + 0.1 * math.sin(now / 110)) or 0.20
                        local cr, cg, cb = 1.0, fl.beamLock and 0.90 or 0.96, fl.beamLock and 0.62 or 0.82
                        pcall(function()
                            canvas:drawTextureAllPoint(coneTex,
                                ax - ux * topW, ay - uy * topW,
                                ax + ux * topW, ay + uy * topW,
                                gx + ux * botW, gy + uy * botW,
                                gx - ux * botW, gy - uy * botW,
                                cr, cg, cb, pulse)
                        end)
                    end
                end
            end
        end
    end

    -- 2. Base-mod descending parachutes (shown when optional 3D renderer is off)
    local chuteTex = tex("fx_chute")
    local Effects = OpRebirth.Effects
    if chuteTex and Effects and not Visuals.renderer() then
        for _, chute in pairs(Effects.chutes or {}) do
            if OpRebirth.distance(px, py, chute.x, chute.y) < SkyFX.SHADOW_RANGE then
                local gx, gy = SkyFX.project(chute.x, chute.y, 0)
                local sx, sy = SkyFX.project(chute.x - (chute.tx or 0) * 2.5, chute.y, math.min((chute.z or 0) * 0.65, 18))
                if gx then
                    local sw = 26 * scale
                    pcall(function() canvas:drawTextureScaled(tex("fx_smoke"), gx - sw * 0.5, gy - sw * 0.25, sw, sw * 0.5, 0.28, 0, 0, 0) end)
                end
                if sx then
                    local sz = 54 * scale
                    pcall(function() canvas:drawTextureScaled(chuteTex, sx - sz * 0.5, sy - sz * 0.8, sz, sz, 0.95, 1, 1, 1) end)
                end
            end
        end
    end

    -- 3. Falling bomb streaks
    for _, b in ipairs(SkyFX.bombs) do
        local frac = 1 - b.left / math.max(b.total, 0.01)
        local zHead = math.max(0.2, (1 - frac) * 16)
        local zTail = math.min(18, zHead + 3.2)
        local hx, hy = SkyFX.project(b.x, b.y, zHead)
        local tx, ty = SkyFX.project(b.x - 1.5, b.y - 1.5, zTail)
        if hx and tx then
            pcall(function() canvas:drawLine2(tx, ty, hx, hy, 0.85, 1.0, 0.78, 0.35) end)
        end
    end

    -- 4. Tracer fire streaks
    for _, tr in ipairs(SkyFX.tracers) do
        local f1 = math.min(1, tr.t / tr.dur)
        local f0 = math.max(0, f1 - 0.38)
        local x0, y0, z0 = tr.ax + (tr.gx - tr.ax) * f0, tr.ay + (tr.gy - tr.ay) * f0, tr.az * (1 - f0)
        local x1, y1, z1 = tr.ax + (tr.gx - tr.ax) * f1, tr.ay + (tr.gy - tr.ay) * f1, tr.az * (1 - f1)
        local sx0, sy0 = SkyFX.project(x0, y0, z0)
        local sx1, sy1 = SkyFX.project(x1, y1, z1)
        if sx0 and sx1 then
            pcall(function()
                canvas:drawLine2(sx0, sy0, sx1, sy1, 0.92, tr.r, tr.g, tr.b)
                canvas:drawLine2(sx0 + 1, sy0, sx1 + 1, sy1, 0.75, 1.0, 0.96, 0.8)
            end)
        end
    end

    -- 5. Smoke puffs, mist, dust, flashes and sparks
    local smokeTex = tex("fx_smoke")
    local flashTex = tex("fx_flash")
    for _, p in ipairs(SkyFX.particles) do
        local sprite = (p.kind == "flash") and flashTex or smokeTex
        if sprite then
            local sx, sy = SkyFX.project(p.x, p.y, p.z)
            if sx then
                local progress = 1 - p.left / math.max(p.total, 0.01)
                local fade = (p.kind == "flash") and (1 - progress) or math.min(1, progress * 5) * (1 - progress)
                local sz = (p.size + (p.grow or 0) * progress) * scale
                pcall(function()
                    canvas:drawTextureScaled(sprite, sx - sz * 0.5, sy - sz * 0.5, sz, sz,
                                             (p.a or 0.7) * fade, p.r or 1, p.g or 1, p.b or 1)
                end)
            end
        end
    end
end

local function makeCanvas()
    if not ISUIElement then return nil end
    -- Keep 0x0 with mouse consumption off (matching Markers.lua): ISUIElement drawing calls use
    -- full-screen coordinates without clipping to width/height, whereas a fullscreen ISUIElement
    -- intercepts clicks, inventory hover panels and right-click aiming in Java UIManager.
    local el = ISUIElement:new(0, 0, 0, 0)
    el.wantMouseEvents = false
    el:initialise()
    pcall(function() if el.setConsumeMouseEvents then el:setConsumeMouseEvents(false) end end)
    pcall(function() if el.javaObject and el.javaObject.setConsumeMouseEvents then el.javaObject:setConsumeMouseEvents(false) end end)
    el:addToUIManager()
    function el:isMouseOver() return false end
    function el:onMouseDown() return false end
    function el:onRightMouseDown() return false end
    function el:prerender() end
    function el:render()
        pcall(SkyFX.render, self)
    end
    return el
end
SkyFX.makeCanvas = makeCanvas

--- Reset all client visuals & drop stale UI reference when leaving a world / returning to main menu.
function SkyFX.clear()
    SkyFX.canvas = nil
    SkyFX.lzs = {}
    SkyFX.noFlyZones = {}
    SkyFX.tracers = {}
    SkyFX.particles = {}
    SkyFX.bombs = {}
    SkyFX.wrecks = {}
    SkyFX.shake, SkyFX.shakeX, SkyFX.shakeY = 0, 0, 0
end

if not SkyFX.registered and Events then
    SkyFX.registered = true
    local last = nil
    local accum = 0
    Events.OnGameStart.Add(function()
        if SkyFX.canvas then return end
        local ok, el = pcall(makeCanvas)
        SkyFX.canvas = ok and el or nil
    end)
    if Events.OnMainMenuEnter then Events.OnMainMenuEnter.Add(SkyFX.clear) end
    if Events.OnDisconnect then Events.OnDisconnect.Add(SkyFX.clear) end
    Events.OnTick.Add(function()
        local now = OpRebirth.nowMs()
        local dt = OpRebirth.clamp((now - (last or now)) / 1000, 0, 0.5) * OpRebirth.speedFactor()
        last = now
        if dt <= 0 then return end
        if SkyFX.shake == 0 and #SkyFX.tracers == 0 and #SkyFX.particles == 0
           and #SkyFX.bombs == 0 and #SkyFX.wrecks == 0 and OpRebirth.isEmpty(Visuals.flights) then
            accum = 0
            return
        end
        accum = accum + dt
        if accum < 0.05 then return end   -- ~20 Hz FX simulation: smooth visuals, minimal CPU overhead
        local stepDt = accum
        accum = 0
        pcall(SkyFX.step, stepDt)
    end)
end

return SkyFX
