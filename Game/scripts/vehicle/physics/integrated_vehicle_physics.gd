class_name IntegratedVehiclePhysics
extends RefCounted
## Phase 8-E 本車両統合用・物理ステップ計算モジュール（SI 単位系・データ駆動）
##
## - Phase 8-B (`ChassisSuspensionSpecs` / `RaycastWheelSuspension` 4輪独立サス・バンプストップ・非対称ダンパー・ARB)
## - Phase 8-C (`TireDynamicsSpecs` / `TireForceModel` 摩擦楕円・荷重感度・緩和長・転がり抵抗・速度感応アッカーマン・独立 FB/PB/P 静止保持・微速距離積算)
## - Phase 8-D (`PowertrainDrivetrainSpecs` / `GasolineAtPowertrain` エンジン慣性・トルコン増幅/ロックアップ・4AT自動変速・空気抵抗)
## を単一の疎結合モジュールとして統合し、`VehicleController` のゲーム進行責務から物理計算を分離する。

const ODOMETER_COMMIT_THRESHOLD_M: float = 0.002
const ODOMETER_MAX_SINGLE_STEP_M: float = 5.0
const DISCONTINUOUS_JUMP_THRESHOLD_M: float = 1.0
const HOLDING_STATIONARY_MAX_TANGENT_SPEED_MPS: float = 0.03
const HOLDING_STATIONARY_MAX_YAW_RATE_RAD_S: float = 0.03

var chassis_specs: ChassisSuspensionSpecs
var tire_specs: TireDynamicsSpecs
var powertrain_specs: PowertrainDrivetrainSpecs
var powertrain_unit: PowertrainUnitBase

var suspension_substeps: int = 1
var aero_drag_enabled: bool = true
var arb_enabled: bool = true

var _wheels: Array[RaycastWheelSuspension] = []
var _tire_models: Array[TireForceModel] = []
var _body_collision: CollisionShape3D
var _last_gravity_mps2: float = 9.8

# 制御状態
var _shift_range: PowertrainUnitBase.ShiftRange = PowertrainUnitBase.ShiftRange.P
var _engine_running: bool = false
var _parking_brake_engaged: bool = false
var _refueling_park_lock_override: bool = false
var _throttle_input: float = 0.0
var _foot_brake_input: float = 0.0
var _steer_input: float = 0.0
var _drivetrain_layout_override: int = -1

# 操舵状態（内部 rad）
var _current_center_steer_rad: float = 0.0
var _current_max_steer_rad: float = 0.0

# 巡航テスト支援（ブレーキ非使用・実パワートレイン経由 P+I+FF スロットル制御）
var _cruise_control_enabled: bool = false
var _cruise_target_speed_mps: float = 0.0
var _cruise_integral_err: float = 0.0

# パワートレイン・空力出力キャッシュ
var _current_wheel_torques_nm := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var _last_pt_output: Dictionary = {}
var _last_aero_drag_force_n: float = 0.0
var _last_aero_drag_loss_w: float = 0.0
var _last_rolling_resistance_loss_w: float = 0.0
var _last_tire_ground_power_w: float = 0.0

# テレポート・不連続座標ジャンプ検知状態
var _pending_teleport_frames: int = 0
var _pending_teleport_xform: Transform3D = Transform3D.IDENTITY
var _has_prev_step_origin: bool = false
var _prev_step_origin: Vector3 = Vector3.ZERO

# 走行距離積算（接地面投影・静止保持中 0 厳守・トリップ/オド独立 2mm 端数管理）
var _trip_distance_m: float = 0.0
var _odometer_m: float = 0.0
var _odometer_prev_pos: Vector3 = Vector3.ZERO
var _trip_pending_vec: Vector3 = Vector3.ZERO
var _odometer_pending_vec: Vector3 = Vector3.ZERO
var _odometer_initialized: bool = false
var _pending_step_distance_m: float = 0.0

# ステップ負荷プロファイリング
var _profile_samples: int = 0
var _profile_last_usec: int = 0
var _profile_min_usec: int = 0
var _profile_max_usec: int = 0
var _profile_total_usec: int = 0

# Phase 9-E: 車両個体の損傷係数（VehicleDamageModifiers 由来。健全時はすべて 1.0 / 0.0）
var _damage_drive_scale: float = 1.0
var _damage_brake_scale: float = 1.0
var _damage_steer_rate_scale: float = 1.0
var _damage_max_steer_scale: float = 1.0
var _damage_steer_pull_rad: float = 0.0
var _damage_aero_scale: float = 1.0
var _damage_radius_ramp_active: bool = false


func configure(
	body: RigidBody3D,
	p_chassis_specs: ChassisSuspensionSpecs,
	p_tire_specs: TireDynamicsSpecs,
	p_powertrain_specs: PowertrainDrivetrainSpecs,
	p_unit: PowertrainUnitBase = null
) -> void:
	chassis_specs = p_chassis_specs if p_chassis_specs != null else ChassisSuspensionSpecs.new()
	tire_specs = p_tire_specs if p_tire_specs != null else TireDynamicsSpecs.new()
	powertrain_specs = p_powertrain_specs if p_powertrain_specs != null else PowertrainDrivetrainSpecs.new()
	powertrain_unit = p_unit if p_unit != null else GasolineAtPowertrain.new()

	_last_gravity_mps2 = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	chassis_specs.validate_specs(true)
	arb_enabled = chassis_specs.arb_enabled

	# バネ上質量・重心・主慣性モーメントを SI 諸元から直接設定（人工減衰 0）
	body.mass = chassis_specs.get_sprung_mass_kg()
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	body.center_of_mass = chassis_specs.sprung_com_local_m
	body.inertia = chassis_specs.get_effective_inertia_kg_m2()
	body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.linear_damp = 0.0
	body.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.angular_damp = 0.0
	body.can_sleep = false

	_ensure_body_collision(body)
	_ensure_wheels(body)
	_configure_tire_models()
	_configure_powertrain_unit()

	_current_max_steer_rad = tire_specs.compute_speed_sensitive_max_steer_rad(0.0, chassis_specs.get_wheelbase_m())
	_odometer_prev_pos = body.global_transform * body.center_of_mass
	_trip_pending_vec = Vector3.ZERO
	_odometer_pending_vec = Vector3.ZERO
	_pending_step_distance_m = 0.0
	_odometer_initialized = true
	_prev_step_origin = body.global_position
	_has_prev_step_origin = true


func _ensure_body_collision(body: RigidBody3D) -> void:
	_body_collision = body.get_node_or_null("BodyCollision") as CollisionShape3D
	if _body_collision == null:
		_body_collision = CollisionShape3D.new()
		_body_collision.name = "BodyCollision"
		body.add_child(_body_collision)
	var box := BoxShape3D.new()
	var col_h: float = maxf(chassis_specs.body_height_m * 0.72, 0.5)
	box.size = Vector3(chassis_specs.body_width_m, col_h, chassis_specs.body_length_m)
	_body_collision.shape = box
	var bottom_margin: float = maxf(chassis_specs.collider_bottom_margin_m, 0.0)
	_body_collision.position = Vector3(0.0, chassis_specs.ground_clearance_m + bottom_margin + col_h * 0.5, 0.0)


func _ensure_wheels(body: RigidBody3D) -> void:
	var wheel_defs: Array[Dictionary] = [
		{"name": "WheelFL", "id": "FL", "front": true, "left": true},
		{"name": "WheelFR", "id": "FR", "front": true, "left": false},
		{"name": "WheelRL", "id": "RL", "front": false, "left": true},
		{"name": "WheelRR", "id": "RR", "front": false, "left": false},
	]
	_wheels.clear()
	var exclude_rids: Array[RID] = [body.get_rid()]
	for wd in wheel_defs:
		var node_name: String = str(wd["name"])
		var existing: Node = body.get_node_or_null(node_name)
		var w := existing as RaycastWheelSuspension
		if w == null:
			if existing != null:
				body.remove_child(existing)
				existing.queue_free()
			w = RaycastWheelSuspension.new()
			w.name = node_name
			body.add_child(w)
		w.configure_from_specs(
			chassis_specs,
			str(wd["id"]),
			bool(wd["front"]),
			bool(wd["left"]),
			exclude_rids
		)
		_wheels.append(w)


func _configure_tire_models() -> void:
	_tire_models.clear()
	if chassis_specs == null or tire_specs == null or _wheels.size() < 4:
		return
	var m_tot_front: float = chassis_specs.get_front_corner_sprung_mass_kg() + maxf(chassis_specs.unsprung_mass_front_wheel_kg, 0.0)
	var m_tot_rear: float = chassis_specs.get_rear_corner_sprung_mass_kg() + maxf(chassis_specs.unsprung_mass_rear_wheel_kg, 0.0)
	for i in range(4):
		var w: RaycastWheelSuspension = _wheels[i]
		var model := TireForceModel.new()
		var corner_mass: float = m_tot_front if w.is_front else m_tot_rear
		model.configure(tire_specs, w.is_front, w.wheel_radius_m, corner_mass)
		_tire_models.append(model)


func _configure_powertrain_unit() -> void:
	if powertrain_unit == null or powertrain_specs == null:
		return
	var wheel_r: float = chassis_specs.wheel_radius_m if chassis_specs != null else 0.293
	powertrain_unit.configure(powertrain_specs, wheel_r)
	_sync_powertrain_state_immediate()


func _sync_powertrain_state_immediate() -> void:
	if powertrain_unit == null:
		return
	powertrain_unit.sync_initial_state(int(_shift_range), _engine_running, get_effective_drivetrain_type())
	_last_pt_output = powertrain_unit.get_telemetry()
	var wt: Variant = _last_pt_output.get("wheel_torques_nm", PackedFloat32Array([0.0, 0.0, 0.0, 0.0]))
	if wt is PackedFloat32Array and (wt as PackedFloat32Array).size() == 4:
		_current_wheel_torques_nm = wt as PackedFloat32Array
	else:
		_current_wheel_torques_nm = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])


func _get_sprung_to_total_mass_ratio() -> float:
	if chassis_specs == null:
		return 1.0
	var m_total: float = maxf(chassis_specs.total_curb_mass_kg, 1.0)
	var m_sprung: float = maxf(chassis_specs.get_sprung_mass_kg(), 1.0)
	return clampf(m_sprung / m_total, 0.1, 1.0)


func get_effective_drivetrain_type() -> int:
	if _drivetrain_layout_override >= 0:
		return clampi(_drivetrain_layout_override, 0, 2)
	if powertrain_specs != null and powertrain_specs.drivetrain_type != PowertrainDrivetrainSpecs.DrivetrainType.FWD:
		return int(powertrain_specs.drivetrain_type)
	if chassis_specs != null and chassis_specs.drivetrain_layout != ChassisSuspensionSpecs.DrivetrainLayout.FWD:
		return int(chassis_specs.drivetrain_layout)
	if powertrain_specs != null:
		return int(powertrain_specs.drivetrain_type)
	return int(PowertrainDrivetrainSpecs.DrivetrainType.FWD)


func is_driven_wheel_index(index: int) -> bool:
	if index < 0 or index >= 4:
		return false
	match get_effective_drivetrain_type():
		PowertrainDrivetrainSpecs.DrivetrainType.FWD:
			return index == 0 or index == 1
		PowertrainDrivetrainSpecs.DrivetrainType.RWD:
			return index == 2 or index == 3
		PowertrainDrivetrainSpecs.DrivetrainType.AWD:
			return true
		_:
			return index == 0 or index == 1


func is_park_lock_engaged() -> bool:
	return _shift_range == PowertrainUnitBase.ShiftRange.P or _refueling_park_lock_override


## -----------------------------------------------------------------------------
## 物理ステップ実行 (`VehicleController._integrate_forces` から呼出)
## -----------------------------------------------------------------------------

func integrate_forces(body: RigidBody3D, state: PhysicsDirectBodyState3D) -> void:
	if _pending_teleport_frames > 0:
		state.transform = _pending_teleport_xform
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		_pending_teleport_frames -= 1
		_prev_step_origin = state.transform.origin
		_has_prev_step_origin = true
		_odometer_prev_pos = state.transform * body.center_of_mass
		_trip_pending_vec = Vector3.ZERO
		_odometer_pending_vec = Vector3.ZERO
		_odometer_initialized = true
		_current_wheel_torques_nm = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
		_last_aero_drag_force_n = 0.0
		_last_aero_drag_loss_w = 0.0
		_last_rolling_resistance_loss_w = 0.0
		_last_tire_ground_power_w = 0.0
		# テレポート直後のフレームでも接地判定を更新して 4輪接地状態を即時反映する
		var tp_space: PhysicsDirectSpaceState3D = state.get_space_state()
		if tp_space != null:
			var tp_com: Vector3 = state.transform * body.center_of_mass
			for w in _wheels:
				w.sample_contact(tp_space, state.transform, tp_com, Vector3.ZERO, Vector3.ZERO)
		return

	if chassis_specs == null or tire_specs == null or powertrain_specs == null or powertrain_unit == null:
		return
	if _wheels.size() < 4 or _tire_models.size() < 4:
		return

	var space_state: PhysicsDirectSpaceState3D = state.get_space_state()
	if space_state == null:
		return

	var dt: float = state.step
	if dt <= 0.0:
		return

	# 外部から直接 global_transform が代入された場合（> 1.0 m 不連続ジャンプ）の安全リセット
	if _has_prev_step_origin and state.transform.origin.distance_to(_prev_step_origin) > DISCONTINUOUS_JUMP_THRESHOLD_M:
		_handle_discontinuous_jump(body, state)

	var t0_usec: int = Time.get_ticks_usec()

	var grav_mag: float = state.total_gravity.length()
	if grav_mag > 0.01:
		_last_gravity_mps2 = grav_mag

	# パンク時の有効半径低下は 0.5 秒程度かけて漸進させる（瞬間的な巨大力を防ぐ）
	if _damage_radius_ramp_active:
		var still_ramping: bool = false
		for w in _wheels:
			if w.step_damage_radius_ramp(dt):
				still_ramping = true
		_damage_radius_ramp_active = still_ramping

	# 1. 速度感応アッカーマンステアリング更新
	_update_steering(state.linear_velocity, dt)

	# 2. サブステップ統合（4輪サス・ARB・パワートレイン双方向結合・タイヤ摩擦楕円/保持）
	var n_sub: int = clampi(suspension_substeps, 1, 8)
	if n_sub == 1:
		_step_single(body, state, space_state, dt)
	else:
		_step_substepped(body, state, space_state, dt, n_sub)

	# パワートレイン実シフト状態との同期
	if powertrain_unit is GasolineAtPowertrain:
		_shift_range = (_powertrain_as_gas().shift_range) as PowertrainUnitBase.ShiftRange

	# 3. 空気抵抗 F_aero = 1/2 ρ Cd A v^2（転がり抵抗は TireForceModel のみ、二重計上なし）
	_apply_aerodynamic_drag(state, dt)

	# 4. タイヤスピン角と車輪角速度を同期
	for i in range(4):
		_wheels[i].angular_velocity_rad_s = _tire_models[i].angular_velocity_rad_s
		if absf(_wheels[i].angular_velocity_rad_s) > 0.0001:
			_wheels[i].spin_angle_rad = fposmod(_wheels[i].spin_angle_rad + _wheels[i].angular_velocity_rad_s * dt, TAU)

	# 5. 接地面投影の微速距離積算
	_update_odometer(state.transform * body.center_of_mass, state.linear_velocity, state.angular_velocity, state.transform.basis)

	_prev_step_origin = state.transform.origin
	_has_prev_step_origin = true

	var elapsed_usec: int = maxi(Time.get_ticks_usec() - t0_usec, 0)
	_record_step_profile(elapsed_usec)


func _powertrain_as_gas() -> GasolineAtPowertrain:
	return powertrain_unit as GasolineAtPowertrain


func _handle_discontinuous_jump(body: RigidBody3D, state: PhysicsDirectBodyState3D) -> void:
	for w in _wheels:
		w.reset_state()
	for tm in _tire_models:
		tm.reset()
	_current_center_steer_rad = 0.0
	_apply_ackermann_to_front_wheels(0.0)
	_cruise_integral_err = 0.0
	_odometer_prev_pos = state.transform * body.center_of_mass
	_trip_pending_vec = Vector3.ZERO
	_odometer_pending_vec = Vector3.ZERO
	_odometer_initialized = true
	if powertrain_unit is GasolineAtPowertrain:
		var gas := powertrain_unit as GasolineAtPowertrain
		gas.is_shifting = false
		gas.shift_timer_s = 0.0
		gas._shift_interval_left = 0.0
		gas.lockup_ratio = 0.0
		gas._lock_requested = false
		if state.linear_velocity.length() < 0.5:
			gas.current_gear = 1
			gas.target_gear = 1
			gas.engine_rpm = powertrain_specs.idle_rpm if _engine_running else 0.0
		_last_pt_output = gas.get_telemetry()


func _step_single(
	body: RigidBody3D,
	state: PhysicsDirectBodyState3D,
	space_state: PhysicsDirectSpaceState3D,
	dt: float
) -> void:
	var xform: Transform3D = state.transform
	var com_world: Vector3 = xform * body.center_of_mass
	var lin_vel: Vector3 = state.linear_velocity
	var ang_vel: Vector3 = state.angular_velocity

	for w in _wheels:
		w.sample_contact(space_state, xform, com_world, lin_vel, ang_vel)

	var arb_forces: PackedFloat32Array = _compute_axle_arb_forces()
	for i in range(4):
		var w: RaycastWheelSuspension = _wheels[i]
		w.evaluate_forces(arb_forces[i], dt, _last_gravity_mps2)
		if w.is_grounded and w.suspension_force_n > 0.0:
			var force_vec: Vector3 = w.contact_normal_world * w.suspension_force_n
			state.apply_force(force_vec, w.contact_point_world - xform.origin)

	_step_powertrain_substep(dt, xform.basis, lin_vel)

	var mass_ratio: float = _get_sprung_to_total_mass_ratio()
	var step_rr_loss_j: float = 0.0
	var step_ground_work_j: float = 0.0
	var park_lock_on: bool = is_park_lock_engaged()

	for i in range(4):
		var w: RaycastWheelSuspension = _wheels[i]
		var model: TireForceModel = _tire_models[i]
		var driven: bool = is_driven_wheel_index(i)
		var drive_t: float = _current_wheel_torques_nm[i] if (driven and i < _current_wheel_torques_nm.size()) else 0.0
		var contact_vel: Vector3 = Vector3.ZERO
		if w.is_grounded:
			contact_vel = lin_vel + ang_vel.cross(w.contact_point_world - com_world)
		var out: Dictionary = model.evaluate_step({
			"dt": dt,
			"grounded": w.is_grounded,
			"normal_load_n": w.tire_normal_load_n if w.is_grounded else 0.0,
			"contact_velocity_world": contact_vel,
			"contact_point_world": w.contact_point_world,
			"wheel_forward_world": w.get_wheel_forward_world(xform.basis),
			"wheel_right_world": w.get_wheel_right_world(xform.basis),
			"contact_normal_world": w.contact_normal_world if w.is_grounded else xform.basis.y.normalized(),
			"drive_torque_nm": drive_t,
			"service_brake_input": _foot_brake_input * _damage_brake_scale,
			"parking_brake_engaged": _parking_brake_engaged,
			"park_lock_engaged": park_lock_on,
			"is_driven_wheel": driven,
			"external_holding_active": false,
		})
		if w.is_grounded:
			var f_world: Vector3 = out.get("force_world", Vector3.ZERO) as Vector3
			if f_world.length_squared() > 0.0:
				state.apply_force(f_world * mass_ratio, w.contact_point_world - xform.origin)
			var fwd_proj: Vector3 = w.get_wheel_forward_world(xform.basis).slide(w.contact_normal_world).normalized()
			var vx: float = contact_vel.dot(fwd_proj)
			var rr_n: float = float(out.get("rolling_resistance_n", 0.0))
			step_rr_loss_j += maxf(-rr_n * vx, 0.0) * dt
			step_ground_work_j += f_world.dot(contact_vel) * dt

	_last_rolling_resistance_loss_w = step_rr_loss_j / dt
	_last_tire_ground_power_w = step_ground_work_j / dt


func _step_substepped(
	body: RigidBody3D,
	state: PhysicsDirectBodyState3D,
	space_state: PhysicsDirectSpaceState3D,
	dt: float,
	n_sub: int
) -> void:
	var sub_dt: float = dt / float(n_sub)
	var grav_vec: Vector3 = state.total_gravity
	var inv_mass: float = state.inverse_mass
	var inv_inertia_local: Vector3 = state.inverse_inertia
	var inv_n: float = 1.0 / float(n_sub)
	var mass_ratio: float = _get_sprung_to_total_mass_ratio()
	var park_lock_on: bool = is_park_lock_engaged()

	var sim_xform: Transform3D = state.transform
	var sim_v: Vector3 = state.linear_velocity
	var sim_w: Vector3 = state.angular_velocity
	var avg_force := Vector3.ZERO
	var avg_torque := Vector3.ZERO
	var step_rr_loss_j: float = 0.0
	var step_ground_work_j: float = 0.0

	for s in range(n_sub):
		var com_world: Vector3 = sim_xform * body.center_of_mass
		for w in _wheels:
			w.sample_contact(space_state, sim_xform, com_world, sim_v, sim_w)

		var arb_forces: PackedFloat32Array = _compute_axle_arb_forces()
		var net_force := Vector3.ZERO
		var net_torque := Vector3.ZERO

		for i in range(4):
			var w: RaycastWheelSuspension = _wheels[i]
			w.evaluate_forces(arb_forces[i], sub_dt, _last_gravity_mps2)
			if w.is_grounded and w.suspension_force_n > 0.0:
				var f_susp: Vector3 = w.contact_normal_world * w.suspension_force_n
				var r_com: Vector3 = w.contact_point_world - com_world
				net_force += f_susp
				net_torque += r_com.cross(f_susp)

		_step_powertrain_substep(sub_dt, sim_xform.basis, sim_v)

		for i in range(4):
			var w: RaycastWheelSuspension = _wheels[i]
			var model: TireForceModel = _tire_models[i]
			var driven: bool = is_driven_wheel_index(i)
			var drive_t: float = _current_wheel_torques_nm[i] if (driven and i < _current_wheel_torques_nm.size()) else 0.0
			var contact_vel: Vector3 = Vector3.ZERO
			if w.is_grounded:
				contact_vel = sim_v + sim_w.cross(w.contact_point_world - com_world)
			var out: Dictionary = model.evaluate_step({
				"dt": sub_dt,
				"grounded": w.is_grounded,
				"normal_load_n": w.tire_normal_load_n if w.is_grounded else 0.0,
				"contact_velocity_world": contact_vel,
				"contact_point_world": w.contact_point_world,
				"wheel_forward_world": w.get_wheel_forward_world(sim_xform.basis),
				"wheel_right_world": w.get_wheel_right_world(sim_xform.basis),
				"contact_normal_world": w.contact_normal_world if w.is_grounded else sim_xform.basis.y.normalized(),
				"drive_torque_nm": drive_t,
				"service_brake_input": _foot_brake_input * _damage_brake_scale,
				"parking_brake_engaged": _parking_brake_engaged,
				"park_lock_engaged": park_lock_on,
				"is_driven_wheel": driven,
				"external_holding_active": false,
			})
			if w.is_grounded:
				var f_world: Vector3 = out.get("force_world", Vector3.ZERO) as Vector3
				if f_world.length_squared() > 0.0:
					var ef: Vector3 = f_world * mass_ratio
					var r_com_e: Vector3 = w.contact_point_world - com_world
					net_force += ef
					net_torque += r_com_e.cross(ef)
				var fwd_proj: Vector3 = w.get_wheel_forward_world(sim_xform.basis).slide(w.contact_normal_world).normalized()
				var vx: float = contact_vel.dot(fwd_proj)
				var rr_n: float = float(out.get("rolling_resistance_n", 0.0))
				step_rr_loss_j += maxf(-rr_n * vx, 0.0) * sub_dt
				step_ground_work_j += f_world.dot(contact_vel) * sub_dt

		avg_force += net_force * inv_n
		avg_torque += net_torque * inv_n

		if s < n_sub - 1:
			sim_v += (grav_vec + net_force * inv_mass) * sub_dt
			var basis_inv: Basis = sim_xform.basis.transposed()
			var local_torque: Vector3 = basis_inv * net_torque
			var local_dw := Vector3(
				local_torque.x * inv_inertia_local.x * sub_dt,
				local_torque.y * inv_inertia_local.y * sub_dt,
				local_torque.z * inv_inertia_local.z * sub_dt
			)
			sim_w += sim_xform.basis * local_dw
			var next_com: Vector3 = com_world + sim_v * sub_dt
			var next_basis: Basis = sim_xform.basis
			var w_mag: float = sim_w.length()
			if w_mag > 0.00001:
				next_basis = Basis(sim_w / w_mag, w_mag * sub_dt) * next_basis
				next_basis = next_basis.orthonormalized()
			sim_xform = Transform3D(next_basis, next_com - next_basis * body.center_of_mass)

	state.apply_central_force(avg_force)
	state.apply_torque(avg_torque)
	_last_rolling_resistance_loss_w = step_rr_loss_j / dt
	_last_tire_ground_power_w = step_ground_work_j / dt


func _compute_axle_arb_forces() -> PackedFloat32Array:
	var arb := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	if not arb_enabled or chassis_specs == null or _wheels.size() < 4:
		return arb
	var fl: RaycastWheelSuspension = _wheels[0]
	var fr: RaycastWheelSuspension = _wheels[1]
	if fl.is_grounded or fr.is_grounded:
		var f_arb_f: float = chassis_specs.arb_stiffness_front_n_per_m * (fl.raw_droop_travel_m - fr.raw_droop_travel_m)
		arb[0] = f_arb_f
		arb[1] = -f_arb_f
	var rl: RaycastWheelSuspension = _wheels[2]
	var rr: RaycastWheelSuspension = _wheels[3]
	if rl.is_grounded or rr.is_grounded:
		var f_arb_r: float = chassis_specs.arb_stiffness_rear_n_per_m * (rl.raw_droop_travel_m - rr.raw_droop_travel_m)
		arb[2] = f_arb_r
		arb[3] = -f_arb_r
	return arb


func _update_steering(lin_vel: Vector3, dt: float) -> void:
	var wheelbase_m: float = chassis_specs.get_wheelbase_m()
	var horiz_speed: float = Vector2(lin_vel.x, lin_vel.z).length()
	_current_max_steer_rad = tire_specs.compute_speed_sensitive_max_steer_rad(horiz_speed, wheelbase_m)
	_current_max_steer_rad *= _damage_max_steer_scale
	var target_center_rad: float = clampf(_steer_input, -1.0, 1.0) * _current_max_steer_rad + _damage_steer_pull_rad
	var returning: bool = (
		absf(target_center_rad) < absf(_current_center_steer_rad)
		or (target_center_rad * _current_center_steer_rad < 0.0)
	)
	var rate: float = tire_specs.steer_return_rate_rad_s if returning else tire_specs.steer_rate_rad_s
	_current_center_steer_rad = move_toward(_current_center_steer_rad, target_center_rad, maxf(rate * _damage_steer_rate_scale, 0.1) * dt)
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


func _compute_driven_wheel_avg_omega_rad_s() -> float:
	if _tire_models.size() < 4:
		return 0.0
	var layout: int = get_effective_drivetrain_type()
	match layout:
		PowertrainDrivetrainSpecs.DrivetrainType.FWD:
			return 0.5 * (_tire_models[0].angular_velocity_rad_s + _tire_models[1].angular_velocity_rad_s)
		PowertrainDrivetrainSpecs.DrivetrainType.RWD:
			return 0.5 * (_tire_models[2].angular_velocity_rad_s + _tire_models[3].angular_velocity_rad_s)
		PowertrainDrivetrainSpecs.DrivetrainType.AWD:
			var wf: float = clampf(powertrain_specs.awd_front_torque_ratio, 0.0, 1.0) if powertrain_specs != null else 0.5
			var omega_f: float = 0.5 * (_tire_models[0].angular_velocity_rad_s + _tire_models[1].angular_velocity_rad_s)
			var omega_r: float = 0.5 * (_tire_models[2].angular_velocity_rad_s + _tire_models[3].angular_velocity_rad_s)
			return wf * omega_f + (1.0 - wf) * omega_r
		_:
			return 0.5 * (_tire_models[0].angular_velocity_rad_s + _tire_models[1].angular_velocity_rad_s)


func _compute_effective_throttle(chassis_basis: Basis, lin_vel: Vector3, sub_dt: float) -> float:
	if not _cruise_control_enabled:
		return _throttle_input
	if not _engine_running or (_shift_range != PowertrainUnitBase.ShiftRange.D and _shift_range != PowertrainUnitBase.ShiftRange.R):
		return 0.0
	var dir_sign: float = 1.0 if _shift_range == PowertrainUnitBase.ShiftRange.D else -1.0
	var dir_speed: float = lin_vel.dot(chassis_basis.z.normalized()) * dir_sign
	var target_spd: float = maxf(_cruise_target_speed_mps, 0.0)
	var err: float = target_spd - dir_speed

	var ff_throttle: float = 0.0
	if powertrain_specs != null and tire_specs != null and chassis_specs != null and target_spd > 0.5:
		var f_aero: float = powertrain_specs.compute_aero_drag_force_n(target_spd)
		var f_rr: float = tire_specs.rolling_resistance_coeff * chassis_specs.total_curb_mass_kg * _last_gravity_mps2
		var wheel_r: float = maxf(chassis_specs.wheel_radius_m, 0.05)
		var cruise_gear: int = 4
		for cand in range(1, 4):
			if target_spd <= powertrain_specs.upshift_low_mps[cand - 1]:
				cruise_gear = cand
				break
		var tot_ratio: float = maxf(absf(powertrain_specs.compute_total_gear_ratio(cruise_gear, _shift_range == PowertrainUnitBase.ShiftRange.R)), 1.0)
		var eff: float = clampf(powertrain_specs.drivetrain_efficiency, 0.5, 1.0)
		var req_eng_nm: float = ((f_aero + f_rr) * wheel_r) / (tot_ratio * eff)
		var rpm_est: float = maxf((target_spd / wheel_r) * tot_ratio * 60.0 / TAU, powertrain_specs.idle_rpm)
		var wot_nm: float = maxf(powertrain_specs.sample_wot_torque_nm(rpm_est), 10.0)
		var fric_nm: float = powertrain_specs.sample_engine_brake_torque_nm(rpm_est)
		ff_throttle = clampf((req_eng_nm + fric_nm) / (wot_nm + fric_nm), 0.0, 0.85)

	if absf(err) < 2.5:
		_cruise_integral_err = clampf(_cruise_integral_err + err * sub_dt, -1.2, 1.5)
	else:
		_cruise_integral_err = move_toward(_cruise_integral_err, 0.0, sub_dt * 0.5)
	return clampf(ff_throttle + 0.11 * err + 0.08 * _cruise_integral_err, 0.0, 0.90)


func _step_powertrain_substep(sub_dt: float, chassis_basis: Basis, lin_vel: Vector3) -> void:
	var layout: int = get_effective_drivetrain_type()
	var fwd_speed: float = lin_vel.dot(chassis_basis.z.normalized())
	var horiz_speed: float = Vector2(lin_vel.x, lin_vel.z).length()
	var eff_throttle: float = 0.0 if _refueling_park_lock_override else _compute_effective_throttle(chassis_basis, lin_vel, sub_dt)
	var wheel_omega: float = _compute_driven_wheel_avg_omega_rad_s()
	var effective_range: int = int(PowertrainUnitBase.ShiftRange.P) if _refueling_park_lock_override else int(_shift_range)

	_last_pt_output = powertrain_unit.step_powertrain({
		"dt": sub_dt,
		"engine_running": _engine_running,
		"shift_range": effective_range,
		"throttle": eff_throttle,
		"brake": _foot_brake_input,
		"driven_wheel_avg_omega_rad_s": wheel_omega,
		"forward_speed_mps": fwd_speed,
		"horizontal_speed_mps": horiz_speed,
		"drivetrain_layout_override": layout,
	})

	var wt: Variant = _last_pt_output.get("wheel_torques_nm", PackedFloat32Array([0.0, 0.0, 0.0, 0.0]))
	if wt is PackedFloat32Array and (wt as PackedFloat32Array).size() == 4 and not _refueling_park_lock_override:
		_current_wheel_torques_nm = wt as PackedFloat32Array
		if _damage_drive_scale != 1.0:
			# エンジン出力低下・駆動系効率低下（動力伝達不能時は 0）。テレメトリ配列を汚さないよう複製して掛ける
			var scaled := PackedFloat32Array(_current_wheel_torques_nm)
			for i in range(scaled.size()):
				scaled[i] = scaled[i] * _damage_drive_scale
			_current_wheel_torques_nm = scaled
	else:
		_current_wheel_torques_nm = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])


func _apply_aerodynamic_drag(state: PhysicsDirectBodyState3D, dt: float) -> void:
	if not aero_drag_enabled or powertrain_specs == null or chassis_specs == null:
		_last_aero_drag_force_n = 0.0
		_last_aero_drag_loss_w = 0.0
		return
	var vel: Vector3 = state.linear_velocity
	var speed: float = vel.length()
	if speed <= 0.0005:
		_last_aero_drag_force_n = 0.0
		_last_aero_drag_loss_w = 0.0
		return
	var raw_drag_n: float = powertrain_specs.compute_aero_drag_force_n(speed)
	var max_passive_n: float = maxf(chassis_specs.total_curb_mass_kg, 1.0) * speed / maxf(dt, 0.0001)
	var drag_n: float = minf(raw_drag_n * _damage_aero_scale, max_passive_n)
	var drag_vec_world: Vector3 = (-vel / speed) * drag_n
	state.apply_central_force(drag_vec_world * _get_sprung_to_total_mass_ratio())
	_last_aero_drag_force_n = drag_n
	_last_aero_drag_loss_w = drag_n * speed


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


func _update_odometer(current_pos: Vector3, lin_vel: Vector3, ang_vel: Vector3, chassis_basis: Basis) -> void:
	if not _odometer_initialized:
		_odometer_prev_pos = current_pos
		_trip_pending_vec = Vector3.ZERO
		_odometer_pending_vec = Vector3.ZERO
		_odometer_initialized = true
		return

	var step_vec: Vector3 = current_pos - _odometer_prev_pos
	_odometer_prev_pos = current_pos

	if _is_holding_stationary_state(lin_vel, ang_vel, chassis_basis):
		_trip_pending_vec = Vector3.ZERO
		_odometer_pending_vec = Vector3.ZERO
		return

	if step_vec.length() >= ODOMETER_MAX_SINGLE_STEP_M:
		_trip_pending_vec = Vector3.ZERO
		_odometer_pending_vec = Vector3.ZERO
		return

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
		_pending_step_distance_m += odo_len
		_odometer_pending_vec = Vector3.ZERO


func _is_holding_stationary_state(lin_vel: Vector3, ang_vel: Vector3, chassis_basis: Basis) -> bool:
	if get_static_holding_wheel_count() < 1:
		return false
	var tangent_speed: float = lin_vel.slide(_get_average_ground_normal()).length()
	var yaw_rate: float = absf(ang_vel.dot(chassis_basis.y.normalized()))
	return tangent_speed < HOLDING_STATIONARY_MAX_TANGENT_SPEED_MPS and yaw_rate < HOLDING_STATIONARY_MAX_YAW_RATE_RAD_S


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


## -----------------------------------------------------------------------------
## `VehicleController` 連携用 公開制御・状態・テレポート API
## -----------------------------------------------------------------------------

## Phase 9-E: 損傷係数を 1 回だけ適用（重複適用防止のため毎回基準値から設定し直す）。
func set_damage_modifiers(mods: VehicleDamageModifiers) -> void:
	if mods == null:
		mods = VehicleDamageModifiers.new()
	_damage_drive_scale = clampf(mods.get_drive_torque_scale(), 0.0, 1.0)
	_damage_brake_scale = clampf(mods.brake_torque_scale, 0.25, 1.0)
	_damage_steer_rate_scale = clampf(mods.steer_rate_scale, 0.35, 1.0)
	_damage_max_steer_scale = clampf(mods.max_steer_scale, 0.55, 1.0)
	_damage_steer_pull_rad = clampf(mods.steer_pull_rad, -deg_to_rad(4.5), deg_to_rad(4.5)) if is_finite(mods.steer_pull_rad) else 0.0
	_damage_aero_scale = clampf(mods.aero_drag_scale, 1.0, 1.35)
	for i in range(mini(_wheels.size(), 4)):
		_wheels[i].apply_damage_scales(mods.spring_scale, mods.damper_scale, mods.tire_radius_offset_m[i])
		if i < _tire_models.size():
			_tire_models[i].mu_scale = clampf(mods.tire_mu_scale[i], 0.3, 1.0)
			_tire_models[i].rr_scale = clampf(mods.tire_rr_scale[i], 1.0, 4.5)
	_damage_radius_ramp_active = true


func get_damage_scales_debug() -> Dictionary:
	return {
		"drive": _damage_drive_scale, "brake": _damage_brake_scale, "steer_rate": _damage_steer_rate_scale,
		"max_steer": _damage_max_steer_scale, "steer_pull_rad": _damage_steer_pull_rad, "aero": _damage_aero_scale,
	}


func set_drive_controls(throttle: float, foot_brake: float, steer_input: float) -> void:
	_throttle_input = clampf(throttle, 0.0, 1.0)
	_foot_brake_input = clampf(foot_brake, 0.0, 1.0)
	_steer_input = clampf(steer_input, -1.0, 1.0)


func set_engine_running(running: bool) -> void:
	if _engine_running == running:
		return
	_engine_running = running
	_sync_powertrain_state_immediate()


func is_engine_running() -> bool:
	return _engine_running


func set_parking_brake_engaged(engaged: bool) -> void:
	_parking_brake_engaged = engaged
	if not engaged and not is_park_lock_engaged() and _foot_brake_input <= 0.01:
		# PB 単独保持を解除した瞬間に後輪の保持フラグを即時クリア
		for idx in [2, 3]:
			if idx < _tire_models.size():
				_tire_models[idx].is_static_holding = false


func is_parking_brake_engaged() -> bool:
	return _parking_brake_engaged


func set_refueling_park_lock_override(locked: bool) -> void:
	_refueling_park_lock_override = locked


func can_shift_to_park(horizontal_speed_mps: float) -> bool:
	if powertrain_unit != null:
		return powertrain_unit.can_shift_to_park(horizontal_speed_mps)
	if powertrain_specs != null:
		return powertrain_specs.can_shift_to_park(horizontal_speed_mps)
	return absf(horizontal_speed_mps) <= 0.35


func apply_shift_range(new_range: PowertrainUnitBase.ShiftRange, horizontal_speed_mps: float) -> bool:
	if new_range == PowertrainUnitBase.ShiftRange.P and _shift_range != PowertrainUnitBase.ShiftRange.P:
		if not can_shift_to_park(horizontal_speed_mps):
			return false
	_shift_range = new_range
	if powertrain_unit is GasolineAtPowertrain:
		var gas := powertrain_unit as GasolineAtPowertrain
		gas._select_range(int(new_range), horizontal_speed_mps, _compute_driven_wheel_avg_omega_rad_s())
		_last_pt_output = gas.get_telemetry()
	elif powertrain_unit != null:
		powertrain_unit.sync_initial_state(int(_shift_range), _engine_running, get_effective_drivetrain_type())
		_last_pt_output = powertrain_unit.get_telemetry()
	return true


func force_park_on_reset_or_load() -> void:
	clear_cruise_target_speed()
	_shift_range = PowertrainUnitBase.ShiftRange.P
	if powertrain_unit != null:
		powertrain_unit.reset()
		powertrain_unit.sync_initial_state(int(_shift_range), _engine_running, get_effective_drivetrain_type())
		_last_pt_output = powertrain_unit.get_telemetry()
	_current_wheel_torques_nm = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])


func force_drive_gear_for_test(gear_idx: int) -> void:
	if powertrain_unit is GasolineAtPowertrain and _shift_range == PowertrainUnitBase.ShiftRange.D:
		var gas := powertrain_unit as GasolineAtPowertrain
		var g: int = clampi(gear_idx, 1, 4)
		gas.current_gear = g
		gas.target_gear = g
		gas.is_shifting = false
		gas.shift_timer_s = 0.0
		_last_pt_output = gas.get_telemetry()


func reset_steering() -> void:
	_steer_input = 0.0
	_current_center_steer_rad = 0.0
	_apply_ackermann_to_front_wheels(0.0)


func set_cruise_target_speed_mps(target_speed_mps: float) -> void:
	_cruise_control_enabled = true
	_cruise_target_speed_mps = maxf(target_speed_mps, 0.0)
	_cruise_integral_err = 0.0


func clear_cruise_target_speed() -> void:
	_cruise_control_enabled = false
	_cruise_target_speed_mps = 0.0
	_cruise_integral_err = 0.0


func is_cruise_control_enabled() -> bool:
	return _cruise_control_enabled


func prime_running_speed_mps(body: RigidBody3D, forward_speed_mps: float) -> void:
	var fwd_vec: Vector3 = body.global_transform.basis.z.normalized()
	body.linear_velocity = fwd_vec * forward_speed_mps
	body.angular_velocity = Vector3.ZERO
	if body.is_inside_tree() and body.get_rid().is_valid():
		PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, body.linear_velocity)
		PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
	var wheel_r: float = chassis_specs.wheel_radius_m if chassis_specs != null else 0.293
	var omega: float = forward_speed_mps / maxf(wheel_r, 0.01)
	for i in range(_tire_models.size()):
		_tire_models[i].reset()
		_tire_models[i].angular_velocity_rad_s = omega
		if i < _wheels.size():
			_wheels[i].angular_velocity_rad_s = omega
	if powertrain_unit is GasolineAtPowertrain and powertrain_specs != null:
		var gas := powertrain_unit as GasolineAtPowertrain
		if _shift_range == PowertrainUnitBase.ShiftRange.D and forward_speed_mps > 0.0:
			var g_idx: int = 1
			for cand in range(1, 4):
				if forward_speed_mps > powertrain_specs.upshift_low_mps[cand - 1]:
					g_idx = cand + 1
			gas.current_gear = g_idx
			gas.target_gear = g_idx
			gas.is_shifting = false
			gas.shift_timer_s = 0.0
			var ratio: float = powertrain_specs.compute_total_gear_ratio(g_idx, false)
			if _engine_running:
				gas.engine_rpm = maxf(omega * ratio * 60.0 / TAU, powertrain_specs.idle_rpm)
			if g_idx >= powertrain_specs.tc_lockup_min_gear and forward_speed_mps >= powertrain_specs.tc_lockup_engage_speed_mps:
				gas.lockup_ratio = 1.0
				gas._lock_requested = true
			_last_pt_output = gas.get_telemetry()


func teleport_body(body: RigidBody3D, target_xform: Transform3D) -> void:
	var clean_xform := Transform3D(target_xform.basis.orthonormalized(), target_xform.origin)
	body.global_transform = clean_xform
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	if body.is_inside_tree():
		var rid: RID = body.get_rid()
		if rid.is_valid():
			PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM, clean_xform)
			PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
			PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
			PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_SLEEPING, false)
	body.sleeping = false
	for w in _wheels:
		w.reset_state()
	for tm in _tire_models:
		tm.reset()
	_current_center_steer_rad = 0.0
	_apply_ackermann_to_front_wheels(0.0)
	_cruise_integral_err = 0.0
	_odometer_prev_pos = clean_xform * body.center_of_mass
	_trip_pending_vec = Vector3.ZERO
	_odometer_pending_vec = Vector3.ZERO
	_pending_step_distance_m = 0.0
	_odometer_initialized = true
	_prev_step_origin = clean_xform.origin
	_has_prev_step_origin = true
	_pending_teleport_xform = clean_xform
	_pending_teleport_frames = 1
	# World3D が利用可能なら即座に 4 輪の初期接地判定もサンプルしておく
	if body.is_inside_tree() and body.get_world_3d() != null:
		var sp: PhysicsDirectSpaceState3D = body.get_world_3d().direct_space_state
		if sp != null:
			var com_w: Vector3 = clean_xform * body.center_of_mass
			for w in _wheels:
				w.sample_contact(sp, clean_xform, com_w, Vector3.ZERO, Vector3.ZERO)


func is_teleport_pending() -> bool:
	return _pending_teleport_frames > 0


func get_shift_range() -> PowertrainUnitBase.ShiftRange:
	return _shift_range


func get_wheels() -> Array[RaycastWheelSuspension]:
	return _wheels


func get_wheel(index: int) -> RaycastWheelSuspension:
	if index < 0 or index >= _wheels.size():
		return null
	return _wheels[index]


func get_grounded_wheel_count() -> int:
	var count: int = 0
	for w in _wheels:
		if w.is_grounded:
			count += 1
	return count


func get_static_holding_wheel_count() -> int:
	var count: int = 0
	for tm in _tire_models:
		if tm.is_static_holding:
			count += 1
	return count


func is_rear_wheel_static_holding() -> bool:
	if _tire_models.size() < 4:
		return false
	return _tire_models[2].is_static_holding or _tire_models[3].is_static_holding


func is_vehicle_holding_stationary(body: RigidBody3D) -> bool:
	return _is_holding_stationary_state(body.linear_velocity, body.angular_velocity, body.global_transform.basis)


func get_current_center_steer_rad() -> float:
	return _current_center_steer_rad


func get_front_wheel_steer_angles_rad() -> Vector2:
	if _wheels.size() < 2:
		return Vector2.ZERO
	return Vector2(_wheels[0].steer_angle_rad, _wheels[1].steer_angle_rad)


func get_powertrain_telemetry() -> Dictionary:
	return _last_pt_output.duplicate(true)


func get_tire_telemetry(index: int) -> Dictionary:
	if index < 0 or index >= _tire_models.size():
		return {}
	return _tire_models[index].telemetry.duplicate()


func get_all_tire_telemetry() -> Array[Dictionary]:
	var list: Array[Dictionary] = []
	for tm in _tire_models:
		list.append(tm.telemetry.duplicate())
	return list


func get_odometer_m() -> float:
	return _odometer_m


func get_trip_distance_m() -> float:
	return _trip_distance_m


func set_odometer_and_trip_m(odo_m: float, trip_m: float) -> void:
	_odometer_m = maxf(odo_m, 0.0)
	_trip_distance_m = maxf(trip_m, 0.0)
	_trip_pending_vec = Vector3.ZERO
	_odometer_pending_vec = Vector3.ZERO
	_pending_step_distance_m = 0.0


func consume_step_distance_m() -> float:
	var d: float = _pending_step_distance_m
	_pending_step_distance_m = 0.0
	return d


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


func get_telemetry(body: RigidBody3D) -> Dictionary:
	var wheel_list: Array[Dictionary] = []
	for w in _wheels:
		wheel_list.append(w.get_contact_telemetry(body.global_transform.basis))
	return {
		"origin": body.global_position,
		"com_world": body.global_transform * body.center_of_mass,
		"grounded_wheels": get_grounded_wheel_count(),
		"holding_wheel_count": get_static_holding_wheel_count(),
		"is_holding_stationary": is_vehicle_holding_stationary(body),
		"center_steer_rad": _current_center_steer_rad,
		"front_steer_rad": get_front_wheel_steer_angles_rad(),
		"aero_drag_force_n": _last_aero_drag_force_n,
		"rolling_loss_w": _last_rolling_resistance_loss_w,
		"tire_ground_power_w": _last_tire_ground_power_w,
		"odometer_m": _odometer_m,
		"trip_distance_m": _trip_distance_m,
		"step_profile": get_step_profile_summary(),
		"powertrain": get_powertrain_telemetry(),
		"tires": get_all_tire_telemetry(),
		"wheels": wheel_list,
	}
