class_name TrafficManager
extends Node
## 一般車両の生成・更新・削除（TRAFFIC_SYSTEM.md §6）。
## - 生成：プレイヤーから離れ、カメラに映らず、他の車両・歩行者と重ならない車線上だけ
## - 更新：判断はプレイヤーからの距離に応じて間引く（物理は毎フレーム）。近傍検索は空間ハッシュ
## - 削除：台数を減らすときはカメラ外・事故中でない車両から。事故中の車両は残し、条件を満たしてから片付ける
## - スタック：理由なく長時間止まった車両はカメラ外のときだけ置き直す

signal vehicle_spawned(vehicle_id: String)
signal vehicle_removed(vehicle_id: String, reason: String)

const SPAWN_MIN_PLAYER_DIST_M: float = 55.0
const SPAWN_CLEARANCE_M: float = 16.0
const SPAWN_JUNCTION_CLEARANCE_M: float = 16.0
const SPAWN_INTERVAL_SEC: float = 0.4
const VISIBLE_CHECK_DIST_M: float = 180.0
const CRASH_CLEAR_MIN_SEC: float = 60.0
const CRASH_CLEAR_MIN_DIST_M: float = 120.0
const FORCED_REMOVE_AFTER_SEC: float = 5.0
const NEIGHBOR_RADIUS_M: float = 48.0
const AI_COLORS: Array[Color] = [
	Color(0.78, 0.16, 0.14), Color(0.92, 0.92, 0.90), Color(0.12, 0.22, 0.45), Color(0.18, 0.18, 0.20),
	Color(0.72, 0.72, 0.74), Color(0.10, 0.45, 0.30), Color(0.85, 0.62, 0.12), Color(0.40, 0.26, 0.55),
]

var net: LaneNetwork
var ic: IntersectionController
var settings: TrafficSettings
var accidents: AccidentManager
var light_profile: VehicleLightProfile
var day_night: DayNightController
var pedestrians: PedestrianManager
var parked: ParkedVehicleManager
## プレイヤー側の参照（どちらも null 可）
var player_vehicle_body: RigidBody3D
var player_node: CharacterBody3D
var is_player_on_foot: Callable
var camera_provider: Callable

## { id, body: AIVehicle, driver: AIDriver, spawned_at, crashed_at, slot }
var vehicles: Array[Dictionary] = []
var hash := SpatialHash2D.new(16.0)
var entries: Array[Dictionary] = []
var ai_time_usec_last: int = 0
var ai_time_usec_avg: float = 0.0
var removed_total: int = 0
var recycled_total: int = 0
var spawned_total: int = 0

var _now: float = 0.0
var _frame: int = 0
var _spawn_timer: float = 0.0
var _remove_wait: float = 0.0
var _next_index: int = 0
var _rng := RandomNumberGenerator.new()


func setup(p_net: LaneNetwork, p_settings: TrafficSettings, p_accidents: AccidentManager, p_profile: VehicleLightProfile, p_day_night: DayNightController) -> void:
	name = "TrafficManager"
	process_physics_priority = -20
	net = p_net
	settings = p_settings
	accidents = p_accidents
	light_profile = p_profile
	day_night = p_day_night
	_rng.seed = 9_0005
	ic = IntersectionController.new(net)
	ic.exit_blocked_cb = _exit_blocked
	if accidents != null and not accidents.accident_occurred.is_connected(_on_accident):
		accidents.accident_occurred.connect(_on_accident)


func get_vehicle_count() -> int:
	return vehicles.size()


func get_vehicle(id: String) -> AIVehicle:
	for v in vehicles:
		if String(v["id"]) == id:
			return v["body"]
	return null


func get_driver(id: String) -> AIDriver:
	for v in vehicles:
		if String(v["id"]) == id:
			return v["driver"]
	return null


func set_target_count(n: int) -> void:
	settings.moving_vehicles = clampi(n, 0, TrafficSettings.MAX_MOVING)


func set_ai_enabled(v: bool) -> void:
	settings.ai_enabled = v


func _ground_exclude() -> Array[RID]:
	var out: Array[RID] = []
	if player_vehicle_body != null and is_instance_valid(player_vehicle_body):
		out.append(player_vehicle_body.get_rid())
	return out


# ------------------------------------------------------------------ 毎フレーム

func _physics_process(delta: float) -> void:
	_now += delta
	_frame += 1
	var t0: int = Time.get_ticks_usec()
	_rebuild_entries()
	ic.update(_now)
	var player_pos: Vector3 = _player_position()
	var night: bool = day_night != null and day_night.is_night()
	for v in vehicles:
		var body: AIVehicle = v["body"]
		if not is_instance_valid(body):
			continue
		var d: float = body.global_position.distance_to(player_pos)
		var interval: int = 1 if d < 70.0 else (2 if d < 140.0 else 4)
		body.visual_update_interval_sec = 0.0 if d < 70.0 else 0.1
		if (_frame + int(v["slot"])) % interval != 0:
			continue
		var driver: AIDriver = v["driver"]
		var neighbors: Array = _neighbors_of(body.global_position)
		driver.update({"now": _now, "dt": delta * float(interval), "night": night, "paused": not settings.ai_enabled, "neighbors": neighbors, "wide_query": _neighbors_of})
		if driver.is_crashed() and float(v["crashed_at"]) < 0.0:
			v["crashed_at"] = _now
	_manage_population(delta, player_pos)
	ai_time_usec_last = Time.get_ticks_usec() - t0
	ai_time_usec_avg = lerpf(ai_time_usec_avg, float(ai_time_usec_last), 0.05)


func _rebuild_entries() -> void:
	hash.clear()
	entries.clear()
	for v in vehicles:
		var b: AIVehicle = v["body"]
		if is_instance_valid(b):
			var obstacle: bool = (v["driver"] as AIDriver).is_crashed() or b.is_disabled()
			_add_entry({"id": String(v["id"]), "pos": b.global_position, "vel": b.linear_velocity, "kind": "ai", "obstacle": obstacle})
	if parked != null:
		for b in parked.vehicles:
			if is_instance_valid(b):
				_add_entry({"id": b.vehicle_id, "pos": b.global_position, "vel": b.linear_velocity, "kind": "parked", "obstacle": true})
	var on_foot: bool = is_player_on_foot.is_valid() and bool(is_player_on_foot.call())
	if player_vehicle_body != null and is_instance_valid(player_vehicle_body):
		_add_entry({"id": "player_vehicle", "pos": player_vehicle_body.global_position, "vel": player_vehicle_body.linear_velocity, "kind": "player_car"})
	if on_foot and player_node != null and is_instance_valid(player_node):
		_add_entry({"id": "player", "pos": player_node.global_position, "vel": player_node.velocity, "kind": "player"})
	if pedestrians != null:
		pedestrians.append_entries(self)


func _add_entry(e: Dictionary) -> void:
	entries.append(e)
	hash.insert(e, e["pos"])


func _neighbors_of(pos: Vector3, radius: float = NEIGHBOR_RADIUS_M) -> Array:
	var out: Array = []
	for e in hash.query(pos, radius):
		if (e["pos"] as Vector3).distance_squared_to(pos) <= radius * radius:
			out.append(e)
	return out


func query_entries(pos: Vector3, radius: float) -> Array:
	return _neighbors_of(pos, radius)


func _player_position() -> Vector3:
	var on_foot: bool = is_player_on_foot.is_valid() and bool(is_player_on_foot.call())
	if on_foot and player_node != null and is_instance_valid(player_node):
		return player_node.global_position
	if player_vehicle_body != null and is_instance_valid(player_vehicle_body):
		return player_vehicle_body.global_position
	return Vector3.ZERO


func _camera() -> Camera3D:
	if camera_provider.is_valid():
		return camera_provider.call() as Camera3D
	var vp: Viewport = get_viewport()
	return vp.get_camera_3d() if vp != null else null


func is_visible_to_player(pos: Vector3) -> bool:
	var cam: Camera3D = _camera()
	if cam == null or not cam.is_inside_tree():
		return false
	if cam.global_position.distance_to(pos) > VISIBLE_CHECK_DIST_M:
		return false
	return cam.is_position_in_frustum(pos + Vector3.UP * 0.8)


# ------------------------------------------------------------------ 台数管理

func _manage_population(delta: float, player_pos: Vector3) -> void:
	var target: int = settings.moving_vehicles
	_spawn_timer -= delta
	if vehicles.size() < target and _spawn_timer <= 0.0:
		_spawn_timer = SPAWN_INTERVAL_SEC
		try_spawn_one(player_pos)
	if vehicles.size() > target:
		_remove_wait += delta
		_remove_excess(player_pos, _remove_wait > FORCED_REMOVE_AFTER_SEC)
	else:
		_remove_wait = 0.0
	# 事故車の片付けとスタック車両の置き直し（どちらもカメラ外・遠方のみ）
	for i in range(vehicles.size() - 1, -1, -1):
		var v: Dictionary = vehicles[i]
		var body: AIVehicle = v["body"]
		if not is_instance_valid(body):
			_drop(i, "freed")
			continue
		var driver: AIDriver = v["driver"]
		var far_hidden: bool = body.global_position.distance_to(player_pos) > CRASH_CLEAR_MIN_DIST_M and not is_visible_to_player(body.global_position)
		if driver.is_crashed() and float(v["crashed_at"]) < 0.0:
			v["crashed_at"] = _now
		# crashed_at は事故を確認した時刻（未記録の -1 のまま経過時間を計算しない）
		if driver.is_crashed() and _now - float(v["crashed_at"]) > CRASH_CLEAR_MIN_SEC and far_hidden:
			_remove_at(i, "crash_cleared")
		elif driver.is_stuck() and not driver.is_crashed() and not is_visible_to_player(body.global_position) and body.global_position.distance_to(player_pos) > 40.0:
			recycled_total += 1
			_remove_at(i, "stuck_recycled")


func _remove_excess(player_pos: Vector3, forced: bool) -> void:
	var best: int = -1
	var best_d: float = -1.0
	for i in range(vehicles.size()):
		var v: Dictionary = vehicles[i]
		var body: AIVehicle = v["body"]
		var driver: AIDriver = v["driver"]
		if driver.is_crashed():
			continue
		if not forced and is_visible_to_player(body.global_position):
			continue
		var d: float = body.global_position.distance_to(player_pos)
		if d > best_d:
			best_d = d
			best = i
	if best >= 0:
		_remove_at(best, "count_reduced")


func try_spawn_one(player_pos: Vector3) -> bool:
	var candidates: Array[int] = net.get_spawnable_lanes(30.0)
	if candidates.is_empty():
		return false
	for attempt in range(12):
		var lid: int = candidates[_rng.randi_range(0, candidates.size() - 1)]
		var lane: Dictionary = net.get_lane(lid)
		var s: float = _rng.randf_range(8.0, float(lane["length"]) - 12.0)
		var pos: Vector3 = net.position_at(lid, s)
		if not _is_spawn_point_safe(pos, player_pos):
			continue
		spawn_at(lid, s)
		return true
	return false


func _is_spawn_point_safe(pos: Vector3, player_pos: Vector3) -> bool:
	if pos.distance_to(player_pos) < SPAWN_MIN_PLAYER_DIST_M:
		return false
	if is_visible_to_player(pos):
		return false
	for jid in net.junctions.keys():
		var j: Dictionary = net.junctions[jid]
		if (j["center"] as Vector3).distance_to(pos) < SPAWN_JUNCTION_CLEARANCE_M:
			return false
	return _neighbors_of(pos, SPAWN_CLEARANCE_M).is_empty()


func spawn_at(lane_id: int, s: float, color_index: int = -1) -> AIVehicle:
	var idx: int = _next_index
	_next_index += 1
	var id: String = "ai_%03d" % idx
	var car := AIVehicle.new()
	var col: Color = AI_COLORS[(color_index if color_index >= 0 else idx) % AI_COLORS.size()]
	car.configure(id, col, light_profile, false, _rng.randf_range(940.0, 1200.0))
	car.ground_exclude = _ground_exclude()
	add_child(car)
	var pos: Vector3 = net.position_at(lane_id, s)
	var t: Vector3 = net.tangent_at(lane_id, s)
	car.global_transform = Transform3D(Basis.looking_at(-t, Vector3.UP), pos + Vector3.UP * 0.03)
	var driver := AIDriver.new()
	driver.setup(car, net, ic, 1000 + idx)
	driver.place_on_lane(lane_id, s)
	if accidents != null:
		accidents.register_vehicle(id, car, "ai_vehicle", car.damage)
	var entry: Dictionary = {"id": id, "body": car, "driver": driver, "spawned_at": _now, "crashed_at": -1.0, "slot": idx % 4}
	vehicles.append(entry)
	_add_entry({"id": id, "pos": pos, "vel": Vector3.ZERO, "kind": "ai"})
	spawned_total += 1
	vehicle_spawned.emit(id)
	return car


func _remove_at(i: int, reason: String) -> void:
	var v: Dictionary = vehicles[i]
	var driver: AIDriver = v["driver"]
	driver.forget()
	if accidents != null:
		accidents.unregister_vehicle(String(v["id"]))
	var body: AIVehicle = v["body"]
	if is_instance_valid(body):
		body.queue_free()
	vehicles.remove_at(i)
	removed_total += 1
	vehicle_removed.emit(String(v["id"]), reason)


func _drop(i: int, reason: String) -> void:
	var v: Dictionary = vehicles[i]
	(v["driver"] as AIDriver).forget()
	if accidents != null:
		accidents.unregister_vehicle(String(v["id"]))
	vehicles.remove_at(i)
	vehicle_removed.emit(String(v["id"]), reason)


func clear_all() -> void:
	for i in range(vehicles.size() - 1, -1, -1):
		_remove_at(i, "clear")


## 交差点の出口車線の先頭付近に止まっている車両（事故車・渋滞）があれば進入させない。
func _exit_blocked(conn_id: int, vehicle_id: String) -> bool:
	var conn: Dictionary = net.get_lane(conn_id)
	var out_id: int = int(conn["to_lane"])
	var check_until: float = 9.0
	for e in entries:
		if String(e["id"]) == vehicle_id or String(e["kind"]) == "pedestrian" or String(e["kind"]) == "player":
			continue
		var p: Vector3 = e["pos"]
		if (e["vel"] as Vector3).length() > 2.0:
			continue
		var s_out: float = net.project(out_id, p)
		if s_out > check_until:
			continue
		var on_lane: Vector3 = net.position_at(out_id, s_out)
		if Vector2(p.x - on_lane.x, p.z - on_lane.z).length() < 1.8:
			return true
	return false


func _on_accident(ev: AccidentEvent) -> void:
	for p in ev.participants:
		var pid: String = String((p as Dictionary).get("id", ""))
		var driver: AIDriver = get_driver(pid)
		if driver != null:
			driver.on_accident(ev.severity_label)


func get_debug_state() -> Dictionary:
	var list: Array[Dictionary] = []
	for v in vehicles:
		var body: AIVehicle = v["body"]
		if not is_instance_valid(body):
			continue
		var d: Dictionary = (v["driver"] as AIDriver).get_debug_state()
		d["id"] = v["id"]
		d["speed_kmh"] = body.get_speed_kmh()
		d["disabled"] = body.is_disabled()
		list.append(d)
	return {
		"target": settings.moving_vehicles, "count": vehicles.size(), "ai_enabled": settings.ai_enabled,
		"ai_usec": ai_time_usec_last, "ai_usec_avg": ai_time_usec_avg, "spawned_total": spawned_total,
		"removed_total": removed_total, "recycled_total": recycled_total, "intersections": ic.get_debug_state(), "vehicles": list,
	}
