extends SceneTree
## Phase 8-C タイヤ物理・3 独立制動/静止保持・速度感応ステア 徹底自動検証テスト
##
## 実行方法:
##   godot --headless --path Game --script res://tests/phase8c_tire_dynamics_test.gd
##
## 検証項目:
##   C1: 前進・後退・低速・停止付近の符号と数値安定性・摩擦楕円・荷重依存 μ(F_z)
##   C2: 旋回性能＆自然なアンダーステア（40 / 60 / 100 km/h 速度維持・横G・ロール角・前>後スリップ角）
##   C3: 制動距離＆ノーズダイブ（60 / 100 km/h フル制動）・走行中 PB ON 自然減速＆解除再発進
##   C4: 3 独立静止保持マトリクス（freeze=false、平坦 / +5.71°上り / -5.71°下り、10s/30s/60s、
##       P単独・PB単独・FB単独・併用、Eng ON/OFF、D/Rクリープ、ブレーキランプ判定、FWD/RWD/AWD Pロック連動）
##   C5: 強外部衝撃（apply_central_impulse）物理滑り応答＆再静止 ＋ 微速走行（1.5/2.5 km/h）オドメーター精度
##   C6: 60 / 120 / 240 Hz 物理挙動＆計算負荷比較（制動・旋回・坂道保持・step avg/max usec・ms/frame）
##   C7: 隔離試作シーン（phase8c_tire_prototype.tscn）ロード・動的ライト 0・段差・データ駆動車種差

const PROTOTYPE_SCENE_PATH := "res://scenes/prototypes/phase8c_tire_prototype.tscn"
const CHASSIS_SPECS_PATH := "res://resources/vehicles/kaze_compact_chassis_specs.tres"
const TIRE_SPECS_PATH := "res://resources/vehicles/kaze_compact_tire_specs.tres"

const RAMP_ANGLE_RAD := 0.09966865 # atan(0.1) ≈ 5.71059 deg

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
	var detail := "actual=%.5f%s expected=%.5f%s diff=%.5f%s (tol=%.5f%s)" % [
		actual, unit, expected, unit, diff, unit, tol, unit
	]
	_assert_true(diff <= tol, label, detail)


func _assert_range(actual: float, lo: float, hi: float, label: String, unit: String = "") -> void:
	var detail := "actual=%.5f%s range=[%.5f, %.5f]%s" % [actual, unit, lo, hi, unit]
	_assert_true(actual >= lo and actual <= hi, label, detail)


func _step_frames(n: int) -> void:
	for _i in range(n):
		await physics_frame


func _cleanup_node(node: Node) -> void:
	if node != null and is_instance_valid(node):
		node.queue_free()
	await physics_frame
	await physics_frame


func _make_test_world() -> Node3D:
	var world := Node3D.new()
	world.name = "Phase8CTestWorld"

	# 広域平坦路 (1200 x 1200 m, y = 0)
	var flat := StaticBody3D.new()
	flat.name = "FlatGround"
	flat.position = Vector3(0.0, -1.0, 0.0)
	var flat_shape := CollisionShape3D.new()
	var flat_box := BoxShape3D.new()
	flat_box.size = Vector3(1200.0, 2.0, 1200.0)
	flat_shape.shape = flat_box
	flat.add_child(flat_shape)
	world.add_child(flat)

	# +5.71° 上り坂 (+Z 向きが上り, x = +200, z = 0, 上面中心 y = 5.0)
	# Basis(RIGHT, -theta): local +Z が +Y へ傾く（上り）
	var uphill := StaticBody3D.new()
	uphill.name = "UphillSlope"
	var up_basis := Basis(Vector3.RIGHT, -RAMP_ANGLE_RAD)
	uphill.transform = Transform3D(up_basis, Vector3(200.0, 5.0, 0.0) - up_basis.y * 0.5)
	var up_shape := CollisionShape3D.new()
	var up_box := BoxShape3D.new()
	up_box.size = Vector3(24.0, 1.0, 60.0)
	up_shape.shape = up_box
	uphill.add_child(up_shape)
	world.add_child(uphill)

	# -5.71° 下り坂 (+Z 向きが下り, x = -200, z = 0, 上面中心 y = 5.0)
	# Basis(RIGHT, +theta): local +Z が -Y へ傾く（下り）
	var downhill := StaticBody3D.new()
	downhill.name = "DownhillSlope"
	var dn_basis := Basis(Vector3.RIGHT, RAMP_ANGLE_RAD)
	downhill.transform = Transform3D(dn_basis, Vector3(-200.0, 5.0, 0.0) - dn_basis.y * 0.5)
	var dn_shape := CollisionShape3D.new()
	var dn_box := BoxShape3D.new()
	dn_box.size = Vector3(24.0, 1.0, 60.0)
	dn_shape.shape = dn_box
	downhill.add_child(dn_shape)
	world.add_child(downhill)

	root.add_child(world)
	return world


func _spawn_vehicle(
	world: Node3D,
	c_specs: ChassisSuspensionSpecs,
	t_specs: TireDynamicsSpecs,
	xform: Transform3D
) -> TireChassisPrototype:
	var car := TireChassisPrototype.new()
	car.name = "TestTireCar"
	car.chassis_specs = c_specs.duplicate(true) as ChassisSuspensionSpecs
	car.tire_specs = t_specs.duplicate(true) as TireDynamicsSpecs
	car.build_debug_visuals = true
	car.initial_shift_range = TireChassisPrototype.ShiftRange.P
	car.initial_engine_running = false
	car.initial_parking_brake_engaged = false
	car.transform = xform
	world.add_child(car)
	return car


func _get_terrain_xform(terrain: String) -> Transform3D:
	match terrain:
		"uphill":
			return Transform3D(Basis(Vector3.RIGHT, -RAMP_ANGLE_RAD), Vector3(200.0, 5.01, 0.0))
		"downhill":
			return Transform3D(Basis(Vector3.RIGHT, RAMP_ANGLE_RAD), Vector3(-200.0, 5.01, 0.0))
		_:
			return Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 0.0))


func _run_all_tests() -> void:
	print("=== Phase 8-C Tire Dynamics, Independent Holds & Steering Verification ===")
	var orig_tps: int = Engine.physics_ticks_per_second
	var g: float = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	print("Physics default_gravity=%.4f m/s^2, initial physics_ticks_per_second=%d Hz" % [g, orig_tps])

	var c_specs := load(CHASSIS_SPECS_PATH) as ChassisSuspensionSpecs
	var t_specs := load(TIRE_SPECS_PATH) as TireDynamicsSpecs
	_assert_true(c_specs != null and t_specs != null, "C0.1 Load chassis & tire .tres resources")
	if c_specs == null or t_specs == null:
		_finish_and_quit(orig_tps)
		return

	await _test_c1_signs_stability_and_friction(c_specs, t_specs)
	await _test_c2_cornering_understeer_and_roll(c_specs, t_specs)
	await _test_c3_braking_and_moving_pb(c_specs, t_specs, g)
	await _test_c4_independent_hold_matrix(c_specs, t_specs)
	await _test_c5_strong_impulse_and_slow_odometer(c_specs, t_specs)
	await _test_c6_timestep_behavior_and_profiling(c_specs, t_specs, g)
	await _test_c7_prototype_scene_and_variety(c_specs, t_specs, g)
	await _test_c8_codex_review_regressions(c_specs, t_specs)

	_finish_and_quit(orig_tps)


func _finish_and_quit(orig_tps: int) -> void:
	Engine.physics_ticks_per_second = orig_tps
	print("=== Phase 8-C Verification Summary: PASS=%d FAIL=%d ===" % [_pass_count, _fail_count])
	if _fail_count > 0:
		for msg in _failed_messages:
			printerr("  ", msg)
	quit(0 if _fail_count == 0 else 1)


## -----------------------------------------------------------------------------
## C1: 前進・後退・低速・停止付近の符号と数値安定性・摩擦楕円・荷重依存 μ(F_z)
## -----------------------------------------------------------------------------
func _test_c1_signs_stability_and_friction(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs) -> void:
	print("\n--- C1: Longitudinal/Lateral Signs, Low-Speed Stability, Friction Ellipse & Load-Dependent mu ---")
	var world := _make_test_world()
	var car := _spawn_vehicle(world, c_specs, t_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.02, 0.0)))
	await _step_frames(90)

	# C1.1: 荷重依存 μ(F_z) 検証（前輪 ~3000N vs 後輪 ~2050N で前輪の方が μ がわずかに低い）
	var mu_fl: float = float(car.get_tire_telemetry(0).get("mu_long", 0.0))
	var mu_rl: float = float(car.get_tire_telemetry(2).get("mu_long", 0.0))
	_assert_true(mu_fl > 0.85 and mu_rl > mu_fl and mu_rl < 1.0, "C1.1 Load-dependent mu(F_z): heavier front wheel has lower mu than lighter rear wheel", "mu_FL=%.4f mu_RL=%.4f" % [mu_fl, mu_rl])

	# C1.2: D レンジ前進加速（+Z 方向・車輪角速度 > 0・NaN 0）
	car.set_engine_running(true)
	car.set_parking_brake_engaged(false)
	car.set_shift_range(TireChassisPrototype.ShiftRange.D)
	car.set_drive_controls(0.6, 0.0, 0.0)
	var max_util_c1: float = 0.0
	var any_nan: bool = false
	for _i in range(120): # 2 秒
		await physics_frame
		if not is_finite(car.global_position.z) or not is_finite(car.linear_velocity.z):
			any_nan = true
		for i in range(4):
			var u: float = float(car.get_tire_telemetry(i).get("friction_utilization", 0.0))
			max_util_c1 = maxf(max_util_c1, u)
	var fwd_spd: float = car.get_forward_speed_mps()
	var fl_omega: float = car.get_wheel(0).angular_velocity_rad_s
	_assert_true(not any_nan and fwd_spd > 4.0 and fl_omega > 12.0, "C1.2 Forward acceleration (+Z velocity, positive wheel omega, no NaN)", "v=%.2fm/s omega=%.2frad/s" % [fwd_spd, fl_omega])

	# C1.3: 複合スリップ（急制動 + 急操舵）でも摩擦楕円制約 <= 1.0 厳守
	car.set_drive_controls(0.0, 1.0, 1.0)
	for _i in range(90):
		await physics_frame
		for i in range(4):
			var u: float = float(car.get_tire_telemetry(i).get("friction_utilization", 0.0))
			max_util_c1 = maxf(max_util_c1, u)
	_assert_true(max_util_c1 <= 1.0001, "C1.3 Combined braking + steering stays strictly inside friction ellipse", "max_util=%.6f" % max_util_c1)

	# C1.4: R レンジ後退加速（-Z 方向・車輪角速度 < 0）
	car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.02, 0.0)))
	await _step_frames(60)
	car.set_shift_range(TireChassisPrototype.ShiftRange.R)
	car.set_drive_controls(0.5, 0.0, 0.0)
	await _step_frames(120)
	var rev_spd: float = car.get_forward_speed_mps()
	var fl_omega_rev: float = car.get_wheel(0).angular_velocity_rad_s
	_assert_true(rev_spd < -3.0 and fl_omega_rev < -8.0, "C1.4 Reverse acceleration (-Z velocity, negative wheel omega)", "v=%.2fm/s omega=%.2frad/s" % [rev_spd, fl_omega_rev])

	# C1.5: 低速フリーコースト停止付近で低速振動・エネルギー異常増加なし（N レンジ・ブレーキなし）
	car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.02, 0.0)))
	await _step_frames(60)
	car.set_shift_range(TireChassisPrototype.ShiftRange.N)
	car.set_drive_controls(0.0, 0.0, 0.0)
	car.linear_velocity = Vector3(0.0, 0.0, 0.6)
	await physics_frame
	var e_coast_init: float = float(car.get_mechanical_energy_summary()["total_energy_j"])
	var max_e_coast: float = e_coast_init
	for _i in range(900): # 15 秒で転がり抵抗（低速域指数減衰 τ≈4.25s）により自然停止
		await physics_frame
		var e_now: float = float(car.get_mechanical_energy_summary()["total_energy_j"])
		max_e_coast = maxf(max_e_coast, e_now)
	var coast_end_spd: float = car.get_speed_mps()
	var e_coast_end: float = float(car.get_mechanical_energy_summary()["total_energy_j"])
	_assert_true(
		coast_end_spd < 0.03 and max_e_coast <= e_coast_init + 5.0 and e_coast_end < e_coast_init,
		"C1.5 Low-speed coast to stop has zero jitter and no energy injection",
		"end_v=%.5fm/s E=%.2f->%.2fJ (max=%.2fJ)" % [coast_end_spd, e_coast_init, e_coast_end, max_e_coast]
	)
	await _cleanup_node(world)


## -----------------------------------------------------------------------------
## C2: 旋回性能＆自然なアンダーステア（40 / 60 / 100 km/h）
## -----------------------------------------------------------------------------
func _test_c2_cornering_understeer_and_roll(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs) -> void:
	print("\n--- C2: Cornering Speed Retention, Natural Understeer & Roll (40 / 60 / 100 km/h) ---")
	var test_speeds_kmh: Array[float] = [40.0, 60.0, 100.0]
	for spd_kmh in test_speeds_kmh:
		var world := _make_test_world()
		var car := _spawn_vehicle(world, c_specs, t_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, -350.0)))
		await _step_frames(60)
		var v_target: float = spd_kmh / 3.6
		car.set_engine_running(true)
		car.set_parking_brake_engaged(false)
		car.set_shift_range(TireChassisPrototype.ShiftRange.D)
		car.set_cruise_target_speed_mps(v_target)
		car.linear_velocity = Vector3(0.0, 0.0, v_target)
		for i in range(4):
			var tm := car.get_tire_model(i)
			if tm != null:
				tm.angular_velocity_rad_s = v_target / c_specs.wheel_radius_m
		await _step_frames(30)

		# フル左操舵 (+1.0) を 4.0 秒維持
		car.set_steer_input(1.0)
		var max_roll_deg: float = 0.0
		var max_util: float = 0.0
		var sum_lat_g: float = 0.0
		var sum_roll: float = 0.0
		var sum_slip_f: float = 0.0
		var sum_slip_r: float = 0.0
		var sum_spd: float = 0.0
		var samples: int = 0
		var ack_valid: bool = true

		for f in range(240):
			await physics_frame
			var roll_abs: float = absf(car.get_roll_angle_deg())
			max_roll_deg = maxf(max_roll_deg, roll_abs)
			for i in range(4):
				max_util = maxf(max_util, float(car.get_tire_telemetry(i).get("friction_utilization", 0.0)))
			if f >= 120: # 後半 2 秒の定常旋回区間を集計
				var v_fwd: float = car.get_forward_speed_mps()
				var yaw_r: float = car.get_yaw_rate_rad_s()
				sum_lat_g += absf(v_fwd * yaw_r) / 9.8
				sum_roll += roll_abs
				sum_spd += car.get_speed_mps()
				var sf_l: float = absf(rad_to_deg(float(car.get_tire_telemetry(0).get("slip_angle_rad", 0.0))))
				var sf_r: float = absf(rad_to_deg(float(car.get_tire_telemetry(1).get("slip_angle_rad", 0.0))))
				var sr_l: float = absf(rad_to_deg(float(car.get_tire_telemetry(2).get("slip_angle_rad", 0.0))))
				var sr_r: float = absf(rad_to_deg(float(car.get_tire_telemetry(3).get("slip_angle_rad", 0.0))))
				sum_slip_f += 0.5 * (sf_l + sf_r)
				sum_slip_r += 0.5 * (sr_l + sr_r)
				var st_ang: Vector2 = car.get_front_wheel_steer_angles_rad()
				if not (st_ang.x > st_ang.y and st_ang.y > 0.0):
					ack_valid = false
				samples += 1

		var avg_spd_kmh: float = (sum_spd / float(samples)) * 3.6
		var retention_pct: float = (avg_spd_kmh / spd_kmh) * 100.0
		var avg_lat_g: float = sum_lat_g / float(samples)
		var avg_roll: float = sum_roll / float(samples)
		var avg_slip_f: float = sum_slip_f / float(samples)
		var avg_slip_r: float = sum_slip_r / float(samples)
		var steer_center_deg: float = rad_to_deg(car.get_current_center_steer_rad())
		var grounded: int = car.get_grounded_wheel_count()

		_assert_true(retention_pct >= 90.0 and retention_pct <= 105.0, "C2.%d Speed retention at %.0f km/h full steer (>=90%%)" % [int(spd_kmh), spd_kmh], "avg=%.2fkm/h (%.1f%%)" % [avg_spd_kmh, retention_pct])
		_assert_true(avg_slip_f > avg_slip_r and avg_slip_r > 1.0 and avg_slip_r < 12.0, "C2.%d Natural FF understeer (slip_F > slip_R, no spinout) at %.0f km/h" % [int(spd_kmh), spd_kmh], "slipF=%.2fdeg slipR=%.2fdeg" % [avg_slip_f, avg_slip_r])
		_assert_true(avg_roll >= 1.8 and max_roll_deg < 10.0 and grounded == 4, "C2.%d Realistic cornering roll without rollover at %.0f km/h" % [int(spd_kmh), spd_kmh], "roll=%.2fdeg (max=%.2fdeg) latG=%.3fG gnd=%d" % [avg_roll, max_roll_deg, avg_lat_g, grounded])
		_assert_true(ack_valid and max_util <= 1.0001, "C2.%d Ackermann geometry & friction ellipse valid at %.0f km/h" % [int(spd_kmh), spd_kmh], "steer=%.2fdeg max_util=%.5f" % [steer_center_deg, max_util])
		print("  [METRIC C2 %.0fkm/h] avg_spd=%.2fkm/h (%.1f%%) | steer=%.2fdeg | latG=%.3fG | roll=%.2fdeg | slipF=%.2fdeg > slipR=%.2fdeg | util=%.4f" % [
			spd_kmh, avg_spd_kmh, retention_pct, steer_center_deg, avg_lat_g, avg_roll, avg_slip_f, avg_slip_r, max_util
		])
		await _cleanup_node(world)


## -----------------------------------------------------------------------------
## C3: 制動距離＆ノーズダイブ（60 / 100 km/h フル制動）＆走行中 PB 自然減速＆再発進
## -----------------------------------------------------------------------------
func _test_c3_braking_and_moving_pb(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs, g: float) -> void:
	print("\n--- C3: Braking Distance & Pitch (60 / 100 km/h) + Moving PB Natural Decel ---")
	for spd_kmh in [60.0, 100.0]:
		var res: Dictionary = await _run_braking_trial(c_specs, t_specs, spd_kmh, 60, g)
		var dist_m: float = float(res["dist_m"])
		var avg_g: float = float(res["avg_g"])
		var max_pitch_deg: float = float(res["max_pitch_deg"])
		var peak_front_frac: float = float(res["peak_front_load_frac"])
		var lat_drift_m: float = float(res["lat_drift_m"])
		var brake_light: bool = bool(res["brake_light_on"])

		if is_equal_approx(spd_kmh, 60.0):
			_assert_range(dist_m, 13.0, 17.5, "C3.1 60->0 km/h braking distance in [13, 17.5] m", " m")
		else:
			_assert_range(dist_m, 38.0, 45.0, "C3.2 100->0 km/h braking distance in [38, 45] m", " m")
		_assert_range(avg_g, 0.85, 0.98, "C3.%d %.0f->0 km/h average deceleration in [0.85, 0.98] G" % [int(spd_kmh), spd_kmh], " G")
		_assert_true(peak_front_frac > 0.68 and max_pitch_deg > 1.2, "C3.%d %.0f->0 km/h shows realistic nose-dive & forward load transfer" % [int(spd_kmh), spd_kmh], "max_pitch=%.2fdeg peak_F_frac=%.1f%%" % [max_pitch_deg, peak_front_frac * 100.0])
		_assert_true(lat_drift_m < 0.15 and brake_light, "C3.%d %.0f->0 km/h straight stop & brake light ON" % [int(spd_kmh), spd_kmh], "lat_drift=%.5fm light=%s" % [lat_drift_m, str(brake_light)])
		print("  [METRIC C3 %.0f->0km/h] dist=%.2fm time=%.2fs avgG=%.3fG | nose_dive=%.2fdeg peak_F_load=%.1f%% | lat_drift=%.5fm" % [
			spd_kmh, dist_m, float(res["time_s"]), avg_g, max_pitch_deg, peak_front_frac * 100.0, lat_drift_m
		])

	# 走行中（40 km/h）PB ON → 瞬間停止せず滑らか減速・ブレーキランプ OFF・停止後静止保持 → 解除して再発進
	var world := _make_test_world()
	var car := _spawn_vehicle(world, c_specs, t_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, -100.0)))
	await _step_frames(60)
	var v0: float = 40.0 / 3.6
	car.set_engine_running(true)
	car.set_shift_range(TireChassisPrototype.ShiftRange.N)
	car.set_drive_controls(0.0, 0.0, 0.0)
	car.linear_velocity = Vector3(0.0, 0.0, v0)
	for i in range(4):
		car.get_tire_model(i).angular_velocity_rad_s = v0 / c_specs.wheel_radius_m
	await _step_frames(5)

	var v_entry_kmh: float = car.get_speed_kmh()
	car.set_parking_brake_engaged(true)
	var pb_brake_light: bool = car.is_brake_light_on()
	await _step_frames(5)
	var v_5f_kmh: float = car.get_speed_kmh()
	var stop_frames: int = 5
	for _f in range(360):
		await physics_frame
		stop_frames += 1
		if car.is_vehicle_holding_stationary() and car.get_speed_mps() < 0.02:
			break
	var settled_hold: bool = car.is_vehicle_holding_stationary()

	# PB 解除して D レンジ再発進
	car.set_parking_brake_engaged(false)
	car.set_shift_range(TireChassisPrototype.ShiftRange.D)
	car.set_drive_controls(0.6, 0.0, 0.0)
	await _step_frames(120)
	var relaunch_kmh: float = car.get_speed_kmh()

	_assert_true(
		not pb_brake_light
		and v_5f_kmh > v_entry_kmh * 0.75 and v_5f_kmh < v_entry_kmh - 0.3
		and settled_hold and relaunch_kmh > 15.0,
		"C3.9 Moving PB ON decelerates naturally (no instant freeze, brake light OFF), locks at stop, and releases to relaunch",
		"entry=%.1f->5f=%.1fkm/h stop_t=%.2fs hold=%s light=%s relaunch=%.1fkm/h" % [
			v_entry_kmh, v_5f_kmh, float(stop_frames) / 60.0, str(settled_hold), str(pb_brake_light), relaunch_kmh
		]
	)
	await _cleanup_node(world)


func _run_braking_trial(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs, spd_kmh: float, tps: int, g: float) -> Dictionary:
	var prev_tps: int = Engine.physics_ticks_per_second
	Engine.physics_ticks_per_second = tps
	await physics_frame
	var world := _make_test_world()
	var car := _spawn_vehicle(world, c_specs, t_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, -200.0)))
	await _step_frames(tps)
	var v0: float = spd_kmh / 3.6
	car.set_engine_running(true)
	car.set_shift_range(TireChassisPrototype.ShiftRange.N)
	car.set_drive_controls(0.0, 0.0, 0.0)
	car.linear_velocity = Vector3(0.0, 0.0, v0)
	for i in range(4):
		car.get_tire_model(i).angular_velocity_rad_s = v0 / c_specs.wheel_radius_m
	await _step_frames(maxi(2, tps / 30))

	var start_pos: Vector3 = car.global_position
	var start_v: float = car.get_forward_speed_mps()
	car.reset_step_profile()
	car.set_drive_controls(0.0, 1.0, 0.0)
	var brake_light: bool = car.is_brake_light_on()
	var max_pitch: float = 0.0
	var peak_f_frac: float = 0.0
	var steps: int = 0
	var max_steps: int = tps * 8
	while steps < max_steps:
		await physics_frame
		steps += 1
		max_pitch = maxf(max_pitch, absf(car.get_pitch_angle_deg()))
		var tot_fz: float = maxf(car.get_total_tire_normal_load_n(), 1.0)
		peak_f_frac = maxf(peak_f_frac, car.get_front_axle_normal_load_n() / tot_fz)
		if car.get_forward_speed_mps() <= 0.05:
			break
	var dist_m: float = car.global_position.z - start_pos.z
	var lat_drift_m: float = absf(car.global_position.x - start_pos.x)
	var time_s: float = float(steps) / float(tps)
	var avg_g: float = (start_v * start_v) / (2.0 * maxf(dist_m, 0.01) * g)
	var prof: Dictionary = car.get_step_profile_summary()
	await _cleanup_node(world)
	Engine.physics_ticks_per_second = prev_tps
	await physics_frame
	return {
		"dist_m": dist_m,
		"time_s": time_s,
		"avg_g": avg_g,
		"max_pitch_deg": max_pitch,
		"peak_front_load_frac": peak_f_frac,
		"lat_drift_m": lat_drift_m,
		"brake_light_on": brake_light,
		"profile": prof,
	}


## -----------------------------------------------------------------------------
## C4: 3 独立静止保持マトリクス（平坦 / +5.71°上り / -5.71°下り, 10s / 30s / 60s）
## -----------------------------------------------------------------------------
func _test_c4_independent_hold_matrix(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs) -> void:
	print("\n--- C4: 3-Independent Stationary Hold Matrix (Flat / Uphill +5.71 / Downhill -5.71, 10s/30s/60s) ---")
	var world := _make_test_world()
	var car := _spawn_vehicle(world, c_specs, t_specs, Transform3D.IDENTITY)

	# 網羅マトリクス（主要ケースは 60 秒連続計測し 10s / 30s / 60s 全スナップショットを取得）
	var cases: Array[Dictionary] = [
		# 平坦路
		{"id": "Flat_P_Off",      "terrain": "flat",     "shift": TireChassisPrototype.ShiftRange.P, "eng": false, "pb": false, "fb": 0.0, "light": false, "dur": 10},
		{"id": "Flat_P_On",       "terrain": "flat",     "shift": TireChassisPrototype.ShiftRange.P, "eng": true,  "pb": false, "fb": 0.0, "light": false, "dur": 60},
		{"id": "Flat_PB_D_On",    "terrain": "flat",     "shift": TireChassisPrototype.ShiftRange.D, "eng": true,  "pb": true,  "fb": 0.0, "light": false, "dur": 60},
		{"id": "Flat_PB_R_On",    "terrain": "flat",     "shift": TireChassisPrototype.ShiftRange.R, "eng": true,  "pb": true,  "fb": 0.0, "light": false, "dur": 10},
		{"id": "Flat_PB_N_Off",   "terrain": "flat",     "shift": TireChassisPrototype.ShiftRange.N, "eng": false, "pb": true,  "fb": 0.0, "light": false, "dur": 10},
		{"id": "Flat_FB_D_On",    "terrain": "flat",     "shift": TireChassisPrototype.ShiftRange.D, "eng": true,  "pb": false, "fb": 0.6, "light": true,  "dur": 60},
		{"id": "Flat_FB_R_On",    "terrain": "flat",     "shift": TireChassisPrototype.ShiftRange.R, "eng": true,  "pb": false, "fb": 0.6, "light": true,  "dur": 10},
		{"id": "Flat_P+PB_On",    "terrain": "flat",     "shift": TireChassisPrototype.ShiftRange.P, "eng": true,  "pb": true,  "fb": 0.0, "light": false, "dur": 10},
		{"id": "Flat_P+FB_On",    "terrain": "flat",     "shift": TireChassisPrototype.ShiftRange.P, "eng": true,  "pb": false, "fb": 0.6, "light": true,  "dur": 10},
		{"id": "Flat_PB+FB_D_On", "terrain": "flat",     "shift": TireChassisPrototype.ShiftRange.D, "eng": true,  "pb": true,  "fb": 0.6, "light": true,  "dur": 10},
		# 上り坂 (+5.71 deg)
		{"id": "Up_P_Off",        "terrain": "uphill",   "shift": TireChassisPrototype.ShiftRange.P, "eng": false, "pb": false, "fb": 0.0, "light": false, "dur": 60},
		{"id": "Up_P_On",         "terrain": "uphill",   "shift": TireChassisPrototype.ShiftRange.P, "eng": true,  "pb": false, "fb": 0.0, "light": false, "dur": 10},
		{"id": "Up_PB_D_On",      "terrain": "uphill",   "shift": TireChassisPrototype.ShiftRange.D, "eng": true,  "pb": true,  "fb": 0.0, "light": false, "dur": 60},
		{"id": "Up_PB_N_Off",     "terrain": "uphill",   "shift": TireChassisPrototype.ShiftRange.N, "eng": false, "pb": true,  "fb": 0.0, "light": false, "dur": 10},
		{"id": "Up_FB_D_On",      "terrain": "uphill",   "shift": TireChassisPrototype.ShiftRange.D, "eng": true,  "pb": false, "fb": 0.6, "light": true,  "dur": 60},
		{"id": "Up_FB_R_On",      "terrain": "uphill",   "shift": TireChassisPrototype.ShiftRange.R, "eng": true,  "pb": false, "fb": 0.6, "light": true,  "dur": 10},
		{"id": "Up_P+PB_Off",     "terrain": "uphill",   "shift": TireChassisPrototype.ShiftRange.P, "eng": false, "pb": true,  "fb": 0.0, "light": false, "dur": 10},
		# 下り坂 (-5.71 deg)
		{"id": "Dn_P_Off",        "terrain": "downhill", "shift": TireChassisPrototype.ShiftRange.P, "eng": false, "pb": false, "fb": 0.0, "light": false, "dur": 60},
		{"id": "Dn_PB_D_On",      "terrain": "downhill", "shift": TireChassisPrototype.ShiftRange.D, "eng": true,  "pb": true,  "fb": 0.0, "light": false, "dur": 60},
		{"id": "Dn_PB_R_On",      "terrain": "downhill", "shift": TireChassisPrototype.ShiftRange.R, "eng": true,  "pb": true,  "fb": 0.0, "light": false, "dur": 10},
		{"id": "Dn_FB_D_On",      "terrain": "downhill", "shift": TireChassisPrototype.ShiftRange.D, "eng": true,  "pb": false, "fb": 0.6, "light": true,  "dur": 60},
		{"id": "Dn_P+PB_Off",     "terrain": "downhill", "shift": TireChassisPrototype.ShiftRange.P, "eng": false, "pb": true,  "fb": 0.0, "light": false, "dur": 10},
	]

	var all_matrix_ok: bool = true
	var worst_disp_mm: float = 0.0
	for c in cases:
		var cid: String = str(c["id"])
		var dur_s: int = int(c["dur"])
		car.set_shift_range(int(c["shift"]))
		car.set_engine_running(bool(c["eng"]))
		car.set_parking_brake_engaged(bool(c["pb"]))
		car.set_drive_controls(0.0, float(c["fb"]), 0.0)
		car.teleport_to(_get_terrain_xform(str(c["terrain"])))
		await _step_frames(60) # 1 秒初期サス・アンカー着座
		car.reset_odometer()
		var p0: Vector3 = car.global_position
		var d10: float = 0.0
		var d30: float = 0.0
		var d60: float = 0.0
		var max_d: float = 0.0
		var total_frames: int = dur_s * 60
		for f in range(1, total_frames + 1):
			await physics_frame
			var d_now: float = car.global_position.distance_to(p0)
			max_d = maxf(max_d, d_now)
			if f == 600:
				d10 = max_d
			elif f == 1800:
				d30 = max_d
			elif f == 3600:
				d60 = max_d
		var end_v: float = car.get_speed_mps()
		var odo: float = car.get_odometer_m()
		var light_ok: bool = (car.is_brake_light_on() == bool(c["light"]))
		var no_freeze: bool = (not car.freeze)
		var hold_ok: bool = car.is_vehicle_holding_stationary() and max_d < 0.015 and end_v < 0.005 and odo == 0.0 and light_ok and no_freeze
		worst_disp_mm = maxf(worst_disp_mm, max_d * 1000.0)
		if not hold_ok:
			all_matrix_ok = false
		var dur_str := "10s=%.4fmm" % (d10 * 1000.0)
		if dur_s >= 60:
			dur_str = "10s=%.4fmm 30s=%.4fmm 60s=%.4fmm" % [d10 * 1000.0, d30 * 1000.0, d60 * 1000.0]
		print("  [HOLD %-14s] %s | end_v=%.6fm/s | odo=%.6fm | light=%s | hold=%s | freeze=%s" % [
			cid, dur_str, end_v, odo, str(car.is_brake_light_on()), str(car.is_vehicle_holding_stationary()), str(car.freeze)
		])
		_assert_true(hold_ok, "C4 Hold %s (%ds)" % [cid, dur_s], "%s odo=%.6fm light_ok=%s" % [dur_str, odo, str(light_ok)])

	_assert_true(all_matrix_ok, "C4.ALL All 22 independent hold matrix scenarios passed without freeze", "worst_disp=%.4fmm" % worst_disp_mm)

	# 駆動方式連動（FWD / RWD / AWD）P ロック検証
	for layout_info in [
		{"name": "FWD", "enum": ChassisSuspensionSpecs.DrivetrainLayout.FWD, "driven": [true, true, false, false]},
		{"name": "RWD", "enum": ChassisSuspensionSpecs.DrivetrainLayout.RWD, "driven": [false, false, true, true]},
		{"name": "AWD", "enum": ChassisSuspensionSpecs.DrivetrainLayout.AWD, "driven": [true, true, true, true]},
	]:
		var mod_specs := c_specs.duplicate(true) as ChassisSuspensionSpecs
		mod_specs.drivetrain_layout = int(layout_info["enum"])
		car.apply_chassis_specs(mod_specs)
		car.set_shift_range(TireChassisPrototype.ShiftRange.P)
		car.set_engine_running(false)
		car.set_parking_brake_engaged(false)
		car.set_drive_controls(0.0, 0.0, 0.0)
		car.teleport_to(_get_terrain_xform("uphill"))
		await _step_frames(60)
		var p_start: Vector3 = car.global_position
		await _step_frames(180)
		var disp_m: float = car.global_position.distance_to(p_start)
		var exp_driven: Array = layout_info["driven"]
		var lock_match: bool = true
		for i in range(4):
			var pl_t: float = float(car.get_tire_telemetry(i).get("park_lock_torque_nm", 0.0))
			if bool(exp_driven[i]) and pl_t <= 0.0:
				lock_match = false
			if not bool(exp_driven[i]) and pl_t > 0.0:
				lock_match = false
		_assert_true(lock_match and disp_m < 0.01 and not car.is_brake_light_on(), "C4.Drive %s P-lock engages driven axle only & holds +5.71 deg uphill" % str(layout_info["name"]), "disp=%.4fmm" % (disp_m * 1000.0))

	await _cleanup_node(world)


## -----------------------------------------------------------------------------
## C5: 外部強衝撃への物理滑り応答＆再静止 ＋ 微速走行（1.5 / 2.5 km/h）オドメーター精度
## -----------------------------------------------------------------------------
func _test_c5_strong_impulse_and_slow_odometer(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs) -> void:
	print("\n--- C5: Strong Impulse Slip/Re-Hold & Slow-Speed Odometer Accuracy ---")
	var world := _make_test_world()
	var car := _spawn_vehicle(world, c_specs, t_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 0.0)))

	# 3 系統単独それぞれに対し強い衝撃 (4.5 m/s 相当) を与えて物理滑り→自動再静止を確認
	for mode in [
		{"name": "P_only",  "shift": TireChassisPrototype.ShiftRange.P, "pb": false, "fb": 0.0},
		{"name": "PB_only", "shift": TireChassisPrototype.ShiftRange.N, "pb": true,  "fb": 0.0},
		{"name": "FB_only", "shift": TireChassisPrototype.ShiftRange.N, "pb": false, "fb": 0.8},
	]:
		car.set_shift_range(int(mode["shift"]))
		car.set_engine_running(false)
		car.set_parking_brake_engaged(bool(mode["pb"]))
		car.set_drive_controls(0.0, float(mode["fb"]), 0.0)
		car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 0.0)))
		await _step_frames(60)
		var held_before: bool = car.is_vehicle_holding_stationary()
		var p_before: Vector3 = car.global_position
		car.apply_central_impulse(Vector3(0.0, 0.0, car.mass * 4.5))
		var broke_hold: bool = false
		var peak_spd: float = 0.0
		for _f in range(300):
			await physics_frame
			peak_spd = maxf(peak_spd, car.get_speed_mps())
			if not car.is_vehicle_holding_stationary():
				broke_hold = true
		var slip_dist: float = car.global_position.distance_to(p_before)
		var reheld: bool = car.is_vehicle_holding_stationary() and car.get_speed_mps() < 0.01
		_assert_true(
			held_before and broke_hold and slip_dist > 0.35 and reheld and not car.freeze,
			"C5.%s Strong impulse breaks static hold, slips physically, and re-holds" % str(mode["name"]),
			"peak_v=%.2fm/s slip=%.3fm reheld=%s" % [peak_spd, slip_dist, str(reheld)]
		)

	# 微速走行（1.5 km/h & 2.5 km/h）オドメーター精度検証（60 Hz & 240 Hz）
	var prev_tps: int = Engine.physics_ticks_per_second
	for hz in [60, 240]:
		Engine.physics_ticks_per_second = hz
		await physics_frame
		for slow_kmh in [1.5, 2.5]:
			car.set_shift_range(TireChassisPrototype.ShiftRange.D)
			car.set_engine_running(true)
			car.set_parking_brake_engaged(false)
			car.set_drive_controls(0.0, 0.0, 0.0)
			car.set_cruise_target_speed_mps(slow_kmh / 3.6)
			car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 0.0)))
			await _step_frames(hz) # 1 秒定常微速へ立ち上げ
			car.reset_odometer()
			var p0: Vector3 = car.global_position
			await _step_frames(hz * 6) # 6 秒微速走行
			var actual_dist: float = car.global_position.distance_to(p0)
			var odo_dist: float = car.get_odometer_m()
			var err_pct: float = absf(odo_dist - actual_dist) / maxf(actual_dist, 0.01) * 100.0
			_assert_true(actual_dist > 1.5 and err_pct < 2.0, "C5.Odo %.1f km/h @ %dHz odometer matches true travel (<2%%)" % [slow_kmh, hz], "actual=%.4fm odo=%.4fm err=%.3f%%" % [actual_dist, odo_dist, err_pct])
	car.clear_cruise_target_speed()
	Engine.physics_ticks_per_second = prev_tps
	await physics_frame
	await _cleanup_node(world)


## -----------------------------------------------------------------------------
## C6: 60 / 120 / 240 Hz 物理挙動＆計算負荷比較（project.godot 無変更）
## -----------------------------------------------------------------------------
func _test_c6_timestep_behavior_and_profiling(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs, g: float) -> void:
	print("\n--- C6: 60 / 120 / 240 Hz Behavior & Compute Load Comparison ---")
	var prev_tps: int = Engine.physics_ticks_per_second
	var results: Dictionary = {}

	for hz in [60, 120, 240]:
		# (a) 100->0 km/h フル制動＋計算時間プロファイリング
		var brake_res: Dictionary = await _run_braking_trial(c_specs, t_specs, 100.0, hz, g)
		var prof: Dictionary = brake_res["profile"]

		# (b) +5.71° 上り坂 P 単独 10 秒保持
		Engine.physics_ticks_per_second = hz
		await physics_frame
		var world := _make_test_world()
		var car := _spawn_vehicle(world, c_specs, t_specs, _get_terrain_xform("uphill"))
		car.set_shift_range(TireChassisPrototype.ShiftRange.P)
		car.set_engine_running(false)
		car.set_parking_brake_engaged(false)
		await _step_frames(hz)
		car.reset_odometer()
		var p0: Vector3 = car.global_position
		var max_d: float = 0.0
		for _f in range(hz * 10):
			await physics_frame
			max_d = maxf(max_d, car.global_position.distance_to(p0))
		var up_end_v: float = car.get_speed_mps()
		var up_odo: float = car.get_odometer_m()

		# (c) 60 km/h 定常旋回 3 秒
		car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, -300.0)))
		await _step_frames(2) # teleport 保留フレーム消費後に初速付与
		car.set_shift_range(TireChassisPrototype.ShiftRange.D)
		car.set_engine_running(true)
		car.set_cruise_target_speed_mps(60.0 / 3.6)
		car.linear_velocity = Vector3(0.0, 0.0, 60.0 / 3.6)
		for i in range(4):
			car.get_tire_model(i).angular_velocity_rad_s = (60.0 / 3.6) / c_specs.wheel_radius_m
		await _step_frames(hz / 2)
		car.set_steer_input(1.0)
		await _step_frames(hz * 3)
		var corner_spd_kmh: float = car.get_speed_kmh()
		var corner_roll_deg: float = absf(car.get_roll_angle_deg())
		await _cleanup_node(world)

		var avg_us: float = float(prof.get("avg_usec", 0.0))
		var max_us: int = int(prof.get("max_usec", 0))
		var ms_per_60hz_frame: float = (avg_us * (float(hz) / 60.0)) / 1000.0
		var cpu_budget_pct: float = (avg_us * float(hz) / 1000000.0) * 100.0
		results[hz] = {
			"brake_dist": float(brake_res["dist_m"]),
			"brake_g": float(brake_res["avg_g"]),
			"up_disp_mm": max_d * 1000.0,
			"up_end_v": up_end_v,
			"up_odo": up_odo,
			"corner_kmh": corner_spd_kmh,
			"corner_roll": corner_roll_deg,
			"avg_us": avg_us,
			"max_us": max_us,
			"ms_per_frame": ms_per_60hz_frame,
			"cpu_pct": cpu_budget_pct,
		}
		print("  [METRIC C6 %3dHz] 100->0=%.2fm (%.3fG) | uphill_P_10s=%.4fmm (odo=%.4f) | 60km/h_turn=%.2fkm/h roll=%.2fdeg | step=%.1fus (max=%dus) => %.3fms/60Hz-frame (%.2f%% 1core)" % [
			hz, results[hz]["brake_dist"], results[hz]["brake_g"], results[hz]["up_disp_mm"], up_odo,
			corner_spd_kmh, corner_roll_deg, avg_us, max_us, ms_per_60hz_frame, cpu_budget_pct
		])

	Engine.physics_ticks_per_second = prev_tps
	await physics_frame

	var d_60_240: float = absf(float(results[60]["brake_dist"]) - float(results[240]["brake_dist"]))
	var d_120_240: float = absf(float(results[120]["brake_dist"]) - float(results[240]["brake_dist"]))
	_assert_true(d_60_240 < 1.5 and d_120_240 < 1.0, "C6.1 100->0 braking distance consistent across 60/120/240 Hz (<1.5 m)", "60-240=%.3fm 120-240=%.3fm" % [d_60_240, d_120_240])
	_assert_true(
		float(results[60]["up_disp_mm"]) < 10.0 and float(results[120]["up_disp_mm"]) < 10.0 and float(results[240]["up_disp_mm"]) < 10.0
		and float(results[60]["up_odo"]) == 0.0 and float(results[120]["up_odo"]) == 0.0 and float(results[240]["up_odo"]) == 0.0,
		"C6.2 Uphill +5.71 deg P-lock holds cleanly across 60/120/240 Hz with 0 odometer"
	)
	_assert_true(
		float(results[60]["corner_kmh"]) >= 54.0 and float(results[120]["corner_kmh"]) >= 54.0 and float(results[240]["corner_kmh"]) >= 54.0,
		"C6.3 60 km/h cornering speed retention consistent across 60/120/240 Hz"
	)
	_assert_true(float(results[60]["ms_per_frame"]) < 4.0 and float(results[120]["ms_per_frame"]) < 8.0, "C6.4 Compute budget stays lightweight at 60/120 Hz", "60Hz=%.3fms/f 120Hz=%.3fms/f 240Hz=%.3fms/f" % [results[60]["ms_per_frame"], results[120]["ms_per_frame"], results[240]["ms_per_frame"]])


## -----------------------------------------------------------------------------
## C7: 隔離試作シーン（phase8c_tire_prototype.tscn）ロード・動的ライト 0・段差・データ駆動車種差
## -----------------------------------------------------------------------------
func _test_c7_prototype_scene_and_variety(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs, g: float) -> void:
	print("\n--- C7: Prototype Scene Load, Light Budget, Bump Traversal & Data-Driven Tire Variety ---")
	var packed := load(PROTOTYPE_SCENE_PATH) as PackedScene
	_assert_true(packed != null, "C7.1 Load phase8c_tire_prototype.tscn")
	if packed == null:
		return
	var scene := packed.instantiate()
	root.add_child(scene)
	await _step_frames(60)

	var car := scene.get_node_or_null("TireChassisPrototype") as TireChassisPrototype
	_assert_true(car != null, "C7.2 TireChassisPrototype exists in prototype scene")
	if car == null:
		await _cleanup_node(scene)
		return

	var spot_omni: int = 0
	var dir_shadow: int = 0
	for n in _collect_all_nodes(scene):
		if n is SpotLight3D or n is OmniLight3D:
			spot_omni += 1
		elif n is DirectionalLight3D and (n as DirectionalLight3D).shadow_enabled:
			dir_shadow += 1
	_assert_true(spot_omni == 0 and dir_shadow == 0, "C7.3 Prototype scene keeps 0 Spot/Omni lights and 0 shadows")

	# 段差通過（SpeedBumpLow z=95）
	car.set_shift_range(TireChassisPrototype.ShiftRange.D)
	car.set_engine_running(true)
	car.set_parking_brake_engaged(false)
	car.set_cruise_target_speed_mps(6.0)
	car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 88.0)))
	car.linear_velocity = Vector3(0.0, 0.0, 6.0)
	var bump_hit: bool = false
	for _i in range(150):
		await physics_frame
		if car.get_wheel(0).is_grounded and car.get_wheel(0).contact_point_world.y > 0.03:
			bump_hit = true
	_assert_true(bump_hit and car.get_grounded_wheel_count() == 4 and absf(car.get_roll_angle_deg()) < 3.0, "C7.4 Prototype scene SpeedBumpLow traversal stable with tires engaged")
	await _cleanup_node(scene)

	# データ駆動タイヤ摩擦差: 低 μ 濡れ/雪道スペック（peak_mu = 0.45）差し替えで制動距離が約 2 倍に自然延長
	var wet_specs := t_specs.duplicate(true) as TireDynamicsSpecs
	wet_specs.peak_mu_long = 0.45
	wet_specs.peak_mu_lat = 0.44
	var dry_res: Dictionary = await _run_braking_trial(c_specs, t_specs, 60.0, 60, g)
	var wet_res: Dictionary = await _run_braking_trial(c_specs, wet_specs, 60.0, 60, g)
	var dry_d: float = float(dry_res["dist_m"])
	var wet_d: float = float(wet_res["dist_m"])
	_assert_true(wet_d > dry_d * 1.75 and wet_d < dry_d * 2.5, "C7.5 Data-driven tire mu swap (0.92 -> 0.45) naturally ~2x braking distance without code change", "dry=%.2fm wet=%.2fm ratio=%.2fx" % [dry_d, wet_d, wet_d / maxf(dry_d, 0.1)])


## -----------------------------------------------------------------------------
## C8: Codex 相互レビュー指摘 6 項目（Major 4 + Minor 2）の専用回帰検証
## -----------------------------------------------------------------------------
func _test_c8_codex_review_regressions(c_specs: ChassisSuspensionSpecs, t_specs: TireDynamicsSpecs) -> void:
	print("\n--- C8: Codex Peer-Review Regressions (Momentum, Off-Center Impulse, 1km/h Slow Brake, Substep Airborne, Callback Compat, Planar Odometer, Demo Scene) ---")
	var world := _make_test_world()

	# C8.1: 直線制動の運動量収支照合: ∫ΣF_tire,z dt == m_total * Δv_z (誤差 < 1.5%)
	var car := _spawn_vehicle(world, c_specs, t_specs, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, -200.0)))
	await _step_frames(60)
	var v0: float = 20.0 # 72 km/h
	car.set_shift_range(TireChassisPrototype.ShiftRange.N)
	car.set_engine_running(false)
	car.set_parking_brake_engaged(false)
	car.set_drive_controls(0.0, 0.0, 0.0)
	car.linear_velocity = Vector3(0.0, 0.0, v0)
	for i in range(4):
		car.get_tire_model(i).angular_velocity_rad_s = v0 / c_specs.wheel_radius_m
	await _step_frames(2)
	var v_start: float = car.linear_velocity.z
	car.set_drive_controls(0.0, 1.0, 0.0)
	var impulse_z_ns: float = 0.0
	var dt60: float = 1.0 / 60.0
	for _f in range(180):
		await physics_frame
		for i in range(4):
			var fw: Vector3 = car.get_tire_telemetry(i).get("force_world", Vector3.ZERO) as Vector3
			impulse_z_ns += fw.z * dt60
		if car.linear_velocity.z <= 0.05:
			break
	var v_end: float = car.linear_velocity.z
	var delta_p_total: float = c_specs.total_curb_mass_kg * (v_end - v_start)
	var mom_err_pct: float = absf(impulse_z_ns - delta_p_total) / maxf(absf(delta_p_total), 1.0) * 100.0
	_assert_true(mom_err_pct < 1.5, "C8.1 Straight braking momentum conservation ∫ΣF_tire dt == m_total*Δv (<1.5%%)", "intF=%.1fN*s m_tot*dv=%.1fN*s err=%.3f%%" % [impulse_z_ns, delta_p_total, mom_err_pct])

	# C8.2: 偏心衝撃（前端横衝撃でヨー回転誘発）時に静止誤判定せず回転→減速→再保持
	car.set_shift_range(TireChassisPrototype.ShiftRange.P)
	car.set_engine_running(false)
	car.set_parking_brake_engaged(false)
	car.set_drive_controls(0.0, 0.0, 0.0)
	car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 0.0)))
	await _step_frames(60)
	# 車体前端 (+Z=1.6m) へ横衝撃 (+X 方向) を印加して強いヨー回転＋並進を発生
	car.apply_impulse(Vector3(car.mass * 3.8, 0.0, 0.0), Vector3(0.0, 0.0, 1.6))
	var saw_unheld_while_yawing: bool = false
	var max_yaw_rate: float = 0.0
	for _f in range(240):
		await physics_frame
		var yr: float = absf(car.get_yaw_rate_rad_s())
		max_yaw_rate = maxf(max_yaw_rate, yr)
		if yr > 0.1 and not car.is_vehicle_holding_stationary():
			saw_unheld_while_yawing = true
	var reheld_after_ecc: bool = car.is_vehicle_holding_stationary() and absf(car.get_yaw_rate_rad_s()) < 0.02
	_assert_true(max_yaw_rate > 0.5 and saw_unheld_while_yawing and reheld_after_ecc, "C8.2 Off-center impulse breaks stationary hold during yaw rotation and re-holds after settling", "max_yaw=%.2frad/s unheld=%s reheld=%s" % [max_yaw_rate, str(saw_unheld_while_yawing), str(reheld_after_ecc)])

	# C8.3: 1.0 km/h (< 0.35 m/s engage speed) 弱ブレーキ併用微速走行でもオドメーターを取りこぼさない
	car.set_shift_range(TireChassisPrototype.ShiftRange.D)
	car.set_engine_running(true)
	car.set_parking_brake_engaged(false)
	car.set_drive_controls(0.0, 0.02, 0.0) # 弱サービスブレーキ併用（~88 N*m、1 km/h 未満の微速移動中）
	car.set_cruise_target_speed_mps(1.0 / 3.6) # 0.278 m/s < 0.35 m/s
	car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, 0.0)))
	await _step_frames(90)
	car.reset_odometer()
	var p_slow0: Vector3 = car.get_com_world_position()
	await _step_frames(360) # 6 秒
	var actual_slow: float = Vector2(car.get_com_world_position().x - p_slow0.x, car.get_com_world_position().z - p_slow0.z).length()
	var odo_slow: float = car.get_odometer_m()
	var slow_err_pct: float = absf(odo_slow - actual_slow) / maxf(actual_slow, 0.01) * 100.0
	car.clear_cruise_target_speed()
	_assert_true(actual_slow > 0.3 and slow_err_pct < 2.0, "C8.3 <=1.0 km/h (<0.35 m/s) light-braked crawl records odometer without false stationary hold", "actual=%.4fm odo=%.4fm err=%.3f%%" % [actual_slow, odo_slow, slow_err_pct])

	# C8.4: サブステップ途中離着地（10cm 段差を 12 m/s 通過: 60Hz*sub4 vs 240Hz*sub1）で角速度・保持解除整合
	var bump := StaticBody3D.new()
	bump.name = "HighSpeedBump"
	bump.position = Vector3(50.0, 0.05, 10.0)
	var bshape := CollisionShape3D.new()
	var bbox := BoxShape3D.new()
	bbox.size = Vector3(10.0, 0.10, 1.0)
	bshape.shape = bbox
	bump.add_child(bshape)
	world.add_child(bump)

	var prev_tps: int = Engine.physics_ticks_per_second
	var sub_results: Dictionary = {}
	for cfg in [{"lbl": "60x4", "tps": 60, "sub": 4}, {"lbl": "240x1", "tps": 240, "sub": 1}]:
		Engine.physics_ticks_per_second = int(cfg["tps"])
		await physics_frame
		var c_jmp := _spawn_vehicle(world, c_specs, t_specs, Transform3D(Basis.IDENTITY, Vector3(50.0, 0.01, 2.0)))
		c_jmp.suspension_substeps = int(cfg["sub"])
		c_jmp.set_shift_range(TireChassisPrototype.ShiftRange.N)
		c_jmp.set_engine_running(false)
		c_jmp.set_parking_brake_engaged(false)
		await _step_frames(int(cfg["tps"]) / 2)
		c_jmp.linear_velocity = Vector3(0.0, 0.0, 12.0)
		for i in range(4):
			c_jmp.get_tire_model(i).angular_velocity_rad_s = 12.0 / c_specs.wheel_radius_m
		var saw_airborne: bool = false
		var airborne_hold_bug: bool = false
		for _f in range(int(cfg["tps"]) * 2):
			await physics_frame
			for i in range(4):
				var w := c_jmp.get_wheel(i)
				var tm := c_jmp.get_tire_model(i)
				if not w.is_grounded:
					saw_airborne = true
					if tm.is_static_holding:
						airborne_hold_bug = true
		sub_results[str(cfg["lbl"])] = {
			"air": saw_airborne,
			"bug": airborne_hold_bug,
			"omega": c_jmp.get_wheel(0).angular_velocity_rad_s,
			"spd": c_jmp.get_forward_speed_mps(),
		}
		await _cleanup_node(c_jmp)
	Engine.physics_ticks_per_second = prev_tps
	await physics_frame
	var r60x4: Dictionary = sub_results["60x4"]
	var r240x1: Dictionary = sub_results["240x1"]
	_assert_true(
		bool(r60x4["air"]) and bool(r240x1["air"]) and not bool(r60x4["bug"]) and not bool(r240x1["bug"])
		and absf(float(r60x4["omega"]) - float(r240x1["omega"])) < 2.0,
		"C8.4 Airborne bump traversal: 60Hz*sub4 matches 240Hz*sub1 omega with zero stale airborne hold",
		"60x4_w=%.2f 240x1_w=%.2f" % [float(r60x4["omega"]), float(r240x1["omega"])]
	)

	# C8.5: 8-B 公開 external_wheel_force_callback 直接代入＆解除後もタイヤ制動力が維持＋外部力加算合成
	var cb_state := {"calls": 0}
	car.set_shift_range(TireChassisPrototype.ShiftRange.N)
	car.set_engine_running(false)
	car.set_parking_brake_engaged(false)
	car.set_drive_controls(0.0, 0.0, 0.0)
	car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.01, -50.0)))
	await _step_frames(30)
	# 外部から直接 external_wheel_force_callback を設定（各輪 +250N = 計 +1000N +Z 推力）
	car.external_wheel_force_callback = func(_w: RaycastWheelSuspension, _xf: Transform3D, _lv: Vector3, _av: Vector3, _sdt: float) -> Vector3:
		cb_state["calls"] = int(cb_state["calls"]) + 1
		return Vector3(0.0, 0.0, 250.0)
	await _step_frames(60)
	var v_after_ext: float = car.get_forward_speed_mps()
	# コールバック有効のままフル制動 → タイヤ制動力が消えていないので減速する
	car.set_drive_controls(0.0, 1.0, 0.0)
	await _step_frames(60)
	var v_after_ext_brake: float = car.get_forward_speed_mps()
	# Callable() 解除後もタイヤ制動力がそのまま機能する
	car.external_wheel_force_callback = Callable()
	car.set_drive_controls(0.0, 0.0, 0.0)
	car.linear_velocity = Vector3(0.0, 0.0, 10.0)
	await _step_frames(2)
	car.set_drive_controls(0.0, 1.0, 0.0)
	await _step_frames(90)
	var v_after_clear_brake: float = car.get_forward_speed_mps()
	_assert_true(
		int(cb_state["calls"]) > 200 and v_after_ext > 0.5 and v_after_ext_brake < v_after_ext * 0.2 and v_after_clear_brake < 0.2,
		"C8.5 Direct external_wheel_force_callback assignment composes with tire forces and keeps braking after clear",
		"calls=%d v_ext=%.2f->brake=%.2f->clear_brake=%.2fm/s" % [int(cb_state["calls"]), v_after_ext, v_after_ext_brake, v_after_clear_brake]
	)

	# C8.6: その場上下バウンドでオドメーター非加算＆reset_trip_distance() が総距離端数を失わない
	car.set_shift_range(TireChassisPrototype.ShiftRange.N)
	car.set_engine_running(false)
	car.set_parking_brake_engaged(false)
	car.set_drive_controls(0.0, 0.0, 0.0)
	car.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.30, 0.0)))
	await _step_frames(2)
	car.reset_odometer()
	await _step_frames(180) # 0.30 m 落下＆上下バウンド収束（水平移動 0）
	var bounce_odo: float = car.get_odometer_m()
	# 微速走行途中で trip リセットを複数回挟んでも odo は減らず実距離と一致
	car.set_shift_range(TireChassisPrototype.ShiftRange.D)
	car.set_engine_running(true)
	car.set_cruise_target_speed_mps(0.5)
	await _step_frames(60)
	car.reset_odometer()
	var p_ind0: Vector3 = car.get_com_world_position()
	for _k in range(10):
		await _step_frames(6) # 各 0.1 s (~50 mm) ごとに trip リセット
		car.reset_trip_distance()
	var actual_ind: float = Vector2(car.get_com_world_position().x - p_ind0.x, car.get_com_world_position().z - p_ind0.z).length()
	var odo_ind: float = car.get_odometer_m()
	car.clear_cruise_target_speed()
	_assert_true(
		bounce_odo < 0.005 and absf(odo_ind - actual_ind) < 0.03,
		"C8.6 Planar odometer ignores vertical bounce & preserves total distance across trip resets",
		"bounce_odo=%.5fm ind_actual=%.4fm ind_odo=%.4fm" % [bounce_odo, actual_ind, odo_ind]
	)

	await _cleanup_node(world)

	# C8.7: デモシーン (phase8c_tire_prototype.tscn) 単体走行初期設定確認
	var packed := load(PROTOTYPE_SCENE_PATH) as PackedScene
	var demo := packed.instantiate()
	root.add_child(demo)
	await _step_frames(10)
	var demo_car := demo.get_node_or_null("TireChassisPrototype") as TireChassisPrototype
	_assert_true(
		demo_car != null and demo_car.enable_keyboard_demo_controls and demo_car.is_engine_running() and demo_car.get_shift_range() == TireChassisPrototype.ShiftRange.D,
		"C8.7 Demo scene starts drivable out-of-the-box (keyboard_demo=true, engine=ON, shift=D)"
	)
	await _cleanup_node(demo)


func _collect_all_nodes(node: Node) -> Array[Node]:
	var out: Array[Node] = [node]
	for child in node.get_children():
		out.append_array(_collect_all_nodes(child))
	return out
