extends SceneTree
## Linux ヘッドレス環境向け 自動物理シミュレーション・回帰＆v0.0.4検証テスト
## 既存の全回帰範囲を維持しつつ、ガソリンエンジン・4速AT・シフト安全制御・クリープ・
## エンジンブレーキ・サウンドパラメータ変化を網羅検証する。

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


func _run_all_tests() -> void:
	print("=== Headless Regression & v0.0.4 Powertrain/AT/Audio Verification Start ===")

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

	_assert(vehicle != null, "Vehicle node spawned")
	_assert(camera != null, "FollowCamera node spawned")
	_assert(hud != null, "DrivingHud node spawned")
	_assert(audio != null and audio.get_debug_state()["initialized"], "VehicleAudioController initialized")
	if vehicle == null:
		_finish()
		return

	# -------------------------------------------------------------------------
	# Part A: 初期状態（Pレンジ・エンジン停止）・60Hz・FWD・エンジン始動/停止・空ぶかし・レブリミット
	# -------------------------------------------------------------------------
	await _step_physics_frames(30)
	_assert(Engine.physics_ticks_per_second == 60, "Physics tick rate remains 60Hz", "tps=%d" % Engine.physics_ticks_per_second)
	_assert(
		vehicle.get_shift_position_name() == "P" and not vehicle.is_engine_running() and vehicle.get_engine_state_name() == "OFF",
		"Initial state is P range and engine OFF",
		"shift=%s, engine=%s" % [vehicle.get_shift_position_name(), vehicle.get_engine_state_name()]
	)

	var dt_info: Dictionary = vehicle.get_drivetrain_summary()
	_assert(
		dt_info["fl_traction"] and dt_info["fr_traction"] and not dt_info["rl_traction"] and not dt_info["rr_traction"]
		and dt_info["fl_steering"] and dt_info["fr_steering"] and not dt_info["rl_steering"] and not dt_info["rr_steering"],
		"FWD drivetrain & front steering configured correctly",
		str(dt_info)
	)

	# エンジン停止中のサウンド状態
	var audio_off: Dictionary = audio.get_debug_state()
	_assert(audio_off["mode"] == "OFF" and audio_off["engine_gain"] < 0.02, "Audio idle silent when engine OFF", str(audio_off))

	# 不正シフト拒否: フットブレーキなしで P からの解除は拒否される
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	await _step_physics_frames(2)
	var illegal_leave_p: bool = vehicle.request_shift_towards_d()
	_assert(
		not illegal_leave_p and vehicle.get_shift_position_name() == "P" and vehicle.get_shift_feedback() != "",
		"Shifting out of P without foot brake is rejected",
		"shift=%s, feedback=%s" % [vehicle.get_shift_position_name(), vehicle.get_shift_feedback()]
	)

	# エンジン停止中に D へ入れてアクセルを踏んでも駆動力が遮断されること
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

	# P レンジでの空ぶかし & レブリミット検証 + 車両固定（パーキングロック独立性）
	var pos_p_rev: Vector3 = vehicle.global_position
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(90)
	var peak_p_rpm: float = vehicle.get_engine_rpm()
	var dist_p_rev: float = vehicle.global_position.distance_to(pos_p_rev)
	var audio_rev: Dictionary = audio.get_debug_state()
	_assert(
		peak_p_rpm >= 6300.0 and peak_p_rpm <= 6900.0 and dist_p_rev < 0.15,
		"P range allows free-revving to rev limit while holding vehicle stationary",
		"rpm=%.0f, dist=%.4fm, parking_lock=%s, handbrake=%s" % [peak_p_rpm, dist_p_rev, str(vehicle.is_parking_locked()), str(vehicle.is_handbrake_active())]
	)
	_assert(
		audio_rev["mode"] == "RUNNING" and audio_rev["engine_freq_hz"] > 120.0 and audio_rev["engine_gain"] > 0.15,
		"Audio pitch & gain respond to high engine RPM",
		"freq=%.1fHz, gain=%.3f" % [audio_rev["engine_freq_hz"], audio_rev["engine_gain"]]
	)

	# N レンジでの駆動力遮断 & Pレンジとパーキングブレーキの独立性確認
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.N)
	var pos_n_test: Vector3 = vehicle.global_position
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(45)
	var dist_n_test: float = vehicle.global_position.distance_to(pos_n_test)
	_assert(
		vehicle.get_shift_position_name() == "N" and not vehicle.is_parking_locked() and dist_n_test < 0.2,
		"N range disconnects drive force and releases parking lock",
		"dist=%.4fm, parking_lock=%s" % [dist_n_test, str(vehicle.is_parking_locked())]
	)

	# N レンジでパーキングブレーキ単独使用: パーキングロックとは独立して機能、ブレーキランプ消灯、HUD警告灯ON
	vehicle.set_external_input(0.0, 0.0, 0.0, true)
	await _step_physics_frames(15)
	await process_frame
	_assert(
		not vehicle.is_parking_locked() and vehicle.is_handbrake_active() and not vehicle.is_brake_light_on() and hud.is_parking_brake_indicator_visible(),
		"Parking brake operates independently of P range without lighting brake lamps",
		"p_lock=%s, hb=%s, brake_light=%s, hud_pb=%s" % [str(vehicle.is_parking_locked()), str(vehicle.is_handbrake_active()), str(vehicle.is_brake_light_on()), str(hud.is_parking_brake_indicator_visible())]
	)

	# パーキングブレーキ + フットブレーキ同時使用: ブレーキランプ点灯
	vehicle.set_external_input(0.0, 1.0, 0.0, true)
	await _step_physics_frames(5)
	_assert(
		vehicle.is_brake_light_on() and visuals != null and visuals.is_brake_light_lit(),
		"Foot brake + parking brake simultaneously turns brake lights ON",
		"brake_light=%s" % str(vehicle.is_brake_light_on())
	)

	# 停車時の速度表示ちらつきゼロ & トリップ非増加
	vehicle.set_external_input(0.0, 0.0, 0.0, true)
	await _step_physics_frames(20)
	var trip_pb_start: float = vehicle.get_trip_m()
	var pb_nonzero_frames: int = 0
	for _i in range(60):
		await physics_frame
		if int(roundf(vehicle.get_display_speed_kmh())) != 0:
			pb_nonzero_frames += 1
	_assert(
		pb_nonzero_frames == 0 and (vehicle.get_trip_m() - trip_pb_start) < 0.001,
		"Stationary speed display stays 0 km/h and trip meter does not increment",
		"nonzero=%d/60, trip_delta=%.5fm" % [pb_nonzero_frames, vehicle.get_trip_m() - trip_pb_start]
	)

	# -------------------------------------------------------------------------
	# Part B: クリープ現象・Dレンジ前進・自動変速・エンジンブレーキ・不正シフト拒否・Rレンジ後退
	# -------------------------------------------------------------------------
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -140.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)

	# クリープ現象: Dレンジ・アクセルOFF・ブレーキOFFで緩やかに前進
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

	# Dレンジ前進加速（2.0秒）— 従来加速感からの大幅逸脱がないことを確認
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -170.0), 0.0)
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

	# そのまま加速を継続して自動変速（D1 -> D2 以上）とロード/風切り音パラメータ上昇を確認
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

	# エンジンブレーキ: 高速域からアクセルオフで減速すること
	var speed_before_eb: float = vehicle.get_speed_kmh()
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	await _step_physics_frames(120)
	var speed_after_eb: float = vehicle.get_speed_kmh()
	_assert(
		speed_after_eb < speed_before_eb - 3.0,
		"Engine braking decelerates vehicle on throttle lift-off",
		"before=%.1fkm/h -> after=%.1fkm/h" % [speed_before_eb, speed_after_eb]
	)

	# フットブレーキ減速 & ブレーキランプ点灯確認
	var speed_before_fb: float = vehicle.get_speed_kmh()
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(10)
	var fb_lamp_ok: bool = vehicle.is_brake_light_on() and visuals != null and visuals.is_brake_light_lit()
	await _step_physics_frames(80)
	_assert(
		fb_lamp_ok and vehicle.get_speed_kmh() < speed_before_fb * 0.5,
		"Foot brake decelerates vehicle and lights brake lamps",
		"before=%.1f -> after=%.1fkm/h, lamp=%s" % [speed_before_fb, vehicle.get_speed_kmh(), str(fb_lamp_ok)]
	)

	# R レンジでのアクセル後退 + バックランプ点灯 + 後退中の D 切替拒否
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 0.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.R)
	var pos_rev_start: Vector3 = vehicle.global_position
	var fwd_rev: Vector3 = vehicle.get_forward_direction()
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(90)
	var rev_travel_m: float = (vehicle.global_position - pos_rev_start).dot(fwd_rev)
	var illegal_d_reversing: bool = vehicle.request_shift_position(TransmissionBase.ShiftPosition.D)
	_assert(
		rev_travel_m < -3.0 and vehicle.is_reverse_light_on() and not vehicle.is_brake_light_on(),
		"R range reverses with throttle and lights reverse lamp only",
		"travel=%.2fm, rev_lamp=%s, brake_lamp=%s" % [rev_travel_m, str(vehicle.is_reverse_light_on()), str(vehicle.is_brake_light_on())]
	)
	_assert(
		not illegal_d_reversing and vehicle.get_shift_position_name() == "R",
		"Shifting to D while reversing is rejected",
		"shift=%s" % vehicle.get_shift_position_name()
	)

	# -------------------------------------------------------------------------
	# Part C: 既存機能の回帰テスト（横転対策・坂道・リセット・運転席カメラ固定・ステアリング非貫通）
	# -------------------------------------------------------------------------
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -160.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)

	# 中速急旋回
	var mid_entry_kmh: float = await _accelerate_to_speed(vehicle, 50.0, 240)
	vehicle.set_external_input(0.6, 0.0, 1.0, false)
	var mid_turn: Dictionary = await _monitor_physics_frames(vehicle, 90)
	_assert(
		not mid_turn["rolled_over"] and mid_turn["max_abs_roll_deg"] < 22.0 and mid_turn["end_grounded_wheels"] >= 3,
		"Mid-speed sharp turn stability (regression)",
		"entry=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [mid_entry_kmh, mid_turn["max_abs_roll_deg"], mid_turn["end_grounded_wheels"]]
	)

	# 高速急旋回
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -175.0), 0.0)
	var high_entry_kmh: float = await _accelerate_to_speed(vehicle, 78.0, 420)
	vehicle.set_external_input(0.7, 0.0, -1.0, false)
	var high_turn: Dictionary = await _monitor_physics_frames(vehicle, 90)
	_assert(
		not high_turn["rolled_over"] and high_turn["max_abs_roll_deg"] < 25.0 and high_turn["end_grounded_wheels"] >= 3,
		"High-speed sharp turn stability (regression)",
		"entry=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [high_entry_kmh, high_turn["max_abs_roll_deg"], high_turn["end_grounded_wheels"]]
	)

	# 坂道登坂 + 運転席カメラ完全固定回帰
	var expected_driver_local := Vector3(-0.36, 1.25, 0.08)
	await _place_vehicle(world, vehicle, Vector3(-68.0, 0.25, -34.0), 0.0)
	camera.set_mode(FollowCamera.CameraMode.DRIVER)
	vehicle.set_external_input(0.85, 0.0, 0.0, false)
	var slope_cam: Dictionary = await _monitor_driver_camera_drift(vehicle, camera, expected_driver_local, 240)
	_assert(
		vehicle.global_position.y > 2.5 and not vehicle.is_rolled_over() and slope_cam["max_pos_err_m"] < 0.001,
		"Slope climb & rigidly locked driver camera (regression)",
		"y=%.2fm, max_cam_err=%.6fm, min_fwd_dot=%.6f" % [vehicle.global_position.y, slope_cam["max_pos_err_m"], slope_cam["min_fwd_dot"]]
	)
	camera.set_mode(FollowCamera.CameraMode.CHASE)

	# ステアリング非貫通幾何検証
	var clearance: Dictionary = visuals.get_interior_clearance_info()
	_assert(
		clearance["z_clearance_m"] > 0.05 and clearance["wheel_top_y"] < expected_driver_local.y,
		"Steering wheel clears dashboard (regression)",
		"z_clearance=%.3fm" % clearance["z_clearance_m"]
	)

	# 車両リセット + エンジン停止テスト
	vehicle.clear_external_input()
	world.reset_player_vehicle()
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	await _step_physics_frames(30)
	vehicle.stop_engine()
	await _step_physics_frames(75)
	_assert(
		vehicle.global_position.distance_to(Vector3(0.0, 0.15, 0.0)) < 1.0
		and not vehicle.is_engine_running()
		and vehicle.get_engine_rpm() < 50.0,
		"Vehicle reset & engine stop cleanly return RPM to 0",
		"pos=%s, state=%s, rpm=%.1f" % [str(vehicle.global_position), vehicle.get_engine_state_name(), vehicle.get_engine_rpm()]
	)

	_finish()


func _finish() -> void:
	print("=== Headless Regression & v0.0.4 Verification Finished (passed=%d, failures=%d) ===" % [_pass_count, _failures.size()])
	if _failures.is_empty():
		quit(0)
	else:
		quit(1)
