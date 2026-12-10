class_name InputDeviceTracker
extends Node
## 操作案内用の「最後に使った入力デバイス」判定（Phase 9-E 実機フィードバック補修）。
## - 判定規則は VehicleInputHandler の既存判定（キー押下 / パッドのボタン・軸がデッドゾーン超過）を踏襲し、
##   案内の切替用にスティックの閾値を高めにしてドリフト・微小入力では切り替えない。
## - マウス移動は短時間の累積移動量が一定以上のときだけキーボード／マウスへ切り替える（机の振動などで頻繁に切り替えない）。
## - ゲームパッドが 1 台もなくなったらキーボード／マウスへ戻す。
## - 設定 input_prompt_mode（auto / keyboard / gamepad）で固定できる。
## 1 つのシーンに 1 つ置き、static の current() で参照する（HUD・タイトルがそれぞれ生成）。

signal device_changed(device: String)

const DEVICE_KEYBOARD: String = "keyboard"
const DEVICE_GAMEPAD: String = "gamepad"
const MODE_AUTO: String = "auto"
const MODE_KEYBOARD: String = "keyboard"
const MODE_GAMEPAD: String = "gamepad"
const MODES: Array[String] = [MODE_AUTO, MODE_KEYBOARD, MODE_GAMEPAD]

## スティックはこの値以上で切替（運転入力のデッドゾーン 0.12 より高い。ドリフトは通常 0.1〜0.25）
const SWITCH_STICK_THRESHOLD: float = 0.5
const SWITCH_TRIGGER_THRESHOLD: float = 0.35
## マウス: 0.3 秒以内の累積移動がこの量を超えたら切替
const MOUSE_SWITCH_PX: float = 60.0
const MOUSE_WINDOW_SEC: float = 0.3

static var _active: InputDeviceTracker

var _detected: String = DEVICE_KEYBOARD
var _mode: String = MODE_AUTO
var _mouse_accum: float = 0.0
var _mouse_window: float = 0.0


static func current() -> InputDeviceTracker:
	return _active if is_instance_valid(_active) else null


## 案内に使うデバイス（トラッカーがなければキーボード）
static func current_device() -> String:
	var t: InputDeviceTracker = current()
	return t.get_device() if t != null else DEVICE_KEYBOARD


func _enter_tree() -> void:
	_active = self
	process_mode = Node.PROCESS_MODE_ALWAYS


func _exit_tree() -> void:
	if _active == self:
		_active = null


func _ready() -> void:
	if not Input.joy_connection_changed.is_connected(_on_joy_connection_changed):
		Input.joy_connection_changed.connect(_on_joy_connection_changed)


func get_device() -> String:
	if _mode == MODE_KEYBOARD:
		return DEVICE_KEYBOARD
	if _mode == MODE_GAMEPAD:
		return DEVICE_GAMEPAD
	return _detected


func get_detected_device() -> String:
	return _detected


func get_mode() -> String:
	return _mode


func set_mode(mode: String) -> void:
	var m: String = mode if mode in MODES else MODE_AUTO
	if m == _mode:
		return
	var before: String = get_device()
	_mode = m
	if get_device() != before:
		device_changed.emit(get_device())


func _set_detected(device: String) -> void:
	if device == _detected:
		return
	var before: String = get_device()
	_detected = device
	if get_device() != before:
		device_changed.emit(get_device())


func _process(delta: float) -> void:
	if _mouse_window > 0.0:
		_mouse_window = maxf(_mouse_window - delta, 0.0)
		if _mouse_window <= 0.0:
			_mouse_accum = 0.0


func _input(event: InputEvent) -> void:
	process_event(event)


## 1 イベントを判定する（テストからも直接呼べる）
func process_event(event: InputEvent) -> void:
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo:
			_set_detected(DEVICE_KEYBOARD)
	elif event is InputEventMouseButton:
		if (event as InputEventMouseButton).pressed:
			_set_detected(DEVICE_KEYBOARD)
	elif event is InputEventMouseMotion:
		if _detected == DEVICE_KEYBOARD:
			return
		if _mouse_window <= 0.0:
			_mouse_accum = 0.0
			_mouse_window = MOUSE_WINDOW_SEC
		_mouse_accum += (event as InputEventMouseMotion).relative.length()
		if _mouse_accum >= MOUSE_SWITCH_PX:
			_mouse_accum = 0.0
			_mouse_window = 0.0
			_set_detected(DEVICE_KEYBOARD)
	elif event is InputEventJoypadButton:
		if (event as InputEventJoypadButton).pressed:
			_set_detected(DEVICE_GAMEPAD)
	elif event is InputEventJoypadMotion:
		var m := event as InputEventJoypadMotion
		var th: float = SWITCH_STICK_THRESHOLD
		if m.axis == JOY_AXIS_TRIGGER_LEFT or m.axis == JOY_AXIS_TRIGGER_RIGHT:
			th = SWITCH_TRIGGER_THRESHOLD
		if absf(m.axis_value) >= th:
			_set_detected(DEVICE_GAMEPAD)


func _on_joy_connection_changed(_device_id: int, connected: bool) -> void:
	handle_joy_connection(connected, Input.get_connected_joypads().size())


## 切断で 1 台もなくなったらキーボード／マウスへ戻す（テストから台数を指定できる）
func handle_joy_connection(connected: bool, remaining_pads: int) -> void:
	if not connected and remaining_pads <= 0:
		_set_detected(DEVICE_KEYBOARD)
