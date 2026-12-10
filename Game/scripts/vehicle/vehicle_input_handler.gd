class_name VehicleInputHandler
extends Node
## InputMap から車両操作入力を収集し、VehicleInputState を生成する（v0.0.7）。
## - キーボード（0/1）とゲームパッド（Xbox系基準アナログトリガー/スティック）をシームレスに切替
## - キーボードのアクセル（W / ↑）のみ立ち上がり/戻しランプ＋車速/回転数/ギア連動の開度補正を適用
## - ゲームパッド RT および外部入力（set_external_input）のアナログ値はキーボード補正で一切上書きしない
## - トリガーおよび左スティックのデッドゾーン処理と 0..1 再スケーリングを実施
## - コントローラー切断時の入力残留を防止（Input.joy_connection_changed 連携）

const DEFAULT_TRIGGER_DEADZONE: float = 0.06
const DEFAULT_STICK_DEADZONE: float = 0.12

## キーボードアクセル補正パラメータ（W / ↑ のみ適用、ゲームパッド・外部入力には非適用）
const KB_THROTTLE_RISE_SEC: float = 0.45
const KB_THROTTLE_RELEASE_SEC: float = 0.20
const KB_THROTTLE_LAUNCH_TARGET: float = 0.56
const KB_THROTTLE_NORMAL_TARGET: float = 0.66
const KB_THROTTLE_MAX_SUSTAINED: float = 0.84
const KB_THROTTLE_SUSTAIN_DELAY_SEC: float = 3.5
const KB_THROTTLE_SUSTAIN_RAMP_SEC: float = 5.0

@export var trigger_deadzone: float = DEFAULT_TRIGGER_DEADZONE
@export var stick_deadzone: float = DEFAULT_STICK_DEADZONE
@export var keyboard_throttle_rise_sec: float = KB_THROTTLE_RISE_SEC
@export var keyboard_throttle_release_sec: float = KB_THROTTLE_RELEASE_SEC

var use_external_input: bool = false
var _current_state: VehicleInputState = VehicleInputState.new()
var _active_input_device: String = "Keyboard"

# キーボードアクセル補正の内部状態
var _kb_throttle_value: float = 0.0
var _kb_ramp_progress: float = 0.0
var _kb_hold_time: float = 0.0
var _kb_test_override_enabled: bool = false
var _kb_test_override_pressed: bool = false

# 外部入力／切断時のパーキングブレーキ一時上書き（VehicleController が 1 回だけ消費する）
var _pending_handbrake_override: bool = false
var _pending_handbrake_value: bool = false
# 乗車直後の物理キー・ボタン持ち越し抑止ガード（set_external_input は阻害しない）
var _post_mount_guard_sec: float = 0.0
var _require_throttle_release_after_mount: bool = false
var _require_handbrake_release_after_mount: bool = false


func _ready() -> void:
	if not Input.joy_connection_changed.is_connected(on_joy_connection_changed):
		Input.joy_connection_changed.connect(on_joy_connection_changed)


func _exit_tree() -> void:
	if Input.joy_connection_changed.is_connected(on_joy_connection_changed):
		Input.joy_connection_changed.disconnect(on_joy_connection_changed)


func _input(event: InputEvent) -> void:
	# 乗車直後 PB ガードの解放検出は押下イベントの外で行う（押下イベント内では常に「押下中」になり永久ブロックになるため）
	if _require_handbrake_release_after_mount and InputMap.has_action("drive_handbrake") and event.is_action_released("drive_handbrake"):
		_require_handbrake_release_after_mount = false
	if event is InputEventKey:
		var key_ev := event as InputEventKey
		if key_ev.pressed and not key_ev.echo:
			_active_input_device = "Keyboard"
			_current_state.input_device = _active_input_device
	elif event is InputEventJoypadButton:
		var btn_ev := event as InputEventJoypadButton
		if btn_ev.pressed:
			_active_input_device = "Gamepad"
			_current_state.input_device = _active_input_device
	elif event is InputEventJoypadMotion:
		var motion_ev := event as InputEventJoypadMotion
		var threshold: float = stick_deadzone
		if motion_ev.axis == JOY_AXIS_TRIGGER_LEFT or motion_ev.axis == JOY_AXIS_TRIGGER_RIGHT:
			threshold = trigger_deadzone
		if absf(motion_ev.axis_value) >= threshold:
			_active_input_device = "Gamepad"
			_current_state.input_device = _active_input_device


func on_joy_connection_changed(_device_id: int, connected: bool) -> void:
	if not connected:
		# コントローラー切断時は即座に全アナログ/ボタン入力をゼロリセットして残留を防止する
		_current_state.reset()
		_reset_keyboard_throttle_state()
		_pending_handbrake_override = true
		_pending_handbrake_value = false
		if _active_input_device == "Gamepad":
			_active_input_device = "Keyboard"
		_current_state.input_device = _active_input_device


func apply_trigger_deadzone(raw_value: float) -> float:
	var clamped: float = clampf(raw_value, 0.0, 1.0)
	var dz: float = clampf(trigger_deadzone, 0.0, 0.95)
	if clamped <= dz:
		return 0.0
	return clampf((clamped - dz) / maxf(1.0 - dz, 0.001), 0.0, 1.0)


func apply_stick_deadzone(raw_value: float) -> float:
	var clamped: float = clampf(raw_value, -1.0, 1.0)
	var dz: float = clampf(stick_deadzone, 0.0, 0.95)
	var abs_v: float = absf(clamped)
	if abs_v <= dz:
		return 0.0
	var rescaled: float = clampf((abs_v - dz) / maxf(1.0 - dz, 0.001), 0.0, 1.0)
	return rescaled * signf(clamped)


func sample_input(
	delta: float = 0.0,
	speed_kmh: float = 0.0,
	engine_rpm: float = 0.0,
	current_gear: int = 0
) -> VehicleInputState:
	if _post_mount_guard_sec > 0.0 and delta > 0.0:
		_post_mount_guard_sec = maxf(_post_mount_guard_sec - delta, 0.0)
	_poll_handbrake_mount_release()
	if use_external_input:
		# 外部入力（テスト / AI）のアナログ値はキーボード補正で絶対に上書きしない
		_current_state.input_device = _active_input_device
		_current_state.keyboard_throttle_active = false
		return _current_state

	var raw_brake: float = Input.get_action_raw_strength("drive_brake")
	var raw_steer_left: float = Input.get_action_raw_strength("drive_steer_left")
	var raw_steer_right: float = Input.get_action_raw_strength("drive_steer_right")

	_current_state.foot_brake = apply_trigger_deadzone(raw_brake)
	var raw_steer: float = clampf(raw_steer_left - raw_steer_right, -1.0, 1.0)
	_current_state.steer = apply_stick_deadzone(raw_steer)

	if _kb_test_override_enabled:
		_current_state.throttle = _step_keyboard_throttle(
			_kb_test_override_pressed,
			delta,
			speed_kmh,
			engine_rpm,
			current_gear
		)
		_current_state.keyboard_throttle_active = _kb_test_override_pressed or _kb_throttle_value > 0.001
	else:
		var joy_throttle: float = _sample_gamepad_throttle_analog()
		var kb_pressed: bool = _is_keyboard_throttle_pressed()
		var raw_throttle: float = Input.get_action_raw_strength("drive_throttle")

		if _require_throttle_release_after_mount:
			if kb_pressed or joy_throttle > 0.05 or raw_throttle > 0.05:
				joy_throttle = 0.0
				kb_pressed = false
				raw_throttle = 0.0
			else:
				_require_throttle_release_after_mount = false

		if _post_mount_guard_sec > 0.0:
			joy_throttle = 0.0
			kb_pressed = false
			raw_throttle = 0.0

		if joy_throttle > 0.0:
			# ゲームパッド RT のアナログ値をそのまま採用（キーボード補正は適用しない）
			_reset_keyboard_throttle_state()
			_current_state.throttle = joy_throttle
			_current_state.keyboard_throttle_active = false
		elif _active_input_device == "Gamepad" and not kb_pressed:
			# ゲームパッド運用中のアクション入力もアナログ値を維持
			_reset_keyboard_throttle_state()
			_current_state.throttle = apply_trigger_deadzone(raw_throttle)
			_current_state.keyboard_throttle_active = false
		else:
			var effective_kb_pressed: bool = kb_pressed or raw_throttle > 0.5
			_current_state.throttle = _step_keyboard_throttle(
				effective_kb_pressed,
				delta,
				speed_kmh,
				engine_rpm,
				current_gear
			)
			_current_state.keyboard_throttle_active = effective_kb_pressed or _kb_throttle_value > 0.001

	# パーキングブレーキは VehicleController._unhandled_input のトグル方式へ移行済み（ここでは上書きしない）
	_current_state.input_device = _active_input_device
	return _current_state


func _sample_gamepad_throttle_analog() -> float:
	if not InputMap.has_action("drive_throttle"):
		return 0.0
	var joypads: PackedInt32Array = Input.get_connected_joypads()
	if joypads.is_empty():
		return 0.0
	var max_raw: float = 0.0
	for ev in InputMap.action_get_events("drive_throttle"):
		if ev is InputEventJoypadMotion:
			var motion := ev as InputEventJoypadMotion
			var expected_sign: float = signf(motion.axis_value)
			if expected_sign == 0.0:
				expected_sign = 1.0
			for joy_id in joypads:
				var axis_val: float = Input.get_joy_axis(joy_id, motion.axis)
				if axis_val * expected_sign > 0.0:
					max_raw = maxf(max_raw, absf(axis_val))
	return apply_trigger_deadzone(max_raw)


func _is_keyboard_throttle_pressed() -> bool:
	if not InputMap.has_action("drive_throttle"):
		return false
	for ev in InputMap.action_get_events("drive_throttle"):
		if ev is InputEventKey:
			var key_ev := ev as InputEventKey
			if key_ev.physical_keycode != KEY_NONE and Input.is_physical_key_pressed(key_ev.physical_keycode):
				return true
			if key_ev.keycode != KEY_NONE and Input.is_key_pressed(key_ev.keycode):
				return true
	return false


func _compute_keyboard_target_throttle(speed_kmh: float, engine_rpm: float, current_gear: int) -> float:
	# P / N / R レンジ（空ぶかし・後退）は穏やかな基準開度
	if current_gear <= 0:
		var non_drive_sustain: float = clampf((_kb_hold_time - 2.5) / 4.0, 0.0, 1.0) * 0.16
		return clampf(0.60 + non_drive_sustain, 0.56, 0.78)

	# D レンジ: 発進〜通常走行は 56〜68% を中心に自然な AT 変速を促し、
	# 高ギア・低回転負荷（登坂）・長時間継続加速時は最大 84%（キックダウン閾値 85% 未満）まで滑らかに引き上げる
	var speed_t: float = clampf(speed_kmh / 55.0, 0.0, 1.0)
	var base_target: float = lerpf(KB_THROTTLE_LAUNCH_TARGET, KB_THROTTLE_NORMAL_TARGET, speed_t)

	var gear_boost: float = 0.0
	if current_gear == 2:
		gear_boost = 0.02
	elif current_gear == 3:
		gear_boost = 0.06
	elif current_gear >= 4:
		gear_boost = 0.10

	# 2速以上で回転数が落ち込んだ場合（登坂や合流）に不足分を補う
	var low_rpm_boost: float = 0.0
	if current_gear >= 2 and speed_kmh > 8.0 and engine_rpm > 0.0 and engine_rpm < 2300.0:
		low_rpm_boost = clampf((2300.0 - engine_rpm) / 1100.0, 0.0, 1.0) * 0.08

	# 長時間継続加速（3.5s〜8.5s）で必要十分な加速力を確保
	var sustain_t: float = clampf(
		(_kb_hold_time - KB_THROTTLE_SUSTAIN_DELAY_SEC) / maxf(KB_THROTTLE_SUSTAIN_RAMP_SEC, 0.1),
		0.0,
		1.0
	)
	var sustain_boost: float = sustain_t * 0.14

	return clampf(
		base_target + gear_boost + low_rpm_boost + sustain_boost,
		KB_THROTTLE_LAUNCH_TARGET,
		KB_THROTTLE_MAX_SUSTAINED
	)


func _step_keyboard_throttle(
	pressed: bool,
	delta: float,
	speed_kmh: float,
	engine_rpm: float,
	current_gear: int
) -> float:
	if delta <= 0.0:
		return clampf(_kb_throttle_value, 0.0, 1.0)

	var rise_sec: float = maxf(keyboard_throttle_rise_sec, 0.05)
	var release_sec: float = maxf(keyboard_throttle_release_sec, 0.05)

	if pressed:
		_kb_hold_time += delta
		_kb_ramp_progress = minf(_kb_ramp_progress + delta / rise_sec, 1.0)
		var eased_ramp: float = lerpf(
			_kb_ramp_progress,
			_kb_ramp_progress * (2.0 - _kb_ramp_progress),
			0.35
		)
		var target: float = _compute_keyboard_target_throttle(speed_kmh, engine_rpm, current_gear)
		var desired: float = target * eased_ramp
		var max_up_rate: float = maxf((target / rise_sec) * 1.6, 1.2)
		var max_down_rate: float = 1.0 / release_sec
		if desired >= _kb_throttle_value:
			_kb_throttle_value = move_toward(_kb_throttle_value, desired, max_up_rate * delta)
		else:
			_kb_throttle_value = move_toward(_kb_throttle_value, desired, max_down_rate * delta)
	else:
		_kb_hold_time = 0.0
		_kb_ramp_progress = maxf(_kb_ramp_progress - delta / release_sec, 0.0)
		_kb_throttle_value = move_toward(_kb_throttle_value, 0.0, (1.0 / release_sec) * delta)

	return clampf(_kb_throttle_value, 0.0, 1.0)


func _reset_keyboard_throttle_state() -> void:
	_kb_throttle_value = 0.0
	_kb_ramp_progress = 0.0
	_kb_hold_time = 0.0


func reset_keyboard_throttle() -> void:
	_reset_keyboard_throttle_state()
	if not use_external_input:
		_current_state.throttle = 0.0
		_current_state.keyboard_throttle_active = false


func get_keyboard_throttle_value() -> float:
	return _kb_throttle_value


func set_keyboard_throttle_test_override(enabled: bool, pressed: bool = false) -> void:
	_kb_test_override_enabled = enabled
	_kb_test_override_pressed = pressed
	if enabled:
		use_external_input = false
		_active_input_device = "Keyboard"
		_current_state.input_device = _active_input_device
	else:
		_reset_keyboard_throttle_state()
		_current_state.throttle = 0.0
		_current_state.keyboard_throttle_active = false


func is_keyboard_throttle_test_override_enabled() -> bool:
	return _kb_test_override_enabled


func get_active_input_device() -> String:
	return _active_input_device


func set_active_input_device_for_test(device_name: String) -> void:
	_active_input_device = device_name
	_current_state.input_device = _active_input_device


func set_external_input(throttle: float, foot_brake: float, steer: float, handbrake: Variant = null) -> void:
	clear_post_mount_input_guard()
	_kb_test_override_enabled = false
	_kb_test_override_pressed = false
	_reset_keyboard_throttle_state()
	use_external_input = true
	_current_state.throttle = clampf(throttle, 0.0, 1.0)
	_current_state.foot_brake = clampf(foot_brake, 0.0, 1.0)
	_current_state.steer = clampf(steer, -1.0, 1.0)
	_current_state.keyboard_throttle_active = false
	if handbrake != null:
		var hb_bool: bool = bool(handbrake)
		_current_state.handbrake = hb_bool
		_pending_handbrake_override = true
		_pending_handbrake_value = hb_bool
	_current_state.input_device = _active_input_device


func consume_pending_handbrake_override() -> Variant:
	if _pending_handbrake_override:
		_pending_handbrake_override = false
		return _pending_handbrake_value
	return null


func clear_pending_handbrake_override() -> void:
	_pending_handbrake_override = false


func sync_handbrake_state(engaged: bool) -> void:
	_current_state.handbrake = engaged
	_pending_handbrake_override = false


func get_handbrake_state() -> bool:
	return _current_state.handbrake


func clear_external_input() -> void:
	use_external_input = false
	_kb_test_override_enabled = false
	_kb_test_override_pressed = false
	_reset_keyboard_throttle_state()
	_pending_handbrake_override = false
	_current_state.reset()
	_current_state.input_device = _active_input_device


func arm_post_mount_input_guard(duration_sec: float = 0.16) -> void:
	_post_mount_guard_sec = maxf(duration_sec, 0.0)
	_require_throttle_release_after_mount = true
	_require_handbrake_release_after_mount = true
	_reset_keyboard_throttle_state()


func clear_post_mount_input_guard() -> void:
	_post_mount_guard_sec = 0.0
	_require_throttle_release_after_mount = false
	_require_handbrake_release_after_mount = false


## PB 押下イベント処理中に呼ばれる。乗車時から押しっぱなしの持ち越し入力だけを無視する。
## 押下イベント内では Input.is_action_pressed() が常に true になるため、ここでは解放判定を行わない
## （解放は _input の解放イベントと sample_input の毎フレーム監視で検出する）。
func consume_handbrake_mount_guard() -> bool:
	if _post_mount_guard_sec > 0.0:
		return true
	return _require_handbrake_release_after_mount


func is_handbrake_mount_guard_active() -> bool:
	return _post_mount_guard_sec > 0.0 or _require_handbrake_release_after_mount


func _poll_handbrake_mount_release() -> void:
	if not _require_handbrake_release_after_mount:
		return
	if not InputMap.has_action("drive_handbrake") or not Input.is_action_pressed("drive_handbrake"):
		_require_handbrake_release_after_mount = false
