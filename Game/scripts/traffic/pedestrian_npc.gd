class_name PedestrianNPC
extends CharacterBody3D
## 歩行者 NPC（TRAFFIC_SYSTEM.md §3.2）。プレイヤーと同じ人型モデル（PlayerVisuals）を色違いで使う。
## - 歩行経路グラフに沿って歩き、施設前で待機してから次の目的地へ向かう
## - 横断歩道の手前では左右の車両を確認し、近づく車両があれば待つ
## - 近づいてくる車両からは止まる・よける。他の歩行者とは分離ステアリングで重ならない
## - 車両との接触は AccidentManager（共通の事故イベント）で処理し、HP・負傷を持つ
##   （流血・ラグドールなし。行動不能はその場で止まるだけ）

enum State { WALK, WAIT_CROSS, CROSS, IDLE, YIELD, KNOCKED, DOWN, PAUSED }

const LAYER_PEDESTRIAN: int = 16
const WALK_SPEED_MPS: float = 1.35
const SEVERE_SPEED_MPS: float = 0.6
const ARRIVE_M: float = 0.6
const SEPARATION_M: float = 1.1
const GRAVITY: float = 9.81
const CROSS_CHECK_DIST_M: float = 32.0
const CROSS_MIN_GAP_SEC: float = 6.0
const VEHICLE_YIELD_TTC_SEC: float = 2.2
const KNOCK_DECEL: float = 4.0
## 歩こうとしているのに進めない（停車中の車などが歩道をふさぐ）状態がこの秒数続いたら引き返す
const BLOCKED_REROUTE_SEC: float = 3.0

var npc_id: String = ""
var health := HumanHealth.new()
var net: PedestrianNetwork
var signals: TrafficSignalProvider
var visuals: PlayerVisuals
var rng := RandomNumberGenerator.new()

var state: int = State.WALK
var path: Array[int] = []
var current_node: int = -1
var idle_timer: float = 0.0
var wait_timer: float = 0.0
var knock_timer: float = 0.0
var speed_factor: float = 1.0
var _facing: float = 0.0
var _knock_vel: Vector3 = Vector3.ZERO
var _last_horiz: Vector3 = Vector3.ZERO
var _last_state_name: String = ""
var _blocked_time: float = 0.0
var _progress_pos: Vector3 = Vector3.ZERO
var blocked_reroutes: int = 0


func configure(p_id: String, p_net: PedestrianNetwork, p_signals: TrafficSignalProvider, jacket: Color, pants: Color, seed_value: int) -> void:
	npc_id = p_id
	name = "Pedestrian_%s" % p_id
	net = p_net
	signals = p_signals
	rng.seed = seed_value
	speed_factor = rng.randf_range(0.85, 1.15)
	collision_layer = LAYER_PEDESTRIAN
	collision_mask = 1 | 2 | 4 | LAYER_PEDESTRIAN
	add_to_group(RoadRecoveryPlanner.HAZARD_GROUP)
	floor_snap_length = 0.3
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.3
	cap.height = 1.7
	cs.shape = cap
	cs.position = Vector3(0.0, 0.85, 0.0)
	add_child(cs)
	visuals = PlayerVisuals.new()
	visuals.name = "Visuals"
	visuals.jacket_color = jacket
	visuals.pants_color = pants
	add_child(visuals)


func start_at_node(node_index: int) -> void:
	current_node = node_index
	_pick_destination()


func get_state_name() -> String:
	return State.keys()[state]


func is_active_for_contacts() -> bool:
	return is_inside_tree()


## AccidentManager からの被害通知
func on_vehicle_hit(_ev: AccidentEvent, knock: Vector3) -> void:
	_knock_vel = knock
	velocity = knock
	knock_timer = 0.9
	state = State.KNOCKED


## 低速で車両に押されたとき（事故ではない）。押された方向へ半歩よける。
func on_vehicle_push(n_world: Vector3, _v_pt: Vector3) -> void:
	if state == State.DOWN or state == State.KNOCKED:
		return
	_knock_vel = n_world * 1.2
	knock_timer = 0.25


## ctx: { dt, paused, neighbors: Array[Dictionary{id, pos, vel, kind}] }
func step(ctx: Dictionary) -> void:
	var dt: float = float(ctx.get("dt", 1.0 / 60.0))
	var stage: int = health.get_stage()
	var horiz := Vector3.ZERO
	if stage == HumanHealth.InjuryStage.INCAPACITATED and state != State.KNOCKED:
		state = State.DOWN
	var move_dt: float = float(ctx.get("move_dt", dt))
	if knock_timer > 0.0:
		# はね飛ばしは物理量なので、判断の間引き間隔ではなく実フレーム時間で進める（coast と同じ）
		knock_timer -= move_dt
		var hv := Vector3(_knock_vel.x, 0.0, _knock_vel.z)
		hv = hv.move_toward(Vector3.ZERO, KNOCK_DECEL * move_dt)
		_knock_vel = Vector3(hv.x, _knock_vel.y, hv.z)
		horiz = hv
		if knock_timer <= 0.0 and state == State.KNOCKED:
			state = State.DOWN if health.is_incapacitated() else State.YIELD
			wait_timer = 2.0
	elif state == State.DOWN:
		horiz = Vector3.ZERO
	elif bool(ctx.get("paused", false)):
		state = State.PAUSED
	else:
		if state == State.PAUSED:
			state = State.WALK
		horiz = _think(dt, ctx.get("neighbors", []) as Array, stage)
		_check_blocked(dt, horiz)
	_last_horiz = horiz
	_move(move_dt)


## 判断を間引いたフレームの移動（直前の判断の速度で歩き続ける）。move_and_slide は毎物理フレーム必要。
## はね飛ばされ中・行動不能でも重力と減速は毎フレーム適用する（間引き間隔で飛距離や落下が変わらないように）。
func coast(dt: float) -> void:
	if knock_timer > 0.0:
		knock_timer -= dt
		var hv := Vector3(_knock_vel.x, 0.0, _knock_vel.z).move_toward(Vector3.ZERO, KNOCK_DECEL * dt)
		_knock_vel = Vector3(hv.x, _knock_vel.y, hv.z)
		_last_horiz = hv
		if knock_timer <= 0.0 and state == State.KNOCKED:
			state = State.DOWN if health.is_incapacitated() else State.YIELD
			wait_timer = 2.0
	elif state == State.DOWN:
		_last_horiz = Vector3.ZERO
	_move(dt)


func _move(dt: float) -> void:
	var horiz: Vector3 = _last_horiz
	var vy: float = velocity.y
	if knock_timer > 0.0 and _knock_vel.y > 0.0:
		vy = _knock_vel.y
		_knock_vel.y = 0.0
	if not is_on_floor():
		vy -= GRAVITY * dt
	elif vy < 0.0:
		vy = 0.0
	velocity = Vector3(horiz.x, vy, horiz.z)
	move_and_slide()
	var hs: float = Vector2(velocity.x, velocity.z).length()
	if hs > 0.15 and state != State.KNOCKED:
		_facing = atan2(-velocity.x, -velocity.z)
	if visuals != null and visuals.is_visible_in_tree():
		var loco: int = 0 if hs < 0.15 or state == State.DOWN else 1
		visuals.update_pose(dt, loco, hs, _facing)


func _think(dt: float, neighbors: Array, stage: int) -> Vector3:
	var speed: float = WALK_SPEED_MPS * speed_factor
	if stage == HumanHealth.InjuryStage.SEVERE:
		speed = SEVERE_SPEED_MPS
	elif stage == HumanHealth.InjuryStage.MODERATE:
		speed *= 0.75
	match state:
		State.IDLE:
			idle_timer -= dt
			if idle_timer <= 0.0:
				_pick_destination()
			return _separation(neighbors) * 0.6
		State.YIELD:
			wait_timer -= dt
			var esc: Vector3 = _vehicle_escape(neighbors)
			if esc.length_squared() > 0.0:
				wait_timer = 1.0
				return esc
			if wait_timer <= 0.0:
				state = State.WALK
			return Vector3.ZERO
	if path.is_empty():
		_pick_destination()
		return Vector3.ZERO
	var target_node: int = path[0]
	var target: Vector3 = net.nodes[target_node]
	var to_t := Vector3(target.x - global_position.x, 0.0, target.z - global_position.z)
	if to_t.length() < ARRIVE_M:
		current_node = target_node
		path.pop_front()
		if path.is_empty():
			state = State.IDLE
			idle_timer = rng.randf_range(4.0, 12.0) if net.idle_nodes.has(current_node) else rng.randf_range(0.5, 2.0)
			return Vector3.ZERO
		var nxt: int = path[0]
		var ei: int = net.edge_between(current_node, nxt)
		if net.is_crosswalk(ei):
			state = State.WAIT_CROSS
			wait_timer = 0.6
			return Vector3.ZERO
		# 経由点では止まらず次の点へ向かう（判断を間引いた歩行者が経由点ごとに数フレーム止まるカクつきを防ぐ）
		state = State.WALK
		target = net.nodes[nxt]
		to_t = Vector3(target.x - global_position.x, 0.0, target.z - global_position.z)
		if to_t.length() < 0.01:
			return Vector3.ZERO
	if state == State.WAIT_CROSS:
		wait_timer -= dt
		if wait_timer <= 0.0 and _crossing_is_safe(neighbors, net.nodes[current_node], target):
			state = State.CROSS
		else:
			return _separation(neighbors) * 0.4
	# 近づく車両：歩道上では止まってよける、横断中は急いで渡り切る
	var esc2: Vector3 = _vehicle_escape(neighbors)
	if esc2.length_squared() > 0.0 and state != State.CROSS:
		state = State.YIELD
		wait_timer = 1.0
		return esc2
	var dir: Vector3 = to_t.normalized()
	var desired: Vector3 = dir * (speed * (1.35 if state == State.CROSS else 1.0))
	desired += _separation(neighbors, dir)
	if desired.length() > speed * 1.5:
		desired = desired.normalized() * speed * 1.5
	return desired


## 判断ごとに実際の前進量を見て、歩こうとしているのに進めない時間を数える。続いたら来た道を引き返す。
func _check_blocked(dt: float, horiz: Vector3) -> void:
	var p := Vector3(global_position.x, 0.0, global_position.z)
	var wanted: float = Vector2(horiz.x, horiz.z).length()
	var moved: float = p.distance_to(_progress_pos)
	_progress_pos = p
	if (state == State.WALK or state == State.CROSS) and wanted > 0.4 and moved < wanted * dt * 0.25:
		_blocked_time += dt
	else:
		_blocked_time = 0.0
	if _blocked_time >= BLOCKED_REROUTE_SEC and current_node >= 0 and not path.is_empty():
		_blocked_time = 0.0
		blocked_reroutes += 1
		var back: int = current_node
		current_node = path[0]
		path = [back]
		state = State.WALK


func _pick_destination() -> void:
	if net == null or net.nodes.is_empty():
		return
	if current_node < 0:
		current_node = net.nearest_node(global_position)
	var choices: Array[int] = net.idle_nodes.duplicate()
	if choices.is_empty() or rng.randf() < 0.4:
		choices = net.connected_nodes()
	for _attempt in range(6):
		var dest: int = choices[rng.randi_range(0, choices.size() - 1)]
		if dest == current_node:
			continue
		var p: Array[int] = net.find_path(current_node, dest)
		if p.size() >= 2:
			p.pop_front()
			path = p
			state = State.WALK
			var ei: int = net.edge_between(current_node, path[0])
			if net.is_crosswalk(ei):
				state = State.WAIT_CROSS
				wait_timer = 0.6
			return
	state = State.IDLE
	idle_timer = 2.0


func _crossing_is_safe(neighbors: Array, a: Vector3, b: Vector3) -> bool:
	if signals != null:
		var ei: int = net.edge_between(current_node, path[0]) if not path.is_empty() else -1
		if not signals.pedestrian_may_cross(ei):
			return false
	var mid: Vector3 = (a + b) * 0.5
	for n in neighbors:
		var nd: Dictionary = n
		var kind: String = String(nd["kind"])
		if kind == "pedestrian" or kind == "player" or kind == "parked":
			continue
		var p: Vector3 = nd["pos"]
		var v: Vector3 = nd["vel"]
		var rel := Vector3(mid.x - p.x, 0.0, mid.z - p.z)
		var d: float = rel.length()
		if d > CROSS_CHECK_DIST_M:
			continue
		if d < 7.0:
			return false
		var closing: float = Vector3(v.x, 0.0, v.z).dot(rel / maxf(d, 0.01))
		if closing > 0.8 and d / closing < CROSS_MIN_GAP_SEC:
			return false
	return true


## 自分へ向かってくる車両がいれば、その進路から横へ逃げる速度を返す。
func _vehicle_escape(neighbors: Array) -> Vector3:
	var pos: Vector3 = global_position
	for n in neighbors:
		var nd: Dictionary = n
		var kind: String = String(nd["kind"])
		if kind != "ai" and kind != "player_car":
			continue
		var p: Vector3 = nd["pos"]
		var v: Vector3 = nd["vel"]
		var vh := Vector3(v.x, 0.0, v.z)
		var sp: float = vh.length()
		if sp < 1.0:
			continue
		var rel := Vector3(pos.x - p.x, 0.0, pos.z - p.z)
		var along: float = rel.dot(vh / sp)
		if along < 0.0 or along / sp > VEHICLE_YIELD_TTC_SEC:
			continue
		var lateral: Vector3 = rel - vh / sp * along
		if lateral.length() > 1.8:
			continue
		var side: Vector3 = lateral.normalized() if lateral.length() > 0.05 else Vector3.UP.cross(vh / sp)
		return side * 2.2
	return Vector3.ZERO


## 他の歩行者・プレイヤーと重ならないよう離れる。正面にいる相手とはお互い左へよけてすれ違う
## （同じ直線上で向かい合って止まる詰まりを防ぐ）。
func _separation(neighbors: Array, dir: Vector3 = Vector3.ZERO) -> Vector3:
	var push := Vector3.ZERO
	var pos: Vector3 = global_position
	for n in neighbors:
		var nd: Dictionary = n
		var kind: String = String(nd["kind"])
		if (kind != "pedestrian" and kind != "player") or String(nd["id"]) == npc_id:
			continue
		var p: Vector3 = nd["pos"]
		var rel := Vector3(pos.x - p.x, 0.0, pos.z - p.z)
		var d: float = rel.length()
		if d < SEPARATION_M and d > 0.001:
			push += rel / d * (SEPARATION_M - d) * 2.5
		if dir.length_squared() > 0.0 and d < SEPARATION_M * 2.2 and d > 0.001 and (-rel / d).dot(dir) > 0.7:
			push += Vector3.UP.cross(dir) * 0.9
	return push


func get_debug_state() -> Dictionary:
	return {"id": npc_id, "state": get_state_name(), "hp": health.hp, "stage": HumanHealth.stage_name(health.get_stage()),
		"node": current_node, "path": path.duplicate(), "position": global_position}
