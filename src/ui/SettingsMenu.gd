class_name SettingsMenu
extends Control
## Settings menu: shows current controller sensitivity/deadzone/pitch-inversion,
## hosts the Controller Setup calibration flow, and returns to the main menu.

const MAIN_MENU_SCENE_PATH: String = "res://src/ui/MainMenu.tscn"
const CALIBRATED_GAMEPAD_PROFILE_PATH: String = "user://input_maps/gamepad_calibrated.tres"
const DEFAULT_GAMEPAD_PROFILE_PATH: String = "res://data/input_maps/default_gamepad.tres"

const COLOR_TITLE := Color(0.55, 0.90, 1.0)
const COLOR_BODY := Color(0.78, 0.86, 0.94)

var _settings_box: VBoxContainer
var _status_label: Label
var _pitch_check: CheckBox
var _setup_overlay: Control
var _setup_panel: ControllerSetupPanel


func _ready() -> void:
	_build_ui()
	_refresh_status()


func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)

	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.07, 0.10, 1.0)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	_settings_box = VBoxContainer.new()
	_settings_box.add_theme_constant_override("separation", 14)
	center.add_child(_settings_box)

	var title := Label.new()
	title.text = "SETTINGS"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 40)
	title.add_theme_color_override("font_color", COLOR_TITLE)
	_settings_box.add_child(title)

	_status_label = Label.new()
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.add_theme_font_size_override("font_size", 16)
	_status_label.add_theme_color_override("font_color", COLOR_BODY)
	_settings_box.add_child(_status_label)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0.0, 16.0)
	_settings_box.add_child(gap)

	var controller_btn := _make_button("Controller Setup", _on_controller_setup_pressed)
	_settings_box.add_child(controller_btn)

	_pitch_check = CheckBox.new()
	_pitch_check.text = "Invert pitch axis"
	_pitch_check.add_theme_font_size_override("font_size", 18)
	_pitch_check.add_theme_color_override("font_color", COLOR_BODY)
	_pitch_check.toggled.connect(_on_pitch_inversion_toggled)
	_settings_box.add_child(_pitch_check)

	var back_btn := _make_button("Back", _on_back_pressed)
	_settings_box.add_child(back_btn)

	# Calibration overlay (shown on top of the settings list).
	_setup_overlay = CenterContainer.new()
	_setup_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_setup_overlay.visible = false
	add_child(_setup_overlay)

	_setup_panel = ControllerSetupPanel.new()
	_setup_panel.calibration_finished.connect(_on_calibration_finished)
	_setup_panel.completed.connect(_on_calibration_completed)
	_setup_panel.cancelled.connect(_on_calibration_cancelled)
	_setup_overlay.add_child(_setup_panel)


func _make_button(text: String, on_pressed: Callable) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(340.0, 52.0)
	btn.add_theme_font_size_override("font_size", 20)
	btn.pressed.connect(on_pressed)
	return btn


func _refresh_status() -> void:
	var profile := InputCommandRouter.load_profile(CALIBRATED_GAMEPAD_PROFILE_PATH, DEFAULT_GAMEPAD_PROFILE_PATH)
	_status_label.text = (
		"Gamepad sensitivity: %.2f\nGamepad deadzone: %.2f\nPitch: %s"
		% [
			profile.sensitivity,
			profile.deadzone,
			"inverted (push forward = up)" if profile.invert_pitch else "pull back = up (real plane)"
		]
	)
	if _pitch_check != null:
		_pitch_check.set_pressed_no_signal(profile.invert_pitch)


func _on_controller_setup_pressed() -> void:
	_settings_box.visible = false
	_setup_overlay.visible = true
	_setup_panel.start()


func _on_pitch_inversion_toggled(pressed: bool) -> void:
	var profile := InputCommandRouter.load_profile(CALIBRATED_GAMEPAD_PROFILE_PATH, DEFAULT_GAMEPAD_PROFILE_PATH)
	profile.invert_pitch = pressed
	var save_err: Error = ControllerSetupPanel.save_profile(profile)
	if save_err != OK:
		_status_label.text = "Failed to save pitch setting (error %d)." % save_err
		return
	_refresh_status()


func _on_calibration_finished(_profile: InputProfile) -> void:
	_refresh_status()


func _on_calibration_completed() -> void:
	_close_setup()


func _on_calibration_cancelled() -> void:
	_close_setup()


func _close_setup() -> void:
	_settings_box.visible = true
	_setup_overlay.visible = false
	_refresh_status()


func _on_back_pressed() -> void:
	get_tree().change_scene_to_file(MAIN_MENU_SCENE_PATH)


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_ev := event as InputEventKey
		if key_ev.pressed and not key_ev.echo and key_ev.keycode == KEY_ESCAPE:
			if _setup_overlay.visible:
				_close_setup()
			else:
				get_tree().change_scene_to_file(MAIN_MENU_SCENE_PATH)
