class_name PedestrianManager
extends Node
## 歩行者 NPC の生成・更新・削除（TRAFFIC_SYSTEM.md §3.3, §6）。
## - 生成は歩道エッジ上だけ（横断歩道・車道中央・建物内には置かない）。プレイヤーから離れたカメラ外の位置
## - 更新は距離で間引き、近傍は TrafficManager の空間ハッシュを共有する
## - 個別の NPC 状態はセーブしない（毎回生成し直す）

signal pedestrian_spawned(npc_id: String)
signal pedestrian_removed(npc_id: String, reason: String)

const SPAWN_MIN_PLAYER_DIST_M: float = 30.0
const SPAWN_CLEARANCE_M: float = 2.5
const LANE_CLEARANCE_M: float = 2.8
const SPAWN_INTERVAL_SEC: float = 0.3
const DOWN_CLEAR_SEC: float = 90.0
const JACKETS: Array[Color] = [
	Color(0.70, 0.20, 0.18), Color(0.20, 0.50, 0.30), Color(0.85, 0.75, 0.30), Color(0.35, 0.35, 0.40),
	Color(0.55, 0.30, 0.60), Color(0.90, 0.90, 0.88), Color(0.25, 0.45, 0.70), Color(0.75, 0.45, 0.20),
]
const PANTS: Array[Color] = [Color(0.18, 0.20, 0.25), Color(0.30, 0.25, 0.20), Color(0.12, 0.12, 0.12), Color(0.35, 0.38, 0.45)]

var net: PedestrianNetwork
var lanes: LaneNetwork
var traffic: TrafficManager
var settings: TrafficSettings
var accidents: AccidentManager
var signals: TrafficSignalProvider

## { id, npc: PedestrianNPC, slot, down_at }
var pedestrians: Array[Dictionary] = []
var spawned_total: int = 0
var removed_total: int = 0
var rejected_spawns: int = 0
var ped_time_usec_last: int = 0

var _frame: int = 0
var _now: float = 0.0
var _spawn_timer: float = 0.0
var _next_index: int = 0
var _rng := RandomNumberGenerator.new()


func setup(p_net: PedestrianNetwork, p_lanes: LaneNetwork, p_traffic: TrafficManager, p_settings: TrafficSettings, p_accidents: AccidentManager, p_signals: TrafficSignalProvider) -> void:
	name = "PedestrianManager"
	process_physics_priority = -19
	net = p_net
	lanes = p_lanes
	traffic = p_traffic
	settings = p_settings
	accidents = p_accidents
	signals = p_signals
	_rng.seed = 9_0012


func get_count() -> int:
	return pedestrians.size()


func get_npc(id: String) -> PedestrianNPC:
	for p in pedestrians:
		if String(p["id"]) == id:
			return p["npc"]
	return null


func set_target_count(n: int) -> void:
	settings.pedestrians = clampi(n, 0, TrafficSettings.MAX_PEDESTRIANS)


## TrafficManager の近傍エントリへ歩行者を追加する（毎物理フレーム）。
func append_entries(tm: TrafficManager) -> void:
	for p in pedestrians:
		var npc: PedestrianNPC = p["npc"]
		if is_instance_valid(npc):
			tm._add_entry({"id": String(p["id"]), "pos": npc.global_position, "vel": npc.velocity, "kind": "pedestrian"})


func _physics_process(delta: float) -> void:
	_frame += 1
	_now += delta
	var t0: int = Time.get_ticks_usec()
	var player_pos: Vector3 = traffic._player_position() if traffic != null else Vector3.ZERO
	for p in pedestrians:
		var npc: PedestrianNPC = p["npc"]
		if not is_instance_valid(npc):
			continue
		var d: float = npc.global_position.distance_to(player_pos)
		var interval: int = 1 if d < 60.0 else (2 if d < 120.0 else 4)
		if (_frame + int(p["slot"])) % interval != 0:
			npc.coast(delta)
			continue
		var nb: Array = traffic.query_entries(npc.global_position, 34.0) if traffic != null else []
		npc.step({"dt": delta * float(interval), "move_dt": delta, "paused": not settings.ai_enabled, "neighbors": nb})
		if npc.state == PedestrianNPC.State.DOWN and float(p["down_at"]) < 0.0:
			p["down_at"] = _now
	_manage_population(delta, player_pos)
	ped_time_usec_last = Time.get_ticks_usec() - t0


func _manage_population(delta: float, player_pos: Vector3) -> void:
	_spawn_timer -= delta
	if pedestrians.size() < settings.pedestrians and _spawn_timer <= 0.0:
		_spawn_timer = SPAWN_INTERVAL_SEC
		try_spawn_one(player_pos)
	if pedestrians.size() > settings.pedestrians:
		var best: int = -1
		var best_d: float = -1.0
		for i in range(pedestrians.size()):
			var npc: PedestrianNPC = pedestrians[i]["npc"]
			if npc.state == PedestrianNPC.State.DOWN:
				continue
			var d: float = npc.global_position.distance_to(player_pos)
			if d > best_d:
				best_d = d
				best = i
		if best >= 0:
			_remove_at(best, "count_reduced")
	for i in range(pedestrians.size() - 1, -1, -1):
		var p: Dictionary = pedestrians[i]
		var npc: PedestrianNPC = p["npc"]
		if not is_instance_valid(npc):
			pedestrians.remove_at(i)
			continue
		if float(p["down_at"]) >= 0.0 and _now - float(p["down_at"]) > DOWN_CLEAR_SEC and npc.global_position.distance_to(player_pos) > 80.0 and (traffic == null or not traffic.is_visible_to_player(npc.global_position)):
			_remove_at(i, "down_cleared")
		elif npc.global_position.y < -20.0:
			_remove_at(i, "fell_out")


func try_spawn_one(player_pos: Vector3) -> bool:
	var sidewalks: Array[int] = []
	for i in range(net.edges.size()):
		if int(net.edges[i]["flag"]) == PedestrianNetwork.FLAG_SIDEWALK and float(net.edges[i]["length"]) > 3.0:
			sidewalks.append(i)
	if sidewalks.is_empty():
		return false
	for _attempt in range(10):
		var ei: int = sidewalks[_rng.randi_range(0, sidewalks.size() - 1)]
		var e: Dictionary = net.edges[ei]
		var t: float = _rng.randf_range(0.1, 0.9)
		var pos: Vector3 = net.nodes[int(e["a"])].lerp(net.nodes[int(e["b"])], t)
		var reason: String = validate_spawn_point(pos, player_pos)
		if reason != "":
			rejected_spawns += 1
			continue
		spawn_at(pos, int(e["b"]) if _rng.randf() < 0.5 else int(e["a"]))
		return true
	return false


## 生成位置として使えない理由（使えるなら空文字）。
func validate_spawn_point(pos: Vector3, player_pos: Vector3, check_player: bool = true) -> String:
	if check_player and pos.distance_to(player_pos) < SPAWN_MIN_PLAYER_DIST_M:
		return "near_player"
	if check_player and traffic != null and traffic.is_visible_to_player(pos):
		return "visible"
	if lanes != null and not lanes.find_nearest_lane(pos, Vector3.ZERO, LANE_CLEARANCE_M, true).is_empty():
		return "road"
	if traffic != null and not traffic.query_entries(pos, SPAWN_CLEARANCE_M).is_empty():
		return "occupied"
	if is_inside_tree() and _overlaps_static(pos):
		return "blocked"
	return ""


func _overlaps_static(pos: Vector3) -> bool:
	var space: PhysicsDirectSpaceState3D = get_viewport().world_3d.direct_space_state if get_viewport() != null else null
	if space == null:
		return false
	var q := PhysicsShapeQueryParameters3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.32
	cap.height = 1.5
	q.shape = cap
	q.transform = Transform3D(Basis.IDENTITY, pos + Vector3.UP * 0.95)
	q.collision_mask = 1 | 2
	return not space.intersect_shape(q, 1).is_empty()


func spawn_at(pos: Vector3, toward_node: int) -> PedestrianNPC:
	var idx: int = _next_index
	_next_index += 1
	var id: String = "ped_%03d" % idx
	var npc := PedestrianNPC.new()
	npc.configure(id, net, signals, JACKETS[idx % JACKETS.size()], PANTS[idx % PANTS.size()], 2000 + idx)
	add_child(npc)
	npc.global_position = pos + Vector3.UP * 0.05
	npc.current_node = toward_node
	npc.path = [toward_node]
	npc.current_node = net.nearest_node(pos)
	if accidents != null:
		accidents.register_human(id, npc, npc.health, "pedestrian", npc.on_vehicle_hit, npc.is_active_for_contacts, npc.on_vehicle_push)
	pedestrians.append({"id": id, "npc": npc, "slot": idx % 4, "down_at": -1.0})
	spawned_total += 1
	pedestrian_spawned.emit(id)
	return npc


func _remove_at(i: int, reason: String) -> void:
	var p: Dictionary = pedestrians[i]
	if accidents != null:
		accidents.unregister_human(String(p["id"]))
	var npc: PedestrianNPC = p["npc"]
	if is_instance_valid(npc):
		npc.queue_free()
	pedestrians.remove_at(i)
	removed_total += 1
	pedestrian_removed.emit(String(p["id"]), reason)


func clear_all() -> void:
	for i in range(pedestrians.size() - 1, -1, -1):
		_remove_at(i, "clear")


func get_debug_state() -> Dictionary:
	var list: Array[Dictionary] = []
	for p in pedestrians:
		var npc: PedestrianNPC = p["npc"]
		if is_instance_valid(npc):
			list.append(npc.get_debug_state())
	return {"target": settings.pedestrians, "count": pedestrians.size(), "spawned_total": spawned_total, "removed_total": removed_total,
		"rejected_spawns": rejected_spawns, "usec": ped_time_usec_last, "pedestrians": list}
