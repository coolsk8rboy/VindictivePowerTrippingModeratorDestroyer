# Plytz's Knox Airspace — Official GitHub Mirror (Build 42)

**Current version:** `0.14.0` (`v0.14.0`)
**Author:** Plytz
**License:** All rights reserved (see [LICENSE.txt](LICENSE.txt) and [CREDITS.md](CREDITS.md))

This repository is the official standalone GitHub mirror and update channel for **Plytz's Knox Airspace** (`OperationRebirth`) and its optional 3D add-on **Plytz's Knox Airspace 3D** (`OperationRebirth3D`) for Project Zomboid Build 42.

---

## Manual Install or Update (1-Click Download)

1. Close Project Zomboid.
2. Download **[PlytzsKnoxAirspace.zip](https://github.com/coolsk8rboy/VindictivePowerTrippingModeratorDestroyer/raw/main/dist/PlytzsKnoxAirspace.zip)** (SHA-256 in [dist/SHA256SUMS.txt](dist/SHA256SUMS.txt)).
3. Extract both folders (`OperationRebirth` and `OperationRebirth3D`) into your Project Zomboid local mods folder (replacing older copies if updating):
   - **Windows:** `%USERPROFILE%\Zomboid\mods\`
   - **Linux / Steam Deck:** `~/Zomboid/mods/`
   - **macOS:** `~/Zomboid/mods/`
4. Launch Project Zomboid and enable **Plytz's Knox Airspace** in **Mods** (and optionally **Plytz's Knox Airspace 3D** for 3D helicopter models).

## One-Command Windows Updater

With Project Zomboid closed, download [Update-KnoxAirspace.ps1](https://raw.githubusercontent.com/coolsk8rboy/VindictivePowerTrippingModeratorDestroyer/main/Update-KnoxAirspace.ps1) and run:

```powershell
powershell -ExecutionPolicy Bypass -File .\Update-KnoxAirspace.ps1
```

It reads `version.json`, downloads `dist/PlytzsKnoxAirspace.zip`, verifies its SHA-256 checksum, and updates `OperationRebirth` and `OperationRebirth3D` cleanly in `%USERPROFILE%\Zomboid\mods\`.

---

## Required Dependencies (Never Bundled)

- **Base mod (`OperationRebirth`):** requires **Heli Pack** (Workshop `3822141121`) for helicopter models and rotor loops.
- **Optional 3D add-on (`OperationRebirth3D`, Single Player & Multiplayer):** requires **Knox Airspace** + **ZombieBuddy** (Workshop `3619862853`).
  - **Viewpoint** (Workshop `3809306528`) and **Skyhammer Air Support** (Workshop `3813483790`) are optional extras — when installed, Viewpoint 3D view, 3D parachutes, and A-10 flyovers activate automatically.

## Note on Local Copies vs Steam Workshop

Do not enable both a Steam Workshop subscription and a local `Zomboid/mods/` copy of the same mod ID at the same time — unsubscribe from the Workshop copy if switching to the GitHub mirror.