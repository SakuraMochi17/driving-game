class_name VehicleController
extends VehicleBody3D
## 車両物理制御（v0.0.5: パワートレイン・AT制御改善・燃料消費＆燃費計測・ゲームパッド統合）
## 車両諸元(VehicleSpecs)・パワートレイン(PowertrainBase)・変速機(TransmissionBase)・
## 燃料系(FuelSystem)・入力処理(VehicleInputHandler)・表示処理(VehicleVisuals)・音声(VehicleAudioController)を分離する。

signal vehicle_reset_completed
signal shift_feedback_changed(message: String)

## 停車判定用ヒステリシスしきい値（水平速度 m/s）
const STATIONARY_ENTER_SPEED_MPS: float = 0.18
const STATIONARY_EXIT_SPEED_MPS: float = 0.32
const TRIP_MIN_HORIZONTAL_STEP_M: float = 0.004

@export var specs: VehicleSpecs
@export var input_handler_path: NodePath = NodePath("InputHandler")
@export var visuals_path: NodePath = NodePath("Visuals")
@export var audio_controller_path: NodePath = NodePath("AudioController")

@onready var _input_handler: VehicleInputHandler = get_node_or_null(input_handler_path) as VehicleInputHandler
@onready var _visuals: VehicleVisuals = get_node_or_null(visuals_path) as VehicleVisuals
@onready var _audio_controller: VehicleAudioController = get_node_or_null(audio_controller_path) as VehicleAudioController

@onready var _wheel_fl: VehicleWheel3D = get_node_or_null("WheelFL") as VehicleWheel3D
@onready var _wheel_fr: VehicleWheel3D = get_node_or_null("WheelFR") as VehicleWheel3D
@onready var _wheel_rl: VehicleWheel3D = get_node_or_null("WheelRL") as VehicleWheel3D
@onready var _wheel_rr: VehicleWheel3D = get_node_or_null("WheelRR") as VehicleWheel3D
@onready var _driver_seat_marker: Marker3D = get_node_or_null("DriverSeatMarker") as Marker3D
@onready var _driver_camera_rig: Node3D = get_node_or_null("DriverSeatMarker/DriverCameraRig") as Node3D
@onready var _driver_camera: Camera3D = get_node_or_null("DriverSeatMarker/DriverCameraRig/DriverCamera") as Camera3D
@onready var _follow_anchor_marker: Marker3D = get_node_or_null("FollowAnchorMarker") as Marker3D

var powertrain: PowertrainBase
var transmission: TransmissionBase
var fuel_system: FuelSystem

var _spawn_transform: Transform3D
var _current_steer_rad: float = 0.0
var _last_input_state: VehicleInputState = VehicleInputState.new()

# 制動・灯火類の状態（入力 / 物理制動力 / 灯火制御を分離）
var _is_foot_braking: bool = false
var _is_assist_brake_light_requested: bool = false
var _is_reversing: bool = false
var _is_handbrake_active: bool = false
var _brake_light_on: bool = false
var _reverse_light_on: bool = false

# 停車判定・トリップ・シフト/燃料/給油通知
var _is_stationary: bool = true
var _trip_distance_m: float = 0.0
var _last_position: Vector3 = Vector3.ZERO
var _shift_feedback_message: String = ""
var _shift_feedback_timer: float = 0.0
var _is_refueling_locked: bool = false


func _ready() -> void:
	if specs == null:
		specs = VehicleSpecs.new()

	_spawn_transform = global_transform
	_last_position = global_position
	_init_powertrain_and_transmission()
	_apply_specs_to_body()

	if _visuals != null:
		_visuals.setup_visuals(
			self,
			[_wheel_fl, _wheel_fr, _wheel_rl, _wheel_rr],
			specs.wheel_radius_m
		)
	if _audio_controller != null:
		_audio_controller.setup_audio(specs)


func _init_powertrain_and_transmission() -> void:
	# 将来的に specs.powertrain_type / specs.transmission_type に応じて具体クラスを差し替え可能
	powertrain = GasolineEngine.new()
	powertrain.configure(specs)

	transmission = AutomaticTransmission.new()
	transmission.configure(specs)

	fuel_system = FuelSystem.new()
	fuel_system.configure(specs)
	# 初期状態: P レンジ、エンジン停止（OFF）、燃料満タン（40L）


func _apply_specs_to_body() -> void:
	mass = specs.mass_kg
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = specs.rolling_linear_damp

	var all_wheels: Array[VehicleWheel3D] = [_wheel_fl, _wheel_fr, _wheel_rl, _wheel_rr]
	for w in all_wheels:
		if w != null:
			w.wheel_radius = specs.wheel_radius_m

	var front_traction: bool = (
		specs.drivetrain == VehicleSpecs.DrivetrainType.FWD
		or specs.drivetrain == VehicleSpecs.DrivetrainType.AWD
	)
	var rear_traction: bool = (
		specs.drivetrain == VehicleSpecs.DrivetrainType.RWD
		or specs.drivetrain == VehicleSpecs.DrivetrainType.AWD
	)

	if _wheel_fl != null:
		_wheel_fl.use_as_steering = true
		_wheel_fl.use_as_traction = front_traction
	if _wheel_fr != null:
		_wheel_fr.use_as_steering = true
		_wheel_fr.use_as_traction = front_traction
	if _wheel_rl != null:
		_wheel_rl.use_as_steering = false
		_wheel_rl.use_as_traction = rear_traction
	if _wheel_rr != null:
		_wheel_rr.use_as_steering = false
		_wheel_rr.use_as_traction = rear_traction


func _unhandled_input(event: InputEvent) -> void:
	if get_tree().paused:
		return
	if event.is_action_pressed("engine_toggle"):
		toggle_engine()
	elif event.is_action_pressed("shift_towards_p"):
		request_shift_towards_p()
	elif event.is_action_pressed("shift_towards_d"):
		request_shift_towards_d()


func _physics_process(delta: float) -> void:
	if delta <= 0.0:
		return

	var input_state: VehicleInputState = _sample_input()
	_copy_last_input_state(input_state)

	_update_steering(input_state.steer, delta)
	_update_powertrain_and_drivetrain(input_state, delta)
	_apply_anti_roll_stabilizer()
	_update_stationary_state(input_state)
	var step_distance_m: float = _update_trip_meter()
	_update_fuel_system(input_state, delta, step_distance_m)
	_update_lights()

	if _shift_feedback_timer > 0.0:
		_shift_feedback_timer = maxf(_shift_feedback_timer - delta, 0.0)
		if _shift_feedback_timer <= 0.0:
			_shift_feedback_message = ""

	if _visuals != null:
		_visuals.update_visuals(_brake_light_on, _reverse_light_on, _current_steer_rad)

	if _audio_controller != null and powertrain != null:
		_audio_controller.update_audio(
			delta,
			powertrain.ignition_state,
			powertrain.get_rpm(),
			powertrain.get_load(),
			get_speed_kmh(),
			get_grounded_wheel_count()
		)


func _sample_input() -> VehicleInputState:
	if _input_handler != null:
		return _input_handler.sample_input()
	return VehicleInputState.new()


func _copy_last_input_state(src: VehicleInputState) -> void:
	_last_input_state.throttle = src.throttle
	_last_input_state.foot_brake = src.foot_brake
	_last_input_state.steer = src.steer
	_last_input_state.handbrake = src.handbrake
	_last_input_state.input_device = src.input_device


func _update_steering(steer_input: float, delta: float) -> void:
	var speed_kmh: float = get_speed_kmh()
	var speed_factor: float = specs.get_speed_steer_factor(speed_kmh)
	var target_steer: float = steer_input * specs.get_max_steer_rad() * speed_factor
	_current_steer_rad = move_toward(_current_steer_rad, target_steer, specs.steer_speed_rad * delta)
	steering = _current_steer_rad


func _apply_anti_roll_stabilizer() -> void:
	var grounded_wheels: int = get_grounded_wheel_count()
	if grounded_wheels == 0:
		return

	var up_vec: Vector3 = global_transform.basis.y.normalized()
	var forward_vec: Vector3 = global_transform.basis.z.normalized()
	var right_vec: Vector3 = global_transform.basis.x.normalized()

	var tilt_cos: float = up_vec.dot(Vector3.UP)
	if tilt_cos < 0.57:
		return

	var roll_sin: float = clampf(right_vec.dot(Vector3.UP), -1.0, 1.0)
	var roll_angle_rad: float = asin(roll_sin)
	var roll_angular_vel: float = angular_velocity.dot(forward_vec)

	var ground_ratio: float = float(grounded_wheels) / 4.0
	var restoring_torque: float = (
		-roll_angle_rad * specs.anti_roll_stiffness
		- roll_angular_vel * specs.anti_roll_damping
	) * ground_ratio
	apply_torque(forward_vec * restoring_torque)


func _update_powertrain_and_drivetrain(input_state: VehicleInputState, delta: float) -> void:
	var forward_speed_mps: float = get_forward_speed_mps()
	var abs_speed_mps: float = absf(forward_speed_mps)
	var wheel_circumference: float = maxf(TAU * specs.wheel_radius_m, 0.1)
	var wheel_rpm: float = (abs_speed_mps / wheel_circumference) * 60.0

	_is_handbrake_active = input_state.handbrake
	_is_foot_braking = input_state.foot_brake > 0.01
	_is_reversing = transmission.is_reverse()

	var effective_throttle: float = 0.0 if _is_refueling_locked else input_state.throttle
	if _is_refueling_locked and input_state.throttle > 0.05 and _shift_feedback_timer <= 0.0:
		_set_feedback_message("Refueling in progress: cannot drive", 1.8)

	# 燃料が空の場合は即座にエンジンを停止させる
	if fuel_system != null and fuel_system.is_empty() and (powertrain.is_running() or powertrain.is_starting()):
		powertrain.stop_engine()
		_set_feedback_message("Fuel empty! Engine stopped", 3.5)

	var drive_engaged: bool = transmission.is_drive_engaged() and powertrain.is_running() and not _is_refueling_locked
	var gear_ratio: float = transmission.get_active_gear_ratio()

	# 1. パワートレイン更新（始動・停止・アイドル・空ぶかし・トルク曲線・レブリミット・エンブレ）
	powertrain.step(delta, effective_throttle, wheel_rpm, drive_engaged, gear_ratio, specs.final_drive_ratio)

	# 2. 自動変速更新（D レンジ時、負荷・勾配・ブレーキ状態を渡す）
	if powertrain.is_running() and not _is_refueling_locked:
		var at := transmission as AutomaticTransmission
		if at != null:
			at.set_driving_context(powertrain.get_load(), get_forward_direction().y, _is_foot_braking)
		transmission.update_gear(delta, forward_speed_mps, effective_throttle, powertrain.get_rpm())
		gear_ratio = transmission.get_active_gear_ratio()

	# 3. 制動力の合算（フットブレーキ / パーキングブレーキ / パーキングロックはすべて独立系統）
	var applied_brake: float = 0.0
	if _is_foot_braking:
		applied_brake = maxf(applied_brake, specs.max_brake_force * input_state.foot_brake)
	if _is_handbrake_active:
		applied_brake = maxf(applied_brake, specs.handbrake_force)
	if transmission.is_parking_locked() or _is_refueling_locked:
		applied_brake = maxf(applied_brake, specs.parking_lock_force)

	# 4. 駆動力とエンジンブレーキの適用
	var applied_engine_force: float = 0.0

	if _is_refueling_locked or not powertrain.is_running() or not transmission.is_drive_engaged():
		# 給油中・エンジン停止中・P / N レンジでは駆動力を完全に遮断
		applied_engine_force = 0.0
	elif not _is_foot_braking and not _is_handbrake_active:
		var is_rev: bool = transmission.is_reverse()
		var speed_limit_mps: float = (specs.max_reverse_speed_kmh if is_rev else specs.max_speed_kmh) / 3.6
		var directional_speed_mps: float = -forward_speed_mps if is_rev else forward_speed_mps

		if effective_throttle > 0.01:
			if directional_speed_mps < speed_limit_mps:
				var wheel_torque_nm: float = powertrain.get_output_torque_nm() * gear_ratio * specs.final_drive_ratio
				var raw_force: float = (wheel_torque_nm / maxf(specs.wheel_radius_m, 0.1)) * specs.drivetrain_force_scale
				# 最高速付近でのみ緩やかに減衰
				var speed_fade: float = clampf(1.0 - maxf(directional_speed_mps, 0.0) / maxf(speed_limit_mps, 1.0) * 0.25, 0.35, 1.0)
				applied_engine_force = raw_force * speed_fade * (-1.0 if is_rev else 1.0)
		else:
			# アクセルオフ時: 低速域ではクリープ現象、中高速域ではエンジンブレーキ
			var creep_target_mps: float = specs.creep_target_speed_kmh / 3.6
			if directional_speed_mps < creep_target_mps:
				var creep_ratio: float = clampf(1.0 - maxf(directional_speed_mps, 0.0) / maxf(creep_target_mps, 0.1), 0.15, 1.0)
				applied_engine_force = specs.creep_force * creep_ratio * (-1.0 if is_rev else 1.0)
			else:
				var eb_torque_nm: float = powertrain.get_engine_brake_torque_nm() * gear_ratio * specs.final_drive_ratio
				var eb_brake_force: float = (eb_torque_nm / maxf(specs.wheel_radius_m, 0.1)) * specs.engine_brake_force_scale * 0.018
				applied_brake = maxf(applied_brake, clampf(eb_brake_force, 1.2, 14.0))

	# N レンジ無入力・微速時の自然停止抵抗のみ極小で付与
	if transmission.get_shift_position() == TransmissionBase.ShiftPosition.N and applied_brake == 0.0 and abs_speed_mps < 0.15:
		applied_brake = 0.5

	# 簡易空気抵抗（速度の二乗に比例、高速域の自然な最高速バランスと 4 速巡航を両立）
	var speed_mps: float = linear_velocity.length()
	if speed_mps > 0.5 and specs.aero_drag_coeff > 0.0:
		var aero_force: Vector3 = -linear_velocity.normalized() * (specs.aero_drag_coeff * speed_mps * speed_mps)
		apply_central_force(aero_force)

	engine_force = applied_engine_force
	brake = applied_brake


func _update_fuel_system(input_state: VehicleInputState, delta: float, step_distance_m: float) -> void:
	if fuel_system == null or powertrain == null or transmission == null:
		return

	var effective_throttle: float = 0.0 if _is_refueling_locked else input_state.throttle
	var drive_engaged: bool = transmission.is_drive_engaged() and powertrain.is_running() and not _is_refueling_locked

	fuel_system.step(
		delta,
		powertrain.ignition_state,
		powertrain.get_rpm(),
		effective_throttle,
		powertrain.get_load(),
		powertrain.get_output_torque_nm(),
		drive_engaged,
		get_display_speed_kmh(),
		_is_stationary,
		step_distance_m
	)

	if fuel_system.is_empty() and (powertrain.is_running() or powertrain.is_starting()):
		powertrain.stop_engine()
		engine_force = 0.0
		_set_feedback_message("Fuel empty! Engine stopped", 3.5)


func _update_stationary_state(input_state: VehicleInputState) -> void:
	var horiz_speed_mps: float = get_horizontal_speed_mps()
	var is_actively_driving: bool = (
		powertrain.is_running()
		and transmission.is_drive_engaged()
		and not _is_refueling_locked
		and not _is_handbrake_active
		and not _is_foot_braking
		and (input_state.throttle > 0.01 or horiz_speed_mps >= STATIONARY_ENTER_SPEED_MPS)
	)

	if _is_stationary:
		if horiz_speed_mps >= STATIONARY_EXIT_SPEED_MPS or (is_actively_driving and horiz_speed_mps >= STATIONARY_ENTER_SPEED_MPS):
			_is_stationary = false
	else:
		if horiz_speed_mps <= STATIONARY_ENTER_SPEED_MPS and not is_actively_driving:
			_is_stationary = true


func _update_lights() -> void:
	# 物理制動力と灯火制御を分離（パーキングブレーキ単独・Pレンジロックでは点灯しない）
	_brake_light_on = _is_foot_braking or _is_assist_brake_light_requested
	_reverse_light_on = _is_reversing


func _update_trip_meter() -> float:
	var current_pos: Vector3 = global_position
	var delta_vec: Vector3 = current_pos - _last_position
	var horiz_dist: float = Vector2(delta_vec.x, delta_vec.z).length()
	var total_dist: float = delta_vec.length()
	var added_dist: float = 0.0

	if not _is_stationary and horiz_dist >= TRIP_MIN_HORIZONTAL_STEP_M and total_dist < 5.0:
		_trip_distance_m += total_dist
		added_dist = total_dist
	_last_position = current_pos
	return added_dist


## -----------------------------------------------------------------------------
## エンジン・シフト・給油ロック操作インターフェース
## -----------------------------------------------------------------------------

func toggle_engine() -> void:
	if powertrain == null:
		return
	if powertrain.ignition_state == PowertrainBase.IgnitionState.OFF:
		start_engine()
	else:
		stop_engine()


func start_engine() -> void:
	if powertrain == null:
		return
	if _is_refueling_locked:
		_set_feedback_message("Cannot start engine while refueling", 2.2)
		return
	if fuel_system != null and fuel_system.is_empty():
		_set_feedback_message("Cannot start engine: Fuel empty", 2.5)
		return
	powertrain.start_engine()


func stop_engine() -> void:
	if powertrain != null:
		powertrain.stop_engine()


func set_refueling_locked(locked: bool) -> void:
	_is_refueling_locked = locked
	if locked:
		engine_force = 0.0


func is_refueling_locked() -> bool:
	return _is_refueling_locked


func request_shift_towards_p() -> bool:
	return _perform_shift_step(-1)


func request_shift_towards_d() -> bool:
	return _perform_shift_step(1)


func request_shift_position(target_pos: TransmissionBase.ShiftPosition) -> bool:
	if transmission == null:
		return false
	if _is_refueling_locked:
		_set_feedback_message("Cannot shift gear while refueling", 2.2)
		return false
	var input_state: VehicleInputState = _sample_input()
	var ok: bool = (transmission as AutomaticTransmission).request_shift_position(
		target_pos,
		get_forward_speed_mps(),
		input_state.foot_brake > 0.05
	)
	_handle_shift_result(ok)
	return ok


func _perform_shift_step(direction: int) -> bool:
	if transmission == null:
		return false
	if _is_refueling_locked:
		_set_feedback_message("Cannot shift gear while refueling", 2.2)
		return false
	var input_state: VehicleInputState = _sample_input()
	var ok: bool = transmission.request_shift_step(
		direction,
		get_forward_speed_mps(),
		input_state.foot_brake > 0.05
	)
	_handle_shift_result(ok)
	return ok


func _handle_shift_result(ok: bool) -> void:
	if not ok and transmission.last_shift_feedback != "":
		_set_feedback_message(transmission.last_shift_feedback, 2.2)
	elif ok:
		_shift_feedback_message = ""
		_shift_feedback_timer = 0.0


func _set_feedback_message(message: String, duration_sec: float = 2.2) -> void:
	_shift_feedback_message = message
	_shift_feedback_timer = duration_sec
	shift_feedback_changed.emit(_shift_feedback_message)


## -----------------------------------------------------------------------------
## 公開インターフェース（カメラ・HUD・ワールド・テストから利用）
## -----------------------------------------------------------------------------

func set_spawn_transform(new_spawn: Transform3D) -> void:
	_spawn_transform = new_spawn


func reset_vehicle() -> void:
	# 注意: 車両リセットでは原則として燃料残量を回復させない
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	engine_force = 0.0
	brake = 0.0
	steering = 0.0
	_current_steer_rad = 0.0
	_is_foot_braking = false
	_is_assist_brake_light_requested = false
	_is_handbrake_active = false
	_is_stationary = true
	global_transform = _spawn_transform
	_last_position = global_position
	sleeping = false
	var at := transmission as AutomaticTransmission
	if at != null:
		at.reset_shift_memory()
	_update_lights()
	if _visuals != null:
		_visuals.update_visuals(_brake_light_on, _reverse_light_on, 0.0)
	vehicle_reset_completed.emit()


func get_fuel_system() -> FuelSystem:
	return fuel_system


func get_input_handler() -> VehicleInputHandler:
	return _input_handler


func get_input_debug_state() -> Dictionary:
	var device: String = _input_handler.get_active_input_device() if _input_handler != null else _last_input_state.input_device
	return {
		"throttle": _last_input_state.throttle,
		"foot_brake": _last_input_state.foot_brake,
		"steer": _last_input_state.steer,
		"handbrake": _last_input_state.handbrake,
		"device": device,
	}


func get_forward_direction() -> Vector3:
	return global_transform.basis.z.normalized()


func get_forward_speed_mps() -> float:
	return linear_velocity.dot(get_forward_direction())


func get_horizontal_speed_mps() -> float:
	return Vector2(linear_velocity.x, linear_velocity.z).length()


func get_speed_mps() -> float:
	return linear_velocity.length()


func get_speed_kmh() -> float:
	return get_speed_mps() * 3.6


func get_display_speed_kmh() -> float:
	if _is_stationary:
		return 0.0
	return get_horizontal_speed_mps() * 3.6


func is_stationary() -> bool:
	return _is_stationary


func get_engine_rpm() -> float:
	return powertrain.get_rpm() if powertrain != null else 0.0


func get_engine_load() -> float:
	return powertrain.get_load() if powertrain != null else 0.0


func is_engine_running() -> bool:
	return powertrain != null and powertrain.is_running()


func get_engine_state_name() -> String:
	return powertrain.get_ignition_state_name() if powertrain != null else "OFF"


func get_shift_position_name() -> String:
	return transmission.get_shift_position_name() if transmission != null else "P"


func get_current_gear() -> int:
	return transmission.get_current_gear() if transmission != null else 0


func get_gear_display() -> String:
	return transmission.get_gear_display() if transmission != null else "P"


func get_shift_state() -> String:
	return get_gear_display()


func get_shift_feedback() -> String:
	return _shift_feedback_message


func is_parking_locked() -> bool:
	return transmission != null and transmission.is_parking_locked()


func get_trip_km() -> float:
	return _trip_distance_m / 1000.0


func get_trip_m() -> float:
	return _trip_distance_m


func is_handbrake_active() -> bool:
	return _is_handbrake_active


func is_brake_light_on() -> bool:
	return _brake_light_on


func is_reverse_light_on() -> bool:
	return _reverse_light_on


func is_parking_brake_indicator_on() -> bool:
	return _is_handbrake_active


func set_assist_brake_light_request(active: bool) -> void:
	_is_assist_brake_light_requested = active


func get_roll_angle_deg() -> float:
	var right_vec: Vector3 = global_transform.basis.x.normalized()
	return rad_to_deg(asin(clampf(right_vec.dot(Vector3.UP), -1.0, 1.0)))


func get_up_alignment() -> float:
	return global_transform.basis.y.normalized().dot(Vector3.UP)


func is_rolled_over() -> bool:
	return get_up_alignment() < 0.5


func get_grounded_wheel_count() -> int:
	var count: int = 0
	for wheel in [_wheel_fl, _wheel_fr, _wheel_rl, _wheel_rr]:
		if wheel != null and wheel.is_in_contact():
			count += 1
	return count


func get_drivetrain_summary() -> Dictionary:
	return {
		"fl_traction": _wheel_fl != null and _wheel_fl.use_as_traction,
		"fr_traction": _wheel_fr != null and _wheel_fr.use_as_traction,
		"rl_traction": _wheel_rl != null and _wheel_rl.use_as_traction,
		"rr_traction": _wheel_rr != null and _wheel_rr.use_as_traction,
		"fl_steering": _wheel_fl != null and _wheel_fl.use_as_steering,
		"fr_steering": _wheel_fr != null and _wheel_fr.use_as_steering,
		"rl_steering": _wheel_rl != null and _wheel_rl.use_as_steering,
		"rr_steering": _wheel_rr != null and _wheel_rr.use_as_steering,
	}


func get_driver_camera() -> Camera3D:
	return _driver_camera


func get_driver_camera_rig() -> Node3D:
	return _driver_camera_rig


func get_driver_view_transform() -> Transform3D:
	if _driver_camera != null:
		return _driver_camera.global_transform
	if _driver_seat_marker != null:
		return _driver_seat_marker.global_transform
	return global_transform.translated_local(Vector3(-0.36, 1.25, 0.08))


func get_follow_anchor_transform() -> Transform3D:
	if _follow_anchor_marker != null:
		return _follow_anchor_marker.global_transform
	return global_transform.translated_local(Vector3(0.0, 1.35, 0.0))


func get_visuals() -> VehicleVisuals:
	return _visuals


func get_audio_controller() -> VehicleAudioController:
	return _audio_controller


func set_external_input(throttle: float, foot_brake: float, steer: float, handbrake: bool = false) -> void:
	if _input_handler != null:
		_input_handler.set_external_input(throttle, foot_brake, steer, handbrake)


func clear_external_input() -> void:
	if _input_handler != null:
		_input_handler.clear_external_input()
