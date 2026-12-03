extends SceneTree
## Linux ヘッドレス環境向け 自動物理シミュレーション・回帰＆安定性テスト（v0.0.2）
## 実行例:
##   $HOME/.local/opt/godot/godot --headless --path Game --script res://tests/headless_smoke_test.gd

var _failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run_all_tests")


func _assert(condition: bool, label: String, detail: String = "") -> void:
	if condition:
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
	print("=== Headless Regression & Stability Test Start (v0.0.2) ===")

	# -------------------------------------------------------------------------
	# Part A: 既存回帰テスト（v0.0.1 互換）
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

	# 2. アクセル入力による前進（2.0秒）— v0.0.1 の加速性能維持を確認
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
	# Part B: 新規テスト — 横転対策・走行安定性検証（低速/中速/高速/連続操舵/坂道/リセット）
	# -------------------------------------------------------------------------

	# 7. 低速での急旋回（約 22 km/h でフルステア 1.5秒）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -140.0), 0.0)
	var low_entry_kmh: float = await _accelerate_to_speed(vehicle, 22.0, 120)
	vehicle.set_external_input(0.5, 0.0, 1.0, false)
	var low_turn: Dictionary = await _monitor_physics_frames(vehicle, 90)
	_assert(
		not low_turn["rolled_over"] and low_turn["max_abs_roll_deg"] < 18.0 and low_turn["end_grounded_wheels"] >= 3,
		"Low-speed sharp turn stays stable (no rollover)",
		"entry=%.1fkm/h, end=%.1fkm/h, max_roll=%.1fdeg, min_grounded=%d, end_grounded=%d" % [
			low_entry_kmh, low_turn["end_speed_kmh"], low_turn["max_abs_roll_deg"], low_turn["min_grounded_wheels"], low_turn["end_grounded_wheels"]
		]
	)

	# 8. 中速での急旋回（約 50 km/h でフルステア 1.5秒）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -150.0), 0.0)
	var mid_entry_kmh: float = await _accelerate_to_speed(vehicle, 50.0, 240)
	vehicle.set_external_input(0.6, 0.0, 1.0, false)
	var mid_turn: Dictionary = await _monitor_physics_frames(vehicle, 90)
	_assert(
		not mid_turn["rolled_over"] and mid_turn["max_abs_roll_deg"] < 22.0 and mid_turn["end_grounded_wheels"] >= 3,
		"Mid-speed sharp turn stays stable (no rollover)",
		"entry=%.1fkm/h, end=%.1fkm/h, max_roll=%.1fdeg, min_grounded=%d, end_grounded=%d" % [
			mid_entry_kmh, mid_turn["end_speed_kmh"], mid_turn["max_abs_roll_deg"], mid_turn["min_grounded_wheels"], mid_turn["end_grounded_wheels"]
		]
	)

	# 9. 高速での急旋回（約 80 km/h でフルステア 1.5秒）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -170.0), 0.0)
	var high_entry_kmh: float = await _accelerate_to_speed(vehicle, 80.0, 420)
	vehicle.set_external_input(0.7, 0.0, -1.0, false)
	var high_turn: Dictionary = await _monitor_physics_frames(vehicle, 90)
	_assert(
		not high_turn["rolled_over"] and high_turn["max_abs_roll_deg"] < 25.0 and high_turn["end_grounded_wheels"] >= 3,
		"High-speed sharp turn stays stable (no rollover)",
		"entry=%.1fkm/h, end=%.1fkm/h, max_roll=%.1fdeg, min_grounded=%d, end_grounded=%d" % [
			high_entry_kmh, high_turn["end_speed_kmh"], high_turn["max_abs_roll_deg"], high_turn["min_grounded_wheels"], high_turn["end_grounded_wheels"]
		]
	)

	# 10. 左右の連続操舵（スラローム: 約 50 km/h で L -> R -> L -> R）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -160.0), 0.0)
	var slalom_entry_kmh: float = await _accelerate_to_speed(vehicle, 50.0, 240)
	var slalom_max_roll: float = 0.0
	var slalom_min_grounded: int = 4
	var slalom_rolled: bool = false
	for steer_dir in [1.0, -1.0, 1.0, -1.0]:
		vehicle.set_external_input(0.55, 0.0, steer_dir, false)
		var seg: Dictionary = await _monitor_physics_frames(vehicle, 36)
		slalom_max_roll = maxf(slalom_max_roll, seg["max_abs_roll_deg"])
		slalom_min_grounded = mini(slalom_min_grounded, seg["min_grounded_wheels"])
		if seg["rolled_over"]:
			slalom_rolled = true
	_assert(
		not slalom_rolled and slalom_max_roll < 24.0 and vehicle.get_grounded_wheel_count() >= 3,
		"Alternating left-right steering (slalom) stays stable",
		"entry=%.1fkm/h, end=%.1fkm/h, max_roll=%.1fdeg, min_grounded=%d, end_grounded=%d" % [
			slalom_entry_kmh, vehicle.get_speed_kmh(), slalom_max_roll, slalom_min_grounded, vehicle.get_grounded_wheel_count()
		]
	)

	# 11. 坂道での走行安定性（西側スロープ x = -68, z = -34 から +Z 方向へ登坂）
	await _place_vehicle(world, vehicle, Vector3(-68.0, 0.25, -34.0), 0.0)
	vehicle.set_external_input(0.85, 0.0, 0.0, false)
	var slope_res: Dictionary = await _monitor_physics_frames(vehicle, 330)
	_assert(
		not slope_res["rolled_over"] and slope_res["max_y"] > 3.0 and slope_res["max_abs_roll_deg"] < 15.0 and slope_res["end_grounded_wheels"] >= 3,
		"Gentle slope climb stability",
		"max_y=%.2fm, end_y=%.2fm, peak=%.1fkm/h, max_roll=%.1fdeg, end_grounded=%d" % [
			slope_res["max_y"], slope_res["end_y"], slope_res["peak_speed_kmh"], slope_res["max_abs_roll_deg"], slope_res["end_grounded_wheels"]
		]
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
		"pos=%s, speed=%.2fkm/h, max_roll=%.1fdeg, grounded=%d" % [
			str(reset_pos), reset_res["end_speed_kmh"], reset_res["max_abs_roll_deg"], reset_res["end_grounded_wheels"]
		]
	)

	# -------------------------------------------------------------------------
	# Part C: 運転席カメラ切り替え・位置・向き・視界レイヤー検証
	# -------------------------------------------------------------------------
	if camera != null:
		var mode_initial: String = camera.get_mode_name()
		var chase_layer2_enabled: bool = camera.get_cull_mask_value(2)
		camera.toggle_mode()
		await _step_physics_frames(5)

		var mode_driver: String = camera.get_mode_name()
		var driver_layer2_disabled: bool = not camera.get_cull_mask_value(2)
		var driver_local_pos: Vector3 = vehicle.to_local(camera.global_position)
		var cam_forward: Vector3 = (-camera.global_transform.basis.z).normalized()
		var veh_forward: Vector3 = vehicle.get_forward_direction()
		var forward_dot: float = cam_forward.dot(veh_forward)

		# 右ハンドル位置(x < -0.2)、屋根(1.46)より下・ダッシュボード(1.01)より上、前方(+Z)向きを確認
		_assert(
			mode_initial == "Chase" and mode_driver == "Driver",
			"Driver camera mode toggles cleanly",
			"%s -> %s" % [mode_initial, mode_driver]
		)
		_assert(
			chase_layer2_enabled and driver_layer2_disabled and camera.near <= 0.08,
			"Driver camera hides exterior-only layer 2 and uses tight near clip",
			"chase_L2=%s, driver_L2=%s, near=%.2f" % [str(chase_layer2_enabled), str(not driver_layer2_disabled), camera.near]
		)
		_assert(
			driver_local_pos.x < -0.20 and driver_local_pos.y > 1.10 and driver_local_pos.y < 1.40 and forward_dot > 0.99,
			"Driver camera position (RHD) and forward orientation are valid",
			"local_pos=%s, forward_dot=%.4f" % [str(driver_local_pos), forward_dot]
		)

		# 後方追従カメラへ復帰確認
		camera.toggle_mode()
		await _step_physics_frames(3)
		_assert(
			camera.get_mode_name() == "Chase" and camera.get_cull_mask_value(2),
			"Chase camera restores full vehicle visibility",
			"mode=%s, layer2=%s" % [camera.get_mode_name(), str(camera.get_cull_mask_value(2))]
		)

	vehicle.clear_external_input()
	_finish()


func _finish() -> void:
	print("=== Headless Regression & Stability Test Finished (failures=%d) ===" % _failures.size())
	if _failures.is_empty():
		quit(0)
	else:
		quit(1)
