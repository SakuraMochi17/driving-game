extends SceneTree
## Phase 8-B シャーシ・サスペンション基盤 徹底自動検証テスト
##
## 実行方法:
##   godot --headless --path Game --script res://tests/phase8b_suspension_test.gd
##
## 検証項目:
##   T1: SI パラメータ理論値・プリロード/固有振動数/ダンパー係数の数式整合
##   T2: 1G 静止釣合い・4 輪接地荷重総和・前後重量配分・左右対称性・路面基準重心高・車輪ビジュアル同期
##   T3: 固有振動数 f_n 実測（低減衰自由振動）＆対数減衰率・非対称減衰（縮み vs 伸び）
##   T4: 漸進バンプストップ（0.45m 高所落下・底突き貫通なし・力発散なし・速やかな収束）
##   T5: アンチロールバー（ARB OFF vs ON でのロール角・左右荷重移動 A/B 比較）
##   T6: エネルギー保存/単調減衰（0.30m 落下）＆ 60 秒連続静止での非発散・無ドリフト
##   T7: 物理ステップ間隔比較（60 Hz / 120 Hz / 240 Hz および 60 Hz substeps=1,2,4）
##   T8: データ駆動車種差検証（コード無変更で SUV / FR スポーツへ差し替え）
##   T9: 隔離試作シーン（phase8b_suspension_prototype.tscn）ロード・段差・坂道・描画負荷確認

const PROTOTYPE_SCENE_PATH := "res://scenes/prototypes/phase8b_suspension_prototype.tscn"
const KAZE_SPECS_PATH := "res://resources/vehicles/kaze_compact_chassis_specs.tres"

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


func _make_flat_world() -> Node3D:
	var world := Node3D.new()
	world.name = "TestFlatWorld"
	var ground := StaticBody3D.new()
	ground.name = "FlatGround"
	ground.position = Vector3(0.0, -1.0, 0.0)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 2.0, 400.0)
	shape.shape = box
	ground.add_child(shape)
	world.add_child(ground)
	root.add_child(world)
	return world


func _spawn_chassis(world: Node3D, specs: ChassisSuspensionSpecs, spawn_pos: Vector3, substeps: int = 1) -> SuspensionChassisPrototype:
	var chassis := SuspensionChassisPrototype.new()
	chassis.name = "TestChassis"
	chassis.chassis_specs = specs.duplicate(true) as ChassisSuspensionSpecs
	chassis.suspension_substeps = substeps
	chassis.build_debug_visuals = true
	chassis.position = spawn_pos
	world.add_child(chassis)
	return chassis


func _cleanup_node(node: Node) -> void:
	if node != null and is_instance_valid(node):
		node.queue_free()
	await physics_frame
	await physics_frame


func _run_all_tests() -> void:
	print("=== Phase 8-B Suspension & Chassis Comprehensive Verification ===")
	var orig_tps: int = Engine.physics_ticks_per_second
	var g: float = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	print("Physics default_gravity=%.4f m/s^2, initial physics_ticks_per_second=%d Hz" % [g, orig_tps])

	var base_specs := load(KAZE_SPECS_PATH) as ChassisSuspensionSpecs
	_assert_true(base_specs != null, "T0.1 Load kaze_compact_chassis_specs.tres")
	if base_specs == null:
		_finish_and_quit(orig_tps)
		return

	await _test_t1_theoretical_specs(base_specs, g)
	await _test_t2_static_equilibrium_and_visuals(base_specs, g)
	await _test_t3_natural_frequency_and_damping(base_specs, g)
	await _test_t4_bump_stop_high_drop(base_specs, g)
	await _test_t5_arb_ab_comparison(base_specs, g)
	await _test_t6_energy_and_60s_stability(base_specs, g)
	await _test_t7_timestep_comparison(base_specs, g)
	await _test_t8_data_driven_vehicles(g)
	await _test_t9_prototype_scene_and_terrain(g)
	await _test_t10_review_regressions(base_specs, g)

	_finish_and_quit(orig_tps)


func _finish_and_quit(orig_tps: int) -> void:
	Engine.physics_ticks_per_second = orig_tps
	print("=== Phase 8-B Verification Summary: PASS=%d FAIL=%d ===" % [_pass_count, _fail_count])
	if _fail_count > 0:
		for msg in _failed_messages:
			printerr("  ", msg)
	quit(0 if _fail_count == 0 else 1)


## -----------------------------------------------------------------------------
## T1: SI パラメータ定義・プリロード・固有振動数・ダンパー係数の数式整合
## -----------------------------------------------------------------------------
func _test_t1_theoretical_specs(specs: ChassisSuspensionSpecs, g: float) -> void:
	print("\n--- T1: Theoretical Specs & SI Formula Consistency ---")
	var m_u_tot: float = specs.get_total_unsprung_mass_kg()
	var m_s: float = specs.get_sprung_mass_kg()
	var f_frac: float = specs.get_front_weight_fraction()
	var r_frac: float = specs.get_rear_weight_fraction()
	var m_sf: float = specs.get_front_corner_sprung_mass_kg()
	var m_sr: float = specs.get_rear_corner_sprung_mass_kg()

	_assert_near(m_u_tot, 110.0, 0.01, "T1.1 Total unsprung mass = 2*(30+25)", " kg")
	_assert_near(m_s, 940.0, 0.01, "T1.2 Sprung mass m_s = m_total - m_u", " kg")
	_assert_near(f_frac, 0.60, 0.001, "T1.3 Front sprung weight fraction = 60%")
	_assert_near(r_frac, 0.40, 0.001, "T1.4 Rear sprung weight fraction = 40%")
	_assert_near(m_sf, 282.0, 0.01, "T1.5 Front corner sprung mass m_sf", " kg")
	_assert_near(m_sr, 188.0, 0.01, "T1.6 Rear corner sprung mass m_sr", " kg")

	# 固有振動数 f_n = (1 / 2pi) * sqrt(k / m_s,i)
	var fn_f: float = specs.get_front_natural_frequency_hz()
	var fn_r: float = specs.get_rear_natural_frequency_hz()
	var fn_f_formula: float = sqrt(specs.spring_stiffness_front_n_per_m / m_sf) / TAU
	var fn_r_formula: float = sqrt(specs.spring_stiffness_rear_n_per_m / m_sr) / TAU
	_assert_near(fn_f, fn_f_formula, 1e-5, "T1.7 Front f_n formula consistency", " Hz")
	_assert_near(fn_r, fn_r_formula, 1e-5, "T1.8 Rear f_n formula consistency", " Hz")
	_assert_range(fn_f, 1.1, 1.4, "T1.9 Front f_n in [1.1, 1.4] Hz", " Hz")
	_assert_range(fn_r, 1.1, 1.4, "T1.10 Rear f_n in [1.1, 1.4] Hz", " Hz")
	_assert_true(fn_r > fn_f, "T1.11 Flat-ride principle (rear f_n > front f_n)", "fn_f=%.3fHz fn_r=%.3fHz" % [fn_f, fn_r])

	# 自由長基準総縮み δ_total = g / ω_n^2 = m_s,i * g / k_i & プリロードによるドロップ両立
	var d_tot_f_mm: float = specs.get_theoretical_free_compression_front_m(g) * 1000.0
	var d_tot_r_mm: float = specs.get_theoretical_free_compression_rear_m(g) * 1000.0
	var d_tot_f_omega_mm: float = (g / pow(TAU * fn_f, 2.0)) * 1000.0
	var d_tot_r_omega_mm: float = (g / pow(TAU * fn_r, 2.0)) * 1000.0
	_assert_near(d_tot_f_mm, d_tot_f_omega_mm, 0.01, "T1.12 Front delta_total = g/omega_n^2", " mm")
	_assert_near(d_tot_r_mm, d_tot_r_omega_mm, 0.01, "T1.13 Rear delta_total = g/omega_n^2", " mm")
	_assert_range(d_tot_f_mm, 135.0, 160.0, "T1.14 Front delta_total in [135, 160] mm", " mm")
	_assert_range(d_tot_r_mm, 135.0, 160.0, "T1.15 Rear delta_total in [135, 160] mm", " mm")

	var droop_f_mm: float = specs.get_theoretical_static_droop_front_m(g) * 1000.0
	var droop_r_mm: float = specs.get_theoretical_static_droop_rear_m(g) * 1000.0
	_assert_near(droop_f_mm, d_tot_f_mm - specs.spring_preload_front_m * 1000.0, 0.01, "T1.16 Front static droop = delta_total - preload", " mm")
	_assert_near(droop_r_mm, d_tot_r_mm - specs.spring_preload_rear_m * 1000.0, 0.01, "T1.17 Rear static droop = delta_total - preload", " mm")
	_assert_range(droop_f_mm, 45.0, 65.0, "T1.18 Front static droop in [45, 65] mm", " mm")
	_assert_range(droop_r_mm, 45.0, 65.0, "T1.19 Rear static droop in [45, 65] mm", " mm")

	# ばね自然長 L_free = L_max_droop + δ_preload & 基準車高 y=0 整合
	_assert_near(specs.get_front_spring_free_length_m(), specs.max_droop_length_front_m + specs.spring_preload_front_m, 1e-5, "T1.20 Front L_free = L_max_droop + preload", " m")
	_assert_near(specs.get_rear_spring_free_length_m(), specs.max_droop_length_rear_m + specs.spring_preload_rear_m, 1e-5, "T1.21 Rear L_free = L_max_droop + preload", " m")
	var design_ground_y_f: float = specs.mount_height_front_m - (specs.max_droop_length_front_m - specs.get_theoretical_static_droop_front_m(g)) - specs.wheel_radius_m
	var design_ground_y_r: float = specs.mount_height_rear_m - (specs.max_droop_length_rear_m - specs.get_theoretical_static_droop_rear_m(g)) - specs.wheel_radius_m
	_assert_near(design_ground_y_f, 0.0, 0.002, "T1.22 Front 1G design ride height offset ≈ 0", " m")
	_assert_near(design_ground_y_r, 0.0, 0.002, "T1.23 Rear 1G design ride height offset ≈ 0", " m")

	# ダンパー係数 c = 2*ζ*sqrt(k * m_s,i)
	var cf_exp: float = 2.0 * specs.damping_ratio_compression_front * sqrt(specs.spring_stiffness_front_n_per_m * m_sf)
	var rf_exp: float = 2.0 * specs.damping_ratio_rebound_front * sqrt(specs.spring_stiffness_front_n_per_m * m_sf)
	var cr_exp: float = 2.0 * specs.damping_ratio_compression_rear * sqrt(specs.spring_stiffness_rear_n_per_m * m_sr)
	var rr_exp: float = 2.0 * specs.damping_ratio_rebound_rear * sqrt(specs.spring_stiffness_rear_n_per_m * m_sr)
	_assert_near(specs.get_damper_compression_ns_per_m(true), cf_exp, 0.05, "T1.24 Front compression damper c = 2*zeta*sqrt(k*m)", " N*s/m")
	_assert_near(specs.get_damper_rebound_ns_per_m(true), rf_exp, 0.05, "T1.25 Front rebound damper c = 2*zeta*sqrt(k*m)", " N*s/m")
	_assert_near(specs.get_damper_compression_ns_per_m(false), cr_exp, 0.05, "T1.26 Rear compression damper c = 2*zeta*sqrt(k*m)", " N*s/m")
	_assert_near(specs.get_damper_rebound_ns_per_m(false), rr_exp, 0.05, "T1.27 Rear rebound damper c = 2*zeta*sqrt(k*m)", " N*s/m")
	print("  [METRIC T1] fn_f=%.3fHz fn_r=%.3fHz | d_tot=(%.2f, %.2f)mm | preload=(%.1f, %.1f)mm | droop=(%.2f, %.2f)mm | c_f=(%.1f/%.1f) c_r=(%.1f/%.1f) N*s/m | roll_grad(ON/OFF)=(%.2f/%.2f) deg/G | pitch_grad=%.2f deg/G" % [
		fn_f, fn_r, d_tot_f_mm, d_tot_r_mm,
		specs.spring_preload_front_m * 1000.0, specs.spring_preload_rear_m * 1000.0,
		droop_f_mm, droop_r_mm,
		cf_exp, rf_exp, cr_exp, rr_exp,
		specs.get_theoretical_roll_gradient_deg_per_g(true, g),
		specs.get_theoretical_roll_gradient_deg_per_g(false, g),
		specs.get_theoretical_pitch_gradient_deg_per_g(g),
	])


## -----------------------------------------------------------------------------
## T2: 1G 静止釣合い・4 輪荷重総和・前後配分・左右対称性・重心高・ビジュアル同期
## -----------------------------------------------------------------------------
func _test_t2_static_equilibrium_and_visuals(specs: ChassisSuspensionSpecs, g: float) -> void:
	print("\n--- T2: 1G Static Equilibrium, Wheel Loads, h_cg & Visual Sync ---")
	var world := _make_flat_world()
	var chassis := _spawn_chassis(world, specs, Vector3(0.0, 0.05, 0.0), 1)
	await _step_frames(300) # 5.0 秒静止安定化

	var wheels: Array[RaycastWheelSuspension] = chassis.get_wheels()
	var m_s: float = specs.get_sprung_mass_kg()
	var m_tot: float = specs.total_curb_mass_kg
	var exp_f_susp: float = m_s * g
	var exp_f_z: float = m_tot * g
	var act_f_susp: float = chassis.get_total_suspension_force_n()
	var act_f_z: float = chassis.get_total_tire_normal_load_n()
	var err_susp_pct: float = absf(act_f_susp - exp_f_susp) / exp_f_susp * 100.0
	var err_fz_pct: float = absf(act_f_z - exp_f_z) / exp_f_z * 100.0

	_assert_true(chassis.get_grounded_wheel_count() == 4, "T2.1 All 4 wheels grounded at 1G static")
	_assert_near(chassis.global_position.y, 0.0, 0.003, "T2.2 Static ride height origin.y ≈ 0.0 m", " m")
	_assert_near(chassis.get_pitch_angle_deg(), 0.0, 0.2, "T2.3 Static pitch ≈ 0 deg", " deg")
	_assert_near(chassis.get_roll_angle_deg(), 0.0, 0.05, "T2.4 Static roll ≈ 0 deg", " deg")
	_assert_true(err_susp_pct < 0.5, "T2.5 Sum(F_susp) ≈ m_s*g (<0.5% error)", "act=%.2fN exp=%.2fN err=%.4f%%" % [act_f_susp, exp_f_susp, err_susp_pct])
	_assert_true(err_fz_pct < 0.5, "T2.6 Sum(F_z) ≈ m_total*g (<0.5% error)", "act=%.2fN exp=%.2fN err=%.4f%%" % [act_f_z, exp_f_z, err_fz_pct])

	# 前後重量配分（バネ上 60:40、総タイヤ荷重 59.43:40.57）
	var front_susp_frac: float = (wheels[0].suspension_force_n + wheels[1].suspension_force_n) / maxf(act_f_susp, 1.0)
	var exp_front_total_frac: float = (m_s * 0.60 + 2.0 * specs.unsprung_mass_front_wheel_kg) / m_tot
	var act_front_total_frac: float = chassis.get_front_axle_normal_load_n() / maxf(act_f_z, 1.0)
	_assert_near(front_susp_frac, 0.60, 0.005, "T2.7 Front sprung weight distribution = 60.0%")
	_assert_near(act_front_total_frac, exp_front_total_frac, 0.005, "T2.8 Front total normal load distribution")

	# 左右対称性
	var lr_diff_n: float = absf(chassis.get_left_side_normal_load_n() - chassis.get_right_side_normal_load_n())
	var fl_fr_diff_n: float = absf(wheels[0].tire_normal_load_n - wheels[1].tire_normal_load_n)
	var rl_rr_diff_n: float = absf(wheels[2].tire_normal_load_n - wheels[3].tire_normal_load_n)
	_assert_true(lr_diff_n < 1.0 and fl_fr_diff_n < 1.0 and rl_rr_diff_n < 1.0, "T2.9 Left-Right load symmetry (<1.0 N)", "LR=%.4fN FL-FR=%.4fN RL-RR=%.4fN" % [lr_diff_n, fl_fr_diff_n, rl_rr_diff_n])

	# 静止ドロップ実測 vs 理論
	var exp_droop_f_mm: float = specs.get_theoretical_static_droop_front_m(g) * 1000.0
	var exp_droop_r_mm: float = specs.get_theoretical_static_droop_rear_m(g) * 1000.0
	var act_droop_fl_mm: float = wheels[0].droop_travel_m * 1000.0
	var act_droop_rl_mm: float = wheels[2].droop_travel_m * 1000.0
	_assert_near(act_droop_fl_mm, exp_droop_f_mm, 1.0, "T2.10 Measured front static droop ≈ theory", " mm")
	_assert_near(act_droop_rl_mm, exp_droop_r_mm, 1.0, "T2.11 Measured rear static droop ≈ theory", " mm")

	# 路面基準重心高 h_cg
	var h_cg_meas: float = chassis.get_com_height_above_ground_m()
	_assert_near(h_cg_meas, specs.sprung_com_local_m.y, 0.005, "T2.12 Ground-referenced h_cg ≈ 0.520 m", " m")

	# 車輪ビジュアル同期（路面貫通なし・ストローククランプ内）
	var max_visual_err_m: float = 0.0
	var all_clamped: bool = true
	var any_penetration: bool = false
	for w in wheels:
		var pivot := w.get_visual_pivot()
		if pivot == null:
			all_clamped = false
			continue
		var tire_bottom_y: float = pivot.global_position.y - w.wheel_radius_m
		var err_y: float = absf(tire_bottom_y - w.contact_point_world.y)
		max_visual_err_m = maxf(max_visual_err_m, err_y)
		if tire_bottom_y < w.contact_point_world.y - 0.003:
			any_penetration = true
		if w.strut_length_m < w.get_min_strut_length_m() - 1e-5 or w.strut_length_m > w.max_droop_length_m + 1e-5:
			all_clamped = false
	_assert_true(all_clamped and not any_penetration and max_visual_err_m < 0.003, "T2.13 Wheel visual sync (ground contact & clamp, no penetration)", "max_err=%.5fm" % max_visual_err_m)

	print("  [METRIC T2] y=%.5fm pitch=%.4fdeg roll=%.4fdeg h_cg=%.4fm | F_susp=%.2fN(err=%.4f%%) F_z=%.2fN(err=%.4f%%) | F/R_susp=%.2f%%/%.2f%% F/R_tot=%.2f%%/%.2f%% | droop FL=%.2fmm FR=%.2fmm RL=%.2fmm RR=%.2fmm | visual_err=%.5fm" % [
		chassis.global_position.y, chassis.get_pitch_angle_deg(), chassis.get_roll_angle_deg(), h_cg_meas,
		act_f_susp, err_susp_pct, act_f_z, err_fz_pct,
		front_susp_frac * 100.0, (1.0 - front_susp_frac) * 100.0,
		act_front_total_frac * 100.0, (1.0 - act_front_total_frac) * 100.0,
		wheels[0].droop_travel_m * 1000.0, wheels[1].droop_travel_m * 1000.0,
		wheels[2].droop_travel_m * 1000.0, wheels[3].droop_travel_m * 1000.0,
		max_visual_err_m,
	])
	await _cleanup_node(world)


## -----------------------------------------------------------------------------
## T3: 固有振動数 f_n 実測（低減衰自由振動）＆対数減衰率・非対称減衰
## -----------------------------------------------------------------------------
func _test_t3_natural_frequency_and_damping(base_specs: ChassisSuspensionSpecs, _g: float) -> void:
	print("\n--- T3: Natural Frequency & Logarithmic Decrement / Asymmetric Damping ---")
	# (a) 低減衰 (zeta=0.03) での自由振動周期から固有振動数 f_n を実測
	var low_damp_specs := base_specs.duplicate(true) as ChassisSuspensionSpecs
	low_damp_specs.damping_ratio_compression_front = 0.03
	low_damp_specs.damping_ratio_rebound_front = 0.03
	low_damp_specs.damping_ratio_compression_rear = 0.03
	low_damp_specs.damping_ratio_rebound_rear = 0.03

	var world_a := _make_flat_world()
	var chassis_a := _spawn_chassis(world_a, low_damp_specs, Vector3(0.0, 0.0, 0.0), 1)
	await _step_frames(180)
	var eq_y_a: float = chassis_a.global_position.y
	# ヘイブ励振（線形領域内：最大変位 ~35mm、バンプストップ未到達）
	chassis_a.linear_velocity = Vector3(0.0, -0.30, 0.0)
	var y_hist_a: PackedFloat32Array = PackedFloat32Array()
	var dt: float = 1.0 / float(Engine.physics_ticks_per_second)
	for _i in range(300): # 5.0 秒
		await physics_frame
		y_hist_a.append(chassis_a.global_position.y - eq_y_a)

	# 極小値（下向きピーク）を検出して平均周期を算出
	var trough_times_a: PackedFloat32Array = PackedFloat32Array()
	var trough_amps_a: PackedFloat32Array = PackedFloat32Array()
	for i in range(1, y_hist_a.size() - 1):
		if y_hist_a[i] < y_hist_a[i - 1] and y_hist_a[i] <= y_hist_a[i + 1] and y_hist_a[i] < -0.005:
			trough_times_a.append(float(i) * dt)
			trough_amps_a.append(absf(y_hist_a[i]))

	var fn_heave_theory: float = sqrt(2.0 * (base_specs.spring_stiffness_front_n_per_m + base_specs.spring_stiffness_rear_n_per_m) / base_specs.get_sprung_mass_kg()) / TAU
	var fn_meas: float = 0.0
	if trough_times_a.size() >= 4:
		var total_periods: float = float(trough_times_a.size() - 1)
		var avg_period: float = (trough_times_a[trough_times_a.size() - 1] - trough_times_a[0]) / total_periods
		var fd_meas: float = 1.0 / maxf(avg_period, 0.01)
		fn_meas = fd_meas / sqrt(1.0 - 0.03 * 0.03)
	_assert_true(trough_times_a.size() >= 4, "T3.1 Low-damping heave produced >=4 clean cycles", "cycles=%d" % trough_times_a.size())
	_assert_range(fn_meas, 1.1, 1.4, "T3.2 Measured heave f_n in [1.1, 1.4] Hz", " Hz")
	_assert_near(fn_meas, fn_heave_theory, fn_heave_theory * 0.03, "T3.3 Measured f_n matches theory sqrt(2(kf+kr)/ms)/2pi within 3%", " Hz")
	await _cleanup_node(world_a)

	# (b) 対称減衰 (zeta=0.27) の対数減衰率から実測減衰比を検証
	var sym_specs := base_specs.duplicate(true) as ChassisSuspensionSpecs
	sym_specs.damping_ratio_compression_front = 0.27
	sym_specs.damping_ratio_rebound_front = 0.27
	sym_specs.damping_ratio_compression_rear = 0.27
	sym_specs.damping_ratio_rebound_rear = 0.27

	var world_b := _make_flat_world()
	var chassis_b := _spawn_chassis(world_b, sym_specs, Vector3(0.0, 0.0, 0.0), 1)
	await _step_frames(180)
	var eq_y_b: float = chassis_b.global_position.y
	chassis_b.linear_velocity = Vector3(0.0, -0.35, 0.0)
	var y_hist_b: PackedFloat32Array = PackedFloat32Array()
	for _i in range(240):
		await physics_frame
		y_hist_b.append(chassis_b.global_position.y - eq_y_b)

	var troughs_b: PackedFloat32Array = PackedFloat32Array()
	for i in range(1, y_hist_b.size() - 1):
		if y_hist_b[i] < y_hist_b[i - 1] and y_hist_b[i] <= y_hist_b[i + 1] and y_hist_b[i] < -0.001:
			troughs_b.append(absf(y_hist_b[i]))
	var zeta_meas_sym: float = 0.0
	var log_dec: float = 0.0
	if troughs_b.size() >= 2:
		log_dec = log(troughs_b[0] / troughs_b[1])
		zeta_meas_sym = log_dec / sqrt(TAU * TAU + log_dec * log_dec)
	_assert_true(troughs_b.size() >= 2, "T3.4 Symmetric zeta=0.27 produced >=2 measurable troughs", "count=%d" % troughs_b.size())
	_assert_near(zeta_meas_sym, 0.27, 0.045, "T3.5 Logarithmic decrement measured zeta ≈ 0.27")
	await _cleanup_node(world_b)

	# (c) 実仕様非対称減衰 (zeta_c=0.27 / zeta_r=0.42): 伸び側ダンパー力 > 縮み側 & オーバーシュート抑制
	var world_c := _make_flat_world()
	var chassis_c := _spawn_chassis(world_c, base_specs, Vector3(0.0, 0.0, 0.0), 1)
	await _step_frames(180)
	var eq_y_c: float = chassis_c.global_position.y
	chassis_c.linear_velocity = Vector3(0.0, -0.35, 0.0)
	var max_down_c: float = 0.0
	var max_up_c: float = 0.0
	var comp_ratio_samples: Array[float] = []
	var reb_ratio_samples: Array[float] = []
	for _i in range(180):
		await physics_frame
		var dy: float = chassis_c.global_position.y - eq_y_c
		if dy < -max_down_c:
			max_down_c = -dy
		if dy > max_up_c:
			max_up_c = dy
		var fl: RaycastWheelSuspension = chassis_c.get_wheel(0)
		if fl.is_grounded and absf(fl.compression_velocity_mps) > 0.05:
			var c_eff: float = fl.damper_force_n / fl.compression_velocity_mps
			if fl.compression_velocity_mps > 0.0:
				comp_ratio_samples.append(c_eff)
			else:
				reb_ratio_samples.append(c_eff)

	var avg_c_comp: float = _array_mean(comp_ratio_samples)
	var avg_c_reb: float = _array_mean(reb_ratio_samples)
	var exp_c_comp: float = base_specs.get_damper_compression_ns_per_m(true)
	var exp_c_reb: float = base_specs.get_damper_rebound_ns_per_m(true)
	_assert_near(avg_c_comp, exp_c_comp, exp_c_comp * 0.02, "T3.6 Asymmetric front compression damper F/v ≈ c_comp", " N*s/m")
	_assert_near(avg_c_reb, exp_c_reb, exp_c_reb * 0.02, "T3.7 Asymmetric front rebound damper F/v ≈ c_reb", " N*s/m")
	_assert_true(avg_c_reb > avg_c_comp * 1.4, "T3.8 Rebound damping stronger than compression damping", "c_comp=%.1f c_reb=%.1f" % [avg_c_comp, avg_c_reb])
	_assert_true(max_up_c < max_down_c * 0.45, "T3.9 Rebound overshoot well-damped (<45% of downstroke)", "down=%.2fmm up=%.2fmm" % [max_down_c * 1000.0, max_up_c * 1000.0])

	print("  [METRIC T3] fn_theory=%.4fHz fn_meas=%.4fHz | sym_log_dec=%.4f zeta_meas=%.4f (target 0.27) | asym c_comp=%.1f(exp %.1f) c_reb=%.1f(exp %.1f) N*s/m | down=%.2fmm up=%.2fmm" % [
		fn_heave_theory, fn_meas, log_dec, zeta_meas_sym, avg_c_comp, exp_c_comp, avg_c_reb, exp_c_reb, max_down_c * 1000.0, max_up_c * 1000.0
	])
	await _cleanup_node(world_c)


## -----------------------------------------------------------------------------
## T4: 漸進バンプストップ検証（0.45 m 高所落下）
## -----------------------------------------------------------------------------
func _test_t4_bump_stop_high_drop(base_specs: ChassisSuspensionSpecs, g: float) -> void:
	print("\n--- T4: Progressive Bump Stop (0.45 m Drop Test) ---")
	var world := _make_flat_world()
	var chassis := _spawn_chassis(world, base_specs, Vector3(0.0, 0.45, 0.0), 1)
	var min_y: float = 1e9
	var max_bs_force: float = 0.0
	var max_total_fz: float = 0.0
	var max_droop_raw_mm: float = 0.0
	var min_visual_bottom_y: float = 1e9
	var any_nan: bool = false
	var bs_engaged_frames: int = 0
	var bs_first_droop_mm: float = 0.0
	var bs_first_force_n: float = 0.0

	for _i in range(360): # 6.0 秒
		await physics_frame
		if is_nan(chassis.global_position.y) or is_inf(chassis.global_position.y):
			any_nan = true
			break
		min_y = minf(min_y, chassis.global_position.y)
		max_total_fz = maxf(max_total_fz, chassis.get_total_tire_normal_load_n())
		var frame_has_bs: bool = false
		for w in chassis.get_wheels():
			if is_nan(w.suspension_force_n) or is_inf(w.suspension_force_n):
				any_nan = true
			max_bs_force = maxf(max_bs_force, w.bump_stop_force_n)
			max_droop_raw_mm = maxf(max_droop_raw_mm, w.raw_droop_travel_m * 1000.0)
			if w.bump_stop_force_n > 0.0:
				frame_has_bs = true
				if bs_first_force_n == 0.0:
					bs_first_droop_mm = w.raw_droop_travel_m * 1000.0
					bs_first_force_n = w.bump_stop_force_n
			var pivot := w.get_visual_pivot()
			if pivot != null:
				min_visual_bottom_y = minf(min_visual_bottom_y, pivot.global_position.y - w.wheel_radius_m)
		if frame_has_bs:
			bs_engaged_frames += 1

	var final_y: float = chassis.global_position.y
	var final_speed: float = chassis.linear_velocity.length()
	var exp_fz: float = base_specs.total_curb_mass_kg * g

	_assert_true(not any_nan, "T4.1 No NaN/Inf during 0.45 m high drop")
	_assert_true(max_bs_force > 500.0 and max_bs_force < 80000.0 and bs_engaged_frames >= 2, "T4.2 Progressive bump stop engaged without force explosion", "max_bs=%.1fN frames=%d" % [max_bs_force, bs_engaged_frames])
	_assert_true(max_total_fz > exp_fz * 2.0 and max_total_fz < exp_fz * 12.0, "T4.3 Peak total load physically bounded", "peak_Fz=%.1fN (%.2fG)" % [max_total_fz, max_total_fz / exp_fz])
	_assert_true(min_y > -0.18, "T4.4 No bottom-out ground penetration on chassis", "min_y=%.4fm" % min_y)
	_assert_true(min_visual_bottom_y > -0.09, "T4.5 Wheel visual bottom stays bounded during severe drop", "min_tire_bottom_y=%.4fm" % min_visual_bottom_y)
	_assert_near(final_y, 0.0, 0.005, "T4.6 Settles back to 1G ride height after 0.45 m drop", " m")
	_assert_true(final_speed < 0.01, "T4.7 Settled velocity < 0.01 m/s after drop", "v=%.5fm/s" % final_speed)
	print("  [METRIC T4] min_y=%.4fm max_raw_droop=%.2fmm | bs_frames=%d first(%.1fmm)=%.1fN max_bs_1wheel=%.1fN | peak_Fz=%.1fN (%.2fG) | final_y=%.5fm final_v=%.5fm/s" % [
		min_y, max_droop_raw_mm, bs_engaged_frames, bs_first_droop_mm, bs_first_force_n, max_bs_force, max_total_fz, max_total_fz / exp_fz, final_y, final_speed
	])
	await _cleanup_node(world)


## -----------------------------------------------------------------------------
## T5: アンチロールバー（ARB OFF vs ON）ロール角・左右荷重移動 A/B 比較
## -----------------------------------------------------------------------------
func _test_t5_arb_ab_comparison(base_specs: ChassisSuspensionSpecs, g: float) -> void:
	print("\n--- T5: Anti-Roll Bar (ARB OFF vs ON) Roll Angle & Load Transfer ---")
	var m_s: float = base_specs.get_sprung_mass_kg()
	var h_cg: float = base_specs.sprung_com_local_m.y
	# (a) 0.35G 相当ロールモーメント: ARB OFF/ON ともにバンプストップ未到達の純粋線形領域で理論式と厳密比較
	var ay_lin: float = 0.35
	var roll_torque_lin: float = ay_lin * m_s * g * h_cg
	var res_off_lin: Dictionary = await _measure_steady_roll(base_specs, false, roll_torque_lin)
	var res_on_lin: Dictionary = await _measure_steady_roll(base_specs, true, roll_torque_lin)

	var theory_off_lin: float = base_specs.get_theoretical_roll_gradient_deg_per_g(false, g) * ay_lin
	var theory_on_lin: float = base_specs.get_theoretical_roll_gradient_deg_per_g(true, g) * ay_lin
	var act_off_lin: float = absf(float(res_off_lin["roll_deg"]))
	var act_on_lin: float = absf(float(res_on_lin["roll_deg"]))

	_assert_near(act_off_lin, theory_off_lin, 0.12, "T5.1 ARB OFF roll angle at 0.35G (linear region) matches theory", " deg")
	_assert_near(act_on_lin, theory_on_lin, 0.12, "T5.2 ARB ON roll angle at 0.35G (linear region) matches theory", " deg")
	_assert_true(act_on_lin < act_off_lin * 0.60, "T5.3 ARB ON reduces linear roll angle by >40%", "OFF=%.3fdeg ON=%.3fdeg ratio=%.3f" % [act_off_lin, act_on_lin, act_on_lin / maxf(act_off_lin, 0.001)])

	# (b) 0.50G 相当ロールモーメント: ARB ON は依然線形 (2.52 deg)、ARB OFF は外輪バンプストップ到達で漸進抑制
	var ay_hi: float = 0.50
	var roll_torque_hi: float = ay_hi * m_s * g * h_cg
	var res_off_hi: Dictionary = await _measure_steady_roll(base_specs, false, roll_torque_hi)
	var res_on_hi: Dictionary = await _measure_steady_roll(base_specs, true, roll_torque_hi)
	var theory_on_hi: float = base_specs.get_theoretical_roll_gradient_deg_per_g(true, g) * ay_hi
	var act_off_hi: float = absf(float(res_off_hi["roll_deg"]))
	var act_on_hi: float = absf(float(res_on_hi["roll_deg"]))

	_assert_near(act_on_hi, theory_on_hi, 0.15, "T5.4 ARB ON roll angle at 0.50G stays linear and matches theory", " deg")
	_assert_true(act_on_hi < act_off_hi * 0.65, "T5.5 ARB ON reduces 0.50G roll angle by >35%", "OFF=%.3fdeg ON=%.3fdeg" % [act_off_hi, act_on_hi])

	# 左右荷重移動: フロント ARB > リア ARB のため、ARB ON で前軸荷重移動割合が増える
	var front_share_off: float = float(res_off_lin["front_lt_share"])
	var front_share_on: float = float(res_on_lin["front_lt_share"])
	_assert_true(front_share_on > front_share_off + 0.05, "T5.6 Front-biased ARB shifts roll load transfer toward front axle", "front_share OFF=%.3f ON=%.3f" % [front_share_off, front_share_on])

	# 総左右荷重移動（モーメント釣合い: ΔFz_tot * (t/2) ≈ M_roll + m_s*g*h_cg*sin(phi)）
	var t_avg: float = 0.5 * (base_specs.track_front_m + base_specs.track_rear_m)
	var exp_lt_on: float = (roll_torque_hi + m_s * g * h_cg * sin(deg_to_rad(act_on_hi))) / (t_avg * 0.5)
	var act_lt_on: float = float(res_on_hi["total_lr_diff_n"])
	_assert_near(act_lt_on, exp_lt_on, exp_lt_on * 0.05, "T5.7 ARB ON lateral load transfer matches roll moment balance", " N")

	print("  [METRIC T5 @0.35G linear] ARB OFF: roll=%.3fdeg (theory %.3fdeg) F_share=%.1f%% | ARB ON: roll=%.3fdeg (theory %.3fdeg) F_share=%.1f%%" % [
		act_off_lin, theory_off_lin, front_share_off * 100.0, act_on_lin, theory_on_lin, front_share_on * 100.0
	])
	print("  [METRIC T5 @0.50G M=%.1fN*m] ARB OFF: roll=%.3fdeg (bs_engaged) dFz_F=%.1fN dFz_R=%.1fN | ARB ON: roll=%.3fdeg (theory %.3fdeg) dFz_F=%.1fN dFz_R=%.1fN (F_share=%.1f%%)" % [
		roll_torque_hi,
		act_off_hi, float(res_off_hi["dfz_front"]), float(res_off_hi["dfz_rear"]),
		act_on_hi, theory_on_hi, float(res_on_hi["dfz_front"]), float(res_on_hi["dfz_rear"]), float(res_on_hi["front_lt_share"]) * 100.0,
	])


func _measure_steady_roll(base_specs: ChassisSuspensionSpecs, arb_on: bool, roll_torque_nm: float) -> Dictionary:
	var specs := base_specs.duplicate(true) as ChassisSuspensionSpecs
	specs.arb_enabled = arb_on
	var world := _make_flat_world()
	var chassis := _spawn_chassis(world, specs, Vector3(0.0, 0.0, 0.0), 1)
	await _step_frames(120)
	for _i in range(240): # 4 秒間定常ロールモーメント印加（+Z 軸回り）
		chassis.apply_torque(Vector3(0.0, 0.0, roll_torque_nm))
		await physics_frame
	var wheels := chassis.get_wheels()
	var dfz_f: float = absf(wheels[0].tire_normal_load_n - wheels[1].tire_normal_load_n)
	var dfz_r: float = absf(wheels[2].tire_normal_load_n - wheels[3].tire_normal_load_n)
	var total_diff: float = dfz_f + dfz_r
	var result := {
		"roll_deg": chassis.get_roll_angle_deg(),
		"dfz_front": dfz_f,
		"dfz_rear": dfz_r,
		"total_lr_diff_n": total_diff,
		"front_lt_share": dfz_f / maxf(total_diff, 1.0),
	}
	await _cleanup_node(world)
	return result


## -----------------------------------------------------------------------------
## T6: エネルギー単調減衰（0.30 m 落下）＆ 60 秒連続静止非発散検証
## -----------------------------------------------------------------------------
func _test_t6_energy_and_60s_stability(base_specs: ChassisSuspensionSpecs, g: float) -> void:
	print("\n--- T6: Mechanical Energy Monotonic Decay & 60-Second Static Stability ---")
	var world := _make_flat_world()
	var chassis := _spawn_chassis(world, base_specs, Vector3(0.0, 0.30, 0.0), 1)
	await physics_frame
	var e_init: float = float(chassis.get_mechanical_energy_summary()["total_energy_j"])
	var prev_e: float = e_init
	var max_single_step_inc_j: float = 0.0
	var max_e_seen: float = e_init
	var e_samples: Array[float] = []

	# 落下＋減衰 6 秒間 (360 フレーム)
	for f in range(360):
		await physics_frame
		var e_now: float = float(chassis.get_mechanical_energy_summary()["total_energy_j"])
		max_e_seen = maxf(max_e_seen, e_now)
		var inc: float = e_now - prev_e
		if inc > max_single_step_inc_j:
			max_single_step_inc_j = inc
		prev_e = e_now
		if f == 0 or f == 30 or f == 60 or f == 120 or f == 240 or f == 359:
			e_samples.append(e_now)

	var e_after_6s: float = prev_e
	var y_after_6s: float = chassis.global_position.y

	# そのまま 60 秒連続静止 (60 Hz * 60 s = 3600 フレーム)
	var max_y_drift_60s: float = 0.0
	var max_v_60s: float = 0.0
	var max_w_60s: float = 0.0
	var min_e_60s: float = e_after_6s
	var max_e_60s: float = e_after_6s
	for _f in range(3600):
		await physics_frame
		max_y_drift_60s = maxf(max_y_drift_60s, absf(chassis.global_position.y - y_after_6s))
		max_v_60s = maxf(max_v_60s, chassis.linear_velocity.length())
		max_w_60s = maxf(max_w_60s, chassis.angular_velocity.length())
		var e_cur: float = float(chassis.get_mechanical_energy_summary()["total_energy_j"])
		min_e_60s = minf(min_e_60s, e_cur)
		max_e_60s = maxf(max_e_60s, e_cur)

	var e_after_66s: float = float(chassis.get_mechanical_energy_summary()["total_energy_j"])
	var fz_after_66s: float = chassis.get_total_tire_normal_load_n()
	var exp_fz: float = base_specs.total_curb_mass_kg * g

	# 離散シンプレクティック Euler の 1 ステップ微揺らぎ（< 3% of initial drop energy ~2700 J → < 60 J）以外は増えず、初期エネルギーを超過しないこと
	_assert_true(max_e_seen <= e_init + 25.0, "T6.1 Mechanical energy never exceeds initial drop energy (+25J discrete tol)", "init=%.2fJ max=%.2fJ" % [e_init, max_e_seen])
	_assert_true(e_after_6s < e_init - 500.0, "T6.2 Damper dissipates drop energy cleanly (>500 J dissipated)", "init=%.2fJ after6s=%.2fJ dissipated=%.2fJ" % [e_init, e_after_6s, e_init - e_after_6s])
	_assert_true(max_y_drift_60s < 0.0005, "T6.3 60-second static ride-height drift < 0.5 mm", "max_drift=%.6fm" % max_y_drift_60s)
	_assert_true(max_v_60s < 0.002 and max_w_60s < 0.002, "T6.4 60-second static velocity/angular velocity < 0.002", "max_v=%.6f max_w=%.6f" % [max_v_60s, max_w_60s])
	_assert_true((max_e_60s - min_e_60s) < 1.0, "T6.5 60-second static energy band < 1.0 J (zero energy injection)", "span=%.5fJ (%.2f -> %.2f J)" % [max_e_60s - min_e_60s, e_after_6s, e_after_66s])
	_assert_near(fz_after_66s, exp_fz, exp_fz * 0.005, "T6.6 60-second static sum(F_z) still equals m*g (<0.5%)", " N")

	print("  [METRIC T6] E_init=%.2fJ E_max=%.2fJ max_step_inc=%.2fJ E@6s=%.2fJ E@66s=%.2fJ | 60s_drift=%.6fm max_v=%.6fm/s max_w=%.6frad/s E_span=%.5fJ" % [
		e_init, max_e_seen, max_single_step_inc_j, e_after_6s, e_after_66s, max_y_drift_60s, max_v_60s, max_w_60s, max_e_60s - min_e_60s
	])
	await _cleanup_node(world)


## -----------------------------------------------------------------------------
## T7: 物理ステップ間隔比較（60 Hz / 120 Hz / 240 Hz ＋ 60 Hz substeps=1,2,4）
## -----------------------------------------------------------------------------
func _test_t7_timestep_comparison(base_specs: ChassisSuspensionSpecs, g: float) -> void:
	print("\n--- T7: Physics Timestep Comparison (60 / 120 / 240 Hz & Substeps) ---")
	var configs: Array[Dictionary] = [
		{"label": "60Hz_sub1", "tps": 60, "substeps": 1},
		{"label": "120Hz_sub1", "tps": 120, "substeps": 1},
		{"label": "240Hz_sub1", "tps": 240, "substeps": 1},
		{"label": "60Hz_sub2", "tps": 60, "substeps": 2},
		{"label": "60Hz_sub4", "tps": 60, "substeps": 4},
	]
	var results: Dictionary = {}
	var exp_fz: float = base_specs.total_curb_mass_kg * g

	for cfg in configs:
		var lbl: String = str(cfg["label"])
		var tps: int = int(cfg["tps"])
		var sub: int = int(cfg["substeps"])
		Engine.physics_ticks_per_second = tps
		await physics_frame
		var world := _make_flat_world()
		var chassis := _spawn_chassis(world, base_specs, Vector3(0.0, 0.30, 0.0), sub)
		var total_steps: int = tps * 4 # 同一 4.0 秒間
		var min_y: float = 1e9
		var peak_fz: float = 0.0
		var peak_bs: float = 0.0
		for _i in range(total_steps):
			await physics_frame
			min_y = minf(min_y, chassis.global_position.y)
			peak_fz = maxf(peak_fz, chassis.get_total_tire_normal_load_n())
			for w in chassis.get_wheels():
				peak_bs = maxf(peak_bs, w.bump_stop_force_n)
		var r := {
			"min_y": min_y,
			"peak_fz": peak_fz,
			"peak_bs": peak_bs,
			"final_y": chassis.global_position.y,
			"final_fz": chassis.get_total_tire_normal_load_n(),
			"final_e": float(chassis.get_mechanical_energy_summary()["total_energy_j"]),
			"final_v": chassis.linear_velocity.length(),
		}
		results[lbl] = r
		print("  [METRIC T7 %s] min_y=%.5fm peak_Fz=%.1fN peak_bs=%.1fN | final_y=%.5fm final_Fz=%.2fN final_E=%.2fJ final_v=%.5fm/s" % [
			lbl, r["min_y"], r["peak_fz"], r["peak_bs"], r["final_y"], r["final_fz"], r["final_e"], r["final_v"]
		])
		await _cleanup_node(world)

	Engine.physics_ticks_per_second = 60
	await physics_frame

	# 60 / 120 / 240 Hz 間の収束車高差 < 1.0 mm、収束荷重誤差 < 0.5%、ピーク沈み込み差 < 15 mm
	var r60: Dictionary = results["60Hz_sub1"]
	var r120: Dictionary = results["120Hz_sub1"]
	var r240: Dictionary = results["240Hz_sub1"]
	var r60s4: Dictionary = results["60Hz_sub4"]

	var dy_60_240_mm: float = absf(float(r60["final_y"]) - float(r240["final_y"])) * 1000.0
	var dy_120_240_mm: float = absf(float(r120["final_y"]) - float(r240["final_y"])) * 1000.0
	var dmin_60_240_mm: float = absf(float(r60["min_y"]) - float(r240["min_y"])) * 1000.0
	var dmin_sub4_240_mm: float = absf(float(r60s4["min_y"]) - float(r240["min_y"])) * 1000.0

	_assert_true(dy_60_240_mm < 1.0 and dy_120_240_mm < 1.0, "T7.1 Converged ride height consistent across 60/120/240 Hz (<1.0 mm)", "d60-240=%.4fmm d120-240=%.4fmm" % [dy_60_240_mm, dy_120_240_mm])
	_assert_true(
		absf(float(r60["final_fz"]) - exp_fz) / exp_fz < 0.005
		and absf(float(r120["final_fz"]) - exp_fz) / exp_fz < 0.005
		and absf(float(r240["final_fz"]) - exp_fz) / exp_fz < 0.005,
		"T7.2 All 60/120/240 Hz converge to m*g within 0.5%",
		"60Hz=%.1fN 120Hz=%.1fN 240Hz=%.1fN" % [r60["final_fz"], r120["final_fz"], r240["final_fz"]]
	)
	_assert_true(dmin_60_240_mm < 15.0, "T7.3 Peak drop compression 60 Hz vs 240 Hz within 15 mm", "diff=%.2fmm" % dmin_60_240_mm)
	_assert_true(dmin_sub4_240_mm < 12.0, "T7.4 60 Hz substeps=4 tracks 240 Hz reference closely (<12 mm)", "diff=%.2fmm" % dmin_sub4_240_mm)
	_assert_true(float(r60["final_v"]) < 0.01 and float(r120["final_v"]) < 0.01 and float(r240["final_v"]) < 0.01, "T7.5 All timesteps settle cleanly (v < 0.01 m/s)")


## -----------------------------------------------------------------------------
## T8: データ駆動車種差検証（コード無変更で SUV / FR スポーツへ差し替え）
## -----------------------------------------------------------------------------
func _test_t8_data_driven_vehicles(g: float) -> void:
	print("\n--- T8: Data-Driven Vehicle Variety (SUV & FR Sports without code change) ---")
	# 車種 A: 重め AWD SUV (1650 kg, 重心高 0.66 m, 前後配分 52:48, fn≈1.18/1.24 Hz)
	var suv := ChassisSuspensionSpecs.new()
	suv.specs_id = "test_awd_suv"
	suv.drivetrain_layout = ChassisSuspensionSpecs.DrivetrainLayout.AWD
	suv.powertrain_architecture = ChassisSuspensionSpecs.PowertrainArchitecture.HEV
	suv.transmission_architecture = ChassisSuspensionSpecs.TransmissionArchitecture.CVT
	suv.total_curb_mass_kg = 1650.0
	suv.unsprung_mass_front_wheel_kg = 40.0
	suv.unsprung_mass_rear_wheel_kg = 38.0
	suv.wheel_front_z_m = 1.35
	suv.wheel_rear_z_m = -1.35 # WB = 2.70 m
	suv.track_front_m = 1.60
	suv.track_rear_m = 1.60
	suv.sprung_com_local_m = Vector3(0.0, 0.66, 0.054) # (0.054 - (-1.35))/2.70 = 0.52 (52:48)
	suv.wheel_radius_m = 0.355
	suv.max_droop_length_front_m = 0.420
	suv.max_droop_length_rear_m = 0.420
	suv.max_travel_front_m = 0.180
	suv.max_travel_rear_m = 0.180
	suv.bump_stop_start_travel_front_m = 0.145
	suv.bump_stop_start_travel_rear_m = 0.145
	# m_s = 1650 - 156 = 1494 kg -> m_sf = 388.44, m_sr = 358.56
	# k_f = (2pi*1.18)^2 * 388.44 = 21350 N/m -> d_tot=178.3mm, preload=113mm -> droop=65.3mm
	# k_r = (2pi*1.24)^2 * 358.56 = 21770 N/m -> d_tot=161.4mm, preload=96mm -> droop=65.4mm
	suv.spring_stiffness_front_n_per_m = 21350.0
	suv.spring_stiffness_rear_n_per_m = 21770.0
	suv.spring_preload_front_m = 0.113
	suv.spring_preload_rear_m = 0.096
	suv.mount_height_front_m = 0.355 + (0.420 - 0.0653) # 0.7097
	suv.mount_height_rear_m = 0.355 + (0.420 - 0.0654)

	# 車種 B: 軽量 FR スポーツ (1120 kg, 重心高 0.44 m, 前後配分 50:50, fn≈1.65/1.72 Hz)
	var sport := ChassisSuspensionSpecs.new()
	sport.specs_id = "test_fr_sport"
	sport.drivetrain_layout = ChassisSuspensionSpecs.DrivetrainLayout.RWD
	sport.powertrain_architecture = ChassisSuspensionSpecs.PowertrainArchitecture.GASOLINE
	sport.transmission_architecture = ChassisSuspensionSpecs.TransmissionArchitecture.MT
	sport.total_curb_mass_kg = 1120.0
	sport.unsprung_mass_front_wheel_kg = 26.0
	sport.unsprung_mass_rear_wheel_kg = 28.0
	sport.wheel_front_z_m = 1.25
	sport.wheel_rear_z_m = -1.25 # WB = 2.50 m
	sport.track_front_m = 1.52
	sport.track_rear_m = 1.54
	sport.sprung_com_local_m = Vector3(0.0, 0.44, 0.0) # 50:50
	sport.wheel_radius_m = 0.310
	sport.max_droop_length_front_m = 0.310
	sport.max_droop_length_rear_m = 0.310
	sport.max_travel_front_m = 0.115
	sport.max_travel_rear_m = 0.115
	sport.bump_stop_start_travel_front_m = 0.090
	sport.bump_stop_start_travel_rear_m = 0.090
	# m_s = 1120 - 108 = 1012 kg -> m_sf = m_sr = 253.0 kg
	# k_f = (2pi*1.65)^2 * 253 = 27190 -> d_tot=91.2mm, preload=51mm -> droop=40.2mm
	# k_r = (2pi*1.72)^2 * 253 = 29545 -> d_tot=83.9mm, preload=44mm -> droop=39.9mm
	sport.spring_stiffness_front_n_per_m = 27190.0
	sport.spring_stiffness_rear_n_per_m = 29545.0
	sport.spring_preload_front_m = 0.051
	sport.spring_preload_rear_m = 0.044
	sport.mount_height_front_m = 0.310 + (0.310 - 0.0402)
	sport.mount_height_rear_m = 0.310 + (0.310 - 0.0399)

	var world := _make_flat_world()
	# 1 インスタンスに対し apply_chassis_specs() 差し替えで車種差が自然に出ることも検証
	var chassis := _spawn_chassis(world, suv, Vector3(0.0, 0.05, 0.0), 1)
	await _step_frames(240)
	var suv_fz: float = chassis.get_total_tire_normal_load_n()
	var suv_hcg: float = chassis.get_com_height_above_ground_m()
	var suv_f_frac: float = (chassis.get_wheel(0).suspension_force_n + chassis.get_wheel(1).suspension_force_n) / maxf(chassis.get_total_suspension_force_n(), 1.0)
	var suv_droop_mm: float = chassis.get_wheel(0).droop_travel_m * 1000.0
	var suv_fn_f: float = suv.get_front_natural_frequency_hz()

	_assert_near(suv_fz, 1650.0 * g, 1650.0 * g * 0.005, "T8.1 SUV sum(F_z) ≈ 1650*g (<0.5%)", " N")
	_assert_near(suv_f_frac, 0.52, 0.008, "T8.2 SUV front sprung weight fraction ≈ 52%")
	_assert_near(suv_hcg, 0.66, 0.008, "T8.3 SUV ground-referenced h_cg ≈ 0.66 m", " m")
	_assert_near(suv_droop_mm, suv.get_theoretical_static_droop_front_m(g) * 1000.0, 1.5, "T8.4 SUV front static droop matches theory", " mm")

	# ランタイム差し替えで FR スポーツへ切替
	chassis.apply_chassis_specs(sport)
	chassis.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.05, 0.0)))
	await _step_frames(240)
	var sp_fz: float = chassis.get_total_tire_normal_load_n()
	var sp_hcg: float = chassis.get_com_height_above_ground_m()
	var sp_f_frac: float = (chassis.get_wheel(0).suspension_force_n + chassis.get_wheel(1).suspension_force_n) / maxf(chassis.get_total_suspension_force_n(), 1.0)
	var sp_droop_mm: float = chassis.get_wheel(0).droop_travel_m * 1000.0
	var sp_fn_f: float = sport.get_front_natural_frequency_hz()

	_assert_near(sp_fz, 1120.0 * g, 1120.0 * g * 0.005, "T8.5 FR Sport sum(F_z) ≈ 1120*g (<0.5%)", " N")
	_assert_near(sp_f_frac, 0.50, 0.008, "T8.6 FR Sport front sprung weight fraction ≈ 50%")
	_assert_near(sp_hcg, 0.44, 0.008, "T8.7 FR Sport ground-referenced h_cg ≈ 0.44 m", " m")
	_assert_near(sp_droop_mm, sport.get_theoretical_static_droop_front_m(g) * 1000.0, 1.5, "T8.8 FR Sport front static droop matches theory", " mm")
	_assert_true(suv_hcg > sp_hcg + 0.15 and sp_fn_f > suv_fn_f + 0.35 and suv_droop_mm > sp_droop_mm + 15.0, "T8.9 Distinct physical response across vehicle specs without code change")

	print("  [METRIC T8] SUV: Fz=%.1fN F_frac=%.2f%% h_cg=%.4fm droop=%.2fmm fn_f=%.2fHz | Sport: Fz=%.1fN F_frac=%.2f%% h_cg=%.4fm droop=%.2fmm fn_f=%.2fHz" % [
		suv_fz, suv_f_frac * 100.0, suv_hcg, suv_droop_mm, suv_fn_f,
		sp_fz, sp_f_frac * 100.0, sp_hcg, sp_droop_mm, sp_fn_f,
	])
	await _cleanup_node(world)


## -----------------------------------------------------------------------------
## T9: 隔離試作シーン（phase8b_suspension_prototype.tscn）段差・坂道・描画負荷
## -----------------------------------------------------------------------------
func _test_t9_prototype_scene_and_terrain(g: float) -> void:
	print("\n--- T9: Prototype Scene Load, Bump/Slope Terrain & Light Budget ---")
	var packed := load(PROTOTYPE_SCENE_PATH) as PackedScene
	_assert_true(packed != null, "T9.1 Load phase8b_suspension_prototype.tscn")
	if packed == null:
		return
	var scene := packed.instantiate()
	root.add_child(scene)
	await _step_frames(180)

	var chassis := scene.get_node_or_null("ChassisPrototype") as SuspensionChassisPrototype
	_assert_true(chassis != null, "T9.2 ChassisPrototype node exists in prototype scene")
	if chassis == null:
		await _cleanup_node(scene)
		return

	# 動的ライト確認（SpotLight3D/OmniLight3D 0 個、DirectionalLight3D 影なし）
	var spot_omni_count: int = 0
	var dir_shadow_count: int = 0
	for n in _collect_all_nodes(scene):
		if n is SpotLight3D or n is OmniLight3D:
			spot_omni_count += 1
		elif n is DirectionalLight3D and (n as DirectionalLight3D).shadow_enabled:
			dir_shadow_count += 1
	_assert_true(spot_omni_count == 0 and dir_shadow_count == 0, "T9.3 Lightweight Compatibility Renderer lighting (0 Spot/Omni, 0 shadow)", "spot_omni=%d shadow=%d" % [spot_omni_count, dir_shadow_count])

	# 段差乗り上げ（SpeedBumpLow z=12, height=0.06m）: 初速 6 m/s で平坦路から通過
	chassis.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 7.0)))
	await _step_frames(10)
	chassis.linear_velocity = Vector3(0.0, 0.0, 6.0)
	var max_fl_droop_bump: float = 0.0
	var bump_contacted: bool = false
	for _i in range(120):
		await physics_frame
		var fl: RaycastWheelSuspension = chassis.get_wheel(0)
		max_fl_droop_bump = maxf(max_fl_droop_bump, fl.droop_travel_m * 1000.0)
		if fl.is_grounded and fl.contact_point_world.y > 0.03:
			bump_contacted = true
	_assert_true(bump_contacted and max_fl_droop_bump > 70.0 and max_fl_droop_bump <= 140.1, "T9.4 SpeedBumpLow traversal compresses suspension smoothly within travel", "max_FL_droop=%.2fmm" % max_fl_droop_bump)

	# 坂道（SlopeRamp x=18, z=15, 傾斜角 ~5.71 deg）上に配置して 4 輪接地・法線整合を確認
	# SlopeRamp 中心 (18, 1.25, 15), thickness=0.5 -> 上面中心 y ≈ 1.25 + 0.25/cos(5.71°) ≈ 1.501
	var slope_angle: float = atan2(0.0995037, 0.995037)
	var slope_basis := Basis(Vector3.RIGHT, -slope_angle)
	chassis.teleport_to(Transform3D(slope_basis, Vector3(18.0, 1.55, 15.0)))
	await _step_frames(30) # 0.5 秒（坂道接地直後の姿勢と法線荷重を確認）
	var grounded_slope: int = chassis.get_grounded_wheel_count()
	var slope_pitch: float = chassis.get_pitch_angle_deg()
	var slope_susp_n: float = chassis.get_total_suspension_force_n()
	var exp_slope_susp: float = chassis.chassis_specs.get_sprung_mass_kg() * g * cos(slope_angle)
	_assert_true(grounded_slope == 4, "T9.5 All 4 wheels grounded on SlopeRamp", "grounded=%d" % grounded_slope)
	_assert_near(absf(slope_pitch), rad_to_deg(slope_angle), 1.5, "T9.6 Chassis pitch aligns with 5.71 deg ramp slope", " deg")
	_assert_near(slope_susp_n, exp_slope_susp, exp_slope_susp * 0.12, "T9.7 Normal suspension force ≈ m_s*g*cos(theta) on ramp", " N")

	print("  [METRIC T9] bump_FL_max_droop=%.2fmm | slope_grounded=%d pitch=%.2fdeg (ramp %.2fdeg) F_susp=%.1fN (exp m_s*g*cos=%.1fN)" % [
		max_fl_droop_bump, grounded_slope, slope_pitch, rad_to_deg(slope_angle), slope_susp_n, exp_slope_susp
	])
	await _cleanup_node(scene)


## -----------------------------------------------------------------------------
## T10: レビュー指摘回帰検証（右手系 wheel_right / ダンパー厳密受動性 / 片輪段差収束 / 無可視化スピン / 斜面バネ下荷重 / サブステップ回転重心整合）
## -----------------------------------------------------------------------------
func _test_t10_review_regressions(base_specs: ChassisSuspensionSpecs, g: float) -> void:
	print("\n--- T10: Code Review Regressions ---")
	var world := _make_flat_world()
	# 片輪段差（左輪のみ通過: x=[0.15, 1.35], z=8.0, height=0.07m）
	var one_side_bump := StaticBody3D.new()
	one_side_bump.name = "OneSideBump"
	one_side_bump.position = Vector3(0.75, 0.035, 8.0)
	var bump_shape := CollisionShape3D.new()
	var bump_box := BoxShape3D.new()
	bump_box.size = Vector3(1.2, 0.07, 0.9)
	bump_shape.shape = bump_box
	one_side_bump.add_child(bump_shape)
	world.add_child(one_side_bump)

	var chassis := _spawn_chassis(world, base_specs, Vector3(0.0, 0.0, 0.0), 1)
	await _step_frames(120)

	# T10.1: get_wheel_right_world() 符号規約（+Z前/+Y上/+X左 → 右=-X, fwd x up == right）
	var fl: RaycastWheelSuspension = chassis.get_wheel(0)
	fl.steer_angle_rad = 0.0
	var fwd0: Vector3 = fl.get_wheel_forward_world(Basis.IDENTITY)
	var right0: Vector3 = fl.get_wheel_right_world(Basis.IDENTITY)
	fl.steer_angle_rad = PI * 0.5
	var fwd90: Vector3 = fl.get_wheel_forward_world(Basis.IDENTITY)
	var right90: Vector3 = fl.get_wheel_right_world(Basis.IDENTITY)
	fl.steer_angle_rad = 0.0
	_assert_true(
		right0.distance_to(Vector3(-1.0, 0.0, 0.0)) < 1e-5
		and right90.distance_to(Vector3(0.0, 0.0, 1.0)) < 1e-5
		and fwd0.cross(Vector3.UP).distance_to(right0) < 1e-5
		and fwd90.cross(Vector3.UP).distance_to(right90) < 1e-5,
		"T10.1 get_wheel_right_world follows right-handed fwd x up (-X straight, +Z at +90deg left steer)",
		"r0=%s r90=%s" % [str(right0), str(right90)]
	)

	# T10.2: 傾斜・回転時のダンパー厳密受動性: (F_damper * n) · v_contact <= 0（ロール＋ピッチ複合励振）
	chassis.angular_velocity = Vector3(0.45, 0.0, 0.65)
	chassis.linear_velocity = Vector3(0.0, -0.20, 0.0)
	var max_damper_power_w: float = -1e9
	var e_exc_init: float = float(chassis.get_mechanical_energy_summary()["total_energy_j"])
	for _i in range(180):
		await physics_frame
		var com_w: Vector3 = chassis.get_com_world_position()
		for w in chassis.get_wheels():
			if w.is_grounded:
				var r_arm: Vector3 = w.contact_point_world - com_w
				var v_c: Vector3 = chassis.linear_velocity + chassis.angular_velocity.cross(r_arm)
				var f_d: Vector3 = w.contact_normal_world * w.damper_force_n
				max_damper_power_w = maxf(max_damper_power_w, f_d.dot(v_c))
	var e_exc_end: float = float(chassis.get_mechanical_energy_summary()["total_energy_j"])
	_assert_true(max_damper_power_w < 25.0 and e_exc_end < e_exc_init, "T10.2 Damper stays passive and dissipates energy under combined roll+pitch rotation", "max_post_power=%.4fW E=%.2f->%.2fJ" % [max_damper_power_w, e_exc_init, e_exc_end])

	# T10.3: build_debug_visuals=false でも spin_angle_rad が更新される
	var headless_wheel := RaycastWheelSuspension.new()
	headless_wheel.angular_velocity_rad_s = 12.0
	headless_wheel.sync_visuals(0.1)
	_assert_near(headless_wheel.spin_angle_rad, 1.2, 1e-4, "T10.3 spin_angle_rad integrates even when build_debug_visuals=false", " rad")
	headless_wheel.free()

	# T10.4: 片輪段差通過後のロール振動と鉛直・回転エネルギーが発散せず減衰収束
	chassis.teleport_to(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 3.0)))
	await _step_frames(60)
	chassis.linear_velocity = Vector3(0.0, 0.0, 5.5)
	var peak_roll_bump: float = 0.0
	var e_after_bump: float = 0.0
	for f in range(300):
		await physics_frame
		peak_roll_bump = maxf(peak_roll_bump, absf(chassis.get_roll_angle_deg()))
		if f == 120:
			var es: Dictionary = chassis.get_mechanical_energy_summary()
			e_after_bump = float(es["total_energy_j"]) - 0.5 * chassis.mass * (chassis.linear_velocity.z * chassis.linear_velocity.z)
	var final_roll_bump: float = absf(chassis.get_roll_angle_deg())
	var es_end: Dictionary = chassis.get_mechanical_energy_summary()
	var e_end_vert: float = float(es_end["total_energy_j"]) - 0.5 * chassis.mass * (chassis.linear_velocity.z * chassis.linear_velocity.z)
	_assert_true(
		peak_roll_bump > 0.5 and final_roll_bump < 0.15 and e_end_vert <= e_after_bump + 5.0,
		"T10.4 One-wheel bump roll & vertical energy decay cleanly after clearing bump",
		"peak_roll=%.3fdeg final_roll=%.4fdeg E_vert=%.2f->%.2fJ" % [peak_roll_bump, final_roll_bump, e_after_bump, e_end_vert]
	)

	# T10.5: 斜面バネ下垂直荷重 m_u * g * cos(30 deg) の厳密整合
	var slope_wheel := RaycastWheelSuspension.new()
	slope_wheel.configure_from_specs(base_specs, "FL", true, true, [])
	slope_wheel.is_grounded = true
	slope_wheel.contact_normal_world = Vector3(0.0, cos(deg_to_rad(30.0)), sin(deg_to_rad(30.0))).normalized()
	slope_wheel.raw_droop_travel_m = 0.0
	slope_wheel.free_compression_m = 0.0
	slope_wheel.bump_stop_compression_m = 0.0
	slope_wheel.compression_velocity_mps = 0.0
	slope_wheel.evaluate_forces(0.0, 1.0 / 60.0, g)
	var exp_unsprung_30: float = base_specs.unsprung_mass_front_wheel_kg * g * cos(deg_to_rad(30.0))
	_assert_near(slope_wheel.tire_normal_load_n, exp_unsprung_30, 0.05, "T10.5 Unsprung tire normal load scales by cos(slope) on 30 deg incline", " N")
	slope_wheel.free()

	# T10.6: Phase 8-C フック (external_wheel_force_callback) が substeps=4 で毎輪・毎サブステップ呼び出され F = m*a を満たす
	var hook_state := {"calls": 0}
	var hook_force_n: float = 500.0 # 各輪 500 N × 4 = 2000 N (+Z) → a = 2000 / 940 = 2.1277 m/s^2
	var chassis_hook := _spawn_chassis(world, base_specs, Vector3(15.0, 0.0, 0.0), 4)
	await _step_frames(90)
	chassis_hook.external_wheel_force_callback = func(
		_w: RaycastWheelSuspension, _xf: Transform3D, _lv: Vector3, _av: Vector3, _sdt: float
	) -> Vector3:
		hook_state["calls"] = int(hook_state["calls"]) + 1
		return Vector3(0.0, 0.0, hook_force_n)
	var v0_z: float = chassis_hook.linear_velocity.z
	await _step_frames(30) # 0.50 秒間加速
	var dv_z: float = chassis_hook.linear_velocity.z - v0_z
	var exp_dv_z: float = (4.0 * hook_force_n / base_specs.get_sprung_mass_kg()) * 0.5
	var hook_calls: int = int(hook_state["calls"])
	chassis_hook.external_wheel_force_callback = Callable()
	_assert_true(hook_calls >= 29 * 4 * 4, "T10.6 Phase 8-C external_wheel_force_callback invoked on every wheel & substep", "calls=%d" % hook_calls)
	_assert_near(dv_z, exp_dv_z, exp_dv_z * 0.06, "T10.7 external_wheel_force_callback thrust matches F=m_s*a under substeps=4", " m/s")

	# T10.8: substeps=4 でロール+ピッチ回転減衰後も重心高 h_cg と静止釣合いが厳密保持される
	chassis_hook.teleport_to(Transform3D(Basis.IDENTITY, Vector3(15.0, 0.0, 0.0)))
	await _step_frames(60)
	chassis_hook.angular_velocity = Vector3(0.4, 0.0, 0.6)
	await _step_frames(240)
	var hcg_sub4: float = chassis_hook.get_com_height_above_ground_m()
	var roll_sub4_settled: float = absf(chassis_hook.get_roll_angle_deg())
	_assert_near(hcg_sub4, base_specs.sprung_com_local_m.y, 0.005, "T10.8 Substepped (sub=4) CoM height preserved after combined roll+pitch decay", " m")
	_assert_true(roll_sub4_settled < 0.05, "T10.9 Substepped (sub=4) settles to level attitude after rotation", "roll=%.5fdeg" % roll_sub4_settled)

	print("  [METRIC T10] max_damper_post_power=%.4fW E=%.2f->%.2fJ | one_wheel_bump roll=%.3f->%.4fdeg | slope30_unsprung=%.3fN | hook_sub4 calls=%d dv=%.3fm/s(exp %.3f) | sub4_settled h_cg=%.4fm roll=%.5fdeg" % [
		max_damper_power_w, e_exc_init, e_exc_end, peak_roll_bump, final_roll_bump, exp_unsprung_30, hook_calls, dv_z, exp_dv_z, hcg_sub4, roll_sub4_settled
	])
	await _cleanup_node(world)


func _collect_all_nodes(node: Node) -> Array[Node]:
	var out: Array[Node] = [node]
	for child in node.get_children():
		out.append_array(_collect_all_nodes(child))
	return out


func _array_mean(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var s: float = 0.0
	for v in values:
		s += v
	return s / float(values.size())
