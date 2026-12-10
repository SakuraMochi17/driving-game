extends SceneTree
## Phase 9-C 緊急補修: パーキングブレーキ (PB) 入力イベント経路の回帰テスト
## - PB 状態を直接書き換えず、InputEventKey / InputEventJoypadButton を Input.parse_input_event() で注入し、
##   Godot の Viewport 入力経路（_input → _unhandled_input）を通して検証する。
## - 注入イベントでの検証であり、物理デバイスからの実入力は Windows 実機で別途確認する。
## 統合車両物理 (デフォルト) および --legacy-physics 両方式で実行可能

const WORLD_SCENE := preload("res://scenes/world/main_test_world.tscn")

var passed: int = 0
var failed: int = 0
var world: Node
var vehicle: PlayableVehicle
var hud: DrivingHud
var player: PlayerController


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


func key(kc: Key, pressed: bool, echo: bool = false) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = kc
	ev.keycode = kc
	ev.unicode = 32 if kc == KEY_SPACE else 0
	ev.pressed = pressed
	ev.echo = echo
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


func pb() -> bool:
	return vehicle.is_parking_brake_engaged()


## 内部状態・HUD 表示が一致しているか
func pb_consistent(expected: bool) -> bool:
	var text: String = hud.get_displayed_parking_brake_text()
	var text_ok: bool = text.contains("ON") if expected else text.contains("OFF")
	return pb() == expected and hud.is_parking_brake_indicator_visible() == expected and text_ok


func pb_detail() -> String:
	return "pb=%s hud='%s' indicator=%s" % [pb(), hud.get_displayed_parking_brake_text(), hud.is_parking_brake_indicator_visible()]


## フットブレーキ (S) を踏みながら別キーを押す（エンジン始動・シフト操作用）
func tap_with_brake(kc: Key) -> void:
	key(KEY_S, true)
	await frames(4)
	await tap_key(kc)
	await frames(4)
	key(KEY_S, false)
	await frames(4)


func shift_to(target: String) -> void:
	var order := ["P", "R", "N", "D"]
	for _i in range(5):
		var cur: int = order.find(vehicle.get_shift_position_name())
		var tgt: int = order.find(target)
		if cur == tgt or cur < 0:
			return
		await tap_with_brake(KEY_E if cur < tgt else KEY_Q)


## Space 1 回押下で PB が反転し、内部・HUD が一致することを確認
func expect_space_toggle(label: String) -> void:
	var before: bool = pb()
	await tap_key(KEY_SPACE)
	check(pb() == (not before) and pb_consistent(not before), "%s: Space toggles PB %s -> %s" % [label, before, not before], pb_detail())


func run() -> void:
	var legacy: bool = "--legacy-physics" in OS.get_cmdline_user_args()
	print("Phase 9-C PB input test (%s physics)" % ("legacy" if legacy else "integrated"))
	world = WORLD_SCENE.instantiate()
	root.add_child(world)
	await frames(60)
	vehicle = world.vehicle
	hud = world.hud
	player = world.get_player()

	# 1. ゲーム開始直後（P レンジ・エンジン OFF）
	check(world.get_input_mode_manager().get_mode_name() == "DRIVING", "Starts in DRIVING mode")
	check(root.get_viewport().gui_get_focus_owner() == null, "No GUI control holds focus at start (Space is also ui_accept)")
	await expect_space_toggle("Game start (1st press)")
	await expect_space_toggle("Game start (re-press after release)")

	# 2. 長押し・キーリピート: 押下 1 回 + echo 多数で 1 回だけ反転
	var before_hold: bool = pb()
	key(KEY_SPACE, true)
	await frames(3)
	for _i in range(12):
		key(KEY_SPACE, true, true)
		await frames(2)
	key(KEY_SPACE, false)
	await frames(3)
	await process_frame
	check(pb() == (not before_hold) and pb_consistent(not before_hold), "Long press with key repeat toggles exactly once", pb_detail())
	await expect_space_toggle("After long press")

	# 3. P レンジ（エンジン ON）・D レンジでの作動/解除と実際の走行状態
	if pb():
		await tap_key(KEY_SPACE)
	await tap_with_brake(KEY_I)
	await frames(90)
	check(vehicle.is_engine_running() and vehicle.get_shift_position_name() == "P", "Engine started via key events in P")
	await expect_space_toggle("P range engine ON (engage)")
	await expect_space_toggle("P range engine ON (release)")
	check(vehicle.get_shift_position_name() == "P", "P range stays independent of PB toggles")

	await tap_key(KEY_SPACE)  # PB ON
	await shift_to("D")
	check(vehicle.get_shift_position_name() == "D" and pb(), "D range with PB ON")
	await frames(120)
	var held_speed: float = absf(vehicle.get_display_speed_kmh())
	check(held_speed < 0.5, "D range + PB ON: vehicle held stationary", "%.2f km/h" % held_speed)
	await expect_space_toggle("D range (release)")
	await frames(180)
	var creep_speed: float = absf(vehicle.get_display_speed_kmh())
	check(creep_speed > 0.5, "D range + PB OFF: vehicle creeps forward (not held)", "%.2f km/h" % creep_speed)
	await expect_space_toggle("D range (engage while creeping)")
	await frames(240)
	var stop_speed: float = absf(vehicle.get_display_speed_kmh())
	check(stop_speed < 1.0, "D range + PB re-engaged: vehicle brought to stop", "%.2f km/h" % stop_speed)
	await shift_to("P")
	check(vehicle.get_shift_position_name() == "P", "Back to P range")

	# 4. 降車（自動 PB）・再乗車直後・5 秒後
	if pb():
		await tap_key(KEY_SPACE)
	check(not pb(), "PB OFF before exit")
	await tap_key(KEY_G)
	await frames(30)
	check(world.is_on_foot() and pb_consistent(true), "Exit auto-engages PB", pb_detail())

	# 徒歩中の Space はジャンプ。PB は変化しない
	var y0: float = player.global_position.y
	key(KEY_SPACE, true)
	var max_y: float = y0
	for _i in range(20):
		await physics_frame
		max_y = maxf(max_y, player.global_position.y)
	key(KEY_SPACE, false)
	await frames(60)
	check(max_y > y0 + 0.2, "On foot: Space jumps", "rise=%.2f m" % (max_y - y0))
	check(pb_consistent(true), "On foot: Space does not change vehicle PB", pb_detail())
	await tap_pad(JOY_BUTTON_X)
	await frames(60)
	check(pb_consistent(true), "On foot: Pad X does not change vehicle PB", pb_detail())

	await tap_key(KEY_G)
	await frames(10)
	check(not world.is_on_foot() and pb_consistent(true), "Re-board keeps PB engaged", pb_detail())
	await expect_space_toggle("Immediately after re-board (release)")
	await expect_space_toggle("Immediately after re-board (engage)")

	await tap_key(KEY_G)
	await frames(30)
	await tap_key(KEY_G)
	await frames(300)
	check(not world.is_on_foot(), "Re-boarded again and waited 5 s")
	await expect_space_toggle("5 s after re-board (release)")
	await expect_space_toggle("5 s after re-board (engage)")

	# 4b. Space を押したまま乗車 → 持ち越し入力は無視、離してから押せば反転（永久ブロックしない）
	await tap_key(KEY_G)
	await frames(30)
	var pb_carry: bool = pb()
	key(KEY_SPACE, true)
	await frames(5)
	await tap_key(KEY_G)
	for _i in range(10):
		key(KEY_SPACE, true, true)
		await frames(2)
	check(not world.is_on_foot() and pb() == pb_carry, "Space held across boarding: carried-over hold ignored", pb_detail())
	key(KEY_SPACE, false)
	await frames(3)
	await expect_space_toggle("After releasing carried-over Space")

	# 5. 車両リセット (R) 後
	await tap_key(KEY_R)
	await frames(60)
	await expect_space_toggle("After vehicle reset (1st)")
	await expect_space_toggle("After vehicle reset (2nd)")

	# 6. ポーズメニュー開閉: 表示中は誤操作しない、閉じた後は操作可能
	await tap_key(KEY_ESCAPE)
	await process_frame
	check(paused and hud.is_pause_visible(), "Pause menu opened via Esc")
	var pb_paused: bool = pb()
	await tap_key(KEY_SPACE)
	check(pb() == pb_paused, "Space while paused does not toggle PB", pb_detail())
	# Space は ui_accept でもあるため、フォーカス中の「再開」ボタンを決定してポーズが閉じる場合がある（UI 操作として正常）
	var resumed_by_space: bool = not paused
	if paused:
		await tap_key(KEY_ESCAPE)
	await frames(15)
	check(not paused and not hud.is_pause_visible(), "Pause menu closed (%s)" % ("Space = Resume button" if resumed_by_space else "Esc"))
	check(pb() == pb_paused, "Closing pause menu does not toggle PB", pb_detail())
	check(root.get_viewport().gui_get_focus_owner() == null, "No GUI focus left after closing pause menu")
	await expect_space_toggle("After pause menu close")

	# 7. Xbox X ボタン相当（JOY_BUTTON_X）
	await tap_pad(JOY_BUTTON_X)
	await frames(2)
	check(pb_consistent(true) or pb_consistent(false), "Pad X keeps internal/HUD consistent", pb_detail())
	var before_pad: bool = pb()
	await tap_pad(JOY_BUTTON_X)
	check(pb() == (not before_pad) and pb_consistent(not before_pad), "Pad X toggles PB", pb_detail())
	await tap_key(KEY_G)
	await frames(30)
	await tap_key(KEY_G)
	await frames(10)
	before_pad = pb()
	await tap_pad(JOY_BUTTON_X)
	check(pb() == (not before_pad), "Pad X toggles PB right after re-board", pb_detail())

	# 8. セーブ → ロード（つづきから相当）後
	if not pb():
		await tap_key(KEY_SPACE)
	world.perform_manual_save()
	await frames(5)
	var load_res: Dictionary = world.perform_load_game()
	await frames(20)
	check(bool(load_res.get("ok", false)) and pb_consistent(true), "Load restores PB ON", pb_detail())
	await expect_space_toggle("After load (release)")

	print("Phase 9-C PB input: PASS=%d FAIL=%d" % [passed, failed])
	quit(0 if failed == 0 else 1)
