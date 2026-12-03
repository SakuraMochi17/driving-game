extends SceneTree
## Linux ヘッドレス環境向け 自動物理シミュレーション・スモークテスト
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


func _run_all_tests() -> void:
	print("=== Headless Smoke & Physics Test Start ===")

	# 1. メインシーンの読み込みと生成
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

	# 2. 車両初期位置と着地安定化（0.5秒 = 30フレーム）
	await _step_physics_frames(30)
	var initial_pos: Vector3 = vehicle.global_position
	var initial_forward: Vector3 = vehicle.get_forward_direction()
	_assert(
		initial_pos.y > -0.2 and initial_pos.y < 2.0 and initial_pos.distance_to(Vector3(0, 0.5, 0)) < 2.0,
		"Vehicle initial spawn & settle on ground",
		"pos=%s" % str(initial_pos)
	)
	_assert(vehicle.specs != null and vehicle.specs.mass_kg > 500.0, "VehicleSpecs resource applied", "mass=%.1fkg" % vehicle.mass)

	# 3. アクセル入力による前進テスト（2.0秒 = 120フレーム）
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(120)
	var after_accel_pos: Vector3 = vehicle.global_position
	var forward_travel_m: float = (after_accel_pos - initial_pos).dot(initial_forward)
	var speed_after_accel_kmh: float = vehicle.get_speed_kmh()
	var shift_after_accel: String = vehicle.get_shift_state()
	_assert(
		forward_travel_m > 5.0 and speed_after_accel_kmh > 15.0,
		"Throttle accelerates vehicle forward",
		"travel=%.2fm, speed=%.1fkm/h, shift=%s, trip=%.3fkm" % [forward_travel_m, speed_after_accel_kmh, shift_after_accel, vehicle.get_trip_km()]
	)

	# 4. ブレーキ入力による減速テスト（1.5秒 = 90フレーム）
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(90)
	var speed_after_brake_kmh: float = vehicle.get_speed_kmh()
	_assert(
		speed_after_brake_kmh < speed_after_accel_kmh * 0.5,
		"Brake decelerates vehicle",
		"before=%.1fkm/h -> after=%.1fkm/h" % [speed_after_accel_kmh, speed_after_brake_kmh]
	)

	# 5. 操舵入力による進行方向の変化テスト（左ステア + アクセル 1.5秒 = 90フレーム）
	var forward_before_steer: Vector3 = vehicle.get_forward_direction()
	vehicle.set_external_input(0.75, 0.0, 1.0, false)
	await _step_physics_frames(90)
	var forward_after_steer: Vector3 = vehicle.get_forward_direction()
	var heading_change_deg: float = rad_to_deg(forward_before_steer.angle_to(forward_after_steer))
	_assert(
		heading_change_deg > 10.0,
		"Steering changes vehicle heading",
		"heading_delta=%.1fdeg, pos=%s" % [heading_change_deg, str(vehicle.global_position)]
	)

	# 6. カメラ切り替えテスト
	if camera != null:
		var mode_before: String = camera.get_mode_name()
		camera.toggle_mode()
		var mode_after: String = camera.get_mode_name()
		camera.toggle_mode()
		_assert(
			mode_before != mode_after and camera.get_mode_name() == mode_before,
			"Camera mode toggles cleanly",
			"%s -> %s -> %s" % [mode_before, mode_after, camera.get_mode_name()]
		)

	# 7. 車両リセットテスト
	vehicle.clear_external_input()
	world.reset_player_vehicle()
	await _step_physics_frames(20)
	var reset_pos: Vector3 = vehicle.global_position
	var reset_speed_kmh: float = vehicle.get_speed_kmh()
	_assert(
		reset_pos.distance_to(Vector3(0.0, 0.15, 0.0)) < 1.0 and reset_speed_kmh < 1.0,
		"Vehicle reset restores spawn position & zero velocity",
		"pos=%s, speed=%.2fkm/h" % [str(reset_pos), reset_speed_kmh]
	)

	# 8. 後退テスト（停止状態から S 入力 1.5秒 = 90フレーム）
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

	# 9. パーキングブレーキテスト
	vehicle.set_external_input(0.0, 0.0, 0.0, true)
	await _step_physics_frames(60)
	_assert(
		vehicle.is_handbrake_active() and vehicle.get_speed_kmh() < 2.0,
		"Parking brake stops and holds vehicle",
		"speed=%.2fkm/h, shift=%s" % [vehicle.get_speed_kmh(), vehicle.get_shift_state()]
	)

	vehicle.clear_external_input()
	_finish()


func _finish() -> void:
	print("=== Headless Smoke & Physics Test Finished (failures=%d) ===" % _failures.size())
	if _failures.is_empty():
		quit(0)
	else:
		quit(1)
