extends SceneTree
## Linux ヘッドレス環境向け 自動物理シミュレーション・全回帰＆v0.0.7統合検証テスト
## v0.0.1〜v0.0.6 の全回帰範囲を完全維持したうえで、v0.0.7 の以下を網羅検証する:
##   - パーキングブレーキトグル化（ON/OFF・echo防止・Pロック独立・エンジン停止保持・単独ブレーキ不点灯・HUD）
##   - エンジン始動/停止インターロック（P＋ブレーキ＋停止、D/R/N・ブレーキなし・走行中拒否、各翻訳キー）
##   - 道路復帰リセット（道路上安全地点記録・草地非記録・横転水平復帰・進行方向整合・P＋PB ON・埋没なし・再走行・初期スポーン代替・燃料/所持金非回復）
##   - 灯火類拡張 & VehicleLightProfile（テール・ブレーキ・ハイマウント有無・左右ウインカー・ハザード・バック・同時点灯4組合せ・Z/X/H＋D-Pad）
##   - キーボードアクセル改善（55〜70%帯・滑らかな立ち上がり/戻り・AT変速・ゲームパッド非上書き）& 25/50/75/100%＋キーボード比較計測
##   - 翻訳全キー欠落検査 0・v0.0.7 HUD・既存物理パラメータ非変更確認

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


func _monitor_physics_frames(vehicle: LegacyVehicleControllerV007, frame_count: int) -> Dictionary:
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


func _monitor_driver_camera_drift(vehicle: LegacyVehicleControllerV007, camera: FollowCamera, expected_local_pos: Vector3, frame_count: int) -> Dictionary:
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


func _place_vehicle(world: WorldManager, vehicle: LegacyVehicleControllerV007, pos: Vector3, yaw_deg: float = 0.0) -> void:
	vehicle.clear_external_input()
	vehicle.set_parking_brake_engaged(false)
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


func _shift_with_brake(vehicle: LegacyVehicleControllerV007, target_pos: TransmissionBase.ShiftPosition) -> bool:
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await _step_physics_frames(2)
	var ok: bool = vehicle.request_shift_position(target_pos)
	vehicle.set_external_input(0.0, 0.0, 0.0)
	await _step_physics_frames(2)
	return ok


func _start_engine_with_brake(vehicle: LegacyVehicleControllerV007) -> Dictionary:
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await _step_physics_frames(2)
	var res: Dictionary = vehicle.try_start_engine()
	vehicle.set_external_input(0.0, 0.0, 0.0)
	await _step_physics_frames(2)
	return res


func _send_joy_button(button_index: JoyButton) -> void:
	var ev_down := InputEventJoypadButton.new()
	ev_down.button_index = button_index
	ev_down.pressed = true
	Input.parse_input_event(ev_down)
	await process_frame
	var ev_up := InputEventJoypadButton.new()
	ev_up.button_index = button_index
	ev_up.pressed = false
	Input.parse_input_event(ev_up)
	await process_frame


func _send_key_press(keycode: Key) -> void:
	var ev_down := InputEventKey.new()
	ev_down.keycode = keycode
	ev_down.physical_keycode = keycode
	ev_down.pressed = true
	ev_down.echo = false
	Input.parse_input_event(ev_down)
	await process_frame
	var ev_up := InputEventKey.new()
	ev_up.keycode = keycode
	ev_up.physical_keycode = keycode
	ev_up.pressed = false
	ev_up.echo = false
	Input.parse_input_event(ev_up)
	await process_frame


func _measure_pb_hold(
	vehicle: LegacyVehicleControllerV007,
	label: String,
	pos: Vector3,
	pitch_rad: float,
	target_shift: TransmissionBase.ShiftPosition,
	engine_on: bool,
	frames: int
) -> Dictionary:
	vehicle.clear_external_input()
	vehicle.set_parking_brake_engaged(false)
	var xform := Transform3D(Basis.from_euler(Vector3(pitch_rad, 0.0, 0.0)), pos)
	vehicle.global_transform = xform
	vehicle.linear_velocity = Vector3.ZERO
	vehicle.angular_velocity = Vector3.ZERO
	if vehicle.is_inside_tree() and vehicle.get_rid().is_valid():
		PhysicsServer3D.body_set_state(vehicle.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xform)
		PhysicsServer3D.body_set_state(vehicle.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
		PhysicsServer3D.body_set_state(vehicle.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
		PhysicsServer3D.body_set_state(vehicle.get_rid(), PhysicsServer3D.BODY_STATE_SLEEPING, false)
	vehicle.sleeping = false
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await _step_physics_frames(2)
	vehicle.request_shift_position(TransmissionBase.ShiftPosition.P)
	await _step_physics_frames(2)
	if engine_on and not vehicle.is_engine_running():
		vehicle.try_start_engine()
		await _step_physics_frames(40)
	elif not engine_on and vehicle.is_engine_running():
		vehicle.try_stop_engine()
		await _step_physics_frames(40)

	vehicle.set_external_input(0.0, 1.0, 0.0)
	await _step_physics_frames(2)
	vehicle.request_shift_position(target_shift)
	vehicle.set_parking_brake_engaged(true)
	await _step_physics_frames(15)
	vehicle.set_external_input(0.0, 0.0, 0.0)
	await _step_physics_frames(15)

	var start_p: Vector3 = vehicle.global_position
	var max_hspd: float = 0.0
	var max_disp: float = 0.0
	for _i in range(frames):
		await physics_frame
		var hspd: float = vehicle.get_horizontal_speed_mps()
		var disp: float = Vector2(vehicle.global_position.x - start_p.x, vehicle.global_position.z - start_p.z).length()
		max_hspd = maxf(max_hspd, hspd)
		max_disp = maxf(max_disp, disp)

	var end_disp: float = Vector2(vehicle.global_position.x - start_p.x, vehicle.global_position.z - start_p.z).length()
	var hold_active: bool = vehicle.is_parking_brake_static_hold_active()
	var frozen: bool = vehicle.freeze
	print("[BENCH-PB] %-24s | end_disp=%.6fm | max_disp=%.6fm | max_hspd=%.5fm/s (%.4fkm/h) | hold=%s | freeze=%s | gnd=%d" % [
		label, end_disp, max_disp, max_hspd, max_hspd * 3.6, str(hold_active), str(frozen), vehicle.get_grounded_wheel_count()
	])
	return {
		"end_disp": end_disp,
		"max_disp": max_disp,
		"max_hspd": max_hspd,
		"hold_active": hold_active,
		"freeze": frozen,
		"grounded": vehicle.get_grounded_wheel_count(),
	}


func _accelerate_to_speed(vehicle: LegacyVehicleControllerV007, target_kmh: float, max_frames: int) -> float:
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	for _i in range(max_frames):
		await physics_frame
		if vehicle.get_speed_kmh() >= target_kmh:
			break
	return vehicle.get_speed_kmh()


func _measure_throttle_run(world: WorldManager, vehicle: LegacyVehicleControllerV007, fuel_sys: FuelSystem, throttle: float, total_frames: int) -> Dictionary:
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -210.0), 0.0)
	if vehicle.get_shift_position_name() != "D":
		await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	fuel_sys.set_consumption_multiplier(1.0)
	fuel_sys.set_fuel_l(fuel_sys.get_tank_capacity_l())
	var fuel_start: float = fuel_sys.get_fuel_l()

	var speed_2s: float = 0.0
	var speed_6s: float = 0.0
	var speed_8s: float = 0.0
	var speed_end: float = 0.0
	var peak_rpm: float = 0.0
	var end_rpm: float = 0.0
	var max_gear: int = 1
	var prev_gear: int = vehicle.get_current_gear()
	var prev_rpm: float = vehicle.get_engine_rpm()
	var prev_speed: float = vehicle.get_speed_kmh()
	var shift_12_speed: float = -1.0
	var shift_12_rpm: float = -1.0
	var shift_12_sec: float = -1.0
	var shift_23_speed: float = -1.0
	var shift_23_rpm: float = -1.0
	var shift_23_sec: float = -1.0
	var shift_34_speed: float = -1.0
	var shift_34_rpm: float = -1.0
	var shift_34_sec: float = -1.0
	var gear_at_70: int = 0
	var rpm_at_70: float = 0.0
	var downshift_count: int = 0

	vehicle.set_external_input(throttle, 0.0, 0.0, false)
	for f in range(1, total_frames + 1):
		await physics_frame
		var cur_gear: int = vehicle.get_current_gear()
		var cur_speed: float = vehicle.get_speed_kmh()
		var cur_rpm: float = vehicle.get_engine_rpm()

		if cur_rpm > peak_rpm:
			peak_rpm = cur_rpm
		if f == 120:
			speed_2s = cur_speed
		elif f == 360:
			speed_6s = cur_speed
		elif f == 480:
			speed_8s = cur_speed
		if cur_gear > max_gear:
			max_gear = cur_gear
		if cur_gear > prev_gear:
			if prev_gear == 1 and cur_gear == 2 and shift_12_speed < 0.0:
				shift_12_speed = prev_speed
				shift_12_rpm = prev_rpm
				shift_12_sec = float(f) / 60.0
			elif prev_gear == 2 and cur_gear == 3 and shift_23_speed < 0.0:
				shift_23_speed = prev_speed
				shift_23_rpm = prev_rpm
				shift_23_sec = float(f) / 60.0
			elif prev_gear == 3 and cur_gear == 4 and shift_34_speed < 0.0:
				shift_34_speed = prev_speed
				shift_34_rpm = prev_rpm
				shift_34_sec = float(f) / 60.0
		elif cur_gear < prev_gear:
			downshift_count += 1
		if gear_at_70 == 0 and cur_speed >= 70.0:
			gear_at_70 = cur_gear
			rpm_at_70 = cur_rpm
		prev_gear = cur_gear
		prev_rpm = cur_rpm
		prev_speed = cur_speed
		speed_end = cur_speed
		end_rpm = cur_rpm

	var consumed_ml: float = (fuel_start - fuel_sys.get_fuel_l()) * 1000.0
	var accel_0_2s_mps2: float = (speed_2s / 3.6) / 2.0
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	print("[BENCH] Throttle=%3d%% | 2s=%.1fkm/h (%.2fm/s2) | 6s=%.1f | 8s=%.1f | end=%.1fkm/h | peak=%.0frpm end=%.0frpm | 1->2=%.1f@%.0frpm(%.2fs) | 2->3=%.1f@%.0frpm(%.2fs) | 3->4=%.1f@%.0frpm(%.2fs) | max=D%d ds=%d" % [
		int(roundf(throttle * 100.0)), speed_2s, accel_0_2s_mps2, speed_6s, speed_8s, speed_end, peak_rpm, end_rpm,
		shift_12_speed, shift_12_rpm, shift_12_sec, shift_23_speed, shift_23_rpm, shift_23_sec,
		shift_34_speed, shift_34_rpm, shift_34_sec, max_gear, downshift_count
	])
	return {
		"throttle": throttle,
		"speed_2s": speed_2s,
		"speed_6s": speed_6s,
		"speed_8s": speed_8s,
		"speed_end": speed_end,
		"accel_0_2s_mps2": accel_0_2s_mps2,
		"peak_rpm": peak_rpm,
		"end_rpm": end_rpm,
		"max_gear": max_gear,
		"shift_12_speed": shift_12_speed,
		"shift_12_rpm": shift_12_rpm,
		"shift_12_sec": shift_12_sec,
		"shift_23_speed": shift_23_speed,
		"shift_23_rpm": shift_23_rpm,
		"shift_23_sec": shift_23_sec,
		"shift_34_speed": shift_34_speed,
		"shift_34_rpm": shift_34_rpm,
		"shift_34_sec": shift_34_sec,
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


func _collect_gd_files_recursive(dir_path: String, out_files: Array[String]) -> void:
	var d: DirAccess = DirAccess.open(dir_path)
	if d == null:
		return
	d.list_dir_begin()
	var fname: String = d.get_next()
	while fname != "":
		if not fname.begins_with("."):
			var full: String = dir_path.path_join(fname)
			if d.current_is_dir():
				_collect_gd_files_recursive(full, out_files)
			elif fname.ends_with(".gd"):
				out_files.append(full)
		fname = d.get_next()
	d.list_dir_end()


func _audit_translations_csv() -> Dictionary:
	var csv_path: String = "res://assets/i18n/translations.csv"
	var keys_map: Dictionary = {}
	var empty_entries: Array[String] = []
	var duplicate_keys: Array[String] = []
	var format_mismatches: Array[String] = []
	var missing_referenced: Array[String] = []

	var f: FileAccess = FileAccess.open(csv_path, FileAccess.READ)
	if f == null:
		return {"ok": false, "error": "cannot_open_csv"}

	var fmt_regex := RegEx.new()
	fmt_regex.compile("%(?:%|\\+?\\-?#?0? ?\\d*(?:\\.\\d+)?[sdifxXo])")

	var header: PackedStringArray = f.get_csv_line()
	var header_ok: bool = header.size() >= 3 and header[0].strip_edges() == "keys" and header[1].strip_edges() == "ja" and header[2].strip_edges() == "en"
	while not f.eof_reached():
		var row: PackedStringArray = f.get_csv_line()
		if row.size() == 0 or (row.size() == 1 and row[0].strip_edges() == ""):
			continue
		var k: String = row[0].strip_edges()
		if k == "":
			continue
		if keys_map.has(k):
			duplicate_keys.append(k)
		var ja_val: String = row[1].strip_edges() if row.size() > 1 else ""
		var en_val: String = row[2].strip_edges() if row.size() > 2 else ""
		if ja_val == "" or en_val == "":
			empty_entries.append(k)
		var ja_fmts: Array[String] = []
		for fm in fmt_regex.search_all(ja_val):
			ja_fmts.append(fm.get_string(0))
		var en_fmts: Array[String] = []
		for fm in fmt_regex.search_all(en_val):
			en_fmts.append(fm.get_string(0))
		if ja_fmts != en_fmts:
			format_mismatches.append(k)
		keys_map[k] = {"ja": ja_val, "en": en_val}
	f.close()

	# 全スクリプトの tr("LITERAL_KEY") および動的参照キー定数（WEEKDAY_/SEASON_/FEEDBACK_/REFUEL_ERR_/SAVE_ERR_/LOAD_ERR_）を検査
	var gd_files: Array[String] = []
	_collect_gd_files_recursive("res://scripts", gd_files)
	var tr_regex := RegEx.new()
	tr_regex.compile("tr\\(\"([A-Z0-9_]+)\"\\)")
	var dyn_regex := RegEx.new()
	dyn_regex.compile("\"((?:WEEKDAY|SEASON|FEEDBACK|REFUEL_ERR|SAVE_ERR|LOAD_ERR)_[A-Z0-9_]+)\"")
	for gd_path in gd_files:
		var sf: FileAccess = FileAccess.open(gd_path, FileAccess.READ)
		if sf == null:
			continue
		var src: String = sf.get_as_text()
		sf.close()
		for m in tr_regex.search_all(src):
			var ref_key: String = m.get_string(1)
			if not keys_map.has(ref_key) and not missing_referenced.has(ref_key):
				missing_referenced.append(ref_key)
		for dm in dyn_regex.search_all(src):
			var dyn_key: String = dm.get_string(1)
			if not keys_map.has(dyn_key) and not missing_referenced.has(dyn_key):
				missing_referenced.append(dyn_key)

	return {
		"ok": header_ok and empty_entries.is_empty() and duplicate_keys.is_empty() and format_mismatches.is_empty() and missing_referenced.is_empty() and keys_map.size() >= 100,
		"header_ok": header_ok,
		"key_count": keys_map.size(),
		"empty_entries": empty_entries,
		"duplicate_keys": duplicate_keys,
		"format_mismatches": format_mismatches,
		"missing_referenced": missing_referenced,
	}


func _cleanup_temp_dir(dir_path: String) -> void:
	var abs_dir: String = ProjectSettings.globalize_path(dir_path) if dir_path.begins_with("user://") else dir_path
	if not DirAccess.dir_exists_absolute(abs_dir):
		return
	var d: DirAccess = DirAccess.open(abs_dir)
	if d != null:
		d.list_dir_begin()
		var fname: String = d.get_next()
		while fname != "":
			if not fname.begins_with("."):
				var fp: String = abs_dir.path_join(fname)
				if not d.current_is_dir():
					DirAccess.remove_absolute(fp)
			fname = d.get_next()
		d.list_dir_end()
	DirAccess.remove_absolute(abs_dir)


func _run_all_tests() -> void:
	print("=== Headless Full Regression & v0.0.7 Verification Start ===")

	var tmp_test_dir: String = "user://tmp_headless_test_v006_%d" % Time.get_ticks_usec()
	var tmp_save_dir: String = tmp_test_dir + "/saves"
	var tmp_settings_path: String = tmp_test_dir + "/settings.cfg"

	# =========================================================================
	# Part H0: タイトル画面・日本語フォント・翻訳テーブル全キー欠落検査（v0.0.6）
	# =========================================================================
	var title_packed: PackedScene = load("res://scenes/ui/title_screen.tscn") as PackedScene
	_assert(title_packed != null, "Load title_screen scene", "res://scenes/ui/title_screen.tscn")
	if title_packed != null:
		var title_node: TitleScreen = title_packed.instantiate() as TitleScreen
		root.add_child(title_node)
		await process_frame
		await process_frame
		var t_save: SaveManager = title_node.get_save_manager()
		var t_set: SettingsManager = title_node.get_settings_manager()
		t_save.set_save_dir_override(tmp_save_dir)
		t_set.set_settings_path_override(tmp_settings_path)
		title_node.refresh_texts()
		var no_save_disabled: bool = not title_node.is_continue_enabled()

		# 一時セーブ作成後: Continue 有効 & New Game 押下で確認ダイアログ表示
		var dummy_payload: Dictionary = t_save.build_save_payload(
			{"balance_yen": 25000, "transaction_history": [], "recorded_tx_ids": [], "next_tx_seq": 0},
			{"year": 1, "month": 7, "day": 2, "hour": 10, "minute": 0, "second": 0, "time_of_day_sec": 36000.0, "total_elapsed_game_seconds": 7200.0, "time_scale": 4.0},
			{"owned_vehicle_id": "owned_compact_01", "vehicle_id": "compact_gasoline_01", "position": {"x": 0.0, "y": 0.25, "z": 0.0}, "rotation_euler": {"x": 0.0, "y": 0.0, "z": 0.0}}
		)
		t_save.save_game(dummy_payload)
		title_node.refresh_texts()
		var with_save_enabled: bool = title_node.is_continue_enabled()
		title_node.request_new_game()
		var confirm_shown: bool = title_node.is_confirm_dialog_visible()
		# ゲームパッド B (ui_cancel) で確認ダイアログを閉じ、A (ui_accept) で再度開けることを検証
		await _send_joy_button(JOY_BUTTON_B)
		var confirm_closed_by_b: bool = not title_node.is_confirm_dialog_visible()
		var btn_new_h0: Button = title_node.get_node_or_null("CenterContainer/MainPanel/Margin/VBox/BtnNewGame") as Button
		if btn_new_h0 != null:
			btn_new_h0.grab_focus()
		await process_frame
		await _send_joy_button(JOY_BUTTON_A)
		var confirm_reopened_by_a: bool = title_node.is_confirm_dialog_visible()
		await _send_joy_button(JOY_BUTTON_B)
		var confirm_reclosed_by_b: bool = not title_node.is_confirm_dialog_visible()

		# 破損セーブ時は Continue がエラー案内を出し既存ファイルを上書きしない
		var bad_content: String = "{corrupted_title_test"
		var bf: FileAccess = FileAccess.open(t_save.get_save_path(), FileAccess.WRITE)
		if bf != null:
			bf.store_string(bad_content)
			bf.close()
		var cont_corrupt: bool = title_node.request_continue()
		var corrupt_msg: String = title_node.get_status_message()
		var rf: FileAccess = FileAccess.open(t_save.get_save_path(), FileAccess.READ)
		var preserved_text: String = rf.get_as_text() if rf != null else ""
		if rf != null:
			rf.close()

		_assert(
			no_save_disabled and with_save_enabled and confirm_shown and not cont_corrupt and corrupt_msg != "" and preserved_text == bad_content,
			"TitleScreen handles no-save, continue, new-game confirm dialog, and corrupted save protection",
			"no_save_off=%s, with_save_on=%s, confirm=%s, corrupt_rejected=%s" % [str(no_save_disabled), str(with_save_enabled), str(confirm_shown), str(not cont_corrupt)]
		)
		var ui_bindings_ok: bool = (
			_has_joy_button_binding("ui_accept", JOY_BUTTON_A)
			and _has_key_binding("ui_accept", KEY_ENTER)
			and _has_joy_button_binding("ui_cancel", JOY_BUTTON_B)
			and _has_key_binding("ui_cancel", KEY_ESCAPE)
		)
		_assert(
			ui_bindings_ok and confirm_closed_by_b and confirm_reopened_by_a and confirm_reclosed_by_b,
			"v0.0.7-fix Gamepad A/B bound to ui_accept/ui_cancel and operates TitleScreen & confirm dialog cleanly",
			"bindings=%s, B_close=%s, A_open=%s, B_reclose=%s" % [str(ui_bindings_ok), str(confirm_closed_by_b), str(confirm_reopened_by_a), str(confirm_reclosed_by_b)]
		)
		t_save.delete_save()
		title_node.queue_free()
		await process_frame

	# 日本語フォントロード＆グリフ確認 + translations.csv 全キー欠落監査
	var jp_font: FontFile = load("res://assets/fonts/BIZUDGothic-Regular.ttf") as FontFile
	var has_jp_glyphs: bool = jp_font != null and jp_font.has_char(ord("あ")) and jp_font.has_char(ord("燃")) and jp_font.has_char(ord("円"))
	_assert(
		jp_font != null and has_jp_glyphs,
		"Bundled open-source Japanese font (BIZUDGothic-Regular.ttf) loads with JP glyphs",
		"loaded=%s, jp_glyphs=%s" % [str(jp_font != null), str(has_jp_glyphs)]
	)

	var i18n_audit: Dictionary = _audit_translations_csv()
	_assert(
		bool(i18n_audit.get("ok", false)),
		"translations.csv has zero missing/empty/duplicate/format-mismatch keys and covers all tr()/dynamic references",
		"keys=%d, empty=%d, dup=%d, fmt_err=%s, missing_ref=%s" % [
			int(i18n_audit.get("key_count", 0)),
			(i18n_audit.get("empty_entries", []) as Array).size(),
			(i18n_audit.get("duplicate_keys", []) as Array).size(),
			str(i18n_audit.get("format_mismatches", [])),
			str(i18n_audit.get("missing_referenced", [])),
		]
	)

	# =========================================================================
	# メインワールド起動 & 一時セーブ/設定ディレクトリへ分離（実 user:// 非汚染）
	# =========================================================================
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

	world.use_legacy_physics = true # v0.0.7 性能基準の全125項目を保持
	root.add_child(world)
	await _step_physics_frames(3)

	var vehicle: LegacyVehicleControllerV007 = world.vehicle.body as LegacyVehicleControllerV007
	var camera: FollowCamera = world.follow_camera
	var hud: DrivingHud = world.hud
	var visuals: VehicleVisuals = vehicle.get_visuals() if vehicle != null else null
	var audio: VehicleAudioController = vehicle.get_audio_controller() if vehicle != null else null
	var fuel_sys: FuelSystem = vehicle.get_fuel_system() if vehicle != null else null
	var station: FuelStation = world.get_fuel_station()
	var clock: GameClock = world.get_game_clock()
	var day_night: DayNightController = world.get_day_night_controller()
	var economy: EconomySystem = world.get_economy_system()
	var save_mgr: SaveManager = world.get_save_manager()
	var settings_mgr: SettingsManager = world.get_settings_manager()

	# 実セーブ・実設定の汚染を完全防止
	save_mgr.set_save_dir_override(tmp_save_dir)
	settings_mgr.set_settings_path_override(tmp_settings_path)
	settings_mgr.reset_to_defaults()
	settings_mgr.apply_to_audio(audio)

	_assert(vehicle != null, "Vehicle node spawned")
	_assert(camera != null, "FollowCamera node spawned")
	_assert(hud != null, "DrivingHud node spawned")
	_assert(audio != null and audio.get_debug_state()["initialized"], "VehicleAudioController initialized")
	_assert(
		fuel_sys != null and station != null and clock != null and day_night != null and economy != null and save_mgr != null and settings_mgr != null,
		"All v0.0.6 core managers (Fuel/Station/Clock/DayNight/Economy/Save/Settings) initialized",
		"station=%s, balance=%d, time=%s" % [station.station_name, economy.get_balance_yen(), clock.get_formatted_time()]
	)
	if vehicle == null or fuel_sys == null or station == null:
		_finish()
		return

	# =========================================================================
	# Part A: 初期化・60Hz・FWD・エンジン停止中燃料非消費・始動/アイドル/空ぶかし/N/駐車ブレーキ（v0.0.3〜v0.0.5）
	# =========================================================================
	await _step_physics_frames(30)
	var initial_pos: Vector3 = vehicle.global_position
	_assert(Engine.physics_ticks_per_second == 60 and is_equal_approx(Engine.time_scale, 1.0), "Physics tick rate remains 60Hz and Engine.time_scale remains 1.0", "tps=%d, time_scale=%.2f" % [Engine.physics_ticks_per_second, Engine.time_scale])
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
		not illegal_leave_p and vehicle.get_shift_position_name() == "P" and vehicle.get_shift_feedback() != "" and vehicle.get_shift_feedback_key() == "FEEDBACK_PRESS_BRAKE_FOR_P",
		"Shifting out of P without foot brake is rejected with feedback key",
		"shift=%s, key=%s" % [vehicle.get_shift_position_name(), vehicle.get_shift_feedback_key()]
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

	# P へ戻してエンジン始動テスト（OFF -> STARTING -> ON + アイドリング回転数、v0.0.7: フットブレーキ必須）
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(2)
	vehicle.start_engine()
	await _step_physics_frames(6)
	var starting_ok: bool = (vehicle.get_engine_state_name() == "STARTING" and audio.get_debug_state()["mode"] == "STARTING")
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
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
	await process_frame
	var fuel_idle_consumed_ml: float = (fuel_idle_start - fuel_sys.get_fuel_l()) * 1000.0
	var idle_l_per_h: float = fuel_sys.get_idle_consumption_l_per_h()
	var hud_econ_idle: String = hud.get_displayed_economy_text()
	_assert(
		fuel_idle_consumed_ml > 0.1 and idle_l_per_h >= 0.50 and idle_l_per_h <= 0.95 and fuel_sys.get_instant_economy_km_per_l() == 0.0 and hud_econ_idle.contains("L/h"),
		"Idling consumes fuel at realistic rate and HUD displays L/h when stopped",
		"consumed_2s=%.3fmL, rate=%.3fL/h, hud=%s" % [fuel_idle_consumed_ml, idle_l_per_h, hud_econ_idle]
	)

	# P レンジでの空ぶかし & レブリミット検証 + 車両固定 + 空ぶかし燃料消費増加 + オーディオ応答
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

	# 停車時の無入力速度表示ちらつきゼロ（v0.0.3 #15）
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

	# N レンジでパーキングブレーキ単独使用
	var pos_pb_start: Vector3 = vehicle.global_position
	var trip_pb_start: float = vehicle.get_trip_m()
	vehicle.set_external_input(0.0, 0.0, 0.0, true)
	var pb_nonzero_frames: int = 0
	for _i in range(60):
		await physics_frame
		if int(roundf(vehicle.get_display_speed_kmh())) != 0:
			pb_nonzero_frames += 1
	await process_frame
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

	# 低速移動時の速度表示（v0.0.3 #18）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -150.0), 0.0)
	vehicle.set_external_input(0.25, 0.0, 0.0, false)
	await _step_physics_frames(60)
	var low_disp_kmh: float = vehicle.get_display_speed_kmh()
	_assert(
		not vehicle.is_stationary() and low_disp_kmh >= 2.0 and low_disp_kmh <= 25.0,
		"Low-speed movement displays accurate non-zero speed (v0.0.3 regression)",
		"display=%.2fkm/h, phys=%.2fkm/h" % [low_disp_kmh, vehicle.get_speed_kmh()]
	)

	# Dレンジ前進加速（2.0秒）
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

	# 前進走行中の不正シフト拒否
	var illegal_p_moving: bool = vehicle.request_shift_position(TransmissionBase.ShiftPosition.P)
	var illegal_r_moving: bool = vehicle.request_shift_position(TransmissionBase.ShiftPosition.R)
	_assert(
		not illegal_p_moving and not illegal_r_moving and vehicle.get_shift_position_name() == "D",
		"Shifting to P or R while moving forward is rejected",
		"shift=%s" % vehicle.get_shift_position_name()
	)

	# エンジンブレーキ + 燃料カット検証（2.0秒回帰）
	var speed_before_eb: float = vehicle.get_speed_kmh()
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	await _step_physics_frames(5)
	await process_frame
	await process_frame
	var fuel_cut_active_eb: bool = fuel_sys.is_fuel_cut_active()
	var hud_fuel_cut_str: String = hud.get_displayed_economy_text()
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
		fuel_cut_active_eb and fuel_cut_frames >= 60 and fuel_cut_consumed_l < 0.000001 and hud_fuel_cut_str.contains(tr("HUD_FUEL_CUT")),
		"Engine braking activates fuel cut with zero fuel consumption",
		"active=%s, cut_frames=%d/115, consumed=%.6fL, hud=%s" % [str(fuel_cut_active_eb), fuel_cut_frames, fuel_cut_consumed_l, hud_fuel_cut_str]
	)

	# フットブレーキ減速 & ブレーキランプ点灯 + 急停車後の速やかな D1 復帰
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

	# 操舵入力による進行方向変化（v0.0.3 #4）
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

	# R レンジ後退 + バックランプ点灯 + 後退中の D 切替拒否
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
	# Part C: 走行安定性（低/中/高速急旋回・スラローム・坂道）＋運転席カメラ全観点＋内装クリアランス（v0.0.3 完全維持）
	# =========================================================================
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -140.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)

	var low_entry_kmh: float = await _accelerate_to_speed(vehicle, 22.0, 120)
	vehicle.set_external_input(0.5, 0.0, 1.0, false)
	var low_turn: Dictionary = await _monitor_physics_frames(vehicle, 90)
	_assert(
		not low_turn["rolled_over"] and low_turn["max_abs_roll_deg"] < 18.0 and low_turn["end_grounded_wheels"] >= 3,
		"Low-speed sharp turn stays stable (v0.0.3 regression)",
		"entry=%.1fkm/h, end=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [low_entry_kmh, low_turn["end_speed_kmh"], low_turn["max_abs_roll_deg"], low_turn["end_grounded_wheels"]]
	)

	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -160.0), 0.0)
	var mid_entry_kmh: float = await _accelerate_to_speed(vehicle, 50.0, 240)
	vehicle.set_external_input(0.6, 0.0, 1.0, false)
	var mid_turn: Dictionary = await _monitor_physics_frames(vehicle, 90)
	_assert(
		not mid_turn["rolled_over"] and mid_turn["max_abs_roll_deg"] < 22.0 and mid_turn["end_grounded_wheels"] >= 3,
		"Mid-speed sharp turn stays stable (regression)",
		"entry=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [mid_entry_kmh, mid_turn["max_abs_roll_deg"], mid_turn["end_grounded_wheels"]]
	)

	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -185.0), 0.0)
	var high_entry_kmh: float = await _accelerate_to_speed(vehicle, 78.0, 420)
	vehicle.set_external_input(0.7, 0.0, -1.0, false)
	var high_turn: Dictionary = await _monitor_physics_frames(vehicle, 90)
	_assert(
		not high_turn["rolled_over"] and high_turn["max_abs_roll_deg"] < 25.0 and high_turn["end_grounded_wheels"] >= 3,
		"High-speed sharp turn stays stable (regression)",
		"entry=%.1fkm/h, max_roll=%.1fdeg, grounded=%d" % [high_entry_kmh, high_turn["max_abs_roll_deg"], high_turn["end_grounded_wheels"]]
	)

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

	camera.set_mode(FollowCamera.CameraMode.DRIVER)
	await _step_physics_frames(2)
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	var cam_accel: Dictionary = await _monitor_driver_camera_drift(vehicle, camera, expected_driver_local, 90)
	_assert(cam_accel["max_pos_err_m"] < 0.001 and cam_accel["min_fwd_dot"] > 0.9999, "Driver camera stays rigidly locked during acceleration (v0.0.3 regression)", "max_pos_err=%.6fm" % cam_accel["max_pos_err_m"])

	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	var cam_brake: Dictionary = await _monitor_driver_camera_drift(vehicle, camera, expected_driver_local, 60)
	_assert(cam_brake["max_pos_err_m"] < 0.001 and cam_brake["min_fwd_dot"] > 0.9999, "Driver camera stays rigidly locked during braking (v0.0.3 regression)", "max_pos_err=%.6fm" % cam_brake["max_pos_err_m"])

	await _accelerate_to_speed(vehicle, 45.0, 180)
	vehicle.set_external_input(0.6, 0.0, 1.0, false)
	var cam_turn: Dictionary = await _monitor_driver_camera_drift(vehicle, camera, expected_driver_local, 60)
	_assert(cam_turn["max_pos_err_m"] < 0.001 and cam_turn["min_fwd_dot"] > 0.9999, "Driver camera stays rigidly locked during sharp turn (v0.0.3 regression)", "max_pos_err=%.6fm" % cam_turn["max_pos_err_m"])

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
		slope_max_err = maxf(slope_max_err, vehicle.to_local(acam.global_position).distance_to(expected_driver_local))
		slope_min_dot = minf(slope_min_dot, (-acam.global_transform.basis.z).normalized().dot(vehicle.get_forward_direction()))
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
	_assert(slope_max_err < 0.001 and slope_min_dot > 0.9999, "Driver camera stays rigidly locked during slope driving (v0.0.3 regression)", "max_pos_err=%.6fm" % slope_max_err)

	camera.toggle_mode()
	await _step_physics_frames(2)
	var chase_ok: bool = (camera.get_mode_name() == "Chase" and camera.current and not vehicle.get_driver_camera().current)
	camera.toggle_mode()
	var immediate_err: float = vehicle.to_local(camera.get_active_camera().global_position).distance_to(expected_driver_local)
	var driver_ok: bool = (camera.get_mode_name() == "Driver" and vehicle.get_driver_camera().current and not camera.current and immediate_err < 0.001)
	camera.toggle_mode()
	_assert(chase_ok and driver_ok, "Camera mode switch transitions cleanly without drift (v0.0.3 regression)", "immediate_err=%.6fm" % immediate_err)

	var clearance: Dictionary = visuals.get_interior_clearance_info()
	_assert(
		clearance["z_clearance_m"] > 0.05 and clearance["wheel_top_y"] < expected_driver_local.y,
		"Steering wheel clears dashboard without clipping and stays below eye level",
		"z_clearance=%.3fm" % clearance["z_clearance_m"]
	)

	# =========================================================================
	# Part D: v0.0.5 AT 変速・25/50/75/100% 比較・4速巡航・キックダウン（回帰）
	# =========================================================================
	var r25: Dictionary = await _measure_throttle_run(world, vehicle, fuel_sys, 0.25, 480)
	var r50: Dictionary = await _measure_throttle_run(world, vehicle, fuel_sys, 0.50, 540)
	var r75: Dictionary = await _measure_throttle_run(world, vehicle, fuel_sys, 0.75, 600)
	var r100: Dictionary = await _measure_throttle_run(world, vehicle, fuel_sys, 1.00, 480)

	_assert(
		r25["max_gear"] >= 2 and r25["shift_12_speed"] > 15.0 and r25["shift_12_speed"] < 26.0 and r25["shift_12_rpm"] < 3200.0
		and r50["max_gear"] >= 3 and r50["shift_23_speed"] > 35.0 and r50["shift_23_speed"] < 52.0 and r25["downshift_count"] == 0 and r50["downshift_count"] == 0,
		"AT shifts up early under light/normal load (25% / 50%) without hunting",
		"25%% 1->2=%.1f@%.0frpm, 50%% 2->3=%.1f@%.0frpm" % [r25["shift_12_speed"], r25["shift_12_rpm"], r50["shift_23_speed"], r50["shift_23_rpm"]]
	)
	_assert(
		r100["max_gear"] >= 3 and r100["shift_12_rpm"] > 4400.0 and r100["shift_23_rpm"] > 4200.0 and r100["gear_at_70"] >= 3 and r100["downshift_count"] == 0,
		"AT holds higher RPM under WOT (100%), reaches D3 by 70km/h without hunting",
		"1->2=%.1f@%.0frpm, 2->3=%.1f@%.0frpm, @70=D%d(%.0frpm)" % [r100["shift_12_speed"], r100["shift_12_rpm"], r100["shift_23_speed"], r100["shift_23_rpm"], r100["gear_at_70"], r100["rpm_at_70"]]
	)
	_assert(
		r25["speed_2s"] < r50["speed_2s"] and r50["speed_2s"] < r75["speed_2s"] and r75["speed_2s"] < r100["speed_2s"]
		and r25["shift_12_speed"] < r50["shift_12_speed"] and r50["shift_12_speed"] < r75["shift_12_speed"] and r75["shift_12_speed"] < r100["shift_12_speed"]
		and r25["shift_12_rpm"] < r50["shift_12_rpm"] and r50["shift_12_rpm"] < r75["shift_12_rpm"] and r75["shift_12_rpm"] < r100["shift_12_rpm"],
		"Throttle 25/50/75/100% monotonically scales acceleration, shift speed, and shift RPM",
		"2s=[%.1f, %.1f, %.1f, %.1f]km/h" % [r25["speed_2s"], r50["speed_2s"], r75["speed_2s"], r100["speed_2s"]]
	)
	_assert(
		r25["consumed_ml"] < r50["consumed_ml"] and r50["consumed_ml"] < r75["consumed_ml"] and r75["consumed_ml"] < r100["consumed_ml"] and r100["consumed_ml"] > r25["consumed_ml"] * 3.0,
		"Fuel consumption scales clearly between low and high throttle load (25/50/75/100%)",
		"fuel=[%.2f, %.2f, %.2f, %.2f]mL" % [r25["consumed_ml"], r50["consumed_ml"], r75["consumed_ml"], r100["consumed_ml"]]
	)

	# 平坦路 60〜70 km/h 4速巡航 + 航続距離平滑化 + 燃費計測 + キックダウン
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -220.0), 0.0)
	await _accelerate_to_speed(vehicle, 64.0, 360)
	var cruise_reached_d4: bool = false
	var cruise_d4_speed: float = 0.0
	var cruise_d4_rpm: float = 0.0
	var max_range_step_jump: float = 0.0
	var prev_range: float = fuel_sys.get_estimated_range_km()
	var cruise_d4_drops: int = 0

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
	var cruise_d4_econ: float = fuel_sys.get_instant_economy_km_per_l()
	var cruise_end_speed: float = vehicle.get_speed_kmh()
	var avg_econ_after_drive: float = fuel_sys.get_average_economy_km_per_l()
	_assert(
		cruise_reached_d4 and vehicle.get_current_gear() == 4 and cruise_end_speed >= 58.0 and cruise_end_speed <= 75.0 and cruise_d4_drops == 0,
		"Flat 60-70 km/h steady cruise upshifts into 4th gear (D4) and holds stably",
		"d4_entry=%.1f@%.0frpm, end=%.1f D4@%.0frpm, inst=%.1fkm/L" % [cruise_d4_speed, cruise_d4_rpm, cruise_end_speed, vehicle.get_engine_rpm(), cruise_d4_econ]
	)
	_assert(
		cruise_d4_econ > 10.0 and cruise_d4_econ < 40.0 and avg_econ_after_drive > 3.0 and avg_econ_after_drive < 40.0
		and not is_nan(avg_econ_after_drive) and max_range_step_jump < 5.0 and fuel_sys.get_estimated_range_km() > 100.0,
		"Instant/average fuel economy and smoothed range stay realistic without abrupt jumps",
		"inst=%.1fkm/L, avg=%.1fkm/L, range=%.1fkm, max_jump=%.3fkm" % [cruise_d4_econ, avg_econ_after_drive, fuel_sys.get_estimated_range_km(), max_range_step_jump]
	)

	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	var kickdown_occurred: bool = false
	var kickdown_gear: int = 4
	for _i in range(75):
		await physics_frame
		if vehicle.get_current_gear() <= 3:
			kickdown_occurred = true
			kickdown_gear = vehicle.get_current_gear()
			break
	_assert(kickdown_occurred and kickdown_gear == 3, "Full-throttle kickdown shifts down from D4 to D3 during cruise", "gear=D%d, speed=%.1fkm/h" % [kickdown_gear, vehicle.get_speed_kmh()])

	# キーボード断続 W 巡航
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -220.0), 0.0)
	await _accelerate_to_speed(vehicle, 63.0, 360)
	var kb_d4_reached: bool = false
	var kb_d4_drops: int = 0
	for _c in range(7):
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
	_assert(kb_d4_reached and kb_d4_drops == 0, "Keyboard-style pulsed W cruise enters D4 without unwanted kickdown hunting", "end=%s@%.1fkm/h" % [vehicle.get_gear_display(), vehicle.get_speed_kmh()])

	# =========================================================================
	# Part J: v0.0.6 エンジンブレーキ軽微改善（修正前後 60km/h→5.0s 実測比較）& ヘッドライト/テールランプ独立制御
	# =========================================================================
	var orig_eb_scale: float = vehicle.specs.engine_brake_force_scale
	# 1) 修正後（v0.0.6: engine_brake_force_scale = 0.17）実測
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -220.0), 0.0)
	await _accelerate_to_speed(vehicle, 60.0, 300)
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	var eb60_start_spd: float = vehicle.get_speed_kmh()
	var eb60_start_gear: String = vehicle.get_gear_display()
	var eb60_fuel_start: float = fuel_sys.get_fuel_l()
	var eb60_cut_frames: int = 0
	for _i in range(300):
		await physics_frame
		if fuel_sys.is_fuel_cut_active():
			eb60_cut_frames += 1
	var eb60_end_spd: float = vehicle.get_speed_kmh()
	var eb60_decel: float = eb60_start_spd - eb60_end_spd
	var eb60_consumed: float = eb60_fuel_start - fuel_sys.get_fuel_l()

	# 2) 修正前相当（v0.0.5: engine_brake_force_scale = 0.34）との同一条件比較後、即座に元の値へ復帰
	vehicle.specs.engine_brake_force_scale = 0.34
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -220.0), 0.0)
	await _accelerate_to_speed(vehicle, 60.0, 300)
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	var eb60_pre_start_spd: float = vehicle.get_speed_kmh()
	await _step_physics_frames(300)
	var eb60_pre_end_spd: float = vehicle.get_speed_kmh()
	var eb60_pre_decel: float = eb60_pre_start_spd - eb60_pre_end_spd
	vehicle.specs.engine_brake_force_scale = orig_eb_scale

	_assert(
		is_equal_approx(orig_eb_scale, 0.17)
		and eb60_end_spd >= 47.0 and eb60_end_spd <= 51.5 and eb60_decel > 8.0 and eb60_decel < 13.5
		and eb60_cut_frames >= 290 and eb60_consumed < 0.00001,
		"v0.0.6 tuned engine braking (60km/h -> 5.0s) decelerates gently to 48-50km/h with full fuel cut",
		"%.2f(%s) -> %.2f(%s) km/h (decel=-%.2fkm/h), fuel_cut=%d/300, consumed=%.6fL" % [
			eb60_start_spd, eb60_start_gear, eb60_end_spd, vehicle.get_gear_display(), eb60_decel, eb60_cut_frames, eb60_consumed
		]
	)
	_assert(
		eb60_end_spd > eb60_pre_end_spd + 2.0 and eb60_decel < eb60_pre_decel - 2.0,
		"Engine braking tuning noticeably reduces abrupt deceleration compared to v0.0.5 baseline (scale 0.34 -> 0.17)",
		"v0.0.5(0.34): %.2f->%.2f (-%.2fkm/h) vs v0.0.6(0.17): %.2f->%.2f (-%.2fkm/h)" % [
			eb60_pre_start_spd, eb60_pre_end_spd, eb60_pre_decel, eb60_start_spd, eb60_end_spd, eb60_decel
		]
	)

	# ヘッドライト / テールランプ独立制御（ブレーキランプ・バックランプ非干渉）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 0.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	await _step_physics_frames(3)
	var spots: Array[SpotLight3D] = visuals.get_headlight_spot_lights()
	var hl_init_off: bool = not vehicle.is_headlights_on() and not vehicle.is_tail_lights_on() and not visuals.is_headlights_lit() and not visuals.is_tail_lights_lit() and spots.size() == 2 and not spots[0].visible and not spots[1].visible
	vehicle.toggle_headlights()
	await _step_physics_frames(3)
	var spot_fwd: Vector3 = (-spots[0].global_transform.basis.z).normalized() if spots.size() > 0 else Vector3.ZERO
	var spot_aim_ok: bool = spot_fwd.dot(vehicle.get_forward_direction()) > 0.95 and spot_fwd.y < 0.0
	var hl_on_ok: bool = vehicle.is_headlights_on() and vehicle.is_tail_lights_on() and visuals.is_headlights_lit() and visuals.is_tail_lights_lit() and spots[0].visible and spots[1].visible and not vehicle.is_brake_light_on() and not vehicle.is_reverse_light_on() and spot_aim_ok
	# フットブレーキ同時点灯
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(3)
	var hl_plus_brake_ok: bool = visuals.is_headlights_lit() and visuals.is_tail_lights_lit() and visuals.is_brake_light_lit()
	# ヘッドライト OFF でもブレーキランプ独立維持
	vehicle.set_headlights_on(false)
	await _step_physics_frames(3)
	var hl_off_brake_on: bool = not visuals.is_headlights_lit() and not visuals.is_tail_lights_lit() and visuals.is_brake_light_lit() and not spots[0].visible
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	_assert(
		hl_init_off and hl_on_ok and hl_plus_brake_ok and hl_off_brake_on,
		"Headlights (2 SpotLight3D aimed forward-down) and tail lights operate independently of brake/reverse lamps",
		"init_off=%s, on=%s, spot_aim=%s, hl+brk=%s, off+brk=%s" % [str(hl_init_off), str(hl_on_ok), str(spot_aim_ok), str(hl_plus_brake_ok), str(hl_off_brake_on)]
	)

	# =========================================================================
	# Part I: v0.0.6 ゲーム内時計・架空カレンダー・物理/燃料分離・ポーズ停止・時間スキップ・昼夜サイクル
	# =========================================================================
	clock.reset_to_initial()
	day_night.force_update()
	_assert(
		clock.get_year() == 1 and clock.get_month() == 7 and clock.get_day() == 1
		and clock.get_weekday_index() == 0 and clock.get_weekday_key() == "WEEKDAY_MON"
		and clock.get_season() == GameClock.Season.SUMMER and clock.get_season_key() == "SEASON_SUMMER"
		and clock.get_formatted_time() == "08:00" and is_equal_approx(clock.get_time_scale(), 4.0),
		"GameClock initializes to Year 1 Month 7 Day 1 (Mon, Summer) 08:00 at 4x scale",
		"date=Y%d M%d D%d (%s, %s) %s, scale=%.1fx" % [clock.get_year(), clock.get_month(), clock.get_day(), clock.get_weekday_key(), clock.get_season_key(), clock.get_formatted_time(), clock.get_time_scale()]
	)

	# 4倍速進行 & 60km/h 走行時の物理距離/燃料消費との完全分離（現実 2.0s で距離 ~33m, 燃料は実時間分, 時計は +8s）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -220.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	await _accelerate_to_speed(vehicle, 60.0, 300)
	fuel_sys.set_consumption_multiplier(1.0)
	fuel_sys.set_fuel_l(30.0)
	var sep_pos_start: Vector3 = vehicle.global_position
	var sep_fwd: Vector3 = vehicle.get_forward_direction()
	var sep_fuel_start: float = fuel_sys.get_fuel_l()
	var sep_clock_start: float = clock.get_total_elapsed_game_seconds()
	var sep_wall_start: int = Time.get_ticks_usec()
	vehicle.set_external_input(0.35, 0.0, 0.0, false)
	await _step_physics_frames(120) # 現実 2.0 秒
	var sep_wall_sec: float = float(Time.get_ticks_usec() - sep_wall_start) / 1000000.0
	var sep_dist_m: float = (vehicle.global_position - sep_pos_start).dot(sep_fwd)
	var sep_fuel_ml: float = (sep_fuel_start - fuel_sys.get_fuel_l()) * 1000.0
	var sep_game_sec: float = clock.get_total_elapsed_game_seconds() - sep_clock_start
	var clock_ratio: float = sep_game_sec / maxf(sep_wall_sec, 0.05)
	_assert(
		clock_ratio >= 3.2 and clock_ratio <= 4.8 and is_equal_approx(Engine.time_scale, 1.0)
		and sep_dist_m > 25.0 and sep_dist_m < 45.0 and sep_fuel_ml > 0.5 and sep_fuel_ml < 4.5,
		"GameClock runs at 4x independently of vehicle physics distance and fuel consumption",
		"wall=%.2fs, game=+%.2fs (ratio=%.2fx), dist=%.1fm, fuel=%.2fmL" % [sep_wall_sec, sep_game_sec, clock_ratio, sep_dist_m, sep_fuel_ml]
	)

	# カレンダー境界（月末 7日→翌月1日、年末 12月7日→翌年1月1日、季節遷移 2月7日→3月1日）+ シグナル
	var day_sig_count := [0]
	var season_sig_count := [0]
	var skip_sig_count := [0]
	clock.day_changed.connect(func(_y: int, _m: int, _d: int) -> void: day_sig_count[0] += 1)
	clock.season_changed.connect(func(_s: int) -> void: season_sig_count[0] += 1)
	clock.time_skipped.connect(func(_sec: float, _r: String) -> void: skip_sig_count[0] += 1)

	clock.set_date_time(1, 7, 7, 23, 30)
	var mon_end_wd: int = clock.get_weekday_index() # 6=日
	clock.skip_game_hours(1.0, "test_month_rollover")
	var month_roll_ok: bool = (mon_end_wd == 6 and clock.get_year() == 1 and clock.get_month() == 8 and clock.get_day() == 1 and clock.get_weekday_index() == 0 and clock.get_formatted_time() == "00:30")

	clock.set_date_time(1, 12, 7, 23, 30)
	var yr_end_season: GameClock.Season = clock.get_season()
	clock.skip_game_hours(1.0, "test_year_rollover")
	var year_roll_ok: bool = (yr_end_season == GameClock.Season.WINTER and clock.get_year() == 2 and clock.get_month() == 1 and clock.get_day() == 1 and clock.get_weekday_index() == 0 and clock.get_season() == GameClock.Season.WINTER)

	clock.set_date_time(2, 2, 7, 22, 0)
	var before_spring_sig: int = season_sig_count[0]
	clock.skip_to_time_of_day(6, 0, "test_sleep_to_morning")
	var spring_roll_ok: bool = (clock.get_year() == 2 and clock.get_month() == 3 and clock.get_day() == 1 and clock.get_season() == GameClock.Season.SPRING and clock.get_formatted_time() == "06:00" and season_sig_count[0] > before_spring_sig)

	# 残りの季節境界（春→夏 5/7→6/1、夏→秋 8/7→9/1、秋→冬 11/7→12/1）
	clock.set_date_time(2, 5, 7, 23, 30)
	clock.skip_game_hours(1.0, "test_summer_rollover")
	var summer_roll_ok: bool = (clock.get_month() == 6 and clock.get_day() == 1 and clock.get_season() == GameClock.Season.SUMMER)
	clock.set_date_time(2, 8, 7, 23, 30)
	clock.skip_game_hours(1.0, "test_autumn_rollover")
	var autumn_roll_ok: bool = (clock.get_month() == 9 and clock.get_day() == 1 and clock.get_season() == GameClock.Season.AUTUMN)
	clock.set_date_time(2, 11, 7, 23, 30)
	clock.skip_game_hours(1.0, "test_winter_rollover")
	var winter_roll_ok: bool = (clock.get_month() == 12 and clock.get_day() == 1 and clock.get_season() == GameClock.Season.WINTER)

	# 時間スキップで燃料・車両位置が進まないこと
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 0.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	var fuel_before_skip: float = fuel_sys.get_fuel_l()
	var pos_before_skip: Vector3 = vehicle.global_position
	clock.skip_game_minutes(45.0, "test_skip_min")
	clock.skip_game_hours(3.0, "test_skip_hr")
	var skip_no_physics: bool = is_equal_approx(fuel_sys.get_fuel_l(), fuel_before_skip) and vehicle.global_position.distance_to(pos_before_skip) < 0.001 and skip_sig_count[0] >= 8
	_assert(
		month_roll_ok and year_roll_ok and spring_roll_ok and summer_roll_ok and autumn_roll_ok and winter_roll_ok and skip_no_physics and day_sig_count[0] >= 6,
		"Fictional calendar boundaries (7d/mo, 12mo/yr, weekday, all 4 seasons) & time skip API (no physics/fuel advance) work accurately",
		"month=%s, year=%s, seasons=[%s,%s,%s,%s], no_phys=%s, day_sig=%d, season_sig=%d, skip_sig=%d" % [
			str(month_roll_ok), str(year_roll_ok), str(spring_roll_ok), str(summer_roll_ok), str(autumn_roll_ok), str(winter_roll_ok), str(skip_no_physics), day_sig_count[0], season_sig_count[0], skip_sig_count[0]
		]
	)

	# 昼夜サイクル環境パラメータ検証（正午 12:00 / 夕方 18:00 / 深夜 00:00）
	clock.set_date_time(1, 7, 1, 12, 0)
	day_night.force_update()
	var env_noon: Dictionary = day_night.get_environment_debug_state()

	clock.set_date_time(1, 7, 1, 18, 0)
	day_night.force_update()
	var env_dusk: Dictionary = day_night.get_environment_debug_state()

	clock.set_date_time(1, 7, 1, 0, 0)
	day_night.force_update()
	var env_midnight: Dictionary = day_night.get_environment_debug_state()

	var noon_sky: Color = env_noon["sky_top_color"]
	var night_sky: Color = env_midnight["sky_top_color"]
	_assert(
		float(env_noon["sun_elevation_deg"]) > 60.0 and float(env_noon["sun_energy"]) > 1.0 and not bool(env_noon["is_night"]) and not bool(env_noon["station_lights_on"])
		and bool(env_dusk["station_lights_on"]) and float(env_dusk["sun_energy"]) < float(env_noon["sun_energy"])
		and float(env_midnight["sun_elevation_deg"]) < -50.0 and float(env_midnight["sun_energy"]) == 0.0 and float(env_midnight["ambient_energy"]) < float(env_noon["ambient_energy"])
		and night_sky.v < noon_sky.v * 0.35 and bool(env_midnight["is_night"]) and bool(env_midnight["station_lights_on"]) and bool(env_midnight["moon_visible"]) and float(env_midnight["star_alpha"]) > 0.5,
		"DayNightController updates sun elevation/energy, sky color, moon/stars, and gas station night lights across 12:00 / 18:00 / 00:00",
		"noon(elev=%.1f,E=%.2f,st=%s) dusk(E=%.2f,st=%s) night(elev=%.1f,E=%.2f,amb=%.2f,st=%s,moon=%s)" % [
			float(env_noon["sun_elevation_deg"]), float(env_noon["sun_energy"]), str(env_noon["station_lights_on"]),
			float(env_dusk["sun_energy"]), str(env_dusk["station_lights_on"]),
			float(env_midnight["sun_elevation_deg"]), float(env_midnight["sun_energy"]), float(env_midnight["ambient_energy"]),
			str(env_midnight["station_lights_on"]), str(env_midnight["moon_visible"])
		]
	)
	# 開発用時間操作（F11 / Shift+F11 / F12）
	clock.set_date_time(1, 7, 1, 8, 0)
	world.dev_advance_time_hours() # +2h -> 10:00
	var f11_hr_ok: bool = (clock.get_hour() == 10)
	world.dev_advance_time_day() # +1d -> Day 2
	var f11_day_ok: bool = (clock.get_day() == 2)
	world.dev_cycle_time_scale() # 60x
	var f12_60: float = clock.get_time_scale()
	world.dev_cycle_time_scale() # 300x
	var f12_300: float = clock.get_time_scale()
	world.dev_cycle_time_scale() # 4x
	var f12_4: float = clock.get_time_scale()
	_assert(
		f11_hr_ok and f11_day_ok and is_equal_approx(f12_60, 60.0) and is_equal_approx(f12_300, 300.0) and is_equal_approx(f12_4, 4.0),
		"Dev time helpers (F11 +2h, Shift+F11 +1d, F12 4x/60x/300x) work accurately",
		"hr=%s, day=%s, scales=[%.0f,%.0f,%.0f]" % [str(f11_hr_ok), str(f11_day_ok), f12_60, f12_300, f12_4]
	)

	# =========================================================================
	# Part E: ポーズ時（燃料＆時計）停止・メニュー中入力遮断・燃料切れ停止・始動拒否・リセット非回復・F6〜F9
	# =========================================================================
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 0.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	vehicle.set_external_input(0.0, 0.0, 0.0, false)

	# ポーズ中（get_tree().paused = true）: 燃料消費 0 かつ ゲーム内時計停止
	fuel_sys.set_consumption_multiplier(100.0)
	fuel_sys.set_fuel_l(20.0)
	var fuel_before_pause: float = fuel_sys.get_fuel_l()
	var clock_before_pause: float = clock.get_total_elapsed_game_seconds()
	world.toggle_pause()
	var blocked_on_pause: bool = vehicle.is_input_blocked()
	# ポーズ中の運転入力遮断検証（シフト/始動/ヘッドライトすべて無効）
	var hl_before_pause: bool = vehicle.is_headlights_on()
	var shift_on_pause: bool = vehicle.request_shift_position(TransmissionBase.ShiftPosition.D)
	vehicle.toggle_headlights()
	await _step_physics_frames(30)
	var fuel_after_pause: float = fuel_sys.get_fuel_l()
	var clock_after_pause: float = clock.get_total_elapsed_game_seconds()
	var hl_after_pause: bool = vehicle.is_headlights_on()
	world.toggle_pause()
	var unblocked_after_pause: bool = not vehicle.is_input_blocked()

	# メニュー開放中（給油メニュー）の運転入力（アクセル/操舵/シフト/ライト）実遮断検証
	world.toggle_refuel_menu()
	var blocked_on_refuel_menu: bool = hud.is_refuel_menu_visible() and vehicle.is_input_blocked()
	vehicle.set_external_input(1.0, 0.0, 1.0, false)
	await _step_physics_frames(15)
	var dbg_blocked_menu: Dictionary = vehicle.get_input_debug_state()
	var menu_inputs_zeroed: bool = (
		float(dbg_blocked_menu["throttle"]) == 0.0
		and float(dbg_blocked_menu["steer"]) == 0.0
		and not vehicle.request_shift_position(TransmissionBase.ShiftPosition.D)
	)
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	world.toggle_refuel_menu()
	var unblocked_after_refuel_menu: bool = not hud.is_refuel_menu_visible() and not vehicle.is_input_blocked()

	_assert(
		is_equal_approx(fuel_before_pause, fuel_after_pause) and is_equal_approx(clock_before_pause, clock_after_pause),
		"Paused tree stops both fuel consumption (even at x100) and GameClock",
		"fuel=%.6f->%.6f, clock=%.3f->%.3f" % [fuel_before_pause, fuel_after_pause, clock_before_pause, clock_after_pause]
	)
	_assert(
		blocked_on_pause and not shift_on_pause and hl_after_pause == hl_before_pause and unblocked_after_pause
		and blocked_on_refuel_menu and menu_inputs_zeroed and unblocked_after_refuel_menu,
		"Pause and refuel menu states block all vehicle driving inputs and restore cleanly on close",
		"pause_blk=%s, shift=%s, menu_blk=%s, zeroed=%s, unblk=%s" % [
			str(blocked_on_pause), str(shift_on_pause), str(blocked_on_refuel_menu), str(menu_inputs_zeroed), str(unblocked_after_pause and unblocked_after_refuel_menu)
		]
	)

	# 燃料切れによる自動エンジン停止 & fuel_emptied シグナル & HUD EMPTY FUEL 警告
	var emptied_signal_count := [0]
	fuel_sys.fuel_emptied.connect(func() -> void: emptied_signal_count[0] += 1)
	fuel_sys.set_consumption_multiplier(100.0)
	fuel_sys.set_fuel_l(0.03)
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(90)
	await process_frame
	await process_frame
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	_assert(
		fuel_sys.is_empty() and not vehicle.is_engine_running() and vehicle.get_engine_state_name() == "OFF"
		and emptied_signal_count[0] >= 1 and fuel_sys.get_estimated_range_km() == 0.0 and hud.is_empty_fuel_warning_visible(),
		"Running out of fuel stops engine automatically, emits signal, and shows EMPTY warning",
		"fuel=%.4fL, engine=%s, signal=%d, hud_empty=%s" % [fuel_sys.get_fuel_l(), vehicle.get_engine_state_name(), emptied_signal_count[0], str(hud.is_empty_fuel_warning_visible())]
	)

	# 燃料切れ状態での始動拒否（ブレーキ踏込状態で確認）
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(2)
	vehicle.start_engine()
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	await _step_physics_frames(15)
	_assert(
		not vehicle.is_engine_running() and vehicle.get_engine_state_name() == "OFF" and vehicle.get_shift_feedback_key() == "FEEDBACK_CANNOT_START_EMPTY",
		"Starting engine while fuel is empty is rejected with feedback key",
		"state=%s, key=%s" % [vehicle.get_engine_state_name(), vehicle.get_shift_feedback_key()]
	)

	# 車両リセットで燃料も所持金も回復しないこと + 4輪安定着地
	fuel_sys.set_consumption_multiplier(1.0)
	fuel_sys.set_fuel_l(12.34)
	economy.dev_set_balance_yen(18500)
	# Phase 9-D 最終補修: 初期スポーンは近隣 60 m に道路が無く安全地点も無い場合のみ → 道路から離れた草地から検証
	await _place_vehicle(world, vehicle, Vector3(-150.0, 0.25, -150.0), 45.0)
	vehicle.clear_external_input()
	vehicle.clear_safe_road_checkpoint()
	world.reset_player_vehicle()
	var reset_res: Dictionary = await _monitor_physics_frames(vehicle, 45)
	_assert(
		vehicle.global_position.distance_to(Vector3(0.0, 0.15, 0.0)) < 1.0
		and reset_res["end_speed_kmh"] < 1.0 and not reset_res["rolled_over"]
		and reset_res["max_abs_roll_deg"] < 5.0 and reset_res["end_grounded_wheels"] == 4
		and is_equal_approx(fuel_sys.get_fuel_l(), 12.34) and economy.get_balance_yen() == 18500,
		"Vehicle reset restores spawn & 4-wheel stability without restoring fuel or balance",
		"grounded=%d, fuel=%.2fL, balance=%d" % [reset_res["end_grounded_wheels"], fuel_sys.get_fuel_l(), economy.get_balance_yen()]
	)

	# 開発用テスト機能（F6〜F9）
	world.dev_set_low_fuel()
	await process_frame
	await process_frame
	var f6_ok: bool = is_equal_approx(fuel_sys.get_fuel_l(), 5.0) and fuel_sys.is_low_fuel() and hud.is_low_fuel_warning_visible()
	world.dev_cycle_fuel_multiplier()
	var f7_20: float = fuel_sys.get_consumption_multiplier()
	world.dev_cycle_fuel_multiplier()
	var f7_100: float = fuel_sys.get_consumption_multiplier()
	world.dev_cycle_fuel_multiplier()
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
	# Part K & F: 経済システム + ガソリンスタンド・給油決済整合・キャンセル・所持金上限・二重決済防止
	# =========================================================================
	economy.reset_to_initial()
	var init_bal_ok: bool = (economy.get_balance_yen() == 30000 and economy.get_transaction_history().is_empty())
	var inc_res: Dictionary = economy.record_income(5000, "job_reward", "test_hub", "delivery", "tx_test_inc_1", clock.get_datetime_dict())
	var exp_res: Dictionary = economy.record_expense(2000, "service", "test_hub", "wash", "tx_test_exp_1", clock.get_datetime_dict())
	var dup_res: Dictionary = economy.record_expense(2000, "service", "test_hub", "wash_dup", "tx_test_exp_1", clock.get_datetime_dict())
	var insuf_res: Dictionary = economy.record_expense(999999, "purchase", "test_hub", "too_expensive")
	var zero_res: Dictionary = economy.record_expense(0, "zero", "test_hub")
	var neg_res: Dictionary = economy.record_income(-100, "neg", "test_hub")
	_assert(
		init_bal_ok and bool(inc_res["ok"]) and bool(exp_res["ok"]) and economy.get_balance_yen() == 33000
		and not bool(dup_res["ok"]) and str(dup_res["reason"]) == "DUPLICATE_TRANSACTION"
		and not bool(insuf_res["ok"]) and str(insuf_res["reason"]) == "INSUFFICIENT_FUNDS"
		and not bool(zero_res["ok"]) and not bool(neg_res["ok"])
		and economy.get_transaction_history().size() == 2,
		"EconomySystem handles initial 30,000 JPY, income/expense, duplicate tx_id, insufficient funds, and history",
		"balance=%d, history=%d, dup=%s, insuf=%s" % [economy.get_balance_yen(), economy.get_transaction_history().size(), str(dup_res["reason"]), str(insuf_res["reason"])]
	)
	# 開発用所持金操作（F10 / Shift+F10）が通常取引履歴へ混入しないこと
	var hist_before_dev_money: int = economy.get_transaction_history().size()
	world.dev_add_money() # +10,000 -> 43,000
	var bal_after_f10: int = economy.get_balance_yen()
	world.dev_set_low_money() # -> 500
	var bal_after_sf10: int = economy.get_balance_yen()
	_assert(
		bal_after_f10 == 43000 and bal_after_sf10 == 500 and economy.get_transaction_history().size() == hist_before_dev_money,
		"Dev money helpers (F10 +10,000 / Shift+F10 500) update balance cleanly without polluting tx history",
		"f10=%d, shift+f10=%d, history=%d" % [bal_after_f10, bal_after_sf10, economy.get_transaction_history().size()]
	)
	economy.reset_to_initial()

	var lane_pos: Vector3 = station.get_refuel_lane_world_position(0)
	var cond_outside: Dictionary = station.check_refuel_conditions(world.vehicle)
	_assert(
		not station.is_vehicle_in_zone(world.vehicle) and not bool(cond_outside["can_refuel"]) and str(cond_outside["reason_key"]) == "REFUEL_ERR_OUT_OF_ZONE" and not hud.is_station_prompt_visible(),
		"Gas station rejects refueling outside zone",
		"in_zone=%s, key=%s" % [str(cond_outside["in_zone"]), str(cond_outside["reason_key"])]
	)

	await _place_vehicle(world, vehicle, lane_pos, 0.0)
	await process_frame
	await process_frame
	var in_zone_ok: bool = station.is_vehicle_in_zone(world.vehicle) and hud.is_station_prompt_visible()

	await _start_engine_with_brake(vehicle)
	await _step_physics_frames(35)
	var cond_eng_on: Dictionary = station.check_refuel_conditions(world.vehicle)

	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	var cond_not_p: Dictionary = station.check_refuel_conditions(world.vehicle)
	vehicle.set_external_input(0.3, 0.0, 0.0, false)
	await _step_physics_frames(25)
	var cond_moving: Dictionary = station.check_refuel_conditions(world.vehicle)

	await _place_vehicle(world, vehicle, lane_pos, 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	vehicle.stop_engine()
	await _step_physics_frames(45)
	fuel_sys.set_fuel_l(40.0)
	var cond_full: Dictionary = station.check_refuel_conditions(world.vehicle)

	fuel_sys.set_fuel_l(20.0)
	economy.dev_set_balance_yen(0)
	var cond_no_money: Dictionary = station.check_refuel_conditions(world.vehicle)
	economy.reset_to_initial()
	var cond_ready: Dictionary = station.check_refuel_conditions(world.vehicle)
	_assert(
		in_zone_ok and not bool(cond_eng_on["can_refuel"]) and not bool(cond_not_p["can_refuel"])
		and not bool(cond_moving["can_refuel"]) and not bool(cond_full["can_refuel"])
		and not bool(cond_no_money["can_refuel"]) and str(cond_no_money["reason_key"]) == "REFUEL_ERR_INSUFFICIENT_FUNDS"
		and bool(cond_ready["can_refuel"]),
		"All 6 gas station refuel conditions (zone/stationary/P/engine OFF/not full/sufficient funds) enforced accurately",
		"in_zone=%s, no_money_key=%s, ready=%s" % [str(in_zone_ok), str(cond_no_money["reason_key"]), str(cond_ready["can_refuel"])]
	)

	# 給油メニュー開閉・給油中ロック・指定量給油 (+3.0L = 525円)・決済整合・時間重複加算防止・オートセーブ
	var completed_events: Array[Dictionary] = []
	var cancelled_events: Array[Dictionary] = []
	var ext_time_hook_calls := [0]
	station.refuel_completed.connect(func(sid: String, ftype: String, added: float, cost: float, elapsed: float) -> void:
		completed_events.append({"station_id": sid, "fuel_type": ftype, "added_l": added, "cost_yen": cost, "elapsed_sec": elapsed})
	)
	station.refuel_cancelled.connect(func(sid: String, ftype: String, added: float, cost: float, elapsed: float) -> void:
		cancelled_events.append({"station_id": sid, "fuel_type": ftype, "added_l": added, "cost_yen": cost, "elapsed_sec": elapsed})
	)
	station.time_advance_hook = func(_sid: String, _sec: float) -> void:
		ext_time_hook_calls[0] += 1

	var bal_before_3l: int = economy.get_balance_yen()
	var clock_before_refuel: float = clock.get_total_elapsed_game_seconds()
	var wall_before_refuel: int = Time.get_ticks_usec()
	save_mgr.delete_save()

	world.toggle_refuel_menu()
	var menu_opened: bool = hud.is_refuel_menu_visible()
	var started_3l: bool = station.start_refuel_amount(world.vehicle, 3.0)
	await _step_physics_frames(20)
	var locked_during: bool = vehicle.is_refueling_locked()
	var save_during_refuel: Dictionary = save_mgr.can_manual_save(world.vehicle, station)
	var pos_during_refuel: Vector3 = vehicle.global_position
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(2)
	vehicle.start_engine()
	var shift_while_refuel: bool = await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	vehicle.set_external_input(1.0, 0.0, 0.0, false)
	await _step_physics_frames(30)
	var dist_while_refuel: float = vehicle.global_position.distance_to(pos_during_refuel)
	var eng_off_during_refuel: bool = not vehicle.is_engine_running() and vehicle.get_engine_state_name() == "OFF"
	vehicle.set_external_input(0.0, 0.0, 0.0, false)

	for _i in range(120):
		await physics_frame
		if not station.is_refueling():
			break

	var wall_refuel_sec: float = float(Time.get_ticks_usec() - wall_before_refuel) / 1000000.0
	var game_refuel_sec: float = clock.get_total_elapsed_game_seconds() - clock_before_refuel
	var paid_3l: int = bal_before_3l - economy.get_balance_yen()
	var expected_3l_cost: int = FuelStation.calculate_cost_yen(float(completed_events[0]["added_l"]), 175.0) if not completed_events.is_empty() else -1
	var autosaved_after_refuel: bool = save_mgr.has_save()

	_assert(
		started_3l and locked_during and eng_off_during_refuel and not shift_while_refuel and dist_while_refuel < 0.05
		and not vehicle.is_refueling_locked() and not bool(save_during_refuel["allowed"]) and str(save_during_refuel["reason_key"]) == "SAVE_ERR_REFUELING",
		"Refueling locks engine start/shift/drive and blocks manual save, then unlocks on completion",
		"locked=%s, save_key=%s, dist=%.4fm" % [str(locked_during), str(save_during_refuel["reason_key"]), dist_while_refuel]
	)
	_assert(
		menu_opened and absf(fuel_sys.get_fuel_l() - 23.0) < 0.08 and completed_events.size() == 1
		and paid_3l == expected_3l_cost and paid_3l == 525 and autosaved_after_refuel
		and not station.enable_external_time_advance and ext_time_hook_calls[0] == 0 and (game_refuel_sec / maxf(wall_refuel_sec, 0.1)) < 5.0,
		"Specified refuel (+3.0L) settles exact 525 JPY once, triggers autosave, and avoids double clock advance",
		"fuel=%.2fL, paid=%dJPY (exp=%d), autosave=%s, ext_time_calls=%d, clk_ratio=%.2fx" % [
			fuel_sys.get_fuel_l(), paid_3l, expected_3l_cost, str(autosaved_after_refuel), ext_time_hook_calls[0], game_refuel_sec / maxf(wall_refuel_sec, 0.1)
		]
	)

	# 途中キャンセル時の決済額整合（実給油量分のみ 1 回決済）
	var fuel_before_cancel: float = fuel_sys.get_fuel_l()
	var bal_before_cancel: int = economy.get_balance_yen()
	var tx_before_cancel: int = economy.get_transaction_history().size()
	var started_cancel: bool = station.start_refuel_amount(world.vehicle, 10.0)
	await _step_physics_frames(45)
	world.handle_cancel_action()
	await _step_physics_frames(2)
	var added_before_cancel: float = fuel_sys.get_fuel_l() - fuel_before_cancel
	var paid_cancel: int = bal_before_cancel - economy.get_balance_yen()
	var exp_cancel_cost: int = FuelStation.calculate_cost_yen(added_before_cancel, 175.0)
	_assert(
		started_cancel and not station.is_refueling() and not vehicle.is_refueling_locked()
		and added_before_cancel > 0.8 and added_before_cancel < 5.0 and cancelled_events.size() == 1
		and paid_cancel == exp_cancel_cost and economy.get_transaction_history().size() == tx_before_cancel + 1,
		"Mid-refuel cancellation settles exact partial amount once, keeps fuel, and unlocks vehicle",
		"added=%.2fL, paid=%dJPY (exp=%d)" % [added_before_cancel, paid_cancel, exp_cancel_cost]
	)

	# 所持金不足時の給油可能量制限（残高 500円 → 最大 2.85L = 499円、残高 1円、負残高なし）
	fuel_sys.set_fuel_l(10.0)
	economy.dev_set_balance_yen(500)
	var max_aff_500: float = station.get_max_affordable_liters(world.vehicle)
	var started_low_funds: bool = station.start_refuel_full(world.vehicle)
	for _i in range(180):
		await physics_frame
		if not station.is_refueling():
			break
	var added_low_funds: float = fuel_sys.get_fuel_l() - 10.0
	var rem_bal_low_funds: int = economy.get_balance_yen()
	_assert(
		absf(max_aff_500 - 2.85) < 0.02 and started_low_funds and absf(added_low_funds - 2.85) < 0.05
		and rem_bal_low_funds == 1 and rem_bal_low_funds >= 0,
		"Insufficient funds caps refueling to max affordable liters (500 JPY -> 2.85L / 499 JPY, 1 JPY left)",
		"max_aff=%.2fL, added=%.2fL, remaining_bal=%dJPY" % [max_aff_500, added_low_funds, rem_bal_low_funds]
	)

	# タンク容量上限制御 & 満タン給油 & 空からの給油後再始動
	economy.reset_to_initial()
	fuel_sys.set_fuel_l(37.5)
	var started_clamp: bool = station.start_refuel_amount(world.vehicle, 20.0)
	for _i in range(150):
		await physics_frame
		if not station.is_refueling():
			break
	_assert(
		started_clamp and absf(fuel_sys.get_fuel_l() - 40.0) < 0.02 and fuel_sys.get_fuel_l() <= 40.0,
		"Specified amount refueling clamps strictly to tank capacity (40.0 L)",
		"fuel=%.3fL, missing=%.4fL" % [fuel_sys.get_fuel_l(), fuel_sys.get_missing_fuel_l()]
	)

	fuel_sys.debug_set_empty()
	var started_empty_refuel: bool = station.start_refuel_amount(world.vehicle, 2.0)
	for _i in range(120):
		await physics_frame
		if not station.is_refueling():
			break
	var fuel_after_empty_refuel: float = fuel_sys.get_fuel_l()

	fuel_sys.set_fuel_l(37.5)
	var started_full: bool = station.start_refuel_full(world.vehicle)
	for _i in range(150):
		await physics_frame
		if not station.is_refueling():
			break
	var full_tank_ok: bool = started_full and absf(fuel_sys.get_fuel_l() - 40.0) < 0.02 and fuel_sys.get_missing_fuel_l() < 0.02

	world.handle_cancel_action() # メニュー閉じる（入力ブロック解除）
	var menu_closed: bool = not hud.is_refuel_menu_visible() and not vehicle.is_input_blocked()
	await _start_engine_with_brake(vehicle)
	await _step_physics_frames(40)
	_assert(
		started_empty_refuel and fuel_after_empty_refuel >= 1.9 and full_tank_ok and menu_closed and vehicle.is_engine_running(),
		"Full tank refueling succeeds and engine restarts cleanly after refueling from empty",
		"after_empty=%.2fL, final_fuel=%.2fL, menu_closed=%s, engine=%s" % [fuel_after_empty_refuel, fuel_sys.get_fuel_l(), str(menu_closed), vehicle.get_engine_state_name()]
	)

	# =========================================================================
	# Part L: セーブ・ロード完全検証（走行中拒否・保存/復元一致・中断保護・破損/未知バージョン非上書き）
	# =========================================================================
	save_mgr.delete_save()
	# 1) 走行中は手動セーブ拒否
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -140.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	vehicle.set_external_input(0.8, 0.0, 0.0, false)
	await _step_physics_frames(45)
	var save_while_moving: Dictionary = world.perform_manual_save()
	_assert(
		not bool(save_while_moving.get("ok", false)) and str(save_while_moving.get("reason_key", "")) == "SAVE_ERR_MOVING",
		"Manual save is rejected while vehicle is moving",
		"reason=%s" % str(save_while_moving.get("reason_key", ""))
	)

	# 2) 停車中の手動セーブ → 状態改変 → ロードで完全復元＋安全状態（速度0・エンジンOFF・Pレンジ）
	await _place_vehicle(world, vehicle, Vector3(12.0, 0.25, -35.0), 90.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	economy.reset_to_initial()
	economy.record_expense(1234, "save_test", "hub_01", "test_tx", "tx_persist_01", clock.get_datetime_dict())
	var saved_balance: int = economy.get_balance_yen() # 28766
	fuel_sys.set_fuel_l(27.5)
	clock.set_date_time(2, 9, 4, 21, 15)
	vehicle.set_headlights_on(true)
	var saved_pos: Vector3 = vehicle.global_position
	var saved_odo: float = vehicle.get_odometer_m()

	var save_res1: Dictionary = world.perform_manual_save()
	# 一時ファイル書き込み中断シミュレーション → 既存本体保護
	var interrupt_res: Dictionary = save_mgr.save_game(
		save_mgr.build_save_payload({"balance_yen": 1}, {"year": 9}, {"position": {"x": 0, "y": 1, "z": 0}}),
		false,
		true
	)

	# 状態を大きく改変してからロード
	economy.dev_set_balance_yen(100)
	fuel_sys.set_fuel_l(3.0)
	clock.set_date_time(1, 1, 1, 5, 0)
	vehicle.set_headlights_on(false)
	await _place_vehicle(world, vehicle, Vector3(-40.0, 0.25, 40.0), 0.0)

	var load_res: Dictionary = world.perform_load_game()
	var immediate_zero_vel: bool = vehicle.get_speed_kmh() < 0.01 and vehicle.get_shift_position_name() == "P" and not vehicle.is_engine_running()
	await _step_physics_frames(45)
	var pos_err_after_load: float = vehicle.global_position.distance_to(saved_pos)
	var horiz_kmh_after_load: float = vehicle.get_horizontal_speed_mps() * 3.6
	var restored_ok: bool = (
		bool(save_res1["ok"]) and not bool(interrupt_res["ok"]) and bool(interrupt_res["interrupted"]) and bool(load_res["ok"])
		and immediate_zero_vel
		and economy.get_balance_yen() == saved_balance and economy.has_transaction_id("tx_persist_01")
		and absf(fuel_sys.get_fuel_l() - 27.5) < 0.05
		and clock.get_year() == 2 and clock.get_month() == 9 and clock.get_day() == 4 and clock.get_hour() == 21 and clock.get_minute() == 15
		and vehicle.is_headlights_on() and absf(vehicle.get_odometer_m() - saved_odo) < 1.0
		and pos_err_after_load < 0.8
		and vehicle.get_shift_position_name() == "P" and not vehicle.is_engine_running()
		and vehicle.is_stationary() and vehicle.get_display_speed_kmh() < 0.01 and horiz_kmh_after_load < 1.0 and vehicle.get_speed_kmh() < 1.2
		and vehicle.get_grounded_wheel_count() == 4 and day_night.is_night()
	)
	_assert(
		restored_ok,
		"Manual save, simulated write-interrupt protection, and full safe-state load restore all states accurately",
		"bal=%d, fuel=%.2fL, date=Y%dM%dD%d %s, hl=%s, pos_err=%.3fm, horiz=%.2fkm/h, disp=%.2fkm/h, gnd=%d, night=%s" % [
			economy.get_balance_yen(), fuel_sys.get_fuel_l(), clock.get_year(), clock.get_month(), clock.get_day(),
			clock.get_formatted_time(), str(vehicle.is_headlights_on()), pos_err_after_load, horiz_kmh_after_load,
			vehicle.get_display_speed_kmh(), vehicle.get_grounded_wheel_count(), str(day_night.is_night())
		]
	)

	# 3) 2回目セーブで .bak バックアップ作成確認 + 破損 JSON・未知 schema_version での非上書き保護
	var save_res2: Dictionary = world.perform_manual_save()
	var bak_ok: bool = bool(save_res2["ok"]) and bool(save_res2["backup_created"]) and save_mgr.has_backup()

	var corrupt_str: String = "{not valid json!!!"
	var cf: FileAccess = FileAccess.open(save_mgr.get_save_path(), FileAccess.WRITE)
	cf.store_string(corrupt_str)
	cf.close()
	var corrupt_load: Dictionary = save_mgr.load_game()
	var cf_r: FileAccess = FileAccess.open(save_mgr.get_save_path(), FileAccess.READ)
	var corrupt_intact: bool = (cf_r.get_as_text() == corrupt_str)
	cf_r.close()

	var future_json: String = JSON.stringify({"schema_version": 999, "game_version": "9.9.9", "saved_at_unix": 1, "economy": {}, "clock": {}, "vehicle": {}})
	var ff: FileAccess = FileAccess.open(save_mgr.get_save_path(), FileAccess.WRITE)
	ff.store_string(future_json)
	ff.close()
	var future_load: Dictionary = save_mgr.load_game()
	var ff_r: FileAccess = FileAccess.open(save_mgr.get_save_path(), FileAccess.READ)
	var future_intact: bool = (ff_r.get_as_text() == future_json)
	ff_r.close()

	_assert(
		bak_ok and not bool(corrupt_load["ok"]) and str(corrupt_load["error_code"]) == "CORRUPTED_JSON" and corrupt_intact
		and not bool(future_load["ok"]) and str(future_load["error_code"]) == "UNSUPPORTED_SCHEMA_VERSION" and future_intact,
		"SaveManager creates .bak backup and rejects corrupted JSON & unknown schema_version without overwriting files",
		"bak=%s, corrupt=%s(intact=%s), future=%s(intact=%s)" % [str(bak_ok), str(corrupt_load["error_code"]), str(corrupt_intact), str(future_load["error_code"]), str(future_intact)]
	)

	# =========================================================================
	# Part H2: 多言語切替 (JA↔EN)・設定永続化・音量 0〜100% (0% 完全無音)・詳細 HUD 切替 (F3)
	# =========================================================================
	settings_mgr.set_language("ja")
	hud.refresh_localized_texts()
	await process_frame
	await process_frame
	var ja_bal_text: String = hud.get_displayed_balance_text()
	var ja_locale: String = TranslationServer.get_locale()

	settings_mgr.set_language("en")
	hud.refresh_localized_texts()
	await process_frame
	await process_frame
	var en_bal_text: String = hud.get_displayed_balance_text()
	var en_locale: String = TranslationServer.get_locale()

	# 設定保存＆別インスタンスからの復元確認
	settings_mgr.set_volume("master", 65)
	settings_mgr.set_volume("engine", 40)
	settings_mgr.set_volume("road", 25)
	settings_mgr.set_volume("wind", 0)
	var settings_saved: bool = settings_mgr.save_settings()
	var settings_loader := SettingsManager.new()
	settings_loader.set_settings_path_override(tmp_settings_path)
	var loaded_settings: Dictionary = settings_loader.load_settings()

	# 音量 0% 完全無音検証（チャンネル別 0% & マスター 0%）
	await _start_engine_with_brake(vehicle)
	await _step_physics_frames(40)
	audio.apply_volume_settings(100, 100, 100, 100)
	await _step_physics_frames(15)
	var gain_100: float = float(audio.get_debug_state()["engine_gain"])
	audio.apply_volume_settings(100, 0, 100, 100)
	await _step_physics_frames(3)
	var gain_eng0: float = float(audio.get_debug_state()["engine_gain"])
	audio.apply_volume_settings(0, 100, 100, 100)
	await _step_physics_frames(3)
	var dbg_master0: Dictionary = audio.get_debug_state()
	audio.apply_volume_settings(80, 80, 80, 80)

	# F3 詳細 HUD 切替（通常プレイ時は非表示、F3 で ON/OFF 切替）
	var dbg_hud_init_hidden: bool = not hud.is_debug_hud_visible()
	world.toggle_debug_hud()
	var dbg_hud_on: bool = hud.is_debug_hud_visible()
	world.toggle_debug_hud()
	var dbg_hud_off: bool = not hud.is_debug_hud_visible()

	_assert(
		ja_locale.begins_with("ja") and en_locale.begins_with("en") and ja_bal_text != en_bal_text
		and settings_saved and str(loaded_settings["language"]) == "en"
		and int(loaded_settings["master_volume"]) == 65 and int(loaded_settings["engine_volume"]) == 40
		and int(loaded_settings["road_volume"]) == 25 and int(loaded_settings["wind_volume"]) == 0,
		"JA/EN language switching and SettingsManager persistence (separate from progress save) work accurately",
		"ja='%s', en='%s', loaded=%s" % [ja_bal_text, en_bal_text, str(loaded_settings)]
	)
	_assert(
		gain_100 > 0.12 and gain_eng0 == 0.0 and float(dbg_master0["engine_gain"]) == 0.0
		and float(dbg_master0["road_gain"]) == 0.0 and float(dbg_master0["wind_gain"]) == 0.0 and bool(dbg_master0["is_muted"])
		and dbg_hud_init_hidden and dbg_hud_on and dbg_hud_off,
		"Volume settings immediately mute 0% channels/master to exact 0.0 gain and F3 toggles debug HUD (hidden by default)",
		"gain100=%.3f, eng0=%.3f, master0_muted=%s, f3_init_hidden=%s, f3_toggle=%s" % [gain_100, gain_eng0, str(dbg_master0["is_muted"]), str(dbg_hud_init_hidden), str(dbg_hud_on and dbg_hud_off)]
	)

	# =========================================================================
	# Part G: ゲームパッド対応（Xbox 基準 InputMap 全15アクション・デッドゾーン・切断・デバイス切替・デバッグHUD）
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
		and _has_key_binding("headlight_toggle", KEY_L)
		and _has_joy_button_binding("headlight_toggle", JOY_BUTTON_DPAD_UP)
		and not InputMap.has_action("hud_debug_toggle")
	)
	_assert(bindings_ok, "All 16 Xbox-baseline gamepad & keyboard InputMap bindings (including L/D-Pad Up; F3 debug key removed) are configured", "all_16=%s" % str(bindings_ok))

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

	var ev_joy_btn := InputEventJoypadButton.new()
	ev_joy_btn.button_index = JOY_BUTTON_A
	ev_joy_btn.pressed = true
	inp_handler._input(ev_joy_btn)
	var dev_after_joy: String = inp_handler.get_active_input_device()

	vehicle.set_external_input(0.50, 0.25, -0.40, true)
	await _step_physics_frames(2)
	await process_frame
	await process_frame
	var dbg_state: Dictionary = vehicle.get_input_debug_state()
	var hud_dbg_text: String = hud.get_displayed_input_debug_text()

	var ev_key := InputEventKey.new()
	ev_key.physical_keycode = KEY_W
	ev_key.pressed = true
	inp_handler._input(ev_key)
	var dev_after_key: String = inp_handler.get_active_input_device()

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

	# =========================================================================
	# Part L: v0.0.7 パーキングブレーキ（トグル方式・echo防止・Pロック独立・エンジン停止保持・HUD）
	# =========================================================================
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 0.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	if not vehicle.is_engine_running():
		await _start_engine_with_brake(vehicle)
		await _step_physics_frames(35)
	vehicle.clear_external_input()
	vehicle.set_parking_brake_engaged(false)
	await _step_physics_frames(3)
	await process_frame
	var pb_init_off: bool = not vehicle.is_parking_brake_engaged() and not hud.is_parking_brake_indicator_visible() and hud.get_displayed_parking_brake_text().contains("OFF")

	# Space 押下 (echo=false) -> ON
	var ev_pb_press := InputEventKey.new()
	ev_pb_press.physical_keycode = KEY_SPACE
	ev_pb_press.pressed = true
	ev_pb_press.echo = false
	vehicle._unhandled_input(ev_pb_press)
	await _step_physics_frames(3)
	await process_frame
	var pb_after_press: bool = vehicle.is_parking_brake_engaged() and hud.is_parking_brake_indicator_visible() and hud.get_displayed_parking_brake_text().contains("ON")

	# Space 長押し (echo=true) -> 反転しないこと
	var ev_pb_echo := InputEventKey.new()
	ev_pb_echo.physical_keycode = KEY_SPACE
	ev_pb_echo.pressed = true
	ev_pb_echo.echo = true
	vehicle._unhandled_input(ev_pb_echo)
	await _step_physics_frames(2)
	var pb_after_echo: bool = vehicle.is_parking_brake_engaged()

	# エンジン停止中も ON 状態を保持
	vehicle.try_stop_engine()
	await _step_physics_frames(35)
	var pb_kept_when_eng_off: bool = not vehicle.is_engine_running() and vehicle.is_parking_brake_engaged()

	# エンジン再始動して N レンジへ移しても P ロックとは独立に ON 維持 & ブレーキ/ハイマウント不点灯 & 0km/h 維持
	await _start_engine_with_brake(vehicle)
	await _step_physics_frames(35)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.N)
	vehicle.clear_external_input()
	await _step_physics_frames(20)
	var pb_n_independent: bool = (
		not vehicle.is_parking_locked()
		and vehicle.is_parking_brake_engaged()
		and not vehicle.is_brake_light_on()
		and not vehicle.is_high_mount_stop_on()
		and not visuals.is_brake_light_lit()
		and not visuals.is_high_mount_stop_lit()
		and vehicle.is_stationary()
	)

	# D レンジでもパーキングブレーキ ON でアクセルを踏んでも停車状態を維持
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	var pb_d_pos_start: Vector3 = vehicle.global_position
	vehicle.set_external_input(0.5, 0.0, 0.0)
	await _step_physics_frames(30)
	var pb_d_hold_ok: bool = vehicle.is_parking_brake_engaged() and vehicle.global_position.distance_to(pb_d_pos_start) < 0.25 and vehicle.get_speed_kmh() < 1.0
	vehicle.clear_external_input()

	# Space 再押下 (echo=false) -> OFF
	vehicle._unhandled_input(ev_pb_press)
	await _step_physics_frames(3)
	var pb_after_second_press: bool = not vehicle.is_parking_brake_engaged()

	_assert(
		pb_init_off and pb_after_press and pb_after_echo and pb_kept_when_eng_off and pb_n_independent and pb_d_hold_ok and pb_after_second_press,
		"v0.0.7 Parking brake toggles cleanly (no echo flip), persists when engine OFF, stays independent of P, holds stationary, and does not light brake/high-mount lamps",
		"init_off=%s, on=%s, echo_kept=%s, eng_off_kept=%s, n_indep=%s, d_hold=%s, off=%s" % [
			str(pb_init_off), str(pb_after_press), str(pb_after_echo), str(pb_kept_when_eng_off), str(pb_n_independent), str(pb_d_hold_ok), str(pb_after_second_press)
		]
	)

	# パーキングブレーキ状態 (ON / OFF) のセーブ・ロード整合性（車両・入力ハンドラ・HUD・灯火非干渉）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 0.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	vehicle.clear_external_input()
	# 1) PB ON でセーブ → PB OFF へ変更 → ロードして ON 復元を確認
	vehicle.set_parking_brake_engaged(true)
	await _step_physics_frames(3)
	var save_pb_on: Dictionary = world.perform_manual_save()
	vehicle.set_parking_brake_engaged(false)
	await _step_physics_frames(3)
	var load_pb_on: Dictionary = world.perform_load_game()
	var pb_on_imm_ok: bool = (
		vehicle.is_parking_brake_engaged()
		and inp_handler.get_handbrake_state()
		and bool(vehicle.get_input_debug_state()["handbrake"])
	)
	await _step_physics_frames(5)
	await process_frame
	await process_frame
	var pb_on_restored_ok: bool = (
		bool(save_pb_on.get("ok", false)) and bool(load_pb_on.get("ok", false))
		and pb_on_imm_ok
		and vehicle.is_parking_brake_engaged() and vehicle.is_handbrake_active()
		and inp_handler.get_handbrake_state()
		and bool(vehicle.get_input_debug_state()["handbrake"])
		and hud.is_parking_brake_indicator_visible() and hud.get_displayed_parking_brake_text().contains("ON")
		and not vehicle.is_brake_light_on() and not vehicle.is_high_mount_stop_on()
	)
	# 2) PB OFF でセーブ → PB ON へ変更 → ロードして OFF 復元＋直後の Space トグル動作を確認
	vehicle.set_parking_brake_engaged(false)
	await _step_physics_frames(3)
	var save_pb_off: Dictionary = world.perform_manual_save()
	vehicle.set_parking_brake_engaged(true)
	await _step_physics_frames(3)
	var load_pb_off: Dictionary = world.perform_load_game()
	var pb_off_imm_ok: bool = (
		not vehicle.is_parking_brake_engaged()
		and not inp_handler.get_handbrake_state()
		and not bool(vehicle.get_input_debug_state()["handbrake"])
	)
	await _step_physics_frames(5)
	await process_frame
	await process_frame
	var pb_off_restored_ok: bool = (
		bool(save_pb_off.get("ok", false)) and bool(load_pb_off.get("ok", false))
		and pb_off_imm_ok
		and not vehicle.is_parking_brake_engaged() and not vehicle.is_handbrake_active()
		and not inp_handler.get_handbrake_state()
		and not bool(vehicle.get_input_debug_state()["handbrake"])
		and not hud.is_parking_brake_indicator_visible() and hud.get_displayed_parking_brake_text().contains("OFF")
	)
	# ロード直後の Space トグルが矛盾なく ON → OFF へ動作すること
	vehicle._unhandled_input(ev_pb_press)
	var pb_post_load_toggle_on: bool = vehicle.is_parking_brake_engaged() and inp_handler.get_handbrake_state()
	vehicle._unhandled_input(ev_pb_press)
	var pb_post_load_toggle_off: bool = not vehicle.is_parking_brake_engaged() and not inp_handler.get_handbrake_state()
	_assert(
		pb_on_restored_ok and pb_off_restored_ok and pb_post_load_toggle_on and pb_post_load_toggle_off,
		"v0.0.7 Parking brake ON/OFF save & load keeps vehicle, input handler, and HUD fully consistent",
		"on_restore=%s(imm=%s), off_restore=%s(imm=%s), post_toggle=%s/%s" % [
			str(pb_on_restored_ok), str(pb_on_imm_ok), str(pb_off_restored_ok), str(pb_off_imm_ok),
			str(pb_post_load_toggle_on), str(pb_post_load_toggle_off)
		]
	)

	# =========================================================================
	# Part M: v0.0.7 エンジン始動・停止インターロック
	# =========================================================================
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -140.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	var stop_ok_p: Dictionary = vehicle.try_stop_engine()
	await _step_physics_frames(35)

	# 1) P + ブレーキなし始動拒否
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	await _step_physics_frames(2)
	var start_no_brake: Dictionary = vehicle.try_start_engine()

	# 2) D/R/N でブレーキあり始動拒否
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(2)
	var start_in_d: Dictionary = vehicle.try_start_engine()
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.R)
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(2)
	var start_in_r: Dictionary = vehicle.try_start_engine()
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.N)
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(2)
	var start_in_n: Dictionary = vehicle.try_start_engine()

	# 3) 走行中始動拒否 (N レンジで惰性移動中に始動試行)
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	vehicle.linear_velocity = vehicle.get_forward_direction() * 4.0
	await _step_physics_frames(3)
	var start_moving: Dictionary = vehicle.try_start_engine()

	# 4) 停車 + P + ブレーキで始動成功
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -140.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	var start_ok_p: Dictionary = await _start_engine_with_brake(vehicle)
	await _step_physics_frames(35)

	# 5) D/R/N で停止拒否
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	var stop_in_d: Dictionary = vehicle.try_stop_engine()
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.R)
	var stop_in_r: Dictionary = vehicle.try_stop_engine()
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.N)
	var stop_in_n: Dictionary = vehicle.try_stop_engine()

	# 6) 走行中停止拒否
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	vehicle.set_external_input(0.8, 0.0, 0.0, false)
	await _step_physics_frames(45)
	var stop_moving: Dictionary = vehicle.try_stop_engine()
	vehicle.set_external_input(0.0, 0.0, 0.0, false)

	_assert(
		bool(stop_ok_p["ok"])
		and not bool(start_no_brake["ok"]) and str(start_no_brake["reason_key"]) == "FEEDBACK_ENGINE_START_NEED_BRAKE"
		and not bool(start_in_d["ok"]) and str(start_in_d["reason_key"]) == "FEEDBACK_ENGINE_START_NEED_P"
		and not bool(start_in_r["ok"]) and str(start_in_r["reason_key"]) == "FEEDBACK_ENGINE_START_NEED_P"
		and not bool(start_in_n["ok"]) and str(start_in_n["reason_key"]) == "FEEDBACK_ENGINE_START_NEED_P"
		and not bool(start_moving["ok"]) and str(start_moving["reason_key"]) == "FEEDBACK_ENGINE_START_NEED_STOP"
		and bool(start_ok_p["ok"]) and vehicle.is_engine_running(),
		"v0.0.7 Engine start interlock enforces P + foot brake + stationary with exact feedback keys",
		"no_brk=%s, D=%s, R=%s, N=%s, moving=%s, ok=%s" % [
			str(start_no_brake["reason_key"]), str(start_in_d["reason_key"]), str(start_in_r["reason_key"]),
			str(start_in_n["reason_key"]), str(start_moving["reason_key"]), str(start_ok_p["ok"])
		]
	)
	_assert(
		not bool(stop_in_d["ok"]) and str(stop_in_d["reason_key"]) == "FEEDBACK_ENGINE_STOP_NEED_P"
		and not bool(stop_in_r["ok"]) and str(stop_in_r["reason_key"]) == "FEEDBACK_ENGINE_STOP_NEED_P"
		and not bool(stop_in_n["ok"]) and str(stop_in_n["reason_key"]) == "FEEDBACK_ENGINE_STOP_NEED_P"
		and not bool(stop_moving["ok"]) and str(stop_moving["reason_key"]) == "FEEDBACK_ENGINE_STOP_NEED_STOP"
		and vehicle.is_engine_running(),
		"v0.0.7 Engine stop interlock enforces P + stationary with exact feedback keys",
		"D=%s, R=%s, N=%s, moving=%s" % [
			str(stop_in_d["reason_key"]), str(stop_in_r["reason_key"]), str(stop_in_n["reason_key"]), str(stop_moving["reason_key"])
		]
	)

	# =========================================================================
	# Part N: v0.0.7 道路復帰リセット機能（道路判定・安全地点記録・草地非記録・横転水平復帰・再走行・未記録時初期スポーン）
	# =========================================================================
	var wb: TestWorldBuilder = vehicle.get_world_builder()
	var on_road_main: bool = wb != null and wb.is_on_road(Vector3(0.0, 0.0, -50.0))
	var off_road_grass: bool = wb != null and not wb.is_on_road(Vector3(35.0, 0.0, 35.0))

	# 1) 道路上走行で安全地点記録
	vehicle.clear_safe_road_checkpoint()
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -80.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	vehicle.set_external_input(0.55, 0.0, 0.0, false)
	await _step_physics_frames(90)
	var cp_recorded: bool = vehicle.has_safe_road_checkpoint()
	var cp_transform_road: Transform3D = vehicle.get_last_safe_road_transform()
	vehicle.set_external_input(0.0, 0.0, 0.0, false)

	# 2) 道路外（草地）走行では安全地点が上書きされないこと
	await _place_vehicle(world, vehicle, Vector3(35.0, 0.25, 35.0), 30.0)
	vehicle.set_external_input(0.45, 0.0, 0.0, false)
	await _step_physics_frames(45)
	var cp_unchanged_offroad: bool = vehicle.get_last_safe_road_transform().origin.distance_to(cp_transform_road.origin) < 0.05
	vehicle.set_external_input(0.0, 0.0, 0.0, false)

	# 3) 道路外＋横転状態（roll 120°）から復帰 → 安全地点・水平・進行方向一致・速度0・P・PB ON・燃料/所持金/ゲーム内時刻非巻き戻し・埋没なし
	clock.set_date_time(2, 10, 5, 14, 35)
	var clock_before_rec_sec: float = clock.get_total_elapsed_game_seconds()
	var clock_before_rec_y: int = clock.get_year()
	var clock_before_rec_m: int = clock.get_month()
	var clock_before_rec_d: int = clock.get_day()
	var clock_before_rec_h: int = clock.get_hour()
	var clock_before_rec_min: int = clock.get_minute()
	fuel_sys.set_fuel_l(22.22)
	economy.dev_set_balance_yen(19800)
	var rolled_basis := Basis.from_euler(Vector3(0.0, deg_to_rad(60.0), deg_to_rad(120.0)))
	# Phase 9-D 最終補修: 近隣（60 m）に道路が無い草地で横転 → 最後の安全地点へ復帰（近くに道路があれば最寄り道路が優先）
	vehicle.global_transform = Transform3D(rolled_basis, Vector3(-150.0, 1.2, -150.0))
	vehicle.linear_velocity = Vector3(5.0, 0.0, 3.0)
	vehicle.angular_velocity = Vector3(1.0, 1.0, 2.0)
	await _step_physics_frames(3)
	var clock_pre_reset_sec: float = clock.get_total_elapsed_game_seconds()

	world.reset_player_vehicle()
	var clock_imm_after_reset_sec: float = clock.get_total_elapsed_game_seconds()
	var rec_fb_key: String = vehicle.get_shift_feedback_key()
	var rec_imm_vel: bool = vehicle.linear_velocity.length() < 0.01 and vehicle.angular_velocity.length() < 0.01
	var rec_res: Dictionary = await _monitor_physics_frames(vehicle, 35)
	var clock_after_rec_sec: float = clock.get_total_elapsed_game_seconds()
	var clock_not_rewound_road: bool = (
		clock_imm_after_reset_sec >= clock_pre_reset_sec
		and clock_after_rec_sec >= clock_imm_after_reset_sec
		and clock_after_rec_sec >= clock_before_rec_sec
		and clock.get_year() == clock_before_rec_y
		and clock.get_month() == clock_before_rec_m
		and clock.get_day() == clock_before_rec_d
		and (clock.get_hour() > clock_before_rec_h or (clock.get_hour() == clock_before_rec_h and clock.get_minute() >= clock_before_rec_min))
	)
	var rec_dist_to_cp: float = Vector2(vehicle.global_position.x - cp_transform_road.origin.x, vehicle.global_position.z - cp_transform_road.origin.z).length()
	var rec_fwd_dot: float = vehicle.get_forward_direction().dot(cp_transform_road.basis.z.normalized())
	var rec_ok: bool = (
		on_road_main and off_road_grass and cp_recorded and cp_unchanged_offroad
		and rec_fb_key == "FEEDBACK_ROAD_RECOVERY_DONE" and rec_imm_vel
		and rec_dist_to_cp < 1.5 and rec_fwd_dot > 0.95
		and not rec_res["rolled_over"] and rec_res["max_abs_roll_deg"] < 5.0
		and rec_res["end_grounded_wheels"] == 4 and vehicle.global_position.y > -0.1
		and vehicle.get_shift_position_name() == "P" and vehicle.is_parking_brake_engaged()
		and absf(fuel_sys.get_fuel_l() - 22.22) < 0.15 and economy.get_balance_yen() == 19800
	)
	_assert(
		rec_ok,
		"v0.0.7 Road recovery restores last safe road checkpoint upright/aligned with P + parking brake ON without restoring fuel/balance",
		"on_road=%s, off_road=%s, cp=%s, key=%s, dist=%.2fm, fwd_dot=%.3f, gnd=%d, shift=%s, pb=%s" % [
			str(on_road_main), str(off_road_grass), str(cp_recorded and cp_unchanged_offroad), rec_fb_key,
			rec_dist_to_cp, rec_fwd_dot, rec_res["end_grounded_wheels"], vehicle.get_shift_position_name(), str(vehicle.is_parking_brake_engaged())
		]
	)

	# 4) 復帰後の再走行可能 + 5) 逆向き走行時の進行方向整合 + 6) 安全地点未記録時の初期スポーン代替
	vehicle.set_parking_brake_engaged(false)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	var pos_after_rec: Vector3 = vehicle.global_position
	vehicle.set_external_input(0.6, 0.0, 0.0, false)
	await _step_physics_frames(120)
	var redrive_dist: float = vehicle.global_position.distance_to(pos_after_rec)
	var redrive_speed: float = vehicle.get_speed_kmh()
	vehicle.set_external_input(0.0, 0.0, 0.0, false)

	# 逆向き（南向き yaw=180°）で道路走行して記録 → 復帰後も南向き(-Z)へ整合
	vehicle.clear_safe_road_checkpoint()
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 20.0), 180.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	vehicle.set_external_input(0.55, 0.0, 0.0, false)
	await _step_physics_frames(75)
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	await _place_vehicle(world, vehicle, Vector3(-150.0, 0.25, -150.0), 45.0)
	world.reset_player_vehicle()
	await _step_physics_frames(15)
	var south_rec_dot: float = vehicle.get_forward_direction().dot(Vector3(0.0, 0.0, -1.0))

	vehicle.clear_safe_road_checkpoint()
	await _place_vehicle(world, vehicle, Vector3(-150.0, 0.25, -150.0), 45.0)
	vehicle.clear_safe_road_checkpoint()
	var clock_pre_spawn_reset_sec: float = clock.get_total_elapsed_game_seconds()
	world.reset_player_vehicle()
	var clock_after_spawn_reset_sec: float = clock.get_total_elapsed_game_seconds()
	var spawn_fb_key: String = vehicle.get_shift_feedback_key()
	await _step_physics_frames(20)
	var clock_not_rewound_spawn: bool = clock_after_spawn_reset_sec >= clock_pre_spawn_reset_sec and clock.get_total_elapsed_game_seconds() >= clock_after_spawn_reset_sec
	var spawn_fallback_ok: bool = (
		spawn_fb_key == "FEEDBACK_SPAWN_RESET_DONE"
		and vehicle.global_position.distance_to(Vector3(0.0, 0.15, 0.0)) < 1.0
		and vehicle.get_shift_position_name() == "P"
		and vehicle.is_parking_brake_engaged()
	)
	_assert(
		clock_not_rewound_road and clock_not_rewound_spawn,
		"v0.0.7 Road recovery and spawn reset never rewind in-game clock (date/time/elapsed seconds)",
		"road_clk=%.2f->%.2f->%.2f (%d/%d/%d %02d:%02d), spawn_clk=%.2f->%.2f" % [
			clock_pre_reset_sec, clock_imm_after_reset_sec, clock_after_rec_sec,
			clock.get_year(), clock.get_month(), clock.get_day(), clock.get_hour(), clock.get_minute(),
			clock_pre_spawn_reset_sec, clock_after_spawn_reset_sec
		]
	)
	_assert(
		redrive_dist > 3.0 and redrive_speed > 10.0 and south_rec_dot > 0.95 and spawn_fallback_ok,
		"v0.0.7 Vehicle can resume driving after recovery, aligns reverse travel heading, and falls back to initial spawn when no checkpoint exists",
		"redrive=%.2fm(%.1fkm/h), south_dot=%.3f, spawn_key=%s, pos=%s" % [redrive_dist, redrive_speed, south_rec_dot, spawn_fb_key, str(vehicle.global_position)]
	)

	# =========================================================================
	# Part O: v0.0.7 灯火類拡張 & VehicleLightProfile & 新規 InputMap 3 アクション
	# =========================================================================
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 0.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	vehicle.set_headlights_on(false)
	vehicle.clear_blinkers()
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	await _step_physics_frames(3)

	# 1) テール・ブレーキ・ハイマウントストップランプ ON/OFF
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(3)
	var brk_and_hm_on: bool = vehicle.is_brake_light_on() and vehicle.is_high_mount_stop_on() and visuals.is_brake_light_lit() and visuals.is_high_mount_stop_lit() and visuals.has_high_mount_stop_lamp()

	# 2) VehicleLightProfile で has_high_mount_stop_lamp = false の場合に非生成（VehicleVisuals新規構築）& 非点灯（Controller）
	var orig_profile: VehicleLightProfile = visuals.get_light_profile()
	var no_hm_profile: VehicleLightProfile = orig_profile.duplicate() as VehicleLightProfile
	no_hm_profile.has_high_mount_stop_lamp = false
	vehicle.set_light_profile(no_hm_profile)
	await _step_physics_frames(3)
	var no_hm_ctrl_ok: bool = not vehicle.is_high_mount_stop_on() and not visuals.is_high_mount_stop_lit() and vehicle.is_brake_light_on()
	var test_visuals_no_hm := VehicleVisuals.new()
	root.add_child(test_visuals_no_hm)
	var empty_wheels: Array[VehicleWheel3D] = []
	test_visuals_no_hm.setup_visuals(null, empty_wheels, 0.31, no_hm_profile)
	test_visuals_no_hm.apply_light_state(vehicle.get_light_state(), 0.0)
	var no_hm_mesh_ok: bool = (
		not test_visuals_no_hm.has_high_mount_stop_lamp()
		and test_visuals_no_hm.get_node_or_null("HighMountStopLamp") == null
		and not test_visuals_no_hm.is_high_mount_stop_lit()
		and test_visuals_no_hm.is_brake_light_lit()
	)
	test_visuals_no_hm.queue_free()
	var no_hm_ok: bool = no_hm_ctrl_ok and no_hm_mesh_ok
	# 元プロファイルへ復帰
	vehicle.set_light_profile(orig_profile)
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	await _step_physics_frames(3)

	# 3) 左右ウインカー（独立点滅・反対側切替・同方向消灯）& ハザード（左右同時点滅・解除・HUD）
	vehicle.toggle_left_blinker()
	await _step_physics_frames(2)
	var left_on_lit: bool = vehicle.is_left_blinker_active() and not vehicle.is_right_blinker_active() and vehicle.is_left_blinker_lit() and visuals.is_left_blinker_lit() and not visuals.is_right_blinker_lit()
	await _step_physics_frames(26) # ~0.43s (0.75s 周期の消灯位相)
	var left_off_phase: bool = vehicle.is_left_blinker_active() and not vehicle.is_left_blinker_lit()
	# 反対側切替
	vehicle.toggle_right_blinker()
	await _step_physics_frames(2)
	var switch_to_right: bool = not vehicle.is_left_blinker_active() and vehicle.is_right_blinker_active() and visuals.is_right_blinker_lit()
	# 同方向で消灯
	vehicle.toggle_right_blinker()
	await _step_physics_frames(2)
	var right_cleared: bool = not vehicle.is_right_blinker_active() and not visuals.is_right_blinker_lit()

	# ハザード ON/点滅位相/OFF + HUD 表示 + _unhandled_input echo 防止
	vehicle.toggle_hazard()
	await _step_physics_frames(2)
	await process_frame
	var haz_on: bool = vehicle.is_hazard_active() and visuals.is_left_blinker_lit() and visuals.is_right_blinker_lit() and hud.get_displayed_blinker_text() != ""
	await _step_physics_frames(26) # ~0.43s (0.75s 周期の消灯位相)
	var haz_blink_off_phase: bool = vehicle.is_hazard_active() and not visuals.is_left_blinker_lit() and not visuals.is_right_blinker_lit()
	vehicle.toggle_hazard()
	await _step_physics_frames(2)
	var haz_off: bool = not vehicle.is_hazard_active() and not visuals.is_left_blinker_lit() and not visuals.is_right_blinker_lit()

	# Z キー入力 + echo=true 非反転確認
	var ev_blk_z := InputEventKey.new()
	ev_blk_z.physical_keycode = KEY_Z
	ev_blk_z.pressed = true
	ev_blk_z.echo = false
	vehicle._unhandled_input(ev_blk_z)
	var z_on_ok: bool = vehicle.is_left_blinker_active()
	var ev_blk_z_echo := InputEventKey.new()
	ev_blk_z_echo.physical_keycode = KEY_Z
	ev_blk_z_echo.pressed = true
	ev_blk_z_echo.echo = true
	vehicle._unhandled_input(ev_blk_z_echo)
	var z_echo_ok: bool = vehicle.is_left_blinker_active()
	vehicle.clear_blinkers()

	# 4) 複数条件同時成立（HL+ブレーキ、ブレーキ+左ウインカー、ハザード+ブレーキ、R+ブレーキ）
	vehicle.set_headlights_on(true)
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(2)
	var combo_hl_brk: bool = visuals.is_headlights_lit() and visuals.is_tail_lights_lit() and visuals.is_brake_light_lit() and visuals.is_high_mount_stop_lit()

	vehicle.toggle_left_blinker()
	await _step_physics_frames(2)
	var combo_brk_left: bool = visuals.is_brake_light_lit() and visuals.is_high_mount_stop_lit() and visuals.is_left_blinker_lit() and not visuals.is_right_blinker_lit()

	vehicle.toggle_hazard()
	await _step_physics_frames(2)
	var combo_haz_brk: bool = visuals.is_brake_light_lit() and visuals.is_high_mount_stop_lit() and visuals.is_left_blinker_lit() and visuals.is_right_blinker_lit()

	vehicle.clear_blinkers()
	vehicle.set_headlights_on(false)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.R)
	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await _step_physics_frames(2)
	var combo_r_brk: bool = vehicle.is_reverse_light_on() and visuals.is_reverse_light_lit() and vehicle.is_brake_light_on() and visuals.is_brake_light_lit() and visuals.is_high_mount_stop_lit()
	vehicle.set_external_input(0.0, 0.0, 0.0, false)

	var v7_bindings_ok: bool = (
		_has_key_binding("blinker_left", KEY_Z) and _has_joy_button_binding("blinker_left", JOY_BUTTON_DPAD_LEFT)
		and _has_key_binding("blinker_right", KEY_X) and _has_joy_button_binding("blinker_right", JOY_BUTTON_DPAD_RIGHT)
		and _has_key_binding("hazard_toggle", KEY_H) and _has_joy_button_binding("hazard_toggle", JOY_BUTTON_DPAD_DOWN)
	)

	_assert(
		brk_and_hm_on and no_hm_ok and left_on_lit and left_off_phase and switch_to_right and right_cleared and haz_on and haz_blink_off_phase and haz_off and z_on_ok and z_echo_ok,
		"v0.0.7 Lighting system (high-mount stop lamp + profile toggle, independent L/R blinkers, hazard blink/clear, echo guard, HUD) works accurately",
		"hm=%s, no_hm=%s, left_blink=%s/%s, sw_r=%s, clr=%s, haz=%s/%s/%s, z_echo=%s" % [
			str(brk_and_hm_on), str(no_hm_ok), str(left_on_lit), str(left_off_phase), str(switch_to_right), str(right_cleared), str(haz_on), str(haz_blink_off_phase), str(haz_off), str(z_on_ok and z_echo_ok)
		]
	)
	_assert(
		combo_hl_brk and combo_brk_left and combo_haz_brk and combo_r_brk and v7_bindings_ok,
		"v0.0.7 Simultaneous lamp combinations (HL+Brk, Brk+Left, Hazard+Brk, R+Brk) and Z/X/H + D-Pad InputMap bindings work",
		"hl+brk=%s, brk+L=%s, haz+brk=%s, R+brk=%s, bindings=%s" % [
			str(combo_hl_brk), str(combo_brk_left), str(combo_haz_brk), str(combo_r_brk), str(v7_bindings_ok)
		]
	)

	# =========================================================================
	# Part P: v0.0.7 キーボードアクセル改善・ゲームパッド非上書き・既存物理パラメータ非変更
	# =========================================================================
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -210.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	vehicle.clear_external_input()
	vehicle.set_keyboard_throttle_test_override(true, true)

	var kb_t_017: float = 0.0
	var kb_t_050: float = 0.0
	var kb_t_200: float = 0.0
	var kb_t_500: float = 0.0
	var kb_t_800: float = 0.0
	var kb_spd_2s: float = 0.0
	var kb_spd_5s: float = 0.0
	var kb_spd_6s: float = 0.0
	var kb_spd_8s: float = 0.0
	var kb_peak_rpm: float = 0.0
	var kb_end_rpm: float = 0.0
	var kb_max_gear: int = 1
	var kb_downshifts: int = 0
	var kb_prev_gear: int = 1
	var kb_prev_rpm: float = vehicle.get_engine_rpm()
	var kb_prev_spd: float = vehicle.get_speed_kmh()
	var kb_shift_12_spd: float = -1.0
	var kb_shift_12_rpm: float = -1.0
	var kb_shift_12_sec: float = -1.0
	var kb_shift_23_spd: float = -1.0
	var kb_shift_23_rpm: float = -1.0
	var kb_shift_23_sec: float = -1.0
	var kb_shift_34_spd: float = -1.0
	var kb_shift_34_rpm: float = -1.0
	var kb_shift_34_sec: float = -1.0

	for f in range(1, 481): # 8.0s
		await physics_frame
		var cur_t: float = inp_handler.get_keyboard_throttle_value()
		var cur_g: int = vehicle.get_current_gear()
		var cur_s: float = vehicle.get_speed_kmh()
		var cur_rpm: float = vehicle.get_engine_rpm()
		if cur_rpm > kb_peak_rpm:
			kb_peak_rpm = cur_rpm
		if f == 10:
			kb_t_017 = cur_t
		elif f == 30:
			kb_t_050 = cur_t
		elif f == 120:
			kb_t_200 = cur_t
			kb_spd_2s = cur_s
		elif f == 300:
			kb_t_500 = cur_t
			kb_spd_5s = cur_s
		elif f == 360:
			kb_spd_6s = cur_s
		elif f == 480:
			kb_t_800 = cur_t
			kb_spd_8s = cur_s
		if cur_g > kb_max_gear:
			kb_max_gear = cur_g
		if cur_g > kb_prev_gear:
			if kb_prev_gear == 1 and cur_g == 2 and kb_shift_12_spd < 0.0:
				kb_shift_12_spd = kb_prev_spd
				kb_shift_12_rpm = kb_prev_rpm
				kb_shift_12_sec = float(f) / 60.0
			elif kb_prev_gear == 2 and cur_g == 3 and kb_shift_23_spd < 0.0:
				kb_shift_23_spd = kb_prev_spd
				kb_shift_23_rpm = kb_prev_rpm
				kb_shift_23_sec = float(f) / 60.0
			elif kb_prev_gear == 3 and cur_g == 4 and kb_shift_34_spd < 0.0:
				kb_shift_34_spd = kb_prev_spd
				kb_shift_34_rpm = kb_prev_rpm
				kb_shift_34_sec = float(f) / 60.0
		elif cur_g < kb_prev_gear:
			kb_downshifts += 1
		kb_prev_gear = cur_g
		kb_prev_rpm = cur_rpm
		kb_prev_spd = cur_s
		kb_end_rpm = cur_rpm

	var kb_accel_0_2s: float = (kb_spd_2s / 3.6) / 2.0
	print("[BENCH] Keyboard(W)  | 2s=%.1fkm/h (%.2fm/s2) | 6s=%.1f | 8s=%.1f | peak=%.0frpm end=%.0frpm | 1->2=%.1f@%.0frpm(%.2fs) | 2->3=%.1f@%.0frpm(%.2fs) | 3->4=%.1f@%.0frpm(%.2fs) | max=D%d ds=%d | thr[0.17s=%.3f,0.5s=%.3f,2s=%.3f,5s=%.3f,8s=%.3f]" % [
		kb_spd_2s, kb_accel_0_2s, kb_spd_6s, kb_spd_8s, kb_peak_rpm, kb_end_rpm,
		kb_shift_12_spd, kb_shift_12_rpm, kb_shift_12_sec, kb_shift_23_spd, kb_shift_23_rpm, kb_shift_23_sec,
		kb_shift_34_spd, kb_shift_34_rpm, kb_shift_34_sec, kb_max_gear, kb_downshifts,
		kb_t_017, kb_t_050, kb_t_200, kb_t_500, kb_t_800
	])

	# 離したときの戻り（0.25s = 15 frames で 0.0）
	vehicle.set_keyboard_throttle_test_override(true, false)
	await _step_physics_frames(15)
	var kb_t_released: float = inp_handler.get_keyboard_throttle_value()
	vehicle.set_keyboard_throttle_test_override(false, false)

	# ゲームパッドアナログ入力（external input）がキーボード補正で上書きされないこと
	vehicle.set_external_input(0.33, 0.0, 0.0, false)
	await _step_physics_frames(3)
	var gp_33: float = float(vehicle.get_input_debug_state()["throttle"])
	vehicle.set_external_input(0.95, 0.0, 0.0, false)
	await _step_physics_frames(3)
	var gp_95: float = float(vehicle.get_input_debug_state()["throttle"])
	vehicle.clear_external_input()

	_assert(
		kb_t_017 > 0.10 and kb_t_017 < 0.45
		and kb_t_050 >= 0.50 and kb_t_050 <= 0.72
		and kb_t_200 >= 0.55 and kb_t_200 <= 0.72
		and kb_max_gear >= 3 and kb_downshifts == 0
		and kb_t_released < 0.01
		and absf(gp_33 - 0.33) < 0.01 and absf(gp_95 - 0.95) < 0.01,
		"v0.0.7 Keyboard throttle ramps smoothly in 55-70% band with natural AT shifts, releases cleanly, and never overwrites gamepad analog input",
		"kb=[0.17s:%.3f, 0.5s:%.3f, 2s:%.3f(%.1fkm/h), 5s:%.3f(%.1fkm/h), rel:%.3f], 1->2=%.1f, 2->3=%.1f, max_g=D%d, gp=[%.2f, %.2f]" % [
			kb_t_017, kb_t_050, kb_t_200, kb_spd_2s, kb_t_500, kb_spd_5s, kb_t_released, kb_shift_12_spd, kb_shift_23_spd, kb_max_gear, gp_33, gp_95
		]
	)

	# 既存物理パラメータ（v0.0.6 と完全一致・非変更：車重/出力/トルク/ギア比/タイヤグリップ/空気抵抗/サスペンション）確認
	var sp: VehicleSpecs = vehicle.specs
	var w_fl: VehicleWheel3D = vehicle.get_node_or_null("WheelFL") as VehicleWheel3D
	var w_fr: VehicleWheel3D = vehicle.get_node_or_null("WheelFR") as VehicleWheel3D
	var w_rl: VehicleWheel3D = vehicle.get_node_or_null("WheelRL") as VehicleWheel3D
	var w_rr: VehicleWheel3D = vehicle.get_node_or_null("WheelRR") as VehicleWheel3D
	var wheels_unchanged: bool = (
		w_fl != null and w_fr != null and w_rl != null and w_rr != null
		and is_equal_approx(w_fl.wheel_friction_slip, 1.75) and is_equal_approx(w_fr.wheel_friction_slip, 1.75)
		and is_equal_approx(w_rl.wheel_friction_slip, 1.9) and is_equal_approx(w_rr.wheel_friction_slip, 1.9)
		and is_equal_approx(w_fl.suspension_stiffness, 70.0) and is_equal_approx(w_rl.suspension_stiffness, 70.0)
		and is_equal_approx(w_fl.suspension_travel, 0.16) and is_equal_approx(w_rl.suspension_travel, 0.16)
		and is_equal_approx(w_fl.damping_compression, 5.0) and is_equal_approx(w_rl.damping_compression, 5.0)
		and is_equal_approx(w_fl.damping_relaxation, 5.8) and is_equal_approx(w_rl.damping_relaxation, 5.8)
		and is_equal_approx(w_fl.wheel_roll_influence, 0.12) and is_equal_approx(w_rl.wheel_roll_influence, 0.12)
	)
	var phys_unchanged: bool = (
		is_equal_approx(sp.mass_kg, 1050.0)
		and is_equal_approx(vehicle.mass, 1050.0)
		and vehicle.center_of_mass_mode == RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
		and vehicle.center_of_mass.is_equal_approx(Vector3(0.0, 0.14, 0.2))
		and is_equal_approx(sp.max_power_kw, 74.0)
		and is_equal_approx(sp.max_torque_nm, 136.0)
		and sp.at_gear_ratios.size() == 4
		and is_equal_approx(sp.at_gear_ratios[0], 3.45)
		and is_equal_approx(sp.at_gear_ratios[1], 2.02)
		and is_equal_approx(sp.at_gear_ratios[2], 1.36)
		and is_equal_approx(sp.at_gear_ratios[3], 0.94)
		and is_equal_approx(sp.reverse_gear_ratio, 3.15)
		and is_equal_approx(sp.final_drive_ratio, 4.1)
		and is_equal_approx(sp.drivetrain_force_scale, 0.5)
		and is_equal_approx(sp.engine_brake_force_scale, 0.17)
		and is_equal_approx(sp.aero_drag_coeff, 0.35)
		and is_equal_approx(sp.rolling_linear_damp, 0.018)
		and is_equal_approx(sp.anti_roll_stiffness, 2800.0)
		and is_equal_approx(sp.anti_roll_damping, 900.0)
		and wheels_unchanged
	)
	_assert(
		phys_unchanged,
		"v0.0.7 Existing vehicle physics parameters (mass, CoM, power, torque, gear ratios, drivetrain scale, tire grip, aero/rolling drag, suspension, anti-roll) remain unchanged from v0.0.6",
		"mass=%.0f, com=%s, power=%.0fkW, torque=%.0fNm, grip=%.2f/%.2f, susp=%.1f, eb=%.2f, aero=%.2f, roll_damp=%.3f" % [
			sp.mass_kg, str(vehicle.center_of_mass), sp.max_power_kw, sp.max_torque_nm,
			w_fl.wheel_friction_slip if w_fl != null else -1.0, w_rl.wheel_friction_slip if w_rl != null else -1.0,
			w_fl.suspension_stiffness if w_fl != null else -1.0, sp.engine_brake_force_scale, sp.aero_drag_coeff, sp.rolling_linear_damp
		]
	)

	# v0.0.7 HUD 表示確認（日英両対応: パーキングブレーキ ON/OFF、ウインカー/ハザード、動的ライト 2 灯維持）
	settings_mgr.set_language("ja")
	vehicle.set_parking_brake_engaged(true)
	vehicle.toggle_left_blinker()
	hud.refresh_localized_texts()
	await _step_physics_frames(2)
	await process_frame
	var ja_pb_on: String = hud.get_displayed_parking_brake_text()
	var ja_blk_l: String = hud.get_displayed_blinker_text()

	settings_mgr.set_language("en")
	vehicle.set_parking_brake_engaged(false)
	vehicle.toggle_hazard()
	hud.refresh_localized_texts()
	await _step_physics_frames(2)
	await process_frame
	var en_pb_off: String = hud.get_displayed_parking_brake_text()
	var en_blk_haz: String = hud.get_displayed_blinker_text()
	vehicle.clear_blinkers()
	settings_mgr.set_language("ja")
	hud.refresh_localized_texts()
	var spot_count: int = visuals.get_headlight_spot_lights().size()
	_assert(
		ja_pb_on.contains("ON") and ja_blk_l.contains("◀")
		and en_pb_off.contains("OFF") and en_blk_haz.contains("HAZARD")
		and spot_count == 2,
		"v0.0.7 HUD displays localized parking brake ON/OFF & blinker/hazard indicators and keeps exactly 2 headlight SpotLight3D",
		"ja_pb='%s', ja_blk='%s', en_pb='%s', en_blk='%s', spots=%d" % [ja_pb_on, ja_blk_l, en_pb_off, en_blk_haz, spot_count]
	)

	# =========================================================================
	# Part Q: v0.0.7 リリース前修正 — 道路復帰リセット（不具合 A）・F3 デバッグ・F4 可視化
	# =========================================================================
	# Q1: 全道路タイプ判定・拡張メタデータ・道路端マージン・F4 可視化・F3 道路デバッグ表示
	var q_straight: Dictionary = wb.query_road_surface(Vector3(0.0, 0.0, 20.0), Vector3(0.0, 0.0, 1.0))
	var q_inter: Dictionary = wb.query_road_surface(Vector3(0.0, 0.0, 80.0), Vector3(0.0, 0.0, 1.0))
	var q_curve: Dictionary = wb.query_road_surface(Vector3(91.2, 0.0, 71.2), Vector3(-0.7, 0.0, 0.7))
	var q_slope: Dictionary = wb.query_road_surface(Vector3(-68.0, 2.25, -12.5), Vector3(0.0, 0.0, 1.0))
	var q_gs_app: Dictionary = wb.query_road_surface(Vector3(8.0, 0.0, 60.0))
	var q_edge: Dictionary = wb.query_road_surface(Vector3(4.8, 0.0, 20.0), Vector3(0.0, 0.0, 1.0))
	var q_grass: Dictionary = wb.query_road_surface(Vector3(35.0, 0.0, 35.0))
	var meta_ok: bool = (
		bool(q_straight["on_road"]) and str(q_straight.get("road_type", "")) != ""
		and str(q_straight.get("surface_type", "")) == "asphalt"
		and int(q_straight.get("speed_limit_kmh", 0)) > 0
		and int(q_straight.get("lane_count", 0)) == 2
		and bool(q_inter["on_road"]) and bool(q_curve["on_road"])
		and bool(q_slope["on_road"]) and bool(q_gs_app["on_road"])
		and bool(q_edge["on_road"]) and float(q_edge.get("lateral_margin_m", 9.9)) < 1.1
		and not bool(q_grass["on_road"])
	)
	# F4 道路可視化オーバーレイトグル（初期非表示・ON/OFF）& F3 道路デバッグ表示（通常非表示）
	var f4_init_off: bool = not wb.is_road_debug_overlay_visible()
	var f4_toggled_on: bool = world.toggle_road_debug_overlay() and wb.is_road_debug_overlay_visible()
	var f4_toggled_off: bool = (not world.toggle_road_debug_overlay()) and (not wb.is_road_debug_overlay_visible())
	var f3_hidden_normal: bool = not hud.is_debug_hud_visible()
	world.toggle_debug_hud()
	await process_frame
	await process_frame
	var f3_road_text: String = hud.get_displayed_road_debug_text()
	var f3_road_ok: bool = hud.is_debug_hud_visible() and f3_road_text != "" and not f3_road_text.contains("F4")
	world.toggle_debug_hud()
	var f3_back_hidden: bool = not hud.is_debug_hud_visible()
	_assert(
		meta_ok and f4_init_off and f4_toggled_on and f4_toggled_off and f3_hidden_normal and f3_road_ok and f3_back_hidden,
		"v0.0.7-fix Road metadata (straight/intersection/curve/slope/GS approach/edge/grass), F4 overlay toggle, and F3 road debug HUD work accurately",
		"segs=%d, meta=%s, f4=%s/%s/%s, f3_text_len=%d" % [
			wb.get_road_segment_count(), str(meta_ok), str(f4_init_off), str(f4_toggled_on), str(f4_toggled_off), f3_road_text.length()
		]
	)

	# Q2: PhysicsServer3D 即時同期・左側車線復帰（反対車線防止）・連続リセット・走行距離/燃料/所持金/時刻不変
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -90.0), 0.0)
	if not vehicle.is_engine_running():
		await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
		await _start_engine_with_brake(vehicle)
		await _step_physics_frames(40)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	vehicle.clear_safe_road_checkpoint()
	vehicle.set_external_input(0.6, 0.0, 0.0, false)
	await _step_physics_frames(90)
	var left_lane_cp: Vector3 = vehicle.get_last_safe_road_transform().origin
	# 道路端（x=4.6m、内側マージン < 1.1m）での上書き拒否確認
	vehicle.global_transform = Transform3D(Basis.IDENTITY, Vector3(4.6, 0.25, -40.0))
	vehicle.linear_velocity = Vector3(0.0, 0.0, 5.0)
	await _step_physics_frames(5)
	var edge_not_overwritten: bool = vehicle.get_last_safe_road_transform().origin.distance_to(left_lane_cp) < 0.05
	# 草地へ移動して KEY_R で復帰 → Node/PhysicsServer3D 即時一致・30f 後も道路上・左側車線 (+X)・走行距離/燃料/所持金/時刻保持
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	vehicle.global_transform = Transform3D(Basis.IDENTITY, Vector3(32.0, 0.25, -25.0))
	vehicle.linear_velocity = Vector3(8.0, 0.0, 3.0)
	if vehicle.get_rid().is_valid():
		PhysicsServer3D.body_set_state(vehicle.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, vehicle.global_transform)
		PhysicsServer3D.body_set_state(vehicle.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, vehicle.linear_velocity)
	await _step_physics_frames(5)
	var fuel_before_q2: float = fuel_sys.get_fuel_l()
	var bal_before_q2: int = economy.get_balance_yen()
	var clk_before_q2: float = clock.get_total_elapsed_game_seconds()

	await _send_key_press(KEY_R)
	var trip_after_r1_imm: float = vehicle.get_trip_m()
	var odo_after_r1_imm: float = vehicle.get_odometer_m()
	var phys_xform_imm: Transform3D = PhysicsServer3D.body_get_state(vehicle.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM) as Transform3D
	var sync_err_m: float = vehicle.global_position.distance_to(phys_xform_imm.origin)
	var rd_after_r1: Dictionary = vehicle.get_road_recovery_debug_state()
	await _step_physics_frames(30)
	var pos_after_r1: Vector3 = vehicle.global_position
	var on_road_after_r1: bool = wb.is_on_road(pos_after_r1)
	var left_lane_ok: bool = pos_after_r1.x > 1.0 and pos_after_r1.x < 3.5 and vehicle.get_forward_direction().dot(Vector3(0.0, 0.0, 1.0)) > 0.98
	# 連続リセット（2 回目 R）でも道路上安定維持かつトリップ・オドメーター非加算
	await _send_key_press(KEY_R)
	await _step_physics_frames(20)
	var on_road_after_r2: bool = wb.is_on_road(vehicle.global_position) and vehicle.global_position.distance_to(pos_after_r1) < 0.5
	var stats_preserved_q2: bool = (
		absf(vehicle.get_trip_m() - trip_after_r1_imm) < 0.05
		and absf(vehicle.get_odometer_m() - odo_after_r1_imm) < 0.05
		and absf(fuel_sys.get_fuel_l() - fuel_before_q2) < 0.05
		and economy.get_balance_yen() == bal_before_q2
		and clock.get_total_elapsed_game_seconds() >= clk_before_q2
	)
	_assert(
		edge_not_overwritten and sync_err_m < 0.01 and bool(rd_after_r1["last_reset_verified_on_road"])
		and on_road_after_r1 and left_lane_ok and on_road_after_r2 and stats_preserved_q2,
		"v0.0.7-fix Road recovery syncs Node/PhysicsServer3D immediately, aligns to left-hand lane, survives consecutive resets, and preserves trip/odo/fuel/balance/clock",
		"edge_skip=%s, sync_err=%.5fm, x=%.2fm, r1=%s, r2=%s, stats=%s" % [
			str(edge_not_overwritten), sync_err_m, pos_after_r1.x, str(on_road_after_r1), str(on_road_after_r2), str(stats_preserved_q2)
		]
	)

	# Q3: 障害物干渉時の最寄り安全道路への代替復帰 & カーブ復帰
	var blocker := StaticBody3D.new()
	blocker.name = "TempRecoveryBlocker"
	var blk_col := CollisionShape3D.new()
	var blk_box := BoxShape3D.new()
	blk_box.size = Vector3(3.0, 2.5, 5.0)
	blk_col.shape = blk_box
	blocker.add_child(blk_col)
	blocker.position = Vector3(left_lane_cp.x, 1.25, left_lane_cp.z)
	world.add_child(blocker)
	await _step_physics_frames(3)
	# 草地から復帰 → 記録地点が障害物干渉のため最寄り安全道路へ代替復帰（FEEDBACK_ROAD_RECOVERY_FALLBACK_NEAREST）
	vehicle.global_transform = Transform3D(Basis.IDENTITY, Vector3(28.0, 0.25, 10.0))
	if vehicle.get_rid().is_valid():
		PhysicsServer3D.body_set_state(vehicle.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, vehicle.global_transform)
	await _step_physics_frames(2)
	world.reset_player_vehicle()
	var fallback_key: String = vehicle.get_shift_feedback_key()
	await _step_physics_frames(20)
	var fallback_on_road: bool = wb.is_on_road(vehicle.global_position) and vehicle.global_position.distance_to(blocker.position) > 2.5
	blocker.queue_free()
	await process_frame

	# カーブ走行→草地逸脱→カーブ接線方向整合復帰
	await _place_vehicle(world, vehicle, Vector3(99.9, 0.25, 52.3), -4.5)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	vehicle.clear_safe_road_checkpoint()
	vehicle.set_external_input(0.45, 0.0, 0.45, false)
	await _step_physics_frames(60)
	var curve_cp_ok: bool = vehicle.has_safe_road_checkpoint()
	vehicle.set_external_input(0.0, 0.0, 0.0, false)
	# Phase 9-D 最終補修: R は現在地付近の道路を優先する。カーブ外側（中心 (70,50) から 20°・半径 40 m の草地）から
	# 最寄りのカーブ区間へ、接線方向に整列して復帰すること（旧仕様は直近チェックポイント優先で DONE キー）
	var curve_off := Vector3(70.0 + cos(deg_to_rad(20.0)) * 40.0, 0.25, 50.0 + sin(deg_to_rad(20.0)) * 40.0)
	vehicle.global_transform = Transform3D(Basis.IDENTITY, curve_off)
	if vehicle.get_rid().is_valid():
		PhysicsServer3D.body_set_state(vehicle.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, vehicle.global_transform)
	await _step_physics_frames(3)
	world.reset_player_vehicle()
	var curve_rd: Dictionary = vehicle.get_road_recovery_debug_state()
	await _step_physics_frames(20)
	var curve_p: Vector3 = vehicle.global_position
	var curve_tangent := Vector3(-(curve_p.z - 50.0), 0.0, curve_p.x - 70.0).normalized()
	var curve_rec_ok: bool = (
		curve_cp_ok and wb.is_on_road(curve_p) and vehicle.get_shift_feedback_key() == "FEEDBACK_ROAD_RECOVERY_FALLBACK_NEAREST"
		and str(curve_rd["last_reset_segment"]).begins_with("CurveNorthEast") and absf(vehicle.get_forward_direction().dot(curve_tangent)) > 0.95
		and float(curve_rd["last_reset_distance_m"]) < 12.0
	)
	_assert(
		fallback_key == "FEEDBACK_ROAD_RECOVERY_FALLBACK_NEAREST" and fallback_on_road and curve_rec_ok,
		"v0.0.7-fix Road recovery uses the nearest safe road (not the blocked checkpoint) and recovers cleanly onto curves",
		"fallback_key=%s, fallback_ok=%s, curve_rec=%s seg=%s dist=%.1f" % [fallback_key, str(fallback_on_road), str(curve_rec_ok), str(curve_rd["last_reset_segment"]), float(curve_rd["last_reset_distance_m"])]
	)

	# Q4: 4 系統フィードバックキー（成功/最寄り代替/初期スポーン/検証失敗）と実復帰結果の厳密一致
	var orig_spawn_q4: Transform3D = vehicle._spawn_transform
	# 初期スポーンは「近隣（60 m）に安全な道路が無く、最後の安全地点も無い」場合のみ。道路から離れた草地から検証する
	var far_q4 := Transform3D(Basis.IDENTITY, Vector3(-150.0, 0.25, -150.0))
	vehicle.global_transform = far_q4
	if vehicle.get_rid().is_valid():
		PhysicsServer3D.body_set_state(vehicle.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, far_q4)
	await _step_physics_frames(2)
	vehicle.clear_safe_road_checkpoint()
	world.reset_player_vehicle()
	var q4_spawn_key: String = vehicle.get_shift_feedback_key()
	var q4_spawn_rd: Dictionary = vehicle.get_road_recovery_debug_state()
	var q4_spawn_ok: bool = q4_spawn_key == "FEEDBACK_SPAWN_RESET_DONE" and bool(q4_spawn_rd["last_reset_verified_on_road"]) and wb.is_on_road(vehicle.global_position)
	# 道路外の復帰先（検証不可条件）では決して成功メッセージを出さず FEEDBACK_ROAD_RECOVERY_FAILED になること
	vehicle.set_spawn_transform(Transform3D(Basis.IDENTITY, Vector3(45.0, 0.25, 45.0)))
	await _step_physics_frames(5) # 直前のリセットの確定テレポート（次の物理フレームで適用）を待つ
	vehicle.global_transform = far_q4
	if vehicle.get_rid().is_valid():
		PhysicsServer3D.body_set_state(vehicle.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, far_q4)
	await _step_physics_frames(2)
	vehicle.clear_safe_road_checkpoint()
	world.reset_player_vehicle()
	var q4_fail_key: String = vehicle.get_shift_feedback_key()
	var q4_fail_rd: Dictionary = vehicle.get_road_recovery_debug_state()
	var q4_fail_ok: bool = (
		q4_fail_key == "FEEDBACK_ROAD_RECOVERY_FAILED"
		and q4_fail_key != "FEEDBACK_ROAD_RECOVERY_DONE"
		and not bool(q4_fail_rd["last_reset_verified_on_road"])
		and not wb.is_on_road(vehicle.global_position)
	)
	vehicle.set_spawn_transform(orig_spawn_q4)
	vehicle.clear_safe_road_checkpoint()
	world.reset_player_vehicle()
	await _step_physics_frames(5)
	_assert(
		q4_spawn_ok and q4_fail_ok,
		"v0.0.7-fix Road recovery feedback key strictly matches verified outcome (DONE / FALLBACK_NEAREST / SPAWN / FAILED)",
		"spawn=%s(verified=%s), offroad_fail=%s(verified=%s)" % [
			q4_spawn_key, str(q4_spawn_rd["last_reset_verified_on_road"]), q4_fail_key, str(q4_fail_rd["last_reset_verified_on_road"])
		]
	)

	# =========================================================================
	# Part R: v0.0.7 リリース前修正 — パーキングブレーキ停車保持（不具合 B）
	# 許容移動量定義: 平坦10s/坂道10s <= 0.02m (2cm), 平坦30s <= 0.03m (3cm), max_hspd <= 0.05m/s, freeze=false
	# =========================================================================
	var pb_flat_d_10: Dictionary = await _measure_pb_hold(vehicle, "Flat D Eng ON  (10s)", Vector3(0.0, 0.25, 0.0), 0.0, TransmissionBase.ShiftPosition.D, true, 600)
	var pb_flat_d_30: Dictionary = await _measure_pb_hold(vehicle, "Flat D Eng ON  (30s)", Vector3(0.0, 0.25, 0.0), 0.0, TransmissionBase.ShiftPosition.D, true, 1800)
	var pb_flat_r_10: Dictionary = await _measure_pb_hold(vehicle, "Flat R Eng ON  (10s)", Vector3(0.0, 0.25, 0.0), 0.0, TransmissionBase.ShiftPosition.R, true, 600)
	var pb_flat_n_on: Dictionary = await _measure_pb_hold(vehicle, "Flat N Eng ON  (10s)", Vector3(0.0, 0.25, 0.0), 0.0, TransmissionBase.ShiftPosition.N, true, 600)
	var pb_flat_n_off: Dictionary = await _measure_pb_hold(vehicle, "Flat N Eng OFF (10s)", Vector3(0.0, 0.25, 0.0), 0.0, TransmissionBase.ShiftPosition.N, false, 600)
	var pb_flat_ok: bool = (
		float(pb_flat_d_10["max_disp"]) <= 0.02 and float(pb_flat_d_10["max_hspd"]) <= 0.05 and not bool(pb_flat_d_10["freeze"]) and bool(pb_flat_d_10["hold_active"])
		and float(pb_flat_d_30["max_disp"]) <= 0.03 and float(pb_flat_d_30["max_hspd"]) <= 0.05 and not bool(pb_flat_d_30["freeze"])
		and float(pb_flat_r_10["max_disp"]) <= 0.02 and float(pb_flat_r_10["max_hspd"]) <= 0.05 and not bool(pb_flat_r_10["freeze"])
		and float(pb_flat_n_on["max_disp"]) <= 0.02 and float(pb_flat_n_on["max_hspd"]) <= 0.05 and not bool(pb_flat_n_on["freeze"])
		and float(pb_flat_n_off["max_disp"]) <= 0.02 and float(pb_flat_n_off["max_hspd"]) <= 0.05 and not bool(pb_flat_n_off["freeze"])
	)
	_assert(
		pb_flat_ok,
		"v0.0.7-fix Parking brake holds flat ground stationary (D/R/N, engine ON/OFF, 10s & 30s) within <=0.02m/0.03m without freeze",
		"D10=%.5fm, D30=%.5fm, R10=%.5fm, N_on=%.5fm, N_off=%.5fm" % [
			float(pb_flat_d_10["max_disp"]), float(pb_flat_d_30["max_disp"]), float(pb_flat_r_10["max_disp"]),
			float(pb_flat_n_on["max_disp"]), float(pb_flat_n_off["max_disp"])
		]
	)

	var slope_pitch: float = atan2(4.5, 45.0)
	var pb_up_d: Dictionary = await _measure_pb_hold(vehicle, "RampUp D Eng ON   (10s)", Vector3(-68.0, 2.45, -12.5), -slope_pitch, TransmissionBase.ShiftPosition.D, true, 600)
	var pb_up_noff: Dictionary = await _measure_pb_hold(vehicle, "RampUp N Eng OFF  (10s)", Vector3(-68.0, 2.45, -12.5), -slope_pitch, TransmissionBase.ShiftPosition.N, false, 600)
	var pb_dn_d: Dictionary = await _measure_pb_hold(vehicle, "RampDown D Eng ON (10s)", Vector3(-68.0, 2.45, 58.5), slope_pitch, TransmissionBase.ShiftPosition.D, true, 600)
	var pb_dn_r: Dictionary = await _measure_pb_hold(vehicle, "RampDown R Eng ON (10s)", Vector3(-68.0, 2.45, 58.5), slope_pitch, TransmissionBase.ShiftPosition.R, true, 600)
	var pb_slope_ok: bool = (
		float(pb_up_d["max_disp"]) <= 0.02 and float(pb_up_d["max_hspd"]) <= 0.05 and not bool(pb_up_d["freeze"]) and bool(pb_up_d["hold_active"])
		and float(pb_up_noff["max_disp"]) <= 0.02 and float(pb_up_noff["max_hspd"]) <= 0.05 and not bool(pb_up_noff["freeze"])
		and float(pb_dn_d["max_disp"]) <= 0.02 and float(pb_dn_d["max_hspd"]) <= 0.05 and not bool(pb_dn_d["freeze"])
		and float(pb_dn_r["max_disp"]) <= 0.02 and float(pb_dn_r["max_hspd"]) <= 0.05 and not bool(pb_dn_r["freeze"])
	)
	_assert(
		pb_slope_ok,
		"v0.0.7-fix Parking brake holds uphill & downhill slopes (5.7 deg, D/R/N, engine ON/OFF, 10s) within <=0.02m without freeze",
		"upD=%.5fm, upN_off=%.5fm, dnD=%.5fm, dnR=%.5fm" % [
			float(pb_up_d["max_disp"]), float(pb_up_noff["max_disp"]), float(pb_dn_d["max_disp"]), float(pb_dn_r["max_disp"])
		]
	)

	# R3: 走行中 PB ON で自然減速（瞬間停止しない）→ 静止保持移行 → PB 解除後に正常発進
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -140.0), 0.0)
	if not vehicle.is_engine_running():
		await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
		await _start_engine_with_brake(vehicle)
		await _step_physics_frames(40)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	var pb_run_entry: float = await _accelerate_to_speed(vehicle, 32.0, 180)
	vehicle.set_external_input(0.0, 0.0, 0.0)
	vehicle.set_parking_brake_engaged(true)
	await _step_physics_frames(5)
	var pb_run_5f_spd: float = vehicle.get_speed_kmh()
	var pb_no_instant_stop: bool = pb_run_5f_spd > 10.0 and pb_run_5f_spd < pb_run_entry and not vehicle.is_parking_brake_static_hold_active()
	for _i in range(210):
		await physics_frame
		if vehicle.is_parking_brake_static_hold_active() and vehicle.get_speed_kmh() < 0.5:
			break
	var pb_settled_stop: bool = vehicle.is_parking_brake_static_hold_active() and vehicle.get_speed_kmh() < 0.5
	# PB 解除後の再発進
	vehicle.set_parking_brake_engaged(false)
	var pb_release_unlocked: bool = not vehicle.is_parking_brake_static_hold_active()
	vehicle.set_external_input(0.6, 0.0, 0.0)
	await _step_physics_frames(120)
	var pb_relaunched_spd: float = vehicle.get_speed_kmh()
	vehicle.set_external_input(0.0, 0.0, 0.0)
	_assert(
		pb_no_instant_stop and pb_settled_stop and pb_release_unlocked and pb_relaunched_spd > 15.0,
		"v0.0.7-fix Parking brake decelerates naturally while moving (no instant freeze), locks when stopped, and releases cleanly to drive",
		"entry=%.1f->5f=%.1fkm/h, settled=%s, relaunch=%.1fkm/h" % [pb_run_entry, pb_run_5f_spd, str(pb_settled_stop), pb_relaunched_spd]
	)

	# R4: 静止摩擦保持と (a) PB ON+アクセル入力（振動なし）/(b) PB 解除+アクセル即発進/(c) 外部強衝撃（追突相当）時の物理応答＆再静止
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -100.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.D)
	vehicle.set_parking_brake_engaged(true)
	await _step_physics_frames(20)
	# (a) PB ON + アクセル 80%: 車体固定/不自然な振動なく静止保持
	var r4_thr_start: Vector3 = vehicle.global_position
	vehicle.set_external_input(0.8, 0.0, 0.0)
	var r4_thr_max_hspd: float = 0.0
	for _i in range(60):
		await physics_frame
		r4_thr_max_hspd = maxf(r4_thr_max_hspd, vehicle.get_horizontal_speed_mps())
	var r4_thr_disp: float = Vector2(vehicle.global_position.x - r4_thr_start.x, vehicle.global_position.z - r4_thr_start.z).length()
	var r4_pb_on_thr_ok: bool = r4_thr_disp <= 0.02 and r4_thr_max_hspd <= 0.05 and is_equal_approx(vehicle.engine_force, 0.0) and vehicle.is_parking_brake_static_hold_active()
	# (b) PB 解除 + アクセル 80% のまま即座発進
	vehicle.set_parking_brake_engaged(false)
	var r4_imm_unlock: bool = not vehicle.is_parking_brake_static_hold_active()
	await _step_physics_frames(60)
	var r4_launch_spd: float = vehicle.get_speed_kmh()
	vehicle.set_external_input(0.0, 0.0, 0.0)
	# (c) PB ON 停車中への強い外部衝撃（追突相当 3500 N*s -> dv ~3.33 m/s）で不自然な固定にならず物理応答→減速→再静止
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, -80.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.N)
	vehicle.set_parking_brake_engaged(true)
	await _step_physics_frames(25)
	var r4_imp_start: Vector3 = vehicle.global_position
	var r4_hold_before_imp: bool = vehicle.is_parking_brake_static_hold_active()
	vehicle.apply_central_impulse(Vector3(0.0, 0.0, 3500.0))
	var r4_broke_away: bool = false
	var r4_imp_peak_mps: float = 0.0
	for _i in range(180):
		await physics_frame
		var hs: float = vehicle.get_horizontal_speed_mps()
		r4_imp_peak_mps = maxf(r4_imp_peak_mps, hs)
		if not vehicle.is_parking_brake_static_hold_active():
			r4_broke_away = true
	var r4_imp_disp: float = Vector2(vehicle.global_position.x - r4_imp_start.x, vehicle.global_position.z - r4_imp_start.z).length()
	var r4_resettled: bool = vehicle.is_parking_brake_static_hold_active() and vehicle.get_speed_kmh() < 0.5
	_assert(
		r4_pb_on_thr_ok and r4_imm_unlock and r4_launch_spd > 10.0
		and r4_hold_before_imp and r4_broke_away and r4_imp_peak_mps > 2.0 and r4_imp_disp > 0.25 and r4_resettled,
		"v0.0.7-fix Parking brake static hold handles throttle cleanly, releases immediately, and yields physically to strong external impulse before re-locking",
		"pb+thr=%.5fm(%.4fm/s), launch=%.1fkm/h, impact_peak=%.2fm/s(disp=%.2fm, broke=%s, resettled=%s)" % [
			r4_thr_disp, r4_thr_max_hspd, r4_launch_spd, r4_imp_peak_mps, r4_imp_disp, str(r4_broke_away), str(r4_resettled)
		]
	)

	# =========================================================================
	# Part S: v0.0.7 リリース前修正 — ゲームパッド全画面メニュー操作検証（不具合 C）
	# （タイトル画面・確認ダイアログの A/B 操作は Part H0 にて単独シーン検証済み）
	# =========================================================================
	# S2: ポーズメニュー（A で再開・セーブ・ロード）＆設定画面（A 言語切替・左右スライダー調整・B 戻る）
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 0.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	vehicle.clear_external_input()
	save_mgr.delete_save()
	# ポーズ開いて A で再開
	world.toggle_pause()
	await process_frame
	var pause_focus_ok: bool = root.gui_get_focus_owner() != null and root.gui_get_focus_owner().name == "BtnResume"
	await _send_joy_button(JOY_BUTTON_A)
	var pause_resumed_by_a: bool = not paused and not hud.is_pause_visible()
	# 再度ポーズして BtnSave を A で実行 → セーブ作成 → BtnLoad を A で実行 → ロード＆ポーズ解除
	world.toggle_pause()
	await process_frame
	var btn_psave: Button = hud.get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/BtnSave") as Button
	if btn_psave != null:
		btn_psave.grab_focus()
	await process_frame
	await _send_joy_button(JOY_BUTTON_A)
	var pause_saved_by_a: bool = save_mgr.has_save()
	var btn_pload: Button = hud.get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/BtnLoad") as Button
	if btn_pload != null and not btn_pload.disabled:
		btn_pload.grab_focus()
	await process_frame
	await _send_joy_button(JOY_BUTTON_A)
	var pause_loaded_by_a: bool = not paused and not hud.is_pause_visible()
	# ポーズ → 設定画面 → A で英語切替 → D-Pad Left で音量スライダー調整 → B で設定閉じる → B でポーズ閉じる
	world.toggle_pause()
	await process_frame
	hud.open_settings_panel()
	await process_frame
	var btn_set_en: Button = hud.get_node_or_null("RootControl/SettingsPanel/Panel/Margin/VBox/LangRow/BtnLangEn") as Button
	if btn_set_en != null:
		btn_set_en.grab_focus()
	await process_frame
	await _send_joy_button(JOY_BUTTON_A)
	var set_lang_changed_by_a: bool = settings_mgr.get_language() == "en"
	var m_slider: HSlider = hud.get_node_or_null("RootControl/SettingsPanel/Panel/Margin/VBox/MasterRow/MasterSlider") as HSlider
	var slider_before: float = m_slider.value if m_slider != null else -1.0
	if m_slider != null:
		m_slider.grab_focus()
	await process_frame
	await _send_joy_button(JOY_BUTTON_DPAD_LEFT)
	var slider_after: float = m_slider.value if m_slider != null else -1.0
	var set_slider_changed: bool = slider_after < slider_before
	await _send_joy_button(JOY_BUTTON_B)
	var set_closed_by_b: bool = not hud.is_settings_open() and paused
	await _send_joy_button(JOY_BUTTON_B)
	var pause_closed_by_b: bool = not paused
	# 設定復帰＆S2 ロード後のテレポート同期完了待ち
	settings_mgr.set_language("ja")
	settings_mgr.set_volume("master", 80)
	hud.refresh_localized_texts()
	await _step_physics_frames(5)
	_assert(
		pause_focus_ok and pause_resumed_by_a and pause_saved_by_a and pause_loaded_by_a
		and set_lang_changed_by_a and set_slider_changed and set_closed_by_b and pause_closed_by_b,
		"v0.0.7-fix Gamepad operates PauseMenu (Resume/Save/Load with A, close with B) and SettingsPanel (A language, D-Pad slider, B back)",
		"focus=%s, resume=%s, save=%s, load=%s, lang=%s, slider=%.0f->%.0f, close=%s/%s" % [
			str(pause_focus_ok), str(pause_resumed_by_a), str(pause_saved_by_a), str(pause_loaded_by_a),
			str(set_lang_changed_by_a), slider_before, slider_after, str(set_closed_by_b), str(pause_closed_by_b)
		]
	)

	# S3: 給油画面のゲームパッド操作（初期フォーカス・A で +5L 開始かつメニュー非競合・B でキャンセル＆閉じる・キーボード F 維持）
	var lane_pos_s: Vector3 = station.get_refuel_lane_world_position(0)
	await _place_vehicle(world, vehicle, lane_pos_s, 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	vehicle.try_stop_engine()
	await _step_physics_frames(35)
	economy.reset_to_initial()
	fuel_sys.set_fuel_l(25.0)
	vehicle.clear_external_input()
	# キーボード F で給油画面オープン
	await _send_key_press(KEY_F)
	await process_frame
	var refuel_opened_f: bool = hud.is_refuel_menu_visible()
	var refuel_init_focus: Control = root.gui_get_focus_owner()
	var refuel_focus_valid: bool = refuel_init_focus != null and (refuel_init_focus is Button) and not (refuel_init_focus as Button).disabled
	var btn_r5: Button = hud.get_node_or_null("RootControl/RefuelPanel/Margin/VBox/AmountRow/BtnAdd5") as Button
	var r5_focusable: bool = btn_r5 != null and btn_r5.focus_mode != Control.FOCUS_NONE
	if btn_r5 != null:
		btn_r5.grab_focus()
	await process_frame
	# A ボタン押下: メニューが閉じず +5L 給油が開始されること
	await _send_joy_button(JOY_BUTTON_A)
	await _step_physics_frames(10)
	var refuel_started_by_a: bool = hud.is_refuel_menu_visible() and station.is_refueling()
	# 給油中に B 押下 → 給油キャンセル（メニューは開いたまま）
	await _send_joy_button(JOY_BUTTON_B)
	await _step_physics_frames(3)
	var refuel_cancelled_by_b: bool = not station.is_refueling() and hud.is_refuel_menu_visible()
	# 非給油中に B 押下 → 給油画面閉じる
	await _send_joy_button(JOY_BUTTON_B)
	await process_frame
	var refuel_closed_by_b: bool = not hud.is_refuel_menu_visible() and not vehicle.is_input_blocked()
	_assert(
		refuel_opened_f and refuel_focus_valid and r5_focusable and refuel_started_by_a and refuel_cancelled_by_b and refuel_closed_by_b,
		"v0.0.7-fix RefuelMenu supports gamepad focus, A to start refuel without closing menu, B to cancel/close, and keeps keyboard F toggle",
		"open_f=%s, focus=%s, focusable=%s, start_a=%s, cancel_b=%s, close_b=%s" % [
			str(refuel_opened_f), refuel_init_focus.name if refuel_init_focus != null else "NULL",
			str(r5_focusable), str(refuel_started_by_a), str(refuel_cancelled_by_b), str(refuel_closed_by_b)
		]
	)

	# S4: 全メニュー（ポーズ/設定/給油）表示中および閉じた同一フレームでのゲームパッド入力→車両/カメラ非競合確認
	await _place_vehicle(world, vehicle, lane_pos_s, 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	vehicle.clear_external_input()
	vehicle.set_headlights_on(false)
	vehicle.clear_blinkers()
	vehicle.set_parking_brake_engaged(false)
	camera.set_mode(FollowCamera.CameraMode.CHASE)
	await _step_physics_frames(3)
	var snap_ok_all_menus: bool = true
	var menu_leak_detail: Array[String] = []
	var test_joy_buttons: Array[JoyButton] = [
		JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT,
		JOY_BUTTON_X, JOY_BUTTON_Y, JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_RIGHT_STICK
	]
	for menu_kind in ["pause", "settings", "refuel"]:
		if menu_kind == "pause":
			world.toggle_pause()
		elif menu_kind == "settings":
			world.toggle_pause()
			await process_frame
			hud.open_settings_panel()
		elif menu_kind == "refuel":
			world.toggle_refuel_menu()
		await process_frame
		var m_hl0: bool = vehicle.is_headlights_on()
		var m_bl0: bool = vehicle.is_left_blinker_active()
		var m_br0: bool = vehicle.is_right_blinker_active()
		var m_hz0: bool = vehicle.is_hazard_active()
		var m_pb0: bool = vehicle.is_parking_brake_engaged()
		var m_eng0: String = vehicle.get_engine_state_name()
		var m_sh0: String = vehicle.get_shift_position_name()
		var m_cam0: String = camera.get_mode_name()
		for jb in test_joy_buttons:
			await _send_joy_button(jb)
		for ax_pair in [[JOY_AXIS_TRIGGER_RIGHT, 0.85], [JOY_AXIS_TRIGGER_LEFT, 0.65], [JOY_AXIS_LEFT_X, 0.75]]:
			var ev_m := InputEventJoypadMotion.new()
			ev_m.axis = ax_pair[0]
			ev_m.axis_value = float(ax_pair[1])
			Input.parse_input_event(ev_m)
			await process_frame
			var ev_m0 := InputEventJoypadMotion.new()
			ev_m0.axis = ax_pair[0]
			ev_m0.axis_value = 0.0
			Input.parse_input_event(ev_m0)
			await process_frame
		var dbg_m: Dictionary = vehicle.get_input_debug_state()
		var unchanged: bool = (
			vehicle.is_headlights_on() == m_hl0 and vehicle.is_left_blinker_active() == m_bl0
			and vehicle.is_right_blinker_active() == m_br0 and vehicle.is_hazard_active() == m_hz0
			and vehicle.is_parking_brake_engaged() == m_pb0 and vehicle.get_engine_state_name() == m_eng0
			and vehicle.get_shift_position_name() == m_sh0 and camera.get_mode_name() == m_cam0
			and float(dbg_m["throttle"]) == 0.0 and float(dbg_m["foot_brake"]) == 0.0 and float(dbg_m["steer"]) == 0.0
		)
		# メニューを A/B で閉じた瞬間の同一フレーム非リーク確認
		var close_no_leak: bool = false
		if menu_kind == "pause":
			var btn_res_s4: Button = hud.get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/BtnResume") as Button
			if btn_res_s4 != null:
				btn_res_s4.grab_focus()
			await process_frame
			await _send_joy_button(JOY_BUTTON_A)
			close_no_leak = not paused and not hud.is_refuel_menu_visible() and camera.get_mode_name() == m_cam0
		elif menu_kind == "settings":
			await _send_joy_button(JOY_BUTTON_B)
			await _send_joy_button(JOY_BUTTON_B)
			close_no_leak = not hud.is_settings_open() and not paused and not hud.is_refuel_menu_visible()
		elif menu_kind == "refuel":
			var btn_cl_s4: Button = hud.get_node_or_null("RootControl/RefuelPanel/Margin/VBox/ActionRow/BtnClose") as Button
			if btn_cl_s4 != null:
				btn_cl_s4.grab_focus()
			await process_frame
			await _send_joy_button(JOY_BUTTON_A)
			close_no_leak = not hud.is_refuel_menu_visible() and not vehicle.is_input_blocked() and camera.get_mode_name() == m_cam0
		if not (unchanged and close_no_leak):
			snap_ok_all_menus = false
		menu_leak_detail.append("%s=%s/%s" % [menu_kind, str(unchanged), str(close_no_leak)])
	_assert(
		snap_ok_all_menus,
		"v0.0.7-fix Gamepad inputs during Pause/Settings/Refuel menus and on menu close never leak to vehicle or camera",
		", ".join(menu_leak_detail)
	)

	# 最終: エンジン停止クリーンアップ & テスト用一時ディレクトリ削除
	await _place_vehicle(world, vehicle, Vector3(0.0, 0.25, 0.0), 0.0)
	await _shift_with_brake(vehicle, TransmissionBase.ShiftPosition.P)
	vehicle.clear_external_input()
	vehicle.stop_engine()
	await _step_physics_frames(75)
	_assert(
		not vehicle.is_engine_running() and vehicle.get_engine_rpm() < 50.0,
		"Engine stop cleanly returns RPM to 0",
		"state=%s, rpm=%.1f" % [vehicle.get_engine_state_name(), vehicle.get_engine_rpm()]
	)

	_cleanup_temp_dir(tmp_save_dir)
	_cleanup_temp_dir(tmp_test_dir)
	world.queue_free()
	await process_frame
	_finish()


func _finish() -> void:
	print("=== Headless Full Regression & v0.0.7 Verification Finished (passed=%d, failures=%d) ===" % [_pass_count, _failures.size()])
	if _failures.is_empty():
		quit(0)
	else:
		quit(1)
