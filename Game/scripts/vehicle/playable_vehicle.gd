class_name PlayableVehicle
extends Node
## 通常プレイの型付き窓口。衝突ボディ・HUD・給油セッションは同一インスタンスを参照する。

@onready var body := get_parent() as RigidBody3D
@onready var _integrated := body as VehicleController
@onready var _legacy := body as LegacyVehicleControllerV007

var specs: VehicleSpecs:
	get:
		return _integrated.specs if _integrated != null else _legacy.specs


static func from_body(candidate: Node3D) -> PlayableVehicle:
	return candidate.get_node_or_null("PlayableVehicle") as PlayableVehicle


func apply_save_state(data: Dictionary) -> void:
	if _integrated != null:
		_integrated.apply_save_state(data)
	else:
		_legacy.apply_save_state(data)


func bind_world_builder(builder: TestWorldBuilder) -> void:
	if _integrated != null:
		_integrated.bind_world_builder(builder)
	else:
		_legacy.bind_world_builder(builder)


func export_save_state() -> Dictionary:
	return _integrated.export_save_state() if _integrated != null else _legacy.export_save_state()


func get_audio_controller() -> VehicleAudioController:
	return _integrated.get_audio_controller() if _integrated != null else _legacy.get_audio_controller()


func get_display_speed_kmh() -> float:
	return _integrated.get_display_speed_kmh() if _integrated != null else _legacy.get_display_speed_kmh()


func get_driver_camera() -> Camera3D:
	return _integrated.get_driver_camera() if _integrated != null else _legacy.get_driver_camera()


func get_driver_camera_rig() -> Node3D:
	return _integrated.get_driver_camera_rig() if _integrated != null else _legacy.get_driver_camera_rig()


func get_owned_vehicle_id() -> String:
	return _integrated.get_owned_vehicle_id() if _integrated != null else _legacy.get_owned_vehicle_id()


func get_up_alignment() -> float:
	return _integrated.get_up_alignment() if _integrated != null else _legacy.get_up_alignment()


func is_rolled_over() -> bool:
	return _integrated.is_rolled_over() if _integrated != null else _legacy.is_rolled_over()


func get_vertical_speed_mps() -> float:
	return absf(body.linear_velocity.y) if body != null else 0.0


func get_angular_speed_rad_s() -> float:
	return body.angular_velocity.length() if body != null else 0.0


func is_parking_locked() -> bool:
	if _integrated != null:
		return _integrated.is_parking_locked()
	return _legacy.is_parking_locked()


func is_parking_brake_engaged() -> bool:
	if _integrated != null:
		return _integrated.is_parking_brake_engaged()
	return _legacy.is_parking_brake_engaged()


func set_parking_brake_engaged(engaged: bool) -> void:
	if _integrated != null:
		_integrated.set_parking_brake_engaged(engaged)
	else:
		_legacy.set_parking_brake_engaged(engaged)


func get_exit_candidate_anchors() -> Array[Dictionary]:
	# 右ハンドル日本仕様: 運転席は -X 側（右側）、助手席は +X 側（左側）
	return [
		{"id": "driver_side", "local_pos": Vector3(-1.45, 0.0, 0.08), "face_local_dir": Vector3(-1.0, 0.0, 0.0)},
		{"id": "passenger_side", "local_pos": Vector3(1.45, 0.0, 0.08), "face_local_dir": Vector3(1.0, 0.0, 0.0)},
		{"id": "rear", "local_pos": Vector3(0.0, 0.0, -2.65), "face_local_dir": Vector3(0.0, 0.0, -1.0)},
		{"id": "front", "local_pos": Vector3(0.0, 0.0, 2.65), "face_local_dir": Vector3(0.0, 0.0, 1.0)},
		{"id": "driver_rear_diag", "local_pos": Vector3(-1.65, 0.0, -1.65), "face_local_dir": Vector3(-0.707, 0.0, -0.707)},
		{"id": "passenger_rear_diag", "local_pos": Vector3(1.65, 0.0, -1.65), "face_local_dir": Vector3(0.707, 0.0, -0.707)},
	]


func get_boarding_reference_points() -> Array[Vector3]:
	if body == null:
		return []
	var tf: Transform3D = body.global_transform
	var pts: Array[Vector3] = []
	for local_pt in [
		Vector3(-0.85, 0.85, 0.08),
		Vector3(0.85, 0.85, 0.08),
		Vector3(0.0, 0.85, -1.95),
		Vector3(0.0, 0.85, 1.95),
	]:
		pts.append(tf * local_pt)
	return pts


func arm_post_mount_input_guard(duration_sec: float = 0.16) -> void:
	var handler: VehicleInputHandler = _integrated.get_input_handler() if _integrated != null else _legacy.get_input_handler()
	if handler != null:
		handler.arm_post_mount_input_guard(duration_sec)


func clear_post_mount_input_guard() -> void:
	var handler: VehicleInputHandler = _integrated.get_input_handler() if _integrated != null else _legacy.get_input_handler()
	if handler != null:
		handler.clear_post_mount_input_guard()


func get_engine_rpm() -> float:
	return _integrated.get_engine_rpm() if _integrated != null else _legacy.get_engine_rpm()


func get_engine_state_name() -> String:
	return _integrated.get_engine_state_name() if _integrated != null else _legacy.get_engine_state_name()


func get_follow_anchor_transform() -> Transform3D:
	return _integrated.get_follow_anchor_transform() if _integrated != null else _legacy.get_follow_anchor_transform()


func get_forward_direction() -> Vector3:
	return _integrated.get_forward_direction() if _integrated != null else _legacy.get_forward_direction()


func get_fuel_system() -> FuelSystem:
	return _integrated.get_fuel_system() if _integrated != null else _legacy.get_fuel_system()


func get_gear_display() -> String:
	return _integrated.get_gear_display() if _integrated != null else _legacy.get_gear_display()


func get_grounded_wheel_count() -> int:
	return _integrated.get_grounded_wheel_count() if _integrated != null else _legacy.get_grounded_wheel_count()


func get_horizontal_speed_mps() -> float:
	return _integrated.get_horizontal_speed_mps() if _integrated != null else _legacy.get_horizontal_speed_mps()


func get_input_debug_state() -> Dictionary:
	return _integrated.get_input_debug_state() if _integrated != null else _legacy.get_input_debug_state()


func get_light_state() -> Dictionary:
	return _integrated.get_light_state() if _integrated != null else _legacy.get_light_state()


func get_road_recovery_debug_state() -> Dictionary:
	return _integrated.get_road_recovery_debug_state() if _integrated != null else _legacy.get_road_recovery_debug_state()


func get_shift_feedback() -> String:
	return _integrated.get_shift_feedback() if _integrated != null else _legacy.get_shift_feedback()


func get_shift_feedback_key() -> String:
	return _integrated.get_shift_feedback_key() if _integrated != null else _legacy.get_shift_feedback_key()


func get_shift_position_name() -> String:
	return _integrated.get_shift_position_name() if _integrated != null else _legacy.get_shift_position_name()


func get_trip_km() -> float:
	return _integrated.get_trip_km() if _integrated != null else _legacy.get_trip_km()


func is_engine_running() -> bool:
	return _integrated.is_engine_running() if _integrated != null else _legacy.is_engine_running()


func is_headlights_on() -> bool:
	return _integrated.is_headlights_on() if _integrated != null else _legacy.is_headlights_on()


func is_input_blocked() -> bool:
	return _integrated.is_input_blocked() if _integrated != null else _legacy.is_input_blocked()


func is_parking_brake_indicator_on() -> bool:
	return _integrated.is_parking_brake_indicator_on() if _integrated != null else _legacy.is_parking_brake_indicator_on()


func is_refueling_locked() -> bool:
	return _integrated.is_refueling_locked() if _integrated != null else _legacy.is_refueling_locked()


func is_stationary() -> bool:
	return _integrated.is_stationary() if _integrated != null else _legacy.is_stationary()


func reset_vehicle() -> void:
	if _integrated != null:
		_integrated.reset_vehicle()
	else:
		_legacy.reset_vehicle()


## 直前の道路復帰でテレポートしたか（安全な地点がなく拒否した場合 false）
func was_last_reset_applied() -> bool:
	return _integrated.was_last_reset_applied() if _integrated != null else _legacy.was_last_reset_applied()


## Phase 9-F: 搬送・レッカー用の安全な再配置（ok=false の場合は何も変えない）。
func service_relocate(target: Transform3D, stop_engine_now: bool = true) -> Dictionary:
	if _integrated != null:
		return _integrated.service_relocate(target, stop_engine_now)
	return _legacy.service_relocate(target, stop_engine_now)


func set_external_input(throttle: float, foot_brake: float, steer: float, handbrake: Variant = null) -> void:
	if _integrated != null:
		_integrated.set_external_input(throttle, foot_brake, steer, handbrake)
	else:
		_legacy.set_external_input(throttle, foot_brake, steer, handbrake)


func set_input_blocked(blocked: bool) -> void:
	if _integrated != null:
		_integrated.set_input_blocked(blocked)
	else:
		_legacy.set_input_blocked(blocked)


func set_refueling_locked(locked: bool) -> void:
	if _integrated != null:
		_integrated.set_refueling_locked(locked)
	else:
		_legacy.set_refueling_locked(locked)


func set_spawn_transform(new_spawn: Transform3D) -> void:
	if _integrated != null:
		_integrated.set_spawn_transform(new_spawn)
	else:
		_legacy.set_spawn_transform(new_spawn)
