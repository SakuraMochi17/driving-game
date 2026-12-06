class_name PowertrainChassisPrototype
extends TireChassisPrototype
## Phase 8-D パワートレイン・駆動系・空力統合隔離試作コントローラ
##
## - Phase 8-B (`SuspensionChassisPrototype`) / Phase 8-C (`TireChassisPrototype`) を無変更継承。
## - 実駆動輪角速度 ω_wheel ↔ `PowertrainUnitBase`（既定 `GasolineAtPowertrain`）↔ 4 輪駆動トルク配分を双方向接続。
## - P レンジ機械拘束、横滑り中を含む水平速度基準 P シフト拒否、PB/FB/P 独立保持、微速オドメーターを維持。
## - 空気抵抗 F_aero = 1/2 ρ Cd A v^2 のみを車体へ適用し、転がり抵抗は `TireForceModel` 側のみで計上（二重計上禁止）。

@export var powertrain_specs: PowertrainDrivetrainSpecs
@export var aero_drag_enabled: bool = true

var _powertrain_unit: PowertrainUnitBase
var _drivetrain_layout_override: int = -1
var _current_wheel_torques_nm := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var _last_pt_output: Dictionary = {}
var _pt_substeps_done: int = 0
var _active_n_sub: int = 1
var _active_sub_dt: float = 1.0 / 60.0
var _last_park_shift_rejected: bool = false

# 空力・エネルギー収支テレメトリ（SI: W, J）
var _last_aero_drag_force_n: float = 0.0
var _last_aero_drag_loss_w: float = 0.0
var _last_rolling_resistance_loss_w: float = 0.0
var _last_tire_ground_power_w: float = 0.0
var _step_rolling_loss_j: float = 0.0
var _step_tire_ground_work_j: float = 0.0

var _energy_engine_input_j: float = 0.0
var _energy_engine_braking_loss_j: float = 0.0
var _energy_tc_slip_loss_j: float = 0.0
var _energy_drivetrain_loss_j: float = 0.0
var _energy_wheel_output_j: float = 0.0
var _energy_aero_drag_loss_j: float = 0.0
var _energy_rolling_loss_j: float = 0.0
var _energy_regen_recovered_j: float = 0.0
var _initial_crank_kinetic_j: float = 0.0
var _initial_vehicle_kinetic_j: float = 0.0

# 巡航テスト用スロットル P+I+FF 制御状態（ブレーキ非使用・実パワートレイン経由）
var _cruise_integral_err: float = 0.0


func _ready() -> void:
	if powertrain_specs == null:
		powertrain_specs = PowertrainDrivetrainSpecs.new()
	super._ready()
	if _powertrain_unit == null:
		_powertrain_unit = GasolineAtPowertrain.new()
	_configure_powertrain_unit()
	reset_energy_budget()


func apply_chassis_specs(new_specs: ChassisSuspensionSpecs) -> void:
	super.apply_chassis_specs(new_specs)
	if _powertrain_unit != null and powertrain_specs != null:
		_configure_powertrain_unit()


func apply_powertrain_specs(new_specs: PowertrainDrivetrainSpecs) -> void:
	powertrain_specs = new_specs if new_specs != null else PowertrainDrivetrainSpecs.new()
	if _powertrain_unit == null:
		_powertrain_unit = GasolineAtPowertrain.new()
	_configure_powertrain_unit()


func set_powertrain_unit(unit: PowertrainUnitBase) -> void:
	_powertrain_unit = unit if unit != null else GasolineAtPowertrain.new()
	_configure_powertrain_unit()


func get_powertrain_unit() -> PowertrainUnitBase:
	return _powertrain_unit


func _configure_powertrain_unit() -> void:
	if _powertrain_unit == null or powertrain_specs == null:
		return
	var wheel_r: float = chassis_specs.wheel_radius_m if chassis_specs != null else 0.293
	_powertrain_unit.configure(powertrain_specs, wheel_r)
	_sync_powertrain_state_immediate()


func _sync_powertrain_state_immediate() -> void:
	if _powertrain_unit == null:
		return
	_powertrain_unit.sync_initial_state(int(_shift_range), _engine_running, get_effective_drivetrain_type())
	_last_pt_output = _powertrain_unit.get_telemetry()
	var wt: Variant = _last_pt_output.get("wheel_torques_nm", PackedFloat32Array([0.0, 0.0, 0.0, 0.0]))
	if wt is PackedFloat32Array and (wt as PackedFloat32Array).size() == 4:
		_current_wheel_torques_nm = wt as PackedFloat32Array
	else:
		_current_wheel_torques_nm = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])


## -----------------------------------------------------------------------------
## 駆動方式（FWD / RWD / AWD）＆ P レンジ水平速度インターロック
## -----------------------------------------------------------------------------

func set_drivetrain_layout_override(layout: int) -> void:
	_drivetrain_layout_override = layout
	_sync_powertrain_state_immediate()


func clear_drivetrain_layout_override() -> void:
	_drivetrain_layout_override = -1
	_sync_powertrain_state_immediate()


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


func _get_driven_wheel_count() -> int:
	if get_effective_drivetrain_type() == PowertrainDrivetrainSpecs.DrivetrainType.AWD:
		return 4
	return 2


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


func get_horizontal_speed_mps() -> float:
	return Vector2(linear_velocity.x, linear_velocity.z).length()


func can_shift_to_park() -> bool:
	var horiz_spd: float = get_horizontal_speed_mps()
	if _powertrain_unit != null:
		return _powertrain_unit.can_shift_to_park(horiz_spd)
	if powertrain_specs != null:
		return powertrain_specs.can_shift_to_park(horiz_spd)
	return horiz_spd <= 0.35


func was_last_park_shift_rejected() -> bool:
	return _last_park_shift_rejected


func try_set_shift_range(new_range: ShiftRange) -> Dictionary:
	if new_range == ShiftRange.P and _shift_range != ShiftRange.P and not can_shift_to_park():
		_last_park_shift_rejected = true
		return {
			"ok": false,
			"shift_range": get_shift_range_name(),
			"rejected_reason": "horizontal_speed_exceeds_park_limit",
		}
	_last_park_shift_rejected = false
	_shift_range = new_range
	if _powertrain_unit is GasolineAtPowertrain:
		var gas := _powertrain_unit as GasolineAtPowertrain
		gas._select_range(int(new_range), get_horizontal_speed_mps(), _compute_driven_wheel_avg_omega_rad_s())
		_last_pt_output = gas.get_telemetry()
	elif _powertrain_unit != null:
		_powertrain_unit.sync_initial_state(int(_shift_range), _engine_running, get_effective_drivetrain_type())
		_last_pt_output = _powertrain_unit.get_telemetry()
	return {
		"ok": true,
		"shift_range": get_shift_range_name(),
		"rejected_reason": "",
	}


func set_shift_range(new_range: ShiftRange) -> void:
	try_set_shift_range(new_range)


## 走行中の P 拘束迂回を防止するため、force_shift_range も水平速度インターロックを通す。
## （停止後または teleport_to 直後の速度ゼロ状態では P を含む全レンジへ即時同期される）
func force_shift_range(new_range: ShiftRange) -> Dictionary:
	return try_set_shift_range(new_range)


func set_engine_running(running: bool) -> void:
	super.set_engine_running(running)
	_sync_powertrain_state_immediate()


func set_cruise_target_speed_mps(target_speed_mps: float) -> void:
	super.set_cruise_target_speed_mps(target_speed_mps)
	_cruise_integral_err = 0.0


func clear_cruise_target_speed() -> void:
	super.clear_cruise_target_speed()
	_cruise_integral_err = 0.0


func teleport_to(target_xform: Transform3D) -> void:
	super.teleport_to(target_xform)
	_cruise_integral_err = 0.0
	_last_park_shift_rejected = false
	if _powertrain_unit != null:
		_powertrain_unit.reset()
		_sync_powertrain_state_immediate()


## 巡航・制動・旋回テスト支援: 指定前進車速 [m/s] へ車体速度・4 輪角速度・適正 AT 段・エンジン回転数を即時同期する
func prime_running_speed_mps(forward_speed_mps: float) -> void:
	var fwd_vec: Vector3 = global_transform.basis.z.normalized()
	linear_velocity = fwd_vec * forward_speed_mps
	angular_velocity = Vector3.ZERO
	if is_inside_tree() and get_rid().is_valid():
		PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, linear_velocity)
		PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
	var wheel_r: float = chassis_specs.wheel_radius_m if chassis_specs != null else 0.293
	var omega: float = forward_speed_mps / maxf(wheel_r, 0.01)
	for i in range(_tire_models.size()):
		_tire_models[i].reset()
		_tire_models[i].angular_velocity_rad_s = omega
		if i < _wheels.size():
			_wheels[i].angular_velocity_rad_s = omega
	if _powertrain_unit is GasolineAtPowertrain and powertrain_specs != null:
		var gas := _powertrain_unit as GasolineAtPowertrain
		if _shift_range == ShiftRange.D and forward_speed_mps > 0.0:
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


## -----------------------------------------------------------------------------
## 物理ステップ統合（サブステップ同期: パワートレイン ↔ 接地/浮上 4 輪 ↔ 空力 ↔ 収支）
## -----------------------------------------------------------------------------

func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _pending_teleport_frames > 0:
		super._integrate_forces(state)
		_current_wheel_torques_nm = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
		_last_aero_drag_force_n = 0.0
		_last_aero_drag_loss_w = 0.0
		_last_rolling_resistance_loss_w = 0.0
		_last_tire_ground_power_w = 0.0
		return

	if chassis_specs == null or tire_specs == null or powertrain_specs == null or _powertrain_unit == null:
		super._integrate_forces(state)
		return

	var dt: float = state.step
	if dt <= 0.0:
		return

	_pt_substeps_done = 0
	_active_n_sub = clampi(suspension_substeps, 1, 8)
	_active_sub_dt = dt / float(_active_n_sub)
	_step_rolling_loss_j = 0.0
	_step_tire_ground_work_j = 0.0

	# サスペンション＆接地輪タイヤ力＋（_compute_current_axle_drive_torque_nm フック経由で）
	# 全サブステップの浮上輪も輪別トルク _current_wheel_torques_nm[i] で時系列順に完遂する
	super._integrate_forces(state)

	# 直接トルク指定でない通常時はパワートレイン側の実シフト状態と同期する（直接トルク時は受理済レンジを維持）
	if not _direct_drive_torque_enabled and _powertrain_unit is GasolineAtPowertrain:
		_shift_range = int((_powertrain_unit as GasolineAtPowertrain).shift_range) as ShiftRange

	# 空気抵抗 F_aero = 1/2 ρ Cd A v^2（転がり抵抗は TireForceModel のみ、二重計上なし）
	_apply_aerodynamic_drag(state, dt)

	# サブステップ積算済みの転がり損失・接地仕事率をフレーム平均仕事率 [W] へ換算
	_last_rolling_resistance_loss_w = _step_rolling_loss_j / dt
	_last_tire_ground_power_w = _step_tire_ground_work_j / dt


func _evaluate_airborne_wheels_for_substep(completed_substep_idx: int, sub_dt: float, chassis_basis: Basis) -> void:
	var park_lock_on: bool = is_park_lock_engaged()
	var normal_up: Vector3 = chassis_basis.y.normalized()
	for j in range(mini(_wheels.size(), _tire_models.size())):
		if _wheel_substep_eval_count[j] <= completed_substep_idx:
			var w: RaycastWheelSuspension = _wheels[j]
			var driven: bool = is_driven_wheel_index(j)
			var w_torque: float = _current_wheel_torques_nm[j] if (driven and j < _current_wheel_torques_nm.size()) else 0.0
			_tire_models[j].evaluate_step({
				"dt": sub_dt,
				"grounded": false,
				"normal_load_n": 0.0,
				"contact_velocity_world": Vector3.ZERO,
				"wheel_forward_world": w.get_wheel_forward_world(chassis_basis),
				"wheel_right_world": w.get_wheel_right_world(chassis_basis),
				"contact_normal_world": normal_up,
				"drive_torque_nm": w_torque,
				"service_brake_input": _foot_brake_input,
				"parking_brake_engaged": _parking_brake_engaged,
				"park_lock_engaged": park_lock_on,
				"is_driven_wheel": driven,
				"external_holding_active": false,
			})
			_wheel_substep_eval_count[j] = completed_substep_idx + 1


func _advance_powertrain_to_substep(target_substep_idx: int, sub_dt: float, chassis_basis: Basis, lin_vel: Vector3) -> void:
	while _pt_substeps_done <= target_substep_idx:
		if _pt_substeps_done > 0:
			# 前のサブステップで接地しなかった浮上輪を先に前サブステップの輪別トルクで完了させてから次へ進む
			_evaluate_airborne_wheels_for_substep(_pt_substeps_done - 1, sub_dt, chassis_basis)
		_step_powertrain_substep(sub_dt, chassis_basis, lin_vel)
		_pt_substeps_done += 1


func _finish_all_substeps_before_parent_airborne_loop(chassis_basis: Basis, lin_vel: Vector3) -> void:
	while _pt_substeps_done < _active_n_sub:
		if _pt_substeps_done > 0:
			_evaluate_airborne_wheels_for_substep(_pt_substeps_done - 1, _active_sub_dt, chassis_basis)
		_step_powertrain_substep(_active_sub_dt, chassis_basis, lin_vel)
		_pt_substeps_done += 1
	if _pt_substeps_done > 0:
		_evaluate_airborne_wheels_for_substep(_pt_substeps_done - 1, _active_sub_dt, chassis_basis)


func _compute_effective_throttle(chassis_basis: Basis, lin_vel: Vector3, sub_dt: float) -> float:
	if not _cruise_control_enabled:
		return _throttle_input
	if not _engine_running or (_shift_range != ShiftRange.D and _shift_range != ShiftRange.R):
		return 0.0
	var dir_sign: float = 1.0 if _shift_range == ShiftRange.D else -1.0
	var dir_speed: float = lin_vel.dot(chassis_basis.z.normalized()) * dir_sign
	var target_spd: float = maxf(_cruise_target_speed_mps, 0.0)
	var err: float = target_spd - dir_speed

	# 定常走行抵抗（D4 目標回転数基準の空力＋転がり）から必要開度をフィードフォワード推定し、
	# 0 km/h からの加速収束時も目標手前で滑らかに定常開度へ着地させて D4 ロックアップへ自然に遷移させる
	var ff_throttle: float = 0.0
	if powertrain_specs != null and tire_specs != null and chassis_specs != null and target_spd > 0.5:
		var f_aero: float = powertrain_specs.compute_aero_drag_force_n(target_spd)
		var f_rr: float = tire_specs.rolling_resistance_coeff * get_total_mass_kg() * _last_gravity_mps2
		var wheel_r: float = maxf(chassis_specs.wheel_radius_m, 0.05)
		var cruise_gear: int = 4
		for cand in range(1, 4):
			if target_spd <= powertrain_specs.upshift_low_mps[cand - 1]:
				cruise_gear = cand
				break
		var tot_ratio: float = maxf(absf(powertrain_specs.compute_total_gear_ratio(cruise_gear, _shift_range == ShiftRange.R)), 1.0)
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


func _step_powertrain_substep(sub_dt: float, chassis_basis: Basis, lin_vel: Vector3) -> void:
	var layout: int = get_effective_drivetrain_type()
	if _direct_drive_torque_enabled:
		var eff_axle: float = 0.0 if _shift_range == ShiftRange.P else _direct_axle_drive_torque_nm
		_current_wheel_torques_nm = powertrain_specs.distribute_wheel_torques_nm(eff_axle, layout)
		var wheel_omega_direct: float = _compute_driven_wheel_avg_omega_rad_s()
		_energy_wheel_output_j += eff_axle * wheel_omega_direct * sub_dt
		return

	var fwd_speed: float = lin_vel.dot(chassis_basis.z.normalized())
	var horiz_speed: float = Vector2(lin_vel.x, lin_vel.z).length()
	var eff_throttle: float = _compute_effective_throttle(chassis_basis, lin_vel, sub_dt)
	var wheel_omega: float = _compute_driven_wheel_avg_omega_rad_s()

	_last_pt_output = _powertrain_unit.step_powertrain({
		"dt": sub_dt,
		"engine_running": _engine_running,
		"shift_range": int(_shift_range),
		"throttle": eff_throttle,
		"brake": _foot_brake_input,
		"driven_wheel_avg_omega_rad_s": wheel_omega,
		"forward_speed_mps": fwd_speed,
		"horizontal_speed_mps": horiz_speed,
		"drivetrain_layout_override": layout,
	})

	var wt: Variant = _last_pt_output.get("wheel_torques_nm", PackedFloat32Array([0.0, 0.0, 0.0, 0.0]))
	if wt is PackedFloat32Array and (wt as PackedFloat32Array).size() == 4:
		_current_wheel_torques_nm = wt as PackedFloat32Array
	else:
		_current_wheel_torques_nm = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])

	# サブステップ単位のパワートレインエネルギー積分 [J]
	var p_eng: float = float(_last_pt_output.get("engine_mechanical_power_w", 0.0))
	if p_eng >= 0.0:
		_energy_engine_input_j += p_eng * sub_dt
	else:
		_energy_engine_braking_loss_j += (-p_eng) * sub_dt
	_energy_tc_slip_loss_j += maxf(float(_last_pt_output.get("tc_slip_loss_w", 0.0)), 0.0) * sub_dt
	_energy_drivetrain_loss_j += maxf(float(_last_pt_output.get("drivetrain_loss_w", 0.0)), 0.0) * sub_dt
	_energy_wheel_output_j += float(_last_pt_output.get("wheel_output_power_w", 0.0)) * sub_dt
	_energy_regen_recovered_j += maxf(float(_last_pt_output.get("regen_power_w", 0.0)), 0.0) * sub_dt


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

	var substep_index: int = _wheel_substep_eval_count[idx]
	if _powertrain_unit != null and powertrain_specs != null:
		_advance_powertrain_to_substep(substep_index, sub_dt, chassis_xform.basis, lin_vel)

	_wheel_substep_eval_count[idx] += 1
	var model: TireForceModel = _tire_models[idx]
	var com_world: Vector3 = chassis_xform * center_of_mass
	var r_arm: Vector3 = wheel.contact_point_world - com_world
	var contact_vel_world: Vector3 = lin_vel + ang_vel.cross(r_arm)

	var driven: bool = is_driven_wheel_index(idx)
	var wheel_drive_torque_nm: float = _current_wheel_torques_nm[idx] if (driven and idx < _current_wheel_torques_nm.size()) else 0.0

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

	if wheel.is_grounded:
		var fwd_proj: Vector3 = wheel.get_wheel_forward_world(chassis_xform.basis).slide(wheel.contact_normal_world).normalized()
		var vx: float = contact_vel_world.dot(fwd_proj)
		var rr_n: float = float(out.get("rolling_resistance_n", 0.0))
		var rr_loss_j: float = maxf(-rr_n * vx, 0.0) * sub_dt
		_step_rolling_loss_j += rr_loss_j
		_energy_rolling_loss_j += rr_loss_j
		var f_world: Vector3 = out.get("force_world", Vector3.ZERO) as Vector3
		_step_tire_ground_work_j += f_world.dot(contact_vel_world) * sub_dt

	var applied_force: Vector3 = (out.get("force_world", Vector3.ZERO) as Vector3) * _get_sprung_to_total_mass_ratio()
	if _user_wheel_force_callback.is_valid():
		var extra: Variant = _user_wheel_force_callback.call(wheel, chassis_xform, lin_vel, ang_vel, sub_dt)
		if extra is Vector3:
			applied_force += extra as Vector3
	return applied_force


func _compute_current_axle_drive_torque_nm(chassis_basis: Basis, lin_vel: Vector3) -> float:
	# SuspensionChassisPrototype のサブステップ終了直後・親の浮上輪ループ直前に呼ばれるフック。
	# 未完のパワートレイン・浮上輪サブステップをすべて輪別トルク _current_wheel_torques_nm[j] で完遂させる。
	if _powertrain_unit != null and powertrain_specs != null:
		_finish_all_substeps_before_parent_airborne_loop(chassis_basis, lin_vel)
	var sum_t: float = 0.0
	for i in range(_current_wheel_torques_nm.size()):
		sum_t += _current_wheel_torques_nm[i]
	return sum_t


func _apply_aerodynamic_drag(state: PhysicsDirectBodyState3D, dt: float) -> void:
	if not aero_drag_enabled or powertrain_specs == null:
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
	var max_passive_n: float = get_total_mass_kg() * speed / maxf(dt, 0.0001)
	var drag_n: float = minf(raw_drag_n, max_passive_n)
	var drag_vec_world: Vector3 = (-vel / speed) * drag_n
	# バネ上剛体(mass=m_s)へ質量比 m_s / m_total を掛けて適用し m_total * a_aero = -F_aero を実現
	state.apply_central_force(drag_vec_world * _get_sprung_to_total_mass_ratio())

	_last_aero_drag_force_n = drag_n
	_last_aero_drag_loss_w = drag_n * speed
	_energy_aero_drag_loss_j += _last_aero_drag_loss_w * dt


## -----------------------------------------------------------------------------
## 質量配分・パワートレイン状態・エネルギー収支 公開 API
## -----------------------------------------------------------------------------

func get_sprung_mass_kg() -> float:
	return chassis_specs.get_sprung_mass_kg() if chassis_specs != null else mass


func get_unsprung_mass_kg() -> float:
	return chassis_specs.get_total_unsprung_mass_kg() if chassis_specs != null else 0.0


func get_total_mass_kg() -> float:
	return chassis_specs.total_curb_mass_kg if chassis_specs != null else mass


func get_mass_distribution_summary() -> Dictionary:
	if chassis_specs == null:
		return {}
	var m_tot: float = maxf(chassis_specs.total_curb_mass_kg, 1.0)
	var m_s: float = chassis_specs.get_sprung_mass_kg()
	var m_uf_axle: float = 2.0 * maxf(chassis_specs.unsprung_mass_front_wheel_kg, 0.0)
	var m_ur_axle: float = 2.0 * maxf(chassis_specs.unsprung_mass_rear_wheel_kg, 0.0)
	var sprung_f_frac: float = chassis_specs.get_front_weight_fraction()
	var total_f_kg: float = m_s * sprung_f_frac + m_uf_axle
	var total_f_frac: float = total_f_kg / m_tot
	var tot_fz: float = get_total_tire_normal_load_n()
	var meas_f_frac: float = get_front_axle_normal_load_n() / tot_fz if tot_fz > 1.0 else total_f_frac
	return {
		"total_mass_kg": m_tot,
		"sprung_mass_kg": m_s,
		"unsprung_mass_kg": m_uf_axle + m_ur_axle,
		"unsprung_front_axle_kg": m_uf_axle,
		"unsprung_rear_axle_kg": m_ur_axle,
		"sprung_front_weight_fraction": sprung_f_frac,
		"sprung_rear_weight_fraction": 1.0 - sprung_f_frac,
		"total_static_front_weight_fraction": total_f_frac,
		"total_static_rear_weight_fraction": 1.0 - total_f_frac,
		"measured_front_load_fraction": meas_f_frac,
	}


func get_engine_rpm() -> float:
	return float(_last_pt_output.get("engine_rpm", 0.0))


func get_current_gear() -> int:
	return int(_last_pt_output.get("current_gear", 0))


func is_tc_locked() -> bool:
	return bool(_last_pt_output.get("tc_locked", false))


func get_tc_lockup_ratio() -> float:
	return float(_last_pt_output.get("tc_lockup_ratio", 0.0))


func get_wheel_drive_torques_nm() -> PackedFloat32Array:
	return _current_wheel_torques_nm.duplicate()


func get_aero_drag_force_n() -> float:
	return _last_aero_drag_force_n


func get_crank_kinetic_energy_j() -> float:
	return float(_last_pt_output.get("crank_kinetic_energy_j", 0.0))


func get_powertrain_telemetry() -> Dictionary:
	return _last_pt_output.duplicate(true)


func get_total_vehicle_kinetic_energy_j() -> float:
	var k_trans: float = 0.5 * get_total_mass_kg() * linear_velocity.length_squared()
	var local_w: Vector3 = global_transform.basis.transposed() * angular_velocity
	var eff_i: Vector3 = chassis_specs.get_effective_inertia_kg_m2() if chassis_specs != null else inertia
	var k_rot_body: float = 0.5 * (eff_i.x * local_w.x * local_w.x + eff_i.y * local_w.y * local_w.y + eff_i.z * local_w.z * local_w.z)
	var iw: float = tire_specs.wheel_inertia_kg_m2 if tire_specs != null else 0.85
	var k_wheels: float = 0.0
	for tm in _tire_models:
		k_wheels += 0.5 * iw * tm.angular_velocity_rad_s * tm.angular_velocity_rad_s
	return k_trans + k_rot_body + k_wheels


func reset_energy_budget() -> void:
	_energy_engine_input_j = 0.0
	_energy_engine_braking_loss_j = 0.0
	_energy_tc_slip_loss_j = 0.0
	_energy_drivetrain_loss_j = 0.0
	_energy_wheel_output_j = 0.0
	_energy_aero_drag_loss_j = 0.0
	_energy_rolling_loss_j = 0.0
	_energy_regen_recovered_j = 0.0
	_initial_crank_kinetic_j = get_crank_kinetic_energy_j()
	_initial_vehicle_kinetic_j = get_total_vehicle_kinetic_energy_j()


func get_energy_budget_summary() -> Dictionary:
	var cur_crank_j: float = get_crank_kinetic_energy_j()
	var cur_veh_j: float = get_total_vehicle_kinetic_energy_j()
	return {
		"engine_input_j": _energy_engine_input_j,
		"engine_braking_loss_j": _energy_engine_braking_loss_j,
		"tc_slip_loss_j": _energy_tc_slip_loss_j,
		"drivetrain_loss_j": _energy_drivetrain_loss_j,
		"wheel_output_j": _energy_wheel_output_j,
		"aero_drag_loss_j": _energy_aero_drag_loss_j,
		"rolling_resistance_loss_j": _energy_rolling_loss_j,
		"regen_recovered_j": _energy_regen_recovered_j,
		"crank_kinetic_j": cur_crank_j,
		"delta_crank_kinetic_j": cur_crank_j - _initial_crank_kinetic_j,
		"vehicle_kinetic_j": cur_veh_j,
		"delta_vehicle_kinetic_j": cur_veh_j - _initial_vehicle_kinetic_j,
		"instant_aero_drag_loss_w": _last_aero_drag_loss_w,
		"instant_rolling_loss_w": _last_rolling_resistance_loss_w,
		"instant_tire_ground_power_w": _last_tire_ground_power_w,
	}


func get_telemetry() -> Dictionary:
	var base: Dictionary = super.get_telemetry()
	base["horizontal_speed_mps"] = get_horizontal_speed_mps()
	base["aero_drag_force_n"] = _last_aero_drag_force_n
	base["powertrain"] = get_powertrain_telemetry()
	base["mass_distribution"] = get_mass_distribution_summary()
	base["energy_budget"] = get_energy_budget_summary()
	return base
