class_name PlayerLookInput
extends RefCounted
## 視点見回し用の共通入力処理（Phase 9-B）
## - マウス移動デルタとゲームパッド右スティック（デッドゾーン＋再スケーリング）を統合し、
##   yaw / pitch 回転角の更新量を算出する。
## - 将来の Phase 9-C（乗車中見回し）でも過度に密結合させず流用可能な構造とする。

var yaw_rad: float = 0.0
var pitch_rad: float = 0.0

var _pending_mouse_delta: Vector2 = Vector2.ZERO
var _external_look_stick: Vector2 = Vector2.ZERO
var _use_external_stick: bool = false


func reset(initial_yaw_rad: float = 0.0, initial_pitch_rad: float = 0.0) -> void:
	yaw_rad = wrapf(initial_yaw_rad, -PI, PI)
	pitch_rad = initial_pitch_rad
	_pending_mouse_delta = Vector2.ZERO
	_external_look_stick = Vector2.ZERO
	_use_external_stick = false


func clear_pending_deltas() -> void:
	_pending_mouse_delta = Vector2.ZERO
	_external_look_stick = Vector2.ZERO


func add_mouse_motion(relative: Vector2) -> void:
	_pending_mouse_delta += relative


func set_external_look_stick(stick: Vector2) -> void:
	_use_external_stick = true
	_external_look_stick = Vector2(clampf(stick.x, -1.0, 1.0), clampf(stick.y, -1.0, 1.0))


func clear_external_look_stick() -> void:
	_use_external_stick = false
	_external_look_stick = Vector2.ZERO


static func apply_axis_deadzone(raw_value: float, deadzone: float) -> float:
	var clamped: float = clampf(raw_value, -1.0, 1.0)
	var dz: float = clampf(deadzone, 0.0, 0.95)
	var abs_v: float = absf(clamped)
	if abs_v <= dz:
		return 0.0
	return clampf((abs_v - dz) / maxf(1.0 - dz, 0.001), 0.0, 1.0) * signf(clamped)


func sample_right_stick(deadzone: float) -> Vector2:
	if _use_external_stick:
		return Vector2(
			apply_axis_deadzone(_external_look_stick.x, deadzone),
			apply_axis_deadzone(_external_look_stick.y, deadzone)
		)
	var joypads: PackedInt32Array = Input.get_connected_joypads()
	if joypads.is_empty():
		return Vector2.ZERO
	var best_raw := Vector2.ZERO
	var best_len_sq: float = 0.0
	for joy_id in joypads:
		var rx: float = Input.get_joy_axis(joy_id, JOY_AXIS_RIGHT_X)
		var ry: float = Input.get_joy_axis(joy_id, JOY_AXIS_RIGHT_Y)
		var len_sq: float = rx * rx + ry * ry
		if len_sq > best_len_sq:
			best_len_sq = len_sq
			best_raw = Vector2(rx, ry)
	return Vector2(
		apply_axis_deadzone(best_raw.x, deadzone),
		apply_axis_deadzone(best_raw.y, deadzone)
	)


func step_look(
	delta: float,
	mouse_sens: float,
	gamepad_speed_rad_s: float,
	stick_deadzone: float,
	pitch_min_rad: float,
	pitch_max_rad: float,
	input_allowed: bool = true
) -> void:
	if not input_allowed:
		_pending_mouse_delta = Vector2.ZERO
		return

	var dyaw: float = -_pending_mouse_delta.x * mouse_sens
	var dpitch: float = -_pending_mouse_delta.y * mouse_sens
	_pending_mouse_delta = Vector2.ZERO

	if delta > 0.0:
		var stick: Vector2 = sample_right_stick(stick_deadzone)
		dyaw -= stick.x * gamepad_speed_rad_s * delta
		dpitch -= stick.y * gamepad_speed_rad_s * delta

	yaw_rad = wrapf(yaw_rad + dyaw, -PI, PI)
	pitch_rad = clampf(pitch_rad + dpitch, pitch_min_rad, pitch_max_rad)
