class_name GasolineAtPowertrain
extends PowertrainUnitBase
## Phase 8-D ガソリン 4AT。入力は駆動輪の実角速度（前進正）。
## 車体への空力、接地力、サービスブレーキ、P 爪の反力は呼出側で適用する。

const RPM_TO_RAD_S := TAU / 60.0

var engine_running := false
var engine_rpm := 0.0
var current_gear := 1
var shift_range := ShiftRange.P
var lockup_ratio := 0.0
var shift_timer_s := 0.0
var is_shifting := false
var target_gear := 1
var throttle_effective := 0.0
var _shift_interval_left := 0.0
var _lock_requested := false
var _kickdown := false
var _telemetry: Dictionary


func reset() -> void:
	engine_running = false
	engine_rpm = 0.0
	current_gear = 1
	target_gear = 1
	shift_range = ShiftRange.P
	shift_timer_s = 0.0
	is_shifting = false
	_shift_interval_left = 0.0
	_lock_requested = false
	_kickdown = false
	lockup_ratio = 0.0
	throttle_effective = 0.0
	_telemetry = _outputs(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, -1)


func sync_initial_state(p_shift_range: int, p_engine_running: bool, drivetrain_layout_override: int = -1) -> void:
	if p_shift_range >= ShiftRange.P and p_shift_range <= ShiftRange.D:
		shift_range = p_shift_range as ShiftRange
	engine_running = p_engine_running
	if engine_running and _specs != null:
		if engine_rpm <= 0.0:
			engine_rpm = _specs.idle_rpm
	else:
		engine_rpm = 0.0
		lockup_ratio = 0.0
		_lock_requested = false
	var pump := engine_rpm * RPM_TO_RAD_S
	var ratio := 0.0
	if _specs != null and (shift_range == ShiftRange.D or shift_range == ShiftRange.R):
		ratio = _specs.compute_total_gear_ratio(current_gear, shift_range == ShiftRange.R)
	_telemetry = _outputs(0.0, 0.0, 0.0, 0.0, ratio, 0.0, pump, drivetrain_layout_override)


func get_telemetry() -> Dictionary:
	return _telemetry.duplicate(true)


func _select_range(requested: int, horizontal_speed: float, wheel_omega: float) -> void:
	if requested == shift_range or requested < ShiftRange.P or requested > ShiftRange.D:
		return
	if requested == ShiftRange.P and not can_shift_to_park(horizontal_speed):
		return
	shift_range = requested as ShiftRange
	current_gear = 1
	# 走行中 N→D 等で、低速段に一瞬接続して過回転するのを防ぐ。
	while shift_range == ShiftRange.D and current_gear < 4:
		if wheel_omega * _specs.compute_total_gear_ratio(current_gear, false) < _specs.redline_rpm * RPM_TO_RAD_S:
			break
		current_gear += 1
	target_gear = current_gear
	is_shifting = false
	shift_timer_s = 0.0
	_shift_interval_left = 0.0
	_kickdown = false
	_lock_requested = false
	lockup_ratio = 0.0


func _update_shift(dt: float, speed: float, wheel_omega: float) -> void:
	_shift_interval_left = maxf(_shift_interval_left - dt, 0.0)
	if is_shifting:
		shift_timer_s = maxf(shift_timer_s - dt, 0.0)
		if shift_timer_s <= 0.5 * _specs.shift_duration_s:
			current_gear = target_gear
		is_shifting = shift_timer_s > 0.0
		return
	_kickdown = false
	if shift_range != ShiftRange.D or not engine_running or _shift_interval_left > 0.0:
		return
	# 60/80/100 km/h 定常巡航開度で D4 ロックアップを維持し、踏み込み・全開時に確実に降段させる。
	var up_load := smoothstep(_specs.upshift_load_start_throttle, _specs.kickdown_threshold, throttle_effective)
	var down_load := smoothstep(_specs.downshift_load_start_throttle, _specs.kickdown_threshold, throttle_effective)
	var up := _specs.upshift_low_mps.lerp(_specs.upshift_high_mps, up_load)
	var down := _specs.downshift_low_mps.lerp(_specs.downshift_high_mps, down_load)
	if current_gear < 4 and speed > up[current_gear - 1]:
		target_gear = current_gear + 1
	elif current_gear > 1 and speed < down[current_gear - 2]:
		var lower_ratio := _specs.compute_total_gear_ratio(current_gear - 1, false)
		if wheel_omega * lower_ratio < _specs.redline_rpm * RPM_TO_RAD_S:
			target_gear = current_gear - 1
			_kickdown = throttle_effective >= _specs.kickdown_threshold
	if target_gear != current_gear:
		is_shifting = true
		shift_timer_s = _specs.shift_duration_s
		_shift_interval_left = _specs.shift_min_interval_s


func _update_lockup(dt: float, speed: float, turbine: float, brake: float) -> void:
	var threshold := _specs.tc_lockup_disengage_speed_mps if _lock_requested else _specs.tc_lockup_engage_speed_mps
	_lock_requested = (engine_running and shift_range == ShiftRange.D and not is_shifting
		and current_gear >= _specs.tc_lockup_min_gear and speed >= threshold
		and turbine >= _specs.idle_rpm * RPM_TO_RAD_S and brake < 0.1
		and throttle_effective <= _specs.tc_lockup_max_throttle)
	lockup_ratio = move_toward(lockup_ratio, float(_lock_requested), dt * _specs.tc_lockup_engage_rate)


func _fluid_pump(pump: float, turbine: float) -> float:
	# オーバーラン時はタービンが入力側となり、ステータは空転（増幅なし）。
	if turbine > pump:
		return -_specs.evaluate_tc_capacity_factor(pump / turbine) * turbine * turbine
	return _specs.evaluate_tc_capacity_factor(turbine / maxf(pump, 0.001)) * pump * pump


## C(e) = C0 (1 - clamp(e, 0, 1)) の後退 Euler 解。反復せず同期点を跨がない。
func _solve_fluid_speed(free_pump: float, turbine: float, dt_over_inertia: float, fraction: float) -> float:
	var k := dt_over_inertia * fraction * _specs.evaluate_tc_capacity_factor(0.0)
	if k <= 0.0:
		return free_pump
	if turbine > free_pump:
		# 逆伝達: T_p = C0 ω_t (ω_p - ω_t)。
		return (free_pump + k * turbine * turbine) / (1.0 + k * turbine)
	# 正伝達: k ω_p² + b ω_p - ω_free = 0。差の桁落ちを避けて正根を選ぶ。
	var b := 1.0 - k * maxf(turbine, 0.0)
	var root := sqrt(b * b + 4.0 * k * free_pump)
	if b >= 0.0:
		return 2.0 * free_pump / (root + b)
	return (root - b) / (2.0 * k)


func step_powertrain(input: Dictionary) -> Dictionary:
	var dt := float(input.get("dt", 0.0))
	if dt <= 0.0:
		return get_telemetry()
	var speed := float(input.get("forward_speed_mps", 0.0))
	var wheel := float(input.get("driven_wheel_avg_omega_rad_s", speed / _wheel_radius_m))
	var horizontal := float(input.get("horizontal_speed_mps", absf(speed)))
	_select_range(int(input.get("shift_range", shift_range)), horizontal, wheel)
	engine_running = bool(input.get("engine_running", engine_running))
	if engine_running and engine_rpm <= 0.0:
		engine_rpm = _specs.idle_rpm
	throttle_effective = clampf(float(input.get("throttle", 0.0)), 0.0, 1.0)
	_update_shift(dt, speed, wheel)
	var ratio := 0.0
	if shift_range == ShiftRange.D or shift_range == ShiftRange.R:
		ratio = _specs.compute_total_gear_ratio(current_gear, shift_range == ShiftRange.R)
	var turbine := wheel * ratio
	_update_lockup(dt, speed, turbine, float(input.get("brake", 0.0)))
	var engine_torque := 0.0
	var pump_torque := 0.0
	var turbine_torque := 0.0
	var prev_pump := engine_rpm * RPM_TO_RAD_S
	var avg_pump := 0.0
	if engine_running:
		var pump := prev_pump
		var inertia := maxf(_specs.engine_inertia_kg_m2, 0.001)
		var idle := _specs.idle_rpm * RPM_TO_RAD_S
		var connected := float(ratio != 0.0)
		if is_shifting:
			# 掛替え中央で旧段を完全解放してから新段の伝達容量を戻す。
			connected *= absf(2.0 * shift_timer_s / maxf(_specs.shift_duration_s, 0.001) - 1.0)
		var friction := _specs.sample_engine_brake_torque_nm(engine_rpm)
		var wot := _specs.sample_wot_torque_nm(engine_rpm)
		# アイドル調速機。停車時ポンプ反力を補償し、アイドル以上では燃料を絞る。
		var idle_request := friction + connected * maxf(_fluid_pump(idle, turbine), 0.0) + inertia * (idle - pump) * 12.0
		var fuel := clampf(maxf(idle_request, throttle_effective * (wot + friction)), 0.0, wot + friction)
		var limit := _specs.rev_limit_rpm * RPM_TO_RAD_S
		engine_torque = clampf(inertia * (limit - pump) / dt, -friction, fuel - friction)
		var free_pump := pump + dt * engine_torque / inertia
		var fluid_fraction := connected * (1.0 - lockup_ratio)
		var next_pump := _solve_fluid_speed(free_pump, turbine, dt / inertia, fluid_fraction)
		var hydraulic := fluid_fraction * _fluid_pump(next_pump, turbine)
		var hydraulic_ratio := _specs.evaluate_tc_torque_ratio(turbine / maxf(next_pump, 0.001))
		# クラッチも陰的に解き、締結完了時は同期に必要な角運動量を直接伝達。
		# 容量は最大エンジントルクの約 1.5 倍（乗用 AT の推定 1.3–1.8 倍）。
		var stiffness := maxf(_specs.tc_lockup_stiffness_nm_per_rad_s, 0.0)
		var stiffness_fraction := connected * lockup_ratio * stiffness
		var denom := maxf(1.0 - lockup_ratio + dt / inertia * stiffness_fraction, 0.000001)
		var capacity := connected * lockup_ratio * 1.5 * _specs.sample_wot_torque_nm(engine_rpm)
		var clutch := clampf(stiffness_fraction * (next_pump - turbine) / denom, -capacity, capacity)
		pump_torque = hydraulic + clutch
		turbine_torque = hydraulic * hydraulic_ratio + clutch
		var final_pump := maxf(next_pump - dt * clutch / inertia, 0.0)
		engine_rpm = final_pump / RPM_TO_RAD_S
		avg_pump = 0.5 * (prev_pump + final_pump)
	else:
		engine_rpm = 0.0
		lockup_ratio = 0.0
	_telemetry = _outputs(engine_torque, pump_torque, turbine_torque, turbine, ratio, wheel, avg_pump,
		int(input.get("drivetrain_layout_override", -1)))
	return get_telemetry()


func _outputs(engine_torque: float, pump_torque: float, turbine_torque: float, turbine: float,
		ratio: float, wheel: float, avg_pump: float, layout: int) -> Dictionary:
	var pump := engine_rpm * RPM_TO_RAD_S
	var e := turbine / pump if pump > 0.0 else 0.0
	var efficiency := clampf(_specs.drivetrain_efficiency, 0.01, 1.0)
	var inertia := maxf(_specs.engine_inertia_kg_m2, 0.001) if _specs != null else 0.16
	var crank_ke := 0.5 * inertia * pump * pump
	var turbine_power := turbine_torque * turbine
	var axle := turbine_torque * ratio * (efficiency if turbine_power >= 0.0 else 1.0 / efficiency)
	var gear := current_gear if shift_range == ShiftRange.D else 0
	if shift_range == ShiftRange.R:
		gear = -1
	return {
		"wheel_torques_nm": _specs.distribute_wheel_torques_nm(axle, layout),
		"total_wheel_torque_nm": axle, "engine_rpm": engine_rpm, "engine_torque_nm": engine_torque,
		"impeller_torque_nm": pump_torque, "turbine_torque_nm": turbine_torque,
		"turbine_rpm": turbine / RPM_TO_RAD_S, "tc_speed_ratio": e,
		"tc_torque_ratio": _specs.evaluate_tc_torque_ratio(e), "tc_lockup_ratio": lockup_ratio,
		"tc_locked": is_equal_approx(lockup_ratio, 1.0) and absf(pump - turbine) < 0.01,
		"current_gear": gear, "is_shifting": is_shifting, "kickdown_active": _kickdown,
		"park_lock_engaged": shift_range == ShiftRange.P,
		"crank_kinetic_energy_j": crank_ke,
		"engine_mechanical_power_w": engine_torque * avg_pump,
		"tc_slip_loss_w": maxf(pump_torque * avg_pump - turbine_power, 0.0),
		"drivetrain_loss_w": maxf(turbine_power - axle * wheel, 0.0),
		"wheel_output_power_w": axle * wheel, "regen_power_w": 0.0,
	}
