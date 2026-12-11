extends SceneTree
## Phase 9-E Windows 実機フィードバック補修（UI・UX）の自動検証。統合物理と --legacy-physics の両方で実行する。
## - 人体 HP・車両総合状態ゲージ（値の一致・全負傷段階・部位別損傷との整合・重大故障警告）
## - 給油所外の F / Pad A で通知もメニューも出ない、給油所内では条件案内
## - 停車しただけでは降車の不足条件を出さず、降車操作時だけ通知
## - 入力デバイス別の操作案内（自動切替・微小入力・切断・固定設定・ボタン形状）
## - F5 デバッグパネル（カーソル表示・入力遮断・マウス / パッド操作・閉じた後の復帰）
## - 日英表示、各解像度での HUD の重なり・画面外表示（visible ではなく実際の Control 矩形で検証）

const WORLD_SCENE := preload("res://scenes/world/main_test_world.tscn")

var passed: int = 0
var failed: int = 0
var legacy: bool = false
var world: WorldManager
var vehicle: PlayableVehicle
var player: PlayerController
var dt: DamageTrafficCoordinator
var hud: DrivingHud
var dhud: DamageHud
var tracker: InputDeviceTracker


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


func key(kc: Key, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = kc
	ev.keycode = kc
	ev.pressed = pressed
	Input.parse_input_event(ev)


func tap_key(kc: Key, hold_frames: int = 3) -> void:
	key(kc, true)
	await frames(hold_frames)
	key(kc, false)
	await frames(3)
	await process_frame


func pad(button: JoyButton, pressed: bool) -> void:
	var ev := InputEventJoypadButton.new()
	ev.device = 0
	ev.button_index = button
	ev.pressed = pressed
	ev.pressure = 1.0 if pressed else 0.0
	Input.parse_input_event(ev)


func tap_pad(button: JoyButton) -> void:
	pad(button, true)
	await frames(3)
	pad(button, false)
	await frames(3)
	await process_frame


func joy_motion(axis: JoyAxis, value: float) -> InputEventJoypadMotion:
	var ev := InputEventJoypadMotion.new()
	ev.device = 0
	ev.axis = axis
	ev.axis_value = value
	return ev


func mouse_motion(rel: Vector2) -> InputEventMouseMotion:
	var ev := InputEventMouseMotion.new()
	ev.relative = rel
	return ev


func mode_name() -> String:
	return world.get_input_mode_manager().get_mode_name()


func teleport_car(pos: Vector3, yaw: float) -> void:
	var body: RigidBody3D = vehicle.body
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	body.global_transform = Transform3D(Basis(Vector3.UP, yaw), pos)
	PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, body.global_transform)


func car_shift(pos: TransmissionBase.ShiftPosition) -> void:
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(3)
	vehicle.body.call("request_shift_position", pos)
	await frames(5)


func car_engine(on: bool) -> void:
	await car_shift(TransmissionBase.ShiftPosition.P)
	if on and not vehicle.is_engine_running():
		vehicle.body.call("start_engine")
		await frames(60)
	elif not on and vehicle.is_engine_running():
		vehicle.body.call("try_stop_engine")
		await frames(10)


## 停車・P・PB で安定させる（降車できる状態）
func park_here() -> void:
	await car_shift(TransmissionBase.ShiftPosition.P)
	vehicle.set_parking_brake_engaged(true)
	vehicle.body.call("clear_external_input")
	await frames(40)


func set_device(device: String) -> void:
	if device == InputDeviceTracker.DEVICE_GAMEPAD:
		tracker.process_event(joy_motion(JOY_AXIS_LEFT_X, 0.9))
	else:
		var k := InputEventKey.new()
		k.keycode = KEY_SHIFT
		k.pressed = true
		tracker.process_event(k)
	await frames(2)
	await process_frame


func run() -> void:
	legacy = "--legacy-physics" in OS.get_cmdline_user_args()
	print("=== Phase 9-E UI feedback (%s) ===" % ("Legacy" if legacy else "Integrated"))
	world = WORLD_SCENE.instantiate() as WorldManager
	root.add_child(world)
	world.get_save_manager().set_save_dir_override("user://phase9e_ui_test_%d" % OS.get_process_id())
	world.get_settings_manager().set_settings_path_override("user://phase9e_ui_test_%d/settings.cfg" % OS.get_process_id())
	await frames(90)
	vehicle = world.vehicle
	player = world.get_player()
	dt = world.get_damage_traffic()
	hud = world.hud as DrivingHud
	dhud = dt.hud_overlay if dt != null else null
	tracker = hud.get_input_tracker() if hud != null else null
	check(vehicle != null and player != null and dt != null and hud != null and dhud != null and tracker != null, "World provides HUD, DamageHud and InputDeviceTracker")
	if tracker == null or dhud == null:
		_finish()
		return
	TranslationServer.set_locale("ja")
	await test_hp_gauge_all_stages()
	await test_vehicle_condition_gauge()
	await test_refuel_notice_policy()
	await test_exit_notice_policy()
	await test_device_switching()
	await test_glyph_shapes_and_prompts()
	await test_settings_input_mode()
	await test_f5_panel_driving()
	await test_f5_panel_on_foot()
	await test_localization()
	await test_layout_resolutions()
	_finish()


func _finish() -> void:
	TranslationServer.set_locale("ja")
	print("Phase 9-E UI feedback (%s): PASS=%d FAIL=%d" % ["legacy" if legacy else "integrated", passed, failed])
	quit(1 if failed > 0 else 0)


# ------------------------------------------------------------------ 1. 人体 HP ゲージ

func test_hp_gauge_all_stages() -> void:
	var cases: Array = [
		[100, HumanHealth.InjuryStage.HEALTHY], [85, HumanHealth.InjuryStage.LIGHT], [50, HumanHealth.InjuryStage.MODERATE],
		[20, HumanHealth.InjuryStage.SEVERE], [0, HumanHealth.InjuryStage.INCAPACITATED],
	]
	var colors: Array[Color] = []
	for c in cases:
		var hp: int = c[0]
		var stage: int = c[1]
		dt.health.debug_set_hp(hp)
		dhud.refresh_vitals()
		await process_frame
		var snap: Dictionary = dhud.get_vitals_snapshot()
		var expect_text: String = tr("HUD_HP_VALUE_FORMAT") % [hp, 100, tr(HumanHealth.stage_label_key(stage))]
		check(int(snap["hp_bar"]) == dt.health.get_hp() and int(snap["hp_bar"]) == hp and str(snap["hp_text"]) == expect_text and bool(snap["panel_visible"]),
			"HP gauge = actual HP %d with stage %s" % [hp, HumanHealth.stage_name(stage)], "%s / bar %s" % [snap["hp_text"], snap["hp_bar"]])
		check(snap["hp_color"] == VehicleConditionSummary.injury_color(stage), "HP gauge color follows stage %s" % HumanHealth.stage_name(stage))
		colors.append(snap["hp_color"])
	var distinct: bool = true
	for i in range(colors.size()):
		for j in range(i + 1, colors.size()):
			if colors[i].is_equal_approx(colors[j]):
				distinct = false
	check(distinct, "All 5 injury stages use distinct gauge colors (text label shown too)")
	# HP 0 でもゲージは画面内に見えている（実際の矩形）
	var r: Rect2 = dhud.vitals_panel.get_global_rect()
	check(dhud.vitals_panel.is_visible_in_tree() and r.size.x > 100 and r.size.y > 20 and root.get_visible_rect().encloses(r), "HP 0: status panel stays on screen", str(r))
	dt.debug_heal_player()
	await frames(5)


# ------------------------------------------------------------------ 2. 車両総合状態

func weighted_manual(st: VehicleDamageState) -> float:
	var tires: float = 0.0
	for i in range(4):
		tires += 0.0 if st.tire_punctured[i] else st.tire_health[i]
	tires /= 4.0
	var lamps: float = 0.0
	var keys: Array[String] = st.get_lamp_keys()
	for k in keys:
		lamps += float(st.lights_health.get(k, 100.0))
	lamps /= float(maxi(keys.size(), 1))
	var v: float = 0.20 * st.engine_health + 0.15 * st.drivetrain_health + 0.15 * st.body_health + 0.12 * st.brakes_health \
		+ 0.12 * tires + 0.10 * st.steering_health + 0.10 * st.suspension_health + 0.06 * lamps
	return minf(v, 20.0) if not st.is_drivable() else v


func test_vehicle_condition_gauge() -> void:
	var st: VehicleDamageState = dt.owned_damage.state
	dt.debug_repair_owned()
	dhud.refresh_vitals()
	var s0: Dictionary = VehicleConditionSummary.compute(st)
	var snap: Dictionary = dhud.get_vitals_snapshot()
	check(is_equal_approx(float(s0["percent"]), 100.0) and int(s0["grade"]) == VehicleConditionSummary.Grade.GOOD and (s0["warnings"] as Array).is_empty() and str(snap["warnings"]) == "",
		"Undamaged car: 100% good, no warnings")
	check(bool(snap["vehicle_visible"]) and is_equal_approx(float(snap["vehicle_bar"]), 100.0), "Driving: vehicle gauge visible and full")
	# 総合値は部位別損傷から導出されるだけで、別の値を保持しない（直接部位を変えると即座に変わる）
	st.damage_part("engine", 50.0)
	var s1: Dictionary = VehicleConditionSummary.compute(st)
	check(absf(float(s1["percent"]) - 90.0) < 0.01 and int(s1["grade"]) == VehicleConditionSummary.Grade.GOOD, "Engine 50% -> overall 90% (weight 0.20), derived from parts", str(s1["percent"]))
	# パンク 1 輪: 総合は良好のままでも個別警告が出る
	st.puncture_tire(2)
	dhud.refresh_vitals()
	var s2: Dictionary = VehicleConditionSummary.compute(st)
	snap = dhud.get_vitals_snapshot()
	var flat_txt: String = tr("HUD_VEHICLE_WARN_PUNCTURE") % tr("TIRE_RL")
	check(int(s2["grade"]) == VehicleConditionSummary.Grade.GOOD and str(snap["warnings"]).contains(flat_txt),
		"One flat tire: overall still good (%.0f%%) but puncture warning shown" % float(s2["percent"]), str(snap["warnings"]))
	# 重大部位故障（ブレーキ 30%）
	st.damage_part("brakes", 70.0)
	dhud.refresh_vitals()
	snap = dhud.get_vitals_snapshot()
	var part_txt: String = tr("HUD_VEHICLE_WARN_PART") % tr("VEHICLE_PART_BRAKES")
	check(str(snap["warnings"]).contains(part_txt), "Critical part (brakes 30%) warned individually", str(snap["warnings"]))
	# 灯火故障
	st.break_lamp("headlight_l")
	dhud.refresh_vitals()
	snap = dhud.get_vitals_snapshot()
	check(str(snap["warnings"]).contains(tr("HUD_VEHICLE_WARN_LIGHTS") % 1), "Broken lamp warned", str(snap["warnings"]))
	# 2 輪パンク → 走行不能（上限 20%）
	st.puncture_tire(3)
	dhud.refresh_vitals()
	var s3: Dictionary = VehicleConditionSummary.compute(st)
	snap = dhud.get_vitals_snapshot()
	check(not bool(s3["drivable"]) and float(s3["percent"]) <= 20.0 and int(s3["grade"]) == VehicleConditionSummary.Grade.UNDRIVABLE and str(snap["warnings"]).contains(tr("HUD_VEHICLE_WARN_UNDRIVABLE")),
		"Two flats: undrivable, overall capped <= 20%", "%.1f" % float(s3["percent"]))
	check(absf(float(snap["vehicle_bar"]) - float(s3["percent"])) < 0.01 and str(snap["vehicle_text"]).contains(tr("VEHICLE_GRADE_UNDRIVABLE")), "HUD gauge equals computed overall and grade label")
	# 無作為な部位状態で、独立に書いた重み付き式と一致する
	var rng := RandomNumberGenerator.new()
	rng.seed = 9051
	var all_ok: bool = true
	for _i in range(40):
		var t := VehicleDamageState.new(true)
		for part in ["engine", "drivetrain", "body", "brakes", "steering", "suspension"]:
			t.damage_part(part, rng.randf_range(0.0, 95.0), false)
		for ti in range(4):
			t.tire_health[ti] = rng.randf_range(30.0, 100.0)
			if rng.randf() < 0.2:
				t.tire_punctured[ti] = true
		for k in t.get_lamp_keys():
			t.lights_health[k] = rng.randf_range(0.0, 100.0)
		var got: float = float(VehicleConditionSummary.compute(t)["percent"])
		if absf(got - weighted_manual(t)) > 0.01:
			all_ok = false
	check(all_ok, "Overall condition matches the documented weighted formula for 40 random part states")
	dt.debug_repair_owned()
	dhud.refresh_vitals()
	await frames(3)


# ------------------------------------------------------------------ 3. 給油所外の通知廃止

func test_refuel_notice_policy() -> void:
	var station: FuelStation = world.get_fuel_station()
	vehicle.body.call("clear_external_input")
	teleport_car(Vector3(2.5, 0.3, -60.0), 0.0)
	await car_engine(false)
	await frames(20)
	for use_pad in [false, true]:
		hud.show_notice("", false, 0.5)
		if use_pad:
			await tap_pad(JOY_BUTTON_A)
		else:
			await tap_key(KEY_F)
		check(not hud.is_refuel_menu_visible() and not hud.is_facility_panel_visible() and hud.get_notice_text() == "",
			"Outside station (%s): no notice, no menu" % ("Pad A" if use_pad else "F"), hud.get_notice_text())
	check(not hud.is_station_prompt_visible(), "Outside station: no station prompt")
	# 範囲内・エンジン ON: プロンプトは表示、明示的な F で不足条件を通知（キー表記は現在デバイス）
	var lane: Vector3 = station.get_refuel_lane_world_position(0)
	teleport_car(lane + Vector3(0.0, 0.3, 0.0), 0.0)
	await car_engine(true)
	await frames(20)
	check(hud.is_station_prompt_visible() and hud.get_station_prompt_glyphs().get_glyphs().size() == 1, "Inside station: prompt with a button glyph")
	hud.show_notice("", false, 0.5)
	await tap_key(KEY_F)
	check(not hud.is_refuel_menu_visible() and hud.get_notice_text() == tr("REFUEL_ERR_ENGINE_ON") % "I",
		"Inside station, engine ON, F: menu closed, reason shows keyboard key", hud.get_notice_text())
	hud.show_notice("", false, 0.5)
	await tap_pad(JOY_BUTTON_A)
	check(not hud.is_refuel_menu_visible() and hud.get_notice_text() == tr("REFUEL_ERR_ENGINE_ON") % "Y",
		"Inside station, engine ON, Pad A: reason shows gamepad button", hud.get_notice_text())
	var g: Array[InputGlyph] = hud.get_station_prompt_glyphs().get_glyphs()
	check(g.size() == 1 and g[0].get_kind() == "face" and g[0].get_label() == "A", "Station prompt glyph switched to Pad A")
	await car_engine(false)
	await frames(10)
	await tap_key(KEY_F)
	check(hud.is_refuel_menu_visible(), "Inside station, ready: F still opens the refuel menu")
	await tap_key(KEY_F)
	check(not hud.is_refuel_menu_visible(), "F closes the refuel menu")
	teleport_car(Vector3(2.5, 0.3, -60.0), 0.0)
	await park_here()


# ------------------------------------------------------------------ 4. 降車条件の通知

func test_exit_notice_policy() -> void:
	await set_device(InputDeviceTracker.DEVICE_KEYBOARD)
	await car_engine(true)
	await car_shift(TransmissionBase.ShiftPosition.D)
	vehicle.set_parking_brake_engaged(false)
	vehicle.set_external_input(0.0, 1.0, 0.0)
	hud.show_notice("", false, 0.5)
	await frames(150)
	check(vehicle.is_stationary() and vehicle.get_shift_position_name() == "D", "Setup: stopped in D, PB off")
	check(not hud.is_boarding_prompt_visible() and hud.get_notice_text() == "", "Just stopping: no exit-condition prompt or notice", "%s / %s" % [hud.get_boarding_prompt_text(), hud.get_notice_text()])
	var res: Dictionary = world.try_exit_vehicle()
	check(not bool(res["ok"]) and hud.get_notice_text() == tr("FEEDBACK_EXIT_NEED_PARK_OR_PB") and not world.is_on_foot(),
		"Exit request without P/PB: reason notified, stays in car", hud.get_notice_text())
	hud.show_notice("", false, 0.5)
	await frames(120)
	check(hud.get_notice_text() == "", "No repeated notice while staying stopped")
	await car_shift(TransmissionBase.ShiftPosition.P)
	vehicle.body.call("clear_external_input")
	await frames(30)
	check(hud.is_boarding_prompt_visible() and hud.get_boarding_prompt_text() == tr("HUD_PROMPT_EXIT_READY"), "In P: subtle exit prompt shown")
	var bg: Array[InputGlyph] = hud.get_boarding_prompt_glyphs().get_glyphs()
	check(bg.size() == 1 and bg[0].get_kind() == "key" and bg[0].get_label() == "G", "Exit prompt glyph: keyboard G")
	await set_device(InputDeviceTracker.DEVICE_GAMEPAD)
	bg = hud.get_boarding_prompt_glyphs().get_glyphs()
	check(bg.size() == 1 and bg[0].get_kind() == "face" and bg[0].get_label() == "B", "Exit prompt glyph: Pad B")
	await set_device(InputDeviceTracker.DEVICE_KEYBOARD)
	# 走行中の降車拒否は従来どおり
	await car_shift(TransmissionBase.ShiftPosition.D)
	vehicle.set_parking_brake_engaged(false)
	vehicle.set_external_input(0.7, 0.0, 0.0)
	for _i in range(180):
		await physics_frame
		if vehicle.get_horizontal_speed_mps() > 3.0:
			break
	res = world.try_exit_vehicle()
	check(not bool(res["ok"]) and not world.is_on_foot() and hud.get_notice_text() == tr(str(res.get("reason_key", ""))), "Exit while moving still rejected with reason", str(res.get("reason_key", "")))
	check(not hud.is_boarding_prompt_visible(), "Moving: no exit prompt")
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(150)
	await park_here()


# ------------------------------------------------------------------ 5. デバイス自動切替

func help_kinds() -> Array[String]:
	var kinds: Array[String] = []
	for row in hud.get_help_rows():
		if not row.visible:
			continue
		for g in row.get_glyphs():
			if not g.get_kind() in kinds:
				kinds.append(g.get_kind())
	return kinds


func test_device_switching() -> void:
	tracker.set_mode(InputDeviceTracker.MODE_AUTO)
	await set_device(InputDeviceTracker.DEVICE_KEYBOARD)
	check(tracker.get_device() == "keyboard", "Key press -> keyboard prompts")
	await frames(2)
	var kinds: Array[String] = help_kinds()
	check(not kinds.is_empty() and kinds.all(func(k): return k == "key" or k == "mouse"), "Keyboard: help shows keyboard/mouse glyphs only", str(kinds))
	tracker.process_event(joy_motion(JOY_AXIS_LEFT_X, 0.2))
	tracker.process_event(joy_motion(JOY_AXIS_RIGHT_Y, -0.3))
	tracker.process_event(joy_motion(JOY_AXIS_TRIGGER_RIGHT, 0.2))
	check(tracker.get_device() == "keyboard", "Stick drift / small trigger input does not switch")
	# 実際の入力経路（Input.parse_input_event → _input）でも切り替わる
	await tap_pad(JOY_BUTTON_Y)
	check(tracker.get_device() == "gamepad", "Pad button press -> gamepad prompts")
	await frames(2)
	kinds = help_kinds()
	check(not kinds.is_empty() and not ("key" in kinds) and not ("mouse" in kinds), "Gamepad: help shows gamepad glyphs only", str(kinds))
	for _i in range(3):
		tracker.process_event(mouse_motion(Vector2(8, 4)))
	check(tracker.get_device() == "gamepad", "Small mouse jitter does not switch")
	tracker.process_event(mouse_motion(Vector2(50, 0)))
	tracker.process_event(mouse_motion(Vector2(40, 10)))
	check(tracker.get_device() == "keyboard", "Deliberate mouse movement -> keyboard/mouse")
	tracker.process_event(joy_motion(JOY_AXIS_TRIGGER_LEFT, 0.6))
	check(tracker.get_device() == "gamepad", "Trigger pull -> gamepad")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	tracker.process_event(click)
	check(tracker.get_device() == "keyboard", "Mouse click -> keyboard/mouse")
	tracker.process_event(joy_motion(JOY_AXIS_LEFT_Y, -0.8))
	tracker.handle_joy_connection(false, 1)
	check(tracker.get_device() == "gamepad", "One of two pads disconnected: stays gamepad")
	tracker.handle_joy_connection(false, 0)
	check(tracker.get_device() == "keyboard", "Last pad disconnected: falls back to keyboard")
	await frames(2)
	kinds = help_kinds()
	check(kinds.all(func(k): return k == "key" or k == "mouse"), "After disconnect: keyboard help", str(kinds))
	# 固定モード
	tracker.set_mode(InputDeviceTracker.MODE_KEYBOARD)
	tracker.process_event(joy_motion(JOY_AXIS_LEFT_X, 1.0))
	check(tracker.get_device() == "keyboard", "Fixed keyboard mode ignores gamepad input")
	tracker.set_mode(InputDeviceTracker.MODE_GAMEPAD)
	await set_device(InputDeviceTracker.DEVICE_KEYBOARD)
	check(tracker.get_device() == "gamepad", "Fixed gamepad mode ignores keyboard input")
	tracker.set_mode(InputDeviceTracker.MODE_AUTO)
	await set_device(InputDeviceTracker.DEVICE_KEYBOARD)


# ------------------------------------------------------------------ 6. ボタン形状・InputMap 整合

func test_glyph_shapes_and_prompts() -> void:
	var pad_dev: String = InputDeviceTracker.DEVICE_GAMEPAD
	var a: Dictionary = InputPromptDb.glyph_for("interact", pad_dev)
	var b: Dictionary = InputPromptDb.glyph_for("vehicle_enter_exit", pad_dev)
	var x: Dictionary = InputPromptDb.glyph_for("drive_handbrake", pad_dev)
	var y: Dictionary = InputPromptDb.glyph_for("engine_toggle", pad_dev)
	check(a["kind"] == "face" and a["label"] == "A" and b["label"] == "B" and x["label"] == "X" and y["label"] == "Y", "Face buttons A/B/X/Y: round shape with letter (not color only)")
	var cols: Array = [a["color"], b["color"], x["color"], y["color"]]
	check(cols[0].g > cols[0].r and cols[1].r > cols[1].g and cols[2].b > cols[2].r and cols[3].r > 0.7 and cols[3].g > 0.6 and cols[3].b < 0.4, "Face colors: A green, B red, X blue, Y yellow")
	check(InputPromptDb.glyph_for("shift_towards_p", pad_dev)["label"] == "LB" and InputPromptDb.glyph_for("shift_towards_d", pad_dev)["kind"] == "shoulder", "LB/RB: shoulder shape with label")
	var rt: Dictionary = InputPromptDb.glyph_for("drive_throttle", pad_dev)
	check(rt["kind"] == "trigger" and rt["label"] == "RT" and InputPromptDb.glyph_for("drive_brake", pad_dev)["label"] == "LT", "LT/RT: trigger shape with label")
	check(InputPromptDb.glyph_for("camera_toggle", pad_dev)["label"] == "R3" and InputPromptDb.glyph_for("walk_sprint", pad_dev)["label"] == "L3" and InputPromptDb.glyph_for("@look", pad_dev)["label"] == "RS",
		"Sticks: L3/R3/RS stick shape (walk_sprint follows InputMap = L3)")
	var dp: Dictionary = InputPromptDb.glyph_for("headlight_toggle", pad_dev)
	check(dp["kind"] == "dpad" and dp["dir"] == "up" and InputPromptDb.glyph_for("blinker_left", pad_dev)["dir"] == "left", "D-Pad: cross with highlighted direction")
	check(InputPromptDb.glyph_for("game_pause", pad_dev)["label"] == "Menu", "Start: Menu pill")
	var kb: String = InputDeviceTracker.DEVICE_KEYBOARD
	check(InputPromptDb.glyph_for("drive_handbrake", kb)["label"] == "Space" and InputPromptDb.glyph_for("drive_throttle", kb)["label"] == "W" and InputPromptDb.glyph_for("@look", kb)["kind"] == "mouse",
		"Keyboard labels come from InputMap (Space / W / mouse look)")
	# InputMap を変えると案内も変わる（ハードコードしていない）
	var saved: Array[InputEvent] = InputMap.action_get_events("vehicle_enter_exit")
	InputMap.action_erase_events("vehicle_enter_exit")
	var ek := InputEventKey.new()
	ek.physical_keycode = KEY_K
	InputMap.action_add_event("vehicle_enter_exit", ek)
	check(InputPromptDb.glyph_for("vehicle_enter_exit", kb)["label"] == "K", "Rebinding InputMap changes the prompt")
	InputMap.action_erase_events("vehicle_enter_exit")
	for ev in saved:
		InputMap.action_add_event("vehicle_enter_exit", ev)
	# パッドに割り当てのない操作（道路復帰）は、パッド案内では行ごと隠し、通知文ではキー表記にする
	await set_device(pad_dev)
	var recover_visible: bool = false
	for row in hud.get_help_rows():
		if row.text_key == "PROMPT_RECOVER" and row.visible:
			recover_visible = true
	check(not recover_visible and InputPromptDb.tr_input("FEEDBACK_RESET_DISABLED_ON_FOOT") == tr("FEEDBACK_RESET_DISABLED_ON_FOOT") % "R", "Unbound pad action hidden in help; text falls back to key")
	await set_device(kb)
	# グリフは実際に大きさを持って描かれる（0×0 で見えない、を防ぐ）
	var sized: bool = true
	for row in hud.get_help_rows():
		for g in row.get_glyphs():
			if g.size.x < 10.0 or g.size.y < 10.0:
				sized = false
	check(sized, "Help glyphs have real size")


# ------------------------------------------------------------------ 7. 設定（自動 / キーボード固定 / ゲームパッド固定）

func test_settings_input_mode() -> void:
	var sm: SettingsManager = world.get_settings_manager()
	check(sm.get_input_prompt_mode() == "auto", "Default input prompt mode is auto")
	var panel: SettingsPanel = hud.get_node("RootControl/SettingsPanel") as SettingsPanel
	var btn: Button = panel.get_input_prompt_button("gamepad")
	check(btn != null and panel.get_input_prompt_button("auto") != null and panel.get_input_prompt_button("keyboard") != null, "Settings panel has Auto / Keyboard / Gamepad buttons")
	btn.pressed.emit()
	await frames(2)
	check(sm.get_input_prompt_mode() == "gamepad" and tracker.get_mode() == "gamepad" and tracker.get_device() == "gamepad", "Selecting Gamepad fixes prompts to gamepad")
	var sm2 := SettingsManager.new()
	sm2.set_settings_path_override(sm.get_settings_path())
	sm2.load_settings()
	check(sm2.get_input_prompt_mode() == "gamepad", "Input prompt mode persists in settings.cfg")
	panel.get_input_prompt_button("auto").pressed.emit()
	await frames(2)
	check(sm.get_input_prompt_mode() == "auto" and tracker.get_mode() == "auto", "Back to Auto")
	TranslationServer.set_locale(sm.get_language())


# ------------------------------------------------------------------ 8. F5 デバッグパネル

func click_control(c: Control) -> void:
	var p: Vector2 = c.get_global_rect().get_center()
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = pressed
		ev.position = p
		ev.global_position = p
		root.push_input(ev, true)
		await process_frame
	await frames(2)


func find_debug_button(key: String) -> Button:
	for c in dhud.debug_panel.find_children("*", "Button", true, false):
		if (c as Button).text == tr(key):
			return c
	return null


func test_f5_panel_driving() -> void:
	var imm: InputModeManager = world.get_input_mode_manager()
	check(mode_name() == "DRIVING" and imm.should_capture_mouse(), "Before F5: driving, mouse captured")
	await tap_key(KEY_F5)
	check(dhud.is_debug_panel_visible() and mode_name() == "MODAL_UI", "F5 opens panel as modal UI", mode_name())
	check(not imm.should_capture_mouse(), "F5 open: mouse cursor shown (not captured)")
	check(not imm.is_driving_look_allowed() and not bool(world.follow_camera.call("_is_driving_camera_controllable")), "F5 open: camera look (mouse / right stick) stopped")
	check(vehicle.is_input_blocked(), "F5 open: driving input blocked")
	dhud.console.view.select_category("player") # Phase 9-F: 人体系ボタンは「人体」タブ
	await frames(2)
	var r: Rect2 = dhud.debug_panel.get_global_rect()
	check(root.get_visible_rect().encloses(r), "F5 panel fully on screen", str(r))
	# ゲーム操作が漏れない
	var cam_mode: String = world.follow_camera.get_mode_name()
	await tap_key(KEY_C)
	await tap_key(KEY_G)
	await tap_key(KEY_F)
	check(world.follow_camera.get_mode_name() == cam_mode and not world.is_on_foot() and not hud.is_refuel_menu_visible(), "F5 open: C / G / F do not toggle camera, exit or open menus")
	# マウスでボタンを押せる
	var hp_before: int = dt.health.get_hp()
	var b_minus: Button = find_debug_button("DEBUG_DT_HP_MINUS")
	check(b_minus != null and b_minus.mouse_filter == Control.MOUSE_FILTER_STOP, "Debug buttons accept mouse")
	await click_control(b_minus)
	check(dt.health.get_hp() == hp_before - 20, "Mouse click on 'HP -20' works", "%d -> %d" % [hp_before, dt.health.get_hp()])
	# パッド（UI 決定）でも操作できる
	var b_heal: Button = find_debug_button("DEBUG_DT_HEAL")
	b_heal.grab_focus()
	var ev := InputEventAction.new()
	ev.action = "ui_accept"
	ev.pressed = true
	root.push_input(ev)
	await process_frame
	ev = InputEventAction.new()
	ev.action = "ui_accept"
	ev.pressed = false
	root.push_input(ev)
	await frames(3)
	check(dt.health.get_hp() == 100 and dhud.is_debug_panel_visible(), "Focused button activates with UI accept (gamepad/keyboard)")
	check(not world.is_on_foot() and mode_name() == "MODAL_UI", "UI accept did not trigger exit / board")
	# Esc は閉じる（ポーズは開かない）
	await tap_key(KEY_ESCAPE)
	check(not dhud.is_debug_panel_visible() and not paused and mode_name() == "DRIVING", "Esc closes F5 panel without opening pause")
	check(imm.should_capture_mouse() and not vehicle.is_input_blocked(), "After close: mouse capture and driving input restored")
	await frames(10)
	check(bool(world.follow_camera.call("_is_driving_camera_controllable")), "After close: camera look restored")
	# 閉じる直前から押しっぱなしの PB は無視される（離すまで）
	await tap_key(KEY_F5)
	var pb_before: bool = vehicle.is_parking_brake_indicator_on()
	key(KEY_SPACE, true)
	await frames(2)
	await tap_key(KEY_F5)
	await frames(6)
	check(vehicle.is_parking_brake_indicator_on() == pb_before, "Held PB key across close does not toggle PB")
	key(KEY_SPACE, false)
	await frames(4)
	# パッド B でも閉じる。F5 は F5 で閉じる
	await tap_key(KEY_F5)
	await tap_pad(JOY_BUTTON_B)
	check(not dhud.is_debug_panel_visible() and not world.is_on_foot() and mode_name() == "DRIVING", "Pad B closes F5 panel (does not exit vehicle)")
	await tap_key(KEY_F5)
	await tap_key(KEY_F5)
	check(not dhud.is_debug_panel_visible() and mode_name() == "DRIVING", "F5 toggles closed")
	# ポーズ中は開かない
	world.toggle_pause()
	await frames(3)
	await tap_key(KEY_F5)
	check(not dhud.is_debug_panel_visible(), "F5 does nothing while paused")
	world.toggle_pause()
	await frames(5)
	await set_device(InputDeviceTracker.DEVICE_KEYBOARD)


func test_f5_panel_on_foot() -> void:
	await park_here()
	var res: Dictionary = world.try_exit_vehicle()
	await frames(20)
	check(bool(res["ok"]) and world.is_on_foot(), "Setup: on foot")
	await tap_key(KEY_F5)
	check(dhud.is_debug_panel_visible() and mode_name() == "MODAL_UI" and not world.get_input_mode_manager().is_on_foot_look_allowed(), "On foot: F5 is modal, look stopped")
	var pos0: Vector3 = player.global_position
	key(KEY_W, true)
	await frames(30)
	key(KEY_W, false)
	await frames(3)
	check(player.global_position.distance_to(pos0) < 0.05, "On foot: W does not move player while F5 open", "%.3f" % player.global_position.distance_to(pos0))
	await tap_key(KEY_F5)
	check(mode_name() == "ON_FOOT" and world.get_input_mode_manager().should_capture_mouse(), "On foot: closing F5 restores walking and mouse capture")
	key(KEY_W, true)
	await frames(30)
	key(KEY_W, false)
	await frames(3)
	check(player.global_position.distance_to(pos0) > 0.5, "On foot: walking works after close")
	# 徒歩中はゲージは HP のみ（車両は F3 で確認）
	dhud.refresh_vitals()
	var snap: Dictionary = dhud.get_vitals_snapshot()
	check(bool(snap["panel_visible"]) and not bool(snap["vehicle_visible"]), "On foot: HP gauge shown, vehicle gauge hidden")


# ------------------------------------------------------------------ 9. 日英

func test_localization() -> void:
	for loc in ["en", "ja"]:
		TranslationServer.set_locale(loc)
		hud.refresh_localized_texts()
		dhud.refresh_vitals()
		await frames(3)
		var title: Label = hud.find_child("HelpPrompts", true, false).get_child(0) as Label
		var first: InputPromptRow = hud.get_help_rows()[0]
		var expect_title: String = "Controls [On foot]" if loc == "en" else "操作方法 [徒歩]"
		var expect_row: String = "Move" if loc == "en" else "移動"
		var expect_hp: String = "Body HP" if loc == "en" else "人体 HP"
		check(title.text == expect_title and first.get_text() == expect_row and dhud.hp_title_label.text == expect_hp,
			"Locale %s: help title, prompt text and gauge title translated" % loc, "%s / %s / %s" % [title.text, first.get_text(), dhud.hp_title_label.text])
	TranslationServer.set_locale("ja")


# ------------------------------------------------------------------ 10. 解像度・重なり

func hud_rects(on_foot: bool) -> Dictionary:
	var out: Dictionary = {}
	out["top_info"] = (hud.get_node("RootControl/TopInfoPanel") as Control).get_global_rect()
	out["vitals"] = dhud.vitals_panel.get_global_rect()
	out["help"] = (hud.get_node("RootControl/HelpPanel") as Control).get_global_rect()
	out["notice"] = (hud.get_node("RootControl/NoticePanel") as Control).get_global_rect()
	out["boarding"] = (hud.get_node("RootControl/BoardingPromptPanel") as Control).get_global_rect()
	if on_foot:
		out["interact"] = hud.get_facility_hud().get_layout_rect("prompt")
	else:
		out["speed"] = (hud.get_node("RootControl/SpeedPanel") as Control).get_global_rect()
		out["station"] = (hud.get_node("RootControl/StationPromptPanel") as Control).get_global_rect()
	return out


func test_layout_resolutions() -> void:
	# 最悪ケース: 車両警告を全部出す・通知 / 乗降プロンプト / 施設プロンプトを表示
	var sizes: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(1366, 768), Vector2i(1024, 600), Vector2i(2560, 1080), Vector2i(1280, 1024)]
	var orig_size: Vector2i = root.size
	var orig_aspect: Window.ContentScaleAspect = root.content_scale_aspect
	for on_foot in [true, false]:
		if not on_foot:
			var board: Dictionary = world.try_board_vehicle()
			if not bool(board.get("ok", false)):
				player.global_position = vehicle.body.global_position + vehicle.body.global_transform.basis.x * 1.8
				await frames(10)
				board = world.try_board_vehicle()
			await frames(20)
			check(not world.is_on_foot(), "Layout setup: driving")
			var st: VehicleDamageState = dt.owned_damage.state
			st.puncture_tire(0)
			st.damage_part("brakes", 70.0)
			st.damage_part("steering", 70.0)
			st.break_lamp("headlight_l")
		for aspect in [Window.CONTENT_SCALE_ASPECT_KEEP, Window.CONTENT_SCALE_ASPECT_EXPAND]:
			root.content_scale_aspect = aspect
			for sz in sizes:
				root.size = sz
				for loc in ["ja", "en"]:
					TranslationServer.set_locale(loc)
					for dev in [InputDeviceTracker.DEVICE_KEYBOARD, InputDeviceTracker.DEVICE_GAMEPAD]:
						await set_device(dev)
						hud.refresh_localized_texts()
						dhud.refresh_vitals()
						hud.show_notice(tr("FEEDBACK_EXIT_NEED_PARK_OR_PB"), true, 5.0)
						hud.set_boarding_prompt(true, tr("HUD_PROMPT_EXIT_READY") if not on_foot else tr("HUD_PROMPT_BOARD"), true)
						if on_foot:
							hud.set_interaction_prompt(true, tr("INTERACT_PROMPT_FORMAT") % [tr("INTERACT_ACTION_INFO"), tr("FACILITY_NAME_DELIVERY_DEPOT_TEST_01")], true)
						await frames(3)
						await process_frame
						var vis: Rect2 = root.get_visible_rect()
						var rects: Dictionary = hud_rects(on_foot)
						var problems: Array[String] = []
						for k in rects.keys():
							var r: Rect2 = rects[k]
							if r.size.x <= 0.0 or r.size.y <= 0.0:
								continue
							if not vis.grow(0.5).encloses(r):
								problems.append("%s off-screen %s" % [k, r])
						var keys: Array = rects.keys()
						for i in range(keys.size()):
							for j in range(i + 1, keys.size()):
								var a: Rect2 = rects[keys[i]]
								var b: Rect2 = rects[keys[j]]
								if a.size.x > 0 and b.size.x > 0 and a.grow(-0.5).intersects(b.grow(-0.5)):
									problems.append("%s overlaps %s" % [keys[i], keys[j]])
						var label: String = "Layout %s %dx%d %s %s %s" % ["foot" if on_foot else "drive", sz.x, sz.y, "expand" if aspect == Window.CONTENT_SCALE_ASPECT_EXPAND else "keep", loc, dev]
						check(problems.is_empty(), label + ": all HUD panels on screen, no overlaps", "; ".join(problems))
	root.content_scale_aspect = orig_aspect
	root.size = orig_size
	hud.set_boarding_prompt(false)
	hud.set_interaction_prompt(false)
	dt.debug_repair_owned()
	TranslationServer.set_locale("ja")
	await set_device(InputDeviceTracker.DEVICE_KEYBOARD)
