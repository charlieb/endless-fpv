class_name ControllerCalibration
extends RefCounted
## Pure, testable controller calibration math (Rule C: no SceneTree / UI dependencies).
##
## The settings "Controller Setup" flow asks the pilot to move each of the two
## sticks to their maximum extents while this class records the observed analog
## range (min/max) per axis plus the center/rest noise. From those measurements
## it derives:
##   - deadzone      : from the largest deflection observed while sticks were at rest
##   - sensitivity   : a control-authority multiplier so a short-throw gamepad's full
##                     stick deflection maps to a comfortable rate instead of the
##                     RC-transmitter's 100% authority.
##
## `build_profile()` applies both onto a copy of the shipped base profile.

const GAMEPAD_TARGET_SENSITIVITY: float = 0.55
const RC_TARGET_SENSITIVITY: float = 1.0
const MIN_DEADZONE: float = 0.02
const MAX_DEADZONE: float = 0.30
const MIN_SENSITIVITY: float = 0.15
const MAX_SENSITIVITY: float = 1.0

var device_id: int = -1

## Per-axis minimum observed during the extent sweeps.
var _axis_min: Dictionary = {}
## Per-axis maximum observed during the extent sweeps.
var _axis_max: Dictionary = {}
## Largest absolute deflection observed while sticks were at rest (center noise).
var _center_noise: float = 0.0


func reset() -> void:
	_axis_min.clear()
	_axis_max.clear()
	_center_noise = 0.0


## Record a set of axis values read while the pilot holds both sticks centered.
func record_center(values: Array) -> void:
	for v in values:
		_center_noise = maxf(_center_noise, absf(float(v)))


## Record one axis sample taken while the pilot sweeps a stick to its extents.
func record_extent(axis: int, value: float) -> void:
	if _axis_min.has(axis):
		_axis_min[axis] = minf(float(_axis_min[axis]), value)
	else:
		_axis_min[axis] = value
	if _axis_max.has(axis):
		_axis_max[axis] = maxf(float(_axis_max[axis]), value)
	else:
		_axis_max[axis] = value


## Half-range (max-min)/2 observed for an axis, or 0.0 if never sampled.
func get_half_range(axis: int) -> float:
	if not _axis_min.has(axis) or not _axis_max.has(axis):
		return 0.0
	return (float(_axis_max[axis]) - float(_axis_min[axis])) * 0.5


## Deadzone derived from measured center noise (with a safety floor).
func compute_deadzone() -> float:
	return clampf(maxf(_center_noise * 1.5, MIN_DEADZONE), MIN_DEADZONE, MAX_DEADZONE)


## Extent-driven sensitivity: full command authority is scaled by
## (target / measured extent) so non-full-range hardware is normalized while a
## short-throw gamepad is tamed to a comfortable target authority.
static func compute_sensitivity(extent_roll: float, extent_pitch: float, extent_yaw: float, is_rc: bool) -> float:
	var target: float = RC_TARGET_SENSITIVITY if is_rc else GAMEPAD_TARGET_SENSITIVITY
	var avg_extent: float = (extent_roll + extent_pitch + extent_yaw) / 3.0
	var norm_extent: float = clampf(avg_extent, 0.15, 1.0)
	return clampf(target / norm_extent, MIN_SENSITIVITY, MAX_SENSITIVITY)


## Copies the base profile and applies calibrated deadzone + sensitivity.
## [param roll_axis], [param pitch_axis], [param yaw_axis] identify which sampled
## axes feed the sensitivity calculation (throttle is not a twitch axis).
func build_profile(base: InputProfile, is_rc: bool, roll_axis: int, pitch_axis: int, yaw_axis: int) -> InputProfile:
	var out: InputProfile = base.duplicate() as InputProfile
	if out == null:
		out = InputProfile.new()
	out.deadzone = compute_deadzone()
	out.sensitivity = compute_sensitivity(
		get_half_range(roll_axis),
		get_half_range(pitch_axis),
		get_half_range(yaw_axis),
		is_rc
	)
	return out
