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
	# 9-F で入口は室内へ入る挙動になった。9-D の施設情報パネル（モーダル・入力・レイアウト）の検証は情報パネル専用モードで行う
	# （室内への入退館は phase9f_life_economy_test.gd で検証）
	world.get_life().info_only_entrance = true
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
	await test_locator_eight_directions()
	await test_hud_screen_layout()
	await test_driving_isolation()
	await test_facility_access_routes()
	await test_drive_into_facilities()
	await test_refuel_menu_gate()
	await test_road_recovery()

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
				if on_road_excluding(wb, p, "Access_" + def.facility_id) and not road_overlap.has(def.facility_id):
					road_overlap.append(def.facility_id)
		for tp in EXISTING_TEST_POINTS:
			var margin: float = 3.0
			if absf(tp.x - def.world_position.x) < def.building_size.x * 0.5 + margin and absf(tp.z - def.world_position.z) < def.building_size.z * 0.5 + margin:
				test_point_overlap.append("%s@%s" % [def.facility_id, tp])
	check(targets_ok, "Every facility has an InteractableTarget at its interaction position")
	check(bodies == 5, "5 new simple buildings generated (store / fuel station reuse existing buildings)", "bodies=%d" % bodies)
	check(interaction_inside.is_empty(), "Interaction points are not inside any collider", str(interaction_inside))
	check(road_overlap.is_empty(), "Facility buildings (with 1 m margin) do not overlap any road segment except their own driveway", str(road_overlap))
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
	# 運転中の F はガソリンスタンド外では給油メニューも施設パネルも開かず、通知も出さない
	# （Phase 9-D 最終補修 → 9-E 実機フィードバックで通知を廃止。給油レーン内の検証は test_refuel_menu_gate）
	hud.show_notice("", false, 0.5)
	await tap_key(KEY_F)
	check(not hud.is_refuel_menu_visible() and not hud.is_facility_panel_visible() and hud.get_notice_text() == "",
		"Driving away from gas station: F opens neither refuel menu nor facility panel (no notice)", hud.get_notice_text())
	await tap_key(KEY_ESCAPE)
	await frames(10)
	check(paused, "Esc after F pauses normally (no hidden menu consumed it)")
	await tap_key(KEY_ESCAPE)
	await frames(10)
	check(not paused and not hud.is_refuel_menu_visible(), "Pause closed")
	# PB（Space）
	var pb0: bool = vehicle.is_parking_brake_engaged()
	await tap_key(KEY_SPACE)
	var pb1: bool = vehicle.is_parking_brake_engaged()
	await tap_key(KEY_SPACE)
	check(pb1 != pb0 and vehicle.is_parking_brake_engaged() == pb0, "Driving: Space still toggles PB after 9-D flow")



## ---------------------------------------------------------------------------
## Phase 9-D 実機フィードバック修正: 画面上の実矩形・方向案内・進入路
## ---------------------------------------------------------------------------
static func seg_contains(seg: Dictionary, p: Vector3, margin: float = 0.0) -> bool:
	var c: Vector3 = seg["center"]
	var rel := Vector3(p.x - c.x, 0.0, p.z - c.z)
	return absf(rel.dot(seg["forward"])) <= float(seg["length"]) * 0.5 + margin and absf(rel.dot(seg["right"])) <= float(seg["width"]) * 0.5 + margin


func on_road_excluding(wb: TestWorldBuilder, p: Vector3, exclude_id: String) -> bool:
	for seg in wb.get_road_segments():
		if str(seg["id"]) != exclude_id and seg_contains(seg, p):
			return true
	return false


func rect_inside(inner: Rect2, outer: Rect2, tol: float = 0.5) -> bool:
	return inner.size.x > 1.0 and inner.size.y > 1.0 and inner.position.x >= outer.position.x - tol and inner.position.y >= outer.position.y - tol \
		and inner.end.x <= outer.end.x + tol and inner.end.y <= outer.end.y + tol


func existing_hud_rects() -> Dictionary:
	var out: Dictionary = {}
	for n in ["TopInfoPanel", "HelpPanel", "SpeedPanel", "BoardingPromptPanel", "NoticePanel", "StationPromptPanel", "DebugPanel"]:
		var c: Control = hud.get_node_or_null("RootControl/" + n) as Control
		if c != null and c.is_visible_in_tree():
			out[n] = c.get_global_rect()
	return out


## 1 つの画面サイズで、プロンプト・案内・パネル・閉じるボタンの実矩形を検査する
func check_layout_at(label: String, check_overlap: bool) -> void:
	var fhud: FacilityHud = hud.get_facility_hud()
	var screen: Rect2 = root.get_visible_rect()
	var hud_rect: Rect2 = fhud.get_global_rect()
	check(hud_rect.is_equal_approx(Rect2(Vector2.ZERO, screen.size)), "[%s] FacilityHud covers the whole screen" % label, "hud=%s screen=%s" % [hud_rect, screen])
	var prompt: Rect2 = fhud.get_layout_rect("prompt")
	var loc: Rect2 = fhud.get_layout_rect("locator")
	var arrow: Rect2 = fhud.get_layout_rect("locator_arrow")
	check(fhud.is_interaction_prompt_visible() and rect_inside(prompt, screen), "[%s] Interaction prompt fully on screen" % label, "prompt=%s" % prompt)
	check(absf(prompt.get_center().x - screen.size.x * 0.5) < 1.0 and prompt.position.y > screen.size.y * 0.55 and absf(prompt.end.y - (screen.size.y - FacilityHud.PROMPT_BOTTOM_OFFSET_PX)) < 1.0,
		"[%s] Prompt is bottom-centre" % label, "prompt=%s" % prompt)
	check(fhud.is_vehicle_locator_visible() and rect_inside(loc, screen) and rect_inside(arrow, loc) and absf(loc.get_center().x - screen.size.x * 0.5) < 1.0,
		"[%s] Vehicle locator (with arrow) fully on screen, top-centre" % label, "loc=%s arrow=%s" % [loc, arrow])
	if check_overlap:
		var hits: Array[String] = []
		var others: Dictionary = existing_hud_rects()
		for n in others.keys():
			for part in [["prompt", prompt], ["locator", loc]]:
				if (others[n] as Rect2).intersects(part[1] as Rect2):
					hits.append("%s/%s" % [part[0], n])
		check(hits.is_empty(), "[%s] Prompt / locator do not overlap existing HUD panels" % label, str(hits))
	# 施設情報パネル
	await tap_key(KEY_F)
	await frames(2)
	await process_frame
	var info: Rect2 = fhud.get_layout_rect("info")
	var close: Rect2 = fhud.get_layout_rect("close")
	check(hud.is_facility_panel_visible() and rect_inside(info, screen), "[%s] Facility panel fully on screen" % label, "info=%s" % info)
	check(info.get_center().distance_to(screen.get_center()) < 1.5, "[%s] Facility panel centred" % label, "centre=%s screen=%s" % [info.get_center(), screen.get_center()])
	check(rect_inside(close, info) and rect_inside(close, screen) and close.size.x >= 100.0, "[%s] Close button inside panel and screen" % label, "close=%s" % close)
	if check_overlap:
		var top: Rect2 = existing_hud_rects().get("TopInfoPanel", Rect2())
		check(not top.intersects(info), "[%s] Facility panel does not overlap time/money HUD" % label)
	# パネルの全ラベルが矩形内に収まる（折り返し含む）
	var all_in: bool = true
	for lbl in fhud.find_children("*", "Label", true, false):
		var l := lbl as Label
		if l.is_visible_in_tree() and info.has_point(l.get_global_rect().get_center()) and not rect_inside(l.get_global_rect(), info):
			all_in = false
	check(all_in, "[%s] All panel labels fit inside the panel" % label)
	await tap_key(KEY_ESCAPE)
	await frames(8)


func test_hud_screen_layout() -> void:
	var hosp: FacilityDefinition = world.get_facility_registry().get_by_id("hospital_test_01")
	await place_player(hosp.interaction_position + Vector3(2.0, 0.02, 0.0), hosp.interaction_position)
	await frames(10)
	var prev_mode: Window.ContentScaleMode = root.content_scale_mode
	var prev_size: Vector2i = root.size
	var prev_locale: String = TranslationServer.get_locale()
	# 1) プロジェクト既定（canvas_items / keep）: ウィンドウサイズ・比率が変わっても論理 1280×720 内に収まる
	for win in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1080), Vector2i(1024, 768)]:
		root.size = win
		await frames(3)
		await check_layout_at("window %dx%d (keep)" % [win.x, win.y], true)
	# 2) 実解像度レイアウト（拡大縮小なし）: 1280×720・1920×1080・21:9・4:3・小画面、日本語/英語
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	for loc in ["ja", "en"]:
		TranslationServer.set_locale(loc)
		for sz in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1080), Vector2i(1024, 768), Vector2i(800, 600)]:
			root.size = sz
			await frames(3)
			await process_frame
			check(root.get_visible_rect().size == Vector2(sz), "viewport resized to %dx%d" % [sz.x, sz.y])
			await check_layout_at("%s %dx%d" % [loc, sz.x, sz.y], sz.x >= 1024)
	# 3) パネル表示中のサイズ変更に追従
	TranslationServer.set_locale("ja")
	root.size = Vector2i(1280, 720)
	await frames(3)
	await tap_key(KEY_F)
	var fhud: FacilityHud = hud.get_facility_hud()
	for sz in [Vector2i(1920, 1080), Vector2i(1024, 768), Vector2i(1280, 720)]:
		root.size = sz
		await frames(2)
		await process_frame
		var info: Rect2 = fhud.get_layout_rect("info")
		check(info.get_center().distance_to(Vector2(sz) * 0.5) < 1.5 and rect_inside(fhud.get_layout_rect("close"), Rect2(Vector2.ZERO, Vector2(sz))),
			"Open panel follows resize to %dx%d (centred, close button on screen)" % [sz.x, sz.y], "info=%s" % info)
	await tap_key(KEY_ESCAPE)
	await frames(8)
	TranslationServer.set_locale(prev_locale)
	root.content_scale_mode = prev_mode
	root.size = prev_size
	await frames(3)


## 8 方位: 実カメラ基準で車の位置を前後左右・斜めに置き、角度・方位文字・矢印先端の画面方向を検証する
func test_locator_eight_directions() -> void:
	var fhud: FacilityHud = hud.get_facility_hud()
	var vpos: Vector3 = vehicle.body.global_position
	for view_name in ["ThirdPerson", "FirstPerson"]:
		if player.get_camera_view_name() != view_name:
			await tap_key(KEY_C)
			await frames(5)
		var bad: Array[String] = []
		for k in range(8):
			var theta: float = float(k) * PI / 4.0
			# カメラ前方 -Z（yaw 0）のまま、車が相対角 theta（右 = 正）に来る位置へプレイヤーを置く
			var dir := Vector3(sin(theta), 0.0, -cos(theta))
			player.velocity = Vector3.ZERO
			player.global_position = Vector3(vpos.x, 0.05, vpos.z) - dir * 12.0
			player.set_look_angles(0.0, 0.0, false)
			await frames(5)
			var ang: float = fhud.get_vehicle_locator_angle()
			# 期待値: プレイヤー位置から見た車の方向を、実カメラの水平な右/前方で表す（右 = 画面 +x、前方 = 画面上 -y）
			var cam: Camera3D = player.get_active_camera()
			var cam_r: Vector3 = Vector3(cam.global_transform.basis.x.x, 0.0, cam.global_transform.basis.x.z).normalized()
			var cam_f: Vector3 = Vector3(-cam.global_transform.basis.z.x, 0.0, -cam.global_transform.basis.z.z).normalized()
			var to_car: Vector3 = Vector3(vpos.x - player.global_position.x, 0.0, vpos.z - player.global_position.z).normalized()
			var expect_screen := Vector2(to_car.dot(cam_r), -to_car.dot(cam_f))
			var tip := Vector2(sin(ang), -cos(ang)) # LocatorArrow の先端方向
			var dir_key: String = WorldLocatorService.DIRECTION_KEYS[k]
			var txt: String = fhud.get_vehicle_locator_text()
			if tip.dot(expect_screen) < cos(deg_to_rad(12.0)) or not txt.ends_with(tr(dir_key)):
				bad.append("k=%d ang=%.2f tip=%s expect=%s txt=%s" % [k, ang, tip, expect_screen, txt])
		check(bad.is_empty() and player.get_camera_view_name() == view_name, "%s: arrow tip and direction text correct for 8 directions (ahead/behind/left/right/diagonals)" % view_name, "%s view=%s" % [bad, player.get_camera_view_name()])
	if player.get_camera_view_name() != "ThirdPerson":
		await tap_key(KEY_C)
		await frames(5)
	# 真下を見下ろしても方向が失われない（水平前方の代替）
	player.global_position = Vector3(vpos.x, 0.05, vpos.z) - Vector3(10.0, 0.0, 0.0)
	player.set_look_angles(0.0, -1.5, false)
	await frames(5)
	var ang_down: float = fhud.get_vehicle_locator_angle()
	check(absf(ang_down - PI / 2.0) < 0.35, "Looking steeply down: car to the right still shown as right", "ang=%.2f" % ang_down)
	player.set_look_angles(0.0, 0.0, false)
	await frames(3)


## 進入路: 路面判定の連続性、建物との接続、車体寸法の通り抜け、駐車位置の安全性
func test_facility_access_routes() -> void:
	var reg: FacilityRegistry = world.get_facility_registry()
	var wb: TestWorldBuilder = world.world_builder
	var space: PhysicsDirectSpaceState3D = world.get_world_3d().direct_space_state
	var exclude: Array[RID] = [vehicle.body.get_rid(), player.get_rid()]
	var hs: HomeService = world.get_home_service()
	var with_road: Array[String] = []
	var surface_bad: Array[String] = []
	var sweep_bad: Array[String] = []
	var park_bad: Array[String] = []
	var walk_bad: Array[String] = []
	var points_bad: Array[String] = []
	var segs: Array[Dictionary] = wb.get_road_segments()
	for def in reg.get_all():
		if def.has_vehicle_parking:
			var pv: Dictionary = HomeService.validate_park_transform(space, def.get_vehicle_park_transform(), exclude)
			# 既存駐車場を使う施設（進入路なし: コンビニ）は既存の舗装駐車場上、それ以外は進入路の路面上
			var paved: bool = wb.is_on_road(def.vehicle_park_position) if def.has_access_road() else true
			if not bool(pv["ok"]) or not paved:
				park_bad.append("%s %s on_road=%s" % [def.facility_id, pv, wb.is_on_road(def.vehicle_park_position)])
			# 駐車位置から入口まで徒歩で行ける（腰の高さで遮蔽なし）
			var rq := PhysicsRayQueryParameters3D.create(def.vehicle_park_position + Vector3.UP * 0.9, def.interaction_position + Vector3.UP * 0.9, 1)
			var t: InteractableTarget = world.get_facility_builder().get_target(def.facility_id)
			var body: StaticBody3D = world.get_facility_builder().get_building_body(def.facility_id)
			rq.exclude = exclude
			var hit: Dictionary = space.intersect_ray(rq)
			if not hit.is_empty() and (body == null or hit.get("collider") != body):
				walk_bad.append("%s blocked by %s" % [def.facility_id, (hit.get("collider") as Node).name])
			if t == null:
				walk_bad.append(def.facility_id + " no target")
		if not def.has_access_road():
			continue
		with_road.append(def.facility_id)
		# 始点は既存道路上（自分の進入路を除く）、終点は建物前
		if not on_road_excluding(wb, def.access_road_from - (def.access_road_to - def.access_road_from).normalized() * 0.3, "Access_" + def.facility_id):
			surface_bad.append(def.facility_id + " start not on existing road")
		var n: int = 24
		var to_inner: Vector3 = def.access_road_to - (def.access_road_to - def.access_road_from).normalized() * 0.3
		for i in range(n + 1):
			var p: Vector3 = def.access_road_from.lerp(to_inner, float(i) / float(n))
			if not wb.is_on_road(p):
				surface_bad.append("%s gap at %s" % [def.facility_id, p])
				break
		# 車体（幅 2.0 m・長さ 4.7 m・地上 0.15〜1.6 m）を進入路に沿って動かし、固定物と干渉しない
		var dir: Vector3 = (def.access_road_to - def.access_road_from).normalized()
		var yaw: float = atan2(dir.x, dir.z)
		var shape := BoxShape3D.new()
		shape.size = Vector3(2.0, 1.45, 4.7)
		var sq := PhysicsShapeQueryParameters3D.new()
		sq.shape = shape
		sq.collision_mask = 1
		sq.exclude = exclude
		var travel: float = def.access_road_from.distance_to(def.access_road_to) - 2.6
		var d: float = 0.0
		while d <= travel:
			sq.transform = Transform3D(Basis(Vector3.UP, yaw), def.access_road_from + dir * d + Vector3.UP * 0.875)
			var hits: Array[Dictionary] = space.intersect_shape(sq, 4)
			if not hits.is_empty():
				sweep_bad.append("%s at %.1f m: %s" % [def.facility_id, d, (hits[0].get("collider") as Node).name])
				break
			d += 0.5
		# 進入路が既存テスト座標を含まない
		for seg in segs:
			if str(seg["id"]) == "Access_" + def.facility_id:
				for tp in EXISTING_TEST_POINTS:
					if seg_contains(seg, tp, 1.0):
						points_bad.append("%s@%s" % [def.facility_id, tp])
	check(with_road.size() == 5 and with_road.has("home_test_01") and with_road.has("hospital_test_01") and with_road.has("repair_shop_test_01"),
		"HOME / hospital / repair shop / inn / depot have paved driveways from an existing road", str(with_road))
	check(surface_bad.is_empty(), "Driveways start on an existing road and are continuous road surface up to the building", str(surface_bad))
	check(sweep_bad.is_empty(), "Car-sized box passes along every driveway without hitting fixed objects", str(sweep_bad))
	check(park_bad.is_empty(), "Every parking spot is on paved road surface, flat and unobstructed", str(park_bad))
	check(walk_bad.is_empty(), "Walking line from each parking spot to its entrance is clear", str(walk_bad))
	check(points_bad.is_empty(), "Driveways keep clear of existing test coordinates", str(points_bad))
	# 道路復帰（R）の復帰先には進入路を使わない（既存の幹線へ戻る）
	var rec: Dictionary = wb.find_nearest_safe_road(reg.get_by_id("home_test_01").vehicle_park_position)
	check(bool(rec.get("found", false)) and not str(rec.get("segment_name", "")).begins_with("Access_"), "Road recovery from a driveway targets a through road", str(rec.get("segment_name", "")))


## 実走行: 左側通行の車線から進入路へ曲がり、駐車位置付近まで自走できる（統合/旧物理両方）
func drive_route(waypoints: Array[Vector3], max_sec: float) -> Dictionary:
	var body: RigidBody3D = vehicle.body
	var goal: Vector3 = waypoints[waypoints.size() - 1]
	var idx: int = 1
	var frames_n: int = int(max_sec * 60.0)
	var off_road_frames: int = 0
	var wb: TestWorldBuilder = world.world_builder
	var reached: bool = false
	for _f in range(frames_n):
		var pos: Vector3 = body.global_position
		var flat := Vector3(pos.x, 0.0, pos.z)
		while idx < waypoints.size() - 1 and flat.distance_to(Vector3(waypoints[idx].x, 0.0, waypoints[idx].z)) < 3.5:
			idx += 1
		var target: Vector3 = waypoints[idx]
		var to_t := Vector3(target.x - pos.x, 0.0, target.z - pos.z)
		var fwd: Vector3 = vehicle.get_forward_direction()
		fwd = Vector3(fwd.x, 0.0, fwd.z).normalized()
		var right: Vector3 = fwd.cross(Vector3.UP)
		var ang: float = atan2(to_t.normalized().dot(right), to_t.normalized().dot(fwd))
		var steer: float = clampf(-ang * 2.2, -1.0, 1.0) # steer + = 左
		var speed: float = vehicle.get_horizontal_speed_mps()
		var dist_goal: float = Vector2(goal.x - pos.x, goal.z - pos.z).length()
		var target_speed: float = 4.0 if dist_goal > 6.0 else 1.6
		var throttle: float = 0.35 if speed < target_speed else 0.0
		var brake: float = 0.0 if speed < target_speed + 0.8 else 0.4
		if dist_goal < 1.2 or (idx == waypoints.size() - 1 and to_t.dot(fwd) < 0.0 and dist_goal < 3.0):
			reached = true
			vehicle.set_external_input(0.0, 1.0, 0.0)
			break
		vehicle.set_external_input(throttle, brake, steer)
		if not wb.is_on_road(pos):
			off_road_frames += 1
		await physics_frame
	await frames(60)
	var end_pos: Vector3 = body.global_position
	vehicle.body.call("clear_external_input")
	return {"reached": reached, "end": end_pos, "dist": Vector2(goal.x - end_pos.x, goal.z - end_pos.z).length(), "off_road_frames": off_road_frames,
		"up": vehicle.get_up_alignment()}


func test_drive_into_facilities() -> void:
	var reg: FacilityRegistry = world.get_facility_registry()
	if world.is_on_foot():
		check(false, "Drive test requires the player to be driving")
		return
	var body: RigidBody3D = vehicle.body
	for fid in ["home_test_01", "hospital_test_01", "lodging_test_01", "repair_shop_test_01", "delivery_depot_test_01"]:
		var def: FacilityDefinition = reg.get_by_id(fid)
		var into: Vector3 = (def.access_road_to - def.access_road_from).normalized()
		# 左側通行: 施設側の車線（施設へ左折で入る車線）を、進入路の 12 m 手前から走る
		var along: Vector3 = Vector3(-into.z, 0.0, into.x) # 進入方向を右へ 90° 回した向き = 施設を左に見る走行方向
		var lane_center: Vector3 = def.access_road_from - into * 2.5 # 路肩から 2.5 m 内側（左車線の中央）
		var start: Vector3 = lane_center - along * 12.0 # 配送センター西側の坂道コース（x <= -62）を避ける距離
		body.call("clear_external_input")
		body.call("set_parking_brake_engaged", false)
		body.linear_velocity = Vector3.ZERO
		body.angular_velocity = Vector3.ZERO
		body.global_transform = Transform3D(Basis(Vector3.UP, atan2(along.x, along.z)), start + Vector3.UP * 0.3)
		vehicle.set_external_input(0.0, 1.0, 0.0)
		await frames(30)
		# 始動条件（停止・P・ブレーキ）を満たしてからエンジン始動 → D
		body.call("request_shift_position", TransmissionBase.ShiftPosition.P)
		await frames(5)
		if not vehicle.is_engine_running():
			body.call("start_engine")
			await frames(60)
		body.call("request_shift_position", TransmissionBase.ShiftPosition.D)
		await frames(10)
		print("drive %s: engine=%s shift=%s pb=%s blocked=%s mode=%s" % [fid, vehicle.is_engine_running(), vehicle.get_shift_position_name(), vehicle.is_parking_brake_engaged(), vehicle.is_input_blocked(), mode_name()])
		var route: Array[Vector3] = [start, lane_center - along * 4.0, def.access_road_from + into * 2.5, def.vehicle_park_position]
		var r: Dictionary = await drive_route(route, 30.0)
		check(bool(r["reached"]) and float(r["dist"]) < 2.5 and float(r["up"]) > 0.95 and int(r["off_road_frames"]) == 0,
			"Drive from left-hand lane into %s driveway and reach the parking spot" % fid,
			"reached=%s dist=%.2f off_road_frames=%d up=%.3f" % [r["reached"], r["dist"], r["off_road_frames"], r["up"]])
		body.call("request_shift_position", TransmissionBase.ShiftPosition.P)
		await frames(10)



## ---------------------------------------------------------------------------
## Phase 9-D 最終補修: 給油メニューの表示条件・道路復帰
## ---------------------------------------------------------------------------
func teleport_car(pos: Vector3, yaw: float, vel: Vector3 = Vector3.ZERO) -> void:
	var body: RigidBody3D = vehicle.body
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	body.global_transform = Transform3D(Basis(Vector3.UP, yaw), pos)
	PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, body.global_transform)
	if vel != Vector3.ZERO:
		body.linear_velocity = vel
		PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, vel)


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


func expect_refuel_gate(label: String, use_pad: bool, expect_open: bool, expect_notice_key: String) -> void:
	hud.show_notice("", false, 0.5)
	if use_pad:
		await tap_pad(JOY_BUTTON_A)
	else:
		await tap_key(KEY_F)
	var opened: bool = hud.is_refuel_menu_visible()
	var notice: String = hud.get_notice_text()
	var ok: bool = opened == expect_open and not hud.is_facility_panel_visible()
	if expect_notice_key == "<none>":
		ok = ok and notice == ""
	elif expect_notice_key != "":
		ok = ok and notice == InputPromptDb.tr_input(expect_notice_key)
	check(ok, "Refuel %s (%s): menu %s" % [label, "Pad A" if use_pad else "F", "opens" if expect_open else "stays closed"], "opened=%s notice=%s" % [opened, notice])


func test_refuel_menu_gate() -> void:
	var station: FuelStation = world.get_fuel_station()
	var econ: EconomySystem = world.get_economy_system()
	var fuel: FuelSystem = vehicle.get_fuel_system()
	vehicle.body.call("clear_external_input")
	# 1) 範囲外（停車・P・エンジン停止でも開かない）
	teleport_car(Vector3(2.5, 0.3, -60.0), 0.0)
	await car_engine(false)
	await frames(20)
	# 9-E 実機フィードバック: 範囲外では通知しない（メニューも開かない）
	await expect_refuel_gate("out of zone, P / engine OFF, no notice", false, false, "<none>")
	await expect_refuel_gate("out of zone, P / engine OFF, no notice", true, false, "<none>")
	# 2) 範囲内で走行中 → 停車の案内のみ
	var lane: Vector3 = station.get_refuel_lane_world_position(0)
	teleport_car(lane - Vector3(0.0, 0.0, 5.0), 0.0)
	await car_engine(true)
	await car_shift(TransmissionBase.ShiftPosition.D)
	vehicle.set_external_input(0.6, 0.0, 0.0)
	for _i in range(120):
		await physics_frame
		if vehicle.get_horizontal_speed_mps() > 1.0:
			break
	var moving_in_zone: bool = station.is_vehicle_in_zone(vehicle) and vehicle.get_horizontal_speed_mps() > 0.5
	check(moving_in_zone, "Setup: moving inside the refuel zone", "speed=%.2f" % vehicle.get_horizontal_speed_mps())
	await expect_refuel_gate("in zone, moving", false, false, "REFUEL_ERR_NOT_STATIONARY")
	# 3) 停車・D → P を案内、4) P・エンジン ON → エンジン停止を案内
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(90)
	await expect_refuel_gate("in zone, stopped in D", true, false, "REFUEL_ERR_NOT_PARK")
	await car_shift(TransmissionBase.ShiftPosition.P)
	await frames(10)
	await expect_refuel_gate("in zone, P / engine ON", false, false, "REFUEL_ERR_ENGINE_ON")
	# 5) 停車・P・エンジン停止 → 開く（F で閉じる、Pad A で開く、B で閉じる）
	await car_engine(false)
	vehicle.body.call("clear_external_input")
	await frames(20)
	check(bool(station.check_refuel_conditions(vehicle)["in_zone"]) and vehicle.get_engine_state_name() == "OFF" and vehicle.get_shift_position_name() == "P", "Setup: stopped in zone, P, engine OFF")
	await expect_refuel_gate("ready", false, true, "")
	await tap_key(KEY_F)
	check(not hud.is_refuel_menu_visible(), "F closes the open refuel menu")
	await expect_refuel_gate("ready", true, true, "")
	await tap_pad(JOY_BUTTON_B)
	await frames(5)
	check(not hud.is_refuel_menu_visible() and not vehicle.is_input_blocked(), "Pad B closes the refuel menu and unblocks driving input")
	# 6) 給油・決済は従来どおり
	fuel.set_fuel_l(maxf(fuel.get_fuel_l() - 10.0, 5.0))
	var fuel0: float = fuel.get_fuel_l()
	var bal0: int = econ.get_balance_yen()
	await tap_key(KEY_F)
	var started: bool = hud.is_refuel_menu_visible() and station.start_refuel_amount(vehicle, 3.0)
	for _i in range(600):
		await physics_frame
		if not station.is_refueling():
			break
	var added: float = fuel.get_fuel_l() - fuel0
	var paid: int = bal0 - econ.get_balance_yen()
	check(started and absf(added - 3.0) < 0.05 and paid == station.get_last_paid_yen() and paid > 0, "Refuel 3 L and settlement unchanged",
		"added=%.2f paid=%d last_paid=%d" % [added, paid, station.get_last_paid_yen()])
	await tap_key(KEY_ESCAPE)
	await frames(10)
	check(not hud.is_refuel_menu_visible() and not paused, "Refuel menu closed after refuelling")


## 1 回の R 復帰を実行し、前後の位置・距離・選択理由を記録して返す
func do_reset(label: String) -> Dictionary:
	var from: Vector3 = vehicle.body.global_position
	await tap_key(KEY_R)
	await frames(20)
	var rd: Dictionary = vehicle.get_road_recovery_debug_state()
	var to: Vector3 = vehicle.body.global_position
	var info: Dictionary = {
		"from": from, "to": to, "dist": Vector2(to.x - from.x, to.z - from.z).length(),
		"source": str(rd["last_reset_source"]), "segment": str(rd["last_reset_segment"]), "key": str(rd["last_reset_reason_key"]),
		"verified": bool(rd["last_reset_verified_on_road"]), "on_road": world.world_builder.is_on_road(to),
		"up": vehicle.get_up_alignment(), "checked": int(rd["last_reset_candidates_checked"]), "rejected": rd["last_reset_rejected"],
	}
	print("recovery %s: from=(%.1f, %.1f, %.1f) to=(%.1f, %.1f, %.1f) dist=%.1f m source=%s segment=%s checked=%d rejected=%s" % [
		label, from.x, from.y, from.z, to.x, to.y, to.z, info["dist"], info["source"], info["segment"], info["checked"], str(info["rejected"])])
	return info


func record_checkpoint_at(pos: Vector3, yaw: float) -> bool:
	vehicle.body.call("clear_safe_road_checkpoint")
	var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
	for _i in range(8):
		teleport_car(pos, yaw, fwd * 6.0)
		await frames(2)
		if bool(vehicle.body.call("has_safe_road_checkpoint")):
			return true
	return false


func test_road_recovery() -> void:
	var wb: TestWorldBuilder = world.world_builder
	vehicle.body.call("clear_external_input")
	await car_engine(true)
	var fuel: FuelSystem = vehicle.get_fuel_system()
	var econ: EconomySystem = world.get_economy_system()
	# A) 最後の安全地点が遠く、現在地付近に別の安全な道路がある
	var cp_ok: bool = await record_checkpoint_at(Vector3(2.5, 0.3, -150.0), 0.0)
	var cp_pos: Vector3 = vehicle.get_road_recovery_debug_state()["safe_checkpoint_pos"]
	teleport_car(Vector3(60.0, 0.3, 92.0), PI / 2.0)
	await frames(5)
	var fuel0: float = fuel.get_fuel_l()
	var bal0: int = econ.get_balance_yen()
	var odo0: float = float(vehicle.body.call("get_odometer_m"))
	var a: Dictionary = await do_reset("far checkpoint, near other road")
	check(cp_ok and a["source"] == "nearest" and str(a["segment"]) == "MainEastWest" and float(a["dist"]) < 16.0 and bool(a["verified"])
		and (a["to"] as Vector3).distance_to(cp_pos) > 100.0, "R: far checkpoint ignored, recovers to nearby road (MainEastWest)", str(a))
	# 左側通行: 東向き（+X）なら南側（z < 80）の車線
	var fwd_a: Vector3 = vehicle.get_forward_direction()
	check(fwd_a.dot(Vector3(1.0, 0.0, 0.0)) > 0.98 and (a["to"] as Vector3).z < 80.0, "R: aligned to road direction and left-hand lane", "fwd=%s z=%.2f" % [fwd_a, (a["to"] as Vector3).z])
	check(absf(fuel.get_fuel_l() - fuel0) < 0.01 and econ.get_balance_yen() == bal0 and absf(float(vehicle.body.call("get_odometer_m")) - odo0) < 0.05,
		"R: fuel, money and odometer unchanged")
	# B) 道路外を長時間走行（草地を 4 秒）
	teleport_car(Vector3(-20.0, 0.3, -100.0), -PI / 2.0)
	await car_shift(TransmissionBase.ShiftPosition.D)
	vehicle.set_external_input(0.45, 0.0, 0.0)
	await frames(240)
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(60)
	var off_pos: Vector3 = vehicle.body.global_position
	var b: Dictionary = await do_reset("long off-road drive")
	check(not wb.is_on_road(off_pos) and b["source"] == "nearest" and bool(b["verified"]) and float(b["dist"]) < RoadRecoveryPlanner.SEARCH_RADIUS_M,
		"R after long off-road drive: nearest road (not the old checkpoint)", str(b))
	# C) 最寄り道路に障害物 → 周辺候補
	teleport_car(Vector3(14.0, 0.3, -100.0), 0.0)
	await frames(5)
	var blocker := add_static_box(Vector3(10.0, 3.0, 7.0), Vector3(0.0, 1.5, -100.0))
	await frames(3)
	var c: Dictionary = await do_reset("nearest lane blocked")
	var rej: String = str(c["rejected"])
	check(c["source"] == "nearest" and bool(c["verified"]) and rej.contains("blocked") and absf((c["to"] as Vector3).z + 100.0) > 3.0 and float(c["dist"]) < 30.0,
		"R: blocked nearest point skipped, nearby point on the same road chosen", str(c))
	blocker.queue_free()
	temp_nodes.erase(blocker)
	await frames(3)
	# D) カーブ（南東カーブ外側）
	var ce := Vector3(70.0 + cos(deg_to_rad(-45.0)) * 40.0, 0.3, -40.0 + sin(deg_to_rad(-45.0)) * 40.0)
	teleport_car(ce, PI / 2.0)
	await frames(5)
	var d: Dictionary = await do_reset("outside curve")
	check(d["source"] == "nearest" and str(d["segment"]).begins_with("CurveSouthEast") and bool(d["verified"]) and float(d["dist"]) < 12.0, "R near a curve: recovers onto the curve", str(d))
	# E) 交差点付近（北東角の草地）
	teleport_car(Vector3(9.0, 0.3, 93.0), 0.0)
	await frames(5)
	var e: Dictionary = await do_reset("near intersection")
	check(e["source"] == "nearest" and bool(e["verified"]) and float(e["dist"]) < 10.0 and e["up"] > 0.99, "R near the main intersection: nearby road, upright", str(e))
	# F) 施設付近（HOME 進入路の駐車位置）→ 進入路は復帰先にしない
	var home: FacilityDefinition = world.get_facility_registry().get_by_id("home_test_01")
	teleport_car(home.vehicle_park_position + Vector3.UP * 0.25, -PI / 2.0)
	await frames(5)
	var f: Dictionary = await do_reset("HOME driveway")
	check(f["source"] == "nearest" and not str(f["segment"]).begins_with("Access_") and bool(f["verified"]) and float(f["dist"]) < 20.0,
		"R from a facility driveway: through road, never the driveway", str(f))
	# G) 坂道: 高台の横の地面（高さ 4.5 m の高台へは上げない）/ 高台の上（同じ高さへ）
	teleport_car(Vector3(-56.0, 0.3, 23.0), 0.0)
	await frames(5)
	var g1: Dictionary = await do_reset("ground beside slope plateau")
	check(bool(g1["verified"]) and str(g1["segment"]) != "SlopePlateau" and (g1["to"] as Vector3).y < 3.0, "R beside the raised plateau: not lifted to a different level", str(g1))
	teleport_car(Vector3(-66.0, 4.8, 23.0), PI)
	await frames(5)
	var g2: Dictionary = await do_reset("on slope plateau")
	check(bool(g2["verified"]) and str(g2["segment"]) == "SlopePlateau" and absf((g2["to"] as Vector3).y - 4.5) < 0.6, "R on the plateau: stays on the same level", str(g2))
	# H) 横転
	var body: RigidBody3D = vehicle.body
	body.global_transform = Transform3D(Basis(Vector3(0.0, 0.0, 1.0), deg_to_rad(170.0)), Vector3(12.0, 1.2, -60.0))
	PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, body.global_transform)
	await frames(30)
	var h: Dictionary = await do_reset("rolled over")
	check(h["source"] == "nearest" and bool(h["verified"]) and float(h["up"]) > 0.99 and float(h["dist"]) < 15.0, "R when rolled over: upright on nearby road", str(h))
	# I) 近隣に候補なし → 最後の安全地点 → それも無ければ初期スポーン
	var cp2_ok: bool = await record_checkpoint_at(Vector3(-2.5, 0.3, 120.0), PI)
	var cp2: Vector3 = vehicle.get_road_recovery_debug_state()["safe_checkpoint_pos"]
	teleport_car(Vector3(-150.0, 0.3, -150.0), 0.0)
	await frames(5)
	var i1: Dictionary = await do_reset("no nearby road, checkpoint available")
	check(cp2_ok and i1["source"] == "checkpoint" and (i1["to"] as Vector3).distance_to(cp2) < 1.0 and bool(i1["verified"]), "R with no road within 60 m: last safe checkpoint", str(i1))
	vehicle.body.call("clear_safe_road_checkpoint")
	teleport_car(Vector3(-150.0, 0.3, -150.0), 0.0)
	await frames(5)
	var i2: Dictionary = await do_reset("no nearby road, no checkpoint")
	check(i2["source"] == "spawn" and str(i2["key"]) == "FEEDBACK_SPAWN_RESET_DONE" and bool(i2["verified"]), "R with no road nearby and no checkpoint: initial spawn", str(i2))
	# J) 道路区間の空間グリッド: 毎フレームの路面判定は近傍区間のみ
	var near_n: int = wb.get_road_segment_indices_near(Vector3(0.0, 0.0, 0.0), 0.0).size()
	check(near_n > 0 and near_n < wb.get_road_segment_count() / 3, "Road grid: a point query scans only nearby segments", "%d of %d" % [near_n, wb.get_road_segment_count()])
