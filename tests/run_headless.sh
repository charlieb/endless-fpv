#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"

# 0. Ensure global class cache exists so headless scripts resolve custom types
if [[ ! -f "$PROJECT_DIR/.godot/global_script_class_cache.cfg" ]]; then
	echo "[0/7] Bootstrapping project class cache..."
	"$GODOT_BIN" --headless --path "$PROJECT_DIR" --editor --import > /dev/null 2>&1 || true
fi

echo "[1/7] Checking GDScript syntax & project load..."
"$GODOT_BIN" --headless --path "$PROJECT_DIR" --check-only --quit

echo "[2/7] Running SimMain & Rule A decoupling contract tests..."
"$GODOT_BIN" --headless --path "$PROJECT_DIR" "res://tests/headless/HeadlessTestRunner.tscn" ++ "res://tests/headless/test_sim_main_contracts.gd"

echo "[3/7] Running InputCommandRouter & Rule B seam tests..."
"$GODOT_BIN" --headless --path "$PROJECT_DIR" "res://tests/headless/HeadlessTestRunner.tscn" ++ "res://tests/headless/test_input_router.gd"

echo "[4/7] Running fixed-wing physics & assist unit tests..."
"$GODOT_BIN" --headless --path "$PROJECT_DIR" "res://tests/headless/HeadlessTestRunner.tscn" ++ "res://tests/headless/test_flight_physics.gd"

echo "[5/7] Running predictive lane-assist & game mode contract tests..."
"$GODOT_BIN" --headless --path "$PROJECT_DIR" "res://tests/headless/HeadlessTestRunner.tscn" ++ "res://tests/headless/test_lane_assist.gd"

echo "[6/7] Running RuntimeTunerPanel preset & FpvOsd UI tests..."
"$GODOT_BIN" --headless --path "$PROJECT_DIR" "res://tests/headless/HeadlessTestRunner.tscn" ++ "res://tests/headless/test_presets_and_tuning.gd"

echo "[7/7] Running 2D Archipelago worldgen, LOD streaming & topography swap tests..."
"$GODOT_BIN" --headless --path "$PROJECT_DIR" "res://tests/headless/HeadlessTestRunner.tscn" ++ "res://tests/headless/test_archipelago_terrain.gd"

echo "[8/8] Running controller calibration & input sensitivity tests..."
"$GODOT_BIN" --headless --path "$PROJECT_DIR" "res://tests/headless/HeadlessTestRunner.tscn" ++ "res://tests/headless/test_controller_calibration.gd"

echo "All headless checks passed!"
