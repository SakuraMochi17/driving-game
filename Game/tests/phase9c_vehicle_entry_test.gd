extends SceneTree
## Phase 9-C 乗降システム・自動PB・入力切替・乗車中自由見回し 自動検証スイート
## 統合車両物理 (デフォルト) および --legacy-physics 両方式で実行可能

const WORLD_SCENE := preload("res://scenes/world/main_test_world.tscn")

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


func press_action_pulse(action: StringName) -> void:
	var ev := InputEventAction.new()
	ev.action = action
	ev.pressed = true
	root.push_input(ev)
	ev.pressed = false
	root.push_input(ev)


func shift_to_target(vehicle: PlayableVehicle, target_pos: String) -> void:
	var order := ["P", "R", "N", "D"]
	var target_idx: int = order.find(target_pos)
	if target_idx < 0:
		return
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(4)
	for _step in range(5):
		var cur_idx: int = order.find(vehicle.get_shift_position_name())
		if cur_idx == target_idx or cur_idx < 0:
			break
		if cur_idx < target_idx:
			press_action_pulse("shift_towards_d")
		else:
			press_action_pulse("shift_towards_p")
		await frames(4)


func stabilize_car_on_road(vehicle: PlayableVehicle, set_park: bool, set_pb: bool, engine_on: bool = true) -> void:
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(35)
	if engine_on and not vehicle.is_engine_running():
		if vehicle.get_shift_position_name() != "P":
			await shift_to_target(vehicle, "P")
		vehicle.set_external_input(0.0, 1.0, 0.0)
		await frames(3)
		press_action_pulse("engine_toggle")
		await frames(60)
	elif not engine_on and vehicle.is_engine_running():
		if vehicle.get_shift_position_name() != "P":
			await shift_to_target(vehicle, "P")
		vehicle.set_external_input(0.0, 1.0, 0.0)
		await frames(3)
		press_action_pulse("engine_toggle")
		await frames(15)

	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(20)
	if set_park and vehicle.get_shift_position_name() != "P":
		await shift_to_target(vehicle, "P")
	vehicle.set_parking_brake_engaged(set_pb)
	vehicle.set_external_input(0.0, 0.0, 0.0)
	await frames(25)


func hold_action(action: StringName, pressed: bool) -> void:
	var ev := InputEventAction.new()
	ev.action = action
	ev.pressed = pressed
	root.push_input(ev)


func make_box_obstacle(parent: Node, world_pos: Vector3, half_extents: Vector3, layer: int = 1) -> StaticBody3D:
	var sb := StaticBody3D.new()
	sb.collision_layer = layer
	sb.collision_mask = 0
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = half_extents * 2.0
	cs.shape = box
	sb.add_child(cs)
	parent.add_child(sb)
	sb.global_position = world_pos
	return sb


func cleanup_temp_saves(save_dir: String) -> void:
	var dir := DirAccess.open(save_dir)
	if dir != null:
		dir.list_dir_begin()
		var fname := dir.get_next()
		while fname != "":
			if not dir.current_is_dir():
				dir.remove(fname)
			fname = dir.get_next()
		dir.list_dir_end()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(save_dir))


func run() -> void:
	var legacy: bool = "--legacy-physics" in OS.get_cmdline_user_args()
	var mode_tag: String = "Legacy" if legacy else "Integrated"
	print("=== Phase 9-C Vehicle Entry/Exit Verification (%s) ===" % mode_tag)

	# 1. InputMap 確認
	check(InputMap.has_action("vehicle_enter_exit"), "InputMap defines 'vehicle_enter_exit' (G / Pad B)")
	check(InputMap.has_action("camera_recenter"), "InputMap defines 'camera_recenter' (V / Middle Mouse)")

	# 2. ワールド起動と初期状態（通常運転・乗車開始）
	var world := WORLD_SCENE.instantiate() as WorldManager
	root.add_child(world)
	var save_dir: String = "user://phase9c_test_%d" % OS.get_process_id()
	world.get_save_manager().set_save_dir_override(save_dir)
	await frames(90)

	var vehicle: PlayableVehicle = world.vehicle
	var player: PlayerController = world.get_player()
	var cam: FollowCamera = world.follow_camera
	var hud: DrivingHud = world.hud
	var mode_mgr: InputModeManager = world.get_input_mode_manager()
	var boarding: BoardingService = world.get_boarding_service()

	check(vehicle != null and player != null and cam != null and hud != null and mode_mgr != null and boarding != null, "WorldManager binds vehicle, player, FollowCamera, HUD, InputModeManager, BoardingService")
	if vehicle == null or player == null:
		quit(1)
		return

	check(not world.is_on_foot() and mode_mgr.get_mode() == InputModeManager.PlayMode.DRIVING, "Starts in DRIVING mode seated in vehicle")
	check(not player.visible and player.process_mode == Node.PROCESS_MODE_DISABLED and player.collision_layer == 0, "Player starts hidden, inactive, and non-colliding while seated")
	check(cam.is_camera_enabled() and root.get_viewport().get_camera_3d() == cam, "FollowCamera active at startup")
	check(not hud.is_on_foot_hud(), "HUD starts in Driving layout")

	# 3. 降車条件網羅テスト (停止 / P or PB / 給油 / ポーズ / モーダル / 姿勢 / 接地)
	await stabilize_car_on_road(vehicle, true, false, true)
	await shift_to_target(vehicle, "D")
	vehicle.set_parking_brake_engaged(false)
	vehicle.set_external_input(0.75, 0.0, 0.0)
	await frames(60)
	var spd_moving: float = vehicle.get_horizontal_speed_mps()
	check(spd_moving > 1.5, "Vehicle accelerates in D", "spd=%.2f m/s" % spd_moving)
	var exit_moving: Dictionary = world.try_exit_vehicle()
	check(not bool(exit_moving.get("ok", false)) and str(exit_moving.get("reason_key", "")) == "FEEDBACK_EXIT_NEED_STOP", "Rejects exit while moving in D", str(exit_moving.get("reason_key", "")))
	check(not world.is_on_foot(), "Remains DRIVING after moving-exit rejection")

	# 停止 & Dレンジ & PB=OFF (ATクリープ・ピッチ揺り返し収束までブレーキ保持) -> 拒否 (FEEDBACK_EXIT_NEED_PARK_OR_PB)
	vehicle.set_external_input(0.0, 1.0, 0.0)
	vehicle.set_parking_brake_engaged(false)
	for _w in range(180):
		await physics_frame
		if (
			vehicle.is_stationary()
			and vehicle.get_horizontal_speed_mps() <= 0.05
			and vehicle.get_angular_speed_rad_s() <= 0.15
		):
			break
	await frames(20)
	var cond_d_no_pb: Dictionary = boarding.check_exit_conditions(vehicle, world.get_fuel_station(), false, false)
	check(not bool(cond_d_no_pb.get("allowed", false)) and str(cond_d_no_pb.get("reason_key", "")) == "FEEDBACK_EXIT_NEED_PARK_OR_PB", "Rejects exit when stopped in D with PB OFF", str(cond_d_no_pb))

	# 9-E 実機フィードバック: 停車しただけでは降車の不足条件を出さない（降車操作をしたときだけ通知する）
	await frames(3)
	check(not hud.is_boarding_prompt_visible(), "HUD shows no exit-condition prompt just for stopping without P/PB", hud.get_boarding_prompt_text())

	# 停止 & Dレンジ & PB=ON -> 降車許可・D+PB維持
	vehicle.set_parking_brake_engaged(true)
	vehicle.set_external_input(0.0, 0.0, 0.0)
	await frames(15)
	var exit_d_pb: Dictionary = world.try_exit_vehicle()
	check(bool(exit_d_pb.get("ok", false)) and world.is_on_foot(), "Allows exit when stopped in D with PB ON")
	check(vehicle.get_shift_position_name() == "D" and vehicle.is_parking_brake_engaged(), "Keeps D shift and PB ON while exited")
	var pos_car_d: Vector3 = vehicle.body.global_position
	await frames(30)
	check(vehicle.body.global_position.distance_to(pos_car_d) < 0.05, "Car in D stays stationary with PB ON while player on foot")
	var board_back_1: Dictionary = world.try_board_vehicle()
	check(bool(board_back_1.get("ok", false)) and not world.is_on_foot(), "Boards back from D+PB exit")
	check(vehicle.is_parking_brake_engaged(), "PB remains ON immediately after boarding")

	# 停止 & Pレンジ & PB=OFF -> 降車許可 & PB自動ON & 右ハンドル側 (-X) 優先
	await stabilize_car_on_road(vehicle, true, false, true)
	if not vehicle.is_headlights_on():
		press_action_pulse("headlight_toggle")
	if not bool(vehicle.get_light_state().get("left_blinker_active", false)):
		press_action_pulse("blinker_left")
	await frames(5)
	check(hud.is_boarding_prompt_visible() and hud.get_boarding_prompt_text() == tr("HUD_PROMPT_EXIT_READY"), "HUD shows Exit Ready prompt when stopped in P")

	var exit_p_ok: Dictionary = world.try_exit_vehicle()
	check(bool(exit_p_ok.get("ok", false)) and str(exit_p_ok.get("anchor_id", "")) == "driver_side", "Normal flat exit selects driver_side (-X RHD)", str(exit_p_ok))
	check(vehicle.is_parking_brake_engaged(), "Auto-engages PB when exiting in P with PB OFF")
	check(vehicle.is_engine_running() and vehicle.get_shift_position_name() == "P" and vehicle.is_headlights_on(), "Preserves engine ON, P shift, and headlights while exited")
	check(bool(vehicle.get_light_state().get("left_blinker_active", false)), "Preserves blinker state while exited")
	check(player.visible and player.is_grounded() and hud.is_on_foot_hud(), "Player visible, grounded, and HUD switches to On-Foot mode")
	check(root.get_viewport().get_camera_3d() == player.get_active_camera(), "Camera switches to player's active camera")

	# 降車直後の実 W/S/A/D 入力が画面奥基準と一致することを確認（Windows報告: Wで手前に歩く不具合の回帰防止）
	var hold_walk_key := func(kc: Key, pressed: bool) -> void:
		var ev := InputEventKey.new()
		ev.physical_keycode = kc
		ev.keycode = kc
		ev.pressed = pressed
		Input.parse_input_event(ev)

	await frames(2)
	var exit_cam: Camera3D = player.get_active_camera()
	var exit_cam_fwd := Vector3(-exit_cam.global_transform.basis.z.x, 0.0, -exit_cam.global_transform.basis.z.z).normalized()
	var exit_cam_right := exit_cam_fwd.cross(Vector3.UP).normalized()
	hold_walk_key.call(KEY_W, true)
	await frames(25)
	var v_exit_w := Vector3(player.velocity.x, 0.0, player.velocity.z)
	var dot_exit_w: float = v_exit_w.normalized().dot(exit_cam_fwd) if v_exit_w.length() > 0.1 else -1.0
	var vis_exit_dot: float = player.get_visuals().get_body_forward_world().dot(v_exit_w.normalized()) if v_exit_w.length() > 0.1 else -1.0
	hold_walk_key.call(KEY_W, false)
	await frames(10)
	check(dot_exit_w > 0.98 and vis_exit_dot > 0.92, "After exiting car, pressing W walks forward away from camera (not toward camera)", "dot=%.3f vis=%.3f" % [dot_exit_w, vis_exit_dot])

	hold_walk_key.call(KEY_S, true)
	await frames(25)
	var v_exit_s := Vector3(player.velocity.x, 0.0, player.velocity.z)
	var dot_exit_s: float = v_exit_s.normalized().dot(-exit_cam_fwd) if v_exit_s.length() > 0.1 else -1.0
	hold_walk_key.call(KEY_S, false)
	await frames(10)
	check(dot_exit_s > 0.98, "After exiting car, pressing S walks toward camera", "dot=%.3f" % dot_exit_s)

	hold_walk_key.call(KEY_D, true)
	await frames(20)
	var v_exit_d := Vector3(player.velocity.x, 0.0, player.velocity.z)
	var dot_exit_d: float = v_exit_d.normalized().dot(exit_cam_right) if v_exit_d.length() > 0.1 else -1.0
	hold_walk_key.call(KEY_D, false)
	await frames(10)
	check(dot_exit_d > 0.98, "After exiting car, pressing D strafes right relative to camera", "dot=%.3f" % dot_exit_d)

	# 降車中にエンジン稼働アイドリング燃料消費を実測
	var fuel_sys: FuelSystem = vehicle.get_fuel_system()
	var fuel_before_idle: float = fuel_sys.get_fuel_l()
	var idle_rate_reported: float = fuel_sys.get_idle_consumption_l_per_h()
	await frames(120) # 2.0 sec real time
	var fuel_after_idle: float = fuel_sys.get_fuel_l()
	var idle_consumed_l: float = fuel_before_idle - fuel_after_idle
	print("[INFO] On-foot idling fuel test (%s): rate=%.3f L/h, consumed_2s=%.6f L" % [mode_tag, idle_rate_reported, idle_consumed_l])
	check(idle_consumed_l > 0.0001, "Engine running on foot continues idling fuel consumption", "%.6f L in 2s" % idle_consumed_l)

	# エンジン停止後・再降車で燃料消費 0
	var board_back_2: Dictionary = world.try_board_vehicle()
	check(bool(board_back_2.get("ok", false)), "Boards back after idling measurement")
	await stabilize_car_on_road(vehicle, true, false, false)
	var exit_eng_off: Dictionary = world.try_exit_vehicle()
	check(bool(exit_eng_off.get("ok", false)), "Exits cleanly with engine OFF")
	var fuel_before_off: float = fuel_sys.get_fuel_l()
	await frames(90)
	check(is_equal_approx(fuel_sys.get_fuel_l(), fuel_before_off), "Engine OFF consumes zero fuel while on foot")

	# 4. 徒歩移動・乗車距離・遮蔽物・R無効・入力漏れなし検証
	var car_pos_parked: Vector3 = vehicle.body.global_position
	var steer_before_walk: float = float(vehicle.get_input_debug_state().get("steer", 0.0))
	player.set_external_input(Vector2(0.0, 1.0), true, true) # 車両から離れる方向へ走＋ジャンプ
	await frames(60)
	player.clear_external_input()
	await frames(15)
	check(vehicle.body.global_position.distance_to(car_pos_parked) < 0.05 and absf(float(vehicle.get_input_debug_state().get("steer", 0.0)) - steer_before_walk) < 0.01, "On-foot movement/jump does not steer or push parked car")

	# 徒歩中に vehicle_reset (R) が無効化される
	press_action_pulse("vehicle_reset")
	await frames(10)
	check(world.is_on_foot() and vehicle.body.global_position.distance_to(car_pos_parked) < 0.05, "R key (vehicle_reset) does nothing to car while ON_FOOT")

	# 2.0 m 以遠へ移動して乗車拒否
	player.global_position = vehicle.body.global_position + Vector3(0.0, 0.05, -6.5)
	player.velocity = Vector3.ZERO
	await frames(5)
	var board_far: Dictionary = world.try_board_vehicle()
	check(not bool(board_far.get("ok", false)) and str(board_far.get("reason_key", "")) == "FEEDBACK_BOARD_TOO_FAR", "Rejects boarding when too far (>2.0 m)")
	check(not hud.is_boarding_prompt_visible(), "Hides board prompt when too far")

	# 近接＋壁遮蔽物で乗車拒否
	player.global_position = vehicle.body.global_position + Vector3(-2.1, 0.05, 0.15)
	player.velocity = Vector3.ZERO
	var wall_board := make_box_obstacle(world, vehicle.body.global_position + Vector3(-1.45, 1.0, 0.15), Vector3(0.12, 1.5, 1.5), 1)
	await frames(5)
	var board_blocked: Dictionary = world.try_board_vehicle()
	check(not bool(board_blocked.get("ok", false)) and str(board_blocked.get("reason_key", "")) == "FEEDBACK_BOARD_OBSTRUCTED", "Rejects boarding through wall obstacle", str(board_blocked.get("reason_key", "")))
	wall_board.queue_free()
	await frames(4)

	# 遮蔽物除去・2.0 m 以内でプロンプト表示・乗車成功
	player.global_position = vehicle.body.global_position + Vector3(-1.55, 0.05, 0.15)
	await frames(5)
	check(hud.is_boarding_prompt_visible() and hud.get_boarding_prompt_text() == tr("HUD_PROMPT_BOARD"), "Shows board prompt when within 2.0 m unobstructed")
	var board_ok: Dictionary = world.try_board_vehicle()
	check(bool(board_ok.get("ok", false)) and not world.is_on_foot(), "Boards vehicle cleanly within 2.0 m")

	# 乗車直後アクセル持ち越しガード確認
	hold_action("drive_throttle", true)
	await frames(3)
	var throttle_during_guard: float = float(vehicle.get_input_debug_state().get("throttle", 0.0))
	check(throttle_during_guard <= 0.001, "Post-mount throttle guard blocks immediate carry-over throttle", "thr=%.3f" % throttle_during_guard)
	hold_action("drive_throttle", false)
	vehicle.clear_post_mount_input_guard()
	await frames(5)

	# 5. 右側障害物時の左側フォールバック・全周囲閉塞拒否・坂道降車
	await stabilize_car_on_road(vehicle, true, true, false)
	var right_blocker := make_box_obstacle(world, vehicle.body.to_global(Vector3(-1.35, 1.0, 0.15)), Vector3(0.35, 1.5, 1.6), 1)
	await frames(4)
	var exit_fallback: Dictionary = world.try_exit_vehicle()
	check(bool(exit_fallback.get("ok", false)) and str(exit_fallback.get("anchor_id", "")) == "passenger_side", "Falls back to passenger_side (+X) when right side blocked", str(exit_fallback))
	right_blocker.queue_free()
	await frames(4)
	world.try_board_vehicle()
	await frames(4)

	# 6候補すべて包囲 -> 降車拒否 & 状態無矛盾維持
	var cage_walls: Array[StaticBody3D] = []
	cage_walls.append(make_box_obstacle(world, vehicle.body.to_global(Vector3(-1.55, 1.0, 0.0)), Vector3(0.45, 1.5, 3.2), 1))
	cage_walls.append(make_box_obstacle(world, vehicle.body.to_global(Vector3(1.55, 1.0, 0.0)), Vector3(0.45, 1.5, 3.2), 1))
	cage_walls.append(make_box_obstacle(world, vehicle.body.to_global(Vector3(0.0, 1.0, 2.75)), Vector3(2.2, 1.5, 0.45), 1))
	cage_walls.append(make_box_obstacle(world, vehicle.body.to_global(Vector3(0.0, 1.0, -2.75)), Vector3(2.2, 1.5, 0.45), 1))
	await frames(4)
	var exit_caged: Dictionary = world.try_exit_vehicle()
	check(not bool(exit_caged.get("ok", false)) and str(exit_caged.get("reason_key", "")) == "FEEDBACK_EXIT_NO_SAFE_SPOT", "Rejects exit when all exit anchors blocked")
	check(not world.is_on_foot() and not player.visible and cam.is_camera_enabled(), "Preserves consistent DRIVING state after all-blocked exit rejection")
	for w in cage_walls:
		w.queue_free()
	await frames(4)

	# 給油ロック中・ポーズ中・モーダル中・横転・空中条件チェック
	vehicle.set_refueling_locked(true)
	check(str(boarding.check_exit_conditions(vehicle, world.get_fuel_station(), false, false).get("reason_key", "")) == "FEEDBACK_EXIT_REFUELING", "Rejects exit during refueling")
	vehicle.set_refueling_locked(false)
	check(str(boarding.check_exit_conditions(vehicle, null, true, false).get("reason_key", "")) == "FEEDBACK_EXIT_PAUSED", "Rejects exit while paused")
	check(str(boarding.check_exit_conditions(vehicle, null, false, true).get("reason_key", "")) == "FEEDBACK_EXIT_MODAL_OPEN", "Rejects exit while modal UI open")

	var prev_xform: Transform3D = vehicle.body.global_transform
	vehicle.body.global_position += Vector3(0.0, 2.5, 0.0)
	vehicle.body.linear_velocity = Vector3.ZERO
	await frames(4)
	var air_res: Dictionary = boarding.check_exit_conditions(vehicle, null, false, false)
	check(not bool(air_res.get("allowed", false)), "Rejects exit when vehicle airborne", str(air_res.get("reason_key", "")))
	vehicle.body.freeze = true
	vehicle.body.global_transform = prev_xform
	vehicle.body.rotate_object_local(Vector3.FORWARD, deg_to_rad(115.0))
	await frames(2)
	var flip_res: Dictionary = boarding.check_exit_conditions(vehicle, null, false, false)
	check(not bool(flip_res.get("allowed", false)) and str(flip_res.get("reason_key", "")) == "FEEDBACK_EXIT_UNSTABLE", "Rejects exit when vehicle rolled over", str(flip_res.get("reason_key", "")))
	vehicle.body.freeze = false
	world.reset_player_vehicle()
	await frames(45)

	# テスト坂道（RampUp: x=-68, y≈2.25, z=-12.5, 約5.7°上り勾配）上での降車確認
	var slope_angle: float = atan2(4.5, 45.0)
	var slope_basis := Basis(Vector3.RIGHT, -slope_angle)
	vehicle.body.global_transform = Transform3D(slope_basis, Vector3(-68.0, 2.45, -12.5))
	vehicle.body.linear_velocity = Vector3.ZERO
	vehicle.body.angular_velocity = Vector3.ZERO
	await stabilize_car_on_road(vehicle, true, true, false)
	var exit_slope: Dictionary = world.try_exit_vehicle()
	check(bool(exit_slope.get("ok", false)) and player.is_grounded(), "Safely exits onto slope surface (RampUp 5.7 deg) when stationary in P/PB", str(exit_slope))
	if bool(exit_slope.get("ok", false)):
		world.try_board_vehicle()
	world.reset_player_vehicle()
	await frames(45)

	# 6. 繰り返し乗降耐性 (5往復)
	var cycles_ok: bool = true
	for _c in range(5):
		await stabilize_car_on_road(vehicle, true, false, false)
		var er := world.try_exit_vehicle()
		await frames(5)
		var br := world.try_board_vehicle()
		await frames(5)
		if not bool(er.get("ok", false)) or not bool(br.get("ok", false)):
			cycles_ok = false
			break
	check(cycles_ok and not world.is_on_foot() and cam.is_camera_enabled(), "Survives 5 consecutive exit/board cycles cleanly")

	# 7. 乗車中自由見回し (CHASE + DRIVER) ・操舵非干渉・正面復帰・貫通防止・徒歩見回し
	cam.set_mode(FollowCamera.CameraMode.CHASE)
	cam.recenter_look()
	await frames(4)
	cam.inject_mouse_look(Vector2(240.0, -90.0))
	await frames(3)
	var chase_ang: Vector2 = cam.get_look_angles_deg()
	check(absf(chase_ang.x) > 15.0 and absf(chase_ang.y) > 5.0, "CHASE free look responds to mouse motion", "yaw=%.1f pitch=%.1f" % [chase_ang.x, chase_ang.y])
	check(absf(float(vehicle.get_input_debug_state().get("steer", 0.0))) < 0.001, "CHASE free look does not steer the vehicle")

	# CHASE 障害物貫通防止確認
	var cam_wall := make_box_obstacle(world, vehicle.body.to_global(Vector3(0.0, 1.5, -2.5)), Vector3(3.0, 2.0, 0.25), 1)
	cam.recenter_look()
	await frames(25)
	var cam_horiz_dist: float = Vector2(cam.global_position.x - vehicle.body.global_position.x, cam.global_position.z - vehicle.body.global_position.z).length()
	check(cam_horiz_dist < 2.6, "CHASE camera stops in front of obstacle behind vehicle", "horiz_dist=%.2f" % cam_horiz_dist)
	cam_wall.queue_free()
	await frames(4)

	# camera_recenter で正面へ復帰
	cam.inject_mouse_look(Vector2(300.0, 0.0))
	await frames(3)
	press_action_pulse("camera_recenter")
	await frames(35)
	var recentered: Vector2 = cam.get_look_angles_deg()
	check(absf(recentered.x) < 12.0 and absf(recentered.y) < 10.0, "camera_recenter (V) returns CHASE camera toward front", "yaw=%.1f" % recentered.x)

	# DRIVER 首振り見回し (yaw ±105° / pitch [-35°, +45°] / 自動復帰なし / 見回し中でも人型遮蔽なし)
	cam.set_mode(FollowCamera.CameraMode.DRIVER)
	cam.recenter_look()
	await frames(4)
	cam.set_external_look_stick(Vector2(1.0, -0.5))
	await frames(40)
	cam.clear_external_look_stick()
	var drv_ang: Vector2 = cam.get_look_angles_deg()
	check(absf(drv_ang.x) <= 105.5 and absf(drv_ang.x) > 30.0 and not player.visible, "DRIVER look rotates via right stick within yaw cap without player occlusion", "yaw=%.1f pitch=%.1f" % [drv_ang.x, drv_ang.y])
	var held_yaw: float = drv_ang.x
	await frames(30)
	check(absf(cam.get_look_angles_deg().x - held_yaw) < 1.0, "DRIVER look does not auto-center unexpectedly when stick released")
	cam.recenter_look()
	await frames(3)
	check(cam.get_look_angles_deg().length() < 0.5, "DRIVER look recenters cleanly")
	cam.set_mode(FollowCamera.CameraMode.CHASE)

	# 8. Pad B / ui_cancel vs vehicle_enter_exit 競合・長押しガード
	world.toggle_pause()
	await frames(2)
	check(paused and not world.is_on_foot(), "Pause enters PAUSED mode")
	press_action_pulse("ui_cancel_action")
	await frames(5)
	check(not paused and not world.is_on_foot(), "Pad B resumes pause WITHOUT triggering vehicle exit")

	hud.set_refuel_menu_visible(true)
	await frames(2)
	press_action_pulse("ui_cancel_action")
	await frames(5)
	check(not hud.is_refuel_menu_visible() and not world.is_on_foot(), "Pad B closes refuel menu WITHOUT triggering vehicle exit")

	# 長押し連続切替防止ガード
	await stabilize_car_on_road(vehicle, true, true, false)
	hold_action("vehicle_enter_exit", true)
	await frames(2)
	check(world.is_on_foot() and mode_mgr.is_boarding_guard_active(), "Holding G/Pad B engages boarding anti-repeat guard")
	hold_action("vehicle_enter_exit", false)
	await frames(15)
	check(not mode_mgr.is_boarding_guard_active(), "Releasing G/Pad B clears boarding guard")

	# 徒歩中の視点切替 (C) と見回しリセット (V)
	var mm := InputEventMouseMotion.new()
	mm.relative = Vector2(200.0, -80.0)
	root.push_input(mm)
	await frames(4)
	var p_yaw_before: float = player.get_look_yaw_rad()
	check(absf(p_yaw_before) > 0.1, "ON_FOOT mouse look rotates camera")
	press_action_pulse("camera_toggle")
	await frames(4)
	check(player.get_camera_view_name() == "FirstPerson", "C key toggles ON_FOOT 3P -> 1P")
	press_action_pulse("camera_recenter")
	await frames(4)
	check(absf(player.get_look_pitch_rad()) < 0.05, "V key resets ON_FOOT pitch")
	press_action_pulse("camera_toggle")
	await frames(2)

	# 9. 降車状態での一時セーブ・ロード検証 (実セーブ領域非接触)
	var save_res: Dictionary = world.perform_manual_save()
	check(bool(save_res.get("ok", false)), "Manual save succeeds while parked ON_FOOT (isolated temp dir)")
	world.try_board_vehicle()
	await frames(5)
	vehicle.body.global_position += Vector3(0.0, 0.0, 12.0)
	var load_res: Dictionary = world.perform_load_game()
	check(bool(load_res.get("ok", false)) and not world.is_on_foot() and not player.visible and cam.is_camera_enabled(), "Load restores vehicle and safely seats player in DRIVING mode")

	# 10. バージョン一元管理・UI 表示 ("v0.0.9-dev")・既存 user:// 保存先互換維持検証
	check(AppVersion.get_version() == "0.0.9-dev" and AppVersion.get_display_version() == "v0.0.9-dev", "AppVersion returns centralized v0.0.9-dev")
	check(str(ProjectSettings.get_setting("application/config/name")) == "driving-game (v0.0.7)" and OS.get_user_data_dir().ends_with("driving-game (v0.0.7)"), "user:// userdata path preserves v0.0.7/v0.0.8 compatibility directory", OS.get_user_data_dir())
	var pause_ver_lbl := hud.get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/PauseVersionLabel") as Label
	var status_ver_lbl := hud.get_node_or_null("RootControl/DebugPanel/VBox/StatusLabel") as Label
	await process_frame
	check(pause_ver_lbl != null and pause_ver_lbl.text.contains("v0.0.9-dev"), "Pause menu displays v0.0.9-dev", pause_ver_lbl.text if pause_ver_lbl != null else "null")
	check(status_ver_lbl != null and status_ver_lbl.text.contains("v0.0.9-dev"), "Debug HUD displays v0.0.9-dev", status_ver_lbl.text if status_ver_lbl != null else "null")

	var title_packed := load("res://scenes/ui/title_screen.tscn") as PackedScene
	var title_inst := title_packed.instantiate() as TitleScreen
	root.add_child(title_inst)
	await process_frame
	var title_sub_lbl := title_inst.get_node_or_null("CenterContainer/MainPanel/Margin/VBox/SubtitleLabel") as Label
	check(title_sub_lbl != null and title_sub_lbl.text.contains("v0.0.9-dev"), "TitleScreen subtitle displays v0.0.9-dev", title_sub_lbl.text if title_sub_lbl != null else "null")
	title_inst.queue_free()

	world.queue_free()
	await frames(4)
	cleanup_temp_saves(save_dir)

	print("Phase 9-C (%s) PASS=%d FAIL=%d" % [mode_tag, passed, failed])
	quit(0 if failed == 0 else 1)
