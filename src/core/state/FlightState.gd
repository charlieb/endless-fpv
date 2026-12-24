class_name FlightState
extends RefCounted
## Immutable-style snapshot of aircraft kinematics for assist controllers and modes.

var transform: Transform3D = Transform3D.IDENTITY
var linear_velocity: Vector3 = Vector3.ZERO
var angular_velocity: Vector3 = Vector3.ZERO
var airspeed_mps: float = 0.0
var altitude_agl_m: float = 0.0
var alpha_rad: float = 0.0
var beta_rad: float = 0.0
var g_load: float = 1.0
var corridor_center_x: float = 0.0


func get_euler_rad() -> Vector3:
	return transform.basis.get_euler(EULER_ORDER_YXZ)
