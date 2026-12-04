class_name VehicleInputHandler
extends Node
## InputMap から車両操作入力を収集し、VehicleInputState を生成する（v0.0.5）。
## - キーボード（0/1）とゲームパッド（Xbox系基準アナログトリガー/スティック）をシームレスに切替
## - トリガーおよび左スティックのデッドゾーン処理と 0..1 再スケーリングを実施
## - コントローラー切断時の入力残留を防止（Input.joy_connection_changed 連携）
## - 自動テストや AI 制御時は use_external_input を有効にして外部入力を注入できる

const DEFAULT_TRIGGER_DEADZONE: float = 0.06
const DEFAULT_STICK_DEADZONE: float = 0.12

@export var trigger_deadzone: float = DEFAULT_TRIGGER_DEADZONE
@export var stick_deadzone: float = DEFAULT_STICK_DEADZONE

var use_external_input: bool = false
var _current_state: VehicleInputState = VehicleInputState.new()
var _active_input_device: String = "Keyboard"


func _ready() -> void:
	if not Input.joy_connection_changed.is_connected(on_joy_connection_changed):
		Input.joy_connection_changed.connect(on_joy_connection_changed)


func _exit_tree() -> void:
	if Input.joy_connection_changed.is_connected(on_joy_connection_changed):
		Input.joy_connection_changed.disconnect(on_joy_connection_changed)


func _input(event: InputEvent) -> void:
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


func sample_input() -> VehicleInputState:
	if use_external_input:
		_current_state.input_device = _active_input_device
		return _current_state

	var raw_throttle: float = Input.get_action_raw_strength("drive_throttle")
	var raw_brake: float = Input.get_action_raw_strength("drive_brake")
	var raw_steer_left: float = Input.get_action_raw_strength("drive_steer_left")
	var raw_steer_right: float = Input.get_action_raw_strength("drive_steer_right")

	_current_state.throttle = apply_trigger_deadzone(raw_throttle)
	_current_state.foot_brake = apply_trigger_deadzone(raw_brake)
	var raw_steer: float = clampf(raw_steer_left - raw_steer_right, -1.0, 1.0)
	_current_state.steer = apply_stick_deadzone(raw_steer)
	_current_state.handbrake = Input.is_action_pressed("drive_handbrake")
	_current_state.input_device = _active_input_device
	return _current_state


func get_active_input_device() -> String:
	return _active_input_device


func set_active_input_device_for_test(device_name: String) -> void:
	_active_input_device = device_name
	_current_state.input_device = _active_input_device


func set_external_input(throttle: float, foot_brake: float, steer: float, handbrake: bool = false) -> void:
	use_external_input = true
	_current_state.throttle = clampf(throttle, 0.0, 1.0)
	_current_state.foot_brake = clampf(foot_brake, 0.0, 1.0)
	_current_state.steer = clampf(steer, -1.0, 1.0)
	_current_state.handbrake = handbrake
	_current_state.input_device = _active_input_device


func clear_external_input() -> void:
	use_external_input = false
	_current_state.reset()
	_current_state.input_device = _active_input_device
