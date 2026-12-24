# Godot FPV Fixed-Wing Flight Simulator

Open-source, modular FPV fixed-wing flight simulator built for **Godot 4.6+ / 4.7+** with **Jolt Physics** enabled by default.

## Key Architectural Pillars
- **Modular Flight Models (`src/core/interfaces/IFlightModel.gd`):** Clean separation between aerodynamic solvers (and future multi-rotor models) and scene/UI code.
- **3-Position Flight Assist + Predictive Lane-Assist (`src/simulation/assist/`):** Acro/Rate (Pos 0), Angle/Stabilized (Pos 1), and Assist+ with forward trajectory lookahead & obstacle evasion (Pos 2).
- **Hot-Swappable Terrain & Rendering Pipelines (`src/world/`):** Runtime replacement of terrain providers and FPV camera/shader pipelines without restarting the simulation.
- **Unified Input Seam (`src/input/InputCommandRouter.gd`):** Normalizes RC transmitters, standard gamepads, and automated demo autopilots into one `ControlCommand` structure.
- **Race the Sun Mode (`src/modes/RaceTheSunMode.gd`):** Self-contained `IGameMode` featuring an advancing solar shadow boundary and proximity/speed scoring.

## Quick Start (Arch Linux / Linux)
```bash
# 1. Verify GDScript syntax & project integrity headlessly
godot --headless --path . --quit --check-only

# 2. Run headless simulation & contract tests
./tests/run_headless.sh

# 3. Open in Godot Editor
godot --path .
```

## Building a Distributable
Install the official Godot export templates matching your editor version, then run:
```bash
# Linux x86_64 release zip (default)
./tools/build_distributable.sh

# Linux and Windows x86_64 release zips
./tools/build_distributable.sh --targets linux,windows

# Skip tests during packaging iteration (release artifacts should be tested)
./tools/build_distributable.sh --skip-tests
```
The script runs the headless test suite, exports the release presets from `export_presets.cfg`, adds player docs and the Godot license notice, writes versioned zips plus `SHA256SUMS.txt` to `dist/`, and smoke-tests the packaged Linux build headlessly. The application version comes from `application/config/version` in `project.godot`.

See `AGENTS.md` for strict architectural rules and agent development workflows.
