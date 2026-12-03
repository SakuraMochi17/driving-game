class_name VehicleController
extends VehicleBody3D
## 車両物理制御（v0.0.1: Godot 標準 VehicleBody3D ベース）
## 車両諸元(VehicleSpecs)・入力処理(VehicleInputHandler)・表示処理(VehicleVisuals)と分離し、
## 将来的に独自車両物理へ差し替える際も外部インターフェースを維持できる構造とする。

signal vehicle_reset_completed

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
@onready var _follow_anchor_marker: Marker3D = get_node_or_null("FollowAnchorMarker") as Marker3D

var _spawn_transform: Transform3D
var _current_steer_rad: float = 0.0
var _shift_state: String = "N"
var _is_braking: bool = false
var _is_reversing: bool = false
var _is_handbrake_active: bool = false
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
	_update_trip_meter()

	if _visuals != null:
		_visuals.update_visuals(_is_braking or _is_handbrake_active, _is_reversing, _current_steer_rad)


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
	# 接地している車輪がある通常走行時のみ、スタビライザー相当のロール復元トルクを適用する。
	# 回転軸の強制固定は行わないため、自然なロールや衝突・極端な挙動での横転は引き続き発生し得る。
	var grounded_wheels: int = get_grounded_wheel_count()
	if grounded_wheels == 0:
		return

	var up_vec: Vector3 = global_transform.basis.y.normalized()
	var forward_vec: Vector3 = global_transform.basis.z.normalized()
	var right_vec: Vector3 = global_transform.basis.x.normalized()

	# すでに大きく傾いて横転域に入っている場合（約 55 度超）は復元トルクを弱め、物理的な転覆を妨げない
	var tilt_cos: float = up_vec.dot(Vector3.UP)
	if tilt_cos < 0.57:
		return

	# 車体ローカル Z 軸周りのロール角とロール角速度を算出
	var roll_sin: float = clampf(right_vec.dot(Vector3.UP), -1.0, 1.0)
	var roll_angle_rad: float = asin(roll_sin)
	var roll_angular_vel: float = angular_velocity.dot(forward_vec)

	# 接地輪の割合に応じてスタビライザー効力をスケーリング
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
	_is_braking = false
	_is_reversing = false

	if input_state.handbrake:
		engine_force = 0.0
		brake = specs.handbrake_force
		_is_braking = true
		_shift_state = "P" if abs_speed_mps < 0.3 else "D (HB)"
		return

	var throttle: float = input_state.throttle
	var brake_rev: float = input_state.brake_reverse

	if throttle > 0.01:
		if forward_speed_mps < -0.5:
			# 後退中にアクセルを押した場合はまずブレーキで減速
			engine_force = 0.0
			brake = specs.max_brake_force * throttle
			_is_braking = true
			_shift_state = "R"
		else:
			brake = 0.0
			engine_force = specs.compute_drive_force(throttle, forward_speed_mps, false)
			_shift_state = "D"
	elif brake_rev > 0.01:
		if forward_speed_mps > 0.5:
			# 前進中はブレーキとして動作
			engine_force = 0.0
			brake = specs.max_brake_force * brake_rev
			_is_braking = true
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


func _update_trip_meter() -> void:
	var current_pos: Vector3 = global_position
	var delta_dist: float = current_pos.distance_to(_last_position)
	# リセット等による瞬間ワープを除外するため 1 ティックあたりの移動距離上限を設ける
	if delta_dist < 5.0:
		_trip_distance_m += delta_dist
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
	_is_braking = false
	_is_reversing = false
	_is_handbrake_active = false
	global_transform = _spawn_transform
	_last_position = global_position
	sleeping = false
	vehicle_reset_completed.emit()


func get_forward_direction() -> Vector3:
	# VehicleBody3D はローカル +Z 方向を前進とする
	return global_transform.basis.z.normalized()


func get_forward_speed_mps() -> float:
	return linear_velocity.dot(get_forward_direction())


func get_speed_mps() -> float:
	return linear_velocity.length()


func get_speed_kmh() -> float:
	return get_speed_mps() * 3.6


func get_shift_state() -> String:
	return _shift_state


func get_trip_km() -> float:
	return _trip_distance_m / 1000.0


func get_trip_m() -> float:
	return _trip_distance_m


func is_handbrake_active() -> bool:
	return _is_handbrake_active


func get_roll_angle_deg() -> float:
	var right_vec: Vector3 = global_transform.basis.x.normalized()
	return rad_to_deg(asin(clampf(right_vec.dot(Vector3.UP), -1.0, 1.0)))


func get_up_alignment() -> float:
	return global_transform.basis.y.normalized().dot(Vector3.UP)


func is_rolled_over() -> bool:
	# 車体の上方向が鉛直から 60 度以上傾いた状態を横転と判定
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


func get_driver_view_transform() -> Transform3D:
	if _driver_seat_marker != null:
		return _driver_seat_marker.global_transform
	return global_transform.translated_local(Vector3(-0.36, 1.12, 0.25))


func get_follow_anchor_transform() -> Transform3D:
	if _follow_anchor_marker != null:
		return _follow_anchor_marker.global_transform
	return global_transform.translated_local(Vector3(0.0, 1.35, 0.0))


func set_external_input(throttle: float, brake_reverse: float, steer: float, handbrake: bool = false) -> void:
	if _input_handler != null:
		_input_handler.set_external_input(throttle, brake_reverse, steer, handbrake)


func clear_external_input() -> void:
	if _input_handler != null:
		_input_handler.clear_external_input()
