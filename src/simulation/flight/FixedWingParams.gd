class_name FixedWingParams
extends Resource
## Runtime-tunable aerodynamic, inertia, and propulsion parameters for a fixed-wing FPV airframe.

@export_group("Mass & Geometry")
@export_range(0.15, 10.0, 0.05) var mass_kg: float = 1.42
@export_range(0.05, 1.50, 0.01) var wing_area_m2: float = 0.23
@export_range(0.30, 3.00, 0.05) var wing_span_m: float = 1.25
@export_range(0.08, 0.60, 0.01) var mean_chord_m: float = 0.20
@export var inertia_diagonal: Vector3 = Vector3(0.052, 0.072, 0.092)

@export_group("Aerodynamics")
@export_range(-0.10, 0.60, 0.01) var cl_zero: float = 0.18
@export_range(1.5, 7.0, 0.1) var cl_alpha: float = 4.8
@export_range(8.0, 30.0, 0.5) var stall_alpha_deg: float = 16.5
@export_range(0.008, 0.15, 0.002) var cd_parasitic: float = 0.022
@export_range(0.01, 0.20, 0.005) var induced_drag_k: float = 0.042
@export_range(-1.50, 0.0, 0.05) var side_force_cy_beta: float = -0.38
@export_range(0.0, 4.0, 0.05) var stall_pitch_drop_gain: float = 1.35
@export_range(0.0, 3.0, 0.05) var stall_wing_drop_gain: float = 0.85

@export_group("Propulsion")
@export_range(1.0, 60.0, 0.5) var max_thrust_n: float = 21.5
@export_range(0.0, 1.0, 0.05) var prop_wash_factor: float = 0.35

@export_group("Control Authority & Angular Dynamics")
@export_range(90.0, 900.0, 10.0) var max_roll_rate_dps: float = 420.0
@export_range(60.0, 600.0, 10.0) var max_pitch_rate_dps: float = 260.0
@export_range(30.0, 400.0, 10.0) var max_yaw_rate_dps: float = 160.0
@export_range(2.0, 30.0, 0.5) var angular_response_gain: float = 12.0
@export_range(0.0, 8.0, 0.1) var weathervane_pitch_gain: float = 2.4
@export_range(0.0, 8.0, 0.1) var weathervane_yaw_gain: float = 2.8
@export_range(0.0, 0.50, 0.02) var adverse_yaw_factor: float = 0.12
@export_range(0.0, 2.0, 0.05) var coordinated_turn_gain: float = 0.65

@export_group("Collision & Impact")
@export_range(2.0, 30.0, 0.5) var crash_impact_speed_mps: float = 7.5
