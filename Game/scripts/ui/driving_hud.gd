class_name DrivingHud
extends CanvasLayer
## 運転用 HUD（v0.0.4: 速度計・RPM・P/R/N/Dシフト・変速段・エンジン状態・パーキングブレーキ警告・トリップ・操作説明・FPS）

@onready var _speed_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/SpeedLabel") as Label
@onready var _rpm_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/RpmLabel") as Label
@onready var _rpm_bar: ProgressBar = get_node_or_null("RootControl/SpeedPanel/VBox/RpmBar") as ProgressBar
@onready var _shift_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/ShiftLabel") as Label
@onready var _engine_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/EngineLabel") as Label
@onready var _parking_brake_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/ParkingBrakeLabel") as Label
@onready var _feedback_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/FeedbackLabel") as Label
@onready var _trip_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/TripLabel") as Label
@onready var _status_label: Label = get_node_or_null("RootControl/TopLeftPanel/StatusLabel") as Label
@onready var _pause_overlay: Control = get_node_or_null("RootControl/PauseOverlay") as Control

var _vehicle: VehicleController
var _camera: FollowCamera


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_pause_visible(false)
	if _parking_brake_label != null:
		_parking_brake_label.visible = false
	if _feedback_label != null:
		_feedback_label.visible = false


func bind_sources(vehicle: VehicleController, camera: FollowCamera) -> void:
	_vehicle = vehicle
	_camera = camera
	if _rpm_bar != null and _vehicle != null and _vehicle.specs != null:
		_rpm_bar.max_value = _vehicle.specs.rev_limit_rpm


func set_pause_visible(visible_state: bool) -> void:
	if _pause_overlay != null:
		_pause_overlay.visible = visible_state


func get_displayed_speed_text() -> String:
	return _speed_label.text if _speed_label != null else ""


func is_parking_brake_indicator_visible() -> bool:
	return _parking_brake_label != null and _parking_brake_label.visible


func _format_shift_strip(active_pos: String) -> String:
	var parts: Array[String] = []
	for p in ["P", "R", "N", "D"]:
		parts.append("[%s]" % p if p == active_pos else p)
	return " ".join(parts)


func _process(_delta: float) -> void:
	if _status_label != null:
		var fps: int = Engine.get_frames_per_second()
		var cam_mode: String = _camera.get_mode_name() if _camera != null else "N/A"
		_status_label.text = "v0.0.4 (Godot 4.7.2)\nFPS: %d | Cam: %s" % [fps, cam_mode]

	if _vehicle == null:
		return

	if _speed_label != null:
		_speed_label.text = "%3d km/h" % int(roundf(_vehicle.get_display_speed_kmh()))

	var rpm: float = _vehicle.get_engine_rpm()
	if _rpm_label != null:
		_rpm_label.text = "RPM: %4d" % int(roundf(rpm))
	if _rpm_bar != null:
		_rpm_bar.value = rpm

	if _shift_label != null:
		var pos_strip: String = _format_shift_strip(_vehicle.get_shift_position_name())
		_shift_label.text = "%s  |  GEAR: %s" % [pos_strip, _vehicle.get_gear_display()]

	if _engine_label != null:
		var eng_state: String = _vehicle.get_engine_state_name()
		_engine_label.text = "ENGINE: %s" % eng_state

	if _parking_brake_label != null:
		_parking_brake_label.visible = _vehicle.is_parking_brake_indicator_on()

	if _feedback_label != null:
		var fb: String = _vehicle.get_shift_feedback()
		_feedback_label.visible = fb != ""
		if fb != "":
			_feedback_label.text = fb

	if _trip_label != null:
		_trip_label.text = "TRIP: %.2f km" % _vehicle.get_trip_km()
