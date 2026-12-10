class_name VehicleLightController
extends RefCounted
## 車両灯火類（ヘッドライト・テール・ブレーキ・ハイマウント・ウインカー・ハザード・バックランプ）の
## 純粋ロジック制御。物理制動や入力デバイスから分離し、同時点灯と点滅位相を独立管理する。

var _profile: VehicleLightProfile = VehicleLightProfile.new()

var _headlights_on: bool = false
var _tail_lights_on: bool = false
var _brake_lights_on: bool = false
var _high_mount_stop_on: bool = false
var _reverse_lights_on: bool = false

var _left_blinker_active: bool = false
var _right_blinker_active: bool = false
var _hazard_active: bool = false

var _blink_timer_sec: float = 0.0
var _blink_phase_on: bool = false
## Phase 9-E: 故障した灯火（キーは VehicleDamageState.LAMP_KEYS）。点灯要求（従来キー）と実際の点灯（lamps_actual）を分離する。
var _broken_lamps: Dictionary = {}


func configure(profile: VehicleLightProfile) -> void:
	_profile = profile if profile != null else VehicleLightProfile.new()


func get_profile() -> VehicleLightProfile:
	return _profile


func toggle_left_blinker() -> void:
	if _left_blinker_active and not _hazard_active:
		_left_blinker_active = false
		_reset_blink_cycle(false)
		return
	_hazard_active = false
	_right_blinker_active = false
	_left_blinker_active = true
	_reset_blink_cycle(true)


func toggle_right_blinker() -> void:
	if _right_blinker_active and not _hazard_active:
		_right_blinker_active = false
		_reset_blink_cycle(false)
		return
	_hazard_active = false
	_left_blinker_active = false
	_right_blinker_active = true
	_reset_blink_cycle(true)


func toggle_hazard() -> void:
	if _hazard_active:
		_hazard_active = false
		_left_blinker_active = false
		_right_blinker_active = false
		_reset_blink_cycle(false)
		return
	_hazard_active = true
	_left_blinker_active = false
	_right_blinker_active = false
	_reset_blink_cycle(true)


func clear_blinkers() -> void:
	_hazard_active = false
	_left_blinker_active = false
	_right_blinker_active = false
	_reset_blink_cycle(false)


func step(
	delta: float,
	headlights_on: bool,
	foot_braking: bool,
	assist_brake_light: bool,
	reversing: bool
) -> void:
	_headlights_on = headlights_on
	_tail_lights_on = headlights_on
	_brake_lights_on = foot_braking or assist_brake_light
	_high_mount_stop_on = (_profile != null and _profile.has_high_mount_stop_lamp) and _brake_lights_on
	_reverse_lights_on = reversing

	var any_blinker_active: bool = _hazard_active or _left_blinker_active or _right_blinker_active
	if not any_blinker_active:
		_blink_timer_sec = 0.0
		_blink_phase_on = false
		return

	var cycle_sec: float = maxf(0.1, _profile.blinker_cycle_sec if _profile != null else 0.75)
	var duty_ratio: float = clampf(_profile.blinker_duty_ratio if _profile != null else 0.5, 0.1, 0.9)
	_blink_timer_sec = fposmod(_blink_timer_sec + maxf(0.0, delta), cycle_sec)
	_blink_phase_on = _blink_timer_sec < (cycle_sec * duty_ratio)


func get_light_state() -> Dictionary:
	var left_lit: bool = (_left_blinker_active or _hazard_active) and _blink_phase_on
	var right_lit: bool = (_right_blinker_active or _hazard_active) and _blink_phase_on
	var high_mount_req: bool = _high_mount_stop_on and (_profile == null or _profile.has_high_mount_stop_lamp)
	var actual: Dictionary = {
		"headlight_l": _headlights_on and not _broken_lamps.has("headlight_l"),
		"headlight_r": _headlights_on and not _broken_lamps.has("headlight_r"),
		"tail_l": _tail_lights_on and not _broken_lamps.has("tail_l"),
		"tail_r": _tail_lights_on and not _broken_lamps.has("tail_r"),
		"brake_l": _brake_lights_on and not _broken_lamps.has("brake_l"),
		"brake_r": _brake_lights_on and not _broken_lamps.has("brake_r"),
		"high_mount": high_mount_req and not _broken_lamps.has("high_mount"),
		"blinker_fl": left_lit and not _broken_lamps.has("blinker_fl"),
		"blinker_rl": left_lit and not _broken_lamps.has("blinker_rl"),
		"blinker_fr": right_lit and not _broken_lamps.has("blinker_fr"),
		"blinker_rr": right_lit and not _broken_lamps.has("blinker_rr"),
		"reverse": _reverse_lights_on and not _broken_lamps.has("reverse"),
	}
	return {
		"lamps_actual": actual,
		"broken_lamps": _broken_lamps.keys(),
		"headlights_on": _headlights_on,
		"tail_lights_on": _tail_lights_on,
		"brake_lights_on": _brake_lights_on,
		"high_mount_stop_on": _high_mount_stop_on,
		"reverse_lights_on": _reverse_lights_on,
		"left_blinker_active": _left_blinker_active,
		"right_blinker_active": _right_blinker_active,
		"hazard_active": _hazard_active,
		"left_blinker_lit": left_lit,
		"right_blinker_lit": right_lit,
		"blink_phase_on": _blink_phase_on,
	}


func _reset_blink_cycle(start_lit: bool) -> void:
	_blink_timer_sec = 0.0
	_blink_phase_on = start_lit


func set_broken_lamps(broken: Dictionary) -> void:
	_broken_lamps = broken.duplicate()


func get_broken_lamps() -> Dictionary:
	return _broken_lamps.duplicate()
