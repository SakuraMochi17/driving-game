class_name VehicleController
extends VehicleBody3D
## 車両物理制御（v0.0.3: Godot 標準 VehicleBody3D ベース）
## 車両諸元(VehicleSpecs)・入力処理(VehicleInputHandler)・表示処理(VehicleVisuals)と分離し、
## 物理速度と HUD 表示補正、および物理制動力と灯火類制御を独立して管理する。

signal vehicle_reset_completed

## 停車判定用ヒステリシスしきい値（水平速度 m/s）
## サスペンションの微小振動による 0<->1 km/h のちらつきを抑えつつ、実際の低速移動は正確に反映する
const STATIONARY_ENTER_SPEED_MPS: float = 0.18 # 約 0.65 km/h 以下で停止状態へ
const STATIONARY_EXIT_SPEED_MPS: float = 0.32  # 約 1.15 km/h 以上で走行状態へ復帰
const TRIP_MIN_HORIZONTAL_STEP_M: float = 0.004

@export var specs: VehicleSpecs
@export var input_handler_path: NodePath = NodePath("InputHandler")
@export var visuals_path: NodePath = NodePath("Visuals")

@onready var _input_handler: VehicleInputHandler = get_node_or_null(input_handler_path) as VehicleInputHandler
@onready var _visuals: VehicleVisuals = get_node_or_null(visuals_path) as VehicleVisuals

@onready var _wheel_fl: VehicleWheel3D = get_node_or_null("WheelFL") as VehicleWheel3D
@onready var _wheel_fr: VehicleWheel3D = get_node_or_null("WheelFR") as VehicleWheel3D
@onready var _wheel_rl: VehicleWheel3D = get_node_or_null("WheelRL") as VehicleWheel3D
@onready var _wheel_rr: VehicleWheel3D = get_node_or_null("WheelRR") as VehicleWheel3D
@onready var _driver_seat_marker: Marker3D = get_node_or_null("DriverSeatMarker") as Marker3D
@onready var _driver_camera_rig: Node3D = get_node_or_null("DriverSeatMarker/DriverCameraRig") as Node3D
@onready var _driver_camera: Camera3D = get_node_or_null("DriverSeatMarker/DriverCameraRig/DriverCamera") as Camera3D
@onready var _follow_anchor_marker: Marker3D = get_node_or_null("FollowAnchorMarker") as Marker3D

var _spawn_transform: Transform3D
var _current_steer_rad: float = 0.0
var _shift_state: String = "N"

# 制動・灯火類の状態（入力 / 物理制動力 / 灯火制御を分離）
var _is_foot_braking: bool = false
var _is_assist_brake_light_requested: bool = false # 将来の EV 回生ブレーキ / ACC 減速時の点灯要求用
var _is_reversing: bool = false
var _is_handbrake_active: bool = false
var _brake_light_on: bool = false
var _reverse_light_on: bool = false

# 停車判定（ヒステリシス付き）とトリップメーター
var _is_stationary: bool = true
var _trip_distance_m: float = 0.0
var _last_position: Vector3 = Vector3.ZERO


func _ready() -> void:
	if specs == null:
		specs = VehicleSpecs.new()

	_spawn_transform = global_transform
	_last_position = global_position
	_apply_specs_to_body()

	if _visuals != null:
		_visuals.setup_visuals(
			self,
			[_wheel_fl, _wheel_fr, _wheel_rl, _wheel_rr],
			specs.wheel_radius_m
		)


func _apply_specs_to_body() -> void:
	mass = specs.mass_kg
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


func _physics_process(delta: float) -> void:
	var input_state: VehicleInputState = _sample_input()
	_update_steering(input_state.steer, delta)
	_update_drivetrain_and_brakes(input_state)
	_apply_anti_roll_stabilizer()
	_update_stationary_state(input_state)
	_update_trip_meter()
	_update_lights()

	if _visuals != null:
		_visuals.update_visuals(_brake_light_on, _reverse_light_on, _current_steer_rad)


func _sample_input() -> VehicleInputState:
	if _input_handler != null:
		return _input_handler.sample_input()
	return VehicleInputState.new()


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


func _update_drivetrain_and_brakes(input_state: VehicleInputState) -> void:
	var forward_speed_mps: float = get_forward_speed_mps()
	var abs_speed_mps: float = absf(forward_speed_mps)

	_is_handbrake_active = input_state.handbrake
	_is_foot_braking = false
	_is_reversing = false

	var throttle: float = input_state.throttle
	var brake_rev: float = input_state.brake_reverse

	if input_state.handbrake:
		engine_force = 0.0
		brake = specs.handbrake_force
		# パーキングブレーキ単独時はフットブレーキ OFF（ブレーキランプ消灯）、
		# フットブレーキ（S）も同時入力されている場合はブレーキランプ点灯対象とする
		if brake_rev > 0.01:
			_is_foot_braking = true
			brake = maxf(specs.handbrake_force, specs.max_brake_force * brake_rev)
		_shift_state = "P" if abs_speed_mps < 0.3 else "D (HB)"
		return

	if throttle > 0.01:
		if forward_speed_mps < -0.5:
			# 後退中にアクセルを押した場合はまずブレーキで減速
			engine_force = 0.0
			brake = specs.max_brake_force * throttle
			_is_foot_braking = true
			_shift_state = "R"
		else:
			brake = 0.0
			engine_force = specs.compute_drive_force(throttle, forward_speed_mps, false)
			_shift_state = "D"
	elif brake_rev > 0.01:
		if forward_speed_mps > 0.5:
			# 前進中はフットブレーキとして動作
			engine_force = 0.0
			brake = specs.max_brake_force * brake_rev
			_is_foot_braking = true
			_shift_state = "D"
		else:
			# 停止時または後退中はバック（後退）として動作
			brake = 0.0
			engine_force = -specs.compute_drive_force(brake_rev, forward_speed_mps, true)
			_is_reversing = true
			_shift_state = "R"
	else:
		# アクセル・ブレーキともに無入力時は穏やかなエンジンブレーキ
		engine_force = 0.0
		brake = 1.2 if abs_speed_mps > 0.2 else 2.5
		if abs_speed_mps < 0.2:
			_shift_state = "N"
		elif forward_speed_mps >= 0.0:
			_shift_state = "D"
		else:
			_shift_state = "R"


func _update_stationary_state(input_state: VehicleInputState) -> void:
	# 水平移動速度のみで判定し、サスペンションの上下微小振動を停車判定から除外する
	var horiz_speed_mps: float = get_horizontal_speed_mps()
	var is_actively_driving: bool = (not input_state.handbrake) and (input_state.throttle > 0.01 or _is_reversing)

	if _is_stationary:
		if horiz_speed_mps >= STATIONARY_EXIT_SPEED_MPS or (is_actively_driving and horiz_speed_mps >= STATIONARY_ENTER_SPEED_MPS):
			_is_stationary = false
	else:
		if horiz_speed_mps <= STATIONARY_ENTER_SPEED_MPS and not is_actively_driving:
			_is_stationary = true


func _update_lights() -> void:
	# 灯火制御を物理制動力から分離（将来的に EV 回生ブレーキ / ACC 減速要求もここで統合可能）
	_brake_light_on = _is_foot_braking or _is_assist_brake_light_requested
	_reverse_light_on = _is_reversing


func _update_trip_meter() -> void:
	var current_pos: Vector3 = global_position
	var delta_vec: Vector3 = current_pos - _last_position
	var horiz_dist: float = Vector2(delta_vec.x, delta_vec.z).length()
	var total_dist: float = delta_vec.length()

	# 停車中の微小振動やリセットによるワープはトリップへ加算しない
	if not _is_stationary and horiz_dist >= TRIP_MIN_HORIZONTAL_STEP_M and total_dist < 5.0:
		_trip_distance_m += total_dist
	_last_position = current_pos


## -----------------------------------------------------------------------------
## 公開インターフェース（カメラ・HUD・テストから利用）
## -----------------------------------------------------------------------------

func set_spawn_transform(new_spawn: Transform3D) -> void:
	_spawn_transform = new_spawn


func reset_vehicle() -> void:
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	engine_force = 0.0
	brake = 0.0
	steering = 0.0
	_current_steer_rad = 0.0
	_shift_state = "N"
	_is_foot_braking = false
	_is_assist_brake_light_requested = false
	_is_reversing = false
	_is_handbrake_active = false
	_brake_light_on = false
	_reverse_light_on = false
	_is_stationary = true
	global_transform = _spawn_transform
	_last_position = global_position
	sleeping = false
	if _visuals != null:
		_visuals.update_visuals(false, false, 0.0)
	vehicle_reset_completed.emit()


func get_forward_direction() -> Vector3:
	return global_transform.basis.z.normalized()


func get_forward_speed_mps() -> float:
	return linear_velocity.dot(get_forward_direction())


func get_horizontal_speed_mps() -> float:
	return Vector2(linear_velocity.x, linear_velocity.z).length()


## 物理演算上の実測速度 (m/s)
func get_speed_mps() -> float:
	return linear_velocity.length()


## 物理演算上の実測速度 (km/h)
func get_speed_kmh() -> float:
	return get_speed_mps() * 3.6


## HUD 表示用の補正済み速度 (km/h) — 物理速度と分離し停車時の微小振動ちらつきを防止
func get_display_speed_kmh() -> float:
	if _is_stationary:
		return 0.0
	return get_horizontal_speed_mps() * 3.6


func is_stationary() -> bool:
	return _is_stationary


func get_shift_state() -> String:
	return _shift_state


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


## 将来の EV 回生ブレーキ / ACC 減速からのブレーキランプ点灯要求用フック（v0.0.3 では未使用）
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


func set_external_input(throttle: float, brake_reverse: float, steer: float, handbrake: bool = false) -> void:
	if _input_handler != null:
		_input_handler.set_external_input(throttle, brake_reverse, steer, handbrake)


func clear_external_input() -> void:
	if _input_handler != null:
		_input_handler.clear_external_input()
