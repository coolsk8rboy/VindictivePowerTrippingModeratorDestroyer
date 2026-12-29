-- Plytz's Knox Airspace: zombie heat map.
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Bins the zombies the game has loaded into squares of CELL tiles, so flights can pick where to go:
-- patrols and gunships head for the thickest crowds, jets pass over the worst of it, and supply drops
-- come down where it is quietest. Only loaded zombies count (the area around players).

local OpRebirth = require "OpRebirth/Core"
local pcall = OpRebirth.watch("Heat")

local Heat = {}
OpRebirth.Heat = Heat

Heat.CELL = 20

--- Zombie counts per cell within `radius` tiles of (cx, cy): a list of {x, y, count} (cell centres).
function Heat.sample(cx, cy, radius)
    local cells, list = {}, {}
    local ok = pcall(function()
        local cell = getCell()
        local zombies = cell and cell:getZombieList()
        if not zombies then return end
        for i = 0, zombies:size() - 1 do
            local z = zombies:get(i)
            if z and not z:isDead() and not OpRebirth.isNpc(z) then   -- people aren't a horde
                local x, y = z:getX(), z:getY()
                if OpRebirth.distance(cx, cy, x, y) <= radius then
                    local gx, gy = math.floor(x / Heat.CELL), math.floor(y / Heat.CELL)
                    local key = gx .. ":" .. gy
                    local bin = cells[key]
                    if not bin then
                        bin = {x = (gx + 0.5) * Heat.CELL, y = (gy + 0.5) * Heat.CELL, count = 0, sx = 0, sy = 0}
                        cells[key] = bin
                        list[#list + 1] = bin
                    end
                    bin.count = bin.count + 1
                    bin.sx, bin.sy = bin.sx + x, bin.sy + y   -- for the crowd's own centre (cx, cy)
                end
            end
        end
    end)
    if not ok then return {} end
    for _, bin in ipairs(list) do bin.cx, bin.cy = bin.sx / bin.count, bin.sy / bin.count end
    return list
end

--- The centre of the most crowded cell near (cx, cy), with its count; nil when fewer than `least` there.
function Heat.hottest(cx, cy, radius, least)
    local best = nil
    for _, bin in ipairs(Heat.sample(cx, cy, radius)) do
        if not best or bin.count > best.count then best = bin end
    end
    if not best or best.count < (least or 3) then return nil end
    return best.x, best.y, best.count
end

--- The quietest of eight spots on a ring `radius` tiles around (cx, cy) (or the centre if it is empty).
function Heat.quietest(cx, cy, radius)
    local bins = Heat.sample(cx, cy, radius * 2)
    local function crowd(x, y)
        local n = 0
        for _, bin in ipairs(bins) do
            if OpRebirth.distance(x, y, bin.x, bin.y) < Heat.CELL * 1.5 then n = n + bin.count end
        end
        return n
    end
    local bx, by, least = cx, cy, crowd(cx, cy)
    if least == 0 then return cx, cy, 0 end
    for i = 0, 7 do
        local a = i * math.pi / 4
        local x, y = cx + math.cos(a) * radius, cy + math.sin(a) * radius
        local n = crowd(x, y)
        if n < least then bx, by, least = x, y, n end
    end
    return bx, by, least
end

return Heat
