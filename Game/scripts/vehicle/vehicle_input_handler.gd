class_name VehicleInputHandler
extends Node
## InputMap から車両操作入力を収集し、VehicleInputState を生成する。
## 自動テストや AI 制御時は use_external_input を有効にして外部入力を注入できる。

var use_external_input: bool = false
var _current_state: VehicleInputState = VehicleInputState.new()


func sample_input() -> VehicleInputState:
	if use_external_input:
		return _current_state

	_current_state.throttle = Input.get_action_strength("drive_throttle")
	_current_state.foot_brake = Input.get_action_strength("drive_brake")
	var steer_left: float = Input.get_action_strength("drive_steer_left")
	var steer_right: float = Input.get_action_strength("drive_steer_right")
	_current_state.steer = clampf(steer_left - steer_right, -1.0, 1.0)
	_current_state.handbrake = Input.is_action_pressed("drive_handbrake")
	return _current_state


func set_external_input(throttle: float, foot_brake: float, steer: float, handbrake: bool = false) -> void:
	use_external_input = true
	_current_state.throttle = clampf(throttle, 0.0, 1.0)
	_current_state.foot_brake = clampf(foot_brake, 0.0, 1.0)
	_current_state.steer = clampf(steer, -1.0, 1.0)
	_current_state.handbrake = handbrake


func clear_external_input() -> void:
	use_external_input = false
	_current_state.reset()
