-- Plytz's Knox Airspace: aircraft and event catalog.
-- Copyright (c) 2026 Plytz. All rights reserved. See common/LICENSE.txt.
--
-- Pure data. Aircraft name the 3D models and rotor loops of the required Heli Pack (and the optional
-- UH-1B / Little Bird mods) by their script names; nothing of those mods is copied into this one.

local OpRebirth = require "OpRebirth/Core"

local Catalog = {}
OpRebirth.Catalog = Catalog

-- Speeds in tiles per real second, altitudes in renderer levels (0-192).
Catalog.AIRCRAFT = {
    utility = {
        models = {{"Base.UH60BlackHawk", 0}, {"Base.UH1BHuey", 2}},
        rotor = "UH60BH_RotorLoop", speed = 42, cruise = 70, low = 28,
    },
    gunship = {
        models = {{"Base.AH64Apache", 0}, {"Base.UH1BHuey", 2}},
        rotor = "AH64AP_RotorLoop", speed = 50, cruise = 65, low = 34,
    },
    scout = {
        models = {{"Base.OH58DKiowa", 0}, {"Base.UH1BHuey", 2}},
        rotor = "OH58KW_RotorLoop", speed = 46, cruise = 60, low = 26,
    },
    civil = {
        models = {{"Base.EC135Helicopter", 1}, {"Base.LittleBird", 2}, {"Base.UH1BHuey", 0}},
        rotor = "EC135_RotorLoop", speed = 38, cruise = 55, low = 24,
    },
    police = {
        models = {{"Base.EC135Helicopter", 0}, {"Base.LittleBird", 2}, {"Base.UH1BHuey", 0}},
        rotor = "EC135_RotorLoop", speed = 40, cruise = 55, low = 24,
    },
    light = {
        models = {{"Base.MH6LittleBird", 0}, {"Base.LittleBird", 2}, {"Base.UH1BHuey", 0}},
        rotor = "MH6LB_RotorLoop", speed = 44, cruise = 50, low = 22,
    },
    -- heavy lift: the Heli Pack models this mod uses have no tandem-rotor lifter, so it flies as a Black Hawk
    heavy = {
        models = {{"Base.UH60BlackHawk", 0}, {"Base.UH1BHuey", 2}},
        rotor = "UH60BH_RotorLoop", speed = 36, cruise = 75, low = 36,
    },
    jet = {
        jet = true, speed = 160, cruise = 110, low = 90,
        -- a real recorded flyby (CC0, see sounds/SOURCES.md), started so its loudest moment lands when
        -- the jet is closest: `peak` is the seconds from the start of the file to that moment
        flyby = {sound = "OpRebirth_JetFlyby", peak = 12, range = 2500},
    },
}

-- Work patterns once a flight reaches its target area:
--   pass    keep flying straight over and away
--   orbit   circle the target at `radius` for `work` seconds
--   hover   hold near the target for `work` seconds
--   drop    hover, release a supply crate, then leave
--   strafe  orbit and fire at targets in range
--   land    find clear open ground near the target, set down there for `work` seconds, then lift off
--           (hovers instead when there is nowhere to land)
-- calls: how many loudspeaker or radio lines the crew has (UI_OpRebirth_Call_<id>_<n>), shown over a
-- player within earshot when the flight starts working. failure: a multiplier on the Airframe
-- condition chance, for aircraft in worse shape than most. crates: how many parachute crates a drop
-- releases. searchlight: sweeps a light over the ground at night. icon: the marker icon to use when
-- the event has none of its own. armor: hits from players' guns it takes to bring the aircraft
-- down (ShootDown). bombs: an airstrike's stick of bombs (count, metres apart, blast radius, fall time,
-- and optionally the percent chance each bomb starts a fire). sling: a drop that lowers a vehicle.
-- formation: wingmen that fly in a V behind the lead (how many, their aircraft, metres between slots).
-- altitude: the height a passing helicopter flies at instead of its cruise height. illum: at night the
-- crew drops parachute flares over its target that light up the ground as they drift down.
Catalog.EVENTS = {
    {id = "patrol",   aircraft = "utility", pattern = "orbit",  work = 50, radius = 35, group = "patrol", phases = {"evacuation", "response"},
     hours = {7, 19}, color = {0.45, 0.75, 0.35}, calls = 4},
    {id = "relief",   aircraft = "utility", pattern = "drop",   work = 25, radius = 0,  group = "aid", phases = {"response"},
     hours = {8, 18}, color = {0.35, 0.65, 0.95}, loot = "relief", calls = 3},
    {id = "cleanup",  aircraft = "gunship", pattern = "strafe", work = 70, radius = 30, group = "gunship", phases = {"response"},
     hours = {6, 21}, color = {0.95, 0.65, 0.2}, illum = true, attack = {targets = "zombies", range = 16, interval = 1.2, hit = 70}},
    {id = "news",     aircraft = "civil",   pattern = "hover",  work = 45, radius = 0,  group = "civilian", phases = {"evacuation"},
     hours = {7, 20}, color = {0.4, 0.8, 0.95}, calls = 3},
    {id = "police",   aircraft = "police",  pattern = "orbit",  work = 40, radius = 25, group = "civilian", phases = {"evacuation"},
     hours = {0, 23}, color = {0.3, 0.45, 1.0}, calls = 4, searchlight = true, lockOn = true},
    {id = "medevac",  aircraft = "civil",   pattern = "land",   work = 40, radius = 0,  group = "civilian", phases = {"evacuation"},
     hours = {6, 22}, color = {1.0, 0.95, 0.95}, calls = 2, loot = "medevac", reach = 35},
    {id = "scouts",   aircraft = "scout",   pattern = "orbit",  work = 60, radius = 55, group = "patrol", phases = {"response", "aftermath"},
     hours = {6, 20}, color = {0.6, 0.7, 0.5}},
    {id = "hijackers", aircraft = "utility", pattern = "strafe", work = 60, radius = 30, group = "hostile", phases = {"aftermath"},
     hours = {5, 22}, color = {0.95, 0.25, 0.2}, hostile = true, armor = 14,
     attack = {targets = "all", range = 14, interval = 1.5, hit = 45}, calls = 3},
    {id = "supplyrun", aircraft = "light",  pattern = "drop",   work = 20, radius = 0,  group = "aid", phases = {"aftermath"},
     hours = {8, 18}, color = {0.9, 0.85, 0.4}, loot = "supplyrun", calls = 3},
    {id = "stragglers", aircraft = "light", pattern = "orbit", work = 40, radius = 40, group = "civilian", phases = {"response", "aftermath"},
     hours = {7, 19}, color = {0.85, 0.6, 0.9}, calls = 3, failure = 4},
    {id = "deserters", aircraft = "gunship", pattern = "strafe", work = 55, radius = 28, group = "hostile", phases = {"aftermath"},
     hours = {6, 21}, color = {0.75, 0.1, 0.1}, hostile = true, calls = 2, armor = 22,
     attack = {targets = "all", range = 16, interval = 1.1, hit = 55}},
    {id = "jets",     aircraft = "jet",     pattern = "pass",   work = 0,  radius = 0,  group = "jet", phases = {"evacuation", "response"},
     hours = {6, 20}, color = {0.8, 0.8, 0.85}},
    -- added in 0.2.0 (kept at the end so the options page's test list keeps its order)
    {id = "heavylift", aircraft = "heavy",  pattern = "drop",   work = 35, radius = 0,  group = "aid", phases = {"response"},
     hours = {8, 17}, color = {0.3, 0.55, 0.85}, loot = "heavylift", crates = 3, calls = 2, icon = "relief"},
    {id = "nightwatch", aircraft = "utility", pattern = "orbit", work = 70, radius = 32, group = "patrol", phases = {"evacuation", "response"},
     hours = {21, 4}, color = {0.95, 0.95, 0.7}, calls = 3, searchlight = true, lockOn = true, illum = true, icon = "patrol"},
    -- the rescue flight is never drawn into the daily plan (no phases): it comes once per world
    {id = "rescue",   aircraft = "utility", pattern = "land",   work = 150, radius = 0, group = "aid", phases = {},
     hours = {8, 17}, color = {0.3, 1.0, 0.5}, calls = 2, rescue = true, failure = 0, reach = 45, icon = "medevac"},
    -- added in 0.3.0
    {id = "airstrike", aircraft = "jet",    pattern = "pass",   work = 0,  radius = 0,  group = "gunship", phases = {"response"},
     hours = {7, 19}, color = {1.0, 0.45, 0.1}, icon = "jets",
     bombs = {count = 6, spacing = 7, radius = 5, delay = 1.4}},
    -- a survivors' helicopter with a rogue gunship on its tail (`hunted` names the hunter's event)
    {id = "dogfight", aircraft = "light",   pattern = "orbit",  work = 45, radius = 40, group = "hostile", phases = {"aftermath"},
     hours = {7, 19}, color = {0.85, 0.6, 0.9}, calls = 2, hunted = "deserters", failure = 0, icon = "stragglers"},
    -- added in 0.4.0: the evacuation leaving in formation, a lead with 2-4 wingmen in a V, low and loud
    {id = "exodus",   aircraft = "utility", pattern = "pass",   work = 0,  radius = 0,  group = "patrol", phases = {"evacuation"},
     hours = {7, 18}, color = {0.55, 0.85, 0.45}, calls = 3, icon = "patrol", altitude = 40,
     formation = {count = {2, 4}, wings = {"utility", "utility", "heavy", "gunship"}, spacing = 24}},
    -- added in 0.5.0: set pieces that come once per world (no phases: Specials.lua sends them)
    -- firebreak: as the military response ends, jets firebomb the biggest crowds well away from players
    {id = "firebreak", aircraft = "jet",    pattern = "pass",   work = 0,  radius = 0,  group = "gunship", phases = {},
     hours = {6, 20}, color = {1.0, 0.3, 0.05}, calls = 2, icon = "jets",
     bombs = {count = 10, spacing = 6, radius = 6, delay = 1.4, fire = 100}},
    -- sling: a heavy lifter lowers a working vehicle near a player (a crate if it can't)
    {id = "sling",    aircraft = "heavy",   pattern = "drop",   work = 40, radius = 0,  group = "aid", phases = {},
     hours = {8, 17}, color = {0.4, 0.75, 1.0}, calls = 2, icon = "relief", sling = true, failure = 0, loot = "heavylift"},
    -- added in 0.6.0
    -- search and rescue over a downed crew's wreck (no phases: Story.lua sends it after a crash)
    {id = "sar",      aircraft = "utility", pattern = "orbit",  work = 70, radius = 22, group = "aid", phases = {},
     hours = {6, 20}, color = {1.0, 0.75, 0.3}, calls = 3, failure = 0, icon = "medevac"},
    -- a lost civilian helicopter running out of fuel: a signal flare brings it down safely near the
    -- flare, where its grateful crew leaves something behind; nobody answers and it runs dry
    {id = "lost",     aircraft = "light",   pattern = "orbit",  work = 110, radius = 70, group = "civilian", phases = {"response", "aftermath"},
     hours = {8, 18}, color = {0.95, 0.85, 0.55}, calls = 3, lost = true, loot = "lostThanks", reach = 40, icon = "stragglers"},
    -- a curfew patrol: loudspeaker orders, and warning bursts into the dead near anyone outside
    {id = "curfew",   aircraft = "utility", pattern = "orbit",  work = 60, radius = 26, group = "patrol", phases = {"evacuation"},
     hours = {6, 22}, color = {0.85, 0.8, 0.3}, calls = 3, icon = "patrol",
     attack = {targets = "zombies", range = 6, interval = 5, hit = 55}},
    -- added in 0.8.0: raiders come for bases (no phases: Raids.lua sends them, in the aftermath only)
    -- a raider lookout circles a base it heard about; if it gets home, the raiders know the place
    {id = "lookout",  aircraft = "scout",   pattern = "orbit",  work = 75, radius = 30, group = "hostile", phases = {},
     hours = {6, 20}, color = {0.9, 0.4, 0.3}, hostile = true, armor = 6, calls = 3, failure = 0, icon = "scouts"},
    -- the collector lands at the drop spot for what the raiders asked for
    {id = "collector", aircraft = "utility", pattern = "land",  work = 45, radius = 0,  group = "hostile", phases = {},
     hours = {15, 21}, color = {0.95, 0.3, 0.25}, hostile = true, armor = 12, calls = 2, failure = 0, reach = 12,
     icon = "hijackers"},
    -- the herder leads a crowd of the dead to a base that wouldn't pay, with a loudspeaker
    {id = "herder",   aircraft = "utility", pattern = "orbit",  work = 200, radius = 22, group = "hostile", phases = {},
     hours = {6, 20}, color = {0.8, 0.2, 0.15}, hostile = true, armor = 10, calls = 3, failure = 0, icon = "hijackers"},
    -- added in 0.9.0 (with Project A-Life only, sent by ALife.lua): a troop carrier sets a squad down
    {id = "insertion", aircraft = "utility", pattern = "land", work = 25, radius = 0, group = "patrol", phases = {},
     hours = {0, 24}, color = {0.45, 0.75, 0.4}, calls = 2, failure = 0, reach = 25, icon = "patrol"},
    -- added in 0.10.0 (no phases: Territory.lua sends them). Each side's aircraft over a last stand or
    -- in an air battle, a military jet hunting a raider gunship, and deserter jets fighting each other.
    {id = "stand_military", aircraft = "gunship", pattern = "strafe", work = 90, radius = 20, group = "gunship", phases = {},
     hours = {0, 24}, color = {0.45, 0.8, 0.45}, calls = 0, failure = 0, icon = "cleanup",
     attack = {targets = "zombies", range = 14, interval = 1.4, hit = 60}},
    {id = "stand_survivors", aircraft = "light", pattern = "orbit", work = 90, radius = 26, group = "civilian", phases = {},
     hours = {0, 24}, color = {0.95, 0.8, 0.45}, calls = 0, failure = 0, icon = "stragglers",
     attack = {targets = "zombies", range = 8, interval = 3, hit = 45}},
    {id = "stand_raiders", aircraft = "utility", pattern = "strafe", work = 90, radius = 24, group = "hostile", phases = {},
     hours = {0, 24}, color = {0.9, 0.3, 0.25}, hostile = true, armor = 12, calls = 0, failure = 0, icon = "hijackers",
     attack = {targets = "all", range = 14, interval = 1.3, hit = 50}},
    {id = "intercept", aircraft = "jet", pattern = "pass", work = 0, radius = 0, group = "jet", phases = {},
     hours = {0, 24}, color = {0.8, 0.85, 0.9}, calls = 0, failure = 0, icon = "jets"},
    {id = "roguejet", aircraft = "jet", pattern = "pass", work = 0, radius = 0, group = "hostile", phases = {},
     hours = {0, 24}, color = {0.85, 0.45, 0.4}, calls = 0, failure = 0, icon = "jets"},
    -- added in 0.11.0 (kept at the end so the options page's test list keeps its order)
    -- water bomber: sweeps low over active fires and dumps water, putting out flames and soaking the ground
    {id = "firefighter", aircraft = "utility", pattern = "pass", work = 0, radius = 0, group = "civilian",
     phases = {"evacuation", "response"}, hours = {6, 21}, color = {0.25, 0.72, 1.0}, calls = 3,
     altitude = 30, waterDrop = {length = 28, width = 5}, icon = "medevac", extended = true, weight = 0.65},
    -- containment sprayer: low pass laying down a visible chemical mist across town
    {id = "sprayer", aircraft = "light", pattern = "pass", work = 0, radius = 0, group = "civilian",
     phases = {"evacuation", "response"}, hours = {6, 19}, color = {0.65, 0.92, 0.35}, calls = 3,
     altitude = 24, spray = {plumes = 8, spacing = 7, radius = 6, seconds = 26}, icon = "stragglers",
     extended = true, weight = 0.6},
    -- police manhunt: a pair of police helicopters at night with intersecting spotlights that track movement
    {id = "manhunt", aircraft = "police", pattern = "orbit", work = 65, radius = 28, group = "civilian",
     phases = {"evacuation"}, hours = {20, 5}, color = {0.25, 0.45, 1.0}, calls = 4, searchlight = true,
     lockOn = true, formation = {count = {1, 1}, wings = {"police"}, spacing = 22}, icon = "police",
     extended = true, weight = 0.65},
    -- panic evacuation hover: loud erratic hover over a crowded block, spilling luggage as it pulls away
    {id = "panicevac", aircraft = "civil", pattern = "hover", work = 50, radius = 0, group = "civilian",
     phases = {"evacuation"}, hours = {6, 22}, color = {0.95, 0.75, 0.3}, calls = 3, searchlight = true,
     panicHover = true, noiseBoost = 1.5, loot = "panicLuggage", spillCount = 4, icon = "news",
     extended = true, weight = 0.6},
    -- crippled cargo jettison: smoking heavy lifter dumping a scattered line of crates to stay airborne
    {id = "jettison", aircraft = "heavy", pattern = "pass", work = 0, radius = 0, group = "aid",
     phases = {"response"}, hours = {7, 19}, color = {0.9, 0.55, 0.25}, calls = 3, altitude = 36,
     smoking = true, failure = 0, jettison = {count = 5, spacing = 20, loot = "jettison"}, icon = "relief",
     extended = true, weight = 0.65},
    -- acoustic lure drop: parachutes a screaming siren canister that draws zombies until shut off
    {id = "luredrop", aircraft = "utility", pattern = "drop", work = 22, radius = 0, group = "patrol",
     phases = {"response"}, hours = {7, 20}, color = {1.0, 0.6, 0.15}, calls = 3, lure = true,
     icon = "siren", extended = true, weight = 0.6},
    -- highway gunship sweep: 3-ship V-formation raking zombie clumps along roads on a low pass
    {id = "convoy", aircraft = "utility", pattern = "pass", work = 0, radius = 0, group = "gunship",
     phases = {"response"}, hours = {6, 20}, color = {0.95, 0.5, 0.15}, calls = 3, altitude = 34,
     strafePass = true, formation = {count = {2, 2}, wings = {"gunship"}, spacing = 22},
     attack = {targets = "zombies", range = 16, interval = 0.9, hit = 70}, icon = "cleanup",
     extended = true, weight = 0.7},
    -- mid-air collision: two converging aircraft collide; one spirals down leaving a burning debris trail
    {id = "midair", aircraft = "utility", pattern = "pass", work = 0, radius = 0, group = "patrol",
     phases = {"evacuation", "response"}, hours = {6, 22}, color = {1.0, 0.35, 0.15}, calls = 2,
     altitude = 52, midair = "scout", failure = 0, debrisTrail = true, icon = "crash",
     extended = true, weight = 0.45},
    -- high-altitude spotter: quiet recon orbit that marks the area for a follow-up gunship or relief drop
    {id = "spotter", aircraft = "scout", pattern = "orbit", work = 45, radius = 65, group = "patrol",
     phases = {"response"}, hours = {0, 23}, color = {0.55, 0.85, 0.75}, calls = 2,
     altitude = 85, noiseBoost = 0.35, spotter = true, icon = "scouts", extended = true, weight = 0.65},
    -- ghost flight: dark, silent, sputtering helicopter on autopilot until fuel runs dry downrange
    {id = "ghost", aircraft = "light", pattern = "pass", work = 0, radius = 0, group = "civilian",
     phases = {"aftermath"}, hours = {0, 23}, color = {0.68, 0.76, 0.84}, calls = 0,
     altitude = 38, ghost = true, silent = "unknown", sputter = true, failure = 0,
     loot = "ghostPilot", icon = "stragglers", extended = true, weight = 0.55},
    -- midnight blackout smuggler: flies low in any weather and kicks out an unmarked duffel with no chute
    {id = "smuggler", aircraft = "light", pattern = "pass", work = 0, radius = 0, group = "aid",
     phases = {"aftermath"}, hours = {22, 4}, color = {0.45, 0.48, 0.62}, calls = 2,
     altitude = 22, smuggler = true, silent = "none", allWeather = true, noiseBoost = 0.55,
     loot = "smuggler", icon = "supplyrun", extended = true, weight = 0.65},
    -- high-altitude recon jet: unseen overhead, cracking a double sonic boom that trips nearby car alarms
    {id = "sonicboom", aircraft = "jet", pattern = "pass", work = 0, radius = 0, group = "patrol",
     phases = {"response", "aftermath"}, hours = {0, 23}, color = {0.85, 0.92, 1.0}, calls = 0,
     altitude = 185, sonicBoom = true, silent = "none", allWeather = true, icon = "jets",
     extended = true, weight = 0.5},
    -- erratic joyrider: unhinged survivor weaving wildly, tossing junk, very likely to crash
    {id = "joyrider", aircraft = "civil", pattern = "orbit", work = 55, radius = 38, group = "civilian",
     phases = {"aftermath"}, hours = {8, 22}, color = {1.0, 0.55, 0.85}, calls = 4,
     altitude = 26, erratic = true, noiseBoost = 1.4, failure = 6,
     loot = "joyriderJunk", tossInterval = 12, icon = "stragglers", extended = true, weight = 0.55},
    -- added in 0.12.0: A-10 close air support GAU-8 gun run (rounds hit first, BRRRRT arrives 0.45s later)
    {id = "gunrun", aircraft = "jet", pattern = "pass", work = 0, radius = 0, group = "gunship",
     phases = {"response"}, hours = {6, 20}, color = {1.0, 0.55, 0.15}, calls = 3,
     altitude = 55, gunRun = {bursts = 12, spacing = 3.5, radius = 5, delay = 0.7},
     icon = "jets", extended = true, weight = 0.65},
    -- added in 0.13.0 (kept at the end so the options page's test list keeps its order)
    -- gas-station refuel raid: lands by a real pump to siphon fuel reserves (never touches parked cars)
    {id = "refuel", aircraft = "utility", pattern = "land", work = 38, radius = 0, group = "hostile",
     phases = {}, hours = {0, 23}, color = {0.95, 0.45, 0.2}, calls = 2, armor = 14,
     loot = "fuelCargo", reach = 24, failure = 0, icon = "supplyrun"},
    -- player-ordered LZ trade / delivery flight (aircraft & loot overridden per LZ class and service)
    {id = "lz_trade", aircraft = "light", pattern = "land", work = 36, radius = 0, group = "aid",
     phases = {}, hours = {0, 23}, color = {0.3, 0.9, 0.65}, calls = 2, armor = 14,
     loot = "lzBarter", reach = 18, failure = 0, icon = "supplyrun"},
    -- turning air-war fighter jet: banks in real energy dogfights, pops decoy flares, drops real wrecks
    {id = "airwar_jet", aircraft = "jet", pattern = "orbit", work = 42, radius = 95, group = "jet",
     phases = {}, hours = {0, 23}, color = {1.0, 0.4, 0.25}, calls = 0, failure = 0,
     altitude = 95, flares = true, icon = "jets"},
}

-- Project A-Life (ALife.lua). Faction ids are A-Life's own.
Catalog.ALIFE = {
    -- the A-Life factions that stand in for each crew pool's people, best first
    factions = {
        army = {"alife_cordon", "alife_armor_school", "alife_guard"},
        gunship = {"alife_cordon", "alife_armor_school", "alife_guard"},
        police = {"alife_police", "alife_sheriff"},
        medevac = {"alife_county_ems", "alife_fire"},
        news = {"alife_radio_station", "alife_lone_hiker"},
        civil = {"alife_lone_hiker", "alife_married_pair"},
        rogue = {"alife_iron_orchard", "alife_countyline", "alife_grim_reapers_mc"},
    },
    -- words in an A-Life faction's name or bloc that put it on a Knox side (the rest are survivors)
    raiderWords = {"raid", "bandit", "gang", "outlaw", "predator", "reaper", "stalker", "orchard", "blackglass", "convoy"},
    militaryWords = {"military", "army", "guard", "cordon", "brigade", "police", "sheriff", "deput", "law", "soldier", "trooper"},
    -- A-Life's helicopter calls: who it sends when it doesn't say (weights, as A-Life picks them)
    callFactions = {blackhawk = {{"alife_guard", 60}, {"alife_cordon", 40}},
                    huey = {{"alife_police", 40}, {"alife_guard", 35}, {"alife_fire", 25}}},
    callDistance = {40, 65},   -- tiles from the player A-Life called for
    aircraft = {alife_police = "police", alife_sheriff = "police", alife_fire = "civil", alife_county_ems = "civil"},
    callPool = {alife_police = "police", alife_sheriff = "police", alife_fire = "medevac", alife_county_ems = "medevac"},
    -- crashes: a crew walks away (A-Life's own Helicopter_CrashSurvivorPercent when it has one)
    survivePercent = 35,
    surviveNear = 250,     -- tiles: only near a player, where the ground is loaded
    crewSize = {utility = {2, 3}, heavy = {3, 4}, gunship = {1, 2}, police = {1, 2}, civil = {1, 2}, light = {1, 1},
                scout = {1, 2}},
    homeDays = 3,          -- one of them still alive after this long: the crew flies again
    spawnRadius = 4,
    noHostileNear = 80,    -- tiles: no hostile squad is ever set down this close to a player's base
    -- standing sets a squad's attitude: at least this much for friendly / neutral / careful, else hostile
    stance = {friendly = 40, neutral = 0, careful = -40},
    raiderTruce = 20,      -- raiders are careful, not hostile, with someone this well in with them
    -- standing changes when a player kills an A-Life person of a side (x1.5 for a stranded Knox crew)
    killed = {military = {military = -6}, survivors = {survivors = -6}, raiders = {raiders = -4, survivors = 2}},
    killedCrewFactor = 1.5,
    -- troop drops in the military response
    dropChance = 25, dropGapDays = 2, dropHours = {8, 17}, dropRange = 250, dropHorde = 25, dropOffset = 30,
    dropSquad = {3, 5},
}

Catalog.BY_ID = {}
for _, event in ipairs(Catalog.EVENTS) do Catalog.BY_ID[event.id] = event end

-- Outbreak phases in order; each event lists the phases it belongs to. Their lengths are sandbox settings.
Catalog.PHASES = {
    {id = "evacuation", days = "EvacuationDays"},
    {id = "response", days = "ResponseDays"},
    {id = "aftermath", days = "AftermathDays", open = true},   -- 0 days here means it never ends
}

-- Event groups and the sandbox weight that sets each group's share of the day's flights.
Catalog.GROUPS = {
    civilian = "MixCivilian", patrol = "MixPatrol", aid = "MixAid",
    gunship = "MixGunship", hostile = "MixHostile", jet = "MixJet",
}

-- Average flights per game day by the Air traffic choice (1 = empty sky ... 5 = swarming).
Catalog.TRAFFIC = {0, 0.5, 1.4, 2.6, 5}

-- Failure chance per working helicopter, in percent, by Airframe condition (1 = factory fresh ... 4).
Catalog.FAILURE = {0, 3, 9, 22}

-- Zombie-attracting noise radius scale by Rotor noise (1 = ignored ... 4 = deafening).
Catalog.NOISE = {0, 0.5, 1, 1.8}

-- Grounding limits for rain, fog and wind (0-1) by Flying weather (1 = any, 2 = careful, 3 = clear only).
Catalog.WEATHER = {
    nil,
    {tough = {0.8, 0.8, 0.85}, light = {0.5, 0.6, 0.7}},
    {tough = {0.3, 0.4, 0.6}, light = {0.15, 0.3, 0.5}},
}

-- Vanilla items only; missing types are skipped at spawn time.
Catalog.LOOT = {
    relief = {
        container = "Base.Bag_ALICEpack_Army", fallback = "Base.Bag_DuffelBag", rolls = 10,
        items = {
            {"Base.TinnedBeans", 4}, {"Base.CannedChili", 3}, {"Base.CannedCorn", 3}, {"Base.CannedPeas", 3},
            {"Base.WaterBottle", 4}, {"Base.Bandage", 4}, {"Base.AlcoholWipes", 2}, {"Base.Pills", 2},
            {"Base.PillsBeta", 1}, {"Base.Antibiotics", 1}, {"Base.Matches", 2}, {"Base.Battery", 2},
            {"Base.HandTorch", 1}, {"Base.Crisps", 2}, {"Base.Crackers", 2}, {"OpRebirth.SignalFlare", 2},
        },
    },
    supplyrun = {
        container = "Base.Bag_DuffelBag", fallback = "Base.Bag_Schoolbag", rolls = 6,
        items = {
            {"Base.CigaretteSingle", 3}, {"Base.Whiskey", 1}, {"Base.TinnedBeans", 2}, {"Base.WaterBottle", 2},
            {"Base.Bandage", 2}, {"Base.Bullets9mmBox", 1}, {"Base.ShotgunShellsBox", 1},
            {"Base.Notebook", 1}, {"Base.Pencil", 1}, {"OpRebirth.SignalFlare", 2},
        },
    },
    heavylift = {
        container = "Base.Bag_ALICEpack_Army", fallback = "Base.Bag_DuffelBag", rolls = 9,
        items = {
            {"Base.TinnedBeans", 3}, {"Base.CannedChili", 2}, {"Base.CannedCorn", 2}, {"Base.WaterBottle", 4},
            {"Base.Bandage", 3}, {"Base.FirstAidKit", 1}, {"Base.Hammer", 1}, {"Base.NailsBox", 2},
            {"Base.Saw", 1}, {"Base.Battery", 2}, {"Base.HandTorch", 1}, {"Base.Matches", 2},
            {"OpRebirth.SignalFlare", 1},
        },
    },
    -- what a hostile crew had aboard, thrown clear when players shoot it down
    wreckHostile = {
        container = "Base.Bag_ALICEpack_Army", fallback = "Base.Bag_DuffelBag", rolls = 6,
        items = {
            {"Base.AssaultRifle", 1}, {"Base.556Clip", 2}, {"Base.Bullets556Box", 3}, {"Base.Pistol", 1},
            {"Base.9mmClip", 1}, {"Base.Bullets9mmBox", 2}, {"Base.ShotgunShellsBox", 1}, {"Base.FirstAidKit", 1},
            {"Base.Whiskey", 1}, {"OpRebirth.SignalFlare", 1}, {"OpRebirth.StrikeBeacon", 1},
        },
    },
    -- what a raider collector had aboard: other people's tribute
    tribute = {
        container = "Base.Bag_DuffelBag", fallback = "Base.Bag_Schoolbag", rolls = 9,
        items = {
            {"Base.TinnedBeans", 3}, {"Base.CannedChili", 3}, {"Base.CannedCorn", 2}, {"Base.CannedPeas", 2},
            {"Base.TunaTin", 2}, {"Base.WaterBottle", 2}, {"Base.CigaretteSingle", 2}, {"Base.Whiskey", 1},
            {"Base.Bullets9mmBox", 1}, {"Base.ShotgunShellsBox", 1}, {"Base.Bandage", 1},
        },
    },
    -- what a lost crew you talked down with a flare leaves you
    lostThanks = {
        container = "Base.Bag_DuffelBag", fallback = "Base.Bag_Schoolbag", rolls = 6,
        items = {
            {"Base.Whiskey", 1}, {"Base.CigaretteSingle", 2}, {"Base.TinnedBeans", 2}, {"Base.CannedChili", 2},
            {"Base.WaterBottle", 2}, {"Base.Battery", 2}, {"Base.HandTorch", 1}, {"Base.Bandage", 2},
            {"Base.Bullets9mmBox", 1}, {"OpRebirth.SignalFlare", 2},
        },
    },
    -- what an air ambulance crew leaves by its landing spot
    medevac = {
        container = "Base.Bag_MedicalBag", fallback = "Base.Bag_DuffelBag", rolls = 6,
        items = {
            {"Base.Bandage", 4}, {"Base.AlcoholWipes", 3}, {"Base.Pills", 2}, {"Base.PillsBeta", 1},
            {"Base.Antibiotics", 1}, {"Base.Disinfectant", 2}, {"Base.SutureNeedle", 1}, {"Base.Splint", 1},
            {"Base.WaterBottle", 2},
        },
    },
    -- what survives in a crashed aircraft, by kind of airframe (CrashSalvage)
    wreckMilitary = {
        container = "Base.Bag_ALICEpack_Army", fallback = "Base.Bag_DuffelBag", rolls = 5,
        items = {
            {"Base.Bullets556Box", 2}, {"Base.Bullets9mmBox", 2}, {"Base.FirstAidKit", 2}, {"Base.Bandage", 3},
            {"Base.WaterBottle", 2}, {"Base.HandTorch", 1}, {"Base.Battery", 2}, {"Base.Wrench", 1},
            {"Base.Screwdriver", 1}, {"OpRebirth.SignalFlare", 3}, {"OpRebirth.StrikeBeacon", 1},
        },
    },
    wreckCivil = {
        container = "Base.Bag_MedicalBag", fallback = "Base.Bag_DuffelBag", rolls = 4,
        items = {
            {"Base.FirstAidKit", 2}, {"Base.Bandage", 4}, {"Base.Pills", 2}, {"Base.AlcoholWipes", 2},
            {"Base.WaterBottle", 2}, {"Base.HandTorch", 1}, {"Base.Battery", 2}, {"OpRebirth.SignalFlare", 2},
        },
    },
    -- spilled luggage from a panic evacuation hover
    panicLuggage = {
        container = "Base.Suitcase", fallback = "Base.Bag_DuffelBag", rolls = 7,
        items = {
            {"Base.Money", 4}, {"Base.Pills", 3}, {"Base.PillsBeta", 2}, {"Base.Bandage", 3},
            {"Base.WaterBottle", 3}, {"Base.TinnedBeans", 2}, {"Base.Notebook", 2}, {"Base.Battery", 2},
            {"Base.HandTorch", 1}, {"Base.Antibiotics", 1}, {"Base.WristWatch_Right_ClassicGold", 2},
            {"Base.Ring_Left_RingFinger_Gold", 2},
        },
    },
    -- jettisoned cargo from a crippled heavy lifter
    jettison = {
        container = "Base.Bag_ALICEpack_Army", fallback = "Base.Bag_DuffelBag", rolls = 6,
        items = {
            {"Base.TinnedBeans", 3}, {"Base.CannedChili", 2}, {"Base.WaterBottle", 3}, {"Base.Bullets556Box", 2},
            {"Base.Bullets9mmBox", 2}, {"Base.FirstAidKit", 2}, {"Base.Bandage", 3}, {"Base.PetrolCan", 2},
            {"Base.Battery", 2}, {"Base.Hammer", 1}, {"Base.NailsBox", 2}, {"OpRebirth.SignalFlare", 2},
        },
    },
    -- untouched gear aboard a ghost flight whose pilot died at the stick
    ghostPilot = {
        container = "Base.Bag_DuffelBag", fallback = "Base.Bag_Schoolbag", rolls = 6,
        items = {
            {"Base.Pistol", 1}, {"Base.9mmClip", 2}, {"Base.Bullets9mmBox", 2}, {"Base.WaterBottle", 2},
            {"Base.TinnedBeans", 2}, {"Base.FirstAidKit", 2}, {"Base.Whiskey", 2}, {"Base.HandTorch", 2},
            {"Base.Battery", 2}, {"OpRebirth.SignalFlare", 2},
        },
    },
    -- unmarked contraband duffel kicked out by a midnight blackout smuggler
    smuggler = {
        container = "Base.Bag_DuffelBag", fallback = "Base.Bag_ALICEpack_Army", rolls = 8,
        items = {
            {"Base.AssaultRifle", 1}, {"Base.Shotgun", 1}, {"Base.556Clip", 2}, {"Base.Bullets556Box", 3},
            {"Base.ShotgunShellsBox", 3}, {"Base.Bullets9mmBox", 2}, {"Base.Whiskey", 3},
            {"Base.CigaretteSingle", 3}, {"Base.FirstAidKit", 2}, {"Base.Antibiotics", 2},
            {"Base.Screwdriver", 1}, {"Base.Wrench", 1}, {"Base.Battery", 2}, {"OpRebirth.SignalFlare", 2},
        },
    },
    -- random junk and occasional goodies tossed out by an erratic joyrider
    joyriderJunk = {
        container = "Base.Bag_Schoolbag", fallback = "Base.Bag_DuffelBag", rolls = 5,
        items = {
            {"Base.PopEmpty", 4}, {"Base.TinCanEmpty", 4}, {"Base.WhiskeyEmpty", 4}, {"Base.CigaretteSingle", 3},
            {"Base.Crisps", 2}, {"Base.Whiskey", 2}, {"Base.Bullets9mmBox", 1}, {"OpRebirth.SignalFlare", 1},
        },
    },
    -- fuel-raid cargo dropped if a refuel chopper is shot down
    fuelCargo = {
        container = "Base.Bag_DuffelBag", fallback = "Base.Bag_ALICEpack", rolls = 7,
        items = {
            {"Base.PetrolCan", 5}, {"Base.JerryCan", 3}, {"Base.BlowTorch", 2}, {"Base.SheetMetal", 2},
            {"Base.Bullets9mmBox", 2}, {"Base.ShotgunShellsBox", 2}, {"OpRebirth.SignalFlare", 1},
        },
    },
    -- game-theory rip-off decoy bag (when a low-trust/monopoly carrier cheats the player!)
    ripoff = {
        container = "Base.Bag_Schoolbag", fallback = "Base.Bag_DuffelBag", rolls = 4,
        items = {
            {"Base.TinCanEmpty", 5}, {"Base.PopEmpty", 4}, {"Base.RippedSheetsDirty", 4}, {"Base.Newspaper", 3},
        },
    },
    -- Class I LZ barter: light survival & food drop from desperate survivors/scouts
    lzBarter = {
        container = "Base.Bag_DuffelBag", fallback = "Base.Bag_Schoolbag", rolls = 7,
        items = {
            {"Base.CannedBolognese", 3}, {"Base.CannedChili", 3}, {"Base.CannedCorn", 3}, {"Base.Bandage", 3},
            {"Base.Battery", 3}, {"Base.SheetMetal", 2}, {"Base.NailsBox", 2}, {"Base.Bullets9mmBox", 2},
            {"OpRebirth.SignalFlare", 2}, {"Base.Antibiotics", 1},
        },
    },
    -- Class II LZ medical supply crate
    lzMeds = {
        container = "Base.Bag_MedicalBag", fallback = "Base.Bag_DuffelBag", rolls = 9,
        items = {
            {"Base.FirstAidKit", 3}, {"Base.Antibiotics", 4}, {"Base.Disinfectant", 3}, {"Base.Bandage", 5},
            {"Base.SutureNeedle", 3}, {"Base.PillsBeta", 3}, {"Base.Pills", 3}, {"Base.AlcoholWipes", 4},
        },
    },
    -- Class II LZ ammo & tactical gear crate
    lzAmmo = {
        container = "Base.Bag_ALICEpack_Army", fallback = "Base.Bag_DuffelBag", rolls = 9,
        items = {
            {"Base.556Box", 4}, {"Base.308Box", 3}, {"Base.ShotgunShellsBox", 4}, {"Base.Bullets9mmBox", 4},
            {"Base.Bullets45Box", 3}, {"OpRebirth.SignalFlare", 3}, {"Base.Battery", 2},
        },
    },
    -- Class III LZ heavy-lift industrial & military supply drop
    lzHeavy = {
        container = "Base.Bag_ALICEpack_Army", fallback = "Base.Bag_DuffelBag", rolls = 12,
        items = {
            {"Base.556Box", 3}, {"Base.ShotgunShellsBox", 3}, {"Base.FirstAidKit", 2}, {"Base.Antibiotics", 2},
            {"Base.SheetMetal", 3}, {"Base.BlowTorch", 2}, {"Base.EngineParts", 3}, {"Base.ElectronicsScrap", 3},
            {"Base.Sledgehammer", 1}, {"OpRebirth.SignalFlare", 2}, {"OpRebirth.StrikeBeacon", 1},
        },
    },
}

-- Parts that can be pulled out of a wreck (CrashSalvage): each one is placed with this chance in percent.
Catalog.SALVAGE = {
    {"Base.SheetMetal", 70}, {"Base.SheetMetal", 40}, {"Base.SmallSheetMetal", 70}, {"Base.ScrapMetal", 80},
    {"Base.ScrapMetal", 50}, {"Base.MetalPipe", 50}, {"Base.Wire", 60}, {"Base.ElectronicsScrap", 60},
    {"Base.ElectronicsScrap", 35}, {"Base.EngineParts", 40}, {"Base.Aluminum", 45}, {"Base.CarBattery1", 15},
}

Catalog.WRECK = {utility = "wreckMilitary", gunship = "wreckMilitary", scout = "wreckMilitary", heavy = "wreckMilitary",
                 civil = "wreckCivil", police = "wreckCivil", light = "wreckCivil"}

---------------------------------------------------------------- signal flares and leaflets
Catalog.FLARE_ITEM = "OpRebirth.SignalFlare"
Catalog.LEAFLET_ITEM = "OpRebirth.Leaflet"
Catalog.FLARE_CALLS = 3   -- radio lines of a friendly crew answering a flare (UI_OpRebirth_Call_flare_<n>)
Catalog.MAYDAY_CALLS = 3  -- a crew going down (UI_OpRebirth_Call_mayday_<n>)
-- strike beacon: a one-shot radio beacon from a military wreck that calls one airstrike where it's
-- pointed (StrikeBeacons). The jet's pilot answers with one of BEACON_CALLS lines.
Catalog.BEACON_ITEM = "OpRebirth.StrikeBeacon"
Catalog.BEACON_CALLS = 3
Catalog.LURE_ITEM = "OpRebirth.LurePod"
Catalog.LURE = {
    seconds = 180,     -- real seconds an acoustic lure screams before its battery dies
    pulseEvery = 4,    -- real seconds between alarm blasts
    noise = 140,       -- tiles; zombie hearing radius of each blast
    reach = 4,         -- tiles; player must be this close to shut it off
    scrap = {{"Base.Battery", 1}, {"Base.ElectronicsScrap", 2}, {"Base.Wire", 1}},
}
Catalog.MANHUNT_SPOT_CALLS = 2
Catalog.SPOTTER_CALLS = {strike = 2, aid = 2}
Catalog.GHOST_NOTES = 3
Catalog.BLACKBOX_ITEM = "OpRebirth.BlackBox"
Catalog.BLACKBOX = {chance = 75, siteRange = {260, 560}, standing = 12}
Catalog.FINALE_CALLS = 3
-- Lines a crew speaks in a story moment instead of its event's own (UI_OpRebirth_Call_<key>_<n>):
-- hunting whoever shot their friends down, coming back to a flare, saved by one.
Catalog.STORY_CALLS = {revenge = 3, comeback = 2, lostsaved = 2}

-- Crews: every flight is flown by a named crew from its event's pool. The same crews come back day
-- after day until they go down, and late in the outbreak some military crews go rogue and come
-- back as raiders (Story.lua). Jets and set-piece formations fly without a callsign.
Catalog.CREW_POOL = {
    patrol = "army", relief = "army", heavylift = "army", nightwatch = "army", rescue = "army", sling = "army",
    scouts = "army", curfew = "army", insertion = "army", cleanup = "gunship", news = "news", police = "police",
    medevac = "medevac", sar = "medevac", supplyrun = "civil", stragglers = "civil", dogfight = "civil",
    lost = "civil", hijackers = "rogue", deserters = "rogue", lookout = "rogue", collector = "rogue", herder = "rogue",
    stand_military = "gunship", stand_survivors = "civil", stand_raiders = "rogue", intercept = "gunship", roguejet = "rogue",
    firefighter = "civil", sprayer = "civil", manhunt = "police", panicevac = "civil",
    jettison = "army", luredrop = "army", convoy = "gunship", midair = "army", spotter = "army",
    smuggler = "civil", joyrider = "civil",
    refuel = "rogue", lz_trade = "civil", airwar_jet = "gunship",
}
Catalog.CALLSIGNS = {
    army = {"Knox 1-1", "Knox 1-2", "Knox 2-1", "Knox 2-4", "Jayhawk 3", "Ironhorse 6"},
    gunship = {"Reaper 3", "Reaper 4", "Saber 1"},
    news = {"Sky 7"},
    police = {"Air One", "Eagle 2"},
    medevac = {"Dustoff 2", "Lifeline 1"},
    civil = {"Blue Robin", "November 4-4-Kilo", "Two-Tone", "Daisy Mae"},
    rogue = {"Black Dog", "Crowbar"},   -- raiders who were never anyone's crew
}
Catalog.DEFECTORS = 2      -- military crews that go rogue when the aftermath begins
-- Crews whose loss sends a search-and-rescue flight to their wreck
Catalog.SEARCHED = {army = true, gunship = true, medevac = true, police = true, news = true}  -- the last evacuation's notice to every player (UI_OpRebirth_Call_finale_<n>)

-- Sides: who a crew flies for. Each player has a standing with each side (-100 to 100), changed by
-- what they do to that side's crews (Sides.lua). Rogue crews fly with the raiders, whoever they were.
Catalog.SIDES = {"military", "survivors", "raiders"}
Catalog.SIDE_OF_POOL = {army = "military", gunship = "military", medevac = "military", police = "military",
                        news = "survivors", civil = "survivors", rogue = "raiders"}
Catalog.STANDING = {
    start = {military = 10, survivors = 0, raiders = 0},
    drift = 2,            -- points a day back toward the start
    firedAt = -20,        -- shooting at a side's aircraft (once per flight)
    firedAtRaiders = -10,
    downedRaiders = {military = 10, survivors = 10, raiders = -30},
    saved = {survivors = 25, military = 5},   -- guiding a lost crew down with a flare
    friendly = 25,        -- at or above: the side answers flares more often
    hostile = -25,        -- at or below: the side won't come to your flares
}
-- What each crew is like: shown in the flight log, and used by later features (trading, raids).
Catalog.TRAITS = {
    ["Two-Tone"] = "fair", ["Daisy Mae"] = "medic", ["Blue Robin"] = "skittish", ["Sky 7"] = "talker",
    ["Crowbar"] = "extortionist", ["Black Dog"] = "herder", ["Dustoff 2"] = "careful", ["Reaper 3"] = "trigger",
    ["Knox 1-1"] = "byTheBook", ["Jayhawk 3"] = "oldHand", ["Air One"] = "byTheBook", ["Lifeline 1"] = "medic",
}
Catalog.POOL_TRAITS = {army = "byTheBook", gunship = "trigger", news = "talker", police = "byTheBook",
                       medevac = "careful", civil = "scrounger", rogue = "raider"}

-- Your base: where players spend their nights, and how visible it is from the air (Base.lua).
Catalog.BASE = {
    cell = 30,            -- tiles; nights are counted in squares this size
    nightFrom = 20, nightTo = 6,
    homeMin = 20,         -- night hours (decaying) a square needs before it is a base: about three nights
    homeDecay = 0.75,     -- each day, older nights count for less
    share = 60,           -- tiles; players whose homes are this close share one base
    scan = 20,            -- tiles around the base looked at for lights, generators and fires
    sources = 40,         -- tiles; gunfire and running engines this close count
    near = 60,            -- tiles; the base is only looked at while one of its people is this close
    forgetDays = 7,       -- a base nobody has slept at for this long is forgotten
    seenNear = 400,       -- tiles; a crew passing this close to a noticeable base talks about it
    seenGap = 12,         -- game hours between crews talking about the same base
}
-- Signature: points a base earns each game hour from what can be seen or heard from the air.
-- It fades by about a third a day, and its tier decides how much attention the base gets.
Catalog.SIGNATURE = {
    lights = 2,           -- a lit room at night with a window not covered by curtains or sheets
    generator = 2, generatorOutside = 1,
    fireDay = 3, fireNight = 5,
    shotsPerPoint = 3, shotsMax = 6,
    engine = 2,
    decay = 0.9832,       -- per hour: (2/3) ^ (1/24)
    max = 100,
    tiers = {{id = "hidden", from = 0}, {id = "seen", from = 15}, {id = "known", from = 40}, {id = "landmark", from = 70}},
    sensitivity = {0.5, 0.75, 1, 1.4, 2},   -- by the Base visibility sandbox option
}
-- Raiders and bases (Raids.lua): a base that stands out may get a visit from a raider lookout. If it
-- gets home, the raiders send a note asking for food; pay and they leave you alone a while, refuse and
-- they lead a crowd of the dead to your door. Raids never damage the base itself.
Catalog.RAIDS = {
    scoutChance = {hidden = 0, seen = 5, known = 25, landmark = 60},   -- percent a day, by the base's tier
    eyedBonus = 2,          -- raiders flying past already talked about the base: chance times this
    homeRange = 300,        -- tiles; raiders only come while someone is this close to the base
    reportAt = 600,         -- tiles; a lookout this far from the base on its way home has told the others
    quietPercent = 50,      -- downed lookouts that never got a word out (nobody comes looking for the shooter)
    demandAfter = {12, 36}, -- game hours from the lookout's report to the demand
    dropSpread = {14, 22},  -- tiles from the base to the drop spot
    cans = {2, 4},          -- cans asked for: the first time, and the most they ever ask
    dueHour = 18,           -- the collector comes at this hour the day after the demand
    pickup = 3,             -- tiles around the drop spot the collector takes cans from
    tributeDays = 7,        -- paid: left alone this long
    dragAfter = {4, 20},    -- game hours from a refusal to the horde drag
    dragReach = 200,        -- tiles from the base to look for a crowd
    dragLeast = 30,         -- the smallest crowd worth dragging
    dragSpeed = 1.0,        -- tiles a second the herder leads the crowd at
    dragLoiter = 20,        -- seconds over the crowd before it sets off
    dragCircle = 120,       -- seconds circling the base at the end
    loudspeaker = 70,       -- tiles the herder's loudspeaker carries
    wary = -50,             -- raiders' standing at or below which they leave the base alone
    forgetDays = 7,         -- days hidden before the raiders forget the base
    groundDamage = 2,       -- a landed aircraft takes this many times the damage
    retryHours = 48,        -- how long a raid waits for someone to come home
    noFireNear = 40,        -- tiles; a wreck this close to a base doesn't start a fire
}
Catalog.RAID_CALLS = {demand = 2, paid = 2, refused = 2, herding = 2}   -- UI_OpRebirth_Call_<key>_<n>
Catalog.SEEN_CALLS = 2    -- lines for each cause (UI_OpRebirth_Call_seen_<cause>_<n>)
Catalog.EYED_CALLS = 2    -- raiders talking about a base (UI_OpRebirth_Call_eyed_<n>)
Catalog.FIRED_CALLS = 3   -- a friendly crew taking fire (UI_OpRebirth_Call_firedat_<n>)

-- Our own wreck and crate models: static vehicles like the game's burnt-out cars (no engine, wheels or
-- key) with a hold for the loot. A crash leaves the wreck with the crew's kit inside (CrashWrecks); a
-- supply drop lands as the crate with its bag inside (DropCrates). Where there is no room for one the
-- loot lies on the ground as before. skins: the wreck's paint for each WRECK loot table.
Catalog.MODELS = {
    wreck = "Base.OpRebirthWreck", wreckPart = "OpRebirthWreckage",
    skins = {wreckMilitary = 0, wreckCivil = 1},
    wreckReach = 10,    -- tiles from the crash to look for open ground the wreck fits on
    wreckClear = 6,     -- never comes down within this many tiles of a player
    crate = "Base.OpRebirthCrate", cratePart = "OpRebirthCrate",
    crateClear = 2,
    -- breaking down an empty crate gives back its wood (item, count)
    crateWood = {{"Base.Plank", 3}, {"Base.Nails", 6}},
    breakReach = 4,     -- tiles from the crate the player must be
    -- a crash nobody was near enough to see is kept, and its wreck is set down when a player gets close
    sitesKept = 12, siteDays = 60, siteReach = 55,
}

-- Vehicles a sling-load drop can bring, by vehicle script; missing ones are skipped.
Catalog.SLING_VEHICLES = {"Base.PickUpTruck", "Base.PickUpVan", "Base.SUV", "Base.OffRoad", "Base.CarStationWagon"}

-- Who sees a signal flare in each phase, with weights. Anyone can: late in the outbreak that includes
-- crews you would rather not meet. An event whose group Mix is 0 never answers.
Catalog.FLARE_ANSWER = {
    evacuation = {police = 3, medevac = 3, news = 1, patrol = 2},
    response   = {relief = 5, patrol = 3, cleanup = 2, scouts = 1},
    aftermath  = {supplyrun = 4, stragglers = 3, hijackers = 2, deserters = 1},
}

-- Flights that throw leaflets out while they work, and how many leaflet texts each phase has
-- (UI_OpRebirth_Leaflet_<phase>_<n>_Title and _Text).
Catalog.LEAFLET_EVENTS = {police = true, news = true, patrol = true, relief = true, scouts = true,
                          supplyrun = true, stragglers = true}
Catalog.LEAFLETS = {evacuation = 4, response = 4, aftermath = 4}

-- Crew of a crashed aircraft, as vanilla outfits; the first that exists is used.
Catalog.CREW = {
    utility = {"AirCrew", "ArmyCamoGreen", "ArmyCamoDesert"},
    gunship = {"AirCrew", "ArmyCamoGreen"},
    scout = {"ArmyCamoGreen"},
    civil = {"AirCrew", "Doctor"},
    police = {"Police", "PoliceState"},
    light = {"AirCrew", "Generic02"},
    heavy = {"AirCrew", "ArmyCamoGreen"},
}

function Catalog.event(id) return Catalog.BY_ID[id] end
function Catalog.aircraft(id) return Catalog.AIRCRAFT[id] end

-- Where a flight aims within reach of its player, from the zombie heat map: "horde" (the biggest crowd
-- nearby) or "quiet" (the emptiest spot). Events not listed fly to the player (hostile crews hunt players).
Catalog.AIM = {
    patrol = {kind = "horde", reach = 90}, scouts = {kind = "horde", reach = 120},
    cleanup = {kind = "horde", reach = 90}, jets = {kind = "horde", reach = 300},
    relief = {kind = "quiet", reach = 25}, supplyrun = {kind = "quiet", reach = 25},
    heavylift = {kind = "quiet", reach = 30}, nightwatch = {kind = "horde", reach = 90},
    -- an airstrike only bombs a real crowd, and never one within `clear` tiles of a player
    airstrike = {kind = "strike", reach = 220, clear = 40, least = 5},
    -- firebreak jets each take a different crowd (`spread` tiles apart), and stay well clear of players
    firebreak = {kind = "strike", reach = 320, clear = 60, least = 4, spread = 40},
    sling = {kind = "quiet", reach = 40},
    firefighter = {kind = "fire", reach = 65},
    sprayer = {kind = "horde", reach = 100},
    panicevac = {kind = "horde", reach = 80},
    luredrop = {kind = "quiet", reach = 65},
    convoy = {kind = "horde", reach = 110},
    midair = {kind = "quiet", reach = 80},
    spotter = {kind = "horde", reach = 120},
    smuggler = {kind = "quiet", reach = 35},
    sonicboom = {kind = "horde", reach = 250},
    gunrun = {kind = "strike", reach = 200, clear = 35, least = 5},
}

-- The land under the player steers which flight comes (the game's foraging zones). Each kind of
-- land multiplies the events' weights: towns get news, police, air ambulances and gunships; woods
-- get scouts and lost survivors' helicopters; farmland gets supply drops; roads get patrols.
Catalog.ZONE_KINDS = {
    TownZone = "town", TrailerPark = "town",
    Forest = "forest", DeepForest = "forest",
    Farm = "rural", FarmLand = "rural", Vegitation = "rural",
    Nav = "road",
}
Catalog.ZONE_BIAS = {
    town   = {news = 2, police = 2, medevac = 2, cleanup = 1.5, hijackers = 1.3, scouts = 0.5, supplyrun = 0.7,
              manhunt = 2.2, panicevac = 2.2, sprayer = 1.6, firefighter = 1.4, joyrider = 1.2, gunrun = 1.4},
    forest = {scouts = 2.5, stragglers = 2, patrol = 1.2, news = 0.3, police = 0.3, medevac = 0.4, cleanup = 0.6, relief = 0.6,
              firefighter = 1.8, ghost = 1.6, smuggler = 1.5, spotter = 1.5, midair = 1.3},
    rural  = {relief = 2, supplyrun = 2, stragglers = 1.3, jets = 1.3, news = 0.6, police = 0.5,
              sprayer = 2.0, jettison = 1.5, luredrop = 1.6, smuggler = 1.6, ghost = 1.4, joyrider = 1.3},
    road   = {patrol = 1.5, police = 1.5, cleanup = 1.2,
              convoy = 2.8, manhunt = 1.8, jettison = 1.4, luredrop = 1.4, gunrun = 2.0},
}

-- Background traffic: the most aircraft crossing the distant sky at once, by Background traffic.
Catalog.BACKGROUND = {0, 2, 4, 7}

---------------------------------------------------------------- who holds the sky (added in 0.10.0)
-- Towns that name the sectors near them. Louisville is the city: the sectors around it fall first.
Catalog.TOWNS = {
    {name = "Louisville", x = 12800, y = 2300, city = true},
    {name = "Muldraugh", x = 10650, y = 9850},
    {name = "West Point", x = 11900, y = 6900},
    {name = "Riverside", x = 6450, y = 5350},
    {name = "Rosewood", x = 8150, y = 11650},
    {name = "March Ridge", x = 10000, y = 12750},
    {name = "Fallas Lake", x = 7300, y = 8350},
}

Catalog.TERRITORY = {
    size = 1500,                 -- tiles across a sector
    townReach = 1100,            -- a sector is named after a town this close to its centre
    cityReach = 2200,            -- sectors this close to the city fall first
    cityFall = {2, 6},           -- days into the military response that the city's sectors fall
    fallFrom = 0.25, fallTo = 1.25,   -- the rest fall over this share of the response (past its end too)
    townLater = 3,               -- days a town's garrison holds out longer
    successor = {{"survivors", 40}, {"raiders", 35}, {"none", 25}},   -- who has the sky after the army
    claimers = {{"survivors", 55}, {"raiders", 45}},                  -- who moves into an empty sky
    claimChance = 60,            -- % that someone moves into an empty sector when it comes up
    contestDays = {6, 14},       -- days between fights for a sector
    holdChance = 55,             -- % a side keeps its sector in a fight (before the players' doing)
    armyHold = 35,               -- % the army keeps one for a few more days
    armyDelay = {3, 7},
    armyMaxDelay = 18,           -- days after its fall day that the army is gone from a sector for good
    pressureWeight = 2,          -- hold chance points per point of pressure
    pressureMax = 20,
    pressureDecay = 0.9,         -- pressure kept from one day to the next
    -- what players do pushes a side's hold on the sector it happens in
    push = {firedAt = -1, downed = -4, flare = 1, saved = 3, clash = 3},
    -- event weights by who holds the sky (rows: the owner; columns: the side the event flies for)
    bias = {
        military  = {military = 2.5, survivors = 1, raiders = 0.4},
        survivors = {military = 0.8, survivors = 2.5, raiders = 0.8},
        raiders   = {military = 0.5, survivors = 0.6, raiders = 2.5},
        none      = {military = 0.8, survivors = 1, raiders = 1.3},
    },
    raidFactor = {military = 0.3, survivors = 0.8, raiders = 1.8, none = 1},   -- raiders looking for bases
    newsReach = 2500,            -- tiles: fights this close to a player (or at a base) make the morning report
    pools = {military = "gunship", survivors = "civil", raiders = "rogue"},
    fallen = {military = "ArmyCamoGreen", survivors = "Generic02", raiders = "Generic04"},
    gear = {military = "wreckMilitary", survivors = "wreckCivil", raiders = "wreckHostile"},
    reward = {military = "relief", survivors = "supplyrun"},
    aircraft = {military = "gunship", survivors = "light", raiders = "utility"},   -- what a side loses in a battle

    -- last stands: rare, and only loud if you go there
    stand = {
        chance = 50,             -- % of the fights for a player's sector that become a last stand
        gapDays = 7,             -- days at least between last stands
        hours = {7, 18},         -- they start in daylight
        length = 5,              -- game hours a stand lasts if nobody ends it
        from = 140, to = 260,    -- tiles from the player to the building held
        loaded = 110,            -- tiles: closer than this a player is "there" and the fight is real
        help = 40,               -- tiles: closer than this a player is helping
        radius = 35,             -- tiles: the dead this close wear the hold down
        noise = 120,             -- tiles the shooting is heard (only while a player is there)
        attackers = 8, attackerBatch = {2, 3}, attackerFrom = 25, attackerTo = 40,
        attackerOutfits = {"Survivalist", "Generic04", "Generic05"},
        drainBase = 3, drainPerZombie = 0.4, drainCap = 14,
        helpCut = 0.5, helpBonus = 2, assaultPerHelper = 6,
        sortieEvery = 3,         -- ten-minute ticks between the defenders' aircraft coming back
        gunRunAt = 6,            -- ticks before raiders try a gun run on the defenders' aircraft
        standing = 6,            -- standing with the side a helper fought for
        baseWait = 2,            -- days a fight at someone's base waits for them to come home
        callReach = 1200,        -- tiles: players this close hear the stand on the radio
        callLines = 2, endLines = 2,
        markSeconds = 900,
        inbound = 500,
    },

    -- air battles: a few times a game week, and most of them far off
    battle = {
        chance = {0, 15, 35, 60},     -- % a day, by the Air battles option (Off, Rare, Sometimes, Often)
        hours = {7, 21},
        closeChance = 15,             -- % close enough to watch
        far = {450, 1100},            -- tiles from the player to a far battle
        close = {70, 120},            -- ... and to a close one
        downAfter = {1, 3},           -- ten-minute ticks from the first shots to the kill (far battles)
        bursts = {4, 9},              -- bursts of distant gunfire heard
        interceptShare = 40,          -- % of military response battles that are a jet against a gunship
        rogueShare = 30,              -- % of aftermath battles that are deserter jets fighting
        jetRange = 60,                -- tiles: a jet fires when it is this close
        duel = {12, 30},              -- seconds of a close helicopter fight before somebody goes down
        heliRange = 70,
        rogueNear = 350,              -- tiles: deserter jets fight as they pass this close to a player
        rogueFall = 800,              -- ... and the one hit goes down this far from everyone
        jetPass = {140, 260},         -- tiles from the player that a jet on its way to a far battle passes
        jetInbound = 2200,
        inbound = 300,
        callReach = 2000,             -- tiles: radios this close pick up a battle
        lines = 2,
        giveUpHours = 2,
    },
}

---------------------------------------------------------------- sky economy, game theory & LZ classes (added in 0.13.0)
-- Microeconomics + Repeated Prisoner's Dilemma across the three air factions (Market.lua).
-- Fuel is the real post-apocalypse commodity: active carriers burn fuel on sorties and siphon real
-- gas pumps (never parked cars). Competitive markets keep prices fair; oligopolies form cartels or
-- erupt into Bertrand price wars when one firm cheats; monopolies price-gouge and risk ripping you off.
Catalog.MARKET = {
    startFuel = {military = 85, survivors = 55, raiders = 48},
    startFleet = {military = 6, survivors = 4, raiders = 4},
    strategy = {military = "grim", survivors = "generous", raiders = "opportunist"},
    burnPerFlight = 2.5,              -- fuel reserve burned per sortie
    pumpGain = 18,                    -- fuel reserve gained from a successful gas-station refuel raid
    pumpDrain = 40,                   -- real piped fuel units siphoned from a loaded gas station pump
    pumpScan = 160,                   -- tiles around a player to scan for real gas pumps
    stepHours = 12,                   -- game hours between Game Theory cartel/cheat evaluations
    undercutHours = 36,               -- duration of a Bertrand price-war discount
    tensionDecay = 3,                 -- tension points cooled per step when both sides cooperate
    thresholds = {pricewar = 30, war = 65},
    markup = {competitive = 1.0, oligopoly = 1.25, monopoly = 1.65, pricewar = 0.78, collapsed = 2.0},
    airWarChance = {0, 20, 50, 85},   -- % chance to launch a visible Air War when tension >= war, by AirWars option
    ripoffBase = {military = 0, survivors = 2, raiders = 22},   -- base % rip-off risk before monopoly/trust adjustments
    saturationDecay = 0.82,           -- daily decay of diminishing-marginal-utility trade saturation
    minFuelLiters = 1.5,              -- minimum liters of Petrol in a gas can / jerrycan to count as 1 fuel unit
    -- Price elasticity of demand |Ed|: inelastic survival essentials (meds/ammo) get gouged harder under monopoly!
    elasticity = {food = 1.40, meds = 0.35, ammo = 0.55, tools = 1.10, support = 0.45},
    -- Comparative advantage (relative opportunity cost multiplier per faction & commodity)
    comparative = {
        military  = {ammo = 0.72, support = 0.75, tools = 1.00, meds = 1.15, food = 1.35},
        survivors = {food = 0.72, meds = 0.78, tools = 0.85, support = 1.25, ammo = 1.35},
        raiders   = {ammo = 0.88, tools = 0.90, food = 0.95, meds = 1.35, support = 1.40},
    },
    -- Negative externality (social cost: noise/horde/visibility impact not paid by the carrier)
    externality = {light = 1, civil = 2, utility = 3, heavy = 4, jet = 5},
    -- Marginal/variable cost threshold for the firm Shutdown Rule (P < AVC -> carrier suspends sorties)
    shutdownFuel = 12,
}

-- Tiered Landing Zone Class System (LZ.lua): simple 1-click Class I clearing, then Metalworking upgrades
-- (Metal Sheets + Welding Torch) unlock nicer helicopters, better crates, night ops and lower fees.
Catalog.LZ = {
    maxPerPlayer = 1,
    clearRadius = 3,                  -- 3x3 open ground required to mark a Class I LZ
    nearReach = 8,                    -- tiles from pad center to right-click upgrade/manage or leave fuel cans
    orderCooldownHours = 6,           -- game hours between radio orders on the same LZ
    classes = {
        [1] = {
            id = 1, nameKey = "UI_OpRebirth_LZ_Class1",
            sheets = 0, torchUses = 0,
            sigBonus = 1.0, sigLights = 0, surcharge = 1.35,
            aircraft = "light",       -- desperate survivors, light scouts & smugglers only
            nightOk = false, weatherOk = false,
        },
        [2] = {
            id = 2, nameKey = "UI_OpRebirth_LZ_Class2",
            sheets = 4, torchUses = 4,
            sigBonus = 2.5, sigLights = 0, surcharge = 1.0,
            aircraft = "utility",     -- Black Hawks, medevacs & utility supply haulers
            nightOk = false, weatherOk = false,
        },
        [3] = {
            id = 3, nameKey = "UI_OpRebirth_LZ_Class3",
            sheets = 6, torchUses = 6,
            sigBonus = 2.5, sigLights = 2.5, surcharge = 0.85,
            aircraft = "heavy",       -- heavy-lift, elite tactical transports, night & rough weather
            nightOk = true, weatherOk = true,
        },
    },
    services = {
        {id = "barter_basic", minClass = 1, baseFuel = 1, good = "food", loot = "lzBarter",
         sides = {"survivors", "raiders"}, aircraft = "light", minStanding = -25},
        {id = "supply_meds",  minClass = 2, baseFuel = 2, good = "meds", loot = "lzMeds",
         sides = {"survivors", "military"}, aircraft = "civil", minStanding = -10},
        {id = "supply_ammo",  minClass = 2, baseFuel = 2, good = "ammo", loot = "lzAmmo",
         sides = {"military", "raiders"}, aircraft = "utility", minStanding = -15},
        {id = "water_drop",   minClass = 2, baseFuel = 1, good = "support", event = "firefighter",
         sides = {"survivors", "military"}, aircraft = "utility", minStanding = 0},
        {id = "supply_heavy", minClass = 3, baseFuel = 3, good = "tools", loot = "lzHeavy", crates = 2,
         sides = {"military", "survivors"}, aircraft = "heavy", minStanding = 10},
        {id = "air_support",  minClass = 3, baseFuel = 3, good = "support", event = "gunrun",
         sides = {"military"}, aircraft = "jet", minStanding = 15},
    },
}

return Catalog
