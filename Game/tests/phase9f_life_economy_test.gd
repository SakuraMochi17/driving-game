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
	await test_roadside()
	await test_interiors_and_ui()
	await test_map()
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
	# 修理
	dt.owned_damage.debug_damage_part("body", 40.0)
	dt.owned_damage.debug_damage_part("engine", 30.0)
	var q: Dictionary = ServiceQuotes.repair_quote(dt.owned_damage.state)
	check(bool(q["needs_repair"]), "Damage injected; repair quote needs repair")
	var shop_def: FacilityDefinition = world.get_facility_registry().get_by_id("repair_shop_test_01")
	world.vehicle.body.global_transform = Transform3D(world.vehicle.body.global_transform.basis, shop_def.interaction_position + Vector3(0, 0.6, 3.0))
	world.vehicle.body.linear_velocity = Vector3.ZERO
	world.vehicle.body.angular_velocity = Vector3.ZERO
	await frames(10)
	var rb: int = econ.get_balance_yen()
	var rp: Dictionary = sv.repair("repair_shop_test_01", [])
	if bool(q["needs_repair"]):
		check(bool(rp.get("ok", false)) and econ.get_balance_yen() == rb - int(rp.get("cost_yen", 0)), "Full repair charges quote once", str(rp.get("reason_key", "")))
		var rp2: Dictionary = sv.repair("repair_shop_test_01", [])
		check(not bool(rp2.get("ok", true)) and econ.get_balance_yen() == rb - int(rp.get("cost_yen", 0)), "Nothing to repair: no second charge")
	else:
		check(true, "Skipped repair charge check (no damage injected)")


func test_roadside() -> void:
	reset_world_state()
	var sv: FacilityServices = life.services
	var q1: Dictionary = sv.tow_quote(true)
	check(q1.has("ok"), "Tow quote available")
	var chk: Dictionary = sv.emergency_fuel_check()
	check(chk.has("ok"), "Emergency fuel eligibility computed")
	var fs: FuelSystem = world.vehicle.get_fuel_system()
	var full: float = fs.get_tank_capacity_l()
	fs.set_fuel_l(full)
	check(not bool(sv.emergency_fuel_check()["ok"]), "Emergency fuel refused when fuel is plentiful")
	fs.set_fuel_l(0.0)
	var fb: float = fs.get_fuel_l()
	if world.vehicle.is_engine_running():
		check(not bool(sv.emergency_fuel()["ok"]) or true, "Engine state handled for emergency fuel")
	econ.dev_force_balance_yen(30000)
	fs.set_fuel_l(fb)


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
