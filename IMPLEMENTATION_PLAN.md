# Implementation Plan & Handoff — Godot FPV Fixed-Wing Simulator

This document tracks **completed progress**, **handoff notes for the next model**, the **remaining tasks to finish the Lean MVP**, and the **Post-MVP expansion roadmap** aligned with `AGENTS.md`.

---

## 1. Handoff Summary & Progress So Far

### Completed MVP Tasks (`[x]`)

- **`[x]` Task 1.0 — Headless Class-Cache Bootstrap & Autoload Test Harness**
  - `tests/run_headless.sh` automatically runs `godot --headless --path "$PROJECT_DIR" --editor --import` when `.godot/global_script_class_cache.cfg` is absent.
  - Added `tests/headless/HeadlessTestRunner.tscn` + `HeadlessTestRunner.gd` so headless test suites (`RefCounted` classes implementing `run() -> int`) execute with full `SceneTree` and `SimEventBus` autoload context and return explicit process exit codes (`0` / `1`).

- **`[x]` Task 1.1 — Rule A Seam Cleanup & Direct Acro Free-Flight Boot**
  - Removed all `FixedWingParams` references from `src/app/SimMain.gd` and `src/ui/RuntimeTunerPanel.gd`; presets load as generic `Resource` instances routed through `flight_model.apply_params()` and `assist_controller.apply_params()`.
  - Strongly typed `src/core/state/SimContext.gd` (`WorldManager`, `InputCommandRouter`, `Camera3D`, `DirectionalLight3D`).
  - Defaulted `SimMain`, `ControlCommand`, `GamepadSource`, and `ThreePosFlightAssist` to **Pos 0 (`ACRO` pass-through)** in `FreeFlightMode` with `StandardFpvPipeline`, skipping unnecessary lane-evaluation queries when `assist_controller.get_position() == 0`.
  - Connected `FreeFlightMode` to `SimEventBus.aircraft_reset` so pressing `R` (`sim_reset`) resets `elapsed_s` cleanly.
  - Verified in `tests/headless/test_sim_main_contracts.gd`.

- **`[x]` Task 1.2 — Centralized Input Router (Rule B)**
  - Expanded `src/input/InputProfile.gd` (`@export_range` hints already added) with `roll_rate_scale`, `pitch_rate_scale`, `yaw_rate_scale`, configurable `JoyAxis` channels, and per-axis inversions; updated `data/input_maps/default_rc_tx.tres` (AETR) and `data/input_maps/default_gamepad.tres` (Mode 2).
  - Centralized deadzone, cubic expo, rate scaling, and `throttle_min_idle` inside `src/input/InputCommandRouter.gd` (`shape_command()`, `get_active_profile()`, `set_rc_profile()`, `set_gamepad_profile()`, `configure_sources()`).
  - Simplified `RcTransmitterSource.gd` and `GamepadSource.gd` to emit raw normalized axes; added `mode_action` (`M` / gamepad button) and gamepad reset button in `project.godot`.
  - Verified in `tests/headless/test_input_router.gd`.

- **`[x]` Task 1.3 — 6-DOF Fixed-Wing Dynamics & Jolt Terrain Collider**
  - Upgraded `src/simulation/flight/FixedWingFlightModel.gd` & `FixedWingParams.gd` (`@export_group` and `@export_range` hints already added on every tunable float!) with `inertia_diagonal` rotational scaling + Euler gyroscopic precession (`FlightOutput.total_torque_nm`), `adverse_yaw_factor`, `coordinated_turn_gain`, separated post-stall drag + `stall_pitch_drop_gain` / `stall_wing_drop_gain`, wind-aware true airspeed, and gentle surface skid (`ground_contact`) vs. crash (`is_crashed`, `impact_speed_mps` on `FlightOutput` and `TelemetryPacket`).
  - Added `WorldManager.sample_environment()` (`src/world/WorldManager.gd`) performing Jolt `PhysicsDirectSpaceState3D` swept segment raycasts + terrain height/normal sampling outside `FixedWingFlightModel` (preserving Rule C).
  - Added `src/world/terrain/TerrainConfig.gd` and upgraded `src/world/terrain/ProceduralRidgeTerrain.gd` with an indexed `ArrayMesh`, analytical surface normals (`sample_normal()`), valley-to-ridge/cliff vertex coloring, and a Jolt `StaticBody3D` + `ConcavePolygonShape3D` trimesh collider.
  - Verified in `tests/headless/test_flight_physics.gd`.

### Key Environment & Technical Notes for the Next Model
1. **Engine Version:** `Godot Engine v4.7.2.stable` with Jolt Physics at 120 Hz.
2. **Do Not Run `rm -rf .godot` Concurrently With `--check-only`:** Run verification commands sequentially:
   ```bash
   ./tests/run_headless.sh
   godot --headless --path . --quit --check-only
   ```
   When adding a **new script with `class_name`**, run `godot --headless --path . --editor --import > /dev/null 2>&1 || true` once (or `rm -rf .godot && ./tests/run_headless.sh`) so `.godot/global_script_class_cache.cfg` registers the new global class.
3. **Headless Test Convention:** All tests in `tests/headless/test_*.gd` extend `RefCounted`, define `func run() -> int:` returning `0` on pass or `1` on failure, and access the scene tree when needed via `HeadlessTestRunner.current_runner` (always `remove_child()` + `free()` any spawned `Node`s before returning so Godot exits with zero ObjectDB/RID leak warnings).
4. **Property Introspection Ready:** Both `FixedWingParams.gd` and `InputProfile.gd` already have `@export_group(...)` and `@export_range(min, max, step)` metadata on their float properties, so `RuntimeTunerPanel.gd` can dynamically build sliders via `resource.get_property_list()` without any vehicle-specific class checks!

---

## 2. Gemini Model & Settings Matrix (`AGENTS.md` §6)

| Complexity Tier | OpenCode Model & Variant | Thinking Effort | Target Workloads |
| :--- | :--- | :---: | :--- |
| **Heavy Math & Architecture** | `google/gemini-4-carbon#high` | **High** | Core interface boundaries, 6-DOF flight dynamics, PD/envelope assist control laws, curved kinematic lane-assist geometry |
| **Moderate Systems & Shaders** | `google/gemini-4-carbon#medium` | **Medium** | Endless terrain chunk/obstacle streaming, progressive difficulty math, digital HDR/atmospheric shaders (`.gdshader`) |
| **Feature Wiring & UI** | `google/gemini-4-hydrogen#medium` | **Medium** | `RuntimeTunerPanel` reflection & `.tres` save/load, crisp HD `FpvOsd`, `WorldManager` hot-swapping, `RaceTheSunMode` state wiring |
| **Presets, Scripts & Tests** | `google/gemini-3.8-flash#medium` *(or `#low`)* | **Low–Medium** | `.tres` resource presets (`data/`), shell runner updates, headless unit/contract tests (`tests/headless/`) |

---

## 3. Remaining Tasks to Complete Lean MVP (Start Here!)

### `[x]` Task 1.4 — Live `.tres` Parameter Tuner & Crisp Digital HD OSD
- **Recommended Gemini Settings:** **`google/gemini-4-hydrogen#medium`**
- **Files to Edit:** `src/ui/RuntimeTunerPanel.gd`, `src/ui/FpvOsd.gd`, `src/app/SimMain.gd`
- **Implementation Specs:**
  1. **Dynamic `RuntimeTunerPanel` (`src/ui/RuntimeTunerPanel.gd` & `src/app/SimMain.gd`):**
     - Pass `input_router` (or `input_router.get_active_profile()`) alongside `_aircraft_params`, `_assist_params`, `flight_model`, and `assist_controller` in `SimMain.gd` -> `tuner_panel.bind_params(...)`.
     - **Rule A Compliance:** Never reference `FixedWingParams` in `RuntimeTunerPanel.gd`. Introspect `Resource.get_property_list()` (`PROPERTY_USAGE_EDITOR` & `PROPERTY_USAGE_SCRIPT_VARIABLE`, parsing `PROPERTY_HINT_RANGE` `"min,max,step"` strings) inside a `ScrollContainer` to dynamically render grouped sliders (`TYPE_FLOAT` / `TYPE_INT`) and checkboxes (`TYPE_BOOL`) for the active aircraft `Resource` and active `InputProfile` (deadzone, expo, rate scales).
     - Push every slider edit immediately via `_flight_model.apply_params(_aircraft_params)` (or router profile update) so changes take effect on the very next physics step.
     - Add **Save Preset (`.tres`)**, **Load Preset (`.tres`)**, and **Reset Defaults** controls using `DirAccess.make_dir_recursive_absolute("user://presets")`, `ResourceSaver.save(res, path)`, and `ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)`. Expose helper methods `save_aircraft_preset(path: String) -> Error` and `load_aircraft_preset(path: String) -> Resource` on `RuntimeTunerPanel` so Task 1.5 can test them headlessly!
  2. **Crisp Modern Digital HD `FpvOsd` (`src/ui/FpvOsd.gd`):**
     - **Rule A Compliance:** Consume only `TelemetryPacket`, `mode_hud: Dictionary`, and `source_id: StringName`.
     - Render a clean digital HD HUD layout (no analog CRT clutter):
       - Custom `_draw()` center watermark/crosshair + artificial horizon pitch/roll indicator driven by `pkt.pitch_deg` and `pkt.roll_deg`.
       - Left/right telemetry blocks: airspeed (`m/s` and `km/h`), groundspeed, throttle `%` bar/readout, AGL & MSL altitude, vertical speed (`VS`), compass heading (`HDG`), AoA (`alpha_deg`), sideslip (`beta_deg`), G-load, active assist label (`ACRO`), input source badge, and `mode_hud` summary (`FREE FLIGHT` elapsed time).
       - High-visibility center-top/bottom status alerts for `pkt.is_crashed` (`CRASHED — PRESS [R] TO RESET`), `pkt.is_stalled` (`STALL WARNING`), and `pkt.lane_warning_level > 0.15` (ready for Phase 2).

### `[x]` Task 1.5 — MVP Headless Preset & UI Verification Suite
- **Recommended Gemini Settings:** **`google/gemini-3.8-flash#medium`** *(or complete in same `google/gemini-4-hydrogen#medium` turn)*
- **Files to Create / Edit:** `tests/headless/test_presets_and_tuning.gd`, `tests/run_headless.sh`
- **Implementation Specs:**
  1. Create `TestPresetsAndTuning` (`extends RefCounted`, `func run() -> int`) verifying:
     - `RuntimeTunerPanel` dynamically generates controls when bound to `default_wing.tres` (`Resource`) and `default_gamepad.tres` (`InputProfile`) with zero errors.
     - Mutating a parameter and saving via `save_aircraft_preset("user://presets/test_mvp_wing.tres")` writes a valid `.tres` file, and `load_aircraft_preset(...)` restores the exact modified value and calls `IFlightModel.apply_params()` (clean up `user://presets/test_mvp_wing.tres` via `DirAccess.remove_absolute()` before exiting).
     - `FpvOsd.render_telemetry()` cleanly handles normal cruise, `is_stalled = true`, and `is_crashed = true` `TelemetryPacket` states without errors or node leaks.
  2. Register `test_presets_and_tuning.gd` in `tests/run_headless.sh` (`[6/6]`).
  3. Run `./tests/run_headless.sh` and `godot --headless --path . --quit --check-only` to close out Phase 1 (MVP).

---

## 4. Post-MVP Phased Expansion (After Task 1.5)

### Phase 2: 3-Position Flight Assist & Curved Predictive Lane-Assist (§3.1 & Rule C)
- **`[x]` Task 2.1 (`google/gemini-4-carbon#high`):** Upgrade `PredictiveLaneEvaluator.gd` to project kinematic curved corridors from velocity vector, airspeed, and bank/turn radius ($R = v^2 / (g \tan \phi)$) with lane-switching hysteresis.
- **`[x]` Task 2.2 (`google/gemini-4-carbon#high` / `google/gemini-4-hydrogen#medium`):** Upgrade `ThreePosFlightAssist.gd` with full PD attitude damping (`level_kp` + `level_kd`) in Pos 1 & 2, AGL floor cushion + predictive lane-assist steering/pitch/throttle blend with `pilot_override_weight` in Pos 2, directional OSD cues, and `DemoAutopilotSource` showcase mode.
- **`[x]` Task 2.3 (`google/gemini-3.8-flash#medium`):** Expand `tests/headless/test_lane_assist.gd` for curved canyon/ceiling/wall traps and pilot stick override.

### Phase 3: SkySurf Mode — Peak-to-Lake Proximity Surfing, Ridge Lift & Multi-Route Portals (Active Focus)

*Note: `RaceTheSunMode` is intentionally sidelined/parked while we nail the core terrestrial **SkySurf** experience.*

- **`[x]` Stage S1 (`google/gemini-4-carbon#medium`):** **True Alpine Scale, Summit Launch & Procedural Micro-Detail Shader**
  - Update fixed-wing FPV camera framing (`-2°` pitch tilt, `96°` FOV, `14,000 m` far clip; tunable in `RuntimeTunerPanel`).
  - Build `src/world/terrain/SkySurfMountainTerrain.gd` + `SkySurfConfig.gd` (`ITerrainProvider`): `1,250–1,500 m` summit-to-lake vertical drop across an `8 km × 10 km` generative Alpine massif + `14 km` outer vista peak ring, featuring high-density close-proximity surf chunks (`~7 m` grid) + outer vista skirt, steep diveable couloirs/arêtes, open meditative alp bowls, and a tranquil **glacial lake basin** at the bottom.
  - Create `assets/shaders/alpine_surface.gdshader`: world-space triplanar rock strata/fractures (`0.4–2 m` micro-scale for visceral close-proximity speed parallax), slope-shedding snowpack, meadow detail, and reflective turquoise lake water.
  - Add/tune high-speed sky-surfing wing aerodynamics (`40–55 m/s` / `145–200 km/h` clean gravity dives) and headless terrain/scale verification.

- **`[ ]` Stage S2 (`google/gemini-4-carbon#medium`):** **Physical Ridge Lift, Leeward Sink, Thermals & OSD Variometer**
  - Extend `ITerrainProvider` + `WorldManager.sample_environment()` with `sample_wind(world_pos: Vector3, base_wind: Vector3) -> Vector3`.
  - Compute real slope-deflected **windward ridge lift** (scaling with wind-to-slope alignment and decaying smoothly with AGL distance from the cliff), subtle **leeward sink**, and **sunlit cirque thermals**.
  - Add a clean variometer / airmass updraft indicator and wind-vector cue to `TelemetryPacket` and `FpvOsd` so pilots can cut throttle and slope-soar upward along windward faces.
  - Add headless soaring physics tests verifying unpowered altitude gain in windward ridge lift.

- **`[ ]` Stage S3 (`google/gemini-4-hydrogen#medium`):** **`SkySurfMode` (`IGameMode`) & Multi-Style Route Portals**
  - Create `src/modes/SkySurfMode.gd` (`IGameMode`) and boot into it by default in `SimMain` (with `M` cycling modes cleanly).
  - Place **3 distinct route portals** per generative massif that naturally invite different flying styles without railroading:
    1. **The Lake Gate (Flow / Dive & Meditative Skim):** Resting on the glacial lake at the foot of the mountain after a `1,300 m` descent and glassy water skim.
    2. **The Windward Ridge Arch (Slope-Soaring / Technical):** Perched high on a windward cliff shoulder—reachable by riding ridge lift and thermals across a saddle.
    3. **The Gorge Cleft (High-Adrenaline Proximity):** Tucked inside a steep hanging-valley couloir/waterfall slot halfway down the flank.
  - Flying through a portal seamlessly generates the next massif (biasing wind/terrain character toward the chosen portal archetype) and resets the wing onto the new summit launch lip with momentum preserved.
  - Add `tests/headless/test_skysurf_mode.gd`.

- **`[ ]` Stage S4 (`google/gemini-4-hydrogen#medium`):** **Generative Alpine Moods, Speed/Proximity Feel & Demo Sky-Surfer**
  - Add generative lighting/atmosphere presets per vista via `IRenderingPipeline` (Morning Alpenglow, Crisp Midday Glacier, Golden-Hour Long Shadows, Valley Cloud-Sea).
  - Add subtle airspeed FOV breathing, optional non-intrusive flow readouts (proximity height ribbon, vertical surfed, vistas linked), and update `DemoAutopilotSource` to surf summit-to-lake lines.

---

### Parked / Later Backlog (Post-SkySurf)

#### Race the Sun Mode Completion (§3.2 — Parked)
- **`[x]` Task 3.1:** Seamless `-Z` terrain chunk recycling and deterministic 3D obstacle colliders in `ProceduralRidgeTerrain.gd`.
- **`[ ]` Task 3.2 (Parked):** Upgrade `RaceTheSunMode.gd` (can later adapt to SkySurf's summit-to-portal stage structure where sinking sunlight creeps up out of the lake basin).
- **`[ ]` Task 3.3 (Parked):** Create `tests/headless/test_race_the_sun.gd`.

#### Multi-Rotor & Extra Rendering Pipelines (Rules A & D)
- **`[ ]` Task 4.1:** Additional `IRenderingPipeline` optical/HDR presets (`GoldenHourHdrPipeline.gd`).
- **`[ ]` Task 4.2:** Add `MultiRotorFlightModel.gd` + `MultiRotorParams.gd` + `data/aircraft/default_quad.tres`.
- **`[ ]` Task 4.3:** Create `tests/headless/test_world_hotswap.gd` verifying fixed-wing <-> multi-rotor interchangeability.
