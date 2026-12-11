class_name LifeCoordinator
extends Node
## Phase 9-F の統合ノード。生活ステータス・インベントリ・積載・配送・施設サービス・室内・地図を束ね、
## WorldManager からは setup() と数個のフック（入退館・インタラクション・モーダル判定・セーブ）だけを呼ぶ。
## 画面（ServicePanel / MapPanel / ミニマップ）の中身は LifeViewModels が作り、決済・状態変更は FacilityServices が行う。
## このクラスは「入力 → サービス呼び出し → 通知・再描画」の配線だけを持つ。

signal modal_changed(is_open: bool)

const MINIMAP_SIZE_PX: float = 168.0
const RESCUE_DELAY_SEC: float = 1.4
const SAVE_KEY: String = "phase9f"

var world: Node
var hud: Node
var life: LifeSystem
var inventory := ItemInventory.new()
var cargo: CargoHold
var jobs := DeliveryJobSystem.new()
var services := FacilityServices.new()
var interiors: InteriorManager
var panel: ServicePanel
var map_service := MapService.new()
var map_panel: MapPanel
var minimap: MapView
var guidance_label: Label
var carry_label: Label

var vehicle: PlayableVehicle
var player: PlayerController
var economy: EconomySystem
var clock: GameClock
var dt: DamageTrafficCoordinator
var registry: FacilityRegistry
var home: HomeService
var world_builder: Node

## true なら施設入口は 9-D 方式の情報パネルだけを開く（室内へ入らない）。9-D の情報パネル検証・開発用
var info_only_entrance: bool = false
var heading_up: bool = false
var minimap_zoom_index: int = 1
var cart: Dictionary = {}
var panel_kind: String = ""
var panel_facility_id: String = ""
var at_register: bool = false
var inv_selected: String = ""
var sleep_choice: int = 8
var last_result: Dictionary = {}

var _rescue_running: bool = false
var _trunk_target: InteractableTarget
var _minimap_timer: float = 0.0


func setup(p_world: Node, p_hud: Node, p_vehicle: PlayableVehicle, p_player: PlayerController, p_clock: GameClock, p_economy: EconomySystem,
		p_dt: DamageTrafficCoordinator, p_registry: FacilityRegistry, p_home: HomeService, p_world_builder: Node, spawn_xform: Transform3D) -> void:
	name = "LifeCoordinator"
	process_mode = Node.PROCESS_MODE_ALWAYS
	world = p_world
	hud = p_hud
	vehicle = p_vehicle
	player = p_player
	clock = p_clock
	economy = p_economy
	dt = p_dt
	registry = p_registry
	home = p_home
	world_builder = p_world_builder
	cargo = CargoHold.new(vehicle.get_owned_vehicle_id() if vehicle != null else "")

	life = LifeSystem.new()
	life.name = "LifeSystem"
	add_child(life)
	life.setup(clock, dt.health if dt != null else null, player)
	life.activity_provider = _activity
	life.carry_scale_provider = _carry_scale
	life.stats_changed.connect(_refresh_life_gauges)

	services.economy = economy
	services.clock = clock
	services.stats = life.stats
	services.inventory = inventory
	services.cargo = cargo
	services.jobs = jobs
	services.health = dt.health if dt != null else null
	services.damage = dt.owned_damage if dt != null else null
	services.vehicle = vehicle
	services.registry = registry
	services.home = home
	services.spawn_transform = spawn_xform
	services.place_player_on_foot = _place_player_on_foot
	services.after_time_skip = _after_time_skip
	services.fuel_price_provider = _fuel_price

	interiors = InteriorManager.new()
	interiors.name = "Interiors"
	add_child(interiors)
	interiors.build(registry)

	_build_map()
	_build_ui()
	_build_trunk_target()
	if dt != null and dt.health != null:
		dt.health.player_incapacitated.connect(_on_player_incapacitated)
	economy.balance_changed.connect(func(_b: int, _d: int) -> void: _refresh_open_panel())
	inventory.changed.connect(_refresh_open_panel)
	jobs.job_changed.connect(_on_job_changed)
	_refresh_life_gauges()


# ------------------------------------------------------------------ 構築

func _hud_root() -> Control:
	return hud.get_node_or_null("RootControl") as Control if hud != null else null


func _build_map() -> void:
	var segs: Array = []
	if world_builder != null and world_builder.has_method("get_road_segments"):
		segs = world_builder.call("get_road_segments")
	map_service.build(segs, registry)
	map_service.destination_changed.connect(_update_guidance)


func _build_ui() -> void:
	var root: Control = _hud_root()
	if root == null:
		return
	var pause_overlay: Node = root.get_node_or_null("PauseOverlay")
	var holder := Control.new()
	holder.name = "LifeUi"
	holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.process_mode = Node.PROCESS_MODE_ALWAYS
	root.add_child(holder)
	if pause_overlay != null:
		root.move_child(holder, pause_overlay.get_index())
	minimap = MapView.new()
	minimap.name = "MiniMap"
	minimap.service = map_service
	minimap.anchor_left = 1.0
	minimap.anchor_right = 1.0
	minimap.offset_left = -MINIMAP_SIZE_PX - 16.0
	minimap.offset_right = -16.0
	minimap.offset_top = 16.0
	minimap.offset_bottom = 16.0 + MINIMAP_SIZE_PX
	holder.add_child(minimap)
	guidance_label = Label.new()
	guidance_label.name = "GuidanceLabel"
	guidance_label.anchor_left = 1.0
	guidance_label.anchor_right = 1.0
	guidance_label.offset_left = -MINIMAP_SIZE_PX - 40.0
	guidance_label.offset_right = -16.0
	guidance_label.offset_top = 20.0 + MINIMAP_SIZE_PX
	guidance_label.add_theme_font_size_override("font_size", 13)
	guidance_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	guidance_label.add_theme_constant_override("outline_size", 4)
	guidance_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	guidance_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	holder.add_child(guidance_label)
	carry_label = Label.new()
	carry_label.name = "CarryLabel"
	carry_label.anchor_left = 0.5
	carry_label.anchor_right = 0.5
	carry_label.offset_left = -240.0
	carry_label.offset_right = 240.0
	carry_label.offset_top = 176.0
	carry_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	carry_label.add_theme_font_size_override("font_size", 14)
	carry_label.add_theme_color_override("font_color", Color(1.0, 0.82, 0.4))
	carry_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	carry_label.add_theme_constant_override("outline_size", 4)
	holder.add_child(carry_label)
	panel = ServicePanel.new()
	panel.action.connect(_on_panel_action)
	panel.closed.connect(_on_panel_closed)
	holder.add_child(panel)
	map_panel = MapPanel.new()
	map_panel.build(map_service)
	map_panel.closed.connect(_on_map_closed)
	map_panel.state_changed.connect(_on_map_state_changed)
	map_panel.minimap_zoom_requested.connect(_on_minimap_zoom_requested)
	holder.add_child(map_panel)
	_apply_minimap_settings()
	_update_guidance()


func _build_trunk_target() -> void:
	if vehicle == null or vehicle.body == null:
		return
	_trunk_target = InteractableTarget.new()
	_trunk_target.name = "TrunkTarget"
	_trunk_target.target_id = "trunk"
	_trunk_target.target_type = "cargo"
	_trunk_target.display_name_key = "INTERACT_TITLE_TRUNK"
	_trunk_target.action_key = "INTERACT_ACTION_TRUNK"
	_trunk_target.max_distance_m = 2.6
	_trunk_target.aim_height_m = 0.7
	_trunk_target.payload = {"cargo_trunk": true}
	_trunk_target.position = Vector3(0.0, 0.0, 2.3) # 車両ローカル（車体後方）
	_trunk_target.add_owned_collider(vehicle.body)
	vehicle.body.add_child(_trunk_target)


# ------------------------------------------------------------------ 状態の読み取り

func _activity() -> String:
	if world == null:
		return "idle"
	if not bool(world.call("is_on_foot")):
		return "drive" if vehicle != null and not vehicle.is_stationary() else "idle"
	if player == null:
		return "idle"
	var spd: float = player.get_horizontal_speed_mps()
	if spd < 0.3:
		return "idle"
	return "run" if spd > 3.6 else "walk"


func _carry_scale() -> float:
	var c: Dictionary = jobs.get_carried_parcel()
	if c.is_empty():
		return 1.0
	var pen: float = LifeData.num("delivery.carry_speed_penalty_per_kg", 0.004) * float(c.get("weight_kg", 0.0))
	return clampf(1.0 - pen, LifeData.num("delivery.carry_speed_min_scale", 0.8), 1.0)


func _fuel_price() -> float:
	var st: FuelStation = world.call("get_fuel_station") as FuelStation
	return st.get_unit_price_yen() if st != null else 175.0


func _after_time_skip() -> void:
	var dn: Object = world.call("get_day_night_controller")
	if dn != null:
		dn.call("force_update")


func is_on_foot() -> bool:
	return bool(world.call("is_on_foot"))


func notify(text: String, is_error: bool = false) -> void:
	if hud != null and hud.has_method("show_notice"):
		hud.call("show_notice", text, is_error)


func _place_player_on_foot(xform: Transform3D) -> void:
	world.call("place_player_on_foot", xform)


func is_modal_open() -> bool:
	return (panel != null and panel.is_open()) or (map_panel != null and map_panel.is_open())


func is_inside_interior() -> bool:
	return interiors != null and interiors.is_inside()


## 手動セーブの可否。室内・サービス処理中はセーブしない（開発中の制約。9-G で位置込みの正式保存へ）
func can_save() -> Dictionary:
	if is_inside_interior():
		return {"ok": false, "reason_key": "SAVE_ERR_IN_INTERIOR"}
	if _rescue_running:
		return {"ok": false, "reason_key": "SAVE_ERR_SERVICE_BUSY"}
	return {"ok": true, "reason_key": ""}


# ------------------------------------------------------------------ フレーム更新

func _process(delta: float) -> void:
	if minimap == null:
		return
	_minimap_timer -= delta
	var foot: bool = is_on_foot()
	var pp: Vector3 = player.global_position if (foot and player != null) else (vehicle.body.global_position if vehicle != null else Vector3.ZERO)
	var yaw: float = player.global_rotation.y if (foot and player != null) else (vehicle.body.global_rotation.y if vehicle != null else 0.0)
	if foot and player != null:
		yaw = player.get_look_yaw_rad()
	if is_inside_interior():
		pp = _exterior_position_for_map()
	var p2 := Vector2(pp.x, pp.z)
	for v in [minimap, map_panel.view if map_panel != null else null]:
		var mv: MapView = v as MapView
		if mv == null:
			continue
		mv.player_pos = p2
		mv.player_yaw_rad = yaw
		if vehicle != null and vehicle.body != null:
			mv.vehicle_pos = Vector2(vehicle.body.global_position.x, vehicle.body.global_position.z)
			mv.vehicle_visible = foot
		mv.delivery_destinations = jobs.get_open_destinations() if jobs.has_active() else ([] as Array[String])
	minimap.center_world = p2
	minimap.heading_up = heading_up
	if _minimap_timer <= 0.0:
		_minimap_timer = 0.1
		minimap.queue_redraw()
		_update_guidance()
	if carry_label != null:
		var c: Dictionary = jobs.get_carried_parcel()
		carry_label.text = (tr("HUD_CARRYING") % [tr(str(c.get("content_key", ""))), tr(str(registry.get_by_id(str(c.get("dest_facility_id", ""))).display_name_key) if registry.get_by_id(str(c.get("dest_facility_id", ""))) != null else "")]) if not c.is_empty() else ""


## 室内にいる間の地図上の位置は、出入りした施設の入口とする
func _exterior_position_for_map() -> Vector3:
	var def: FacilityDefinition = registry.get_by_id(interiors.current_facility_id)
	return def.interaction_position if def != null else Vector3.ZERO


func _apply_minimap_settings() -> void:
	var radii: Array = LifeData.get_path_value("map.minimap_radius_m", [60.0, 120.0, 240.0]) as Array
	minimap_zoom_index = clampi(minimap_zoom_index, 0, radii.size() - 1)
	var r: float = maxf(float(radii[minimap_zoom_index]), 10.0)
	minimap.scale_px_per_m = (MINIMAP_SIZE_PX * 0.5) / r
	minimap.heading_up = heading_up
	minimap.queue_redraw()


func cycle_minimap_zoom() -> void:
	var radii: Array = LifeData.get_path_value("map.minimap_radius_m", [60.0, 120.0, 240.0]) as Array
	minimap_zoom_index = (minimap_zoom_index + 1) % maxi(radii.size(), 1)
	_apply_minimap_settings()


func toggle_heading_up() -> void:
	heading_up = not heading_up
	_apply_minimap_settings()


func _update_guidance() -> void:
	if guidance_label == null:
		return
	var foot: bool = is_on_foot()
	var pos: Vector3 = player.global_position if (foot and player != null) else (vehicle.body.global_position if vehicle != null else Vector3.ZERO)
	var fwd: Vector3 = -player.global_transform.basis.z if (foot and player != null) else (-vehicle.body.global_transform.basis.z if vehicle != null else Vector3.FORWARD)
	if is_inside_interior():
		pos = _exterior_position_for_map()
	var g: Dictionary = map_service.get_guidance(Vector2(pos.x, pos.z), Vector2(fwd.x, fwd.z))
	if bool(g.get("found", false)):
		var arrows: Array[String] = ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"]
		var idx: int = posmod(int(round(float(g["relative_angle_rad"]) / (PI / 4.0))), 8)
		guidance_label.text = "%s\n%s %dm" % [tr(str(g["name_key"])), arrows[idx], int(round(float(g["distance_m"])))]
	else:
		guidance_label.text = ""


func _refresh_life_gauges() -> void:
	if dt != null and dt.hud_overlay != null and life != null:
		dt.hud_overlay.set_life_values(life.stats.satiety, life.stats.hydration, life.stats.fatigue)


func _on_job_changed() -> void:
	_refresh_open_panel()


# ------------------------------------------------------------------ 入力（持ち物・地図・ロードサービス）

func _unhandled_input(event: InputEvent) -> void:
	if world == null or get_tree().paused or bool(world.call("_is_modal_ui_open")):
		return
	var mgr: InputModeManager = world.call("get_input_mode_manager") as InputModeManager
	if mgr == null or not (mgr.get_mode() == InputModeManager.PlayMode.DRIVING or mgr.get_mode() == InputModeManager.PlayMode.ON_FOOT):
		return
	if mgr.is_transition_guard_active():
		return
	if event.is_action_pressed("map_toggle", false):
		open_map()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("inventory_toggle", false):
		# 持ち物・ロードサービス・地図の向き・ミニマップ倍率はキーボード専用のショートカット。
		# パッドでは十字キーが灯火類操作なので、ポーズメニュー（持ち物 / ロードサービス / 配送状況 / 地図）と地図画面のボタンから使う
		open_inventory()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("roadside_menu", false):
		open_roadside()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("map_orient_toggle", false):
		toggle_heading_up()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("minimap_zoom_cycle", false):
		cycle_minimap_zoom()
		get_viewport().set_input_as_handled()


# ------------------------------------------------------------------ パネルの開閉

func _open_panel(kind: String, facility_id: String = "") -> void:
	panel_kind = kind
	panel_facility_id = facility_id
	panel.open_view(LifeViewModels.build(self, kind, facility_id))
	modal_changed.emit(true)


func _refresh_open_panel() -> void:
	if panel != null and panel.is_open() and panel_kind != "":
		panel.refresh_view(LifeViewModels.build(self, panel_kind, panel_facility_id))


func close_all_panels() -> void:
	if panel != null and panel.is_open():
		panel.close_panel()
	if map_panel != null and map_panel.is_open():
		map_panel.close_panel()


func _on_panel_closed() -> void:
	panel_kind = ""
	modal_changed.emit(is_modal_open())


func _on_map_closed() -> void:
	modal_changed.emit(is_modal_open())


func _on_map_state_changed() -> void:
	heading_up = map_panel.view.heading_up
	_apply_minimap_settings()


## ポーズメニューのボタンから呼ばれる。ポーズ解除後に呼ぶこと（モーダルは通常のゲーム進行中に開く）。
func open_from_pause(kind: String) -> bool:
	if world == null or is_modal_open():
		return false
	match kind:
		"map":
			open_map()
		"inventory":
			open_inventory()
		"roadside":
			open_roadside()
		"cargo":
			open_cargo()
		_:
			return false
	return true


func _on_minimap_zoom_requested() -> void:
	cycle_minimap_zoom()
	var radii: Array = LifeData.get_path_value("map.minimap_radius_m", [60.0, 120.0, 240.0]) as Array
	notify(tr("MAP_MINIMAP_RADIUS") % int(round(float(radii[minimap_zoom_index]))), false)


func open_inventory() -> void:
	_open_panel("inventory")


func open_map() -> void:
	var foot: bool = is_on_foot()
	var pp: Vector3 = player.global_position if (foot and player != null) else vehicle.body.global_position
	var yaw: float = player.get_look_yaw_rad() if (foot and player != null) else vehicle.body.global_rotation.y
	map_panel.open_at(Vector2(pp.x, pp.z), yaw, heading_up)
	modal_changed.emit(true)


func open_roadside() -> void:
	_open_panel("roadside")


func open_cargo() -> void:
	_open_panel("cargo")


# ------------------------------------------------------------------ 入退館・インタラクション

## 屋外の施設入口。室内のある営業中の施設なら入館し true。営業時間外は通知して true（情報パネルは開かない）。
## 室内のない施設（ガソリンスタンド）は false（従来の情報パネル）。
func handle_facility_entrance(facility_id: String) -> bool:
	var def: FacilityDefinition = registry.get_by_id(facility_id)
	if info_only_entrance or not InteriorManager.has_interior(def):
		return false
	if clock != null and not def.is_open_at_hour(clock.get_hour()):
		notify(tr("FACILITY_CLOSED_NOW") % tr(def.display_name_key), true)
		return true
	enter_interior(facility_id)
	return true


func enter_interior(facility_id: String) -> bool:
	var def: FacilityDefinition = registry.get_by_id(facility_id)
	if def == null or is_inside_interior() or not InteriorManager.has_interior(def):
		return false
	interiors.current_facility_id = facility_id
	_place_player_on_foot_yaw(interiors.get_entry_transform(facility_id), interiors.get_entry_yaw_rad())
	notify(tr("INTERIOR_ENTERED") % tr(def.display_name_key), false)
	return true


func exit_interior() -> bool:
	if not is_inside_interior():
		return false
	var def: FacilityDefinition = registry.get_by_id(interiors.current_facility_id)
	interiors.current_facility_id = ""
	if def != null:
		_place_player_on_foot_yaw(def.get_player_spawn_transform(), deg_to_rad(def.player_spawn_yaw_deg + 180.0))
	return true


func _place_player_on_foot_yaw(xform: Transform3D, yaw_rad: float) -> void:
	world.call("place_player_on_foot", xform)
	if player != null:
		player.set_look_angles(yaw_rad, 0.0, true)


## 室内の設備（カウンター・商品棚・レジ・ベッド・出口）
func handle_interior_action(payload: Dictionary) -> void:
	var fid: String = str(payload.get("facility_id", ""))
	var def: FacilityDefinition = registry.get_by_id(fid)
	match str(payload.get("interior_action", "")):
		"exit":
			exit_interior()
		"shelf":
			at_register = false
			_open_panel("shop", fid)
		"register":
			at_register = true
			_open_panel("shop", fid)
		"home_table":
			_open_panel("home", fid)
		"bed_home":
			_open_panel("bed_home", fid)
		"bed_lodging":
			_open_panel("bed_lodging", fid)
		"counter", "reception":
			if def == null:
				return
			match def.facility_type:
				FacilityDefinition.TYPE_HOSPITAL:
					_open_panel("hospital", fid)
				FacilityDefinition.TYPE_REPAIR_SHOP:
					_open_panel("repair", fid)
				FacilityDefinition.TYPE_DELIVERY_DEPOT:
					_open_panel("depot", fid)
				FacilityDefinition.TYPE_LODGING:
					_open_panel("lodging", fid)


# ------------------------------------------------------------------ 乗車・ロード

## 乗車時: 手に持っている荷物は車両へ戻す
func on_player_boarded() -> void:
	if not jobs.get_carried_id().is_empty():
		var res: Dictionary = jobs.return_carried(cargo)
		if bool(res.get("ok", false)):
			notify(tr("JOB_RETURNED_TO_CARGO"), false)


## 車両へ近づける距離（トランク操作・荷物を積む）
func vehicle_near_player(max_m: float) -> bool:
	if vehicle == null or vehicle.body == null or player == null:
		return false
	return Vector2(player.global_position.x - vehicle.body.global_position.x, player.global_position.z - vehicle.body.global_position.z).length() <= max_m


# ------------------------------------------------------------------ 救急搬送（HP0）

func _on_player_incapacitated(_info: Dictionary) -> void:
	if _rescue_running:
		return
	_rescue_running = true
	close_all_panels()
	# 倒れた演出のあと、操作を止めたまま搬送を実行する（1 回だけ）
	get_tree().create_timer(RESCUE_DELAY_SEC, true, false, true).timeout.connect(_run_rescue)


func _run_rescue() -> void:
	var info: Dictionary = dt.health.get_incapacitation_info() if dt != null else {}
	if is_inside_interior():
		interiors.current_facility_id = ""
	var res: Dictionary = services.perform_rescue(info)
	_rescue_running = false
	if bool(res.get("ok", false)):
		last_result = res
		_open_panel("rescue_result")
		(world.call("get_input_mode_manager") as InputModeManager).set_mode(InputModeManager.PlayMode.ON_FOOT, 0.2)
		world.call("_sync_vehicle_input_block")
		world.call("perform_autosave")
	else:
		notify(tr(str(res.get("reason_key", "SVC_ERR_PAYMENT"))), true)


# ------------------------------------------------------------------ パネル操作

func _on_panel_action(action_id: String, arg: Variant) -> void:
	LifeActions.handle(self, action_id, arg)


func result_dialog(kind: String, data: Dictionary) -> void:
	last_result = data
	_open_panel(kind, panel_facility_id)


func switch_panel(kind: String, facility_id: String = "") -> void:
	_open_panel(kind, facility_id if facility_id != "" else panel_facility_id)


# ------------------------------------------------------------------ セーブ（9-G で schema v2 へ。今は v1 の extensions に格納）

func export_save_ext() -> Dictionary:
	return {
		"life_stats": life.stats.export_state(),
		"inventory": inventory.export_state(),
		"cargo": cargo.export_state(),
		"jobs": jobs.export_state(),
		"services": services.export_state(),
		"map": {"destination": map_service.export_state(), "heading_up": heading_up, "zoom": minimap_zoom_index},
		"interior": {"facility_id": interiors.current_facility_id},
		"version": 1,
	}


## ext が空（旧セーブ）の場合は初期状態へ戻す。持ち物だけ残して所持金が戻る複製を防ぐため。
func restore_save_ext(ext: Dictionary) -> void:
	close_all_panels()
	if is_inside_interior():
		interiors.current_facility_id = ""
	cart.clear()
	if ext.is_empty():
		life.stats.reset()
		inventory.clear()
		cargo.clear()
		jobs.reset()
		services.restore_state({})
		map_service.clear_destination()
		life.resync_clock()
		return
	life.stats.restore_state(ext.get("life_stats", {}) as Dictionary if ext.get("life_stats", {}) is Dictionary else {})
	inventory.restore_state(ext.get("inventory", {}) as Dictionary if ext.get("inventory", {}) is Dictionary else {})
	cargo.restore_state(ext.get("cargo", {}) as Dictionary if ext.get("cargo", {}) is Dictionary else {})
	jobs.restore_state(ext.get("jobs", {}) as Dictionary if ext.get("jobs", {}) is Dictionary else {}, cargo)
	services.restore_state(ext.get("services", {}) as Dictionary if ext.get("services", {}) is Dictionary else {})
	var m: Dictionary = ext.get("map", {}) as Dictionary if ext.get("map", {}) is Dictionary else {}
	map_service.restore_state(m.get("destination", {}) as Dictionary if m.get("destination", {}) is Dictionary else {})
	heading_up = bool(m.get("heading_up", false))
	var z: Variant = m.get("zoom", 1)
	minimap_zoom_index = int(z) if (z is int or z is float) else 1
	_apply_minimap_settings()
	life.resync_clock()


# ------------------------------------------------------------------ デバッグコンソール項目

func register_debug(console: DebugConsole) -> void:
	console.add_items("life", [
		{"type": "section", "label": "DBG_SEC_LIFE"},
		{"type": "slider", "label": "DBG_LIFE_SATIETY", "min": 0.0, "max": 100.0, "step": 1.0,
			"get": func() -> float: return life.stats.satiety,
			"set": func(v: float) -> void: life.stats.satiety = v; life.stats.apply_effects({})},
		{"type": "slider", "label": "DBG_LIFE_HYDRATION", "min": 0.0, "max": 100.0, "step": 1.0,
			"get": func() -> float: return life.stats.hydration,
			"set": func(v: float) -> void: life.stats.hydration = v; life.stats.apply_effects({})},
		{"type": "slider", "label": "DBG_LIFE_FATIGUE", "min": 0.0, "max": 100.0, "step": 1.0,
			"get": func() -> float: return life.stats.fatigue,
			"set": func(v: float) -> void: life.stats.fatigue = v; life.stats.apply_effects({})},
		{"type": "button", "label": "DBG_LIFE_RESET", "call": func() -> void: life.stats.reset()},
		{"type": "button", "label": "DBG_LIFE_STARVE", "call": func() -> void: life.stats.satiety = 0.0; life.stats.hydration = 0.0; life.stats.apply_effects({})},
		{"type": "button", "label": "DBG_INV_GIVE_FOOD", "call": func() -> void:
			inventory.add("onigiri", 2)
			inventory.add("water", 2)},
		{"type": "button", "label": "DBG_INV_CLEAR", "call": func() -> void: inventory.clear()},
		{"type": "info", "label": "DBG_INV_WEIGHT", "text": func() -> String: return "%.2f / %.1f kg" % [inventory.get_total_weight_kg(), inventory.get_max_weight_kg()]},
	])
	console.add_items("facility", [
		{"type": "section", "label": "DBG_SEC_DELIVERY"},
		{"type": "info", "label": "DBG_JOB_STATE", "text": func() -> String:
			if not jobs.has_active():
				return "-"
			var p: Dictionary = jobs.get_progress()
			return "%s %d/%d" % [jobs.get_job_id(), int(p["delivered"]), int(p["total"])]},
		{"type": "button", "label": "DBG_JOB_ACCEPT_LOAD", "call": func() -> void:
			if not jobs.has_active():
				jobs.accept("city_loop", _resolve_dest_type, cargo)
			jobs.load_into_cargo(cargo)},
		{"type": "button", "label": "DBG_JOB_CANCEL", "call": func() -> void: jobs.cancel(cargo)},
		{"type": "button", "label": "DBG_RESCUE_NOW", "call": func() -> void:
			if dt != null: dt.health.debug_set_hp(0)},
		{"type": "button", "label": "DBG_ENTER_NEAREST", "call": func() -> void:
			var best: FacilityDefinition = registry.find_nearest(player.global_position)
			if best != null and not is_inside_interior() and is_on_foot():
				enter_interior(best.facility_id)},
		{"type": "button", "label": "DBG_EXIT_INTERIOR", "call": func() -> void: exit_interior()},
	])


func _resolve_dest_type(dest_type: String) -> String:
	var list: Array[FacilityDefinition] = registry.get_by_type(dest_type)
	return list[0].facility_id if not list.is_empty() else ""
