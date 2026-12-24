class_name AssistParams
extends Resource
## Runtime-tunable parameters for the 3-position flight assist & predictive lane-assist.

@export_group("Angle / Stabilized Envelope (Pos 1 & 2)")
@export_range(15.0, 80.0, 1.0) var max_bank_deg: float = 55.0
@export_range(10.0, 60.0, 1.0) var max_pitch_deg: float = 35.0
@export_range(0.5, 12.0, 0.1) var level_kp: float = 4.2
@export_range(0.0, 3.0, 0.05) var level_kd: float = 0.35

@export_group("Altitude Floor Cushion (Pos 2)")
@export_range(2.0, 40.0, 0.5) var min_safe_agl_m: float = 8.0
@export_range(0.0, 2.0, 0.05) var floor_cushion_gain: float = 0.85

@export_group("Predictive Lane-Assist (Pos 2)")
@export_range(0.6, 5.0, 0.1) var lookahead_horizon_s: float = 2.4
@export_range(10.0, 100.0, 1.0) var min_lookahead_dist_m: float = 28.0
@export_range(3.0, 35.0, 0.5) var lateral_probe_offset_m: float = 11.0
@export_range(2.0, 25.0, 0.5) var vertical_probe_offset_m: float = 7.5
@export_range(1.5, 20.0, 0.5) var clearance_margin_m: float = 5.0
@export_range(0.0, 1.0, 0.05) var lane_assist_authority: float = 0.72
@export_range(0.0, 1.0, 0.05) var pilot_override_weight: float = 0.55
@export_range(0.0, 0.5, 0.02) var lane_switch_hysteresis: float = 0.15
