class_name TireChassisPrototype
extends SuspensionChassisPrototype
## Phase 8-C タイヤ物理・3 独立制動/静止保持・速度感応アッカーマンステア統合隔離試作
##
## - Phase 8-B (`SuspensionChassisPrototype`) の公開契約・100 テスト互換を 100% 維持しつつ、
##   4 輪 `TireForceModel` を `external_wheel_force_callback` 経由で `_integrate_forces` に統合する。
## - `freeze` や無条件座標固定を一切使わず、タイヤ接線摩擦上限 μ(F_z)*F_z の範囲内で
##   ①フットブレーキ ②パーキングブレーキ(PB) ③P レンジパーキングロック の 3 独立系統を実現する。
## - 車両ローカル座標: +Z=前, +Y=上, +X=左（正の舵角で左旋回）。

enum ShiftRange {
	P,
	R,
	N,
	D,
}

const BRAKE_LIGHT_MIN_INPUT: float = 0.05
const ODOMETER_COMMIT_THRESHOLD_M: float = 0.002
const ODOMETER_MAX_SINGLE_STEP_M: float = 5.0
const HOLDING_STATIONARY_MAX_TANGENT_SPEED_MPS: float = 0.03
const HOLDING_STATIONARY_MAX_YAW_RATE_RAD_S: float = 0.03

@export var tire_specs: TireDynamicsSpecs
@export var initial_shift_range: ShiftRange = ShiftRange.P
@export var initial_engine_running: bool = false
@export var initial_parking_brake_engaged: bool = false
@export var enable_keyboard_demo_controls: bool = false

@export_group("Phase 8-C Prototype Drive / Creep Inputs")
## D/R レンジかつエンジン ON 時の駆動軸合計クリープトルク [N*m]（Phase 8-D でトルコンへ置換予定）
@export var creep_enabled: bool = true
@export var creep_axle_torque_nm: float = 160.0
## クリープトルクが線形減衰して 0 になる車速 [m/s]（約 7.2 km/h）
@export var creep_fade_speed_mps: float = 2.0
## Phase 8-D 前の隔離テスト用・駆動軸最大トルク [N*m]
@export var max_drive_axle_torque_nm: float = 1200.0
## 隔離テスト用・簡易最高車速 [m/s]（約 151 km/h）
@export var max_drive_speed_mps: float = 42.0

var _tire_models: Array[TireForceModel] = []
var _wheel_substep_eval_count: Array[int] = [0, 0, 0, 0]
var _internal_tire_callback: Callable = Callable()
var _user_wheel_force_callback: Callable = Callable()
var _demo_keys_active: bool = false

var _shift_range: ShiftRange = ShiftRange.P
var _engine_running: bool = false
var _parking_brake_engaged: bool = false

var _throttle_input: float = 0.0
var _foot_brake_input: float = 0.0
var _steer_input: float = 0.0
var _current_center_steer_rad: float = 0.0
var _current_max_steer_rad: float = 0.0

var _direct_drive_torque_enabled: bool = false
var _direct_axle_drive_torque_nm: float = 0.0
var _cruise_control_enabled: bool = false
var _cruise_target_speed_mps: float = 0.0

# 走行距離積算（静止保持中は 0 厳守、接地面投影・トリップ/オド独立端数管理）
var _trip_distance_m: float = 0.0
var _odometer_m: float = 0.0
var _odometer_prev_pos: Vector3 = Vector3.ZERO
var _trip_pending_vec: Vector3 = Vector3.ZERO
var _odometer_pending_vec: Vector3 = Vector3.ZERO
var _odometer_initialized: bool = false

# 1 物理ステップあたりの計算負荷プロファイリング（マイクロ秒）
var _profile_samples: int = 0
var _profile_last_usec: int = 0
var _profile_min_usec: int = 0
var _profile_max_usec: int = 0
var _profile_total_usec: int = 0


func _ready() -> void:
	_shift_range = initial_shift_range
	_engine_running = initial_engine_running
	_parking_brake_engaged = initial_parking_brake_engaged
	if tire_specs == null:
		tire_specs = TireDynamicsSpecs.new()
	super._ready()
	_configure_tire_models()
	_internal_tire_callback = Callable(self, "_evaluate_wheel_tire_force")
	_sync_external_wheel_force_callback()
	_odometer_prev_pos = get_com_world_position()
	_trip_pending_vec = Vector3.ZERO
	_odometer_pending_vec = Vector3.ZERO
	_odometer_initialized = true
	if tire_specs != null and chassis_specs != null:
		_current_max_steer_rad = tire_specs.compute_speed_sensitive_max_steer_rad(0.0, chassis_specs.get_wheelbase_m())


func apply_chassis_specs(new_specs: ChassisSuspensionSpecs) -> void:
	super.apply_chassis_specs(new_specs)
	if tire_specs == null:
		tire_specs = TireDynamicsSpecs.new()
	_configure_tire_models()


func apply_tire_specs(new_specs: TireDynamicsSpecs) -> void:
	tire_specs = new_specs if new_specs != null else TireDynamicsSpecs.new()
	_configure_tire_models()


func _configure_tire_models() -> void:
	_tire_models.clear()
	if chassis_specs == null or tire_specs == null or _wheels.size() < 4:
		return
	# 総質量ベース（バネ上分担質量 + バネ下質量、4 輪総和 = m_total）で各輪の接線慣性を構成する。
	# 剛体適用時に質量比 m_s / m_total を掛けることで、鉛直釣合い(m_s)を保ちつつ
	# 水平並進運動方程式 m_total * a = ΣF_tire と路面反力テレメトリを厳密一致させる。
	var m_tot_front: float = chassis_specs.get_front_corner_sprung_mass_kg() + maxf(chassis_specs.unsprung_mass_front_wheel_kg, 0.0)
	var m_tot_rear: float = chassis_specs.get_rear_corner_sprung_mass_kg() + maxf(chassis_specs.unsprung_mass_rear_wheel_kg, 0.0)
	for i in range(4):
		var w: RaycastWheelSuspension = _wheels[i]
		var model := TireForceModel.new()
		var corner_mass: float = m_tot_front if w.is_front else m_tot_rear
		model.configure(tire_specs, w.is_front, w.wheel_radius_m, corner_mass)
		_tire_models.append(model)
	_wheel_substep_eval_count = [0, 0, 0, 0]


func _sync_external_wheel_force_callback() -> void:
	if not _internal_tire_callback.is_valid():
		_internal_tire_callback = Callable(self, "_evaluate_wheel_tire_force")
	if external_wheel_force_callback != _internal_tire_callback:
		_user_wheel_force_callback = external_wheel_force_callback
		external_wheel_force_callback = _internal_tire_callback


func _get_sprung_to_total_mass_ratio() -> float:
	if chassis_specs == null:
		return 1.0
	var m_total: float = maxf(chassis_specs.total_curb_mass_kg, 1.0)
	var m_sprung: float = maxf(chassis_specs.get_sprung_mass_kg(), 1.0)
	return clampf(m_sprung / m_total, 0.1, 1.0)


func _unhandled_input(event: InputEvent) -> void:
	if not enable_keyboard_demo_controls or DisplayServer.get_name() == "headless":
		return
	if event is InputEventKey:
		var key_ev := event as InputEventKey
		if key_ev.pressed and not key_ev.echo:
			match key_ev.keycode:
				KEY_SPACE:
					toggle_parking_brake()
				KEY_1:
					set_shift_range(ShiftRange.P)
				KEY_2:
					set_shift_range(ShiftRange.R)
				KEY_3:
					set_shift_range(ShiftRange.N)
				KEY_4:
					set_shift_range(ShiftRange.D)
				KEY_I:
					set_engine_running(not _engine_running)


func _physics_process(delta: float) -> void:
	if enable_keyboard_demo_controls:
		_sample_demo_keyboard_controls()
	super._physics_process(delta)


func _sample_demo_keyboard_controls() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var th: float = 1.0 if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP) else 0.0
	var br: float = 1.0 if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN) else 0.0
	var st: float = 0.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		st += 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		st -= 1.0
	var any_pressed: bool = th > 0.0 or br > 0.0 or not is_zero_approx(st)
	if any_pressed or _demo_keys_active:
		_throttle_input = th
		_foot_brake_input = br
		_steer_input = st
		_demo_keys_active = any_pressed


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _pending_teleport_frames > 0:
		super._integrate_forces(state)
		_odometer_prev_pos = state.transform * center_of_mass
		_trip_pending_vec = Vector3.ZERO
		_odometer_pending_vec = Vector3.ZERO
		_odometer_initialized = true
		return

	if chassis_specs == null or tire_specs == null or _wheels.size() < 4 or _tire_models.size() < 4:
		super._integrate_forces(state)
		return

	var dt: float = state.step
	if dt <= 0.0:
		return

	var t0_usec: int = Time.get_ticks_usec()
	_sync_external_wheel_force_callback()

	# 1. 速度感応アッカーマンステア角を更新してからサス＆タイヤ評価を実行
	_update_steering(state.transform.basis, state.linear_velocity, dt)
	var n_sub: int = clampi(suspension_substeps, 1, 8)
	var sub_dt: float = dt / float(n_sub)
	for i in range(4):
		_wheel_substep_eval_count[i] = 0

	# 2. Phase 8-B サスペンション＋external_wheel_force_callback（接地輪タイヤ力＋外部フック合成）を実行
	super._integrate_forces(state)

	# 3. 浮上輪・サブステップ途中離地輪について不足分の浮上ステップを正確に回して接触解除＆角速度更新を完遂
	var axle_torque_nm: float = _compute_current_axle_drive_torque_nm(state.transform.basis, state.linear_velocity)
	var driven_count: int = _get_driven_wheel_count()
	var per_driven_torque_nm: float = axle_torque_nm / float(maxi(driven_count, 1))
	var park_lock_on: bool = is_park_lock_engaged()
	for i in range(4):
		var w: RaycastWheelSuspension = _wheels[i]
		var model: TireForceModel = _tire_models[i]
		var remaining_substeps: int = n_sub - _wheel_substep_eval_count[i]
		if not w.is_grounded and remaining_substeps > 0:
			var driven: bool = is_driven_wheel_index(i)
			var air_input := {
				"dt": sub_dt,
				"grounded": false,
				"normal_load_n": 0.0,
				"contact_velocity_world": Vector3.ZERO,
				"wheel_forward_world": w.get_wheel_forward_world(state.transform.basis),
				"wheel_right_world": w.get_wheel_right_world(state.transform.basis),
				"contact_normal_world": state.transform.basis.y.normalized(),
				"drive_torque_nm": per_driven_torque_nm if driven else 0.0,
				"service_brake_input": _foot_brake_input,
				"parking_brake_engaged": _parking_brake_engaged,
				"park_lock_engaged": park_lock_on,
				"is_driven_wheel": driven,
				"external_holding_active": false,
			}
			for _r in range(remaining_substeps):
				model.evaluate_step(air_input)
		w.angular_velocity_rad_s = model.angular_velocity_rad_s

	# 4. 走行距離積算（剛体重心基準・接地面投影・保持中は 0 厳守・トリップ/オド独立管理）
	_update_odometer(state.transform * center_of_mass)

	# 5. プロファイリング計測記録
	var elapsed_usec: int = maxi(Time.get_ticks_usec() - t0_usec, 0)
	_record_step_profile(elapsed_usec)


func _update_steering(chassis_basis: Basis, lin_vel: Vector3, dt: float) -> void:
	var wheelbase_m: float = chassis_specs.get_wheelbase_m()
	var horiz_speed: float = Vector2(lin_vel.x, lin_vel.z).length()
	_current_max_steer_rad = tire_specs.compute_speed_sensitive_max_steer_rad(horiz_speed, wheelbase_m)
	var target_center_rad: float = clampf(_steer_input, -1.0, 1.0) * _current_max_steer_rad

	var returning: bool = (
		absf(target_center_rad) < absf(_current_center_steer_rad)
		or (target_center_rad * _current_center_steer_rad < 0.0)
	)
	var rate: float = tire_specs.steer_return_rate_rad_s if returning else tire_specs.steer_rate_rad_s
	_current_center_steer_rad = move_toward(_current_center_steer_rad, target_center_rad, maxf(rate, 0.1) * dt)
	_apply_ackermann_to_front_wheels(_current_center_steer_rad)


func _apply_ackermann_to_front_wheels(center_steer_rad: float) -> void:
	if _wheels.size() < 2 or chassis_specs == null or tire_specs == null:
		return
	var ack: Vector2 = tire_specs.compute_ackermann_angles_rad(
		center_steer_rad,
		chassis_specs.get_wheelbase_m(),
		chassis_specs.track_front_m
	)
	_wheels[0].steer_angle_rad = ack.x
	_wheels[1].steer_angle_rad = ack.y


func _compute_current_axle_drive_torque_nm(chassis_basis: Basis, lin_vel: Vector3) -> float:
	if _direct_drive_torque_enabled:
		return _direct_axle_drive_torque_nm
	if not _engine_running:
		return 0.0
	if _shift_range == ShiftRange.P or _shift_range == ShiftRange.N:
		return 0.0

	var dir_sign: float = 1.0 if _shift_range == ShiftRange.D else -1.0
	var fwd_vec: Vector3 = chassis_basis.z.normalized()
	var signed_fwd_speed: float = lin_vel.dot(fwd_vec)
	var dir_speed: float = signed_fwd_speed * dir_sign

	if _cruise_control_enabled:
		var target_dir_speed: float = maxf(_cruise_target_speed_mps, 0.0)
		var speed_err: float = target_dir_speed - dir_speed
		# 定常旋回・微速テスト用の簡易比例駆動（ブレーキ非使用、正の駆動トルクのみ）
		var cruise_torque: float = clampf(speed_err * 650.0 + 45.0, 0.0, max_drive_axle_torque_nm)
		return dir_sign * cruise_torque

	var drive_torque: float = 0.0
	if creep_enabled and creep_axle_torque_nm > 0.0:
		var fade_speed: float = maxf(creep_fade_speed_mps, 0.1)
		var creep_ratio: float = clampf(1.0 - maxf(dir_speed, 0.0) / fade_speed, 0.0, 1.0)
		drive_torque += creep_axle_torque_nm * creep_ratio

	if _throttle_input > 0.0:
		var speed_limit_ratio: float = 1.0
		if max_drive_speed_mps > 1.0 and dir_speed > max_drive_speed_mps * 0.85:
			speed_limit_ratio = clampf(
				(max_drive_speed_mps - dir_speed) / (max_drive_speed_mps * 0.15),
				0.0,
				1.0
			)
		drive_torque = maxf(drive_torque, _throttle_input * max_drive_axle_torque_nm * speed_limit_ratio)

	return dir_sign * drive_torque


func _evaluate_wheel_tire_force(
	wheel: RaycastWheelSuspension,
	chassis_xform: Transform3D,
	lin_vel: Vector3,
	ang_vel: Vector3,
	sub_dt: float
) -> Vector3:
	var idx: int = _wheels.find(wheel)
	if idx < 0 or idx >= _tire_models.size():
		return Vector3.ZERO

	_wheel_substep_eval_count[idx] += 1
	var model: TireForceModel = _tire_models[idx]
	var com_world: Vector3 = chassis_xform * center_of_mass
	var r_arm: Vector3 = wheel.contact_point_world - com_world
	var contact_vel_world: Vector3 = lin_vel + ang_vel.cross(r_arm)

	var driven: bool = is_driven_wheel_index(idx)
	var axle_torque_nm: float = _compute_current_axle_drive_torque_nm(chassis_xform.basis, lin_vel)
	var driven_count: int = _get_driven_wheel_count()
	var wheel_drive_torque_nm: float = (axle_torque_nm / float(maxi(driven_count, 1))) if driven else 0.0

	var out: Dictionary = model.evaluate_step({
		"dt": sub_dt,
		"grounded": wheel.is_grounded,
		"normal_load_n": wheel.tire_normal_load_n,
		"contact_velocity_world": contact_vel_world,
		"wheel_forward_world": wheel.get_wheel_forward_world(chassis_xform.basis),
		"wheel_right_world": wheel.get_wheel_right_world(chassis_xform.basis),
		"contact_normal_world": wheel.contact_normal_world,
		"drive_torque_nm": wheel_drive_torque_nm,
		"service_brake_input": _foot_brake_input,
		"parking_brake_engaged": _parking_brake_engaged,
		"park_lock_engaged": is_park_lock_engaged(),
		"is_driven_wheel": driven,
		"external_holding_active": false,
	})
	# 実路面反力 F_tire は telemetry へそのまま保持し、バネ上剛体(mass=m_s)へは
	# 総質量比 m_s / m_total を掛けて適用することでバネ下並進慣性を含む m_total * a = ΣF_tire を厳密実現する
	var applied_force: Vector3 = (out.get("force_world", Vector3.ZERO) as Vector3) * _get_sprung_to_total_mass_ratio()
	if _user_wheel_force_callback.is_valid():
		var extra: Variant = _user_wheel_force_callback.call(wheel, chassis_xform, lin_vel, ang_vel, sub_dt)
		if extra is Vector3:
			applied_force += extra as Vector3
	return applied_force


func _get_average_ground_normal() -> Vector3:
	var sum_n := Vector3.ZERO
	var count: int = 0
	for w in _wheels:
		if w.is_grounded:
			sum_n += w.contact_normal_world
			count += 1
	if count > 0 and sum_n.length_squared() > 0.0001:
		return sum_n.normalized()
	return Vector3.UP


func _update_odometer(current_pos: Vector3) -> void:
	if not _odometer_initialized:
		_odometer_prev_pos = current_pos
		_trip_pending_vec = Vector3.ZERO
		_odometer_pending_vec = Vector3.ZERO
		_odometer_initialized = true
		return

	var step_vec: Vector3 = current_pos - _odometer_prev_pos
	_odometer_prev_pos = current_pos

	# 車両全体が静止保持中（保持輪>=1 かつ 接平面速度<0.03m/s かつ |yaw_rate|<0.03rad/s）は積算 0 を厳守する
	if is_vehicle_holding_stationary():
		_trip_pending_vec = Vector3.ZERO
		_odometer_pending_vec = Vector3.ZERO
		return

	if step_vec.length() >= ODOMETER_MAX_SINGLE_STEP_M:
		_trip_pending_vec = Vector3.ZERO
		_odometer_pending_vec = Vector3.ZERO
		return

	# 接地面投影（浮上時は水平 XZ）によりその場バウンド上下動を除外し、
	# トリップ・オドメーター独立の 2 mm 単位ベクトル積算で微速走行を取りこぼさず計測する
	var tangent_step: Vector3 = step_vec.slide(_get_average_ground_normal())
	_trip_pending_vec += tangent_step
	var trip_len: float = _trip_pending_vec.length()
	if trip_len >= ODOMETER_COMMIT_THRESHOLD_M:
		_trip_distance_m += trip_len
		_trip_pending_vec = Vector3.ZERO

	_odometer_pending_vec += tangent_step
	var odo_len: float = _odometer_pending_vec.length()
	if odo_len >= ODOMETER_COMMIT_THRESHOLD_M:
		_odometer_m += odo_len
		_odometer_pending_vec = Vector3.ZERO


func _record_step_profile(elapsed_usec: int) -> void:
	if _profile_samples == 0:
		_profile_min_usec = elapsed_usec
		_profile_max_usec = elapsed_usec
	else:
		_profile_min_usec = mini(_profile_min_usec, elapsed_usec)
		_profile_max_usec = maxi(_profile_max_usec, elapsed_usec)
	_profile_last_usec = elapsed_usec
	_profile_total_usec += elapsed_usec
	_profile_samples += 1


func _get_driven_wheel_count() -> int:
	if chassis_specs == null:
		return 2
	match chassis_specs.drivetrain_layout:
		ChassisSuspensionSpecs.DrivetrainLayout.AWD:
			return 4
		_:
			return 2


## -----------------------------------------------------------------------------
## 公開制御 API（シフト・エンジン・3 独立制動/保持・操舵・駆動）
## -----------------------------------------------------------------------------

func is_driven_wheel_index(index: int) -> bool:
	if index < 0 or index >= 4:
		return false
	if chassis_specs == null:
		return index < 2
	match chassis_specs.drivetrain_layout:
		ChassisSuspensionSpecs.DrivetrainLayout.FWD:
			return index == 0 or index == 1
		ChassisSuspensionSpecs.DrivetrainLayout.RWD:
			return index == 2 or index == 3
		ChassisSuspensionSpecs.DrivetrainLayout.AWD:
			return true
		_:
			return index == 0 or index == 1


func set_shift_range(new_range: ShiftRange) -> void:
	_shift_range = new_range


func get_shift_range() -> ShiftRange:
	return _shift_range


func get_shift_range_name() -> String:
	match _shift_range:
		ShiftRange.P:
			return "P"
		ShiftRange.R:
			return "R"
		ShiftRange.N:
			return "N"
		ShiftRange.D:
			return "D"
		_:
			return "P"


func is_park_lock_engaged() -> bool:
	return _shift_range == ShiftRange.P


func set_engine_running(running: bool) -> void:
	_engine_running = running


func is_engine_running() -> bool:
	return _engine_running


func set_parking_brake_engaged(engaged: bool) -> void:
	_parking_brake_engaged = engaged


func is_parking_brake_engaged() -> bool:
	return _parking_brake_engaged


func toggle_parking_brake() -> bool:
	_parking_brake_engaged = not _parking_brake_engaged
	return _parking_brake_engaged


func set_drive_controls(throttle: float, foot_brake: float, steer_input: float) -> void:
	_throttle_input = clampf(throttle, 0.0, 1.0)
	_foot_brake_input = clampf(foot_brake, 0.0, 1.0)
	_steer_input = clampf(steer_input, -1.0, 1.0)


func set_throttle_input(throttle: float) -> void:
	_throttle_input = clampf(throttle, 0.0, 1.0)


func get_throttle_input() -> float:
	return _throttle_input


func set_foot_brake_input(foot_brake: float) -> void:
	_foot_brake_input = clampf(foot_brake, 0.0, 1.0)


func get_foot_brake_input() -> float:
	return _foot_brake_input


func set_steer_input(steer_input: float) -> void:
	_steer_input = clampf(steer_input, -1.0, 1.0)


func get_steer_input() -> float:
	return _steer_input


func set_steer_immediate(steer_input: float) -> void:
	_steer_input = clampf(steer_input, -1.0, 1.0)
	if chassis_specs != null and tire_specs != null:
		var horiz_speed: float = Vector2(linear_velocity.x, linear_velocity.z).length()
		_current_max_steer_rad = tire_specs.compute_speed_sensitive_max_steer_rad(horiz_speed, chassis_specs.get_wheelbase_m())
		_current_center_steer_rad = _steer_input * _current_max_steer_rad
		_apply_ackermann_to_front_wheels(_current_center_steer_rad)


func set_direct_axle_drive_torque_nm(axle_torque_nm: float) -> void:
	_direct_drive_torque_enabled = true
	_direct_axle_drive_torque_nm = axle_torque_nm


func clear_direct_axle_drive_torque() -> void:
	_direct_drive_torque_enabled = false
	_direct_axle_drive_torque_nm = 0.0


func set_cruise_target_speed_mps(target_speed_mps: float) -> void:
	_cruise_control_enabled = true
	_cruise_target_speed_mps = maxf(target_speed_mps, 0.0)


func clear_cruise_target_speed() -> void:
	_cruise_control_enabled = false
	_cruise_target_speed_mps = 0.0


func set_additional_wheel_force_callback(cb: Callable) -> void:
	_user_wheel_force_callback = cb
	if _internal_tire_callback.is_valid():
		external_wheel_force_callback = _internal_tire_callback


func clear_additional_wheel_force_callback() -> void:
	_user_wheel_force_callback = Callable()


func get_additional_wheel_force_callback() -> Callable:
	return _user_wheel_force_callback


func teleport_to(target_xform: Transform3D) -> void:
	super.teleport_to(target_xform)
	for model in _tire_models:
		model.reset()
	_current_center_steer_rad = 0.0
	_apply_ackermann_to_front_wheels(0.0)
	_odometer_prev_pos = target_xform * center_of_mass
	_trip_pending_vec = Vector3.ZERO
	_odometer_pending_vec = Vector3.ZERO
	_odometer_initialized = true


## -----------------------------------------------------------------------------
## 公開状態・灯火・走行距離・プロファイリング・テレメトリ API
## -----------------------------------------------------------------------------

## ブレーキランプ判定: フットブレーキ踏込中のみ ON。
## PB 単独および P レンジ単独（ならびに PB+P 併用）では絶対に点灯しない。
func is_brake_light_on() -> bool:
	return _foot_brake_input > BRAKE_LIGHT_MIN_INPUT


func get_static_holding_wheel_count() -> int:
	var count: int = 0
	for model in _tire_models:
		if model.is_static_holding:
			count += 1
	return count


func is_any_wheel_static_holding() -> bool:
	return get_static_holding_wheel_count() > 0


func is_vehicle_holding_stationary() -> bool:
	if get_static_holding_wheel_count() < 1:
		return false
	var tangent_speed: float = linear_velocity.slide(_get_average_ground_normal()).length()
	var yaw_rate: float = absf(get_yaw_rate_rad_s())
	return tangent_speed < HOLDING_STATIONARY_MAX_TANGENT_SPEED_MPS and yaw_rate < HOLDING_STATIONARY_MAX_YAW_RATE_RAD_S


func get_speed_mps() -> float:
	return linear_velocity.length()


func get_speed_kmh() -> float:
	return get_speed_mps() * 3.6


func get_forward_speed_mps() -> float:
	return linear_velocity.dot(global_transform.basis.z.normalized())


func get_lateral_speed_mps() -> float:
	# 車両右方向 (-X) を正とする横滑り速度（+X 左方向へ動くときは負）
	var right_vec: Vector3 = -global_transform.basis.x.normalized()
	return linear_velocity.dot(right_vec)


func get_yaw_rate_rad_s() -> float:
	return angular_velocity.dot(global_transform.basis.y.normalized())


func get_current_center_steer_rad() -> float:
	return _current_center_steer_rad


func get_current_max_steer_rad() -> float:
	return _current_max_steer_rad


func get_front_wheel_steer_angles_rad() -> Vector2:
	if _wheels.size() < 2:
		return Vector2.ZERO
	return Vector2(_wheels[0].steer_angle_rad, _wheels[1].steer_angle_rad)


func get_tire_model(index: int) -> TireForceModel:
	if index < 0 or index >= _tire_models.size():
		return null
	return _tire_models[index]


func get_tire_telemetry(index: int) -> Dictionary:
	if index < 0 or index >= _tire_models.size():
		return {}
	return _tire_models[index].telemetry.duplicate()


func get_all_tire_telemetry() -> Array[Dictionary]:
	var list: Array[Dictionary] = []
	for model in _tire_models:
		list.append(model.telemetry.duplicate())
	return list


func get_trip_distance_m() -> float:
	return _trip_distance_m


func get_odometer_m() -> float:
	return _odometer_m


func reset_trip_distance() -> void:
	_trip_distance_m = 0.0
	_trip_pending_vec = Vector3.ZERO


func reset_odometer() -> void:
	_odometer_m = 0.0
	_trip_distance_m = 0.0
	_trip_pending_vec = Vector3.ZERO
	_odometer_pending_vec = Vector3.ZERO
	_odometer_prev_pos = get_com_world_position()


func reset_step_profile() -> void:
	_profile_samples = 0
	_profile_last_usec = 0
	_profile_min_usec = 0
	_profile_max_usec = 0
	_profile_total_usec = 0


func get_last_step_compute_usec() -> int:
	return _profile_last_usec


func get_step_profile_summary() -> Dictionary:
	var avg_usec: float = float(_profile_total_usec) / float(_profile_samples) if _profile_samples > 0 else 0.0
	return {
		"samples": _profile_samples,
		"last_usec": _profile_last_usec,
		"avg_usec": avg_usec,
		"min_usec": _profile_min_usec,
		"max_usec": _profile_max_usec,
		"total_usec": _profile_total_usec,
	}


func get_telemetry() -> Dictionary:
	var base: Dictionary = super.get_telemetry()
	base["shift_range"] = get_shift_range_name()
	base["engine_running"] = _engine_running
	base["parking_brake_engaged"] = _parking_brake_engaged
	base["park_lock_engaged"] = is_park_lock_engaged()
	base["foot_brake_input"] = _foot_brake_input
	base["throttle_input"] = _throttle_input
	base["steer_input"] = _steer_input
	base["center_steer_deg"] = rad_to_deg(_current_center_steer_rad)
	base["max_steer_deg"] = rad_to_deg(_current_max_steer_rad)
	base["front_steer_deg"] = Vector2(
		rad_to_deg(_wheels[0].steer_angle_rad),
		rad_to_deg(_wheels[1].steer_angle_rad)
	) if _wheels.size() >= 2 else Vector2.ZERO
	base["brake_light_on"] = is_brake_light_on()
	base["holding_wheel_count"] = get_static_holding_wheel_count()
	base["is_holding_stationary"] = is_vehicle_holding_stationary()
	base["speed_mps"] = get_speed_mps()
	base["speed_kmh"] = get_speed_kmh()
	base["forward_speed_mps"] = get_forward_speed_mps()
	base["lateral_speed_mps"] = get_lateral_speed_mps()
	base["yaw_rate_rad_s"] = get_yaw_rate_rad_s()
	base["trip_distance_m"] = _trip_distance_m
	base["odometer_m"] = _odometer_m
	base["step_profile"] = get_step_profile_summary()
	base["tires"] = get_all_tire_telemetry()
	return base
