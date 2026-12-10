extends SceneTree
## Phase 9-B 徒歩プレイヤー・カメラ・入力モード自動検証スイート（60 Hz 固定ティック）

const WALK_WORLD := preload("res://scenes/world/player_walk_test_world.tscn")

var passed: int = 0
var failed: int = 0


func _init() -> void:
	run.call_deferred()


func check(ok: bool, label: String, detail: String = "") -> void:
	if ok:
		passed += 1
		print("[PASS] %s%s" % [label, (" (%s)" % detail) if detail != "" else ""])
	else:
		failed += 1
		printerr("[FAIL] %s%s" % [label, (" (%s)" % detail) if detail != "" else ""])


func frames(count: int) -> void:
	for _i in range(count):
		await physics_frame


func run() -> void:
	print("=== Phase 9-B Player & Camera Verification ===")
	check(Engine.physics_ticks_per_second == 60, "Physics tick rate remains 60 Hz", "hz=%d" % Engine.physics_ticks_per_second)

	# 1. InputMap 存在確認（新規徒歩アクション＋既存運転アクション非破壊）
	for act in [
		"walk_forward", "walk_back", "walk_left", "walk_right", "walk_sprint", "walk_jump",
		"drive_throttle", "drive_brake", "drive_handbrake", "refuel_menu", "camera_toggle", "game_pause"
	]:
		check(InputMap.has_action(act), "InputMap preserves/defines action '%s'" % act)

	# 2. PlayerWalkTestWorld 起動・PlayerSpecs・Visuals 検証
	var world := WALK_WORLD.instantiate() as PlayerWalkTestWorld
	root.add_child(world)
	await frames(10)

	var player: PlayerController = world.player
	var mode_mgr: InputModeManager = world.input_mode_manager
	check(player != null and is_instance_valid(player), "PlayerWalkTestWorld spawns PlayerController")
	if player == null:
		quit(1)
		return

	var specs: PlayerSpecs = player.specs
	check(specs != null, "PlayerSpecs resource is bound")
	check(
		is_equal_approx(specs.height_m, 1.70)
		and is_equal_approx(specs.reference_mass_kg, 65.0)
		and is_equal_approx(specs.walk_speed_mps, 1.25)
		and is_equal_approx(specs.run_speed_mps, 3.333)
		and is_equal_approx(specs.jump_height_m, 0.40)
		and specs.max_hp == 100,
		"PlayerSpecs default baseline parameters match spec"
	)

	var visuals: PlayerVisuals = player.get_visuals()
	check(visuals != null and visuals.get_part_names().size() >= 7, "PlayerVisuals builds humanoid parts (head/torso/arms/legs)")
	check(player.is_grounded(), "Player starts grounded on flat asphalt")

	# 3. 平地歩行速度 (4.5 km/h = 1.25 m/s ±5%)
	player.global_position = Vector3(-12.0, 0.05, 0.0)
	player.velocity = Vector3.ZERO
	player.set_look_angles(0.0, 0.0)
	player.set_external_input(Vector2(0.0, -1.0), false, false)
	await frames(45)
	var walk_speed: float = player.get_horizontal_speed_mps()
	check(
		walk_speed >= 1.25 * 0.95 and walk_speed <= 1.25 * 1.05,
		"Flat walk steady speed within 1.25 m/s ±5%",
		"measured=%.4f m/s, state=%s" % [walk_speed, player.get_locomotion_state_name()]
	)
	check(player.get_locomotion_state_name() == "WALK", "Locomotion state reports WALK")

	# 4. 平地走行速度 (12.0 km/h = 3.333 m/s ±5%)
	player.set_external_input(Vector2(0.0, -1.0), true, false)
	await frames(45)
	var run_speed: float = player.get_horizontal_speed_mps()
	check(
		run_speed >= 3.333 * 0.95 and run_speed <= 3.333 * 1.05,
		"Flat run steady speed within 3.333 m/s ±5%",
		"measured=%.4f m/s, state=%s" % [run_speed, player.get_locomotion_state_name()]
	)
	check(player.get_locomotion_state_name() == "RUN", "Locomotion state reports RUN")

	# 5. 斜め移動で速度上限を超えないこと
	player.set_external_input(Vector2(1.0, -1.0), false, false)
	await frames(45)
	var diag_walk: float = player.get_horizontal_speed_mps()
	check(diag_walk <= 1.25 * 1.05 and diag_walk >= 1.25 * 0.95, "Diagonal walk normalized to <= 1.25 m/s ±5%", "measured=%.4f m/s" % diag_walk)
	player.set_external_input(Vector2(1.0, -1.0), true, false)
	await frames(45)
	var diag_run: float = player.get_horizontal_speed_mps()
	check(diag_run <= 3.333 * 1.05 and diag_run >= 3.333 * 0.95, "Diagonal run normalized to <= 3.333 m/s ±5%", "measured=%.4f m/s" % diag_run)

	# 6. 停止時滑り防止
	player.set_external_input(Vector2.ZERO, false, false)
	await frames(25)
	var stop_speed: float = player.get_horizontal_speed_mps()
	check(stop_speed < 0.01 and player.get_locomotion_state_name() == "IDLE", "Player stops cleanly without sliding", "speed=%.5f" % stop_speed)

	# 7. ジャンプ高さ (0.35..0.45m)・二段ジャンプ不可・長押し連続ジャンプ不可・着地速度記録
	var landing_events: Array[float] = []
	player.landed_with_impact.connect(func(vy: float) -> void: landing_events.append(vy))

	var base_y: float = player.global_position.y
	var max_jump_dy: float = 0.0
	var mid_air_checked: bool = false
	var double_jump_ok: bool = true
	player.set_external_input(Vector2.ZERO, false, true)
	for f in range(60):
		await physics_frame
		var dy: float = player.global_position.y - base_y
		max_jump_dy = maxf(max_jump_dy, dy)
		if f == 12 and not player.is_grounded():
			mid_air_checked = true
			var vy_air: float = player.velocity.y
			# 離して押し直しても空中で二段ジャンプしないこと
			player.set_external_input(Vector2.ZERO, false, false)
			await physics_frame
			player.set_external_input(Vector2.ZERO, false, true)
			await physics_frame
			if player.velocity.y > vy_air + 0.5:
				double_jump_ok = false
	check(max_jump_dy >= 0.35 and max_jump_dy <= 0.45, "Jump peak height in [0.35, 0.45] m", "peak=%.4f m" % max_jump_dy)
	check(mid_air_checked and double_jump_ok, "Mid-air double jump prevented")
	# 長押し着地後に連続ジャンプしないこと
	await frames(15)
	check(player.is_grounded() and absf(player.velocity.y) < 0.05, "Holding jump through landing does not auto-rejump", "y=%.4f vy=%.4f" % [player.global_position.y, player.velocity.y])
	check(landing_events.size() >= 1 and player.get_last_pre_landing_vertical_speed_mps() > 2.3, "Pre-landing vertical speed captured for Phase 9-E", "pre_vy=%.3f" % player.get_last_pre_landing_vertical_speed_mps())

	# 8. 天井衝突テスト
	var ceiling := StaticBody3D.new()
	ceiling.name = "TestLowCeiling"
	var ceil_col := CollisionShape3D.new()
	var ceil_box := BoxShape3D.new()
	ceil_box.size = Vector3(4.0, 0.4, 4.0)
	ceil_col.shape = ceil_box
	ceiling.add_child(ceil_col)
	ceiling.position = Vector3(player.global_position.x, base_y + 2.10, player.global_position.z) # 隙間 1.90m (> 1.70m, 余裕 0.20m)
	world.add_child(ceiling)
	player.set_external_input(Vector2.ZERO, false, false)
	await frames(3)
	player.set_external_input(Vector2.ZERO, false, true)
	var ceil_peak_dy: float = 0.0
	for _i in range(40):
		await physics_frame
		ceil_peak_dy = maxf(ceil_peak_dy, player.global_position.y - base_y)
	check(ceil_peak_dy < 0.30 and is_finite(player.global_position.y), "Ceiling blocks jump cleanly below 0.30m", "ceil_peak=%.4f m" % ceil_peak_dy)
	ceiling.queue_free()
	player.set_external_input(Vector2.ZERO, false, false)
	await frames(5)

	# 9. 坂道歩行テスト（GentleSlopeCourse: x=-68, z=-35 -> +10 で y=0 -> 4.5m）
	player.global_position = Vector3(-68.0, 0.05, -36.0)
	player.velocity = Vector3.ZERO
	player.set_look_angles(PI, 0.0) # +Z 方向（坂を上る向き）
	player.set_external_input(Vector2(0.0, -1.0), true, false)
	await frames(600) # 10s * 3.33 m/s = 33.3m -> z ≈ -2.7m (坂上り中)
	var slope_y: float = player.global_position.y
	check(slope_y > 2.0 and player.is_grounded(), "Player climbs test slope smoothly while grounded", "y=%.2f z=%.2f" % [slope_y, player.global_position.z])

	# 10. 小段差乗り越え vs 高い壁の遮断
	var low_step := StaticBody3D.new()
	var ls_col := CollisionShape3D.new()
	var ls_box := BoxShape3D.new()
	ls_box.size = Vector3(3.0, 0.16, 2.0)
	ls_col.shape = ls_box
	low_step.add_child(ls_col)
	low_step.position = Vector3(-20.0, 0.08, -20.0)
	world.add_child(low_step)

	var tall_wall := StaticBody3D.new()
	var tw_col := CollisionShape3D.new()
	var tw_box := BoxShape3D.new()
	tw_box.size = Vector3(3.0, 1.40, 1.0)
	tw_col.shape = tw_box
	tall_wall.add_child(tw_col)
	tall_wall.position = Vector3(-20.0, 0.70, -24.0)
	world.add_child(tall_wall)
	await frames(3)

	player.global_position = Vector3(-20.0, 0.02, -17.5)
	player.velocity = Vector3.ZERO
	player.set_look_angles(0.0, 0.0) # -Z 方向へ進む
	player.set_external_input(Vector2(0.0, -1.0), false, false)
	await frames(150) # 2.5s で段差 (y=0.16) に乗り上がり、壁 (z=-23.5) で止まるはず
	var step_and_wall_ok: bool = (player.global_position.z > -23.55) and (player.global_position.z < -20.5)
	check(step_and_wall_ok, "Player climbs 0.16m step and is blocked by 1.40m wall", "end_z=%.3f end_y=%.3f" % [player.global_position.z, player.global_position.y])
	low_step.queue_free()
	tall_wall.queue_free()
	player.set_external_input(Vector2.ZERO, false, false)
	await frames(5)

	# 11. カメラ切替・向き保持・位置保持・Layer 2 非表示・SpringArm 壁衝突対策
	player.global_position = Vector3(0.0, 0.05, 0.0)
	player.velocity = Vector3.ZERO
	player.set_look_angles(0.75, -0.20)
	var pos_before_cam: Vector3 = player.global_position
	var yaw_before_cam: float = player.get_look_yaw_rad()
	var pitch_before_cam: float = player.get_look_pitch_rad()
	player.toggle_camera_view_mode()
	var fp_cam: Camera3D = player.get_active_camera()
	check(
		player.get_camera_view_name() == "FirstPerson"
		and fp_cam != null and fp_cam.current
		and not fp_cam.get_cull_mask_value(RenderLayers.LAYER_NUM_OWN_HEAD_HIDDEN)
		and (player.get_visuals().get_head_layer_mask() & fp_cam.cull_mask) == 0
		and is_equal_approx(player.get_look_yaw_rad(), yaw_before_cam)
		and is_equal_approx(player.get_look_pitch_rad(), pitch_before_cam)
		and player.global_position.distance_to(pos_before_cam) < 0.001,
		"FirstPerson camera hides own head (Layer 3) and preserves look/position"
	)
	player.toggle_camera_view_mode()
	var tp_cam: Camera3D = player.get_active_camera()
	check(
		player.get_camera_view_name() == "ThirdPerson"
		and tp_cam != null and tp_cam.current
		and (player.get_visuals().get_head_layer_mask() & tp_cam.cull_mask) != 0,
		"ThirdPerson camera shows own head"
	)

	# マウス・右スティック視点と上下クランプ
	player.inject_mouse_look(Vector2(0.0, -5000.0))
	await frames(2)
	check(is_equal_approx(player.get_look_pitch_rad(), specs.get_pitch_max_rad()), "Mouse look clamps pitch at +80 deg")
	player.set_external_input(Vector2.ZERO, false, false, Vector2(1.0, 0.0))
	var yaw_start: float = player.get_look_yaw_rad()
	await frames(15)
	check(absf(angle_difference(yaw_start, player.get_look_yaw_rad())) > 0.2, "Gamepad right stick rotates camera yaw")
	player.clear_external_input()

	# SpringArm 壁衝突（プレイヤー背後に建物壁がある状態でカメラがめり込まないこと）
	player.global_position = Vector3(-36.2, 0.05, 6.0) # ConvenienceStore 東壁 x=-37.0 付近
	player.set_look_angles(-PI * 0.5, 0.0) # +X（東向き）→ 背後 -X 側すぐ 0.8m に建物壁
	await frames(5)
	var tp_dist_to_wall: float = tp_cam.global_position.x - (-37.0)
	check(tp_dist_to_wall >= -0.05 and tp_cam.global_position.distance_to(player.global_position + Vector3(0, 1.52, 0)) < 2.0, "SpringArm prevents 3rd-person camera penetration into building wall", "cam_x=%.3f" % tp_cam.global_position.x)

	# 12. InputModeManager モード分離・ポーズ遮断
	check(mode_mgr.get_mode() == InputModeManager.PlayMode.ON_FOOT and mode_mgr.should_capture_mouse(), "InputModeManager ON_FOOT captures mouse")
	mode_mgr.enter_modal_ui()
	check(not mode_mgr.is_foot_input_allowed() and not mode_mgr.is_driving_input_allowed() and not mode_mgr.should_capture_mouse(), "MODAL_UI blocks foot/driving input and releases mouse")
	mode_mgr.exit_modal_ui()
	check(mode_mgr.get_mode() == InputModeManager.PlayMode.ON_FOOT, "Exiting MODAL_UI restores ON_FOOT")

	world.toggle_pause()
	check(world.get_tree().paused and mode_mgr.get_mode() == InputModeManager.PlayMode.PAUSED and not mode_mgr.should_capture_mouse(), "Pause sets PAUSED mode and releases mouse")
	var pos_paused: Vector3 = player.global_position
	player.set_external_input(Vector2(0.0, -1.0), true, true)
	await frames(10)
	check(player.global_position.distance_to(pos_paused) < 0.001, "Player does not move while paused")
	player.clear_external_input()
	world.toggle_pause()

	# 13. 車両との接触（車両を押さない・接触観測・走行車両による押し出し）
	var car: PlayableVehicle = world.parked_vehicle
	check(car != null, "Walk test world provides parked RigidBody3D vehicle")
	if car != null:
		var car_pos_before: Vector3 = car.body.global_position
		player.global_position = car_pos_before + Vector3(-2.0, 0.02, 0.0)
		player.velocity = Vector3.ZERO
		player.set_look_angles(-PI * 0.5, 0.0) # +X（車体方向）へ歩く
		player.set_external_input(Vector2(0.0, -1.0), true, false)
		await frames(60)
		var car_shift: float = car.body.global_position.distance_to(car_pos_before)
		var contacts: Array[Dictionary] = player.get_last_slide_contacts()
		var hit_vehicle: bool = false
		for c in contacts:
			if bool(c.get("is_vehicle", false)):
				hit_vehicle = true
		check(car_shift < 0.005, "Running into 940kg vehicle does not unrealistically push vehicle", "car_shift=%.6f m" % car_shift)
		check(hit_vehicle, "PlayerController records vehicle contact for future Phase 9-E")
		player.clear_external_input()

	# 13b. 徒歩移動方向・カメラ基準・モデル向き総合検証 (0°, 90°, 180°, 270°, ピッチ, 1P/3P, 親回転)
	player.clear_external_input()
	player.global_position = Vector3(0.0, 0.05, 0.0)
	player.global_rotation = Vector3.ZERO
	player.velocity = Vector3.ZERO

	var hold_key := func(kc: Key, pressed: bool) -> void:
		var ev := InputEventKey.new()
		ev.physical_keycode = kc
		ev.keycode = kc
		ev.pressed = pressed
		Input.parse_input_event(ev)

	var dir_cases: Array[Dictionary] = [
		{"name": "W", "keys": [KEY_W], "stick": Vector2(0.0, -1.0), "coeff_f": 1.0, "coeff_r": 0.0},
		{"name": "S", "keys": [KEY_S], "stick": Vector2(0.0, 1.0), "coeff_f": -1.0, "coeff_r": 0.0},
		{"name": "A", "keys": [KEY_A], "stick": Vector2(-1.0, 0.0), "coeff_f": 0.0, "coeff_r": -1.0},
		{"name": "D", "keys": [KEY_D], "stick": Vector2(1.0, 0.0), "coeff_f": 0.0, "coeff_r": 1.0},
		{"name": "WD", "keys": [KEY_W, KEY_D], "stick": Vector2(0.7071, -0.7071), "coeff_f": 0.70710678, "coeff_r": 0.70710678},
	]

	for cam_mode in [PlayerController.CameraViewMode.THIRD_PERSON, PlayerController.CameraViewMode.FIRST_PERSON]:
		player.set_camera_view_mode(cam_mode)
		var view_label: String = "3P" if cam_mode == PlayerController.CameraViewMode.THIRD_PERSON else "1P"
		for yaw_deg in [0.0, 90.0, 180.0, 270.0]:
			var angle_all_ok: bool = true
			var detail_fail: String = ""
			for dc in dir_cases:
				player.global_position = Vector3(0.0, 0.05, 0.0)
				player.velocity = Vector3.ZERO
				player.clear_external_input()
				player.set_look_angles(deg_to_rad(yaw_deg), 0.0, true)
				await frames(2)

				# 実際の Camera3D ワールド前方/右方を取得
				var acam: Camera3D = player.get_active_camera()
				var raw_cf: Vector3 = -acam.global_transform.basis.z
				var acam_fwd := Vector3(raw_cf.x, 0.0, raw_cf.z).normalized()
				var acam_right := acam_fwd.cross(Vector3.UP).normalized()
				var expected_dir: Vector3 = (acam_fwd * float(dc["coeff_f"]) + acam_right * float(dc["coeff_r"])).normalized()

				# キーボード実入力 (Input.get_vector)
				for kc in dc["keys"]:
					hold_key.call(kc, true)
				await frames(30)
				var v_key := Vector3(player.velocity.x, 0.0, player.velocity.z)
				var spd_key: float = v_key.length()
				var dot_key: float = v_key.normalized().dot(expected_dir) if spd_key > 0.1 else -1.0
				var dot_vis: float = visuals.get_body_forward_world().dot(v_key.normalized()) if spd_key > 0.1 else -1.0
				for kc in dc["keys"]:
					hold_key.call(kc, false)
				await frames(8)

				# 左スティック等価入力
				player.global_position = Vector3(0.0, 0.05, 0.0)
				player.velocity = Vector3.ZERO
				player.set_external_input(dc["stick"], false, false)
				await frames(30)
				var v_stick := Vector3(player.velocity.x, 0.0, player.velocity.z)
				var dot_stick: float = v_stick.normalized().dot(expected_dir) if v_stick.length() > 0.1 else -1.0
				player.clear_external_input()
				await frames(4)

				var vis_ok: bool = true if cam_mode == PlayerController.CameraViewMode.FIRST_PERSON else (dot_vis > 0.92)
				if dot_key <= 0.98 or dot_stick <= 0.98 or spd_key < 1.25 * 0.92 or spd_key > 1.25 * 1.05 or not vis_ok:
					angle_all_ok = false
					detail_fail = "%s: dotK=%.3f dotS=%.3f spd=%.3f visDot=%.3f" % [dc["name"], dot_key, dot_stick, spd_key, dot_vis]
					break
			check(angle_all_ok, "Walk direction W/S/A/D/Diag & stick & visual match camera at %s yaw=%.0f deg" % [view_label, yaw_deg], detail_fail)

	# カメラ上下角度（-65°/+65°）で地上速度・方向が変わらないこと、および PlayerController ルート回転耐性
	player.set_camera_view_mode(PlayerController.CameraViewMode.THIRD_PERSON)
	for pitch_deg in [-65.0, 65.0]:
		player.global_position = Vector3(0.0, 0.05, 0.0)
		player.global_rotation = Vector3(0.0, PI, 0.0) # 意図的に親ノードを180°回転した環境でも整合するか検証
		player.velocity = Vector3.ZERO
		player.set_look_angles(deg_to_rad(90.0), deg_to_rad(pitch_deg), true)
		await frames(2)
		var acam_p: Camera3D = player.get_active_camera()
		var p_fwd := Vector3(-acam_p.global_transform.basis.z.x, 0.0, -acam_p.global_transform.basis.z.z).normalized()
		hold_key.call(KEY_W, true)
		await frames(35)
		var vp := Vector3(player.velocity.x, 0.0, player.velocity.z)
		var spdp: float = vp.length()
		var dotp: float = vp.normalized().dot(p_fwd) if spdp > 0.1 else -1.0
		var vis_dotp: float = visuals.get_body_forward_world().dot(vp.normalized()) if spdp > 0.1 else -1.0
		hold_key.call(KEY_W, false)
		await frames(6)
		check(dotp > 0.98 and vis_dotp > 0.92 and spdp >= 1.25 * 0.95 and spdp <= 1.25 * 1.05, "Pitch %.0f deg & rotated root preserve W screen-forward & speed" % pitch_deg, "dot=%.3f vis=%.3f spd=%.3f" % [dotp, vis_dotp, spdp])
	player.global_rotation = Vector3.ZERO
	player.clear_external_input()
	await frames(6)

	# 14. ワールド外落下復帰・長時間安定性（NaN/Inf なし）
	player.global_position = Vector3(0.0, -25.0, 0.0)
	await frames(3)
	check(player.global_position.y >= -1.0, "Out-of-bounds fall triggers safe test recovery", "recovered_y=%.3f" % player.global_position.y)

	player.global_position = Vector3(0.0, 0.05, 0.0)
	player.set_external_input(Vector2(0.6, -0.8), true, false, Vector2(0.4, 0.0))
	var all_finite: bool = true
	for _i in range(300):
		await physics_frame
		if not player.global_position.is_finite() or not player.velocity.is_finite():
			all_finite = false
			break
	check(all_finite, "Long-duration locomotion stays free of NaN/Inf")

	world.queue_free()
	await process_frame
	print("Phase 9-B PASS=%d FAIL=%d" % [passed, failed])
	quit(1 if failed > 0 else 0)
