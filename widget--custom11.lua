# NEXUS HUD + SAGA Autopilot — Package README

## Files in this package

| File | Purpose |
|------|---------|
| `widget--custom15.lua` | **Main file.** SAGA Autopilot v1.3.5 + HUD. All flight logic lives here. |
| `widget--custom1.lua` | Solar System map panel |
| `widget--custom2.lua` | AR Damage overlay panel |
| `widget--custom2 (platform hud).lua` | Platform variant of AR Damage |
| `widget--custom3.lua` | Traveler+ bookmark & route browser |
| `widget--custom4(custom).lua` | User-configurable HUD slot |
| `widget--custom5–11, 14.lua` | Additional HUD panel slots |
| `AutopilotRoutes.lua` | Saved multi-waypoint autopilot routes |
| `BookmarksPOI.lua` | Community points-of-interest |
| `BookmarksCustoms.lua` | Player personal bookmarks |
| `NEXUS.conf` | NEXUS framework config & colour palette |
| `script for FuelTanks on Programming Boards.json` | Standalone fuel monitor — paste into a Programming Board (not the flight seat). See note below. |

---

## Changes from upstream SAGA 1.3.5

### 1. AGG altitude is now pilot-owned
The autopilot **no longer calls `setTargetAltitude()`** on the Anti-Gravity Generator
during flight. Previously it overrode the pilot's manually-set AGG altitude every tick,
causing a tug-of-war. Now the AGG altitude you set via `/aggAlt <metres>` or the HUD
slider persists exactly as you left it.

The `aggAP` flag (whether an active AGG bubble is available for approach/landing logic)
still works as before — only the altitude *writes* were removed.

### 2. Space `/goto` stops 5 km from the target
`spacePointOffset` has been raised from 2 000 m to **5 000 m**. When you type
`/goto ::pos{...}` for a point in space the craft will brake and stop 5 km away,
giving a safe buffer around stations, asteroids, or other targets. You can change this
value in the export parameters at the top of `widget--custom15.lua`.

### 3. Level before engine engagement on surface takeoff
When the autopilot engages while the construct is on the ground, it now waits until
**pitch and roll are both within ±5 degrees** before allowing the main engines to fire.

**Why this matters:** the autopilot's `initTurn` phase rotates the craft to face the
target before flying. If the adjustors are not perfectly balanced the rotation can leave
the nose pitched downward. Previously the engines would then fire and drive the front of
the craft into the terrain. Now the craft holds brakes, activates ground-engine altitude
stabilisation (hover/vertical-boosters), and waits for the rotation to settle level
before releasing thrust.

The tolerance is `LEVEL_TOLERANCE = 5` degrees (editable near line ~3855 of
`widget--custom15.lua`).

### 4. Telemeter auto-discovery
`scanLinks()` now detects a linked `TelemeterUnit` and stores it as `links.telemeter`.
The surface level-check (fix 3) uses the telemeter's downward raycast to confirm the
construct is physically on the ground (`distance ≤ 50 m`). If no telemeter is linked
the code falls back to an altitude threshold so behaviour degrades gracefully.

**To use:** link a Telemeter element to the control unit in the DU build menu. The script
finds it automatically — no config change needed.

---

## Fuel Tanks Programming Board

`script for FuelTanks on Programming Boards.json` is a separate DU script export.
To install it:
1. Place a **Programming Board** on your construct (not the flight seat).
2. Link your fuel tank elements to the programming board.
3. Open the programming board, go to the Lua editor, click **Import**, and paste the
   JSON contents.
4. Activate the programming board. It runs independently of the NEXUS HUD.

---

## Quick-start for new developers

1. Read the file-level header at the top of `widget--custom15.lua` for architecture overview.
2. Key entry points: `onSystemUpdate()` (per-tick), `onTimerAPU()` (AP state machine),
   `AutoPilot:planRoute()` (route builder), `scanLinks()` (hardware discovery).
3. All shared state lives in the `globals` table — see the annotated definition near
   the top of the file.
4. The DU Lua API reference is the `api-mockup/` folder from
   `https://github.com/dual-universe/lua-examples`.
