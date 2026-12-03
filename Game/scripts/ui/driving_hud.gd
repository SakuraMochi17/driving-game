class_name DrivingHud
extends CanvasLayer
## 運転用 HUD（速度計・シフト状態・トリップメーター・簡易操作説明・FPS・ポーズ表示）

@onready var _speed_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/SpeedLabel") as Label
@onready var _shift_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/ShiftLabel") as Label
@onready var _trip_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/TripLabel") as Label
@onready var _status_label: Label = get_node_or_null("RootControl/TopLeftPanel/StatusLabel") as Label
@onready var _pause_overlay: Control = get_node_or_null("RootControl/PauseOverlay") as Control

var _vehicle: VehicleController
var _camera: FollowCamera


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_pause_visible(false)


func bind_sources(vehicle: VehicleController, camera: FollowCamera) -> void:
	_vehicle = vehicle
	_camera = camera


func set_pause_visible(visible_state: bool) -> void:
	if _pause_overlay != null:
		_pause_overlay.visible = visible_state


func _process(_delta: float) -> void:
	if _status_label != null:
		var fps: int = Engine.get_frames_per_second()
		var cam_mode: String = _camera.get_mode_name() if _camera != null else "N/A"
		_status_label.text = "v0.0.1 (Godot Prototype)\nFPS: %d | Cam: %s" % [fps, cam_mode]

	if _vehicle == null:
		return

	if _speed_label != null:
		_speed_label.text = "%3d km/h" % int(roundf(_vehicle.get_speed_kmh()))

	if _shift_label != null:
		var hb_suffix: String = "  [HANDBRAKE]" if _vehicle.is_handbrake_active() else ""
		_shift_label.text = "SHIFT: %s%s" % [_vehicle.get_shift_state(), hb_suffix]

	if _trip_label != null:
		_trip_label.text = "TRIP: %.2f km" % _vehicle.get_trip_km()
