extends SceneTree
## Linux ヘッドレス環境向け 自動物理シミュレーション・回帰＆不具合修正検証テスト（v0.0.3）
## 既存の 23 アサーションをすべて維持したうえで、v0.0.3 の修正項目を網羅検証する。
## 実行例:
##   $HOME/.local/opt/godot/godot --headless --path Game --script res://tests/headless_smoke_test.gd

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

	return {
		"max_abs_roll_deg": max_abs_roll_deg,
		"min_grounded_wheels": min_grounded_wheels,
		"end_grounded_wheels": vehicle.get_grounded_wheel_count(),
		"rolled_over": rolled_over,
		"peak_speed_kmh": peak_speed_kmh,
		"end_speed_kmh": vehicle.get_speed_kmh(),
		"max_y": max_y,
		"end_y": vehicle.global_position.y,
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


func _accelerate_to_speed(vehicle: VehicleController, target_kmh: float, max_frames: int) -> float:
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	for _i in range(max_frames):
		await physics_frame
		if vehicle.get_speed_kmh() >= target_kmh:
			break
	return vehicle.get_speed_kmh()


func _run_all_tests() -> void:
	print("=== Headless Regression & v0.0.3 Bugfix Verification Start ===")

	# -------------------------------------------------------------------------
	# Part A: 既存回帰テスト（v0.0.1 / v0.0.2 の 23 アサーションをすべて維持）
	# -------------------------------------------------------------------------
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
	_assert(vehicle != null, "Vehicle node spawned")
	_assert(camera != null, "FollowCamera node spawned")
	_assert(hud != null, "DrivingHud node spawned")
	if vehicle == null:
		_finish()
		return

	# 1. 車両初期位置と着地安定化 + FWD 駆動/操舵設定確認
	await _step_physics_frames(30)
	var initial_pos: Vector3 = vehicle.global_position
	var initial_forward: Vector3 = vehicle.get_forward_direction()
	_assert(
		initial_pos.y > -0.2 and initial_pos.y < 2.0 and initial_pos.distance_to(Vector3(0, 0.2, 0)) < 2.0,
		"Vehicle initial spawn & settle on ground",
		"pos=%s, grounded=%d" % [str(initial_pos), vehicle.get_grounded_wheel_count()]
	)
	_assert(vehicle.specs != null and vehicle.specs.mass_kg > 500.0, "VehicleSpecs resource applied", "mass=%.1fkg" % vehicle.mass)

	var dt_info: Dictionary = vehicle.get_drivetrain_summary()
	_assert(
		dt_info["fl_traction"] and dt_info["fr_traction"] and not dt_info["rl_traction"] and not dt_info["rr_traction"]
		and dt_info["fl_steering"] and dt_info["fr_steering"] and not dt_info["rl_steering"] and not dt_info["rr_steering"],
		"FWD drivetrain & front steering configured correctly",
		str(dt_info)
	)

	# 2. アクセル入力による前進（2.0秒）
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(120)
	var after_accel_pos: Vector3 = vehicle.global_position
	var forward_travel_m: float = (after_accel_pos - initial_pos).dot(initial_forward)
	var speed_after_accel_kmh: float = vehicle.get_speed_kmh()
	var shift_after_accel: String = vehicle.get_shift_state()
	_assert(
		forward_travel_m > 5.0 and speed_after_accel_kmh > 25.0,
		"Throttle accelerates vehicle forward (regression)",
		"travel=%.2fm, speed=%.1fkm/h, shift=%s, trip=%.3fkm" % [forward_travel_m, speed_after_accel_kmh, shift_after_accel, vehicle.get_trip_km()]
	)

	# 3. ブレーキ入力による減速（1.5秒）
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(90)
	var speed_after_brake_kmh: float = vehicle.get_speed_kmh()
	_assert(
		speed_after_brake_kmh < speed_after_accel_kmh * 0.5,
		"Brake decelerates vehicle (regression)",
		"before=%.1fkm/h -> after=%.1fkm/h" % [speed_after_accel_kmh, speed_after_brake_kmh]
	)

	# 4. 操舵入力による進行方向の変化（1.5秒）
	var forward_before_steer: Vector3 = vehicle.get_forward_direction()
	vehicle.set_external_input(0.75, 0.0, 1.0, false)
	await _step_physics_frames(90)
	var forward_after_steer: Vector3 = vehicle.get_forward_direction()
	var heading_change_deg: float = rad_to_deg(forward_before_steer.angle_to(forward_after_steer))
	_assert(
		heading_change_deg > 10.0 and not vehicle.is_rolled_over(),
		"Steering changes vehicle heading without rollover",
		"heading_delta=%.1fdeg, roll=%.1fdeg" % [heading_change_deg, vehicle.get_roll_angle_deg()]
	)

	# 5. 後退テスト（停止状態から S 入力 1.5秒）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 0.0), 0.0)
	var pos_before_rev: Vector3 = vehicle.global_position
	var fwd_before_rev: Vector3 = vehicle.get_forward_direction()
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(90)
	var rev_travel_m: float = (vehicle.global_position - pos_before_rev).dot(fwd_before_rev)
	_assert(
		rev_travel_m < -2.0 and vehicle.get_shift_state() == "R",
		"Reverse input moves vehicle backward from standstill",
		"travel=%.2fm, shift=%s" % [rev_travel_m, vehicle.get_shift_state()]
	)

	# 6. パーキングブレーキテスト
	vehicle.set_external_input(0.0, 0.0, 0.0, true)
	await _step_physics_frames(60)
	_assert(
		vehicle.is_handbrake_active() and vehicle.get_speed_kmh() < 2.0,
		"Parking brake stops and holds vehicle",
		"speed=%.2fkm/h, shift=%s" % [vehicle.get_speed_kmh(), vehicle.get_shift_state()]
	)

	# -------------------------------------------------------------------------
	# Part B: 横転対策・走行安定性回帰テスト（低速/中速/高速/連続操舵/坂道/リセット）
	# -------------------------------------------------------------------------

	# 7. 低速での急旋回（約 22 km/h）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -140.0), 0.0)
	var low_entry_kmh: float = await _accelerate_to_speed(vehicle, 22.0, 120)
	vehicle.set_external_input(0.5, 0.0, 1.0, false)
	var low_turn: Dictionary = await _monitor_physics_frames(vehicle, 90)
	_assert(
		not low_turn["rolled_over"] and low_turn["max_abs_roll_deg"] < 18.0 and low_turn["end_grounded_wheels"] >= 3,
		"Low-speed sharp turn stays stable (no rollover)",
		"entry=%.1fkm/h, end=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [low_entry_kmh, low_turn["end_speed_kmh"], low_turn["max_abs_roll_deg"], low_turn["end_grounded_wheels"]]
	)

	# 8. 中速での急旋回（約 50 km/h）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -150.0), 0.0)
	var mid_entry_kmh: float = await _accelerate_to_speed(vehicle, 50.0, 240)
	vehicle.set_external_input(0.6, 0.0, 1.0, false)
	var mid_turn: Dictionary = await _monitor_physics_frames(vehicle, 90)
	_assert(
		not mid_turn["rolled_over"] and mid_turn["max_abs_roll_deg"] < 22.0 and mid_turn["end_grounded_wheels"] >= 3,
		"Mid-speed sharp turn stays stable (no rollover)",
		"entry=%.1fkm/h, end=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [mid_entry_kmh, mid_turn["end_speed_kmh"], mid_turn["max_abs_roll_deg"], mid_turn["end_grounded_wheels"]]
	)

	# 9. 高速での急旋回（約 80 km/h）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -170.0), 0.0)
	var high_entry_kmh: float = await _accelerate_to_speed(vehicle, 80.0, 420)
	vehicle.set_external_input(0.7, 0.0, -1.0, false)
	var high_turn: Dictionary = await _monitor_physics_frames(vehicle, 90)
	_assert(
		not high_turn["rolled_over"] and high_turn["max_abs_roll_deg"] < 25.0 and high_turn["end_grounded_wheels"] >= 3,
		"High-speed sharp turn stays stable (no rollover)",
		"entry=%.1fkm/h, end=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [high_entry_kmh, high_turn["end_speed_kmh"], high_turn["max_abs_roll_deg"], high_turn["end_grounded_wheels"]]
	)

	# 10. 左右連続操舵（スラローム）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -160.0), 0.0)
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
		"Alternating left-right steering (slalom) stays stable",
		"entry=%.1fkm/h, end=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [slalom_entry_kmh, vehicle.get_speed_kmh(), slalom_max_roll, vehicle.get_grounded_wheel_count()]
	)

	# 11. 坂道登坂安定性
	await _place_vehicle(world, vehicle, Vector3(-68.0, 0.25, -34.0), 0.0)
	vehicle.set_external_input(0.85, 0.0, 0.0, false)
	var slope_res: Dictionary = await _monitor_physics_frames(vehicle, 330)
	_assert(
		not slope_res["rolled_over"] and slope_res["max_y"] > 3.0 and slope_res["max_abs_roll_deg"] < 15.0 and slope_res["end_grounded_wheels"] >= 3,
		"Gentle slope climb stability",
		"max_y=%.2fm, peak=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [slope_res["max_y"], slope_res["peak_speed_kmh"], slope_res["max_abs_roll_deg"], slope_res["end_grounded_wheels"]]
	)

	# 12. 車両リセット後の安定性
	vehicle.clear_external_input()
	world.reset_player_vehicle()
	var reset_res: Dictionary = await _monitor_physics_frames(vehicle, 45)
	var reset_pos: Vector3 = vehicle.global_position
	_assert(
		reset_pos.distance_to(Vector3(0.0, 0.15, 0.0)) < 1.0
		and reset_res["end_speed_kmh"] < 1.0
		and not reset_res["rolled_over"]
		and reset_res["max_abs_roll_deg"] < 5.0
		and reset_res["end_grounded_wheels"] == 4,
		"Vehicle reset restores spawn position & 4-wheel stability",
		"pos=%s, speed=%.2fkm/h, max_roll=%.1fdeg, grounded=%d" % [str(reset_pos), reset_res["end_speed_kmh"], reset_res["max_abs_roll_deg"], reset_res["end_grounded_wheels"]]
	)

	# 13. 運転席カメラ基本切り替え・位置・向き・レイヤー検証（既存 4 アサーション維持）
	var expected_driver_local := Vector3(-0.36, 1.25, 0.08)
	if camera != null:
		var mode_initial: String = camera.get_mode_name()
		var chase_layer2_enabled: bool = camera.get_active_camera().get_cull_mask_value(2)
		camera.toggle_mode()
		await _step_physics_frames(5)

		var active_driver_cam: Camera3D = camera.get_active_camera()
		var mode_driver: String = camera.get_mode_name()
		var driver_layer2_disabled: bool = not active_driver_cam.get_cull_mask_value(2)
		var driver_local_pos: Vector3 = vehicle.to_local(active_driver_cam.global_position)
		var cam_forward: Vector3 = (-active_driver_cam.global_transform.basis.z).normalized()
		var veh_forward: Vector3 = vehicle.get_forward_direction()
		var forward_dot: float = cam_forward.dot(veh_forward)

		_assert(mode_initial == "Chase" and mode_driver == "Driver", "Driver camera mode toggles cleanly", "%s -> %s" % [mode_initial, mode_driver])
		_assert(
			chase_layer2_enabled and driver_layer2_disabled and active_driver_cam.near <= 0.08 and active_driver_cam.current,
			"Driver camera hides exterior-only layer 2 and uses tight near clip",
			"chase_L2=%s, driver_L2=%s, near=%.2f, current=%s" % [str(chase_layer2_enabled), str(not driver_layer2_disabled), active_driver_cam.near, str(active_driver_cam.current)]
		)
		_assert(
			driver_local_pos.x < -0.20 and driver_local_pos.y > 1.10 and driver_local_pos.y < 1.40 and forward_dot > 0.99,
			"Driver camera position (RHD) and forward orientation are valid",
			"local_pos=%s, forward_dot=%.4f" % [str(driver_local_pos), forward_dot]
		)

		camera.toggle_mode()
		await _step_physics_frames(3)
		_assert(
			camera.get_mode_name() == "Chase" and camera.get_active_camera().get_cull_mask_value(2) and camera.current,
			"Chase camera restores full vehicle visibility",
			"mode=%s, layer2=%s, current=%s" % [camera.get_mode_name(), str(camera.get_active_camera().get_cull_mask_value(2)), str(camera.current)]
		)

	# -------------------------------------------------------------------------
	# Part C: v0.0.3 新規回帰テスト（停車速度・トリップ・灯火類・運転席カメラ固定・内装クリアランス・60Hz）
	# -------------------------------------------------------------------------

	# 14. project.godot デフォルト削除後も物理演算周波数 60Hz が維持されていること
	_assert(
		Engine.physics_ticks_per_second == 60,
		"Physics tick rate remains 60Hz via engine default",
		"physics_ticks_per_second=%d" % Engine.physics_ticks_per_second
	)

	# 15. 停車時の速度表示（無入力 60 フレーム連続で 0 km/h、ちらつき 0 回）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 0.0), 0.0)
	var idle_nonzero_frames: int = 0
	for _i in range(60):
		await physics_frame
		if int(roundf(vehicle.get_display_speed_kmh())) != 0:
			idle_nonzero_frames += 1
	_assert(
		idle_nonzero_frames == 0 and vehicle.is_stationary(),
		"Stationary display speed stays at 0 km/h without flicker",
		"nonzero_frames=%d/60, phys_speed=%.3fkm/h" % [idle_nonzero_frames, vehicle.get_speed_kmh()]
	)

	# 16. パーキングブレーキ使用中の速度表示・意図しない移動なし・トリップ非増加・ブレーキランプ消灯・HUD警告灯ON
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
	var visuals: VehicleVisuals = vehicle.get_visuals()

	_assert(
		pb_nonzero_frames == 0 and pb_drift_m < 0.05,
		"Parking brake holds 0 km/h display without unintended drift",
		"nonzero_frames=%d/60, drift=%.4fm" % [pb_nonzero_frames, pb_drift_m]
	)
	_assert(
		trip_pb_delta_m < 0.001,
		"Trip meter does not increment while stationary under parking brake",
		"trip_delta=%.5fm" % trip_pb_delta_m
	)
	_assert(
		not vehicle.is_brake_light_on() and visuals != null and not visuals.is_brake_light_lit() and hud.is_parking_brake_indicator_visible(),
		"Parking brake alone keeps brake lights OFF and shows HUD warning",
		"brake_light=%s, hud_pb=%s" % [str(vehicle.is_brake_light_on()), str(hud.is_parking_brake_indicator_visible())]
	)

	# 17. パーキングブレーキ + フットブレーキ同時使用時：ブレーキランプ点灯
	vehicle.set_external_input(0.0, 1.0, 0.0, true)
	await _step_physics_frames(5)
	_assert(
		vehicle.is_brake_light_on() and visuals != null and visuals.is_brake_light_lit() and vehicle.is_parking_brake_indicator_on(),
		"Foot brake + parking brake simultaneously turns brake lights ON",
		"brake_light=%s, visual_lit=%s" % [str(vehicle.is_brake_light_on()), str(visuals.is_brake_light_lit())]
	)

	# 18. 低速移動時の速度表示（実際に動いているときは低速でも適切に表示）
	vehicle.set_external_input(0.25, 0.0, 0.0, false)
	await _step_physics_frames(45)
	var low_disp_kmh: float = vehicle.get_display_speed_kmh()
	_assert(
		not vehicle.is_stationary() and low_disp_kmh >= 2.0 and low_disp_kmh <= 25.0,
		"Low-speed movement displays accurate non-zero speed",
		"display=%.2fkm/h, phys=%.2fkm/h" % [low_disp_kmh, vehicle.get_speed_kmh()]
	)

	# 19. フットブレーキ単独使用時（前進中の S 入力）：ブレーキランプ点灯
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(45)
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(5)
	_assert(
		vehicle.is_brake_light_on() and visuals != null and visuals.is_brake_light_lit() and not vehicle.is_reverse_light_on(),
		"Foot brake while moving forward turns brake lights ON",
		"brake_light=%s, reverse_light=%s" % [str(vehicle.is_brake_light_on()), str(vehicle.is_reverse_light_on())]
	)

	# 20. 後退時のバックランプ点灯（ブレーキランプ消灯）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 0.0), 0.0)
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(20)
	_assert(
		vehicle.is_reverse_light_on() and visuals != null and visuals.is_reverse_light_lit() and not vehicle.is_brake_light_on(),
		"Reverse turns reverse light ON and keeps brake lights OFF",
		"reverse_light=%s, brake_light=%s" % [str(vehicle.is_reverse_light_on()), str(vehicle.is_brake_light_on())]
	)

	# 21. 運転席カメラ相対位置固定テスト（加速 / 減速 / 急旋回 / 坂道 / 視点切替直後）
	if camera != null:
		await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -140.0), 0.0)
		camera.set_mode(FollowCamera.CameraMode.DRIVER)
		await _step_physics_frames(2)

		# 加速中
		vehicle.set_external_input(1.0, 0.0, 0.0, false)
		var cam_accel: Dictionary = await _monitor_driver_camera_drift(vehicle, camera, expected_driver_local, 90)
		_assert(
			cam_accel["max_pos_err_m"] < 0.001 and cam_accel["min_fwd_dot"] > 0.9999,
			"Driver camera stays rigidly locked during acceleration",
			"max_pos_err=%.6fm, min_fwd_dot=%.6f" % [cam_accel["max_pos_err_m"], cam_accel["min_fwd_dot"]]
		)

		# 減速中
		vehicle.set_external_input(0.0, 1.0, 0.0, false)
		var cam_brake: Dictionary = await _monitor_driver_camera_drift(vehicle, camera, expected_driver_local, 60)
		_assert(
			cam_brake["max_pos_err_m"] < 0.001 and cam_brake["min_fwd_dot"] > 0.9999,
			"Driver camera stays rigidly locked during braking",
			"max_pos_err=%.6fm, min_fwd_dot=%.6f" % [cam_brake["max_pos_err_m"], cam_brake["min_fwd_dot"]]
		)

		# 急旋回中
		await _accelerate_to_speed(vehicle, 45.0, 180)
		vehicle.set_external_input(0.6, 0.0, 1.0, false)
		var cam_turn: Dictionary = await _monitor_driver_camera_drift(vehicle, camera, expected_driver_local, 60)
		_assert(
			cam_turn["max_pos_err_m"] < 0.001 and cam_turn["min_fwd_dot"] > 0.9999,
			"Driver camera stays rigidly locked during sharp turn",
			"max_pos_err=%.6fm, min_fwd_dot=%.6f" % [cam_turn["max_pos_err_m"], cam_turn["min_fwd_dot"]]
		)

		# 坂道走行中
		await _place_vehicle(world, vehicle, Vector3(-68.0, 0.25, -34.0), 0.0)
		vehicle.set_external_input(0.85, 0.0, 0.0, false)
		var cam_slope: Dictionary = await _monitor_driver_camera_drift(vehicle, camera, expected_driver_local, 120)
		_assert(
			cam_slope["max_pos_err_m"] < 0.001 and cam_slope["min_fwd_dot"] > 0.9999,
			"Driver camera stays rigidly locked during slope driving",
			"max_pos_err=%.6fm, min_fwd_dot=%.6f" % [cam_slope["max_pos_err_m"], cam_slope["min_fwd_dot"]]
		)

		# 視点切り替え直後の不自然な移動がないこと
		camera.toggle_mode() # -> Chase
		await _step_physics_frames(2)
		var chase_ok: bool = (camera.get_mode_name() == "Chase" and camera.current and not vehicle.get_driver_camera().current)
		camera.toggle_mode() # -> Driver
		var immediate_err: float = vehicle.to_local(camera.get_active_camera().global_position).distance_to(expected_driver_local)
		var driver_ok: bool = (camera.get_mode_name() == "Driver" and vehicle.get_driver_camera().current and not camera.current and immediate_err < 0.001)
		camera.toggle_mode() # -> Chase へ戻す
		_assert(
			chase_ok and driver_ok,
			"Camera mode switch transitions cleanly without drift",
			"chase_ok=%s, driver_ok=%s, immediate_err=%.6fm" % [str(chase_ok), str(driver_ok), immediate_err]
		)

	# 22. ステアリングホイールとダッシュボードの非貫通幾何検証
	if visuals != null:
		var clearance: Dictionary = visuals.get_interior_clearance_info()
		_assert(
			clearance["z_clearance_m"] > 0.05 and clearance["wheel_top_y"] < expected_driver_local.y,
			"Steering wheel clears dashboard without clipping and stays below eye level",
			"z_clearance=%.3fm, wheel_y=[%.3f..%.3f], eye_y=%.3f" % [
				clearance["z_clearance_m"], clearance["wheel_bottom_y"], clearance["wheel_top_y"], expected_driver_local.y
			]
		)

	vehicle.clear_external_input()
	_finish()


func _finish() -> void:
	print("=== Headless Regression & v0.0.3 Verification Finished (passed=%d, failures=%d) ===" % [_pass_count, _failures.size()])
	if _failures.is_empty():
		quit(0)
	else:
		quit(1)
