extends SceneTree
## Phase 9-F 生活・経済・施設・復旧・地図・配送 自動検証スイート
## - 経済（負債・二重請求防止）、生活ステータス、インベントリ、積載、配送案件、サービス（購入・睡眠・治療・救急搬送・修理・レッカー・緊急給油）、
##   室内の出入りと UI 入力、地図データ、デバッグコンソール（F5 集約）、セーブ往復。
## 統合車両物理 (デフォルト) および --legacy-physics 両方式で実行可能

const WORLD_SCENE := preload("res://scenes/world/main_test_world.tscn")

var passed: int = 0
var failed: int = 0
var world: WorldManager
var life: LifeCoordinator
var econ: EconomySystem
var clock: GameClock
var legacy: bool = false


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


func tap_key(kc: Key) -> void:
	key(kc, true)
	await frames(3)
	key(kc, false)
	await frames(3)
	await process_frame


func run() -> void:
	legacy = "--legacy-physics" in OS.get_cmdline_user_args()
	print("Phase 9-F life/economy test (%s physics)" % ("legacy" if legacy else "integrated"))
	world = WORLD_SCENE.instantiate() as WorldManager
	root.add_child(world)
	await frames(60)
	life = world.get_life()
	econ = world.get_economy_system()
	clock = world.get_game_clock()
	check(life != null, "LifeCoordinator is created")
	if life == null:
		print("Phase 9-F life/economy: PASS=%d FAIL=%d" % [passed, failed])
		quit(1)
		return
	await test_data_and_translations()
	await test_economy()
	await test_life_stats()
	await test_inventory()
	await test_cargo_and_jobs()
	await test_services_basic()
	await test_rescue_and_repair()
	await test_interiors_and_ui()
	await test_map()
	await test_input_contexts_and_pause_menu()
	await test_ui_layout()
	await test_graphics_settings()
	await test_debug_console()
	await test_save_roundtrip()
	print("Phase 9-F life/economy: PASS=%d FAIL=%d" % [passed, failed])
	quit(0 if failed == 0 else 1)


func reset_world_state() -> void:
	econ.apply_save_state({"balance_yen": 30000, "transactions": []})
	life.life.stats.reset()
	life.inventory.clear()
	life.cargo.clear()
	life.jobs.reset()
	life.services.daily_ration_day = -1


# ---------------------------------------------------------------------------
func test_data_and_translations() -> void:
	# 全体地図（View / Back）はパッドにも割り当てる。持ち物・ロードサービス・地図の向き・ミニマップ倍率はキーボードのショートカットで、
	# パッドではポーズメニュー / 地図画面のボタンから使う（十字キーは灯火類操作のまま）
	for a in ["map_toggle", "inventory_toggle", "roadside_menu", "map_orient_toggle", "minimap_zoom_cycle"]:
		var has_key: bool = false
		var has_pad: bool = false
		for ev in InputMap.action_get_events(a):
			has_key = has_key or ev is InputEventKey
			has_pad = has_pad or ev is InputEventJoypadButton
		check(has_key, "Action has keyboard binding: " + a)
		check(has_pad == (a == "map_toggle"), "Only map_toggle has a gamepad binding (others via menus): " + a)
		check(not InputPromptDb.glyph_for(a, InputDeviceTracker.DEVICE_KEYBOARD).is_empty(), "Keyboard prompt glyph exists: " + a)
	check(not InputPromptDb.glyph_for("map_toggle", InputDeviceTracker.DEVICE_GAMEPAD).is_empty(), "Gamepad prompt glyph exists: map_toggle")
	# 灯火類は十字キーのまま（9-F で奪っていない）
	var lamp_pad: Dictionary = {"headlight_toggle": JOY_BUTTON_DPAD_UP, "hazard_toggle": JOY_BUTTON_DPAD_DOWN, "blinker_left": JOY_BUTTON_DPAD_LEFT, "blinker_right": JOY_BUTTON_DPAD_RIGHT}
	for a in lamp_pad.keys():
		var found: bool = false
		for ev in InputMap.action_get_events(a):
			if ev is InputEventJoypadButton and (ev as InputEventJoypadButton).button_index == int(lamp_pad[a]):
				found = true
		check(found, "Lamp action keeps its D-pad binding: " + a)
	check(LifeData.item_ids().size() >= 6, "Item data loaded (data-driven)")
	check(LifeData.job_ids().size() >= 3, "Delivery job templates loaded")
	TranslationServer.set_locale("ja")
	var ja_ok: bool = true
	var en_ok: bool = true
	var keys: Array[String] = ["INV_TITLE", "SHOP_CHECKOUT", "HOSP_TREAT", "JOB_TITLE", "MAP_TITLE", "RS_TITLE", "REPAIR_ALL", "BED_SLEEP", "ITEM_ONIGIRI", "JOB_CITY_LOOP", "HUD_LIFE_FATIGUE"]
	for k in keys:
		if TranslationServer.translate(k) == k:
			ja_ok = false
	TranslationServer.set_locale("en")
	for k in keys:
		var t: String = TranslationServer.translate(k)
		if t == k or t == "":
			en_ok = false
	TranslationServer.set_locale("ja")
	check(ja_ok and en_ok, "Key UI strings exist in JA and EN")
	for id in LifeData.item_ids():
		var nk: String = str(LifeData.item(id).get("name_key", ""))
		if TranslationServer.translate(nk) == nk:
			check(false, "Item name translated: " + id)
	check(not InputMap.has_action("hud_debug_toggle"), "Old debug-only F3 action removed")
	for a in ["map_toggle", "inventory_toggle", "roadside_menu", "map_orient_toggle", "minimap_zoom_cycle"]:
		check(InputMap.has_action(a), "Input action exists: " + a)


func test_economy() -> void:
	reset_world_state()
	check(econ.get_balance_yen() == 30000, "Initial balance is 30,000")
	var r: Dictionary = econ.record_expense(40000, "shop_purchase", "x", "too much", "t1", {})
	check(not bool(r.get("ok", true)) and econ.get_balance_yen() == 30000, "Normal expense never goes negative")
	var r2: Dictionary = econ.record_rescue_expense(35000, "hospital_treatment", "h", "treat", "t2", {})
	check(bool(r2.get("ok", false)) and econ.get_balance_yen() == -5000 and econ.is_in_debt() and econ.get_debt_yen() == 5000, "Rescue expense may create debt")
	var r3: Dictionary = econ.record_rescue_expense(100, "shop_purchase", "x", "bad type", "t3", {})
	check(not bool(r3.get("ok", true)) and econ.get_balance_yen() == -5000, "Debt path rejects non-whitelisted types")
	var r4: Dictionary = econ.record_expense(1, "shop_purchase", "x", "debt shop", "t4", {})
	check(not bool(r4.get("ok", true)), "Cannot shop while in debt")
	econ.record_income(7000, "delivery_reward", "d", "pay", "t5", {})
	check(econ.get_balance_yen() == 2000 and not econ.is_in_debt(), "Income clears debt (no interest)")
	check(econ.begin_pending("p1", {"k": 1}) and not econ.begin_pending("p1", {}), "Pending tx cannot start twice")
	check(econ.has_pending("p1"), "Pending tx tracked")
	econ.complete_pending("p1")
	check(not econ.has_pending("p1"), "Pending tx completes")


func test_life_stats() -> void:
	reset_world_state()
	var s: LifeStats = life.life.stats
	check(s.satiety >= 80.0 and s.hydration >= 80.0 and s.fatigue < 20.0, "Initial life stats are healthy")
	var a: float = s.satiety
	s.advance(3600.0, "idle")
	check(s.satiety < a, "Satiety decreases with time")
	var f0: float = s.fatigue
	s.advance(3600.0, "run")
	var f_run: float = s.fatigue - f0
	s.reset()
	f0 = s.fatigue
	s.advance(3600.0, "idle")
	check(f_run > s.fatigue - f0, "Running tires faster than idling")
	s.reset()
	s.advance(3600.0, "sleep")
	check(s.fatigue <= 0.01, "Sleeping recovers fatigue")
	s.satiety = 0.0
	s.hydration = 0.0
	s.advance(3600.0 * 3.0, "idle")
	check(s.take_pending_hp_loss() > 0, "Starvation/dehydration produce HP loss")
	s.reset()
	s.fatigue = 95.0
	var sc: Dictionary = s.get_movement_scales()
	check(float(sc["walk"]) < 1.0 and float(sc["jump"]) < 1.0, "High fatigue lowers physical ability")
	s.restore_state({"satiety": "x", "hydration": 1e30, "fatigue": -5})
	check(s.satiety >= 0.0 and s.satiety <= 100.0 and s.hydration <= 100.0 and s.fatigue >= 0.0, "Corrupted life data is sanitized")
	s.reset()
	# 強制居眠り・操舵介入が無いこと: ビークル入力ブロックは疲労で変わらない
	s.fatigue = 100.0
	await frames(5)
	check(not world.vehicle.is_input_blocked() or world.is_on_foot() or world._is_modal_ui_open(), "Max fatigue does not block driving input (no forced dozing)")
	s.reset()


func test_inventory() -> void:
	reset_world_state()
	var inv: ItemInventory = life.inventory
	check(bool(inv.add("onigiri", 2)["ok"]) and inv.get_count("onigiri") == 2, "Inventory add")
	check(not bool(inv.add("no_such", 1)["ok"]), "Unknown item rejected")
	var before: float = inv.get_total_weight_kg()
	var big: Dictionary = inv.add("bento", 999)
	check(not bool(big["ok"]) and is_equal_approx(inv.get_total_weight_kg(), before), "Over-capacity add is atomic")
	life.life.stats.satiety = 50.0
	var ures: Dictionary = life.services.use_item("onigiri", true)
	check(bool(ures["ok"]) and inv.get_count("onigiri") == 1 and life.life.stats.satiety > 50.0, "Eating consumes item and recovers satiety")
	var dres: Dictionary = life.services.use_item("onigiri", false)
	check(not bool(dres["ok"]) and inv.get_count("onigiri") == 1, "Cannot eat while driving")
	life.life.stats.satiety = 100.0
	var wres: Dictionary = life.services.use_item("onigiri", true)
	check(not bool(wres["ok"]) and inv.get_count("onigiri") == 1, "Item not wasted when already full")
	check(bool(inv.discard("onigiri", 1)["ok"]) and inv.get_count("onigiri") == 0, "Discard removes item")
	var st: Dictionary = {"items": {"onigiri": 3, "evil": 5, "water": -4}}
	inv.restore_state(st)
	check(inv.get_count("onigiri") == 3 and inv.get_count("evil") == 0 and inv.get_count("water") == 0, "Inventory restore sanitizes unknown/negative")
	inv.clear()


func test_cargo_and_jobs() -> void:
	reset_world_state()
	var jobs: DeliveryJobSystem = life.jobs
	var resolver: Callable = life._resolve_dest_type
	var ar: Dictionary = jobs.accept("city_loop", resolver, life.cargo)
	check(bool(ar["ok"]) and jobs.has_active(), "Accept job at depot (no fee)")
	check(econ.get_balance_yen() == 30000, "Accepting a job costs nothing")
	check(not bool(jobs.accept("short_hop", resolver, life.cargo)["ok"]), "Only one active job at a time")
	var lr: Dictionary = jobs.load_into_cargo(life.cargo)
	check(bool(lr["ok"]) and life.cargo.get_parcel_ids().size() == 4, "Multiple parcels loaded into vehicle cargo")
	check(life.cargo.get_weight_kg() <= life.cargo.get_max_weight_kg(), "Cargo weight within capacity")
	var pids: Array = life.cargo.get_parcel_ids()
	var first: Dictionary = life.cargo.get_parcel(pids[0])
	var dest: String = str(first["dest_facility_id"])
	var tk: Dictionary = jobs.take_out(str(pids[0]), life.cargo)
	check(bool(tk["ok"]) and not jobs.get_carried_id().is_empty(), "Take out a parcel (carried)")
	check(not bool(jobs.take_out(str(pids[1]), life.cargo)["ok"]), "Cannot carry two parcels")
	var wrong: String = ""
	for f in world.get_facility_registry().get_all():
		if f.facility_id != dest:
			wrong = f.facility_id
			break
	var bal: int = econ.get_balance_yen()
	check(not bool(jobs.deliver(wrong, econ, {})["ok"]) and econ.get_balance_yen() == bal, "Wrong destination pays nothing")
	var d1: Dictionary = jobs.deliver(dest, econ, {})
	check(bool(d1["ok"]) and econ.get_balance_yen() == bal + int(first["reward_yen"]), "Delivery pays the reward once")
	var d2: Dictionary = jobs.deliver(dest, econ, {})
	check(not bool(d2["ok"]) and econ.get_balance_yen() == bal + int(first["reward_yen"]), "Double delivery does not double-pay")
	var prog: Dictionary = jobs.get_progress()
	check(int(prog["delivered"]) == 1 and int(prog["total"]) == 4, "Progress is tracked")
	var cr: Dictionary = jobs.cancel(life.cargo)
	check(bool(cr["ok"]) and not jobs.has_active() and life.cargo.get_parcel_ids().is_empty(), "Cancel returns undelivered parcels and clears job")
	check(econ.get_balance_yen() == bal + int(first["reward_yen"]), "Cancel keeps earned pay and charges nothing")
	# 容量超過
	var tiny := CargoHold.new("v")
	check(tiny.get_max_weight_kg() > 0.0, "Cargo capacity per vehicle id")
	# 乗車時に手持ち荷物が荷台へ戻る
	reset_world_state()
	jobs.accept("short_hop", resolver, life.cargo)
	jobs.load_into_cargo(life.cargo)
	var p0: String = str(life.cargo.get_parcel_ids()[0])
	jobs.take_out(p0, life.cargo)
	life.on_player_boarded()
	check(jobs.get_carried_id().is_empty() and life.cargo.get_parcel_ids().has(p0), "Boarding returns carried parcel to cargo")
	jobs.cancel(life.cargo)


func test_services_basic() -> void:
	reset_world_state()
	var sv: FacilityServices = life.services
	var cart: Dictionary = {"onigiri": 2, "water": 1}
	var total: int = LifeData.item_price("onigiri") * 2 + LifeData.item_price("water")
	var b: Dictionary = sv.buy("store_test_01", cart)
	check(bool(b["ok"]) and econ.get_balance_yen() == 30000 - total and life.inventory.get_count("onigiri") == 2, "Buy charges once and stores items")
	var bal: int = econ.get_balance_yen()
	check(not bool(sv.buy("store_test_01", {"no_such": 1})["ok"]) and econ.get_balance_yen() == bal, "Cannot buy out-of-stock item")
	econ.dev_force_balance_yen(10)
	var poor: Dictionary = sv.buy("store_test_01", {"bento": 1})
	check(not bool(poor["ok"]) and econ.get_balance_yen() == 10 and life.inventory.get_count("bento") == 0, "Insufficient funds: nothing bought, no debt")
	econ.dev_force_balance_yen(30000)
	# HOME
	var w: Dictionary = sv.home_drink_water()
	life.life.stats.hydration = 20.0
	w = sv.home_drink_water()
	check(bool(w["ok"]) and life.life.stats.hydration > 20.0, "HOME water is free")
	life.life.stats.satiety = 20.0
	var r1: Dictionary = sv.home_daily_ration()
	var r2: Dictionary = sv.home_daily_ration()
	check(bool(r1["ok"]) and not bool(r2["ok"]), "HOME ration once per game day")
	# 睡眠（時間進行は 1 回・二重課金なし）
	reset_world_state()
	var ctx_vehicle: PlayableVehicle = world.vehicle
	if ctx_vehicle.is_engine_running():
		ctx_vehicle.set_input_blocked(false)
	life.life.stats.fatigue = 80.0
	var t0: float = clock.get_total_elapsed_game_seconds()
	var bal0: int = econ.get_balance_yen()
	var sl: Dictionary = sv.sleep_at("home_test_01", "home", 8.0)
	if not bool(sl["ok"]):
		check(str(sl["reason_key"]) == "SVC_ERR_ENGINE_ON", "Home sleep requires engine off", str(sl))
		ctx_vehicle.call("_force_stop_engine_internal") if not legacy else null
	else:
		check(true, "Home sleep ok")
	var t1: float = clock.get_total_elapsed_game_seconds()
	if t1 == t0:
		sl = sv.sleep_at("home_test_01", "home", 8.0)
		t1 = clock.get_total_elapsed_game_seconds()
	check(bool(sl.get("ok", false)) and absf((t1 - t0) - 8.0 * 3600.0) < 5.0, "Sleep advances game time exactly once", "%.1f h" % ((t1 - t0) / 3600.0))
	check(econ.get_balance_yen() == bal0 and life.life.stats.fatigue < 40.0, "Home sleep is free and recovers fatigue")
	var l0: int = econ.get_balance_yen()
	var ls: Dictionary = sv.sleep_at("lodging_test_01", "lodging", 4.0)
	check(bool(ls.get("ok", false)) and econ.get_balance_yen() == l0 - ServiceQuotes.lodging_cost_yen(4.0), "Lodging charges exactly once")
	econ.dev_force_balance_yen(100)
	var l1: int = econ.get_balance_yen()
	var lp: Dictionary = sv.sleep_at("lodging_test_01", "lodging", 4.0)
	check(not bool(lp.get("ok", true)) and econ.get_balance_yen() == l1, "Lodging cannot go into debt")
	econ.dev_force_balance_yen(30000)
	# 通常治療
	var hp_ok: bool = world.get_damage_traffic().health.get_hp() > 0
	check(hp_ok, "Player alive for treatment test")
	world.get_damage_traffic().health.debug_set_hp(60)
	var hb: int = econ.get_balance_yen()
	var tr: Dictionary = sv.treat_normal("hospital_test_01")
	check(bool(tr.get("ok", false)) and world.get_damage_traffic().health.get_hp() == 100 and econ.get_balance_yen() < hb, "Hospital treatment heals and charges once")
	var tr2: Dictionary = sv.treat_normal("hospital_test_01")
	check(not bool(tr2.get("ok", true)), "Healthy player cannot be double-billed for treatment")


func test_rescue_and_repair() -> void:
	reset_world_state()
	var dt: DamageTrafficCoordinator = world.get_damage_traffic()
	var sv: FacilityServices = life.services
	life.life.stats.satiety = 3.0
	life.life.stats.hydration = 3.0
	var bal: int = econ.get_balance_yen()
	dt.health.debug_set_hp(0)
	await frames(3)
	var info: Dictionary = dt.health.get_incapacitation_info()
	await frames(150) # コーディネーターが倒れた演出のあとに自動で搬送を 1 回実行する
	check(dt.health.get_hp() == 100, "Automatic rescue: discharged at HP 100")
	var charged: int = bal - econ.get_balance_yen()
	check(charged > 0 and charged >= LifeData.integer("hospital.rescue_transport_yen", 3000), "Rescue charged transport + treatment once", str(charged))
	check(life.life.stats.satiety >= 30.0 and life.life.stats.hydration >= 30.0, "Discharge minimums prevent immediate re-collapse")
	check(world.is_on_foot() and life.panel.is_open() and life.panel_kind == "rescue_result", "Player is on foot after discharge; summary dialog shown")
	var again: Dictionary = sv.perform_rescue(info)
	check(not bool(again.get("ok", true)) and bal - econ.get_balance_yen() == charged, "Same incapacitation event is not billed twice")
	life.close_all_panels()
	await frames(5)
	# 負債での搬送
	reset_world_state()
	econ.dev_force_balance_yen(100)
	dt.health.debug_set_hp(0)
	await frames(150)
	check(dt.health.get_hp() == 100 and econ.is_in_debt(), "Rescue allowed into debt")
	life.close_all_panels()
	await frames(5)
	econ.dev_force_balance_yen(30000)
	await test_rescue_routing()
	await test_repair()
	await test_roadside()
	await test_time_skip_requires_engine_off()


func place_vehicle(pos: Vector3, yaw_deg: float = 0.0) -> void:
	# 統合物理では global_transform の直接代入が反映されないため、車両自身の即時テレポートを使う
	var b: RigidBody3D = world.vehicle.body
	b.call("_teleport_body_immediate", Transform3D(Basis(Vector3.UP, deg_to_rad(yaw_deg)), pos))
	await frames(15)


func vehicle_near_facility(facility_id: String, radius: float) -> bool:
	var d: FacilityDefinition = world.get_facility_registry().get_by_id(facility_id)
	var p: Vector3 = world.vehicle.body.global_position
	return Vector2(p.x - d.vehicle_park_position.x, p.z - d.vehicle_park_position.z).length() <= radius


## 救急搬送の振り分け: 車両関与 → 整備工場 / 非関与 → HOME / 既に搬送先にいれば動かさず車両搬送料なし
func test_rescue_routing() -> void:
	var dt: DamageTrafficCoordinator = world.get_damage_traffic()
	var sv: FacilityServices = life.services
	var far := Vector3(60.0, 0.5, 92.0)
	var q0: Dictionary = ServiceQuotes.rescue_quote(-1.0)
	for case in [["shop", true, "repair_shop_test_01"], ["home", false, "home_test_01"]]:
		reset_world_state()
		await place_vehicle(far)
		dt.owned_damage.debug_damage_part("body", 25.0)
		var body0: float = dt.owned_damage.state.body_health
		dt.health.health.hp = 0
		var bal: int = econ.get_balance_yen()
		var r: Dictionary = sv.perform_rescue({"event_id": "t_" + str(case[0]), "owned_vehicle_involved": case[1]})
		await frames(15)
		check(bool(r.get("ok", false)) and dt.health.get_hp() == 100, "Rescue (%s): discharged" % case[0], str(r.get("reason_key", "")))
		check(bool(r.get("vehicle_moved", false)) and vehicle_near_facility(str(case[2]), 12.0), "Rescue (%s): vehicle taken to %s" % [case[0], case[2]], str(r.get("vehicle_destination_id", "")))
		check(int(r.get("tow_yen", 0)) > 0 and int(r["charged_yen"]) == int(r["transport_yen"]) + int(r["treatment_yen"]) + int(r["tow_yen"]), "Rescue (%s): transport, treatment and vehicle tow billed separately" % case[0])
		check(bal - econ.get_balance_yen() == int(r["charged_yen"]), "Rescue (%s): balance matches the bill exactly" % case[0])
		check(is_equal_approx(dt.owned_damage.state.body_health, body0), "Rescue (%s): transport alone does not repair damage" % case[0])
		var again: Dictionary = sv.perform_rescue({"event_id": "t_" + str(case[0]), "owned_vehicle_involved": case[1]})
		check(not bool(again.get("ok", true)) and bal - econ.get_balance_yen() == int(r["charged_yen"]), "Rescue (%s): second call is not billed" % case[0])
	# すでに搬送先にいる場合は動かさず、車両搬送料を請求しない
	reset_world_state()
	var home_def: FacilityDefinition = world.get_facility_registry().get_by_id("home_test_01")
	await place_vehicle(home_def.vehicle_park_position + Vector3(0, 0.4, 0), home_def.vehicle_park_yaw_deg)
	dt.health.health.hp = 0
	var bal2: int = econ.get_balance_yen()
	var r2: Dictionary = sv.perform_rescue({"event_id": "t_parked", "owned_vehicle_involved": false})
	check(bool(r2.get("ok", false)) and not bool(r2.get("vehicle_moved", true)) and int(r2.get("tow_yen", -1)) == 0, "Rescue: vehicle already at destination -> not moved, no tow fee")
	check(bal2 - econ.get_balance_yen() == int(q0["transport_yen"]) + int(q0["treatment_yen"]), "Rescue: only transport + treatment billed when already parked")
	# 手元の荷物は搬送後も失われない
	reset_world_state()
	life.jobs.accept("short_hop", life._resolve_dest_type, life.cargo)
	life.jobs.load_into_cargo(life.cargo)
	var pid: String = str(life.cargo.get_parcel_ids()[0])
	life.jobs.take_out(pid, life.cargo)
	dt.health.health.hp = 0
	sv.perform_rescue({"event_id": "t_cargo", "owned_vehicle_involved": true})
	check(life.cargo.get_parcel_ids().has(pid) and life.jobs.get_carried_id().is_empty() and life.jobs.has_active(), "Rescue keeps the job and returns the carried parcel to cargo")
	life.jobs.cancel(life.cargo)


func test_repair() -> void:
	reset_world_state()
	var dt: DamageTrafficCoordinator = world.get_damage_traffic()
	var sv: FacilityServices = life.services
	var shop_def: FacilityDefinition = world.get_facility_registry().get_by_id("repair_shop_test_01")
	dt.owned_damage.repair_all("test")
	dt.owned_damage.debug_damage_part("body", 40.0)
	dt.owned_damage.debug_puncture(0)
	dt.owned_damage.debug_break_lamp("tail_l")
	var st: VehicleDamageState = dt.owned_damage.state
	check(ServiceQuotes.repair_quote(st)["needs_repair"], "Damage injected; quote needs repair")
	# 工場から離れていると修理できない
	await place_vehicle(Vector3(60.0, 0.5, 92.0))
	var far_res: Dictionary = sv.repair("repair_shop_test_01", [])
	check(not bool(far_res.get("ok", true)) and str(far_res["reason_key"]) == "REPAIR_ERR_VEHICLE_FAR", "Repair requires the vehicle at the shop", str(far_res) + " pos=" + str(world.vehicle.body.global_position))
	await place_vehicle(shop_def.interaction_position + Vector3(0, 0.6, 3.0))
	# 部位別: タイヤ 1 本だけ
	var qt: Dictionary = ServiceQuotes.repair_quote(st, ["tire_fl"])
	var rb: int = econ.get_balance_yen()
	var rp: Dictionary = sv.repair("repair_shop_test_01", ["tire_fl"])
	check(bool(rp.get("ok", false)) and not st.tire_punctured[0] and econ.get_balance_yen() == rb - int(qt["total_cost_yen"]), "Part repair: tire fixed, charged its quote once", str(rp.get("reason_key", "")))
	check(st.body_health < 100.0 and st.is_lamp_broken("tail_l"), "Part repair leaves other parts damaged", "body=%.1f lamp=%s" % [st.body_health, str(st.is_lamp_broken("tail_l"))])
	# 全修理
	var qa: Dictionary = ServiceQuotes.repair_quote(st)
	var t0: float = clock.get_total_elapsed_game_seconds()
	rb = econ.get_balance_yen()
	var ra: Dictionary = sv.repair("repair_shop_test_01", [])
	var dt_h: float = (clock.get_total_elapsed_game_seconds() - t0) / 3600.0
	check(bool(ra.get("ok", false)) and not st.has_any_damage() and econ.get_balance_yen() == rb - int(qa["total_cost_yen"]), "Full repair: all parts restored, charged the quote once")
	check(absf(dt_h - float(qa["hours"])) < 0.05, "Full repair advances game time by the estimate exactly once", "%.2f vs %.2f h" % [dt_h, float(qa["hours"])])
	var rb2: int = econ.get_balance_yen()
	check(not bool(sv.repair("repair_shop_test_01", [])["ok"]) and econ.get_balance_yen() == rb2, "Nothing to repair: no second charge")
	# 修理は負債でも受けられる（進行不能の防止）
	dt.owned_damage.debug_damage_part("engine", 50.0)
	econ.dev_force_balance_yen(100)
	var rd: Dictionary = sv.repair("repair_shop_test_01", [])
	check(bool(rd.get("ok", false)) and econ.is_in_debt(), "Repair may push the balance into debt")
	econ.dev_force_balance_yen(30000)


func test_roadside() -> void:
	reset_world_state()
	var dt: DamageTrafficCoordinator = world.get_damage_traffic()
	var sv: FacilityServices = life.services
	var fs: FuelSystem = world.vehicle.get_fuel_system()
	check(not world.vehicle.is_engine_running(), "Setup: engine is off")
	# 緊急給油: 燃料が少なく、通常給油もできないときだけ
	fs.set_fuel_l(fs.get_tank_capacity_l())
	check(not bool(sv.emergency_fuel_check()["ok"]), "Emergency fuel refused when fuel is plentiful")
	fs.set_fuel_l(0.0)
	check(not bool(sv.emergency_fuel_check()["ok"]), "Emergency fuel refused when normal refuelling is affordable")
	econ.dev_force_balance_yen(100)
	check(bool(sv.emergency_fuel_check()["ok"]), "Emergency fuel allowed: nearly empty and cannot afford normal fuel")
	var bal: int = econ.get_balance_yen()
	var ef: Dictionary = sv.emergency_fuel()
	check(bool(ef.get("ok", false)) and fs.get_fuel_l() >= LifeData.num("roadside.emergency_fuel_l", 5.0) - 0.1, "Emergency fuel adds the rescue amount", str(ef.get("reason_key", "")))
	check(econ.get_balance_yen() == bal - ServiceQuotes.emergency_fuel_cost_yen() and econ.is_in_debt(), "Emergency fuel billed once and may go into debt")
	var bal_after: int = econ.get_balance_yen()
	check(not bool(sv.emergency_fuel()["ok"]) and econ.get_balance_yen() == bal_after, "Emergency fuel cannot be repeated (no abuse)")
	# 通常の買い物は負債になれない
	check(not bool(sv.buy("store_test_01", {"onigiri": 1})["ok"]) and econ.get_balance_yen() == bal_after, "Normal shopping cannot add to debt")
	# レッカー
	reset_world_state()
	dt.owned_damage.repair_all("test")
	dt.owned_damage.debug_damage_part("body", 30.0)
	var body0: float = dt.owned_damage.state.body_health
	await place_vehicle(Vector3(60.0, 0.5, 92.0))
	var q: Dictionary = sv.tow_quote(false)
	var b0: int = econ.get_balance_yen()
	var tw: Dictionary = sv.tow_vehicle(false, false)
	await frames(10)
	check(bool(tw.get("ok", false)) and vehicle_near_facility("home_test_01", 12.0), "Tow to HOME moves the vehicle", str(tw.get("reason_key", "")))
	check(econ.get_balance_yen() == b0 - int(q["cost_yen"]) and int(tw["cost_yen"]) == int(q["cost_yen"]), "Tow billed exactly the quote, once")
	check(is_equal_approx(dt.owned_damage.state.body_health, body0), "Tow alone does not repair damage")
	var b1: int = econ.get_balance_yen()
	var tw2: Dictionary = sv.tow_vehicle(false, false)
	check(not bool(tw2.get("ok", true)) and str(tw2["reason_key"]) == "RS_ERR_ALREADY_THERE" and econ.get_balance_yen() == b1, "Already at the destination: no tow, no charge")
	await place_vehicle(Vector3(60.0, 0.5, 92.0))
	econ.dev_force_balance_yen(50)
	var tw3: Dictionary = sv.tow_vehicle(true, false)
	check(bool(tw3.get("ok", false)) and econ.is_in_debt() and vehicle_near_facility("repair_shop_test_01", 12.0), "Tow to the repair shop is allowed into debt")
	econ.dev_force_balance_yen(30000)


## 時間スキップを伴う通常サービスはエンジン停止が条件（拒否時は課金も時間経過も起きない）
func test_time_skip_requires_engine_off() -> void:
	reset_world_state()
	var sv: FacilityServices = life.services
	var body: RigidBody3D = world.vehicle.body
	var started: bool = false
	var fuel: FuelSystem = world.vehicle.get_fuel_system()
	fuel.set_fuel_l(20.0)
	world.get_damage_traffic().owned_damage.repair_all("test")
	if not world.vehicle.is_engine_running():
		# 始動には入力ブロック解除・ブレーキ入力・P レンジ・停車が必要
		world.vehicle.set_input_blocked(false)
		world.vehicle.set_external_input(0.0, 1.0, 0.0)
		body.call("try_start_engine")
		for _i in range(240):
			await physics_frame
			if world.vehicle.is_engine_running():
				break
		body.call("clear_external_input")
	started = world.vehicle.is_engine_running()
	check(started, "Setup: engine running for the refusal tests")
	if started:
		var t0: float = clock.get_total_elapsed_game_seconds()
		var b0: int = econ.get_balance_yen()
		var s1: Dictionary = sv.sleep_at("lodging_test_01", "lodging", 4.0)
		var s2: Dictionary = sv.sleep_at("home_test_01", "home", 6.0)
		check(not bool(s1["ok"]) and not bool(s2["ok"]) and str(s1["reason_key"]) == "SVC_ERR_ENGINE_ON", "Sleep refused while the engine runs")
		var dt: DamageTrafficCoordinator = world.get_damage_traffic()
		dt.health.debug_set_hp(60)
		var s3: Dictionary = sv.treat_normal("hospital_test_01")
		check(not bool(s3["ok"]) and str(s3["reason_key"]) == "SVC_ERR_ENGINE_ON", "Treatment refused while the engine runs")
		check(econ.get_balance_yen() == b0 and is_equal_approx(clock.get_total_elapsed_game_seconds(), t0) and dt.health.get_hp() == 60, "Refusals cost nothing and skip no time")
		dt.health.debug_set_hp(100)
		body.call("_force_stop_engine_internal") if not legacy else body.get("powertrain").call("stop_engine")
		await frames(10)
	world.call("_sync_vehicle_input_block")


func test_interiors_and_ui() -> void:
	reset_world_state()
	var inter: InteriorManager = life.interiors
	check(inter.get_targets().size() >= 10, "Interior targets built for facilities", str(inter.get_targets().size()))
	# 徒歩へ
	await tap_key(KEY_G)
	await frames(30)
	check(world.is_on_foot(), "On foot")
	check(life.enter_interior("store_test_01") and life.is_inside_interior(), "Enter store interior")
	await frames(10)
	check(inter.is_in_room_bounds("store_test_01", world.get_player().global_position), "Player is inside the room")
	check(not bool(world.try_board_vehicle().get("ok", false)), "Cannot board vehicle from inside a building")
	check(not bool(life.can_save()["ok"]), "Manual save blocked inside interior")
	life.handle_interior_action({"interior_action": "shelf", "facility_id": "store_test_01"})
	await frames(5)
	check(life.panel.is_open() and world._is_modal_ui_open(), "Shop panel opens as modal")
	var add_btn: Button = life.panel.find_button("cart_add", "onigiri")
	check(add_btn != null, "Shop shows item cards")
	if add_btn != null:
		add_btn.pressed.emit()
		await frames(3)
		check(int(life.cart.get("onigiri", 0)) == 1, "Pressing a card adds to the cart")
	var bal: int = econ.get_balance_yen()
	var co: Button = life.panel.find_button("checkout")
	if co != null:
		co.pressed.emit()
		await frames(3)
	check(econ.get_balance_yen() == bal and life.inventory.get_count("onigiri") == 0, "Checkout at shelf does not charge (needs register)")
	life.panel.close_panel()
	await frames(3)
	life.handle_interior_action({"interior_action": "register", "facility_id": "store_test_01"})
	await frames(3)
	co = life.panel.find_button("checkout")
	if co != null:
		co.pressed.emit()
		await frames(3)
	check(life.inventory.get_count("onigiri") == 1 and econ.get_balance_yen() == bal - LifeData.item_price("onigiri"), "Checkout at register buys once")
	check(life.cart.is_empty(), "Cart cleared after purchase")
	await tap_key(KEY_ESCAPE)
	await frames(5)
	check(not life.panel.is_open(), "Esc closes panel")
	check(life.exit_interior() and not life.is_inside_interior(), "Exit interior")
	await frames(10)
	check(world.get_player().global_position.x < 1000.0, "Player back in the outdoor world")
	# インベントリ（Tab）
	await tap_key(KEY_TAB)
	check(life.panel.is_open() and life.panel_kind == "inventory", "Tab opens inventory")
	life.panel.close_panel()
	await frames(25)
	# 地図（M）
	await tap_key(KEY_M)
	check(life.map_panel.is_open() and world._is_modal_ui_open(), "M opens world map (modal)")
	await tap_key(KEY_M)
	check(not life.map_panel.is_open(), "M closes world map")
	# 戻る
	await tap_key(KEY_G)
	await frames(30)


func test_map() -> void:
	var ms: MapService = life.map_service
	check(ms.roads.size() > 0 and ms.facilities.size() == 7, "Map built from road + facility data", "%d roads" % ms.roads.size())
	ms.clear_destination()
	check(not ms.has_destination(), "No destination initially")
	check(ms.set_destination_facility("hospital_test_01") and ms.has_destination(), "Set destination to a facility")
	var g: Dictionary = ms.get_guidance(Vector2(0, 0), Vector2(0, -1))
	check(bool(g["found"]) and float(g["distance_m"]) > 0.0, "Guidance gives straight-line distance")
	ms.clear_destination()
	check(not ms.has_destination(), "Destination clears")
	check(not ms.set_destination_facility("nope"), "Unknown facility cannot be a destination")
	var mv: MapView = life.minimap
	mv.heading_up = false
	mv.center_world = Vector2(10, 10)
	var s: Vector2 = mv.world_to_screen(Vector2(30, 10))
	var back: Vector2 = mv.screen_to_world(s)
	check(back.distance_to(Vector2(30, 10)) < 0.01, "Map projection round-trips (north-up)")
	mv.heading_up = true
	mv.player_yaw_rad = 0.7
	s = mv.world_to_screen(Vector2(30, 10))
	back = mv.screen_to_world(s)
	check(back.distance_to(Vector2(30, 10)) < 0.01, "Map projection round-trips (heading-up)")
	mv.heading_up = false
	ms.restore_state({"kind": "facility", "id": "ghost"})
	check(not ms.has_destination(), "Broken destination data is discarded")

## 同一の操作コンテキスト内でキー / パッドボタン / 軸が重複しないこと（コンテキストが違えば同じボタンの共用は許容）
func input_signatures(action: String) -> Array[String]:
	var sigs: Array[String] = []
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var k := ev as InputEventKey
			sigs.append("K:%d" % (k.physical_keycode if k.physical_keycode != 0 else k.keycode))
		elif ev is InputEventJoypadButton:
			sigs.append("B:%d" % (ev as InputEventJoypadButton).button_index)
		elif ev is InputEventJoypadMotion:
			var m := ev as InputEventJoypadMotion
			sigs.append("A:%d:%s" % [m.axis, "+" if m.axis_value > 0.0 else "-"])
		elif ev is InputEventMouseButton:
			sigs.append("M:%d" % (ev as InputEventMouseButton).button_index)
	return sigs


func context_conflicts(actions: Array, aliases: Array) -> Array[String]:
	var seen: Dictionary = {}
	var out: Array[String] = []
	for a in actions:
		if not InputMap.has_action(a):
			out.append("missing action " + str(a))
			continue
		for sig in input_signatures(a):
			if seen.has(sig):
				var other: String = str(seen[sig])
				var is_alias: bool = false
				for pr in aliases:
					if (pr[0] == a and pr[1] == other) or (pr[1] == a and pr[0] == other):
						is_alias = true
				if not is_alias:
					out.append("%s: %s vs %s" % [sig, other, a])
			else:
				seen[sig] = a
	return out


func test_input_contexts_and_pause_menu() -> void:
	var shared: Array = ["game_pause", "map_toggle", "inventory_toggle", "roadside_menu", "map_orient_toggle", "minimap_zoom_cycle", "vehicle_enter_exit", "camera_toggle", "camera_recenter"]
	var driving: Array = ["drive_throttle", "drive_brake", "drive_steer_left", "drive_steer_right", "drive_handbrake", "shift_towards_p", "shift_towards_d", "engine_toggle", "vehicle_reset", "refuel_menu", "headlight_toggle", "blinker_left", "blinker_right", "hazard_toggle"] + shared
	var on_foot: Array = ["walk_forward", "walk_back", "walk_left", "walk_right", "walk_sprint", "walk_jump", "interact"] + shared
	# モーダル UI（施設パネル・地図・ポーズ）。ui_cancel / ui_cancel_action / game_pause / map_toggle の「閉じる」系は同じ動作の別名
	var modal: Array = ["ui_accept", "ui_cancel", "ui_cancel_action", "map_toggle", "game_pause", "walk_forward", "walk_back", "walk_left", "walk_right"]
	var aliases: Array = [["ui_cancel", "ui_cancel_action"], ["ui_cancel", "game_pause"], ["ui_cancel_action", "game_pause"], ["ui_cancel", "map_toggle"], ["ui_cancel_action", "map_toggle"], ["game_pause", "map_toggle"]]
	var c1: Array[String] = context_conflicts(driving, [])
	check(c1.is_empty(), "No input conflicts while driving", str(c1))
	var c2: Array[String] = context_conflicts(on_foot, [])
	check(c2.is_empty(), "No input conflicts on foot", str(c2))
	var c3: Array[String] = context_conflicts(modal, aliases)
	check(c3.is_empty(), "No input conflicts in modal UI", str(c3))
	# 検出器自体が衝突を拾えること（偽陰性でないことの確認）
	check(not context_conflicts(["headlight_toggle", "map_orient_toggle_fake"], []).is_empty(), "Conflict checker flags missing actions")
	var probe_ok: bool = false
	InputMap.add_action("__probe_dup")
	InputMap.action_add_event("__probe_dup", InputMap.action_get_events("headlight_toggle")[0])
	probe_ok = not context_conflicts(["headlight_toggle", "__probe_dup"], []).is_empty()
	InputMap.erase_action("__probe_dup")
	check(probe_ok, "Conflict checker detects a duplicated binding")
	# ポーズメニューから持ち物・ロードサービス・配送状況・地図を開ける（パッドのみで到達できる）
	var hud: DrivingHud = world.hud
	for pair in [["BtnMap", "map"], ["BtnInventory", "inventory"], ["BtnRoadside", "roadside"], ["BtnJob", "cargo"]]:
		var btn: Button = hud.get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/LifeMenuGrid/" + str(pair[0])) as Button
		check(btn != null and btn.focus_mode != Control.FOCUS_NONE and btn.text != "", "Pause menu has button: " + str(pair[0]))
		if btn == null:
			continue
		life.close_all_panels()
		world.toggle_pause()
		await process_frame
		check(paused and hud.is_pause_visible(), "Paused with menu visible for " + str(pair[0]))
		btn.pressed.emit()
		await process_frame
		var opened: bool = life.map_panel.is_open() if str(pair[1]) == "map" else (life.panel.is_open() and life.panel_kind == str(pair[1]))
		check(not paused and opened, "Pause menu button opens its screen and resumes: " + str(pair[1]))
		life.close_all_panels()
		await process_frame
	# 地図画面のボタンから向き切替・ミニマップ倍率を変更できる
	life.open_map()
	var bo: Button = life.map_panel.find_child("BtnOrient", true, false) as Button
	var bz: Button = life.map_panel.find_child("BtnMinimapZoom", true, false) as Button
	check(bo != null and bz != null, "Map screen has orientation and minimap-zoom buttons")
	if bo != null and bz != null:
		var h0: bool = life.heading_up
		bo.pressed.emit()
		check(life.heading_up != h0, "Map orientation changes from the map screen")
		var z0: int = life.minimap_zoom_index
		bz.pressed.emit()
		check(life.minimap_zoom_index != z0, "Minimap zoom changes from the map screen")
		bo.pressed.emit()
	life.close_all_panels()
	await process_frame
	# キーボードのショートカットは維持
	for pair2 in [["inventory_toggle", "inventory"], ["roadside_menu", "roadside"]]:
		var ev: InputEvent = null
		for e in InputMap.action_get_events(str(pair2[0])):
			if e is InputEventKey:
				ev = e
		check(ev != null, "Keyboard shortcut kept: " + str(pair2[0]))

func _all_controls(n: Node, out: Array) -> void:
	for c in n.get_children():
		if c is Control and (c as Control).is_visible_in_tree():
			out.append(c)
		_all_controls(c, out)


## 実機で見つかった崩れ（価格が縦に折り返す・数量ボタンが巨大化・合計や購入ボタンが画面外へ切れる）の再発防止。
## 画面サイズを 2 通りに変え、全パネル種別で「パネルが画面内」「固定フッターのボタンが画面内」「値ラベルが折り返していない」を確認する
func test_ui_layout() -> void:
	var win: Window = get_root()
	var orig: Vector2i = win.size
	var kinds: Array = [["shop", "store_test_01"], ["inventory", ""], ["roadside", ""], ["cargo", ""], ["hospital", "hospital_test_01"], ["lodging", "lodging_test_01"],
		["repair", "repair_shop_test_01"], ["depot", "delivery_depot_test_01"], ["home", "home_test_01"], ["bed_home", "home_test_01"], ["bed_lodging", "lodging_test_01"]]
	var ids: Array = LifeData.item_ids()
	for size_px in [Vector2i(1280, 720), Vector2i(960, 540)]:
		win.size = size_px
		await process_frame
		await process_frame
		var vp: Rect2 = Rect2(Vector2.ZERO, Vector2(win.get_visible_rect().size))
		for kd in kinds:
			life.close_all_panels()
			reset_world_state()
			# 長いカート（全商品 × 数量）で最悪ケースにする
			life.cart.clear()
			for id in ids:
				life.cart[id] = 3
			life.inventory.clear()
			for id in ids:
				life.inventory.add(str(id), 2)
			life.at_register = true
			life._open_panel(str(kd[0]), str(kd[1]))
			await process_frame
			await process_frame
			var tag: String = "%s @%dx%d" % [kd[0], size_px.x, size_px.y]
			var r: Rect2 = life.panel.get_global_rect()
			check(vp.grow(1.0).encloses(r), "Panel fits on screen: " + tag, "%s in %s" % [r, vp])
			var ctrls: Array = []
			_all_controls(life.panel, ctrls)
			var bad_wrap: int = 0
			var bad_btn: int = 0
			var off_btn: int = 0
			for c in ctrls:
				if c is Label and (c as Label).text.begins_with("¥"):
					# 値ラベルは文字列そのままの幅を確保できていること（折り返しで 1px 幅に潰れると実機のように縦に伸びる）
					var lb := c as Label
					var font: Font = lb.get_theme_default_font()
					var need: float = font.get_string_size(lb.text, HORIZONTAL_ALIGNMENT_LEFT, -1, lb.get_theme_font_size("font_size")).x
					if lb.size.x + 1.0 < need or lb.get_line_count() > 1:
						bad_wrap += 1
				if c is Button:
					var b := c as Button
					if b.size_flags_vertical == Control.SIZE_SHRINK_CENTER and b.size.y > 48.0:
						bad_btn += 1
			# 固定フッター内のボタン（購入・実行など）は、スクロールせずに画面内で押せる
			var footer: Node = life.panel.get("_footer")
			if footer != null:
				for c in footer.get_children():
					for b in c.get_children():
						if b is Button and not vp.grow(1.0).encloses((b as Button).get_global_rect()):
							off_btn += 1
			check(bad_wrap == 0, "Price/value labels never wrap vertically: " + tag, str(bad_wrap))
			check(bad_btn == 0, "Short (quantity) buttons are not oversized: " + tag, str(bad_btn))
			check(off_btn == 0, "Pinned footer buttons are on screen: " + tag, str(off_btn))
		life.close_all_panels()
	# 固定フッターの振り分け（買い物は合計・購入ボタンを固定、本文のグリッド・リストはスクロール内）
	win.size = Vector2i(1280, 720)
	await process_frame
	life.cart.clear()
	life._open_panel("shop", "store_test_01")
	await process_frame
	var footer_buttons: int = 0
	for c in (life.panel.get("_footer") as Node).get_children():
		for b in c.get_children():
			if b is Button:
				footer_buttons += 1
	check(footer_buttons >= 2, "Shop checkout/clear buttons are pinned outside the scroll area", str(footer_buttons))
	check(life.panel.find_button("cart_add", ids[0]) != null and life.panel.find_button("checkout") != null, "Shop item cards and checkout still reachable by focus order")
	life.close_all_panels()
	# 背景は十分に不透明（3D の明るい背景の上でも読める）
	var sb: StyleBoxFlat = life.panel.get_theme_stylebox("panel") as StyleBoxFlat
	check(sb != null and sb.bg_color.a >= 0.9, "Modal panel background is nearly opaque", str(sb.bg_color.a if sb != null else -1.0))
	var hud_sb: StyleBoxFlat = world.hud.get_node("RootControl/TopInfoPanel").get_theme_stylebox("panel") as StyleBoxFlat
	check(hud_sb != null and hud_sb.bg_color.a >= 0.8, "HUD panels are more opaque than the default", str(hud_sb.bg_color.a if hud_sb != null else -1.0))
	win.size = orig


func test_graphics_settings() -> void:
	check(GraphicsSettings.normalize_shadow("bogus") == GraphicsSettings.DEFAULT_SHADOW and GraphicsSettings.normalize_scale(33) == 100 and GraphicsSettings.normalize_vsync("x") == "on"
		and GraphicsSettings.normalize_view_distance("x") == "normal" and GraphicsSettings.normalize_msaa("8x") == "off" and GraphicsSettings.normalize_max_fps(45) == 0, "Invalid graphics values fall back to defaults")
	var path: String = "user://p9f_gfx_test.cfg"
	var sm := SettingsManager.new()
	sm.set_settings_path_override(path)
	sm.load_settings()
	var d: Dictionary = sm.get_all()
	check(str(d["graphics_preset"]) == "standard" and str(d["shadow_quality"]) == "medium" and str(d["view_distance"]) == "normal" and int(d["render_scale"]) == 100 and str(d["msaa"]) == "off"
		and str(d["vsync"]) == "on" and int(d["max_fps"]) == 0 and not bool(d["show_fps"]), "Graphics defaults = Standard preset, vsync on, unlimited FPS, FPS hidden")
	# プリセットは 4 項目をまとめて設定し、VSync / 最大 FPS / FPS 表示は変えない
	sm.set_graphics("vsync", "off")
	sm.set_graphics("max_fps", 60)
	sm.set_graphics("graphics_preset", "light")
	d = sm.get_all()
	check(str(d["shadow_quality"]) == "low" and str(d["view_distance"]) == "near" and int(d["render_scale"]) == 85 and str(d["msaa"]) == "off" and str(d["graphics_preset"]) == "light", "Light preset sets shadow/view/scale/MSAA")
	check(str(d["vsync"]) == "off" and int(d["max_fps"]) == 60, "Presets leave VSync and max FPS alone")
	sm.set_graphics("graphics_preset", "high")
	d = sm.get_all()
	check(str(d["shadow_quality"]) == "high" and str(d["view_distance"]) == "far" and str(d["msaa"]) == "2x" and str(d["graphics_preset"]) == "high", "High preset = previous look + 2x MSAA")
	sm.set_graphics("shadow_quality", "low")
	check(str(sm.get_all()["graphics_preset"]) == "custom", "Changing one item leaves the preset (custom)")
	sm.set_graphics("shadow_quality", "high")
	check(str(sm.get_all()["graphics_preset"]) == "high", "Restoring the items re-detects the preset")
	sm.set_graphics("view_distance", "near")
	sm.set_graphics("msaa", "4x")
	sm.set_graphics("show_fps", true)
	sm.save_settings()
	var sm2 := SettingsManager.new()
	sm2.set_settings_path_override(path)
	sm2.load_settings()
	d = sm2.get_all()
	check(str(d["view_distance"]) == "near" and str(d["msaa"]) == "4x" and str(d["vsync"]) == "off" and int(d["max_fps"]) == 60 and bool(d["show_fps"]) and str(d["graphics_preset"]) == "custom" and str(d["shadow_quality"]) == "high", "Graphics settings persist across restart")
	sm2.set_graphics("shadow_quality", "ultra")
	check(str(sm2.get_all()["shadow_quality"]) == "medium", "Unknown shadow level is normalized")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var sun: DirectionalLight3D = world.get_node("SunLight") as DirectionalLight3D
	GraphicsSettings.apply_shadow("high", world)
	check(sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS and is_equal_approx(sun.directional_shadow_max_distance, 100.0), "High = previous 4-split / 100 m shadows")
	GraphicsSettings.apply_shadow("medium", world)
	check(sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS and is_equal_approx(sun.directional_shadow_max_distance, 80.0), "Medium = 2 splits / 80 m")
	GraphicsSettings.apply_shadow("off", world)
	check(not GraphicsSettings.shadows_allowed() and not sun.shadow_enabled, "Shadow off disables the sun shadow")
	GraphicsSettings.apply_shadow("medium", world)
	# 実際の反映（描画距離 = カメラの far、MSAA、解像度、最大 FPS、VSync）と、物理・交通量に触れないこと
	var dt: DamageTrafficCoordinator = world.get_damage_traffic()
	var n_veh: int = dt.traffic.vehicles.size()
	var phys_hz: int = Engine.physics_ticks_per_second
	var tscale: float = Engine.time_scale
	var bal: int = econ.get_balance_yen()
	var orig_max_fps: int = Engine.max_fps
	world.apply_graphics_settings({"shadow_quality": "low", "view_distance": "near", "render_scale": 85, "msaa": "4x", "vsync": "adaptive", "max_fps": 60, "show_fps": true})
	var cams: Array = world.find_children("*", "Camera3D", true, false)
	var far_ok: bool = not cams.is_empty()
	for c in cams:
		far_ok = far_ok and is_equal_approx((c as Camera3D).far, 200.0)
	check(far_ok, "View distance sets every camera's far plane", str(cams.size()))
	check(get_root().msaa_3d == Viewport.MSAA_4X and is_equal_approx(get_root().scaling_3d_scale, 0.85) and Engine.max_fps == 60, "MSAA, render scale and max FPS are applied")
	check(dt.traffic.vehicles.size() == n_veh and Engine.physics_ticks_per_second == phys_hz and is_equal_approx(Engine.time_scale, tscale) and econ.get_balance_yen() == bal, "Graphics changes leave traffic, physics, time and economy untouched")
	check(world.perf_overlay.visible, "FPS overlay follows the setting")
	world.apply_graphics_settings({"shadow_quality": "medium", "view_distance": "far", "render_scale": 100, "msaa": "off", "vsync": "on", "max_fps": 0, "show_fps": false})
	far_ok = true
	for c in cams:
		far_ok = far_ok and is_equal_approx((c as Camera3D).far, 1000.0)
	check(far_ok and not world.perf_overlay.visible and is_equal_approx(get_root().scaling_3d_scale, 1.0) and get_root().msaa_3d == Viewport.MSAA_DISABLED and Engine.max_fps == 0, "Settings revert cleanly (far 1000 m / no MSAA / 100% / unlimited)")
	Engine.max_fps = orig_max_fps
	# 画質設定画面（設定画面のサブ画面）。日英・720p・540p で画面内に収まり、操作で設定が変わる
	var sp: SettingsPanel = world.hud.get_node("RootControl/SettingsPanel") as SettingsPanel
	check(sp != null and sp.get_graphics_panel() != null and sp.find_child("BtnGraphics", true, false) != null, "Settings screen has a Graphics entry")
	if sp != null and sp.get_graphics_panel() != null:
		var win: Window = get_root()
		var orig: Vector2i = win.size
		sp.visible = true
		var gp: GraphicsPanel = sp.get_graphics_panel()
		for loc in ["ja", "en"]:
			TranslationServer.set_locale(loc)
			for sz in [Vector2i(1280, 720), Vector2i(960, 540)]:
				win.size = sz
				await process_frame
				sp.open_graphics()
				await process_frame
				await process_frame
				var vp := Rect2(Vector2.ZERO, Vector2(win.get_visible_rect().size))
				check(vp.grow(1.0).encloses(gp.get_global_rect()), "Graphics screen fits on screen (%s %dx%d)" % [loc, sz.x, sz.y], "%s in %s" % [gp.get_global_rect(), vp])
				var clipped: int = 0
				var ctrls: Array = []
				_all_controls(gp, ctrls)
				for c in ctrls:
					if c is Button and (c as Button).get_global_rect().size.x < 40.0:
						clipped += 1
				check(clipped == 0, "Graphics buttons are not squeezed (%s %dx%d)" % [loc, sz.x, sz.y], str(clipped))
				gp.close_panel()
		TranslationServer.set_locale("ja")
		win.size = orig
		var m: SettingsManager = sp.get_settings_manager()
		m.set_settings_path_override("user://p9f_gfx_world.cfg")   # 実機の設定ファイルを汚さない
		sp.open_graphics()
		gp.get_button("graphics_preset", "light").pressed.emit()
		gp.get_button("max_fps", 60).pressed.emit()
		check(str(m.get_all()["graphics_preset"]) == "light" and int(m.get_all()["max_fps"]) == 60, "Graphics screen buttons change and store the settings")
		check(gp.get_button("graphics_preset", "light").button_pressed and not gp.get_button("graphics_preset", "high").button_pressed, "Preset buttons reflect the current preset")
		gp.get_button("msaa", "2x").pressed.emit()
		check(not gp.get_button("graphics_preset", "light").button_pressed and not gp.get_button("graphics_preset", "standard").button_pressed and not gp.get_button("graphics_preset", "high").button_pressed, "Custom state shows no preset selected")
		# 後始末（実機の設定ファイルを汚さないよう、既定へ戻して反映）
		m.reset_to_defaults()
		m.save_settings()
		world.apply_graphics_settings(m.get_all())
		DirAccess.remove_absolute(ProjectSettings.globalize_path("user://p9f_gfx_world.cfg"))
		m.clear_settings_path_override()
		gp.close_panel()
		sp.visible = false
	# 小さな部品は影を落とさない（影パスの描画数を減らす）
	var vv: VehicleVisuals = world.vehicle.get_node_or_null("Visuals") as VehicleVisuals
	if vv != null:
		var small_cast: int = 0
		var big_cast: int = 0
		for m in vv.find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			if mi.mesh is BoxMesh:
				var sz: Vector3 = (mi.mesh as BoxMesh).size
				if sz.x * sz.y * sz.z < VehicleVisuals.SHADOW_MIN_VOLUME_M3 and mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
					small_cast += 1
				if sz.x * sz.y * sz.z >= VehicleVisuals.SHADOW_MIN_VOLUME_M3 and mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
					big_cast += 1
		check(small_cast == 0 and big_cast > 0, "Only large vehicle parts cast shadows", "small=%d big=%d" % [small_cast, big_cast])
	# 室内灯は今いる部屋だけ
	var lit: int = 0
	for l in life.interiors.find_children("RoomLight", "OmniLight3D", true, false):
		if (l as Light3D).visible:
			lit += 1
	check(lit == 0, "Interior lamps are off while outside", str(lit))
	life.interiors.current_facility_id = "store_test_01"
	lit = 0
	for l in life.interiors.find_children("RoomLight", "OmniLight3D", true, false):
		if (l as Light3D).visible:
			lit += 1
	life.interiors.current_facility_id = ""
	check(lit == 1, "Only the current room's lamp is on", str(lit))
	# デバッグコンソールの「描画性能」カテゴリ（切り分け用トグル）
	var dc: DebugConsole = world.get_debug_console()
	check(DebugConsole.CATEGORIES.has("perf") and dc.get_items("perf").size() >= 10, "Debug console has the performance category")


func test_debug_console() -> void:
	var dc: DebugConsole = world.get_debug_console()
	check(dc != null, "Debug console exists")
	if dc == null:
		return
	check(not InputMap.has_action("hud_debug_toggle"), "No separate F3 action")
	for cat in ["vehicle", "player", "life", "time_economy", "traffic", "visual", "facility"]:
		check(dc.get_items(cat).size() > 0, "Debug console category has items: " + cat)
	await test_debug_console_windowing(dc)


## 独立ウィンドウのフォーカス切替・入力漏れ・閉鎖・フルスクリーン時のホスト選択（ヘッドレスはゲーム内パネルで動作を検証）
func test_debug_console_windowing(dc: DebugConsole) -> void:
	var imm: InputModeManager = world.get_input_mode_manager()
	# ホスト選択ロジック
	dc.force_in_game = false
	check(dc._choose_host_mode(int(DisplayServer.WINDOW_MODE_WINDOWED), 1) == ("ingame" if DisplayServer.get_name() == "headless" else "window"), "Host: windowed -> window (headless -> in-game)")
	if DisplayServer.get_name() != "headless":
		check(dc._choose_host_mode(int(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN), 2) == "ingame", "Host: exclusive fullscreen -> in-game panel")
		check(dc._choose_host_mode(int(DisplayServer.WINDOW_MODE_FULLSCREEN), 1) == "ingame", "Host: fullscreen on one monitor -> in-game panel")
		check(dc._choose_host_mode(int(DisplayServer.WINDOW_MODE_FULLSCREEN), 2) == "window", "Host: fullscreen with a second monitor -> window")
	dc.force_in_game = true
	check(dc._choose_host_mode(int(DisplayServer.WINDOW_MODE_WINDOWED), 2) == "ingame", "Host: force_in_game -> in-game panel")
	# 押しっぱなしの操作は、コンソールを開いた時点でゲーム側から離される
	Input.action_press("drive_throttle")
	dc.set_open(true)
	await frames(3)
	check(dc.is_open() and dc.is_input_capturing(), "Console open: input captured")
	check(not Input.is_action_pressed("drive_throttle"), "Open: held game actions are released (no stale input)")
	check(game_input_blocked() and not imm.should_capture_mouse(), "Open: driving blocked, cursor shown")
	# 独立ウィンドウのフォーカス切替を模擬（ゲームへ戻る → 通常操作、デバッグへ戻る → 再び遮断）
	dc.host_mode = "window"
	dc._on_main_focus_in()
	await frames(2)
	check(dc.is_open() and not dc.is_input_capturing(), "Window mode: focus back to game -> capture released, console stays open")
	check(imm.is_boarding_guard_active() or game_input_blocked(), "Window mode: short input guard right after returning (no stray boarding / driving key)")
	await frames(25)
	check(not game_input_blocked(), "Window mode: normal driving input after the guard", "mode=%s modal=%s paused=%s" % [imm.get_mode_name(), str(world._is_modal_ui_open()), str(paused)])
	Input.action_press("drive_throttle")
	dc._on_window_focus_in()
	await frames(3)
	check(dc.is_input_capturing() and game_input_blocked() and not Input.is_action_pressed("drive_throttle"), "Window mode: focus to debug window -> game input blocked, held keys released")
	dc.host_mode = "ingame"
	# 一時停止中に閉じても、ゲームが止まったままにならない
	dc.set_debug_paused(true)
	check(get_root_paused() and dc.is_debug_paused(), "Console pause freezes the game")
	check(dc.is_open(), "Console stays open while paused")
	dc.set_open(false)
	await frames(3)
	check(not get_root_paused() and not dc.is_debug_paused() and not dc.is_open(), "Closing the console always resumes the game")
	check(not game_input_blocked(), "After close: input restored")
	# ウィンドウの × 閉鎖（close_requested 相当）も同じ経路で閉じる
	dc.set_open(true)
	await frames(2)
	dc.set_debug_paused(true)
	dc.set_open(false)
	await frames(2)
	check(not get_root_paused(), "Close while paused (window close path) resumes the game")
	dc.force_in_game = false


## 現在の操作対象（徒歩ならプレイヤー、運転中なら車）の入力が止められているか
func game_input_blocked() -> bool:
	return world.player.is_input_blocked() if world.is_on_foot() else world.vehicle.is_input_blocked()


func get_root_paused() -> bool:
	return paused


func test_save_roundtrip() -> void:
	reset_world_state()
	life.inventory.add("water", 3)
	life.life.stats.satiety = 55.0
	life.jobs.accept("short_hop", life._resolve_dest_type, life.cargo)
	life.jobs.load_into_cargo(life.cargo)
	life.map_service.set_destination_facility("hospital_test_01")
	var ext: Dictionary = life.export_save_ext()
	var json: String = JSON.stringify(ext)
	var parsed: Variant = JSON.parse_string(json)
	check(parsed is Dictionary, "Life state serializes to JSON")
	reset_world_state()
	life.map_service.clear_destination()
	life.restore_save_ext(parsed as Dictionary)
	check(life.inventory.get_count("water") == 3 and absf(life.life.stats.satiety - 55.0) < 0.5, "Inventory and stats restore")
	check(life.jobs.has_active() and life.cargo.get_parcel_ids().size() == 2, "Job and cargo restore consistently")
	check(life.map_service.has_destination(), "Destination restores")
	life.restore_save_ext({})
	check(life.inventory.is_empty() and not life.jobs.has_active() and life.cargo.get_parcel_ids().is_empty(), "Old save (no life data) resets life state without duplicates")
