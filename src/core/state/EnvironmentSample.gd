class_name EnvironmentSample
extends RefCounted
## Local atmospheric, terrain, and swept spatial query result passed into IFlightModel.step().

var air_density_kgm3: float = 1.225
var wind_velocity_mps: Vector3 = Vector3.ZERO
var gravity_mps2: float = 9.80665
var ground_height_m: float = 0.0
var ground_normal: Vector3 = Vector3.UP

## Populated by WorldManager spatial query when a 3D physics collider is intersected along the step.
var swept_hit_detected: bool = false
var swept_hit_position: Vector3 = Vector3.ZERO
var swept_hit_normal: Vector3 = Vector3.UP
