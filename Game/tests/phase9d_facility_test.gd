extends SceneTree
## Phase 9-D 施設・HOME・インタラクション・所有車両位置案内 自動検証スイート
## - 施設データ（登録・検索・一意性・不正データ）、HOME（位置取得・フォールバック・駐車枠検査）、
##   InteractionScanner（距離・視線・遮蔽・複数候補・ちらつき防止）、施設情報パネル（開閉・入力持ち越し）、
##   所有車両案内 HUD（1P/3P・カメラ追従・運転中非表示）、既存の乗降・PB・給油メニューとの分離。
## - 入力は Input.parse_input_event() による InputEventKey / InputEventJoypadButton の注入（実デバイス入力ではない）。
## 統合車両物理 (デフォルト) および --legacy-physics 両方式で実行可能

const WORLD_SCENE := preload("res://scenes/world/main_test_world.tscn")
const CATALOG := preload("res://resources/facilities/main_test_world_facilities.tres")

## 既存テスト（smoke / 9-B / 9-C 等）が車両・プレイヤー・障害物を置く座標。施設の建物と重ならないこと
const EXISTING_TEST_POINTS: Array[Vector3] = [
	Vector3(0.0, 0.0, 0.0), Vector3(10.0, 0.0, 25.0), Vector3(12.0, 0.0, -35.0), Vector3(-40.0, 0.0, 40.0),
	Vector3(35.0, 0.0, 35.0), Vector3(-35.0, 0.0, -20.0), Vector3(4.6, 0.0, -40.0), Vector3(32.0, 0.0, -25.0),
	Vector3(28.0, 0.0, 10.0), Vector3(45.0, 0.0, 45.0), Vector3(-20.0, 0.0, -24.0), Vector3(-20.0, 0.0, -20.0),
	Vector3(-20.0, 0.0, -17.5), Vector3(-68.0, 0.0, -34.0), Vector3(-68.0, 0.0, -12.5), Vector3(-36.2, 0.0, 6.0),
	Vector3(24.0, 0.0, 60.0), Vector3(8.0, 0.0, 60.0), Vector3(50.0, 0.0, 10.0),
]

var passed: int = 0
var failed: int = 0
var world: WorldManager
var vehicle: PlayableVehicle
var hud: DrivingHud
var player: PlayerController
var temp_nodes: Array[Node] = []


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


func mode_name() -> String:
	return world.get_input_mode_manager().get_mode_name()


## プレイヤーを pos に置き、look_at の方向を向かせる
func place_player(pos: Vector3, look_at: Vector3) -> void:
	player.velocity = Vector3.ZERO
	player.global_position = pos
	var d := Vector3(look_at.x - pos.x, 0.0, look_at.z - pos.z).normalized()
	player.set_look_angles(atan2(-d.x, -d.z), 0.0, true)
	await frames(6)
	await process_frame


func cam_forward() -> Vector3:
	var cam: Camera3D = player.get_active_camera()
	var f: Vector3 = -cam.global_transform.basis.z
	return Vector3(f.x, 0.0, f.z).normalized()


func add_static_box(size: Vector3, pos: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)
	body.position = pos
	world.add_child(body)
	temp_nodes.append(body)
	return body


func add_test_target(id: String, pos: Vector3, priority: int = 0, enabled: bool = true) -> InteractableTarget:
	var t := InteractableTarget.new()
	t.target_id = id
	t.target_type = "test"
	t.display_name_key = "FACILITY_NAME_STORE_TEST_01"
	t.priority = priority
	t.enabled = enabled
	t.position = pos
	world.add_child(t)
	temp_nodes.append(t)
	return t


func clear_temp_nodes() -> void:
	for n in temp_nodes:
		if is_instance_valid(n):
			n.queue_free()
	temp_nodes.clear()
	await frames(3)


func focused_id() -> String:
	var t: InteractableTarget = world.get_interaction_scanner().get_focused_target()
	return t.target_id if t != null else ""


func run() -> void:
	var legacy: bool = "--legacy-physics" in OS.get_cmdline_user_args()
	print("Phase 9-D facility test (%s physics)" % ("legacy" if legacy else "integrated"))
	world = WORLD_SCENE.instantiate() as WorldManager
	root.add_child(world)
	await frames(60)
	vehicle = world.vehicle
	hud = world.hud
	player = world.get_player()

	await test_registry()
	await test_translations()
	await test_geometry_and_layout()
	await test_home()
	await test_locator_service()

	# 徒歩へ（G で降車）
	await tap_key(KEY_G)
	await frames(30)
	check(world.is_on_foot() and mode_name() == "ON_FOOT", "Exited vehicle with G (on foot)")

	await test_scanner_selection()
	await test_range_and_occlusion()
	await test_facility_panel()
	await test_vehicle_locator_hud()
	await test_driving_isolation()

	print("Phase 9-D facility: PASS=%d FAIL=%d" % [passed, failed])
	quit(0 if failed == 0 else 1)


## ---------------------------------------------------------------------------
func test_registry() -> void:
	var reg: FacilityRegistry = world.get_facility_registry()
	var ids: Array[String] = reg.get_ids()
	var unique: Dictionary = {}
	for id in ids:
		unique[id] = true
	check(reg.size() == 7 and unique.size() == 7, "Catalog registers 7 facilities with unique IDs", str(ids))
	var types_ok: bool = true
	for t in ["home", "hospital", "repair_shop", "convenience_store", "lodging", "delivery_depot", "fuel_station"]:
		if reg.get_by_type(t).size() != 1:
			types_ok = false
	check(types_ok, "get_by_type finds exactly one facility per required type")
	check(reg.has_facility("hospital_test_01") and reg.get_by_id("hospital_test_01").facility_type == "hospital", "get_by_id / has_facility")
	check(not reg.has_facility("no_such_facility") and reg.get_by_id("no_such_facility") == null, "Unknown ID returns null safely")
	var nearest: FacilityDefinition = reg.find_nearest(Vector3(-20.0, 0.0, 50.0))
	check(nearest != null and nearest.facility_id == "hospital_test_01", "find_nearest returns closest facility")

	# 独立レジストリでの重複・不正データ拒否
	var r2 := FacilityRegistry.new()
	var base: FacilityDefinition = CATALOG.get_definitions()[0].duplicate()
	check(bool(r2.register(base)["ok"]), "Fresh registry accepts valid definition")
	var dup: Dictionary = r2.register(base.duplicate())
	check(not bool(dup["ok"]) and str(dup["reason"]) == "duplicate_id" and r2.size() == 1, "Duplicate facility_id rejected without changing registry")
	var bad_cases: Dictionary = {}
	var d_empty: FacilityDefinition = base.duplicate()
	d_empty.facility_id = ""
	bad_cases["empty_id"] = d_empty
	var d_type: FacilityDefinition = base.duplicate()
	d_type.facility_id = "bad_type"
	d_type.facility_type = "castle"
	bad_cases["unknown_type"] = d_type
	var d_nan: FacilityDefinition = base.duplicate()
	d_nan.facility_id = "bad_nan"
	d_nan.vehicle_park_position = Vector3(NAN, 0.0, 0.0)
	bad_cases["non_finite"] = d_nan
	var d_oob: FacilityDefinition = base.duplicate()
	d_oob.facility_id = "bad_oob"
	d_oob.interaction_position = Vector3(900.0, 0.0, 0.0)
	bad_cases["out_of_bounds"] = d_oob
	var all_rejected: bool = true
	for k in bad_cases.keys():
		if bool(r2.register(bad_cases[k])["ok"]):
			all_rejected = false
	check(all_rejected and r2.size() == 1, "Invalid definitions (empty id / unknown type / NaN / out of bounds) rejected")
	check(r2.unregister(base.facility_id) and r2.size() == 0 and not r2.unregister(base.facility_id), "unregister removes once and is idempotent")


func test_translations() -> void:
	var prev_locale: String = TranslationServer.get_locale()
	var missing: Array[String] = []
	var keys: Array[String] = []
	for def in world.get_facility_registry().get_all():
		keys.append(def.display_name_key)
		keys.append(def.get_type_key())
		keys.append(def.get_service_status_key())
	keys.append_array(["FACILITY_STATUS_OPEN", "FACILITY_STATUS_CLOSED", "LOCATOR_OWNED_VEHICLE"])
	keys.append_array(WorldLocatorService.DIRECTION_KEYS)
	for loc in ["ja", "en"]:
		TranslationServer.set_locale(loc)
		for k in keys:
			if tr(k) == k and not missing.has("%s:%s" % [loc, k]):
				missing.append("%s:%s" % [loc, k])
	TranslationServer.set_locale(prev_locale)
	check(missing.is_empty(), "All facility name/type/service/status/direction keys translated in JA and EN", str(missing))


func test_geometry_and_layout() -> void:
	var reg: FacilityRegistry = world.get_facility_registry()
	var builder: FacilityWorldBuilder = world.get_facility_builder()
	var wb: TestWorldBuilder = world.world_builder
	var targets_ok: bool = true
	var bodies: int = 0
	var road_overlap: Array[String] = []
	var test_point_overlap: Array[String] = []
	var space: PhysicsDirectSpaceState3D = world.get_world_3d().direct_space_state
	var interaction_inside: Array[String] = []
	for def in reg.get_all():
		var t: InteractableTarget = builder.get_target(def.facility_id)
		if t == null or t.global_position.distance_to(def.interaction_position) > 0.01:
			targets_ok = false
		# インタラクション位置が建物・既存物の内部に埋まっていない
		var pq := PhysicsPointQueryParameters3D.new()
		pq.position = def.interaction_position + Vector3.UP * 1.0
		pq.collision_mask = 1
		if not space.intersect_point(pq, 1).is_empty():
			interaction_inside.append(def.facility_id)
		if not def.has_building():
			continue
		if builder.get_building_body(def.facility_id) != null:
			bodies += 1
		var half := Vector2(def.building_size.x, def.building_size.z) * 0.5 + Vector2(1.0, 1.0)
		for ix in range(-2, 3):
			for iz in range(-2, 3):
				var p := Vector3(def.world_position.x + half.x * ix / 2.0, 0.0, def.world_position.z + half.y * iz / 2.0)
				if wb.is_on_road(p) and not road_overlap.has(def.facility_id):
					road_overlap.append(def.facility_id)
		for tp in EXISTING_TEST_POINTS:
			var margin: float = 3.0
			if absf(tp.x - def.world_position.x) < def.building_size.x * 0.5 + margin and absf(tp.z - def.world_position.z) < def.building_size.z * 0.5 + margin:
				test_point_overlap.append("%s@%s" % [def.facility_id, tp])
	check(targets_ok, "Every facility has an InteractableTarget at its interaction position")
	check(bodies == 5, "5 new simple buildings generated (store / fuel station reuse existing buildings)", "bodies=%d" % bodies)
	check(interaction_inside.is_empty(), "Interaction points are not inside any collider", str(interaction_inside))
	check(road_overlap.is_empty(), "Facility buildings (with 1 m margin) do not overlap any road segment", str(road_overlap))
	check(test_point_overlap.is_empty(), "Facility buildings keep >= 3 m clearance from existing test coordinates", str(test_point_overlap))
	var fuel: FuelStation = world.get_fuel_station()
	check(fuel != null and reg.get_by_type("fuel_station")[0].interaction_position.distance_to(fuel.global_position) < 15.0, "Existing gas station kept and registered as facility")


func test_home() -> void:
	var hs: HomeService = world.get_home_service()
	var home: FacilityDefinition = hs.get_home()
	check(home != null and hs.get_home_id() == "home_test_01" and home.facility_type == "home", "Initial HOME registered (home_test_01)")
	var sp: Dictionary = hs.get_player_spawn()
	var vp: Dictionary = hs.get_vehicle_park()
	check(str(sp["source"]) == "home" and (sp["transform"] as Transform3D).origin.distance_to(home.player_spawn_position) < 0.001, "HOME player spawn from facility data")
	check(str(vp["source"]) == "home" and (vp["transform"] as Transform3D).origin.distance_to(home.vehicle_park_position) < 0.001, "HOME vehicle park from facility data")
	var exclude: Array[RID] = [vehicle.body.get_rid()]
	var val: Dictionary = hs.validate_vehicle_park(world.get_world_3d().direct_space_state, exclude)
	check(bool(val["ok"]) and bool(val["ground_found"]) and absf(float(val["ground_y"])) < 0.05, "HOME parking spot: ground found, flat, unobstructed", str(val))
	var blocker := add_static_box(Vector3(1.0, 1.0, 1.0), home.vehicle_park_position + Vector3(0.0, 0.5, 0.0))
	await frames(2)
	var val_b: Dictionary = hs.validate_vehicle_park(world.get_world_3d().direct_space_state, exclude)
	check(not bool(val_b["ok"]) and bool(val_b["blocked"]), "Obstacle on HOME parking spot is detected", str(val_b))
	blocker.queue_free()
	temp_nodes.erase(blocker)
	await frames(2)
	check(not hs.set_home("hospital_test_01") and not hs.set_home("no_such_home") and hs.get_home_id() == "home_test_01", "set_home rejects non-HOME / unknown IDs and keeps current HOME")

	# HOME 無し・不正データのフォールバック
	var fb_player := Transform3D(Basis.IDENTITY, Vector3(1.0, 0.0, 2.0))
	var fb_vehicle := Transform3D(Basis.IDENTITY, Vector3(3.0, 0.0, 4.0))
	var empty_reg := FacilityRegistry.new()
	var hs2 := HomeService.new()
	hs2.bind_registry(empty_reg)
	hs2.set_fallback_transforms(fb_player, fb_vehicle)
	check(not hs2.set_home("home_test_01") and hs2.get_home() == null, "No HOME registered: set_home fails safely")
	check(str(hs2.get_player_spawn()["source"]) == "fallback" and (hs2.get_player_spawn()["transform"] as Transform3D).origin == fb_player.origin
		and (hs2.get_vehicle_park()["transform"] as Transform3D).origin == fb_vehicle.origin, "No HOME: spawn/park fall back to provided transforms")
	var home_copy: FacilityDefinition = CATALOG.get_definitions()[0].duplicate()
	empty_reg.register(home_copy)
	check(hs2.set_home(home_copy.facility_id) and str(hs2.get_player_spawn()["source"]) == "home", "HOME set on a fresh registry")
	home_copy.player_spawn_position = Vector3(INF, 0.0, 0.0)
	check(hs2.get_home() == null and str(hs2.get_player_spawn()["source"]) == "fallback", "HOME data becoming invalid (INF) falls back safely")
	empty_reg.unregister(home_copy.facility_id)
	check(str(hs2.get_vehicle_park()["source"]) == "fallback", "Unregistered HOME falls back safely")


func test_locator_service() -> void:
	var loc: WorldLocatorService = world.get_world_locator()
	check(loc.get_pois_by_category(WorldLocatorService.PoiCategory.HOME).size() == 1
		and loc.get_pois_by_category(WorldLocatorService.PoiCategory.HOSPITAL).size() == 1
		and loc.get_pois_by_category(WorldLocatorService.PoiCategory.FUEL_STATION).size() == 1, "Facilities registered as POIs by category")
	var vid: String = loc.get_primary_owned_vehicle_id()
	var vpoi: Dictionary = loc.get_poi(vid)
	check(vid == vehicle.get_owned_vehicle_id() and bool(vpoi["found"]) and (vpoi["world_position"] as Vector3).distance_to(vehicle.body.global_position) < 0.001, "Owned vehicle POI tracks the live vehicle node")
	var bd: Dictionary = loc.get_bearing_and_distance_to(Vector3.ZERO, Vector3(0.0, 0.0, -1.0), "home_test_01")
	var home_pos: Vector3 = world.get_facility_registry().get_by_id("home_test_01").interaction_position
	check(bool(bd["found"]) and absf(float(bd["distance_m"]) - Vector2(home_pos.x, home_pos.z).length()) < 0.01, "Bearing/distance query returns horizontal distance")
	# 前方 -Z を向いて (+X, -Z) の地点は右前方（正の角度）
	var tmp := Node3D.new()
	world.add_child(tmp)
	tmp.global_position = Vector3(10.0, 0.0, -10.0)
	loc.register_node_poi("tmp_probe", WorldLocatorService.PoiCategory.DELIVERY_TARGET, "", tmp)
	var bd2: Dictionary = loc.get_bearing_and_distance_to(Vector3.ZERO, Vector3(0.0, 0.0, -1.0), "tmp_probe")
	check(absf(float(bd2["relative_angle_rad"]) - PI / 4.0) < 0.01 and str(bd2["compass_dir_key"]) == "LOC_DIR_AHEAD_RIGHT", "Right-forward target gives +45 deg / AHEAD_RIGHT", str(bd2))
	tmp.free()
	check(not loc.has_poi("tmp_probe") and not bool(loc.get_bearing_and_distance_to(Vector3.ZERO, Vector3.FORWARD, "tmp_probe")["found"]), "Freed node POI resolves as not found (no error)")
	loc.unregister_poi("tmp_probe")


## ---------------------------------------------------------------------------
func test_scanner_selection() -> void:
	var base := Vector3(-42.0, 0.02, -48.0)
	await place_player(base, base + Vector3(0.0, 0.0, -5.0))
	var a := add_test_target("tA", base + Vector3(1.0, 0.0, -2.0))
	var b := add_test_target("tB", base + Vector3(-1.0, 0.0, -2.0))
	await frames(10)
	var first: String = focused_id()
	check(first == "tA" or first == "tB", "One of two equal candidates focused", first)
	var changes0: int = world.get_interaction_scanner().get_focus_change_count()
	for i in range(60):
		player.global_position = base + Vector3(0.06 if i % 2 == 0 else -0.06, 0.0, 0.0)
		await physics_frame
	var flicker: int = world.get_interaction_scanner().get_focus_change_count() - changes0
	check(flicker == 0 and focused_id() == first, "No focus flicker while jittering between near-equal candidates", "changes=%d" % flicker)
	# 明確に近い候補へは一定時間後に切り替わる
	var other: InteractableTarget = b if first == "tA" else a
	player.global_position = other.global_position + Vector3(0.0, 0.0, 0.8)
	await frames(3)
	var switched_too_fast: bool = focused_id() == other.target_id
	await frames(15)
	check(not switched_too_fast and focused_id() == other.target_id, "Switches to clearly better candidate after short delay")
	# priority
	await clear_temp_nodes()
	await place_player(base, base + Vector3(0.0, 0.0, -5.0))
	add_test_target("near", base + Vector3(0.0, 0.0, -1.5))
	add_test_target("prio", base + Vector3(0.8, 0.0, -2.5), 2)
	await frames(10)
	check(focused_id() == "prio", "Higher priority candidate preferred over slightly closer one")
	# 無効・利用不可
	await clear_temp_nodes()
	add_test_target("disabled", base + Vector3(0.0, 0.0, -1.5), 0, false)
	await frames(10)
	check(focused_id() == "", "Disabled target never focused")
	await clear_temp_nodes()
	var closed := add_test_target("closed", base + Vector3(0.0, 0.0, -1.5))
	closed.availability_checker = func(_a: Node) -> Dictionary: return {"ok": false, "reason_key": "INTERACT_REASON_CLOSED"}
	await frames(10)
	var ptxt: String = hud.get_facility_hud().get_interaction_prompt_text()
	check(focused_id() == "closed" and ptxt.contains(tr("INTERACT_REASON_CLOSED")), "Unavailable target shows reason in prompt", ptxt)
	await tap_key(KEY_F)
	check(not hud.is_facility_panel_visible() and mode_name() == "ON_FOOT", "F on unavailable target does nothing")
	await frames(10)
	await clear_temp_nodes()


func test_range_and_occlusion() -> void:
	var hosp: FacilityDefinition = world.get_facility_registry().get_by_id("hospital_test_01")
	var door: Vector3 = hosp.interaction_position
	var out_dir := Vector3(1.0, 0.0, 0.0) # 病院の入口は東向き
	# 範囲外 → 範囲内 → 保持余裕 → 離脱
	await place_player(door + out_dir * 3.2 + Vector3.UP * 0.02, door)
	await frames(5)
	check(focused_id() == "", "3.2 m (> 3.0 m) from entrance: not focused")
	await tap_key(KEY_F)
	check(not hud.is_facility_panel_visible(), "F out of range does not open facility")
	await frames(10)
	await place_player(door + out_dir * 2.6 + Vector3.UP * 0.02, door)
	await frames(5)
	var prompt: String = hud.get_facility_hud().get_interaction_prompt_text()
	check(focused_id() == "hospital_test_01" and hud.get_facility_hud().is_interaction_prompt_visible() and prompt.contains(tr(hosp.display_name_key)), "Approach within 3 m: hospital focused and prompt shown", prompt)
	player.global_position = door + out_dir * 3.2 + Vector3.UP * 0.02
	await frames(5)
	check(focused_id() == "hospital_test_01", "Keep margin: still focused at 3.2 m (no boundary flicker)")
	player.global_position = door + out_dir * 3.6 + Vector3.UP * 0.02
	await frames(5)
	check(focused_id() == "" and not hud.get_facility_hud().is_interaction_prompt_visible(), "Leaving range clears focus and prompt")
	# 視線（背を向ける）
	await place_player(door + out_dir * 2.4 + Vector3.UP * 0.02, door + out_dir * 10.0)
	await frames(5)
	check(focused_id() == "", "Facing away from entrance: not focused")
	# 遮蔽物
	await place_player(door + out_dir * 2.6 + Vector3.UP * 0.02, door)
	var wall := add_static_box(Vector3(0.3, 3.0, 3.0), door + out_dir * 1.3 + Vector3(0.0, 1.5, 0.0))
	await frames(8)
	check(focused_id() == "", "Wall between player and entrance blocks focus")
	await tap_key(KEY_F)
	check(not hud.is_facility_panel_visible(), "F through wall does not open facility")
	wall.queue_free()
	temp_nodes.erase(wall)
	await frames(10)
	check(focused_id() == "hospital_test_01", "Focus returns after wall removed")


func test_facility_panel() -> void:
	var hosp: FacilityDefinition = world.get_facility_registry().get_by_id("hospital_test_01")
	var fhud: FacilityHud = hud.get_facility_hud()
	await place_player(hosp.interaction_position + Vector3(2.0, 0.02, 0.0), hosp.interaction_position)
	await frames(10)
	var econ: EconomySystem = world.get_economy_system()
	var clock: GameClock = world.get_game_clock()
	var bal0: int = econ.get_balance_yen()
	var t0: float = clock.get_total_elapsed_game_seconds()

	# F 長押し（キーリピート）: 1 回だけ開く
	key(KEY_F, true)
	await frames(3)
	for _i in range(10):
		key(KEY_F, true, true)
		await frames(2)
	await process_frame
	var texts: Dictionary = fhud.get_facility_panel_texts()
	check(hud.is_facility_panel_visible() and fhud.get_open_facility_id() == "hospital_test_01", "F opens hospital info panel; key repeat does not toggle it")
	check(mode_name() == "MODAL_UI" and player.is_input_blocked(), "Panel is modal: mode MODAL_UI and foot input blocked")
	check(str(texts["title"]) == tr(hosp.display_name_key) and str(texts["type"]).contains(tr("FACILITY_TYPE_HOSPITAL")) and str(texts["service"]) == tr("FACILITY_SERVICE_NOT_IMPLEMENTED"), "Panel shows name, type and not-implemented service", str(texts))
	key(KEY_F, false)
	await frames(3)
	# パネル表示中の Space / W は徒歩操作にならない
	var pos_before: Vector3 = player.global_position
	key(KEY_W, true)
	await frames(20)
	key(KEY_W, false)
	check(player.global_position.distance_to(pos_before) < 0.05, "Movement keys ignored while panel open")
	# F で閉じる → 押しっぱなしでも再度開かない
	key(KEY_F, true)
	await frames(3)
	check(not hud.is_facility_panel_visible(), "F closes the panel")
	for _i in range(8):
		key(KEY_F, true, true)
		await frames(2)
	await frames(10)
	check(not hud.is_facility_panel_visible() and world.is_interact_release_pending(), "Held F after closing does not reopen (release required)")
	key(KEY_F, false)
	await frames(3)
	check(not world.is_interact_release_pending() and mode_name() == "ON_FOOT", "Release clears the interaction guard; back to ON_FOOT")
	check(econ.get_balance_yen() == bal0 and clock.get_total_elapsed_game_seconds() - t0 < 30.0, "No money spent and no time skipped", "dt=%.1f s" % (clock.get_total_elapsed_game_seconds() - t0))

	# Esc で閉じる（ポーズにはならない）
	await frames(10)
	await tap_key(KEY_F)
	check(hud.is_facility_panel_visible(), "Re-open with F after release")
	await tap_key(KEY_ESCAPE)
	await frames(10)
	check(not hud.is_facility_panel_visible() and not paused and not hud.is_pause_visible(), "Esc closes the panel without pausing")

	# Pad A で開く・Pad B で閉じる（乗車しない）
	await tap_pad(JOY_BUTTON_A)
	check(hud.is_facility_panel_visible(), "Pad A opens the panel")
	await tap_pad(JOY_BUTTON_B)
	await frames(15)
	check(not hud.is_facility_panel_visible() and world.is_on_foot(), "Pad B closes the panel and does not board the vehicle")
	await tap_pad(JOY_BUTTON_A)
	await frames(2)
	await tap_pad(JOY_BUTTON_A)
	await frames(10)
	check(not hud.is_facility_panel_visible(), "Pad A toggles the panel closed")

	# Space（ui_accept で閉じるボタン決定）→ 押しっぱなしでもジャンプしない
	await frames(10)
	await tap_key(KEY_F)
	check(hud.is_facility_panel_visible() and fhud.get_close_button().has_focus(), "Close button focused when panel opens")
	var y0: float = player.global_position.y
	key(KEY_SPACE, true)
	var max_y: float = y0
	for _i in range(30):
		await physics_frame
		max_y = maxf(max_y, player.global_position.y)
	check(hud.is_facility_panel_visible() and max_y < y0 + 0.05, "Space held on Close button: panel stays open, no jump (Button acts on release)")
	key(KEY_SPACE, false)
	for _i in range(30):
		await physics_frame
		max_y = maxf(max_y, player.global_position.y)
	check(not hud.is_facility_panel_visible(), "Space release activates Close button")
	check(max_y < y0 + 0.05, "Closing the panel with Space does not jump", "rise=%.2f" % (max_y - y0))
	key(KEY_SPACE, true)
	max_y = player.global_position.y
	for _i in range(20):
		await physics_frame
		max_y = maxf(max_y, player.global_position.y)
	key(KEY_SPACE, false)
	check(max_y > y0 + 0.2, "Fresh Space press after release jumps normally", "rise=%.2f" % (max_y - y0))
	await frames(60)

	# ポーズ中は操作不可・解除後は操作可能
	await place_player(hosp.interaction_position + Vector3(2.0, 0.02, 0.0), hosp.interaction_position)
	await tap_key(KEY_ESCAPE)
	check(paused and hud.is_pause_visible(), "Pause opened on foot")
	await tap_key(KEY_F)
	check(not hud.is_facility_panel_visible() and not fhud.is_interaction_prompt_visible(), "F while paused does nothing; prompt hidden")
	await tap_key(KEY_ESCAPE)
	await frames(15)
	check(not paused, "Pause closed")
	await tap_key(KEY_F)
	check(hud.is_facility_panel_visible(), "F works again after pause")
	# パネル表示中にポーズ（Start）→ 解除後もパネル（モーダル）維持
	await tap_pad(JOY_BUTTON_START)
	check(paused and hud.is_facility_panel_visible(), "Start pauses with panel open")
	await tap_pad(JOY_BUTTON_START)
	await frames(10)
	check(not paused and hud.is_facility_panel_visible() and mode_name() == "MODAL_UI", "Unpause returns to modal panel")
	fhud.get_close_button().emit_signal("pressed")
	await frames(15)
	check(not hud.is_facility_panel_visible() and mode_name() == "ON_FOOT", "Close button closes panel")
	# 閉じた後の徒歩移動
	var p0: Vector3 = player.global_position
	key(KEY_S, true)
	await frames(30)
	key(KEY_S, false)
	await frames(5)
	check(player.global_position.distance_to(p0) > 0.5, "Walking works after closing the panel")

	# 他施設（HOME 表示・ガソリンスタンド表示）
	var home: FacilityDefinition = world.get_facility_registry().get_by_id("home_test_01")
	await place_player(home.interaction_position + Vector3(2.0, 0.02, 0.0), home.interaction_position)
	await frames(10)
	await tap_key(KEY_F)
	var htexts: Dictionary = fhud.get_facility_panel_texts()
	check(fhud.get_open_facility_id() == "home_test_01" and str(htexts["home"]) == tr("FACILITY_PANEL_HOME_REGISTERED"), "HOME panel shows HOME registration", str(htexts))
	await tap_key(KEY_ESCAPE)
	await frames(10)
	var opened: Array[String] = []
	for fid in ["repair_shop_test_01", "store_test_01", "lodging_test_01", "delivery_depot_test_01", "fuel_station_test_01"]:
		var def: FacilityDefinition = world.get_facility_registry().get_by_id(fid)
		var t: InteractableTarget = world.get_facility_builder().get_target(fid)
		# 入口の外側（建物と反対側）2 m から入口を見る
		var outward: Vector3 = Vector3(def.interaction_position.x - def.world_position.x, 0.0, def.interaction_position.z - def.world_position.z).normalized()
		if fid == "fuel_station_test_01":
			outward = Vector3(0.0, 0.0, 1.0)
		await place_player(t.global_position + outward * 2.0 + Vector3.UP * 0.02, t.global_position)
		await frames(10)
		await tap_key(KEY_F)
		if fhud.get_open_facility_id() == fid:
			opened.append(fid)
		await tap_key(KEY_ESCAPE)
		await frames(12)
	check(opened.size() == 5, "Repair shop / store / inn / depot / gas station panels open from their entrances", str(opened))


func test_vehicle_locator_hud() -> void:
	var fhud: FacilityHud = hud.get_facility_hud()
	var vpos: Vector3 = vehicle.body.global_position
	var start := vpos + Vector3(-20.0, 0.0, -12.0)
	start.y = 0.05
	await place_player(start, vpos)
	await frames(5)
	var dist_exp: float = Vector2(vpos.x - player.global_position.x, vpos.z - player.global_position.z).length()
	var txt: String = fhud.get_vehicle_locator_text()
	check(fhud.is_vehicle_locator_visible() and txt.contains(tr("LOCATOR_OWNED_VEHICLE")) and txt.contains("%d m" % int(round(dist_exp))), "On foot: locator visible with distance in m", txt)
	check(absf(fhud.get_vehicle_locator_angle()) < 0.1, "Facing the car: arrow points up (~0 rad)", "%.3f" % fhud.get_vehicle_locator_angle())
	for view_name in ["third", "first"]:
		if view_name == "first":
			await tap_key(KEY_C)
			await frames(5)
		for yaw_off in [PI / 2.0, -PI / 2.0, PI]:
			var d := Vector3(vpos.x - player.global_position.x, 0.0, vpos.z - player.global_position.z).normalized()
			player.set_look_angles(atan2(-d.x, -d.z) + yaw_off, 0.0, false)
			await frames(4)
			var cam: Camera3D = player.get_active_camera()
			var right: Vector3 = cam.global_transform.basis.x
			var to_v := Vector3(vpos.x - cam.global_position.x, 0.0, vpos.z - cam.global_position.z).normalized()
			var ang: float = fhud.get_vehicle_locator_angle()
			var expect_sign: float = signf(to_v.dot(right))
			var ok: bool
			if absf(yaw_off) > 3.0:
				ok = absf(absf(ang) - PI) < 0.2
			else:
				ok = absf(absf(ang) - PI / 2.0) < 0.2 and signf(ang) == expect_sign
			check(ok, "%s-person: camera turned %d deg -> arrow follows" % [view_name, int(rad_to_deg(yaw_off))], "angle=%.2f expect_sign=%d cam=%s" % [ang, int(expect_sign), player.get_camera_view_name()])
	await tap_key(KEY_C)
	await frames(5)
	# 所有車両なし（登録解除）→ 非表示・エラーなし → 再登録で復帰
	var loc: WorldLocatorService = world.get_world_locator()
	var vid: String = loc.get_primary_owned_vehicle_id()
	loc.unregister_poi(vid)
	await frames(3)
	check(not fhud.is_vehicle_locator_visible(), "No owned vehicle: locator hidden safely")
	loc.register_node_poi(vid, WorldLocatorService.PoiCategory.OWNED_VEHICLE, "LOCATOR_OWNED_VEHICLE", vehicle.body)
	await frames(3)
	check(fhud.is_vehicle_locator_visible(), "Re-registered vehicle: locator shown again")
	# ポーズ中は非表示
	await tap_key(KEY_ESCAPE)
	check(not fhud.is_vehicle_locator_visible(), "Locator hidden while paused")
	await tap_key(KEY_ESCAPE)
	await frames(10)


func test_driving_isolation() -> void:
	var fhud: FacilityHud = hud.get_facility_hud()
	# 車両の運転席側へ戻って G で乗車
	var vb: RigidBody3D = vehicle.body
	var side: Vector3 = -vb.global_transform.basis.x
	await place_player(vb.global_position + side * 1.8 + Vector3(0.0, -vb.global_position.y + 0.05, 0.0), vb.global_position)
	await frames(10)
	await tap_key(KEY_G)
	await frames(20)
	check(not world.is_on_foot() and mode_name() == "DRIVING", "Re-boarded with G")
	check(not fhud.is_vehicle_locator_visible() and not fhud.is_interaction_prompt_visible(), "Driving: locator and interaction prompt hidden")
	# 運転中の F は従来どおり給油メニュー（施設パネルではない）
	await tap_key(KEY_F)
	check(hud.is_refuel_menu_visible() and not hud.is_facility_panel_visible(), "Driving: F opens refuel menu, not facility panel")
	await tap_key(KEY_ESCAPE)
	await frames(10)
	check(not hud.is_refuel_menu_visible() and not paused, "Refuel menu closes with Esc")
	# PB（Space）
	var pb0: bool = vehicle.is_parking_brake_engaged()
	await tap_key(KEY_SPACE)
	var pb1: bool = vehicle.is_parking_brake_engaged()
	await tap_key(KEY_SPACE)
	check(pb1 != pb0 and vehicle.is_parking_brake_engaged() == pb0, "Driving: Space still toggles PB after 9-D flow")
