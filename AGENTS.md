# AGENTS.md — Godot FPV Fixed-Wing Simulator

## 1. Project Overview & Goals
We are building an open-source **FPV fixed-wing flight simulator** in **Godot 4.6+ / 4.7+** (Jolt Physics default for 3D scene/collision queries where applicable, with deterministic fixed-timestep simulation math).

Primary architectural priorities:
1. **Modular flight models:** Clean interface contracts so fixed-wing aerodynamics and future **multi-rotor** models plug into the same simulation runner without coupling UI or world systems to vehicle-specific code.
2. **Hot-swappable terrain and rendering pipelines:** Terrain generators and FPV rendering/shader pipelines can be swapped or reloaded at runtime without rewriting flight physics or game modes.
3. **Runtime parameter tuning:** Aerodynamic coefficients, control rates/expo, assist gains, and lane-assist lookahead parameters can be adjusted live during flight and exported/saved as `.tres` resources.
4. **3-position flight assist + predictive lane-assist:** A 3-position flight assist switch paired with predictive forward trajectory/lane evaluation that steers or warns away from terrain and obstacles before impact.
5. **Race the Sun mode:** A high-speed mode driven by an advancing/chasing solar horizon/shadow line, risk-reward proximity/speed mechanics, and progressive terrain/obstacle scaling.
6. **RC transmitter, gamepad, and automated demo support:** All control sources normalize into a single command seam so physical RC radios, standard controllers, automated demo flights, and headless tests share identical execution paths.

---

## 2. Hard Architectural Boundaries (Do Not Violate)

### Rule A: Strict Interface Contracts (`src/core/interfaces/`)
- Never hardcode checks like `if flight_model is FixedWingFlightModel:` inside `SimMain.gd`, `FpvOsd.gd`, or `RaceTheSunMode.gd`.
- All pluggable subsystems must implement explicit base contract scripts in `src/core/interfaces/`:
  - `IFlightModel`: `reset(transform: Transform3D, velocity: Vector3) -> void`, `step(cmd: ControlCommand, env: EnvironmentSample, dt: float) -> FlightOutput`, `get_telemetry() -> TelemetryPacket`, `apply_params(params: Resource) -> void`.
  - `IAssistController`: `set_position(pos_index: int) -> void` (0, 1, 2), `evaluate(raw_cmd: ControlCommand, state: FlightState, lookahead: LookaheadReport, dt: float) -> ControlCommand`.
  - `ITerrainProvider`: `load_world(config: Resource) -> void`, `unload_world() -> void`, `sample_height(world_pos: Vector3) -> float`, `get_root_node() -> Node3D`.
  - `IRenderingPipeline`: `apply_pipeline(config: Resource, camera: Camera3D) -> void`, `teardown() -> void`.
  - `IGameMode`: `enter(ctx: SimContext) -> void`, `update(dt: float) -> void`, `exit() -> void`, `get_hud_state() -> Dictionary`.
  - `IInputSource`: `poll(dt: float) -> ControlCommand`, `is_available() -> bool`, `get_source_id() -> StringName`.

### Rule B: Single Input Command Seam (`src/input/InputCommandRouter.gd`)
- Input devices (`RcTransmitterSource`, `GamepadSource`) and `DemoAutopilotSource` **never** mutate aircraft transforms, physics bodies, or game mode state directly.
- Every source outputs a normalized `ControlCommand` (`throttle`, `roll`, `pitch`, `yaw`, `assist_switch_pos` in `[0, 1, 2]`, `reset_triggered`, `mode_action`).
- `InputCommandRouter` arbitrates active input source (manual override vs. demo autopilot), applies deadzones/expo/rates, and hands the `ControlCommand` to the simulation loop.

### Rule C: Decoupled Simulation vs. Scene Tree
- Keep core aerodynamic math, assist control laws, and predictive lane evaluation as clean, testable GDScript classes (`RefCounted` or pure math helpers) that do not depend on UI nodes or `SceneTree` side effects.
- Perform spatial queries (`PhysicsDirectSpaceState3D` / raycasts / terrain height sampling) through a dedicated lookahead/environment sampler so `src/simulation/flight/` and `src/simulation/assist/` stay unit-testable.

### Rule D: Hot-Swappable World & Rendering
- `WorldManager.gd` owns active terrain and rendering pipeline instances.
- When swapping terrain or rendering pipelines at runtime:
  1. Pause or safely transition active mode/flight state if needed.
  2. Detach/free the old provider cleanly (no orphan nodes, dangling signals, or leaked shader/environment overrides).
  3. Attach and initialize the new provider via its interface contract.

---

## 3. Feature Specifications

### 3.1 Three-Position Flight Assist + Predictive Lane Assist
- Support a 3-position switch (`0`, `1`, `2`) mapped from RC switches, gamepad buttons/combos, or UI/keyboard hotkeys:
  - **Pos 0 (Acro / Rate):** Direct angular rate control with minimal stabilization; pilot owns attitude.
  - **Pos 1 (Angle / Horizon / Stabilized):** Self-leveling bank/pitch envelope with limiters so recovery is forgiving.
  - **Pos 2 (Assist+ / Safe Envelope):** Attitude stabilization + altitude/floor cushion + active **predictive lane-assist**.
- **Predictive Lane-Assist:**
  - Projects candidate forward trajectories/corridors (center lane + left/right/climb/dive evasion lanes) over a configurable lookahead horizon based on current velocity, bank/turn radius, and speed.
  - Scores lanes against terrain height, obstacles, and proximity thresholds.
  - Emits structured warnings for the FPV OSD and, when enabled/active in assist mode, blends corrective steering/pitch/throttle bias toward the safest viable lane while respecting pilot override authority.

### 3.2 Race the Sun Mode
- Implemented as a self-contained `IGameMode` (`src/modes/RaceTheSunMode.gd`).
- Tracks an advancing/chasing solar boundary (shadow/light line and/or solar elevation progression) that pressures speed and forward progress.
- Tracks run metrics (distance, speed bonuses, close-proximity/lane risk, remaining daylight margin, best run) and supports clean reset/restart without restarting the engine.

### 3.3 Runtime Parameter Tuning
- Expose flight physics constants, assist gains, and lane-assist lookahead settings via typed `Resource` classes (`data/`).
- Changes in `RuntimeTunerPanel` update live simulation parameters immediately (`_physics_process` / next sim step) and allow saving/loading `.tres` presets.

---

## 4. Coding & Godot Conventions
- **Godot 4.x GDScript:** Use static typing (`var`, function parameters, and `-> ReturnType`) throughout `src/` and `tests/`.
- **Naming:** `PascalCase` for classes, scenes, and `.gd` files matching `class_name`; `snake_case` for variables, functions, and signals; `UPPER_SNAKE_CASE` for constants.
- **Signals:** Name signals in past tense (`lane_warning_triggered`, `terrain_swapped`, `run_finished`) and connect with typed callables.
- **No magic numbers:** Put aero constants, deadzones, lookahead distances, and mode thresholds in `Resource` configs or named constants.

---

## 5. Agent Workflow & Verification Commands
Before finishing any coding task, run validation from the project root on Linux:

1. **Parse & script syntax check (headless):**
   ```bash
   godot --headless --path . --quit --check-only
   ```
   *(Note: In Godot headless runs, verify script exit status explicitly in test runners since `push_error()` or `assert()` alone may not set a non-zero process exit code unless the runner exits with `1` on failure.)*

2. **Run headless simulation & contract tests:**
   ```bash
   ./tests/run_headless.sh
   ```
   Every new flight model, assist behavior, lane-assist edge case, or game mode must include or update a corresponding headless test in `tests/headless/`.

3. **Keep changes scoped:** Only touch files needed for the requested task, preserve all interface contracts in `src/core/interfaces/`, and report any manual visual/editor verification still needed (such as 3D viewport feel, FPV shader look, or physical RC stick calibration).

## 6. Token & Billing Efficiency Rules
- **Reserve heavy reasoning (`gemini-4-carbon` / high thinking) for architecture & hard math:** Use it for interface design, 6-DOF aerodynamics/assist math, predictive lane-assist geometry, and tricky multi-file bugs. Use `gemini-4-hydrogen` or `gemini-3.8-flash` for routine feature wiring, UI/OSD tweaks, `.tres` presets, and test cases.
- **Targeted reads over whole-file dumps:** Read only the relevant line ranges or symbol definitions needed for the task instead of dumping entire large scripts into context repeatedly.
- **Keep tool outputs concise:** When running shell commands or tests, prefer filtered/summary output (`./tests/run_headless.sh`) over verbose engine/debug dumps. Never paste long stack traces or full file contents back into prompts when a line number and error message suffice.
- **Scope changes tightly:** Do not refactor unrelated files, reformat untouched code, or rewrite working modules unless asked.
- **Batch related edits:** Group cohesive changes to a subsystem (e.g., a new `IGameMode` + its HUD dictionary + its headless test) into one focused turn rather than bouncing back and forth across micro-edits.
