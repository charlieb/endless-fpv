class_name FpvOsd
extends Control
## Crisp modern digital HD FPV On-Screen Display driven purely by TelemetryPacket and IGameMode HUD state (Rule A).

const PIXELS_PER_PITCH_DEG: float = 5.5
const HORIZON_HALF_WIDTH: float = 115.0
const HORIZON_CENTER_GAP: float = 26.0
const PITCH_LADDER_STEP_DEG: int = 10
const PITCH_LADDER_MAX_DEG: int = 40
const THROTTLE_BAR_HEIGHT: float = 150.0
const THROTTLE_BAR_WIDTH: float = 10.0

const COLOR_HUD_PRIMARY := Color(0.88, 0.97, 1.0, 0.92)
const COLOR_HUD_ACCENT := Color(0.28, 0.85, 1.0, 0.95)
const COLOR_HUD_SUBTLE := Color(0.70, 0.85, 0.95, 0.55)
const COLOR_HUD_WARN := Color(1.0, 0.72, 0.20, 0.96)
const COLOR_HUD_DANGER := Color(1.0, 0.28, 0.24, 0.98)
const COLOR_HUD_BG := Color(0.04, 0.06, 0.09, 0.58)

var _pkt: TelemetryPacket = TelemetryPacket.new()
var _left_label: Label
var _right_label: Label
var _heading_label: Label
var _alert_label: Label
var _diag_label: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	_left_label = _make_hud_label(Vector2(24.0, 20.0), HORIZONTAL_ALIGNMENT_LEFT, COLOR_HUD_PRIMARY)
	add_child(_left_label)

	_right_label = _make_hud_label(Vector2.ZERO, HORIZONTAL_ALIGNMENT_RIGHT, COLOR_HUD_PRIMARY)
	add_child(_right_label)
	_right_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_right_label.offset_left = -380.0
	_right_label.offset_top = 20.0
	_right_label.offset_right = -24.0
	_right_label.offset_bottom = 260.0

	_heading_label = _make_hud_label(Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER, COLOR_HUD_ACCENT)
	add_child(_heading_label)
	_heading_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_heading_label.offset_left = 0.0
	_heading_label.offset_right = 0.0
	_heading_label.offset_top = 18.0
	_heading_label.offset_bottom = 48.0

	_alert_label = _make_hud_label(Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER, COLOR_HUD_DANGER)
	add_child(_alert_label)
	_alert_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_alert_label.offset_left = -280.0
	_alert_label.offset_top = 74.0
	_alert_label.offset_right = 280.0
	_alert_label.offset_bottom = 114.0
	_alert_label.add_theme_font_size_override("font_size", 22)

	_diag_label = _make_hud_label(Vector2.ZERO, HORIZONTAL_ALIGNMENT_LEFT, Color(0.75, 0.90, 1.0, 0.80))
	add_child(_diag_label)
	_diag_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	_diag_label.offset_left = 24.0
	_diag_label.offset_top = -62.0
	_diag_label.offset_right = 920.0
	_diag_label.offset_bottom = -16.0
	_diag_label.add_theme_font_size_override("font_size", 13)


func _make_hud_label(pos: Vector2, align: HorizontalAlignment, color: Color) -> Label:
	var lbl := Label.new()
	lbl.position = pos
	lbl.horizontal_alignment = align
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	lbl.add_theme_constant_override("shadow_offset_x", 1)
	lbl.add_theme_constant_override("shadow_offset_y", 1)
	lbl.add_theme_font_size_override("font_size", 16)
	return lbl


func render_telemetry(pkt: TelemetryPacket, mode_hud: Dictionary, source_id: StringName) -> void:
	if pkt == null:
		return
	_pkt = pkt

	if _left_label != null:
		_left_label.text = (
			"[ %s ]  INPUT: %s\n" % [pkt.assist_mode_label, source_id]
			+ "IAS:  %5.1f m/s  (%3.0f km/h)\n" % [pkt.airspeed_mps, pkt.airspeed_mps * 3.6]
			+ "GS:   %5.1f m/s\n" % [pkt.groundspeed_mps]
			+ "THR:  %3.0f%%\n" % [pkt.throttle_pct]
			+ "ATT:  P %+5.1f°   R %+5.1f°" % [pkt.pitch_deg, pkt.roll_deg]
		)

	if _right_label != null:
		var mode_lines: PackedStringArray = []
		for k in mode_hud.keys():
			mode_lines.append("%s: %s" % [str(k).to_upper(), str(mode_hud[k])])
		var mode_block: String = "\n" + "\n".join(mode_lines) if not mode_lines.is_empty() else ""

		_right_label.text = (
			"AGL: %6.1f m   MSL: %6.1f m\n" % [pkt.altitude_agl_m, pkt.altitude_msl_m]
			+ "VS:  %+5.1f m/s\n" % [pkt.vertical_speed_mps]
			+ "AoA: %+4.1f°   SLIP: %+4.1f°\n" % [pkt.alpha_deg, pkt.beta_deg]
			+ "G:   %4.1f" % [pkt.g_load]
			+ mode_block
		)

	if _heading_label != null:
		var hdg_int: int = int(roundf(fposmod(pkt.heading_deg, 360.0))) % 360
		_heading_label.text = "HDG %03d°  [ %s ]" % [hdg_int, _cardinal_for_heading(hdg_int)]

	if _alert_label != null:
		if pkt.is_crashed:
			_alert_label.text = "CRASHED — PRESS [R] TO RESET"
			_alert_label.add_theme_color_override("font_color", COLOR_HUD_DANGER)
		elif pkt.is_stalled:
			_alert_label.text = "!! STALL WARNING !!"
			_alert_label.add_theme_color_override("font_color", COLOR_HUD_WARN)
		elif pkt.lane_warning_level > 0.15 and pkt.active_evasion_lane != &"CENTER":
			var prefix: String = "LANE ASSIST" if pkt.assist_mode_index >= 2 else "TERRAIN CAUTION"
			_alert_label.text = "%s  %s  (%.0f%%)" % [
				prefix,
				_directional_cue_for_lane(pkt.active_evasion_lane),
				pkt.lane_warning_level * 100.0
			]
			_alert_label.add_theme_color_override(
				"font_color",
				COLOR_HUD_WARN if pkt.lane_warning_level > 0.65 else COLOR_HUD_ACCENT
			)
		else:
			_alert_label.text = ""

	if _diag_label != null:
		var joypads: Array[int] = Input.get_connected_joypads()
		if joypads.is_empty():
			_diag_label.text = ""
		else:
			var jid: int = joypads[0]
			var axis_parts: PackedStringArray = []
			for ax in range(8):
				axis_parts.append("A%d:%+.2f" % [ax, Input.get_joy_axis(jid, ax)])
			_diag_label.text = "JOY[%d]: %s\nRAW: %s" % [jid, Input.get_joy_name(jid), "  ".join(axis_parts)]

	queue_redraw()


func _draw() -> void:
	var vp_size: Vector2 = size if size.x > 1.0 and size.y > 1.0 else get_viewport_rect().size
	if vp_size.x <= 1.0 or vp_size.y <= 1.0:
		return

	var center: Vector2 = vp_size * 0.5
	_draw_artificial_horizon(center)
	_draw_center_boresight(center)
	_draw_lane_director(center)
	_draw_throttle_bar(Vector2(28.0, center.y - THROTTLE_BAR_HEIGHT * 0.5))


func _draw_artificial_horizon(center: Vector2) -> void:
	var roll_rad: float = -deg_to_rad(_pkt.roll_deg)
	var right_dir := Vector2(cos(roll_rad), sin(roll_rad))
	var down_dir := Vector2(-sin(roll_rad), cos(roll_rad))
	var pitch_offset_px: float = clampf(_pkt.pitch_deg, -45.0, 45.0) * PIXELS_PER_PITCH_DEG
	var horizon_origin: Vector2 = center + down_dir * pitch_offset_px

	# Main 0° horizon wings
	var left_outer: Vector2 = horizon_origin - right_dir * HORIZON_HALF_WIDTH
	var left_inner: Vector2 = horizon_origin - right_dir * HORIZON_CENTER_GAP
	var right_inner: Vector2 = horizon_origin + right_dir * HORIZON_CENTER_GAP
	var right_outer: Vector2 = horizon_origin + right_dir * HORIZON_HALF_WIDTH

	draw_line(left_outer, left_inner, COLOR_HUD_ACCENT, 2.0, true)
	draw_line(right_inner, right_outer, COLOR_HUD_ACCENT, 2.0, true)
	# Subtle downward ticks at horizon tips
	draw_line(left_outer, left_outer + down_dir * 8.0, COLOR_HUD_ACCENT, 2.0, true)
	draw_line(right_outer, right_outer + down_dir * 8.0, COLOR_HUD_ACCENT, 2.0, true)

	# Pitch ladder ticks (±10°, ±20°, ±30°, ±40°)
	for deg in range(-PITCH_LADDER_MAX_DEG, PITCH_LADDER_MAX_DEG + 1, PITCH_LADDER_STEP_DEG):
		if deg == 0:
			continue
		var rel_deg: float = float(deg) - _pkt.pitch_deg
		if absf(rel_deg) > 25.0:
			continue
		var rung_center: Vector2 = center - down_dir * (rel_deg * PIXELS_PER_PITCH_DEG)
		var rung_half: float = 48.0 if absi(deg) % 20 == 0 else 32.0
		var tick_dir: float = 6.0 if deg > 0 else -6.0
		var rung_color: Color = COLOR_HUD_SUBTLE

		var l_out: Vector2 = rung_center - right_dir * rung_half
		var l_in: Vector2 = rung_center - right_dir * 16.0
		var r_in: Vector2 = rung_center + right_dir * 16.0
		var r_out: Vector2 = rung_center + right_dir * rung_half

		draw_line(l_out, l_in, rung_color, 1.4, true)
		draw_line(r_in, r_out, rung_color, 1.4, true)
		draw_line(l_out, l_out + down_dir * tick_dir, rung_color, 1.4, true)
		draw_line(r_out, r_out + down_dir * tick_dir, rung_color, 1.4, true)


func _draw_center_boresight(center: Vector2) -> void:
	# Clean fixed-wing FPV center watermark (chevron + dot)
	draw_circle(center, 2.5, COLOR_HUD_PRIMARY)
	draw_line(center + Vector2(-18.0, 0.0), center + Vector2(-8.0, 0.0), COLOR_HUD_PRIMARY, 2.0, true)
	draw_line(center + Vector2(8.0, 0.0), center + Vector2(18.0, 0.0), COLOR_HUD_PRIMARY, 2.0, true)
	draw_line(center + Vector2(-8.0, 0.0), center + Vector2(-4.0, 5.0), COLOR_HUD_PRIMARY, 2.0, true)
	draw_line(center + Vector2(8.0, 0.0), center + Vector2(4.0, 5.0), COLOR_HUD_PRIMARY, 2.0, true)


func _draw_throttle_bar(origin: Vector2) -> void:
	var bg_rect := Rect2(origin, Vector2(THROTTLE_BAR_WIDTH, THROTTLE_BAR_HEIGHT))
	draw_rect(bg_rect, COLOR_HUD_BG, true)
	draw_rect(bg_rect, COLOR_HUD_SUBTLE, false, 1.2)

	var frac: float = clampf(_pkt.throttle_pct / 100.0, 0.0, 1.0)
	var fill_h: float = THROTTLE_BAR_HEIGHT * frac
	if fill_h > 0.5:
		var fill_rect := Rect2(
			Vector2(origin.x + 1.0, origin.y + THROTTLE_BAR_HEIGHT - fill_h),
			Vector2(THROTTLE_BAR_WIDTH - 2.0, fill_h)
		)
		var fill_color: Color = COLOR_HUD_WARN if frac > 0.85 else COLOR_HUD_ACCENT
		draw_rect(fill_rect, fill_color, true)


func _draw_lane_director(center: Vector2) -> void:
	if _pkt.is_crashed or _pkt.lane_warning_level <= 0.12 or _pkt.active_evasion_lane == &"CENTER":
		return

	var bias: Vector2 = _pkt.lane_steer_bias
	var dir_2d := Vector2(bias.x, -bias.y)
	if dir_2d.length_squared() < 0.01:
		match _pkt.active_evasion_lane:
			&"LEFT":
				dir_2d = Vector2(-1.0, 0.0)
			&"RIGHT":
				dir_2d = Vector2(1.0, 0.0)
			&"CLIMB":
				dir_2d = Vector2(0.0, -1.0)
			&"DIVE":
				dir_2d = Vector2(0.0, 1.0)
			_:
				return

	var dir_norm: Vector2 = dir_2d.normalized()
	var perp := Vector2(-dir_norm.y, dir_norm.x)
	var cue_color: Color = COLOR_HUD_WARN if _pkt.lane_warning_level > 0.65 else COLOR_HUD_ACCENT
	cue_color.a = clampf(0.45 + _pkt.lane_warning_level * 0.55, 0.45, 1.0)

	# Flight-director target ring + directional chevron arrow from center boresight
	var cue_dist: float = lerpf(48.0, 86.0, clampf(_pkt.lane_warning_level, 0.0, 1.0))
	var tip: Vector2 = center + dir_norm * cue_dist
	var stem_start: Vector2 = center + dir_norm * 24.0
	draw_line(stem_start, tip, cue_color, 2.2, true)
	draw_line(tip, tip - dir_norm * 13.0 + perp * 9.0, cue_color, 2.6, true)
	draw_line(tip, tip - dir_norm * 13.0 - perp * 9.0, cue_color, 2.6, true)
	draw_arc(tip, 11.0, 0.0, TAU, 20, cue_color, 1.6, true)


func _directional_cue_for_lane(lane_id: StringName) -> String:
	match lane_id:
		&"LEFT":
			return "<<< BANK LEFT"
		&"RIGHT":
			return "BANK RIGHT >>>"
		&"CLIMB":
			return "^^^ PULL UP ^^^"
		&"DIVE":
			return "vvv DESCEND vvv"
		_:
			return "-> %s" % str(lane_id)


func _cardinal_for_heading(hdg: int) -> String:
	const DIRS: PackedStringArray = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	var idx: int = int(floor((float(hdg) + 22.5) / 45.0)) % 8
	return DIRS[idx]
