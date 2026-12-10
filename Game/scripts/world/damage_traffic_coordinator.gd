class_name DamageTrafficCoordinator
extends Node
## Phase 9-E: 事故・人体損傷・車両損傷・交通 AI を WorldManager へつなぐ統合ノード。
## WorldManager からは setup() と数個のフック（R・ロード・乗車可否）だけを呼ぶ。
## - 事故判定（AccidentManager）は自車・一般車両・駐車車両・プレイヤー・歩行者の共通基盤
## - R（道路復帰）・ロード・生成では事故判定を一時停止し、HP・車両損傷は変更しない
## - HP・車両損傷はセーブ（スキーマ v1）に含めない。export_state()/restore_state() は 9-G 用

signal accident_notice(text: String, is_error: bool)

const OWNED_CATEGORY: String = "player_vehicle"
const TRAFFIC_DATA_PATH: String = "res://resources/traffic/main_test_world_traffic.tres"
const LIGHT_PROFILE_PATH: String = "res://resources/vehicles/kaze_compact_light_profile.tres"
const NOTICE_MIN_INTERVAL_SEC: float = 1.2

var world: Node
var accidents: AccidentManager
var health: PlayerHealthSystem
var owned_damage: VehicleDamageController
var lanes: LaneNetwork
var ped_net: PedestrianNetwork
var traffic: TrafficManager
var pedestrians: PedestrianManager
var parked: ParkedVehicleManager
var settings: TrafficSettings
var signals := TrafficSignalProvider.new()
var data: TrafficNetworkData
var hud_overlay: DamageHud
var lane_overlay: MeshInstance3D

var _vehicle: PlayableVehicle
var _player: PlayerController
var _hud: Node
var _notice_cooldown: float = 0.0
var _build_usec: int = 0


func setup(p_world: Node, p_vehicle: PlayableVehicle, p_player: PlayerController, p_clock: GameClock, p_day_night: DayNightController, p_world_builder: TestWorldBuilder, p_registry: FacilityRegistry, p_hud: Node) -> void:
	name = "DamageTraffic"
	process_mode = Node.PROCESS_MODE_PAUSABLE
	world = p_world
	_vehicle = p_vehicle
	_player = p_player
	_hud = p_hud
	var t0: int = Time.get_ticks_usec()
	data = load(TRAFFIC_DATA_PATH) as TrafficNetworkData
	settings = TrafficSettings.from_environment(data)

	accidents = AccidentManager.new()
	accidents.name = "AccidentManager"
	add_child(accidents)
	if p_clock != null:
		accidents.game_time_provider = p_clock.get_total_elapsed_game_seconds

	if _vehicle != null and _vehicle.body != null:
		owned_damage = VehicleDamageController.new()
		_vehicle.body.add_child(owned_damage)
		var profile: VehicleLightProfile = null
		if _vehicle.body.get("light_profile") is VehicleLightProfile:
			profile = _vehicle.body.get("light_profile") as VehicleLightProfile
		owned_damage.setup(_vehicle.body, _vehicle.get_owned_vehicle_id(), profile == null or profile.has_high_mount_stop_lamp)
		accidents.register_vehicle(_vehicle.get_owned_vehicle_id(), _vehicle.body, OWNED_CATEGORY, owned_damage)
		owned_damage.tire_punctured.connect(_on_owned_tire_punctured)
		owned_damage.lamp_broken.connect(_on_owned_lamp_broken)
		owned_damage.drivable_changed.connect(_on_owned_drivable_changed)

	health = PlayerHealthSystem.new()
	health.name = "PlayerHealth"
	add_child(health)
	health.setup(_player, _vehicle, p_clock, accidents, _is_on_foot)
	health.health_changed.connect(_on_health_changed)
	health.player_incapacitated.connect(_on_player_incapacitated)
	accidents.accident_occurred.connect(_on_accident)

	# 交通（車線網・歩行経路・一般車両・歩行者・駐車車両）
	lanes = LaneNetwork.build(p_world_builder, data)
	ped_net = PedestrianNetwork.from_data(data)
	if p_world_builder != null:
		ped_net.build_visuals(p_world_builder, data.sidewalk_visual_width_m if data != null else 1.1)
	var light_profile := load(LIGHT_PROFILE_PATH) as VehicleLightProfile
	traffic = TrafficManager.new()
	add_child(traffic)
	traffic.setup(lanes, settings, accidents, light_profile, p_day_night)
	traffic.ic.signals = signals
	traffic.player_vehicle_body = _vehicle.body if _vehicle != null else null
	traffic.player_node = _player
	traffic.is_player_on_foot = _is_on_foot
	parked = ParkedVehicleManager.new()
	parked.name = "ParkedVehicles"
	add_child(parked)
	traffic.parked = parked
	var reserved: Array[Vector3] = []
	if p_registry != null:
		for def in p_registry.get_all():
			if def.has_vehicle_parking:
				reserved.append(def.vehicle_park_position)
	parked.collect_slots(p_registry, lanes, reserved)
	var excl: Array[RID] = []
	if _vehicle != null and _vehicle.body != null:
		excl.append(_vehicle.body.get_rid())
	parked.spawn(settings.parked_vehicles, light_profile, accidents, excl)
	pedestrians = PedestrianManager.new()
	add_child(pedestrians)
	pedestrians.setup(ped_net, lanes, traffic, settings, accidents, signals)
	traffic.pedestrians = pedestrians
	_build_usec = Time.get_ticks_usec() - t0

	hud_overlay = DamageHud.new()
	add_child(hud_overlay)
	hud_overlay.bind(self, _hud)


func _is_on_foot() -> bool:
	return world != null and world.has_method("is_on_foot") and bool(world.call("is_on_foot"))


func _process(delta: float) -> void:
	_notice_cooldown = maxf(_notice_cooldown - delta, 0.0)


# ------------------------------------------------------------------ WorldManager フック

## R（道路復帰）。事故判定だけを止め、HP・損傷・パンク・灯火は一切変えない。
func on_player_vehicle_reset() -> void:
	if accidents != null and _vehicle != null:
		accidents.suppress_vehicle(_vehicle.get_owned_vehicle_id(), 0.6)


## ロード直後。位置が飛ぶので全体の事故判定を短時間止め、自然回復の基準時刻を合わせ直す。
## HP・車両損傷はセーブに含まれないため、ロードでは変更しない（無料回復にならない）。
func on_game_loaded() -> void:
	if accidents != null:
		accidents.suppress_all(0.8)
	if health != null:
		health.resync_clock()


func can_start_driving() -> bool:
	return health == null or health.can_start_driving()


# ------------------------------------------------------------------ 通知

func _notify(key_or_text: String, is_error: bool, force: bool = false) -> void:
	if not force and _notice_cooldown > 0.0:
		return
	_notice_cooldown = NOTICE_MIN_INTERVAL_SEC
	accident_notice.emit(key_or_text, is_error)
	if _hud != null and _hud.has_method("show_notice"):
		_hud.call("show_notice", key_or_text, is_error)


func _on_accident(ev: AccidentEvent) -> void:
	# プレイヤーに関係しない遠くの事故は通知しない（操作も止めない）
	if not (ev.owned_vehicle_involved or ev.player_involved):
		return
	match ev.kind:
		AccidentEvent.Kind.PEDESTRIAN_HIT:
			if ev.player_involved and not ev.owned_vehicle_involved:
				_notify(tr("NOTICE_PLAYER_HIT"), true, true)
			else:
				_notify(tr("NOTICE_PEDESTRIAN_HIT"), true, true)
		AccidentEvent.Kind.PLAYER_FALL:
			_notify(tr("NOTICE_FALL"), true, true)
		_:
			_notify(tr("NOTICE_ACCIDENT_" + ev.severity_label.to_upper()), ev.severity_label != "minor")


func _on_health_changed(_hp: int, stage: int, prev_stage: int, _reason: String) -> void:
	if stage > prev_stage and stage < HumanHealth.InjuryStage.INCAPACITATED:
		var text: String = tr("NOTICE_INJURY_STAGE") % tr(HumanHealth.stage_label_key(stage))
		if stage == HumanHealth.InjuryStage.SEVERE and not _is_on_foot():
			text += " / " + tr("NOTICE_SAFE_STOP")
		_notify(text, true, true)


func _on_player_incapacitated(_info: Dictionary) -> void:
	_notify(tr("NOTICE_INCAPACITATED"), true, true)


func _on_owned_tire_punctured(index: int) -> void:
	_notify(tr("NOTICE_TIRE_PUNCTURED") % tr(DamageHud.TIRE_KEYS[clampi(index, 0, 3)]), true, true)


func _on_owned_lamp_broken(key: String) -> void:
	_notify(tr("NOTICE_LAMP_BROKEN") % tr("LAMP_" + key.to_upper()), true)


func _on_owned_drivable_changed(drivable: bool) -> void:
	if not drivable:
		_notify(tr("NOTICE_VEHICLE_UNDRIVABLE"), true, true)


# ------------------------------------------------------------------ Phase 9-F 向け照会

## 救急搬送・治療・修理・レッカー（9-F）が読む状態のまとめ。
func get_phase9f_snapshot() -> Dictionary:
	var veh: Dictionary = owned_damage.state.get_summary() if owned_damage != null and owned_damage.state != null else {}
	var last: AccidentEvent = accidents.get_last_event() if accidents != null else null
	return {
		"player": health.get_treatment_state() if health != null else {},
		"incapacitation": health.get_incapacitation_info() if health != null else {},
		"owned_vehicle": veh,
		"owned_vehicle_drivable": owned_damage.state.is_drivable() if owned_damage != null else true,
		"owned_vehicle_undrivable_reasons": owned_damage.state.get_undrivable_reasons() if owned_damage != null else [],
		"owned_vehicle_needs_repair": owned_damage.state.has_any_damage() if owned_damage != null else false,
		"last_accident": last.to_log_dictionary() if last != null else {},
	}


## Phase 9-G（セーブスキーマ v2）向けの書き出し・復元。今回はセーブへ含めない。
func export_state() -> Dictionary:
	return {
		"player_health": health.export_state() if health != null else {},
		"owned_vehicle_damage": owned_damage.state.export_state() if owned_damage != null else {},
	}


func restore_state(state: Dictionary) -> void:
	if health != null and state.has("player_health"):
		health.restore_state(state["player_health"])
	if owned_damage != null and state.has("owned_vehicle_damage"):
		owned_damage.state.restore_state(state["owned_vehicle_damage"])


# ------------------------------------------------------------------ デバッグ（通常プレイの回復手段ではない）

func debug_set_traffic_counts(moving: int, peds: int) -> void:
	traffic.set_target_count(moving)
	pedestrians.set_target_count(peds)


func debug_toggle_ai() -> bool:
	settings.ai_enabled = not settings.ai_enabled
	return settings.ai_enabled


func debug_heal_player() -> void:
	health.debug_full_recover()


func debug_damage_player(amount: int) -> void:
	health.health.apply_damage(amount, {"reason": "debug"})


func debug_repair_owned() -> void:
	if owned_damage != null:
		owned_damage.repair_all("debug")


func debug_damage_owned(part: String, amount: float) -> void:
	if owned_damage != null:
		owned_damage.debug_damage_part(part, amount)


func debug_puncture_owned(index: int) -> void:
	if owned_damage != null:
		owned_damage.debug_puncture(index)


func debug_break_owned_lamp(key: String) -> void:
	if owned_damage != null:
		owned_damage.debug_break_lamp(key)


func toggle_lane_overlay() -> bool:
	if lane_overlay == null:
		lane_overlay = _build_lane_overlay()
		return true
	lane_overlay.visible = not lane_overlay.visible
	return lane_overlay.visible


func _build_lane_overlay() -> MeshInstance3D:
	var mesh := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.no_depth_test = true
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, mat)
	for lane in lanes.lanes:
		var pts: PackedVector3Array = lane["points"]
		var col: Color = Color(1.0, 0.8, 0.1) if bool(lane["is_connector"]) else Color(0.1, 0.9, 1.0)
		for i in range(pts.size() - 1):
			mesh.surface_set_color(col)
			mesh.surface_add_vertex(pts[i] + Vector3.UP * 0.15)
			mesh.surface_set_color(col)
			mesh.surface_add_vertex(pts[i + 1] + Vector3.UP * 0.15)
		if bool(lane["stop_at_end"]):
			var end: Vector3 = pts[pts.size() - 1]
			mesh.surface_set_color(Color(1, 0.1, 0.1))
			mesh.surface_add_vertex(end + Vector3(-0.8, 0.2, 0.0))
			mesh.surface_set_color(Color(1, 0.1, 0.1))
			mesh.surface_add_vertex(end + Vector3(0.8, 0.2, 0.0))
	for e in ped_net.edges:
		var col2: Color = Color(0.3, 1.0, 0.3) if int(e["flag"]) == 0 else Color(1.0, 1.0, 1.0)
		mesh.surface_set_color(col2)
		mesh.surface_add_vertex(ped_net.nodes[int(e["a"])] + Vector3.UP * 0.2)
		mesh.surface_set_color(col2)
		mesh.surface_add_vertex(ped_net.nodes[int(e["b"])] + Vector3.UP * 0.2)
	mesh.surface_end()
	var mi := MeshInstance3D.new()
	mi.name = "LaneOverlay"
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


func get_debug_state() -> Dictionary:
	return {
		"settings": settings.to_dictionary(), "lane_stats": lanes.get_stats(), "build_usec": _build_usec,
		"accidents": accidents.get_debug_state(), "traffic": traffic.get_debug_state(),
		"pedestrians": pedestrians.get_debug_state(), "parked": parked.get_debug_state(),
		"player_hp": health.get_hp(), "player_stage": HumanHealth.stage_name(health.get_stage()),
		"restriction": health.get_driving_restriction(),
	}
