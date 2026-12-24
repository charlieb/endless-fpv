class_name ControllerSetupPanel
extends PanelContainer
## Interactive "Controller Setup" calibration flow used by the Settings menu.
## Walks the pilot through three phases (center, left-stick sweep, right-stick
## sweep), sampling `Input.get_joy_axis()` each frame and feeding the pure
## `ControllerCalibration` math, then saves a calibrated gamepad `InputProfile`.

signal calibration_finished(profile: InputProfile)
signal completed
signal cancelled

const CALIBRATED_GAMEPAD_PROFILE_PATH: String = "user://input_maps/gamepad_calibrated.tres"
const DEFAULT_GAMEPAD_PROFILE_PATH: String = "res://data/input_maps/default_gamepad.tres"

enum Phase { IDLE, CENTER, LEFT_STICK, RIGHT_STICK, DONE }

const LEFT_STICK_AXES: Array[int] = [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y]
const RIGHT_STICK_AXES: Array[int] = [JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y]

var _device_id: int = -1
var _phase: int = Phase.IDLE
var _calib: ControllerCalibration = ControllerCalibration.new()
var _base_profile: InputProfile

var _device_label: Label
var _prompt_label: Label
var _live_label: Label
var _summary_label: Label
var _continue_btn: Button


func _ready() -> void:
	custom_minimum_size = Vector2(560.0, 300.0)

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.08, 0.11, 0.94)
	style.border_color = Color(0.24, 0.72, 0.92, 0.75)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(16)
	add_theme_stylebox_override("panel", style)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	add_child(vbox)

	var title := Label.new()
	title.text = "CONTROLLER SETUP"
	title.add_theme_color_override("font_color", Color(0.55, 0.90, 1.0))
	title.add_theme_font_size_override("font_size", 22)
	vbox.add_child(title)

	_device_label = Label.new()
	_device_label.add_theme_color_override("font_color", Color(0.78, 0.86, 0.94))
	vbox.add_child(_device_label)

	_prompt_label = Label.new()
	_prompt_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_prompt_label.add_theme_font_size_override("font_size", 16)
	vbox.add_child(_prompt_label)

	_live_label = Label.new()
	_live_label.add_theme_color_override("font_color", Color(0.65, 0.95, 0.72))
	vbox.add_child(_live_label)

	_summary_label = Label.new()
	_summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary_label.add_theme_color_override("font_color", Color(0.65, 0.95, 0.72))
	vbox.add_child(_summary_label)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(spacer)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 10)
	vbox.add_child(btn_row)

	var cancel_btn := Button.new()
	cancel_btn.text = "Cancel"
	cancel_btn.custom_minimum_size = Vector2(120.0, 40.0)
	cancel_btn.pressed.connect(_on_cancel)
	btn_row.add_child(cancel_btn)

	_continue_btn = Button.new()
	_continue_btn.text = "Continue"
	_continue_btn.custom_minimum_size = Vector2(160.0, 40.0)
	_continue_btn.pressed.connect(_on_continue)
	btn_row.add_child(_continue_btn)


## Begins (or restarts) the calibration flow. Returns false when no regular
## game controller is detected.
func start() -> bool:
	_device_id = _find_gamepad_device()
	if _device_id < 0:
		_set_prompt("No regular game controller detected. Connect a controller and try again.")
		_device_label.text = "Device: none"
		_continue_btn.disabled = true
		_live_label.text = ""
		_summary_label.text = ""
		_phase = Phase.IDLE
		return false

	_base_profile = InputCommandRouter.load_profile(CALIBRATED_GAMEPAD_PROFILE_PATH, DEFAULT_GAMEPAD_PROFILE_PATH)
	_calib = ControllerCalibration.new()
	_calib.device_id = _device_id
	_device_label.text = "Device: %s (id %d)" % [Input.get_joy_name(_device_id), _device_id]
	_continue_btn.disabled = false
	_continue_btn.text = "Continue"
	_summary_label.text = ""
	_enter_phase(Phase.CENTER)
	return true


func _process(_delta: float) -> void:
	if _device_id < 0 or not Input.get_connected_joypads().has(_device_id):
		return
	match _phase:
		Phase.CENTER:
			_calib.record_center(_read_axes(LEFT_STICK_AXES + RIGHT_STICK_AXES))
			_update_live(_read_axes(LEFT_STICK_AXES + RIGHT_STICK_AXES))
		Phase.LEFT_STICK:
			var left := _read_axes(LEFT_STICK_AXES)
			_calib.record_extent(JOY_AXIS_LEFT_X, left[0])
			_calib.record_extent(JOY_AXIS_LEFT_Y, left[1])
			_update_live(left)
		Phase.RIGHT_STICK:
			var right := _read_axes(RIGHT_STICK_AXES)
			_calib.record_extent(JOY_AXIS_RIGHT_X, right[0])
			_calib.record_extent(JOY_AXIS_RIGHT_Y, right[1])
			_update_live(right)


func _read_axes(axes: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for axis in axes:
		out.append(Input.get_joy_axis(_device_id, int(axis)))
	return out


func _update_live(values: PackedFloat32Array) -> void:
	var parts: PackedStringArray = []
	for i in range(values.size()):
		parts.append("%+.2f" % values[i])
	_live_label.text = "Live: %s" % "  ".join(parts)


func _enter_phase(phase: int) -> void:
	_phase = phase
	match phase:
		Phase.CENTER:
			_set_prompt("Release both sticks to center and hold still.\nPress Continue when ready.")
		Phase.LEFT_STICK:
			_set_prompt("Move the LEFT stick slowly to all four corners (full extents),\nthen press Continue.")
		Phase.RIGHT_STICK:
			_continue_btn.text = "Complete"
			_set_prompt("Move the RIGHT stick slowly to all four corners (full extents),\nthen press Complete.")
		Phase.DONE:
			_finish()


func _on_continue() -> void:
	match _phase:
		Phase.CENTER:
			_enter_phase(Phase.LEFT_STICK)
		Phase.LEFT_STICK:
			_enter_phase(Phase.RIGHT_STICK)
		Phase.RIGHT_STICK:
			_finish()
		Phase.DONE:
			_finish()  # Retry after a failed save.
		_:
			pass


func _on_cancel() -> void:
	_phase = Phase.IDLE
	cancelled.emit()


func _finish() -> void:
	_phase = Phase.DONE
	var profile: InputProfile = _calib.build_profile(
		_base_profile,
		false,
		JOY_AXIS_RIGHT_X,
		JOY_AXIS_RIGHT_Y,
		JOY_AXIS_LEFT_X
	)
	var save_err: Error = save_profile(profile)

	if save_err == OK:
		_set_prompt("Calibration complete.")
		_summary_label.text = (
			"Sensitivity set to %.2f (was %s)\nDeadzone set to %.2f\nSaved to %s"
			% [profile.sensitivity, str(_base_profile.sensitivity), profile.deadzone, CALIBRATED_GAMEPAD_PROFILE_PATH]
		)
		calibration_finished.emit(profile)
		completed.emit()
	else:
		_summary_label.text = "Save failed (error %d). Press Complete to retry." % save_err


func _set_prompt(text: String) -> void:
	_prompt_label.text = text


func _find_gamepad_device() -> int:
	for id in Input.get_connected_joypads():
		if not RcTransmitterSource.is_rc_device(id):
			return id
	return -1


## Persists the calibrated profile to user:// for `InputCommandRouter` to pick up.
static func save_profile(profile: InputProfile) -> Error:
	var base_dir: String = CALIBRATED_GAMEPAD_PROFILE_PATH.get_base_dir()
	var abs_dir: String = ProjectSettings.globalize_path(base_dir)
	var dir_err: Error = DirAccess.make_dir_recursive_absolute(abs_dir)
	if dir_err != OK and dir_err != ERR_ALREADY_EXISTS:
		return dir_err
	return ResourceSaver.save(profile, CALIBRATED_GAMEPAD_PROFILE_PATH)
