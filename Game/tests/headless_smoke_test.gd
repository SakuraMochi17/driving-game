extends SceneTree
## Linux ヘッドレス環境向け 自動物理シミュレーション・全回帰＆v0.0.5検証テスト
## v0.0.1〜v0.0.4 の全回帰観点（v0.0.3 の 38 アサーション観点 + v0.0.4 の 33 アサーション観点）を
## すべて維持・復元したうえで、v0.0.5 の以下を網羅検証する:
##   - AT 変速制御改善（25%/50%/75%/100% 比較、平坦 60〜70km/h 4速巡航、キーボード断続巡航、キックダウン、急停車後D1復帰）
##   - 燃料消費・燃費・航続距離（停止/ポーズ/アイドル/負荷差/空ぶかし/エンブレ燃料カット/枯渇停止/始動拒否/リセット非回復/開発機能）
##   - ガソリンスタンド・給油システム（エリア/5条件判定/指定量/上限クランプ/給油中ロック/途中キャンセル/満タン/経済時間フック/再始動）
##   - ゲームパッド対応（Xbox 基準 InputMap バインド、アナログ/デッドゾーン、切断時リセット、デバイス切替、デバッグ入力 HUD）
##   - 音声処理エラーなし＆パラメータ変化

var _failures: Array[String] = []
var _pass_count: int = 0


func _initialize() -> void:
	call_deferred("_run_all_tests")


func _assert(condition: bool, label: String, detail: String = "") -> void:
	if condition:
		_pass_count += 1
		print("[PASS] %s%s" % [label, (" — " + detail) if detail != "" else ""])
	else:
		var msg := "[FAIL] %s%s" % [label, (" — " + detail) if detail != "" else ""]
		push_error(msg)
		print(msg)
		_failures.append(msg)


func _step_physics_frames(frame_count: int) -> void:
	for _i in range(frame_count):
		await physics_frame


func _monitor_physics_frames(vehicle: VehicleController, frame_count: int) -> Dictionary:
	var max_abs_roll_deg: float = 0.0
	var min_grounded_wheels: int = 4
	var rolled_over: bool = false
	var peak_speed_kmh: float = 0.0
	var max_y: float = -999.0
	var max_gear: int = 0

	for _i in range(frame_count):
		await physics_frame
		var abs_roll: float = absf(vehicle.get_roll_angle_deg())
		if abs_roll > max_abs_roll_deg:
			max_abs_roll_deg = abs_roll
		var grounded: int = vehicle.get_grounded_wheel_count()
		if grounded < min_grounded_wheels:
			min_grounded_wheels = grounded
		if vehicle.is_rolled_over():
			rolled_over = true
		var spd: float = vehicle.get_speed_kmh()
		if spd > peak_speed_kmh:
			peak_speed_kmh = spd
		if vehicle.global_position.y > max_y:
			max_y = vehicle.global_position.y
		if vehicle.get_current_gear() > max_gear:
			max_gear = vehicle.get_current_gear()

	return {
		"max_abs_roll_deg": max_abs_roll_deg,
		"min_grounded_wheels": min_grounded_wheels,
		"end_grounded_wheels": vehicle.get_grounded_wheel_count(),
		"rolled_over": rolled_over,
		"peak_speed_kmh": peak_speed_kmh,
		"end_speed_kmh": vehicle.get_speed_kmh(),
		"max_y": max_y,
		"end_y": vehicle.global_position.y,
		"max_gear": max_gear,
	}


func _monitor_driver_camera_drift(vehicle: VehicleController, camera: FollowCamera, expected_local_pos: Vector3, frame_count: int) -> Dictionary:
	var max_pos_err_m: float = 0.0
	var min_fwd_dot: float = 1.0
	for _i in range(frame_count):
		await physics_frame
		var active_cam: Camera3D = camera.get_active_camera()
		var local_pos: Vector3 = vehicle.to_local(active_cam.global_position)
		var err: float = local_pos.distance_to(expected_local_pos)
		if err > max_pos_err_m:
			max_pos_err_m = err
		var cam_fwd: Vector3 = (-active_cam.global_transform.basis.z).normalized()
		var veh_fwd: Vector3 = vehicle.get_forward_direction()
		var fdot: float = cam_fwd.dot(veh_fwd)
		if fdot < min_fwd_dot:
			min_fwd_dot = fdot
	return {
		"max_pos_err_m": max_pos_err_m,
		"min_fwd_dot": min_fwd_dot,
	}


func _place_vehicle(world: WorldManager, vehicle: VehicleController, pos: Vector3, yaw_deg: float = 0.0) -> void:
	vehicle.clear_external_input()
	vehicle.linear_velocity = Vector3.ZERO
	vehicle.angular_velocity = Vector3.ZERO
	vehicle.engine_force = 0.0
	vehicle.brake = 0.0
	vehicle.steering = 0.0
	var basis := Basis.from_euler(Vector3(0.0, deg_to_rad(yaw_deg), 0.0))
	vehicle.global_transform = Transform3D(basis, pos)
	vehicle.sleeping = false
	var at := vehicle.transmission as AutomaticTransmission
	if at != null:
		at.reset_shift_memory()
		if at.shift_position == TransmissionBase.ShiftPosition.D:
			at.current_gear = 1
	if world.follow_camera != null:
		world.follow_camera.snap_to_target()
	await _step_physics_frames(20)


func _shift_with_brake(vehicle: VehicleController, target_pos: TransmissionBase.ShiftPosition) -> bool:
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(2)
	var ok: bool = vehicle.request_shift_position(target_pos)
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	await _step_physics_frames(2)
	return ok


func _accelerate_to_speed(vehicle: VehicleController, target_kmh: float, max_frames: int) -> float:
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	for _i in range(max_frames):
		await physics_frame
		if vehicle.get_speed_kmh() >= target_kmh:
			break
	return vehicle.get_speed_kmh()


func _measure_throttle_run(world: WorldManager, vehicle: VehicleController, fuel_sys: FuelSystem, throttle: float, total_frames: int) -> Dictionary:
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -210.0), 0.0)
	if vehicle.get_shift_position_name() != "D":
		await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	fuel_sys.set_consumption_multiplier(1.0)
	fuel_sys.set_fuel_l(fuel_sys.get_tank_capacity_l())
	var fuel_start: float = fuel_sys.get_fuel_l()

	var speed_2s: float = 0.0
	var speed_end: float = 0.0
	var max_gear: int = 1
	var prev_gear: int = vehicle.get_current_gear()
	var prev_rpm: float = vehicle.get_engine_rpm()
	var prev_speed: float = vehicle.get_speed_kmh()
	var shift_12_speed: float = -1.0
	var shift_12_rpm: float = -1.0
	var shift_23_speed: float = -1.0
	var shift_23_rpm: float = -1.0
	var shift_34_speed: float = -1.0
	var shift_34_rpm: float = -1.0
	var gear_at_70: int = 0
	var rpm_at_70: float = 0.0
	var downshift_count: int = 0

	vehicle.set_external_input(throttle, 0.0, 0.0, false)
	for f in range(1, total_frames + 1):
		await physics_frame
		var cur_gear: int = vehicle.get_current_gear()
		var cur_speed: float = vehicle.get_speed_kmh()
		var cur_rpm: float = vehicle.get_engine_rpm()

		if f == 120:
			speed_2s = cur_speed
		if cur_gear > max_gear:
			max_gear = cur_gear
		if cur_gear > prev_gear:
			if prev_gear == 1 and cur_gear == 2 and shift_12_speed < 0.0:
				shift_12_speed = prev_speed
				shift_12_rpm = prev_rpm
			elif prev_gear == 2 and cur_gear == 3 and shift_23_speed < 0.0:
				shift_23_speed = prev_speed
				shift_23_rpm = prev_rpm
			elif prev_gear == 3 and cur_gear == 4 and shift_34_speed < 0.0:
				shift_34_speed = prev_speed
				shift_34_rpm = prev_rpm
		elif cur_gear < prev_gear:
			downshift_count += 1
		if gear_at_70 == 0 and cur_speed >= 70.0:
			gear_at_70 = cur_gear
			rpm_at_70 = cur_rpm
		prev_gear = cur_gear
		prev_rpm = cur_rpm
		prev_speed = cur_speed
		speed_end = cur_speed

	var consumed_ml: float = (fuel_start - fuel_sys.get_fuel_l()) * 1000.0
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	return {
		"throttle": throttle,
		"speed_2s": speed_2s,
		"speed_end": speed_end,
		"max_gear": max_gear,
		"shift_12_speed": shift_12_speed,
		"shift_12_rpm": shift_12_rpm,
		"shift_23_speed": shift_23_speed,
		"shift_23_rpm": shift_23_rpm,
		"shift_34_speed": shift_34_speed,
		"shift_34_rpm": shift_34_rpm,
		"gear_at_70": gear_at_70,
		"rpm_at_70": rpm_at_70,
		"downshift_count": downshift_count,
		"consumed_ml": consumed_ml,
	}


func _has_joy_axis_binding(action_name: String, expected_axis: int, expected_sign: float) -> bool:
	if not InputMap.has_action(action_name):
		return false
	for ev in InputMap.action_get_events(action_name):
		if ev is InputEventJoypadMotion:
			var m := ev as InputEventJoypadMotion
			if m.axis == expected_axis and signf(m.axis_value) == signf(expected_sign):
				return true
	return false


func _has_joy_button_binding(action_name: String, expected_button: int) -> bool:
	if not InputMap.has_action(action_name):
		return false
	for ev in InputMap.action_get_events(action_name):
		if ev is InputEventJoypadButton:
			var b := ev as InputEventJoypadButton
			if b.button_index == expected_button:
				return true
	return false


func _has_key_binding(action_name: String, expected_physical_keycode: int) -> bool:
	if not InputMap.has_action(action_name):
		return false
	for ev in InputMap.action_get_events(action_name):
		if ev is InputEventKey:
			var k := ev as InputEventKey
			if k.physical_keycode == expected_physical_keycode or k.keycode == expected_physical_keycode:
				return true
	return false


func _run_all_tests() -> void:
	print("=== Headless Full Regression & v0.0.5 Verification Start ===")

	var main_packed: PackedScene = load("res://scenes/world/main_test_world.tscn") as PackedScene
	_assert(main_packed != null, "Load main scene", "res://scenes/world/main_test_world.tscn")
	if main_packed == null:
		_finish()
		return

	var world: WorldManager = main_packed.instantiate() as WorldManager
	_assert(world != null, "Instantiate WorldManager")
	if world == null:
		_finish()
		return

	root.add_child(world)
	await _step_physics_frames(3)

	var vehicle: VehicleController = world.vehicle
	var camera: FollowCamera = world.follow_camera
	var hud: DrivingHud = world.hud
	var visuals: VehicleVisuals = vehicle.get_visuals() if vehicle != null else null
	var audio: VehicleAudioController = vehicle.get_audio_controller() if vehicle != null else null
	var fuel_sys: FuelSystem = vehicle.get_fuel_system() if vehicle != null else null
	var station: FuelStation = world.get_fuel_station()

	_assert(vehicle != null, "Vehicle node spawned")
	_assert(camera != null, "FollowCamera node spawned")
	_assert(hud != null, "DrivingHud node spawned")
	_assert(audio != null and audio.get_debug_state()["initialized"], "VehicleAudioController initialized")
	_assert(fuel_sys != null and station != null, "FuelSystem and FuelStation initialized", "station=%s" % (station.station_name if station != null else "null"))
	if vehicle == null or fuel_sys == null or station == null:
		_finish()
		return

	# =========================================================================
	# Part A: 初期化・60Hz・FWD・エンジン停止中燃料非消費・始動/アイドル/空ぶかし/N/駐車ブレーキ（v0.0.3〜v0.0.5）
	# =========================================================================
	await _step_physics_frames(30)
	var initial_pos: Vector3 = vehicle.global_position
	_assert(Engine.physics_ticks_per_second == 60, "Physics tick rate remains 60Hz", "tps=%d" % Engine.physics_ticks_per_second)
	_assert(
		initial_pos.y > -0.2 and initial_pos.y < 2.0 and initial_pos.distance_to(Vector3(0, 0.2, 0)) < 2.0 and vehicle.get_grounded_wheel_count() == 4,
		"Vehicle initial spawn & settle on ground (regression)",
		"pos=%s, grounded=%d" % [str(initial_pos), vehicle.get_grounded_wheel_count()]
	)
	_assert(
		vehicle.specs != null and vehicle.specs.mass_kg > 500.0 and is_equal_approx(fuel_sys.get_tank_capacity_l(), 40.0) and is_equal_approx(vehicle.specs.base_fuel_economy_km_per_l, 18.5),
		"VehicleSpecs resource & compact gasoline specs applied",
		"mass=%.1fkg, tank=%.1fL, base_econ=%.1fkm/L" % [vehicle.mass, fuel_sys.get_tank_capacity_l(), vehicle.specs.base_fuel_economy_km_per_l]
	)
	_assert(
		vehicle.get_shift_position_name() == "P" and not vehicle.is_engine_running() and vehicle.get_engine_state_name() == "OFF" and is_equal_approx(fuel_sys.get_fuel_l(), 40.0),
		"Initial state is P range, engine OFF, fuel full",
		"shift=%s, engine=%s, fuel=%.2fL" % [vehicle.get_shift_position_name(), vehicle.get_engine_state_name(), fuel_sys.get_fuel_l()]
	)

	var dt_info: Dictionary = vehicle.get_drivetrain_summary()
	_assert(
		dt_info["fl_traction"] and dt_info["fr_traction"] and not dt_info["rl_traction"] and not dt_info["rr_traction"]
		and dt_info["fl_steering"] and dt_info["fr_steering"] and not dt_info["rl_steering"] and not dt_info["rr_steering"],
		"FWD drivetrain & front steering configured correctly",
		str(dt_info)
	)

	var audio_off: Dictionary = audio.get_debug_state()
	_assert(audio_off["mode"] == "OFF" and audio_off["engine_gain"] < 0.02, "Audio idle silent when engine OFF", str(audio_off))

	# エンジン停止中の燃料非消費 + ゼロ除算安全確認
	var fuel_before_off: float = fuel_sys.get_fuel_l()
	await _step_physics_frames(60)
	var fuel_after_off: float = fuel_sys.get_fuel_l()
	var avg_zero: float = fuel_sys.get_average_economy_km_per_l()
	var inst_zero: float = fuel_sys.get_instant_economy_km_per_l()
	var range_init: float = fuel_sys.get_estimated_range_km()
	_assert(
		is_equal_approx(fuel_before_off, fuel_after_off) and fuel_sys.get_total_consumed_l() == 0.0 and fuel_sys.get_current_consumption_l_per_h() == 0.0,
		"Engine OFF consumes zero fuel",
		"delta=%.6fL, rate=%.3fL/h" % [fuel_before_off - fuel_after_off, fuel_sys.get_current_consumption_l_per_h()]
	)
	_assert(
		not is_nan(avg_zero) and not is_inf(avg_zero) and avg_zero == 0.0 and inst_zero == 0.0 and not is_nan(range_init) and range_init > 500.0,
		"Zero-division safe economy & initial range before driving",
		"inst=%.2f, avg=%.2f, range=%.1fkm" % [inst_zero, avg_zero, range_init]
	)

	# 不正シフト拒否: フットブレーキなしで P からの解除は拒否
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	await _step_physics_frames(2)
	var illegal_leave_p: bool = vehicle.request_shift_towards_d()
	_assert(
		not illegal_leave_p and vehicle.get_shift_position_name() == "P" and vehicle.get_shift_feedback() != "",
		"Shifting out of P without foot brake is rejected",
		"shift=%s, feedback=%s" % [vehicle.get_shift_position_name(), vehicle.get_shift_feedback()]
	)

	# エンジン停止中に D へ入れてアクセルを踏んでも駆動力が遮断される
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	var pos_engine_off_d: Vector3 = vehicle.global_position
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(45)
	var dist_engine_off_d: float = vehicle.global_position.distance_to(pos_engine_off_d)
	_assert(
		dist_engine_off_d < 0.2 and vehicle.get_speed_kmh() < 1.0,
		"Drive force is cut off while engine is OFF even in D",
		"dist=%.3fm, speed=%.2fkm/h" % [dist_engine_off_d, vehicle.get_speed_kmh()]
	)

	# P へ戻してエンジン始動テスト（OFF -> STARTING -> ON + アイドリング回転数）
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	vehicle.start_engine()
	await _step_physics_frames(6)
	var starting_ok: bool = (vehicle.get_engine_state_name() == "STARTING" and audio.get_debug_state()["mode"] == "STARTING")
	await _step_physics_frames(40)
	var idle_rpm: float = vehicle.get_engine_rpm()
	_assert(
		starting_ok and vehicle.is_engine_running() and idle_rpm >= 650.0 and idle_rpm <= 1150.0,
		"Engine cranking starts and settles at idle RPM",
		"starting_ok=%s, state=%s, idle_rpm=%.0f" % [str(starting_ok), vehicle.get_engine_state_name(), idle_rpm]
	)

	# アイドリング時の燃料消費（2.0秒）＋停車時 L/h 表示
	var fuel_idle_start: float = fuel_sys.get_fuel_l()
	await _step_physics_frames(120)
	await process_frame
	var fuel_idle_consumed_ml: float = (fuel_idle_start - fuel_sys.get_fuel_l()) * 1000.0
	var idle_l_per_h: float = fuel_sys.get_idle_consumption_l_per_h()
	var hud_econ_idle: String = hud.get_displayed_economy_text()
	_assert(
		fuel_idle_consumed_ml > 0.1 and idle_l_per_h >= 0.50 and idle_l_per_h <= 0.95 and fuel_sys.get_instant_economy_km_per_l() == 0.0 and hud_econ_idle.contains("L/h"),
		"Idling consumes fuel at realistic rate and HUD displays L/h when stopped",
		"consumed_2s=%.3fmL, rate=%.3fL/h, hud=%s" % [fuel_idle_consumed_ml, idle_l_per_h, hud_econ_idle]
	)

	# P レンジでの空ぶかし & レブリミット検証 + 車両固定 + 空ぶかし燃料消費増加
	var pos_p_rev: Vector3 = vehicle.global_position
	var fuel_p_rev_start: float = fuel_sys.get_fuel_l()
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(90)
	var peak_p_rpm: float = vehicle.get_engine_rpm()
	var dist_p_rev: float = vehicle.global_position.distance_to(pos_p_rev)
	var p_rev_consumed_ml: float = (fuel_p_rev_start - fuel_sys.get_fuel_l()) * 1000.0
	var p_rev_l_per_h: float = fuel_sys.get_current_consumption_l_per_h()
	var audio_rev: Dictionary = audio.get_debug_state()
	_assert(
		peak_p_rpm >= 6300.0 and peak_p_rpm <= 6900.0 and dist_p_rev < 0.15,
		"P range allows free-revving to rev limit while holding vehicle stationary",
		"rpm=%.0f, dist=%.4fm, parking_lock=%s, handbrake=%s" % [peak_p_rpm, dist_p_rev, str(vehicle.is_parking_locked()), str(vehicle.is_handbrake_active())]
	)
	_assert(
		p_rev_consumed_ml > fuel_idle_consumed_ml * 2.0 and p_rev_l_per_h > idle_l_per_h * 3.0,
		"P range free-revving consumes significantly more fuel than idling",
		"p_rev_1.5s=%.3fmL (%.2fL/h) vs idle_2s=%.3fmL (%.2fL/h)" % [p_rev_consumed_ml, p_rev_l_per_h, fuel_idle_consumed_ml, idle_l_per_h]
	)
	_assert(
		audio_rev["mode"] == "RUNNING" and audio_rev["engine_freq_hz"] > 120.0 and audio_rev["engine_gain"] > 0.15,
		"Audio pitch & gain respond to high engine RPM",
		"freq=%.1fHz, gain=%.3f" % [audio_rev["engine_freq_hz"], audio_rev["engine_gain"]]
	)

	# N レンジでの駆動力遮断 & 空ぶかし消費 & パーキングロック解除
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.N)
	var pos_n_test: Vector3 = vehicle.global_position
	var fuel_n_rev_start: float = fuel_sys.get_fuel_l()
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(45)
	var dist_n_test: float = vehicle.global_position.distance_to(pos_n_test)
	var n_rev_l_per_h: float = fuel_sys.get_current_consumption_l_per_h()
	var n_rev_consumed_ml: float = (fuel_n_rev_start - fuel_sys.get_fuel_l()) * 1000.0
	_assert(
		vehicle.get_shift_position_name() == "N" and not vehicle.is_parking_locked() and dist_n_test < 0.2 and n_rev_consumed_ml > 0.3 and n_rev_l_per_h > idle_l_per_h * 2.0,
		"N range disconnects drive force, releases parking lock, and consumes fuel on free-rev",
		"dist=%.4fm, p_lock=%s, rev_consumed=%.3fmL (%.2fL/h)" % [dist_n_test, str(vehicle.is_parking_locked()), n_rev_consumed_ml, n_rev_l_per_h]
	)

	# 停車時の無入力速度表示ちらつきゼロ（v0.0.3 #15 復元）
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	await _step_physics_frames(20)
	var idle_nonzero_frames: int = 0
	for _i in range(60):
		await physics_frame
		if int(roundf(vehicle.get_display_speed_kmh())) != 0:
			idle_nonzero_frames += 1
	_assert(
		idle_nonzero_frames == 0 and vehicle.is_stationary(),
		"Stationary display speed stays at 0 km/h without flicker (v0.0.3 regression)",
		"nonzero=%d/60, phys_speed=%.3fkm/h" % [idle_nonzero_frames, vehicle.get_speed_kmh()]
	)

	# N レンジでパーキングブレーキ単独使用: 独立性・ドリフトなし・トリップ非増加・ランプ消灯・HUD警告灯ON（v0.0.3 #16 + v0.0.4）
	var pos_pb_start: Vector3 = vehicle.global_position
	var trip_pb_start: float = vehicle.get_trip_m()
	vehicle.set_external_input(0.0, 0.0, 0.0, true)
	var pb_nonzero_frames: int = 0
	for _i in range(60):
		await physics_frame
		if int(roundf(vehicle.get_display_speed_kmh())) != 0:
			pb_nonzero_frames += 1
	await process_frame
	var pb_drift_m: float = Vector2(vehicle.global_position.x - pos_pb_start.x, vehicle.global_position.z - pos_pb_start.z).length()
	var trip_pb_delta_m: float = vehicle.get_trip_m() - trip_pb_start
	_assert(
		not vehicle.is_parking_locked() and vehicle.is_handbrake_active() and not vehicle.is_brake_light_on()
		and visuals != null and not visuals.is_brake_light_lit() and hud.is_parking_brake_indicator_visible(),
		"Parking brake operates independently of P range without lighting brake lamps",
		"p_lock=%s, hb=%s, brake_light=%s, hud_pb=%s" % [str(vehicle.is_parking_locked()), str(vehicle.is_handbrake_active()), str(vehicle.is_brake_light_on()), str(hud.is_parking_brake_indicator_visible())]
	)
	_assert(
		pb_nonzero_frames == 0 and pb_drift_m < 0.05 and trip_pb_delta_m < 0.001,
		"Parking brake holds 0 km/h without drift or trip increment (v0.0.3 regression)",
		"nonzero=%d/60, drift=%.4fm, trip_delta=%.5fm" % [pb_nonzero_frames, pb_drift_m, trip_pb_delta_m]
	)

	# パーキングブレーキ + フットブレーキ同時使用: ブレーキランプ点灯
	vehicle.set_external_input(0.0, 1.0, 0.0, true)
	await _step_physics_frames(5)
	_assert(
		vehicle.is_brake_light_on() and visuals != null and visuals.is_brake_light_lit() and vehicle.is_parking_brake_indicator_on(),
		"Foot brake + parking brake simultaneously turns brake lights ON",
		"brake_light=%s, visual_lit=%s" % [str(vehicle.is_brake_light_on()), str(visuals.is_brake_light_lit())]
	)

	# =========================================================================
	# Part B: クリープ・低速速度表示・D加速・操舵・エンブレ＆燃料カット・フットブレーキ・R後退・不正シフト
	# =========================================================================
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -140.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)

	# クリープ現象
	var pos_creep_start: Vector3 = vehicle.global_position
	var fwd_creep: Vector3 = vehicle.get_forward_direction()
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	await _step_physics_frames(120)
	var creep_dist_m: float = (vehicle.global_position - pos_creep_start).dot(fwd_creep)
	var creep_speed_kmh: float = vehicle.get_speed_kmh()
	_assert(
		creep_dist_m > 0.8 and creep_speed_kmh > 2.0 and creep_speed_kmh < 12.0,
		"AT creep moves vehicle gently forward in D with no throttle",
		"dist=%.2fm, speed=%.2fkm/h" % [creep_dist_m, creep_speed_kmh]
	)

	# 低速移動時の速度表示（v0.0.3 #18 復元）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -150.0), 0.0)
	vehicle.set_external_input(0.25, 0.0, 0.0, false)
	await _step_physics_frames(60)
	var low_disp_kmh: float = vehicle.get_display_speed_kmh()
	_assert(
		not vehicle.is_stationary() and low_disp_kmh >= 2.0 and low_disp_kmh <= 25.0,
		"Low-speed movement displays accurate non-zero speed (v0.0.3 regression)",
		"display=%.2fkm/h, phys=%.2fkm/h" % [low_disp_kmh, vehicle.get_speed_kmh()]
	)

	# Dレンジ前進加速（2.0秒）— 従来加速感からの大幅逸脱がないことを確認
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -180.0), 0.0)
	var pos_d_start: Vector3 = vehicle.global_position
	var fwd_d: Vector3 = vehicle.get_forward_direction()
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(120)
	var d_travel_m: float = (vehicle.global_position - pos_d_start).dot(fwd_d)
	var d_speed_2s_kmh: float = vehicle.get_speed_kmh()
	_assert(
		d_travel_m > 7.0 and d_speed_2s_kmh >= 24.0 and d_speed_2s_kmh <= 55.0,
		"D range accelerates forward within expected compact car envelope",
		"travel=%.2fm, speed_2s=%.1fkm/h, gear=%s, rpm=%.0f" % [d_travel_m, d_speed_2s_kmh, vehicle.get_gear_display(), vehicle.get_engine_rpm()]
	)

	# そのまま加速を継続して自動変速とロード/風切り音パラメータ上昇を確認
	var shift_run: Dictionary = await _monitor_physics_frames(vehicle, 240)
	var audio_fast: Dictionary = audio.get_debug_state()
	_assert(
		shift_run["max_gear"] >= 2 and shift_run["peak_speed_kmh"] > 60.0,
		"AT automatically upshifts under acceleration",
		"max_gear=D%d, peak_speed=%.1fkm/h, cur_gear=%s" % [shift_run["max_gear"], shift_run["peak_speed_kmh"], vehicle.get_gear_display()]
	)
	_assert(
		audio_fast["road_gain"] > 0.05 and audio_fast["wind_gain"] > 0.01,
		"Road noise and wind noise gains scale up with vehicle speed",
		"road_gain=%.3f, wind_gain=%.3f" % [audio_fast["road_gain"], audio_fast["wind_gain"]]
	)

	# 前進走行中の不正シフト拒否（P および R への切替を拒否）
	var illegal_p_moving: bool = vehicle.request_shift_position(TransmissionBase.ShiftPosition.P)
	var illegal_r_moving: bool = vehicle.request_shift_position(TransmissionBase.ShiftPosition.R)
	_assert(
		not illegal_p_moving and not illegal_r_moving and vehicle.get_shift_position_name() == "D",
		"Shifting to P or R while moving forward is rejected",
		"shift=%s" % vehicle.get_shift_position_name()
	)

	# エンジンブレーキ + 燃料カット検証（アクセルオフで減速＆燃料カット発動＆カット中消費0）
	var speed_before_eb: float = vehicle.get_speed_kmh()
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	await _step_physics_frames(5)
	await process_frame
	var fuel_cut_active_eb: bool = fuel_sys.is_fuel_cut_active()
	var hud_fuel_cut_str: String = hud.get_displayed_economy_text()
	var fuel_cut_start_l: float = fuel_sys.get_fuel_l()
	var fuel_cut_consumed_l: float = 0.0
	var fuel_cut_frames: int = 0
	for _i in range(115):
		var before_step_l: float = fuel_sys.get_fuel_l()
		await physics_frame
		if fuel_sys.is_fuel_cut_active():
			fuel_cut_frames += 1
			fuel_cut_consumed_l += maxf(before_step_l - fuel_sys.get_fuel_l(), 0.0)
	var speed_after_eb: float = vehicle.get_speed_kmh()
	_assert(
		speed_after_eb < speed_before_eb - 3.0,
		"Engine braking decelerates vehicle on throttle lift-off",
		"before=%.1fkm/h -> after=%.1fkm/h" % [speed_before_eb, speed_after_eb]
	)
	_assert(
		fuel_cut_active_eb and fuel_cut_frames >= 60 and fuel_cut_consumed_l < 0.000001 and hud_fuel_cut_str.contains("FUEL CUT"),
		"Engine braking activates fuel cut with zero fuel consumption",
		"active=%s, cut_frames=%d/115, consumed=%.6fL, hud=%s" % [str(fuel_cut_active_eb), fuel_cut_frames, fuel_cut_consumed_l, hud_fuel_cut_str]
	)

	# フットブレーキ減速 & ブレーキランプ点灯（バックランプ消灯）+ 急停車後の速やかな D1 復帰
	var speed_before_fb: float = vehicle.get_speed_kmh()
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(10)
	var fb_lamp_ok: bool = vehicle.is_brake_light_on() and visuals != null and visuals.is_brake_light_lit() and not vehicle.is_reverse_light_on()
	await _step_physics_frames(95)
	var gear_after_stop: int = vehicle.get_current_gear()
	_assert(
		fb_lamp_ok and vehicle.get_speed_kmh() < speed_before_fb * 0.5,
		"Foot brake while moving forward decelerates vehicle and lights brake lamps only",
		"before=%.1f -> after=%.1fkm/h, lamp=%s" % [speed_before_fb, vehicle.get_speed_kmh(), str(fb_lamp_ok)]
	)
	_assert(
		vehicle.get_speed_kmh() < 2.0 and gear_after_stop == 1,
		"AT returns promptly to D1 after braking to a standstill",
		"speed=%.2fkm/h, gear=D%d" % [vehicle.get_speed_kmh(), gear_after_stop]
	)

	# 操舵入力による進行方向変化（v0.0.3 #4 復元）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -140.0), 0.0)
	var forward_before_steer: Vector3 = vehicle.get_forward_direction()
	vehicle.set_external_input(0.75, 0.0, 1.0, false)
	await _step_physics_frames(90)
	var heading_change_deg: float = rad_to_deg(forward_before_steer.angle_to(vehicle.get_forward_direction()))
	_assert(
		heading_change_deg > 10.0 and not vehicle.is_rolled_over(),
		"Steering changes vehicle heading without rollover (v0.0.3 regression)",
		"heading_delta=%.1fdeg, roll=%.1fdeg" % [heading_change_deg, vehicle.get_roll_angle_deg()]
	)

	# R レンジでのアクセル後退 + バックランプ点灯（ブレーキランプ消灯）+ 後退中の D 切替拒否
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 0.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.R)
	var pos_rev_start: Vector3 = vehicle.global_position
	var fwd_rev: Vector3 = vehicle.get_forward_direction()
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(90)
	var rev_travel_m: float = (vehicle.global_position - pos_rev_start).dot(fwd_rev)
	var illegal_d_reversing: bool = vehicle.request_shift_position(TransmissionBase.ShiftPosition.D)
	_assert(
		rev_travel_m < -3.0 and vehicle.is_reverse_light_on() and visuals != null and visuals.is_reverse_light_lit() and not vehicle.is_brake_light_on(),
		"R range reverses with throttle and lights reverse lamp only",
		"travel=%.2fm, rev_lamp=%s, visual=%s, brake_lamp=%s" % [rev_travel_m, str(vehicle.is_reverse_light_on()), str(visuals.is_reverse_light_lit()), str(vehicle.is_brake_light_on())]
	)
	_assert(
		not illegal_d_reversing and vehicle.get_shift_position_name() == "R",
		"Shifting to D while reversing is rejected",
		"shift=%s" % vehicle.get_shift_position_name()
	)

	# =========================================================================
	# Part C: 走行安定性（低/中/高速急旋回・スラローム・坂道）＋運転席カメラ全観点＋内装クリアランス（v0.0.3 完全復元）
	# =========================================================================
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -140.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)

	# 低速急旋回（約 22 km/h、v0.0.3 #7 復元）
	var low_entry_kmh: float = await _accelerate_to_speed(vehicle, 22.0, 120)
	vehicle.set_external_input(0.5, 0.0, 1.0, false)
	var low_turn: Dictionary = await _monitor_physics_frames(vehicle, 90)
	_assert(
		not low_turn["rolled_over"] and low_turn["max_abs_roll_deg"] < 18.0 and low_turn["end_grounded_wheels"] >= 3,
		"Low-speed sharp turn stays stable (v0.0.3 regression)",
		"entry=%.1fkm/h, end=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [low_entry_kmh, low_turn["end_speed_kmh"], low_turn["max_abs_roll_deg"], low_turn["end_grounded_wheels"]]
	)

	# 中速急旋回（約 50 km/h）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -160.0), 0.0)
	var mid_entry_kmh: float = await _accelerate_to_speed(vehicle, 50.0, 240)
	vehicle.set_external_input(0.6, 0.0, 1.0, false)
	var mid_turn: Dictionary = await _monitor_physics_frames(vehicle, 90)
	_assert(
		not mid_turn["rolled_over"] and mid_turn["max_abs_roll_deg"] < 22.0 and mid_turn["end_grounded_wheels"] >= 3,
		"Mid-speed sharp turn stays stable (regression)",
		"entry=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [mid_entry_kmh, mid_turn["max_abs_roll_deg"], mid_turn["end_grounded_wheels"]]
	)

	# 高速急旋回（約 78 km/h）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -185.0), 0.0)
	var high_entry_kmh: float = await _accelerate_to_speed(vehicle, 78.0, 420)
	vehicle.set_external_input(0.7, 0.0, -1.0, false)
	var high_turn: Dictionary = await _monitor_physics_frames(vehicle, 90)
	_assert(
		not high_turn["rolled_over"] and high_turn["max_abs_roll_deg"] < 25.0 and high_turn["end_grounded_wheels"] >= 3,
		"High-speed sharp turn stays stable (regression)",
		"entry=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [high_entry_kmh, high_turn["max_abs_roll_deg"], high_turn["end_grounded_wheels"]]
	)

	# 左右連続操舵（スラローム、v0.0.3 #10 復元）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -165.0), 0.0)
	var slalom_entry_kmh: float = await _accelerate_to_speed(vehicle, 50.0, 240)
	var slalom_max_roll: float = 0.0
	var slalom_rolled: bool = false
	for steer_dir in [1.0, -1.0, 1.0, -1.0]:
		vehicle.set_external_input(0.55, 0.0, steer_dir, false)
		var seg: Dictionary = await _monitor_physics_frames(vehicle, 36)
		slalom_max_roll = maxf(slalom_max_roll, seg["max_abs_roll_deg"])
		if seg["rolled_over"]:
			slalom_rolled = true
	_assert(
		not slalom_rolled and slalom_max_roll < 24.0 and vehicle.get_grounded_wheel_count() >= 3,
		"Alternating left-right steering (slalom) stays stable (v0.0.3 regression)",
		"entry=%.1fkm/h, end=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [slalom_entry_kmh, vehicle.get_speed_kmh(), slalom_max_roll, vehicle.get_grounded_wheel_count()]
	)

	# 運転席カメラ基本切替・レイヤー・RHD位置・Chase復帰（v0.0.3 #13 全4アサーション復元）
	var expected_driver_local := Vector3(-0.36, 1.25, 0.08)
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -140.0), 0.0)
	var mode_initial: String = camera.get_mode_name()
	var chase_layer2_enabled: bool = camera.get_active_camera().get_cull_mask_value(2)
	camera.toggle_mode()
	await _step_physics_frames(4)
	var active_driver_cam: Camera3D = camera.get_active_camera()
	var mode_driver: String = camera.get_mode_name()
	var driver_layer2_disabled: bool = not active_driver_cam.get_cull_mask_value(2)
	var driver_local_pos: Vector3 = vehicle.to_local(active_driver_cam.global_position)
	var cam_forward: Vector3 = (-active_driver_cam.global_transform.basis.z).normalized()
	var forward_dot: float = cam_forward.dot(vehicle.get_forward_direction())
	_assert(mode_initial == "Chase" and mode_driver == "Driver", "Driver camera mode toggles cleanly (v0.0.3 regression)", "%s -> %s" % [mode_initial, mode_driver])
	_assert(
		chase_layer2_enabled and driver_layer2_disabled and active_driver_cam.near <= 0.08 and active_driver_cam.current,
		"Driver camera hides exterior-only layer 2 and uses tight near clip (v0.0.3 regression)",
		"chase_L2=%s, driver_L2=%s, near=%.2f" % [str(chase_layer2_enabled), str(not driver_layer2_disabled), active_driver_cam.near]
	)
	_assert(
		driver_local_pos.x < -0.20 and driver_local_pos.y > 1.10 and driver_local_pos.y < 1.40 and forward_dot > 0.99,
		"Driver camera position (RHD) and forward orientation are valid (v0.0.3 regression)",
		"local_pos=%s, forward_dot=%.4f" % [str(driver_local_pos), forward_dot]
	)
	camera.toggle_mode()
	await _step_physics_frames(3)
	_assert(
		camera.get_mode_name() == "Chase" and camera.get_active_camera().get_cull_mask_value(2) and camera.current,
		"Chase camera restores full vehicle visibility (v0.0.3 regression)",
		"mode=%s, layer2=%s" % [camera.get_mode_name(), str(camera.get_active_camera().get_cull_mask_value(2))]
	)

	# 運転席カメラ相対位置固定テスト: 加速 / 減速 / 急旋回 / 坂道 / 視点切替直後（v0.0.3 #21 全5アサーション復元）
	camera.set_mode(FollowCamera.CameraMode.DRIVER)
	await _step_physics_frames(2)

	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	var cam_accel: Dictionary = await _monitor_driver_camera_drift(vehicle, camera, expected_driver_local, 90)
	_assert(
		cam_accel["max_pos_err_m"] < 0.001 and cam_accel["min_fwd_dot"] > 0.9999,
		"Driver camera stays rigidly locked during acceleration (v0.0.3 regression)",
		"max_pos_err=%.6fm, min_fwd_dot=%.6f" % [cam_accel["max_pos_err_m"], cam_accel["min_fwd_dot"]]
	)

	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	var cam_brake: Dictionary = await _monitor_driver_camera_drift(vehicle, camera, expected_driver_local, 60)
	_assert(
		cam_brake["max_pos_err_m"] < 0.001 and cam_brake["min_fwd_dot"] > 0.9999,
		"Driver camera stays rigidly locked during braking (v0.0.3 regression)",
		"max_pos_err=%.6fm, min_fwd_dot=%.6f" % [cam_brake["max_pos_err_m"], cam_brake["min_fwd_dot"]]
	)

	await _accelerate_to_speed(vehicle, 45.0, 180)
	vehicle.set_external_input(0.6, 0.0, 1.0, false)
	var cam_turn: Dictionary = await _monitor_driver_camera_drift(vehicle, camera, expected_driver_local, 60)
	_assert(
		cam_turn["max_pos_err_m"] < 0.001 and cam_turn["min_fwd_dot"] > 0.9999,
		"Driver camera stays rigidly locked during sharp turn (v0.0.3 regression)",
		"max_pos_err=%.6fm, min_fwd_dot=%.6f" % [cam_turn["max_pos_err_m"], cam_turn["min_fwd_dot"]]
	)

	# 坂道登坂安定性（v0.0.3 #11）+ 運転席カメラ坂道固定（v0.0.3 #21d）
	await _place_vehicle(world, vehicle, Vector3(-68.0, 0.25, -34.0), 0.0)
	vehicle.set_external_input(0.85, 0.0, 0.0, false)
	var slope_max_err: float = 0.0
	var slope_min_dot: float = 1.0
	var slope_max_y: float = -999.0
	var slope_max_roll: float = 0.0
	var slope_rolled: bool = false
	var slope_peak_kmh: float = 0.0
	for _i in range(300):
		await physics_frame
		var acam: Camera3D = camera.get_active_camera()
		var err: float = vehicle.to_local(acam.global_position).distance_to(expected_driver_local)
		slope_max_err = maxf(slope_max_err, err)
		var fdot: float = (-acam.global_transform.basis.z).normalized().dot(vehicle.get_forward_direction())
		slope_min_dot = minf(slope_min_dot, fdot)
		slope_max_y = maxf(slope_max_y, vehicle.global_position.y)
		slope_max_roll = maxf(slope_max_roll, absf(vehicle.get_roll_angle_deg()))
		if vehicle.is_rolled_over():
			slope_rolled = true
		slope_peak_kmh = maxf(slope_peak_kmh, vehicle.get_speed_kmh())
	_assert(
		not slope_rolled and slope_max_y > 3.0 and slope_max_roll < 15.0 and vehicle.get_grounded_wheel_count() >= 3,
		"Gentle slope climb stability (v0.0.3 regression)",
		"max_y=%.2fm, peak=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [slope_max_y, slope_peak_kmh, slope_max_roll, vehicle.get_grounded_wheel_count()]
	)
	_assert(
		slope_max_err < 0.001 and slope_min_dot > 0.9999,
		"Driver camera stays rigidly locked during slope driving (v0.0.3 regression)",
		"max_pos_err=%.6fm, min_fwd_dot=%.6f" % [slope_max_err, slope_min_dot]
	)

	# 視点切替直後の不自然な移動なし
	camera.toggle_mode() # -> Chase
	await _step_physics_frames(2)
	var chase_ok: bool = (camera.get_mode_name() == "Chase" and camera.current and not vehicle.get_driver_camera().current)
	camera.toggle_mode() # -> Driver
	var immediate_err: float = vehicle.to_local(camera.get_active_camera().global_position).distance_to(expected_driver_local)
	var driver_ok: bool = (camera.get_mode_name() == "Driver" and vehicle.get_driver_camera().current and not camera.current and immediate_err < 0.001)
	camera.toggle_mode() # -> Chase
	_assert(
		chase_ok and driver_ok,
		"Camera mode switch transitions cleanly without drift (v0.0.3 regression)",
		"chase_ok=%s, driver_ok=%s, immediate_err=%.6fm" % [str(chase_ok), str(driver_ok), immediate_err]
	)

	# ステアリング非貫通幾何検証
	var clearance: Dictionary = visuals.get_interior_clearance_info()
	_assert(
		clearance["z_clearance_m"] > 0.05 and clearance["wheel_top_y"] < expected_driver_local.y,
		"Steering wheel clears dashboard without clipping and stays below eye level",
		"z_clearance=%.3fm, wheel_y=[%.3f..%.3f], eye_y=%.3f" % [clearance["z_clearance_m"], clearance["wheel_bottom_y"], clearance["wheel_top_y"], expected_driver_local.y]
	)

	# =========================================================================
	# Part D: v0.0.5 AT 変速改善・アクセル開度 25%/50%/75%/100% 比較・平坦 60〜70km/h 4速巡航・キックダウン
	# =========================================================================
	var r25: Dictionary = await _measure_throttle_run(world, vehicle, fuel_sys, 0.25, 480)
	var r50: Dictionary = await _measure_throttle_run(world, vehicle, fuel_sys, 0.50, 540)
	var r75: Dictionary = await _measure_throttle_run(world, vehicle, fuel_sys, 0.75, 600)
	var r100: Dictionary = await _measure_throttle_run(world, vehicle, fuel_sys, 1.00, 480)

	print("[METRIC] Throttle 25%%: 2s=%.1fkm/h, end=%.1fkm/h, max=D%d, 1->2=%.1fkm/h@%.0frpm, fuel=%.2fmL, hunt=%d" % [
		r25["speed_2s"], r25["speed_end"], r25["max_gear"], r25["shift_12_speed"], r25["shift_12_rpm"], r25["consumed_ml"], r25["downshift_count"]
	])
	print("[METRIC] Throttle 50%%: 2s=%.1fkm/h, end=%.1fkm/h, max=D%d, 1->2=%.1fkm/h@%.0frpm, 2->3=%.1fkm/h@%.0frpm, fuel=%.2fmL, hunt=%d" % [
		r50["speed_2s"], r50["speed_end"], r50["max_gear"], r50["shift_12_speed"], r50["shift_12_rpm"], r50["shift_23_speed"], r50["shift_23_rpm"], r50["consumed_ml"], r50["downshift_count"]
	])
	print("[METRIC] Throttle 75%%: 2s=%.1fkm/h, end=%.1fkm/h, max=D%d, 1->2=%.1fkm/h@%.0frpm, 2->3=%.1fkm/h@%.0frpm, @70=D%d(%.0frpm), fuel=%.2fmL, hunt=%d" % [
		r75["speed_2s"], r75["speed_end"], r75["max_gear"], r75["shift_12_speed"], r75["shift_12_rpm"], r75["shift_23_speed"], r75["shift_23_rpm"], r75["gear_at_70"], r75["rpm_at_70"], r75["consumed_ml"], r75["downshift_count"]
	])
	print("[METRIC] Throttle 100%%: 2s=%.1fkm/h, end=%.1fkm/h, max=D%d, 1->2=%.1fkm/h@%.0frpm, 2->3=%.1fkm/h@%.0frpm, @70=D%d(%.0frpm), fuel=%.2fmL, hunt=%d" % [
		r100["speed_2s"], r100["speed_end"], r100["max_gear"], r100["shift_12_speed"], r100["shift_12_rpm"], r100["shift_23_speed"], r100["shift_23_rpm"], r100["gear_at_70"], r100["rpm_at_70"], r100["consumed_ml"], r100["downshift_count"]
	])

	# 通常走行（25%/50%）は早めにシフトアップし、ハンチングなし
	_assert(
		r25["max_gear"] >= 2 and r25["shift_12_speed"] > 15.0 and r25["shift_12_speed"] < 26.0 and r25["shift_12_rpm"] < 3200.0
		and r50["max_gear"] >= 3 and r50["shift_23_speed"] > 35.0 and r50["shift_23_speed"] < 52.0 and r25["downshift_count"] == 0 and r50["downshift_count"] == 0,
		"AT shifts up early under light/normal load (25% / 50%) without hunting",
		"25%% 1->2=%.1fkm/h@%.0frpm, 50%% 2->3=%.1fkm/h@%.0frpm" % [r25["shift_12_speed"], r25["shift_12_rpm"], r50["shift_23_speed"], r50["shift_23_rpm"]]
	)

	# 全開加速（100%）は高回転維持しつつ D3 以上へ到達（70km/h で D3 以上、ハンチングなし）
	_assert(
		r100["max_gear"] >= 3 and r100["shift_12_rpm"] > 4400.0 and r100["shift_23_rpm"] > 4200.0 and r100["gear_at_70"] >= 3 and r100["downshift_count"] == 0,
		"AT holds higher RPM under WOT (100%), reaches D3 by 70km/h without hunting",
		"1->2=%.1f@%.0frpm, 2->3=%.1f@%.0frpm, @70=D%d(%.0frpm)" % [r100["shift_12_speed"], r100["shift_12_rpm"], r100["shift_23_speed"], r100["shift_23_rpm"], r100["gear_at_70"], r100["rpm_at_70"]]
	)

	# 25% / 50% / 75% / 100% で加速度・変速速度・変速回転数・燃料消費が単調増加すること
	_assert(
		r25["speed_2s"] < r50["speed_2s"] and r50["speed_2s"] < r75["speed_2s"] and r75["speed_2s"] < r100["speed_2s"]
		and r25["shift_12_speed"] < r50["shift_12_speed"] and r50["shift_12_speed"] < r75["shift_12_speed"] and r75["shift_12_speed"] < r100["shift_12_speed"]
		and r25["shift_12_rpm"] < r50["shift_12_rpm"] and r50["shift_12_rpm"] < r75["shift_12_rpm"] and r75["shift_12_rpm"] < r100["shift_12_rpm"],
		"Throttle 25/50/75/100% monotonically scales acceleration, shift speed, and shift RPM",
		"2s=[%.1f, %.1f, %.1f, %.1f]km/h, 1->2=[%.1f, %.1f, %.1f, %.1f]km/h" % [
			r25["speed_2s"], r50["speed_2s"], r75["speed_2s"], r100["speed_2s"],
			r25["shift_12_speed"], r50["shift_12_speed"], r75["shift_12_speed"], r100["shift_12_speed"]
		]
	)
	_assert(
		r25["consumed_ml"] < r50["consumed_ml"] and r50["consumed_ml"] < r75["consumed_ml"] and r75["consumed_ml"] < r100["consumed_ml"] and r100["consumed_ml"] > r25["consumed_ml"] * 3.0,
		"Fuel consumption scales clearly between low and high throttle load (25/50/75/100%)",
		"fuel=[%.2f, %.2f, %.2f, %.2f]mL" % [r25["consumed_ml"], r50["consumed_ml"], r75["consumed_ml"], r100["consumed_ml"]]
	)

	# 平坦路 60〜70 km/h 定速巡航時の 4 速シフトアップ + 航続距離平滑化 + 燃費計測 + キックダウン
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -220.0), 0.0)
	await _accelerate_to_speed(vehicle, 64.0, 360)
	var cruise_reached_d4: bool = false
	var cruise_d4_speed: float = 0.0
	var cruise_d4_rpm: float = 0.0
	var cruise_d4_econ: float = 0.0
	var range_before_cruise: float = fuel_sys.get_estimated_range_km()
	var max_range_step_jump: float = 0.0
	var prev_range: float = range_before_cruise
	var cruise_d4_drops: int = 0

	# アナログ開度 0.36 相当で 60〜70 km/h 巡航を 4.0 秒維持
	vehicle.set_external_input(0.36, 0.0, 0.0, false)
	for _i in range(240):
		await physics_frame
		var r_now: float = fuel_sys.get_estimated_range_km()
		max_range_step_jump = maxf(max_range_step_jump, absf(r_now - prev_range))
		prev_range = r_now
		if vehicle.get_current_gear() == 4:
			if not cruise_reached_d4:
				cruise_reached_d4 = true
				cruise_d4_speed = vehicle.get_speed_kmh()
				cruise_d4_rpm = vehicle.get_engine_rpm()
		elif cruise_reached_d4:
			cruise_d4_drops += 1
	cruise_d4_econ = fuel_sys.get_instant_economy_km_per_l()
	var cruise_end_speed: float = vehicle.get_speed_kmh()
	var cruise_end_gear: int = vehicle.get_current_gear()
	var cruise_end_rpm: float = vehicle.get_engine_rpm()
	var avg_econ_after_drive: float = fuel_sys.get_average_economy_km_per_l()
	_assert(
		cruise_reached_d4 and cruise_end_gear == 4 and cruise_end_speed >= 58.0 and cruise_end_speed <= 75.0 and cruise_d4_drops == 0,
		"Flat 60-70 km/h steady cruise upshifts into 4th gear (D4) and holds stably",
		"d4_entry=%.1fkm/h@%.0frpm, end=%.1fkm/h D%d@%.0frpm, inst=%.1fkm/L, drops=%d" % [
			cruise_d4_speed, cruise_d4_rpm, cruise_end_speed, cruise_end_gear, cruise_end_rpm, cruise_d4_econ, cruise_d4_drops
		]
	)
	_assert(
		cruise_d4_econ > 10.0 and cruise_d4_econ < 40.0 and avg_econ_after_drive > 3.0 and avg_econ_after_drive < 40.0
		and not is_nan(avg_econ_after_drive) and max_range_step_jump < 5.0 and fuel_sys.get_estimated_range_km() > 100.0,
		"Instant/average fuel economy and smoothed range stay realistic without abrupt jumps",
		"inst=%.1fkm/L, avg=%.1fkm/L, range=%.1fkm, max_frame_jump=%.3fkm" % [cruise_d4_econ, avg_econ_after_drive, fuel_sys.get_estimated_range_km(), max_range_step_jump]
	)

	# 巡航 D4 からアクセル全開保持（>= 0.35s）でキックダウン（D4 -> D3）が発生すること
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	var kickdown_occurred: bool = false
	var kickdown_gear: int = 4
	var kickdown_rpm: float = 0.0
	for _i in range(75):
		await physics_frame
		if vehicle.get_current_gear() <= 3:
			kickdown_occurred = true
			kickdown_gear = vehicle.get_current_gear()
			kickdown_rpm = vehicle.get_engine_rpm()
			break
	_assert(
		kickdown_occurred and kickdown_gear == 3,
		"Full-throttle kickdown shifts down from D4 to D3 during cruise",
		"kickdown=%s, gear=D%d, rpm=%.0f, speed=%.1fkm/h" % [str(kickdown_occurred), kickdown_gear, kickdown_rpm, vehicle.get_speed_kmh()]
	)

	# キーボード操作（W 断続オン/オフ）による 60〜70 km/h 巡航でも自然に D4 へ入ること
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -220.0), 0.0)
	await _accelerate_to_speed(vehicle, 63.0, 360)
	var kb_d4_reached: bool = false
	var kb_d4_drops: int = 0
	for cycle in range(7):
		# 0.25s ON (15 frames) / 0.35s OFF (21 frames) — キーボード巡航の W 断続操作
		vehicle.set_external_input(1.0, 0.0, 0.0, false)
		for _i in range(15):
			await physics_frame
			if vehicle.get_current_gear() == 4:
				kb_d4_reached = true
			elif kb_d4_reached and vehicle.get_current_gear() < 4:
				kb_d4_drops += 1
		vehicle.set_external_input(0.0, 0.0, 0.0, false)
		for _i in range(21):
			await physics_frame
			if vehicle.get_current_gear() == 4:
				kb_d4_reached = true
			elif kb_d4_reached and vehicle.get_current_gear() < 4:
				kb_d4_drops += 1
	_assert(
		kb_d4_reached and kb_d4_drops == 0,
		"Keyboard-style pulsed W cruise enters D4 without unwanted kickdown hunting",
		"d4_reached=%s, end_gear=%s, end_speed=%.1fkm/h, end_rpm=%.0f, drops=%d" % [
			str(kb_d4_reached), vehicle.get_gear_display(), vehicle.get_speed_kmh(), vehicle.get_engine_rpm(), kb_d4_drops
		]
	)

	# =========================================================================
	# Part E: ポーズ時燃料非消費・燃料切れ停止・始動拒否・リセット非回復・開発用機能（F6〜F9）
	# =========================================================================
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 0.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	vehicle.set_external_input(0.0, 0.0, 0.0, false)

	# ポーズ中（get_tree().paused = true）の燃料非消費
	fuel_sys.set_consumption_multiplier(100.0)
	fuel_sys.set_fuel_l(20.0)
	var fuel_before_pause: float = fuel_sys.get_fuel_l()
	paused = true
	await _step_physics_frames(30)
	var fuel_after_pause: float = fuel_sys.get_fuel_l()
	paused = false
	_assert(
		is_equal_approx(fuel_before_pause, fuel_after_pause),
		"Paused tree (get_tree().paused = true) consumes zero fuel even at x100 rate",
		"before=%.6fL, after=%.6fL" % [fuel_before_pause, fuel_after_pause]
	)

	# 燃料切れによる自動エンジン停止 & fuel_emptied シグナル & HUD EMPTY FUEL 警告
	var emptied_signal_count := [0]
	fuel_sys.fuel_emptied.connect(func() -> void: emptied_signal_count[0] += 1)
	fuel_sys.set_consumption_multiplier(100.0)
	fuel_sys.set_fuel_l(0.03)
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(90)
	await process_frame
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	_assert(
		fuel_sys.is_empty() and not vehicle.is_engine_running() and vehicle.get_engine_state_name() == "OFF"
		and emptied_signal_count[0] >= 1 and fuel_sys.get_estimated_range_km() == 0.0 and hud.is_empty_fuel_warning_visible(),
		"Running out of fuel stops engine automatically, emits signal, and shows EMPTY warning",
		"fuel=%.4fL, engine=%s, signal=%d, range=%.1f, hud_empty=%s" % [
			fuel_sys.get_fuel_l(), vehicle.get_engine_state_name(), emptied_signal_count[0], fuel_sys.get_estimated_range_km(), str(hud.is_empty_fuel_warning_visible())
		]
	)

	# 燃料切れ状態での始動拒否
	vehicle.start_engine()
	await _step_physics_frames(15)
	_assert(
		not vehicle.is_engine_running() and vehicle.get_engine_state_name() == "OFF" and vehicle.get_shift_feedback().contains("Fuel empty"),
		"Starting engine while fuel is empty is rejected with feedback",
		"state=%s, feedback=%s" % [vehicle.get_engine_state_name(), vehicle.get_shift_feedback()]
	)

	# 車両リセットで燃料が回復しないこと + 4輪安定着地（v0.0.3 #12 復元）
	fuel_sys.set_consumption_multiplier(1.0)
	fuel_sys.set_fuel_l(12.34)
	await _place_vehicle(world, vehicle, Vector3(10.0, 0.25, 25.0), 45.0)
	vehicle.clear_external_input()
	world.reset_player_vehicle()
	var reset_res: Dictionary = await _monitor_physics_frames(vehicle, 45)
	_assert(
		vehicle.global_position.distance_to(Vector3(0.0, 0.15, 0.0)) < 1.0
		and reset_res["end_speed_kmh"] < 1.0 and not reset_res["rolled_over"]
		and reset_res["max_abs_roll_deg"] < 5.0 and reset_res["end_grounded_wheels"] == 4
		and is_equal_approx(fuel_sys.get_fuel_l(), 12.34),
		"Vehicle reset restores spawn & 4-wheel stability without restoring fuel",
		"pos=%s, grounded=%d, fuel=%.2fL" % [str(vehicle.global_position), reset_res["end_grounded_wheels"], fuel_sys.get_fuel_l()]
	)

	# 開発用テスト機能（F6: 5L & LOW FUEL, F7: 倍率切替 1->20->100->1, F8: 0L, F9: +10L）
	world.dev_set_low_fuel()
	await process_frame
	await process_frame
	var f6_ok: bool = is_equal_approx(fuel_sys.get_fuel_l(), 5.0) and fuel_sys.is_low_fuel() and hud.is_low_fuel_warning_visible()
	world.dev_cycle_fuel_multiplier() # -> 20x
	var f7_20: float = fuel_sys.get_consumption_multiplier()
	world.dev_cycle_fuel_multiplier() # -> 100x
	var f7_100: float = fuel_sys.get_consumption_multiplier()
	world.dev_cycle_fuel_multiplier() # -> 1x
	var f7_1: float = fuel_sys.get_consumption_multiplier()
	world.dev_set_fuel_empty()
	var f8_ok: bool = fuel_sys.is_empty()
	world.dev_emergency_refill()
	var f9_ok: bool = is_equal_approx(fuel_sys.get_fuel_l(), 10.0) and not fuel_sys.is_empty()
	_assert(
		f6_ok and is_equal_approx(f7_20, 20.0) and is_equal_approx(f7_100, 100.0) and is_equal_approx(f7_1, 1.0) and f8_ok and f9_ok,
		"Dev test helpers (F6=5L/LOW, F7=1x/20x/100x, F8=0L, F9=+10L) work correctly",
		"f6=%s, f7=[%.0f,%.0f,%.0f], f8=%s, f9=%s" % [str(f6_ok), f7_20, f7_100, f7_1, str(f8_ok), str(f9_ok)]
	)

	# =========================================================================
	# Part F: ガソリンスタンド・給油条件5項目・指定量/上限クランプ・ロック・キャンセル・満タン・再始動
	# =========================================================================
	var lane_pos: Vector3 = station.get_refuel_lane_world_position(0)

	# 1) エリア外判定
	var cond_outside: Dictionary = station.check_refuel_conditions(vehicle)
	_assert(
		not station.is_vehicle_in_zone(vehicle) and not bool(cond_outside["can_refuel"]) and not hud.is_station_prompt_visible(),
		"Gas station rejects refueling outside zone",
		"in_zone=%s, reason=%s" % [str(cond_outside["in_zone"]), str(cond_outside["reason"])]
	)

	# 車両を給油レーンへ配置して条件判定テスト
	await _place_vehicle(world, vehicle, lane_pos, 0.0)
	await process_frame
	var in_zone_ok: bool = station.is_vehicle_in_zone(vehicle) and hud.is_station_prompt_visible()

	# 2) エンジン稼働中は拒否
	vehicle.start_engine()
	await _step_physics_frames(35)
	var cond_eng_on: Dictionary = station.check_refuel_conditions(vehicle)

	# 3) 非 P レンジ（D レンジ）は拒否 + 4) 移動中（非停車）は拒否
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	var cond_not_p: Dictionary = station.check_refuel_conditions(vehicle)
	vehicle.set_external_input(0.3, 0.0, 0.0, false)
	await _step_physics_frames(25)
	var cond_moving: Dictionary = station.check_refuel_conditions(vehicle)

	# 停止・P レンジ・エンジン停止・満タン時は拒否
	await _place_vehicle(world, vehicle, lane_pos, 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	vehicle.stop_engine()
	await _step_physics_frames(45)
	fuel_sys.set_fuel_l(40.0)
	var cond_full: Dictionary = station.check_refuel_conditions(vehicle)

	# 残量不足 + エリア内 + 停車 + P + エンジンOFF -> 給油可能!
	fuel_sys.set_fuel_l(20.0)
	var cond_ready: Dictionary = station.check_refuel_conditions(vehicle)
	_assert(
		in_zone_ok and not bool(cond_eng_on["can_refuel"]) and not bool(cond_not_p["can_refuel"])
		and not bool(cond_moving["can_refuel"]) and not bool(cond_full["can_refuel"]) and bool(cond_ready["can_refuel"]),
		"All 5 gas station refuel conditions (zone/stationary/P/engine OFF/not full) enforced accurately",
		"in_zone=%s, eng_on=%s, not_p=%s, moving=%s, full=%s, ready=%s" % [
			str(in_zone_ok), str(cond_eng_on["can_refuel"]), str(cond_not_p["can_refuel"]),
			str(cond_moving["can_refuel"]), str(cond_full["can_refuel"]), str(cond_ready["can_refuel"])
		]
	)

	# 給油メニュー開閉（F / A）＆ 給油中ロック（始動・P解除・発進防止）＆ 指定量給油（+3.0L）
	var completed_events: Array[Dictionary] = []
	var cancelled_events: Array[Dictionary] = []
	var hook_calls := {"settlement": 0, "time": 0}
	station.refuel_completed.connect(func(sid: String, ftype: String, added: float, cost: float, elapsed: float) -> void:
		completed_events.append({"station_id": sid, "fuel_type": ftype, "added_l": added, "cost_yen": cost, "elapsed_sec": elapsed})
	)
	station.refuel_cancelled.connect(func(sid: String, ftype: String, added: float, cost: float, elapsed: float) -> void:
		cancelled_events.append({"station_id": sid, "fuel_type": ftype, "added_l": added, "cost_yen": cost, "elapsed_sec": elapsed})
	)
	station.economy_settlement_hook = func(_sid: String, _ft: String, _add: float, _cost: float, _canc: bool) -> void:
		hook_calls["settlement"] += 1
	station.time_advance_hook = func(_sid: String, _sec: float) -> void:
		hook_calls["time"] += 1

	world.toggle_refuel_menu()
	var menu_opened: bool = hud.is_refuel_menu_visible()
	var started_3l: bool = station.start_refuel_amount(vehicle, 3.0)
	await _step_physics_frames(20)
	# 給油中の始動・シフト・発進防止チェック
	var locked_during: bool = vehicle.is_refueling_locked()
	var pos_during_refuel: Vector3 = vehicle.global_position
	vehicle.start_engine()
	var shift_while_refuel: bool = await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(30)
	var dist_while_refuel: float = vehicle.global_position.distance_to(pos_during_refuel)
	var eng_off_during_refuel: bool = not vehicle.is_engine_running() and vehicle.get_engine_state_name() == "OFF"
	vehicle.set_external_input(0.0, 0.0, 0.0, false)

	# 3.0L 給油完了まで待機（1.8 L/s -> 約 1.67 秒 = 100 フレーム）
	for _i in range(120):
		await physics_frame
		if not station.is_refueling():
			break

	_assert(
		started_3l and locked_during and eng_off_during_refuel and not shift_while_refuel and dist_while_refuel < 0.05 and not vehicle.is_refueling_locked(),
		"Refueling locks engine start, gear shift, and driving, then unlocks on completion",
		"locked=%s, eng_off=%s, shift=%s, dist=%.4fm, unlocked=%s" % [str(locked_during), str(eng_off_during_refuel), str(shift_while_refuel), dist_while_refuel, str(not vehicle.is_refueling_locked())]
	)
	_assert(
		menu_opened and absf(fuel_sys.get_fuel_l() - 23.0) < 0.08 and completed_events.size() == 1
		and absf(float(completed_events[0]["cost_yen"]) - 3.0 * 175.0) < 15.0 and hook_calls["settlement"] == 1 and hook_calls["time"] == 1,
		"Specified amount refueling (+3.0L) completes with provisional cost & economy/time hooks",
		"fuel=%.2fL, cost=¥%.0f, elapsed=%.2fs" % [fuel_sys.get_fuel_l(), float(completed_events[0]["cost_yen"]), float(completed_events[0]["elapsed_sec"])]
	)

	# 給油途中のキャンセル（+10L 要求して途中でキャンセル → 途中分保持・ロック解除・シグナル発火）
	var fuel_before_cancel: float = fuel_sys.get_fuel_l()
	var started_cancel: bool = station.start_refuel_amount(vehicle, 10.0)
	await _step_physics_frames(45) # 約 0.75s -> ~1.35L 給油
	world.handle_cancel_action()
	await _step_physics_frames(2)
	var added_before_cancel: float = fuel_sys.get_fuel_l() - fuel_before_cancel
	_assert(
		started_cancel and not station.is_refueling() and not vehicle.is_refueling_locked()
		and added_before_cancel > 0.8 and added_before_cancel < 5.0 and cancelled_events.size() == 1,
		"Mid-refuel cancellation keeps partial fuel, unlocks vehicle, and emits cancel signal",
		"added=%.2fL, fuel=%.2fL, cancelled_events=%d" % [added_before_cancel, fuel_sys.get_fuel_l(), cancelled_events.size()]
	)

	# タンク容量上限制御（残量 37.5L から +20L 要求 → 40.0L 上限クランプ）
	fuel_sys.set_fuel_l(37.5)
	var started_clamp: bool = station.start_refuel_amount(vehicle, 20.0)
	for _i in range(150):
		await physics_frame
		if not station.is_refueling():
			break
	_assert(
		started_clamp and absf(fuel_sys.get_fuel_l() - 40.0) < 0.02 and fuel_sys.get_fuel_l() <= 40.0,
		"Specified amount refueling clamps strictly to tank capacity (40.0 L)",
		"fuel=%.3fL, missing=%.4fL" % [fuel_sys.get_fuel_l(), fuel_sys.get_missing_fuel_l()]
	)

	# 燃料切れ状態から満タン給油（残量 0 -> 37.0L 経由で満タン完了）& 給油後のエンジン再始動
	fuel_sys.debug_set_empty()
	var started_empty_full: bool = station.start_refuel_amount(vehicle, 2.0) # まず 2.0L 給油して再始動確認用に残量確保
	for _i in range(120):
		await physics_frame
		if not station.is_refueling():
			break
	var fuel_after_empty_refuel: float = fuel_sys.get_fuel_l()

	# さらに満タン給油（37.5L -> 40.0L を start_refuel_full で検証）
	fuel_sys.set_fuel_l(37.5)
	var started_full: bool = station.start_refuel_full(vehicle)
	for _i in range(150):
		await physics_frame
		if not station.is_refueling():
			break
	var full_tank_ok: bool = started_full and absf(fuel_sys.get_fuel_l() - 40.0) < 0.02 and fuel_sys.get_missing_fuel_l() < 0.02

	# 給油メニューを B 相当で閉じて、給油後のエンジン再始動が成功すること
	world.handle_cancel_action()
	var menu_closed: bool = not hud.is_refuel_menu_visible()
	vehicle.start_engine()
	await _step_physics_frames(40)
	_assert(
		started_empty_full and fuel_after_empty_refuel >= 1.9 and full_tank_ok and menu_closed and vehicle.is_engine_running(),
		"Full tank refueling succeeds and engine restarts cleanly after refueling from empty",
		"after_empty=%.2fL, final_fuel=%.2fL, menu_closed=%s, engine=%s" % [fuel_after_empty_refuel, fuel_sys.get_fuel_l(), str(menu_closed), vehicle.get_engine_state_name()]
	)

	# =========================================================================
	# Part G: ゲームパッド対応（Xbox 基準 InputMap・アナログ/デッドゾーン・切断リセット・デバイス切替・デバッグHUD）
	# =========================================================================
	var bindings_ok: bool = (
		_has_joy_axis_binding("drive_throttle", JOY_AXIS_TRIGGER_RIGHT, 1.0)
		and _has_joy_axis_binding("drive_brake", JOY_AXIS_TRIGGER_LEFT, 1.0)
		and _has_joy_axis_binding("drive_steer_left", JOY_AXIS_LEFT_X, -1.0)
		and _has_joy_axis_binding("drive_steer_right", JOY_AXIS_LEFT_X, 1.0)
		and _has_joy_button_binding("shift_towards_p", JOY_BUTTON_LEFT_SHOULDER)
		and _has_joy_button_binding("shift_towards_d", JOY_BUTTON_RIGHT_SHOULDER)
		and _has_joy_button_binding("drive_handbrake", JOY_BUTTON_X)
		and _has_joy_button_binding("engine_toggle", JOY_BUTTON_Y)
		and _has_joy_button_binding("refuel_menu", JOY_BUTTON_A)
		and _has_key_binding("refuel_menu", KEY_F)
		and _has_joy_button_binding("ui_cancel_action", JOY_BUTTON_B)
		and _has_joy_button_binding("camera_toggle", JOY_BUTTON_RIGHT_STICK)
		and _has_joy_button_binding("game_pause", JOY_BUTTON_START)
	)
	_assert(
		bindings_ok,
		"Xbox-baseline gamepad & keyboard InputMap bindings are all configured",
		"all_13_bindings=%s" % str(bindings_ok)
	)

	var inp_handler: VehicleInputHandler = vehicle.get_input_handler()
	var dz_trig_below: float = inp_handler.apply_trigger_deadzone(0.05)
	var dz_trig_mid: float = inp_handler.apply_trigger_deadzone(0.53)
	var dz_trig_full: float = inp_handler.apply_trigger_deadzone(1.0)
	var dz_stick_below: float = inp_handler.apply_stick_deadzone(0.11)
	var dz_stick_neg_below: float = inp_handler.apply_stick_deadzone(-0.11)
	var dz_stick_mid: float = inp_handler.apply_stick_deadzone(0.56)
	var dz_stick_neg_full: float = inp_handler.apply_stick_deadzone(-1.0)
	_assert(
		dz_trig_below == 0.0 and absf(dz_trig_mid - 0.5) < 0.02 and is_equal_approx(dz_trig_full, 1.0)
		and dz_stick_below == 0.0 and dz_stick_neg_below == 0.0 and absf(dz_stick_mid - 0.5) < 0.02 and is_equal_approx(dz_stick_neg_full, -1.0),
		"Trigger (0.06) and left stick (0.12) deadzone & 0..1 rescaling work accurately",
		"trig=[%.3f, %.3f, %.3f], stick=[%.3f, %.3f, %.3f]" % [dz_trig_below, dz_trig_mid, dz_trig_full, dz_stick_below, dz_stick_mid, dz_stick_neg_full]
	)

	# キーボード ⇔ ゲームパッド シームレス切替 & デバッグ入力 HUD 表示
	var ev_joy_btn := InputEventJoypadButton.new()
	ev_joy_btn.button_index = JOY_BUTTON_A
	ev_joy_btn.pressed = true
	inp_handler._input(ev_joy_btn)
	var dev_after_joy: String = inp_handler.get_active_input_device()

	vehicle.set_external_input(0.50, 0.25, -0.40, true)
	await _step_physics_frames(2)
	await process_frame
	var dbg_state: Dictionary = vehicle.get_input_debug_state()
	var hud_dbg_text: String = hud.get_displayed_input_debug_text()

	var ev_key := InputEventKey.new()
	ev_key.physical_keycode = KEY_W
	ev_key.pressed = true
	inp_handler._input(ev_key)
	var dev_after_key: String = inp_handler.get_active_input_device()

	# 切断時の入力ゼロリセット（残留防止）
	inp_handler._input(ev_joy_btn)
	vehicle.set_external_input(0.85, 0.40, 0.75, true)
	inp_handler.on_joy_connection_changed(0, false)
	await _step_physics_frames(2)
	var dbg_after_disconnect: Dictionary = vehicle.get_input_debug_state()

	_assert(
		dev_after_joy == "Gamepad" and dev_after_key == "Keyboard"
		and absf(float(dbg_state["throttle"]) - 0.50) < 0.01 and absf(float(dbg_state["foot_brake"]) - 0.25) < 0.01
		and absf(float(dbg_state["steer"]) - (-0.40)) < 0.01 and bool(dbg_state["handbrake"])
		and hud_dbg_text.contains("[Gamepad]") and hud_dbg_text.contains("50%") and hud_dbg_text.contains("25%"),
		"Keyboard/Gamepad switching & debug input HUD display work seamlessly",
		"joy=%s, key=%s, hud=%s" % [dev_after_joy, dev_after_key, hud_dbg_text]
	)
	_assert(
		float(dbg_after_disconnect["throttle"]) == 0.0 and float(dbg_after_disconnect["foot_brake"]) == 0.0
		and float(dbg_after_disconnect["steer"]) == 0.0 and not bool(dbg_after_disconnect["handbrake"])
		and str(dbg_after_disconnect["device"]) == "Keyboard",
		"Gamepad disconnect immediately zeroes all inputs without residual values",
		str(dbg_after_disconnect)
	)

	# 最終: エンジン停止クリーンアップ確認
	vehicle.clear_external_input()
	vehicle.stop_engine()
	await _step_physics_frames(75)
	_assert(
		not vehicle.is_engine_running() and vehicle.get_engine_rpm() < 50.0,
		"Engine stop cleanly returns RPM to 0",
		"state=%s, rpm=%.1f" % [vehicle.get_engine_state_name(), vehicle.get_engine_rpm()]
	)

	world.queue_free()
	await process_frame
	_finish()


func _finish() -> void:
	print("=== Headless Full Regression & v0.0.5 Verification Finished (passed=%d, failures=%d) ===" % [_pass_count, _failures.size()])
	if _failures.is_empty():
		quit(0)
	else:
		quit(1)
