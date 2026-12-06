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
