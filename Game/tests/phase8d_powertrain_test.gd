extends SceneTree
## Phase 8-D パワートレイン・4AT・トルコン・空力・駆動配分 徹底自動検証テスト
##
## 実行方法:
##   godot --headless --fixed-fps 60 --path Game --script res://tests/phase8d_powertrain_test.gd

const PROTOTYPE_SCENE_PATH := "res://scenes/prototypes/phase8d_powertrain_prototype.tscn"
const V007_CAR_SCENE_PATH := "res://scenes/vehicles/compact_car_legacy_v007.tscn"
const CHASSIS_SPECS_PATH := "res://resources/vehicles/kaze_compact_chassis_specs.tres"
const TIRE_SPECS_PATH := "res://resources/vehicles/kaze_compact_tire_specs.tres"
const PT_SPECS_PATH := "res://resources/vehicles/kaze_compact_powertrain_specs.tres"

const RAMP_ANGLE_RAD := 0.09966865 # 5.71059 deg

var _pass_count: int = 0
var _fail_count: int = 0
var _failed_messages: Array[String] = []


func _init() -> void:
	call_deferred("_run_all_tests")


func _assert_true(cond: bool, label: String, detail: String = "") -> void:
	if cond:
		_pass_count += 1
		print("[PASS] %s%s" % [label, (" | " + detail) if not detail.is_empty() else ""])
	else:
		_fail_count += 1
		var msg := "[FAIL] %s%s" % [label, (" | " + detail) if not detail.is_empty() else ""]
		_failed_messages.append(msg)
		printerr(msg)


func _assert_near(actual: float, expected: float, tol: float, label: String, unit: String = "") -> void:
	var diff: float = absf(actual - expected)
	_assert_true(diff <= tol, label, "actual=%.4f%s expected=%.4f%s diff=%.4f%s" % [actual, unit, expected, unit, diff, unit])


func _assert_range(actual: float, lo: float, hi: float, label: String, unit: String = "") -> void:
	_assert_true(actual >= lo and actual <= hi, label, "actual=%.4f%s range=[%.4f, %.4f]%s" % [actual, unit, lo, hi, unit])


func _step_frames(n: int) -> void:
	for _i in range(n):
		await physics_frame


func _cleanup_node(node: Node) -> void:
	if node != null and is_instance_valid(node):
		node.queue_free()
	await physics_frame
	await physics_frame


func _make_world() -> Node3D:
	var world := Node3D.new()
	world.name = "Phase8DTestWorld"

	var flat := StaticBody3D.new()
	flat.name = "FlatGround"
	flat.position = Vector3(0.0, -1.0, 0.0)
	var flat_shape := CollisionShape3D.new()
	var flat_box := BoxShape3D.new()
	flat_box.size = Vector3(2400.0, 2.0, 2400.0)
	flat_shape.shape = flat_box
	flat.add_child(flat_shape)
	world.add_child(flat)

	var uphill := StaticBody3D.new()
	uphill.name = "UphillSlope"
	var up_basis := Basis(Vector3.RIGHT, -RAMP_ANGLE_RAD)
	uphill.transform = Transform3D(up_basis, Vector3(300.0, 5.0, 0.0) - up_basis.y * 0.5)
	var up_shape := CollisionShape3D.new()
	var up_box := BoxShape3D.new()
	up_box.size = Vector3(24.0, 1.0, 60.0)
	up_shape.shape = up_box
	uphill.add_child(up_shape)
	world.add_child(uphill)

	root.add_child(world)
	return world


func _spawn_pt_car(
	world: Node3D,
	c_specs: ChassisSuspensionSpecs,
	t_specs: TireDynamicsSpecs,
	p_specs: PowertrainDrivetrainSpecs,
	xform: Transform3D
) -> PowertrainChassisPrototype:
	var car := PowertrainChassisPrototype.new()
	car.name = "TestPowertrainCar"
	car.chassis_specs = c_specs.duplicate(true) as ChassisSuspensionSpecs
	car.tire_specs = t_specs.duplicate(true) as TireDynamicsSpecs
	car.powertrain_specs = p_specs.duplicate(true) as PowertrainDrivetrainSpecs
	car.build_debug_visuals = false
	car.initial_shift_range = TireChassisPrototype.ShiftRange.P
	car.initial_engine_running = false
	car.initial_parking_brake_engaged = false
	car.transform = xform
	world.add_child(car)
	return car


func _run_all_tests() -> void:
	print("=== Phase 8-D Powertrain, 4AT, Torque Converter & Aero Verification ===")
	var orig_tps: int = Engine.physics_ticks_per_second
	var g: float = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	var c_specs := load(CHASSIS_SPECS_PATH) as ChassisSuspensionSpecs
	var t_specs := load(TIRE_SPECS_PATH) as TireDynamicsSpecs
	var p_specs := load(PT_SPECS_PATH) as PowertrainDrivetrainSpecs
	_assert_true(c_specs != null and t_specs != null and p_specs != null, "D0.1 Load all 3 .tres specs")
	if c_specs == null or t_specs == null or p_specs == null:
		_finish_and_quit(orig_tps)
		return

	await _test_d1_wot_acceleration_and_energy(c_specs, t_specs, p_specs)
	await _test_d2_natural_cruise_lockup(c_specs, t_specs, p_specs)
	await _test_d3_kickdown_and_engine_brake(c_specs, t_specs, p_specs)
	await _test_d4_creep_and_neutral_rev_energy(c_specs, t_specs, p_specs)
	await _test_d5_drivetrain_distribution_and_airborne(c_specs, t_specs, p_specs)
	await _test_d6_aero_and_no_double_rolling(c_specs, t_specs, p_specs, g)
	await _test_d7_park_interlock_holds_and_odometer(c_specs, t_specs, p_specs)
	await _test_d8_same_radius_same_latg_vs_v007(c_specs, t_specs, p_specs)
	await _test_d9_mass_scene_and_timesteps(c_specs, t_specs, p_specs)

	_finish_and_quit(orig_tps)


func _finish_and_quit(orig_tps: int) -> void:
	Engine.physics_ticks_per_second = orig_tps
	print("=== Phase 8-D Verification Summary: PASS=%d FAIL=%d ===" % [_pass_count, _fail_count])
	if _fail_count > 0:
		for m in _failed_messages:
			printerr("  ", m)
	quit(0 if _fail_count == 0 else 1)


## -----------------------------------------------------------------------------
## D1: 0–40 / 0–60 / 0–100 km/h WOT 加速＆4AT シフト進行＆エネルギー収支
## -----------------------------------------------------------------------------
func _test_d1_wot_acceleration_and_energy(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs, p_specs: PowertrainDrivetrainSpecs) -> void:
	print("\n--- D1: WOT Acceleration (0-40/60/100 km/h), 4AT Shifts & Energy Budget ---")
	var world := _make_world()
	var car := _spawn_pt_car(world, c_specs, t_specs, p_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, -900.0)))
	await _step_frames(60)
	car.set_engine_running(true)
	car.set_parking_brake_engaged(false)
	car.set_shift_range(TireChassisPrototype.ShiftRange.D)
	await _step_frames(10)
	car.reset_energy_budget()
	car.set_drive_controls(1.0, 0.0, 0.0)

	var t40 := -1.0
	var t60 := -1.0
	var t100 := -1.0
	var max_rpm := 0.0
	var max_gear := 0
	var max_util := 0.0
	var dt := 1.0 / 60.0
	for f in range(1, 60 * 18 + 1):
		await physics_frame
		var spd := car.get_forward_speed_mps() * 3.6
		var t_s := float(f) * dt
		if t40 < 0.0 and spd >= 40.0:
			t40 = t_s
		if t60 < 0.0 and spd >= 60.0:
			t60 = t_s
		if t100 < 0.0 and spd >= 100.0:
			t100 = t_s
		max_rpm = maxf(max_rpm, car.get_engine_rpm())
		max_gear = maxi(max_gear, car.get_current_gear())
		for i in range(4):
			max_util = maxf(max_util, float(car.get_tire_telemetry(i).get("friction_utilization", 0.0)))
		if t100 > 0.0 and spd >= 110.0:
			break

	var eb: Dictionary = car.get_energy_budget_summary()
	var e_in: float = float(eb["engine_input_j"])
	var e_tc: float = float(eb["tc_slip_loss_j"])
	var e_dt: float = float(eb["drivetrain_loss_j"])
	var e_aero: float = float(eb["aero_drag_loss_j"])
	var e_rr: float = float(eb["rolling_resistance_loss_j"])
	var dk_veh: float = float(eb["delta_vehicle_kinetic_j"])
	var dk_crank: float = float(eb["delta_crank_kinetic_j"])
	var accounted: float = dk_veh + dk_crank + e_tc + e_dt + e_aero + e_rr
	var balance_ratio: float = accounted / maxf(e_in, 1.0)

	_assert_range(t40, 2.0, 5.0, "D1.1 0-40 km/h WOT time", " s")
	_assert_range(t60, 4.0, 7.5, "D1.2 0-60 km/h WOT time", " s")
	_assert_range(t100, 9.5, 14.5, "D1.3 0-100 km/h WOT time (realistic 1.3L 4AT)", " s")
	_assert_true(max_gear >= 3 and max_rpm <= 6760.0 and max_util <= 1.0001, "D1.4 4AT shifts smoothly within rev limit & friction ellipse", "max_g=%d max_rpm=%.0f util=%.4f" % [max_gear, max_rpm, max_util])
	_assert_range(balance_ratio, 0.85, 1.05, "D1.5 WOT energy budget (dK + losses) / engine_input within physical bounds")
	print("  [METRIC D1] 0-40=%.2fs 0-60=%.2fs 0-100=%.2fs | max_g=D%d max_rpm=%.0f | E_in=%.0fJ dK=%.0fJ TC=%.0fJ DT=%.0fJ Aero=%.0fJ RR=%.0fJ (ratio=%.3f)" % [
		t40, t60, t100, max_gear, max_rpm, e_in, dk_veh + dk_crank, e_tc, e_dt, e_aero, e_rr, balance_ratio
	])
	await _cleanup_node(world)


## -----------------------------------------------------------------------------
## D2: 60 / 80 / 100 km/h 平坦巡航（0 km/h 自然加速到達・prime 不使用で D4 ロックアップ確認）
## -----------------------------------------------------------------------------
func _test_d2_natural_cruise_lockup(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs, p_specs: PowertrainDrivetrainSpecs) -> void:
	print("\n--- D2: Natural Acceleration to 60 / 80 / 100 km/h D4 Lockup Cruise ---")
	var exp_rpms := {60: 1569.0, 80: 2092.0, 100: 2615.0}
	for spd_kmh in [60, 80, 100]:
		var world := _make_world()
		var car := _spawn_pt_car(world, c_specs, t_specs, p_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, -900.0)))
		await _step_frames(60)
		car.set_engine_running(true)
		car.set_parking_brake_engaged(false)
		car.set_shift_range(TireChassisPrototype.ShiftRange.D)
		car.set_cruise_target_speed_mps(float(spd_kmh) / 3.6)
		# 0 km/h から自然加速して目標巡航速度で定常安定させる（100 km/h は 20 秒）
		var sim_sec: int = 12 if spd_kmh == 60 else (15 if spd_kmh == 80 else 20)
		await _step_frames(sim_sec * 60)

		var act_kmh: float = car.get_forward_speed_mps() * 3.6
		var gear: int = car.get_current_gear()
		var locked: bool = car.is_tc_locked()
		var rpm: float = car.get_engine_rpm()
		var pt: Dictionary = car.get_powertrain_telemetry()
		var e_ratio: float = float(pt.get("tc_speed_ratio", 0.0))
		var tc_loss: float = float(pt.get("tc_slip_loss_w", 999.0))
		var eff_th: float = float((car.get_powertrain_unit() as GasolineAtPowertrain).throttle_effective)

		var exp_rpm_at_actual: float = (act_kmh / 3.6 / c_specs.wheel_radius_m) * p_specs.compute_total_gear_ratio(4, false) * 60.0 / TAU
		_assert_near(act_kmh, float(spd_kmh), 2.5, "D2.%d Cruise speed settles near %d km/h" % [spd_kmh, spd_kmh], " km/h")
		_assert_true(gear == 4 and locked and tc_loss < 5.0, "D2.%d %d km/h cruise holds D4 lockup (0->target natural accel)" % [spd_kmh, spd_kmh], "g=D%d locked=%s e=%.4f tc_loss=%.2fW th=%.3f" % [gear, str(locked), e_ratio, tc_loss, eff_th])
		_assert_near(rpm, exp_rpm_at_actual, 20.0, "D2.%d %d km/h D4 lockup RPM matches gear/radius physics" % [spd_kmh, spd_kmh], " rpm")
		print("  [METRIC D2 %3dkm/h] actual=%.2fkm/h | g=D%d | locked=%s (e=%.4f, loss=%.2fW) | rpm=%.1f (theory@v=%.1f) | th=%.3f" % [
			spd_kmh, act_kmh, gear, str(locked), e_ratio, tc_loss, rpm, exp_rpm_at_actual, eff_th
		])
		await _cleanup_node(world)


## -----------------------------------------------------------------------------
## D3: キックダウン（80 / 100 km/h 巡航→WOT）＆エンジンブレーキ（D 全閉 vs N 惰行）
## -----------------------------------------------------------------------------
func _test_d3_kickdown_and_engine_brake(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs, p_specs: PowertrainDrivetrainSpecs) -> void:
	print("\n--- D3: Kickdown & Engine Braking ---")
	var world := _make_world()
	var car := _spawn_pt_car(world, c_specs, t_specs, p_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, -900.0)))
	await _step_frames(60)
	car.set_engine_running(true)
	car.set_shift_range(TireChassisPrototype.ShiftRange.D)

	# 100 km/h D4 ロックアップ巡航 → WOT キックダウン
	car.prime_running_speed_mps(100.0 / 3.6)
	car.set_cruise_target_speed_mps(100.0 / 3.6)
	await _step_frames(90)
	var pre_gear := car.get_current_gear()
	var pre_locked := car.is_tc_locked()
	var pre_torque := float(car.get_powertrain_telemetry().get("total_wheel_torque_nm", 0.0))
	car.clear_cruise_target_speed()
	car.set_drive_controls(1.0, 0.0, 0.0)
	await _step_frames(45) # 0.75 秒後
	var post_gear := car.get_current_gear()
	var post_locked := car.is_tc_locked()
	var post_torque := float(car.get_powertrain_telemetry().get("total_wheel_torque_nm", 0.0))
	var post_rpm := car.get_engine_rpm()
	_assert_true(pre_gear == 4 and pre_locked and post_gear <= 3 and not post_locked and post_torque > pre_torque * 2.0,
		"D3.1 100 km/h D4 cruise -> WOT triggers kickdown to D3 with torque surge",
		"D%d(lock=%s,T=%.0f)->D%d(lock=%s,T=%.0f,rpm=%.0f)" % [pre_gear, str(pre_locked), pre_torque, post_gear, str(post_locked), post_torque, post_rpm])

	# 80 km/h D 全閉 5 秒 vs N 惰行 5 秒（エンジンブレーキ検証）
	car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, -900.0)))
	await _step_frames(30)
	car.set_shift_range(TireChassisPrototype.ShiftRange.D)
	car.prime_running_speed_mps(80.0 / 3.6)
	car.set_drive_controls(0.0, 0.0, 0.0)
	await _step_frames(10)
	var eb_torque_d := float(car.get_powertrain_telemetry().get("total_wheel_torque_nm", 0.0))
	await _step_frames(300)
	var end_d_kmh := car.get_forward_speed_mps() * 3.6

	car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, -900.0)))
	await _step_frames(30)
	car.set_shift_range(TireChassisPrototype.ShiftRange.N)
	car.prime_running_speed_mps(80.0 / 3.6)
	car.set_drive_controls(0.0, 0.0, 0.0)
	await _step_frames(310)
	var end_n_kmh := car.get_forward_speed_mps() * 3.6

	_assert_true(eb_torque_d < -25.0 and end_d_kmh < end_n_kmh - 1.5,
		"D3.2 80 km/h closed-throttle D engine brake decelerates more than N coast",
		"eb_T=%.1fNm end_D=%.2fkm/h vs end_N=%.2fkm/h" % [eb_torque_d, end_d_kmh, end_n_kmh])
	await _cleanup_node(world)


## -----------------------------------------------------------------------------
## D4: 自然クリープ（D/R）・P/N 空ぶかし・N 空ぶかしクランクエネルギー収支
## -----------------------------------------------------------------------------
func _test_d4_creep_and_neutral_rev_energy(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs, p_specs: PowertrainDrivetrainSpecs) -> void:
	print("\n--- D4: Natural Creep (D/R) & Neutral Free-Rev Energy Closure ---")
	var world := _make_world()
	var car := _spawn_pt_car(world, c_specs, t_specs, p_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 0.0)))
	await _step_frames(60)
	car.set_engine_running(true)
	car.set_parking_brake_engaged(false)
	car.set_drive_controls(0.0, 0.0, 0.0)

	# D 自然クリープ 4 秒
	car.set_shift_range(TireChassisPrototype.ShiftRange.D)
	car.reset_odometer()
	await _step_frames(240)
	var d_creep_kmh := car.get_forward_speed_mps() * 3.6
	var d_creep_odo := car.get_odometer_m()
	var d_creep_rpm := car.get_engine_rpm()
	_assert_true(d_creep_kmh > 1.5 and d_creep_kmh < 10.0 and d_creep_odo > 1.0 and absf(d_creep_rpm - 750.0) < 40.0,
		"D4.1 Natural D creep moves gently forward at idle RPM with odometer tracking",
		"v=%.2fkm/h odo=%.3fm rpm=%.1f" % [d_creep_kmh, d_creep_odo, d_creep_rpm])

	# R 自然クリープ 4 秒
	car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 0.0)))
	await _step_frames(30)
	car.set_shift_range(TireChassisPrototype.ShiftRange.R)
	await _step_frames(240)
	var r_creep_kmh := car.get_forward_speed_mps() * 3.6
	_assert_true(r_creep_kmh < -1.0 and r_creep_kmh > -9.0, "D4.2 Natural R creep moves gently backward", "v=%.2fkm/h" % r_creep_kmh)

	# N 空ぶかし: 先に N にしてから停止配置→輪軸トルク 0・移動ゼロ・クランクエネルギー収支厳密一致
	car.set_shift_range(TireChassisPrototype.ShiftRange.N)
	car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 0.0)))
	await _step_frames(60)
	car.reset_energy_budget()
	var p0 := car.global_position
	car.set_drive_controls(1.0, 0.0, 0.0)
	await _step_frames(90)
	var rev_rpm := car.get_engine_rpm()
	var rev_wheel_t := float(car.get_powertrain_telemetry().get("total_wheel_torque_nm", 99.0))
	var rev_disp := car.global_position.distance_to(p0)
	var eb := car.get_energy_budget_summary()
	var net_eng_work := float(eb["engine_input_j"]) - float(eb["engine_braking_loss_j"])
	var dk_crank := float(eb["delta_crank_kinetic_j"])
	var rev_err_j := absf(net_eng_work - dk_crank)
	_assert_true(rev_rpm > 6400.0 and absf(rev_wheel_t) < 1e-4 and rev_disp < 0.005,
		"D4.3 Neutral free-rev reaches redline with zero wheel torque & zero movement",
		"rpm=%.0f T=%.4f disp=%.5fm" % [rev_rpm, rev_wheel_t, rev_disp])
	_assert_true(rev_err_j < 1.0 and dk_crank > 3000.0,
		"D4.4 Neutral free-rev energy budget closes strictly with crank KE (0.5*I_e*omega^2)",
		"net_work=%.2fJ dK_crank=%.2fJ err=%.4fJ" % [net_eng_work, dk_crank, rev_err_j])
	await _cleanup_node(world)


## -----------------------------------------------------------------------------
## D5: FF / FR / 4WD 駆動輪トルク配分・総和一致・AWD 全輪浮上整合
## -----------------------------------------------------------------------------
func _test_d5_drivetrain_distribution_and_airborne(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs, p_specs: PowertrainDrivetrainSpecs) -> void:
	print("\n--- D5: FWD / RWD / AWD Torque Distribution & Airborne Substep Consistency ---")
	var world := _make_world()
	var car := _spawn_pt_car(world, c_specs, t_specs, p_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 0.0)))
	await _step_frames(40)
	car.set_engine_running(true)
	car.set_shift_range(TireChassisPrototype.ShiftRange.D)
	car.set_drive_controls(0.5, 0.0, 0.0)

	for cfg in [
		{"name": "FWD", "lay": PowertrainDrivetrainSpecs.DrivetrainType.FWD, "f_ratio": 1.0},
		{"name": "RWD", "lay": PowertrainDrivetrainSpecs.DrivetrainType.RWD, "f_ratio": 0.0},
		{"name": "AWD", "lay": PowertrainDrivetrainSpecs.DrivetrainType.AWD, "f_ratio": 0.45},
	]:
		car.set_drivetrain_layout_override(int(cfg["lay"]))
		await _step_frames(15)
		var wt: PackedFloat32Array = car.get_wheel_drive_torques_nm()
		var tot: float = float(car.get_powertrain_telemetry().get("total_wheel_torque_nm", 0.0))
		var sum_wt: float = wt[0] + wt[1] + wt[2] + wt[3]
		var f_share: float = (wt[0] + wt[1]) / maxf(absf(sum_wt), 1e-4)
		_assert_true(tot > 50.0 and absf(sum_wt - tot) < 1e-3 and absf(f_share - float(cfg["f_ratio"])) < 0.01,
			"D5.%s Torque sum == total & front share matches layout" % str(cfg["name"]),
			"tot=%.1f sum=%.1f f_share=%.3f" % [tot, sum_wt, f_share])

	# AWD 上書き＋全輪浮上（substeps=4）で角運動量増分が過大（2倍）にならないこと
	car.suspension_substeps = 4
	car.set_drivetrain_layout_override(PowertrainDrivetrainSpecs.DrivetrainType.AWD)
	car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 10.0, 0.0)))
	await _step_frames(3)
	car.set_drive_controls(0.4, 0.0, 0.0)
	await _step_frames(10)
	var fl_w := car.get_wheel(0).angular_velocity_rad_s
	var rl_w := car.get_wheel(2).angular_velocity_rad_s
	var f_w_ratio := fl_w / maxf(fl_w + rl_w, 1e-4)
	_assert_near(f_w_ratio, 0.45, 0.03, "D5.AWD Airborne sub=4 wheel spin ratio matches 45:55 AWD split")
	await _cleanup_node(world)


## -----------------------------------------------------------------------------
## D6: 空力抵抗 F_aero 検証＆転がり抵抗二重計上なし証明
## -----------------------------------------------------------------------------
func _test_d6_aero_and_no_double_rolling(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs, p_specs: PowertrainDrivetrainSpecs, g: float) -> void:
	print("\n--- D6: Aero Drag Formula & Zero Double-Counting of Rolling Resistance ---")
	var world := _make_world()
	var car := _spawn_pt_car(world, c_specs, t_specs, p_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, -900.0)))
	await _step_frames(40)
	car.set_engine_running(false)
	car.set_shift_range(TireChassisPrototype.ShiftRange.N)
	car.set_drive_controls(0.0, 0.0, 0.0)

	# 100 km/h 空力抵抗の理論式照合
	var v100 := 100.0 / 3.6
	car.prime_running_speed_mps(v100)
	await _step_frames(2)
	var act_aero := car.get_aero_drag_force_n()
	var cur_v := car.get_speed_mps()
	var exp_aero := 0.5 * p_specs.air_density_kg_per_m3 * p_specs.drag_coeff_cd * p_specs.frontal_area_m2 * cur_v * cur_v
	_assert_near(act_aero, exp_aero, 1.5, "D6.1 Aero drag matches 0.5*rho*Cd*A*v^2 at 100 km/h", " N")

	# aero OFF の N レンジ惰行減速度 == 純粋に C_rr * g のみ（転がり抵抗二重計上ゼロの直接証明）
	car.aero_drag_enabled = false
	car.prime_running_speed_mps(20.0)
	await _step_frames(5)
	var v_a := car.get_forward_speed_mps()
	await _step_frames(120) # 2.0 秒
	var v_b := car.get_forward_speed_mps()
	var meas_decel := (v_a - v_b) / 2.0
	var exp_rr_decel := t_specs.rolling_resistance_coeff * g # 0.012 * 9.8 = 0.1176 m/s^2
	_assert_near(meas_decel, exp_rr_decel, exp_rr_decel * 0.05, "D6.2 Aero-OFF N-coast decel equals C_rr*g only (zero double rolling resistance)", " m/s^2")
	await _cleanup_node(world)


## -----------------------------------------------------------------------------
## D7: 横滑り中水平速度基準 P 拒否・PB/FB/P 独立性・ブレーキランプ・微速オドメーター
## -----------------------------------------------------------------------------
func _test_d7_park_interlock_holds_and_odometer(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs, p_specs: PowertrainDrivetrainSpecs) -> void:
	print("\n--- D7: Lateral-Slide Park Rejection, Independent Holds & Slow Odometer ---")
	var world := _make_world()
	var car := _spawn_pt_car(world, c_specs, t_specs, p_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 0.0)))
	await _step_frames(40)
	car.set_engine_running(true)
	car.set_shift_range(TireChassisPrototype.ShiftRange.D)
	await _step_frames(5)

	# 真横滑り（fwd=0.0, lat=2.0 m/s）で try_set_shift_range(P) および force_shift_range(P) 双方拒否
	car.linear_velocity = Vector3(2.0, 0.0, 0.0)
	var r_try := car.try_set_shift_range(TireChassisPrototype.ShiftRange.P)
	var r_force := car.force_shift_range(TireChassisPrototype.ShiftRange.P)
	_assert_true(not bool(r_try["ok"]) and not bool(r_force["ok"]) and car.was_last_park_shift_rejected() and car.get_shift_range() == TireChassisPrototype.ShiftRange.D,
		"D7.1 Pure lateral slide (fwd=0, horiz=2.0m/s) rejects P shift on both try & force APIs")

	# 上り坂 +5.71° で P単独 / PB単独+Dクリープ / FB単独+Dクリープ の独立保持＆ランプ＆オド 0
	var up_xf := Transform3D(Basis(Vector3.RIGHT, -RAMP_ANGLE_RAD), Vector3(300.0, 5.01, 0.0))
	for m in [
		{"id": "Up_P",  "sh": TireChassisPrototype.ShiftRange.P, "pb": false, "fb": 0.0, "light": false},
		{"id": "Up_PB", "sh": TireChassisPrototype.ShiftRange.D, "pb": true,  "fb": 0.0, "light": false},
		{"id": "Up_FB", "sh": TireChassisPrototype.ShiftRange.D, "pb": false, "fb": 0.6, "light": true},
	]:
		car.teleport_to(up_xf)
		await _step_frames(5)
		car.set_engine_running(true)
		car.set_shift_range(int(m["sh"]))
		car.set_parking_brake_engaged(bool(m["pb"]))
		car.set_drive_controls(0.0, float(m["fb"]), 0.0)
		await _step_frames(60)
		car.reset_odometer()
		var p0 := car.global_position
		await _step_frames(300) # 5 秒
		var disp_mm := car.global_position.distance_to(p0) * 1000.0
		_assert_true(disp_mm < 5.0 and car.get_odometer_m() == 0.0 and car.is_brake_light_on() == bool(m["light"]) and not car.freeze,
			"D7.%s Uphill independent hold + brake light + zero odometer" % str(m["id"]),
			"disp=%.4fmm odo=%.6fm light=%s" % [disp_mm, car.get_odometer_m(), str(car.is_brake_light_on())])

	# 微速 2.0 km/h オドメーター維持
	car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 0.0)))
	await _step_frames(30)
	car.set_parking_brake_engaged(false)
	car.set_drive_controls(0.0, 0.0, 0.0)
	car.set_shift_range(TireChassisPrototype.ShiftRange.D)
	car.set_cruise_target_speed_mps(2.0 / 3.6)
	await _step_frames(90)
	car.reset_odometer()
	var ps0 := car.get_com_world_position()
	await _step_frames(300)
	var act_d := Vector2(car.get_com_world_position().x - ps0.x, car.get_com_world_position().z - ps0.z).length()
	var odo_d := car.get_odometer_m()
	var odo_err := absf(odo_d - act_d) / maxf(act_d, 0.01) * 100.0
	_assert_true(act_d > 1.5 and odo_err < 2.0, "D7.Odo Slow 2.0 km/h odometer preserved (<2%%)", "act=%.4fm odo=%.4fm err=%.3f%%" % [act_d, odo_d, odo_err])
	await _cleanup_node(world)


## -----------------------------------------------------------------------------
## D8: 同一旋回半径＆同一横加速度での新（Phase 8-D）vs 旧（v0.0.7）直接比較
## -----------------------------------------------------------------------------
func _test_d8_same_radius_same_latg_vs_v007(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs, p_specs: PowertrainDrivetrainSpecs) -> void:
	print("\n--- D8: Same-Radius & Same-LatG Cornering Comparison (Phase 8-D vs v0.0.7) ---")
	# ターゲット定常円: R = 45 m, v = 16.0 m/s (57.6 km/h) -> 目標横G a_y = v^2 / (R * g) = 0.580 G
	var target_v: float = 16.0
	var target_r: float = 45.0
	var target_yaw: float = target_v / target_r # 0.3556 rad/s

	# (a) Phase 8-D 新物理
	var world_new := _make_world()
	var car_new := _spawn_pt_car(world_new, c_specs, t_specs, p_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 0.0)))
	await _step_frames(40)
	car_new.set_engine_running(true)
	car_new.set_shift_range(TireChassisPrototype.ShiftRange.D)
	car_new.prime_running_speed_mps(target_v)
	car_new.set_cruise_target_speed_mps(target_v)
	var steer_cmd_new: float = 0.70
	var sum_v_new := 0.0
	var sum_ay_new := 0.0
	var sum_r_new := 0.0
	var sum_roll_new := 0.0
	var sum_outer_droop_new := 0.0
	var sum_rpm_new := 0.0
	var n_new := 0
	for f in range(360): # 6 秒（前半 3 秒で同一半径へフィードバック収束、後半 3 秒を集計）
		var yr := absf(car_new.get_yaw_rate_rad_s())
		steer_cmd_new = clampf(steer_cmd_new + (target_yaw - yr) * 0.08, 0.05, 1.0)
		car_new.set_steer_input(steer_cmd_new)
		await physics_frame
		if f >= 180:
			var vf := car_new.get_forward_speed_mps()
			var y_abs := maxf(absf(car_new.get_yaw_rate_rad_s()), 0.01)
			sum_v_new += vf
			sum_ay_new += (vf * y_abs) / 9.8
			sum_r_new += vf / y_abs
			sum_roll_new += absf(car_new.get_roll_angle_deg())
			# 左旋回なので外輪は右側 (FR=1)
			sum_outer_droop_new += car_new.get_wheel(1).droop_travel_m * 1000.0
			sum_rpm_new += car_new.get_engine_rpm()
			n_new += 1
	var new_v := sum_v_new / float(n_new)
	var new_ay := sum_ay_new / float(n_new)
	var new_r := sum_r_new / float(n_new)
	var new_roll := sum_roll_new / float(n_new)
	var new_outer_mm := sum_outer_droop_new / float(n_new)
	var new_rpm := sum_rpm_new / float(n_new)
	var new_gear := car_new.get_current_gear()
	await _cleanup_node(world_new)

	# (b) v0.0.7 旧物理 (compact_car.tscn) を同一半径・同一横G で計測
	var world_old := _make_world()
	var old_packed := load(V007_CAR_SCENE_PATH) as PackedScene
	var old_car := old_packed.instantiate() as LegacyVehicleControllerV007
	old_car.position = Vector3(0.0, 0.05, 0.0)
	world_old.add_child(old_car)
	await _step_frames(40)
	old_car.set_external_input(0.0, 1.0, 0.0, false)
	old_car.try_start_engine()
	await _step_frames(60)
	old_car.request_shift_position(TransmissionBase.ShiftPosition.D)
	await _step_frames(5)
	old_car.linear_velocity = Vector3(0.0, 0.0, target_v)
	var steer_cmd_old: float = 0.25
	var sum_v_old := 0.0
	var sum_ay_old := 0.0
	var sum_r_old := 0.0
	var sum_roll_old := 0.0
	var sum_rpm_old := 0.0
	var n_old := 0
	for f in range(360):
		var vf := old_car.linear_velocity.dot(old_car.global_transform.basis.z.normalized())
		var yr := absf(old_car.angular_velocity.y)
		var th_old := clampf((target_v - vf) * 0.45 + 0.25, 0.0, 1.0)
		steer_cmd_old = clampf(steer_cmd_old + (target_yaw - yr) * 0.05, 0.02, 0.8)
		old_car.set_external_input(th_old, 0.0, steer_cmd_old, false)
		await physics_frame
		if f >= 180:
			var vf2 := old_car.linear_velocity.dot(old_car.global_transform.basis.z.normalized())
			var y2 := maxf(absf(old_car.angular_velocity.y), 0.01)
			sum_v_old += vf2
			sum_ay_old += (vf2 * y2) / 9.8
			sum_r_old += vf2 / y2
			var right_old := old_car.global_transform.basis.x.normalized()
			sum_roll_old += absf(rad_to_deg(asin(clampf(right_old.dot(Vector3.UP), -1.0, 1.0))))
			sum_rpm_old += old_car.get_engine_rpm()
			n_old += 1
	var old_v := sum_v_old / float(n_old)
	var old_ay := sum_ay_old / float(n_old)
	var old_r := sum_r_old / float(n_old)
	var old_roll := sum_roll_old / float(n_old)
	var old_rpm := sum_rpm_old / float(n_old)
	await _cleanup_node(world_old)

	_assert_true(absf(new_r - old_r) < 5.0 and absf(new_ay - old_ay) < 0.08,
		"D8.1 Matched cornering radius & lateral G between Phase 8-D and v0.0.7",
		"R: new=%.1fm old=%.1fm | latG: new=%.3fG old=%.3fG" % [new_r, old_r, new_ay, old_ay])
	_assert_true(new_roll > old_roll * 2.0 and new_roll >= 2.2 and new_roll <= 4.5,
		"D8.2 At same R & same latG, Phase 8-D produces realistic suspension roll (>2x v0.0.7)",
		"roll: new=%.2fdeg (outerFR=%.1fmm) vs old=%.2fdeg" % [new_roll, new_outer_mm, old_roll])
	print("  [COMPARE D8 Same-R/LatG] Phase8-D: v=%.1fkm/h R=%.1fm ay=%.3fG roll=%.2fdeg FR_droop=%.1fmm D%d %.0frpm | v0.0.7: v=%.1fkm/h R=%.1fm ay=%.3fG roll=%.2fdeg %.0frpm" % [
		new_v * 3.6, new_r, new_ay, new_roll, new_outer_mm, new_gear, new_rpm,
		old_v * 3.6, old_r, old_ay, old_roll, old_rpm
	])


## -----------------------------------------------------------------------------
## D9: 質量・前後配分定義整合＆隔離試作シーンロード・動的ライト 0・60/120/240 Hz 安定性
## -----------------------------------------------------------------------------
func _test_d9_mass_scene_and_timesteps(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs, p_specs: PowertrainDrivetrainSpecs) -> void:
	print("\n--- D9: Mass Definition, Prototype Scene & 60/120/240 Hz Stability ---")
	var packed := load(PROTOTYPE_SCENE_PATH) as PackedScene
	_assert_true(packed != null, "D9.1 Load phase8d_powertrain_prototype.tscn")
	if packed == null:
		return
	var scene := packed.instantiate()
	root.add_child(scene)
	var car := scene.get_node_or_null("PowertrainChassisPrototype") as PowertrainChassisPrototype
	_assert_true(car != null, "D9.2 PowertrainChassisPrototype exists in prototype scene")
	if car == null:
		await _cleanup_node(scene)
		return

	# 初期化直後（1 物理フレーム前）のテレメトリ即時同期確認
	var init_pt := car.get_powertrain_telemetry()
	_assert_true(not bool(init_pt.get("park_lock_engaged", true)) and float(init_pt.get("engine_rpm", 0.0)) >= 700.0,
		"D9.3 Powertrain telemetry synchronized immediately after _ready (D, engine ON)",
		"park_lock=%s rpm=%.1f" % [str(init_pt.get("park_lock_engaged")), float(init_pt.get("engine_rpm", 0.0))])

	# 1G 静止状態（P レンジ停車）で静荷重配分を計測
	car.set_shift_range(TireChassisPrototype.ShiftRange.P)
	await _step_frames(120)
	var md := car.get_mass_distribution_summary()
	_assert_true(
		absf(float(md["sprung_mass_kg"]) + float(md["unsprung_mass_kg"]) - float(md["total_mass_kg"])) < 0.01
		and absf(float(md["sprung_front_weight_fraction"]) - 0.60) < 0.002
		and absf(float(md["total_static_front_weight_fraction"]) - float(md["measured_front_load_fraction"])) < 0.01,
		"D9.4 Mass & front/rear distribution definitions match measured loads",
		"ms=%.0f mu=%.0f tot=%.0f F_sprung=%.3f F_tot=%.3f F_meas=%.3f" % [
			float(md["sprung_mass_kg"]), float(md["unsprung_mass_kg"]), float(md["total_mass_kg"]),
			float(md["sprung_front_weight_fraction"]), float(md["total_static_front_weight_fraction"]), float(md["measured_front_load_fraction"])
		]
	)

	var spot_omni := 0
	var shadow_dir := 0
	for n in _collect_nodes(scene):
		if n is SpotLight3D or n is OmniLight3D:
			spot_omni += 1
		elif n is DirectionalLight3D and (n as DirectionalLight3D).shadow_enabled:
			shadow_dir += 1
	_assert_true(spot_omni == 0 and shadow_dir == 0, "D9.5 Prototype scene keeps 0 Spot/Omni lights and 0 shadows")
	await _cleanup_node(scene)

	# 60 / 120 / 240 Hz での 0-60 km/h 加速一貫性＆負荷計測
	var prev_tps := Engine.physics_ticks_per_second
	var t60_by_hz := {}
	for hz in [60, 120, 240]:
		Engine.physics_ticks_per_second = hz
		await physics_frame
		var w := _make_world()
		var c := _spawn_pt_car(w, c_specs, t_specs, p_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, -900.0)))
		await _step_frames(hz / 2)
		c.set_engine_running(true)
		c.set_shift_range(TireChassisPrototype.ShiftRange.D)
		c.reset_step_profile()
		c.set_drive_controls(1.0, 0.0, 0.0)
		var reached_s := -1.0
		for f in range(1, hz * 8 + 1):
			await physics_frame
			if reached_s < 0.0 and c.get_forward_speed_mps() * 3.6 >= 60.0:
				reached_s = float(f) / float(hz)
				break
		var prof := c.get_step_profile_summary()
		var avg_us := float(prof.get("avg_usec", 0.0))
		var ms_60f := avg_us * (float(hz) / 60.0) / 1000.0
		t60_by_hz[hz] = reached_s
		print("  [METRIC D9 %3dHz] 0-60=%.3fs | step=%.1fus => %.3fms/60Hz-frame" % [hz, reached_s, avg_us, ms_60f])
		await _cleanup_node(w)
	Engine.physics_ticks_per_second = prev_tps
	await physics_frame
	_assert_true(absf(float(t60_by_hz[60]) - float(t60_by_hz[240])) < 0.25 and absf(float(t60_by_hz[120]) - float(t60_by_hz[240])) < 0.15,
		"D9.6 0-60 km/h WOT acceleration consistent across 60/120/240 Hz",
		"60=%.3fs 120=%.3fs 240=%.3fs" % [float(t60_by_hz[60]), float(t60_by_hz[120]), float(t60_by_hz[240])])


func _collect_nodes(node: Node) -> Array[Node]:
	var out: Array[Node] = [node]
	for ch in node.get_children():
		out.append_array(_collect_nodes(ch))
	return out
