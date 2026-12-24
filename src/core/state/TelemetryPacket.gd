class_name TelemetryPacket
extends RefCounted
## Vehicle-agnostic telemetry packet consumed by FPV OSD, audio, and game modes.

var vehicle_type: StringName = &"fixed_wing"
var airspeed_mps: float = 0.0
var groundspeed_mps: float = 0.0
var altitude_msl_m: float = 0.0
var altitude_agl_m: float = 0.0
var vertical_speed_mps: float = 0.0
var pitch_deg: float = 0.0
var roll_deg: float = 0.0
var heading_deg: float = 0.0
var alpha_deg: float = 0.0
var beta_deg: float = 0.0
var g_load: float = 1.0
var throttle_pct: float = 0.0
var is_stalled: bool = false
var is_crashed: bool = false
var assist_mode_index: int = 0
var assist_mode_label: StringName = &"ACRO"
var lane_warning_level: float = 0.0
var active_evasion_lane: StringName = &"CENTER"
var lane_steer_bias: Vector2 = Vector2.ZERO
var lane_min_clearance_m: float = INF
