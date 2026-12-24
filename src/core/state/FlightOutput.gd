class_name FlightOutput
extends RefCounted
## Output state update returned by IFlightModel.step().

var next_transform: Transform3D = Transform3D.IDENTITY
var next_linear_velocity: Vector3 = Vector3.ZERO
var next_angular_velocity: Vector3 = Vector3.ZERO
var total_force_n: Vector3 = Vector3.ZERO
var total_torque_nm: Vector3 = Vector3.ZERO
var is_stalled: bool = false
var ground_contact: bool = false
var is_crashed: bool = false
var impact_speed_mps: float = 0.0
