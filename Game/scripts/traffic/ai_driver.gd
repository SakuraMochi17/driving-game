class_name AIDriver
extends RefCounted
## 一般車両の判断（TRAFFIC_SYSTEM.md §4.3）。物理（AIVehicle）とは分離し、
## 「目標加速度・舵角・ウインカー・前照灯」を指令として渡すだけ。
## - 車線追従：pure pursuit（前方注視点）。左側通行の車線中心を走る
## - 速度：制限速度 × 個体差、カーブの曲率から求めた安全速度、IDM による車間維持
## - 交差点：停止線で止まる／通過権を IntersectionController に要求し、出口が詰まっていれば進入しない
## - 歩行者：進路上・進路へ向かう歩行者がいれば減速・停止
## - 事故：軽微なら一時停止して再発進、中程度以上・走行不能なら停止したまま（ハザード）

enum State { CRUISE, FOLLOW, APPROACH_JUNCTION, WAIT_JUNCTION, IN_JUNCTION, YIELD_PEDESTRIAN, OVERTAKE, ACCIDENT_STOP, CRASHED, DISABLED, PAUSED, LOST }

const A_MAX: float = 1.8
const B_COMF: float = 2.6
const B_MAX: float = 7.0
const T_HEADWAY: float = 1.4
const S0_M: float = 2.2
const CAR_LENGTH_M: float = 4.0
const LOOKAHEAD_M: float = 46.0
const SAMPLE_STEP_M: float = 2.0
const PATH_HALF_WIDTH_VEH: float = 1.75
const PATH_HALF_WIDTH_PED: float = 2.1
const A_LAT_MAX: float = 2.4
const STOP_LINE_BACKOFF_M: float = 1.2
const JUNCTION_REQUEST_DIST_M: float = 20.0
const RELEASE_AFTER_EXIT_M: float = 5.0
const MINOR_ACCIDENT_STOP_SEC: float = 5.0
const STUCK_SEC: float = 40.0
## 事故車・駐車車両など動かない障害物の追い越し（対向車線へはみ出す。左側通行なので右側へ）
const OVERTAKE_WAIT_SEC: float = 5.0
const OVERTAKE_OFFSET_M: float = 3.4
const OVERTAKE_CLEAR_AHEAD_M: float = 45.0
const OVERTAKE_SHIFT_RATE: float = 1.2
## 動かない障害物の手前では追加の車間を空けて止まる（対向車線へ出る余地を残す）
const OBSTACLE_EXTRA_GAP_M: float = 4.0
## 対向車の確認: 接近速度 × この秒数 ＋ OVERTAKE_CLEAR_AHEAD_M 以内に対向車がいれば始めない
const OVERTAKE_ONCOMING_TIME_SEC: float = 5.0
const OVERTAKE_SCAN_RADIUS_M: float = 95.0
## 追い越し中止: 障害物の横へ並ぶ前に、この距離以内へ対向車が近づいたら元の車線へ戻る
const OVERTAKE_ABORT_DIST_M: float = 32.0
const TURN_WEIGHTS: Dictionary = {"straight": 0.5, "left": 0.3, "right": 0.2, "uturn": 1.0}

var vehicle: AIVehicle
var net: LaneNetwork
var ic: IntersectionController
var rng := RandomNumberGenerator.new()
var speed_factor: float = 0.92

var state: int = State.CRUISE
var lane_id: int = -1
var s: float = 0.0
var plan: Array[int] = []
var granted_conn: int = -1
var stopped_at_line: bool = false
var accident_timer: float = 0.0
var stuck_timer: float = 0.0
var lateral_error_m: float = 0.0
var target_speed_mps: float = 0.0
var leader_gap_m: float = INF
var leader_id: String = ""
var last_reason: String = ""
var _release_lane: int = -1
var _samples: Array[Dictionary] = []
var overtake_offset_m: float = 0.0
var _overtake_target_m: float = 0.0
var _overtake_obstacle: String = ""
var _blocked_timer: float = 0.0
var overtake_aborts: int = 0


func setup(p_vehicle: AIVehicle, p_net: LaneNetwork, p_ic: IntersectionController, seed_value: int) -> void:
	vehicle = p_vehicle
	net = p_net
	ic = p_ic
	rng.seed = seed_value
	speed_factor = rng.randf_range(0.82, 0.98)


func place_on_lane(p_lane: int, p_s: float) -> void:
	lane_id = p_lane
	s = p_s
	plan.clear()
	_extend_plan()


func get_state_name() -> String:
	return State.keys()[state]


func is_stuck() -> bool:
	return stuck_timer >= STUCK_SEC


func is_crashed() -> bool:
	return state == State.CRASHED or state == State.DISABLED


## 事故に巻き込まれた。severity_label: minor / moderate / severe
func on_accident(severity_label: String) -> void:
	if state == State.CRASHED or state == State.DISABLED:
		return
	_release_all()
	if severity_label == "minor":
		state = State.ACCIDENT_STOP
		accident_timer = MINOR_ACCIDENT_STOP_SEC
	else:
		state = State.CRASHED


func forget() -> void:
	_release_all()


func _release_all() -> void:
	if ic != null and vehicle != null:
		ic.forget_vehicle(vehicle.vehicle_id)
	granted_conn = -1
	_release_lane = -1
	stopped_at_line = false


## ctx: { now, dt, night, paused, neighbors: Array[Dictionary{id, pos, vel, kind}] }
func update(ctx: Dictionary) -> void:
	var dt: float = float(ctx.get("dt", 0.016))
	var now: float = float(ctx.get("now", 0.0))
	var v: float = vehicle.get_forward_speed()
	vehicle.cmd_headlights = bool(ctx.get("night", false))
	if vehicle.is_disabled():
		if state != State.DISABLED:
			_release_all()
		state = State.DISABLED
	if state == State.DISABLED or state == State.CRASHED:
		vehicle.cmd_blinker = 2
		vehicle.set_command(-B_MAX, 0.0, true)
		return
	if state == State.ACCIDENT_STOP:
		accident_timer -= dt
		vehicle.cmd_blinker = 2
		vehicle.set_command(-B_MAX, 0.0, true)
		if accident_timer <= 0.0 and absf(v) < 0.5:
			state = State.CRUISE
			vehicle.cmd_blinker = 0
			_reacquire()
		return
	if bool(ctx.get("paused", false)):
		state = State.PAUSED
		vehicle.set_command(-B_COMF, 0.0, absf(v) < 0.3)
		return

	_progress(now)
	if lane_id < 0:
		state = State.LOST
		vehicle.set_command(-B_COMF, 0.0, true)
		stuck_timer += dt
		return
	overtake_offset_m = move_toward(overtake_offset_m, _overtake_target_m, OVERTAKE_SHIFT_RATE * dt)
	_build_samples()
	var lane: Dictionary = net.get_lane(lane_id)
	var v0: float = float(lane["speed_kmh"]) / 3.6 * speed_factor
	target_speed_mps = minf(v0, _curve_speed_limit())
	var gap: float = INF
	var gap_speed: float = 0.0
	var reason: String = ""

	# 先行車・障害物（事故車・駐車車両・自車）
	var neighbors_all: Array = ctx.get("neighbors", []) as Array
	var lead: Dictionary = _find_leader(neighbors_all, v)
	_update_overtake(dt, v, lead, neighbors_all, ctx.get("wide_query", Callable()))
	# 追い越し中も、ずらした経路上に障害物が残っていれば先行車として扱う（経路が十分ずれれば _find_leader から外れる）
	if not lead.is_empty():
		gap = float(lead["gap"])
		if bool(lead.get("obstacle", false)):
			gap -= OBSTACLE_EXTRA_GAP_M
		gap_speed = float(lead["speed"])
		reason = "leader"
		leader_id = String(lead["id"])
	else:
		leader_id = ""
	leader_gap_m = gap

	# 歩行者
	var ped_gap: float = _find_pedestrian_gap(ctx.get("neighbors", []) as Array)
	if ped_gap < gap:
		gap = ped_gap
		gap_speed = 0.0
		reason = "pedestrian"

	# 交差点
	var j_gap: float = _junction_gate(now, v)
	if j_gap < gap:
		gap = j_gap
		gap_speed = 0.0
		reason = "junction"

	var a: float = _idm(v, target_speed_mps, gap, gap_speed)
	var hold: bool = absf(v) < 0.3 and a <= 0.05
	var steer: float = _pure_pursuit(v)
	vehicle.set_command(a, steer, hold)
	vehicle.cmd_blinker = _blinker()
	last_reason = reason

	if _overtake_target_m > 0.0 or overtake_offset_m > 0.05:
		reason = reason if reason != "" else "overtake"
	match reason:
		"overtake":
			state = State.OVERTAKE
		"pedestrian":
			state = State.YIELD_PEDESTRIAN
		"junction":
			state = State.WAIT_JUNCTION if absf(v) < 0.5 else State.APPROACH_JUNCTION
		"leader":
			state = State.FOLLOW
		_:
			state = State.IN_JUNCTION if bool(lane["is_connector"]) else State.CRUISE
	# 正当な理由（交差点待ち・歩行者・先行車）がなく止まり続けるときだけスタック扱い
	if absf(v) < 0.3 and reason != "junction" and reason != "pedestrian":
		stuck_timer += dt
	elif absf(v) > 1.0:
		stuck_timer = 0.0


# ------------------------------------------------------------------ 経路

func _progress(now: float) -> void:
	if lane_id < 0:
		_reacquire()
		if lane_id < 0:
			return
	var pos: Vector3 = vehicle.global_position
	s = net.project(lane_id, pos, s)
	var lane: Dictionary = net.get_lane(lane_id)
	var guard: int = 0
	while s >= float(lane["length"]) - 0.25 and not plan.is_empty() and guard < 4:
		guard += 1
		var prev_lane: int = lane_id
		lane_id = plan.pop_front()
		lane = net.get_lane(lane_id)
		s = net.project(lane_id, pos, 0.0)
		if bool(net.get_lane(prev_lane)["is_connector"]):
			_release_lane = lane_id
		if bool(lane["is_connector"]):
			stopped_at_line = false
	if _release_lane >= 0 and lane_id == _release_lane and s > RELEASE_AFTER_EXIT_M:
		ic.release(vehicle.vehicle_id)
		granted_conn = -1
		_release_lane = -1
	elif _release_lane >= 0 and lane_id != _release_lane and not bool(lane["is_connector"]):
		ic.release(vehicle.vehicle_id)
		granted_conn = -1
		_release_lane = -1
	lateral_error_m = Vector2(pos.x, pos.z).distance_to(Vector2(net.position_at(lane_id, s).x, net.position_at(lane_id, s).z))
	if lateral_error_m > 5.0:
		_reacquire()
	_extend_plan()
	if not plan.is_empty() and bool(net.get_lane(plan[0])["is_connector"]) and not bool(net.get_junction(String(net.get_lane(plan[0])["junction_id"])).get("is_dead_end", false)):
		var dist_end: float = float(lane["length"]) - s
		var eta: float = dist_end / maxf(vehicle.get_forward_speed(), 1.0)
		if dist_end < 60.0:
			ic.update_approach(vehicle.vehicle_id, plan[0], eta, stopped_at_line, now)
	else:
		ic.clear_approach(vehicle.vehicle_id)


func _reacquire() -> void:
	_release_all()
	var hit: Dictionary = net.find_nearest_lane(vehicle.global_position, vehicle.get_forward(), 6.0, false)
	if hit.is_empty():
		lane_id = -1
		return
	lane_id = int(hit["lane_id"])
	s = float(hit["s"])
	plan.clear()
	_extend_plan()


func _extend_plan() -> void:
	var last: int = lane_id if plan.is_empty() else plan[plan.size() - 1]
	while plan.size() < 3 and last >= 0:
		var nexts: Array = net.get_lane(last)["next"]
		if nexts.is_empty():
			break
		var choice: int = int(nexts[0])
		if nexts.size() > 1:
			var total: float = 0.0
			for n in nexts:
				total += float(TURN_WEIGHTS.get(String(net.get_lane(n)["turn"]), 0.3))
			var r: float = rng.randf() * total
			for n in nexts:
				r -= float(TURN_WEIGHTS.get(String(net.get_lane(n)["turn"]), 0.3))
				if r <= 0.0:
					choice = int(n)
					break
		plan.append(choice)
		last = choice


func _build_samples() -> void:
	_samples.clear()
	var lid: int = lane_id
	var ls: float = s
	var dist: float = 0.0
	var idx: int = -1
	while dist <= LOOKAHEAD_M:
		var lane: Dictionary = net.get_lane(lid)
		var remain: float = float(lane["length"]) - ls
		if remain <= 0.01:
			idx += 1
			if idx >= plan.size():
				break
			lid = plan[idx]
			ls = 0.0
			continue
		var step: float = minf(SAMPLE_STEP_M, remain)
		ls += step
		dist += step
		var p: Vector3 = net.position_at(lid, ls)
		if absf(overtake_offset_m) > 0.01:
			p += net.tangent_at(lid, ls).cross(Vector3.UP) * overtake_offset_m
		_samples.append({"d": dist, "p": p, "lane": lid})


# ------------------------------------------------------------------ 速度

func _curve_speed_limit() -> float:
	var vmin: float = INF
	for i in range(1, _samples.size() - 1, 2):
		var r: float = LaneNetwork._circumradius(_samples[i - 1]["p"], _samples[i]["p"], _samples[i + 1]["p"])
		if r < 200.0:
			var vc: float = sqrt(A_LAT_MAX * r)
			var allowed: float = sqrt(vc * vc + 2.0 * B_COMF * 0.8 * float(_samples[i]["d"]))
			vmin = minf(vmin, allowed)
	return vmin


func _idm(v: float, v0: float, gap: float, v_lead: float) -> float:
	var vv: float = maxf(v, 0.0)
	var free: float = 1.0 - pow(vv / maxf(v0, 0.5), 4.0) if v0 > 0.1 else -1.0
	var inter: float = 0.0
	if gap < INF:
		var dv: float = vv - v_lead
		var s_star: float = S0_M + maxf(0.0, vv * T_HEADWAY + vv * dv / (2.0 * sqrt(A_MAX * B_COMF)))
		inter = pow(s_star / maxf(gap, 0.1), 2.0)
	var a: float = A_MAX * (free - inter)
	if gap < 0.6:
		a = -B_MAX
	return clampf(a, -B_MAX, A_MAX)


func _find_leader(neighbors: Array, _v: float) -> Dictionary:
	var best: Dictionary = {}
	var my_pos: Vector3 = vehicle.global_position
	var fwd: Vector3 = vehicle.get_forward()
	for n in neighbors:
		var nd: Dictionary = n
		if String(nd["kind"]) == "pedestrian" or String(nd["kind"]) == "player" or String(nd["id"]) == vehicle.vehicle_id:
			continue
		var p: Vector3 = nd["pos"]
		if (p - my_pos).dot(fwd) < 1.5:
			continue
		var d: float = _path_distance_to(p, PATH_HALF_WIDTH_VEH)
		if d >= INF:
			continue
		var gap: float = d - CAR_LENGTH_M
		if best.is_empty() or gap < float(best["gap"]):
			var vel: Vector3 = nd["vel"]
			best = {"gap": gap, "speed": maxf(vel.dot(fwd), 0.0), "id": String(nd["id"]), "obstacle": bool(nd.get("obstacle", false)), "pos": p}
	return best


func _find_pedestrian_gap(neighbors: Array) -> float:
	var best: float = INF
	for n in neighbors:
		var nd: Dictionary = n
		var kind: String = String(nd["kind"])
		if kind != "pedestrian" and kind != "player":
			continue
		var p: Vector3 = nd["pos"]
		var vel: Vector3 = nd["vel"]
		var d: float = _path_distance_to(p, PATH_HALF_WIDTH_PED, 30.0)
		var d_pred: float = _path_distance_to(p + vel * 1.6, PATH_HALF_WIDTH_PED, 30.0)
		var dd: float = minf(d, d_pred)
		if dd < INF:
			best = minf(best, dd - CAR_LENGTH_M * 0.5 - 2.0)
	return best


## 前方経路（サンプル点列）のうち p から half_width 以内にある最初の点までの距離。
func _path_distance_to(p: Vector3, half_width: float, max_d: float = LOOKAHEAD_M) -> float:
	for smp in _samples:
		if float(smp["d"]) > max_d:
			break
		var q: Vector3 = smp["p"]
		if Vector2(p.x - q.x, p.z - q.z).length() < half_width:
			return float(smp["d"])
	return INF


# ------------------------------------------------------------------ 追い越し

func _update_overtake(dt: float, v: float, lead: Dictionary, neighbors: Array, wide_query: Callable = Callable()) -> void:
	var fwd: Vector3 = vehicle.get_forward()
	if _overtake_target_m > 0.0:
		# 障害物を十分に過ぎたら元の車線へ戻る
		var obstacle_behind: bool = true
		var obstacle_ahead_m: float = -INF
		for n in neighbors:
			var nd: Dictionary = n
			if String(nd["id"]) == _overtake_obstacle:
				obstacle_ahead_m = ((nd["pos"] as Vector3) - vehicle.global_position).dot(fwd)
				obstacle_behind = obstacle_ahead_m < -7.0
		if obstacle_behind:
			_overtake_target_m = 0.0
			_overtake_obstacle = ""
			return
		# まだ障害物の横に並んでいない（車体半分以上手前）うちに対向車が近づいたら中止して戻る
		if obstacle_ahead_m > CAR_LENGTH_M * 0.5:
			for n in neighbors:
				var nd: Dictionary = n
				if String(nd["kind"]) != "ai" and String(nd["kind"]) != "player_car":
					continue
				if String(nd["id"]) == vehicle.vehicle_id or String(nd["id"]) == _overtake_obstacle:
					continue
				var rel: Vector3 = (nd["pos"] as Vector3) - vehicle.global_position
				var ahead: float = rel.dot(fwd)
				var oncoming_speed: float = -(nd["vel"] as Vector3).dot(fwd)
				if ahead > 0.0 and ahead < OVERTAKE_ABORT_DIST_M and oncoming_speed > 1.0 and absf(rel.dot(fwd.cross(Vector3.UP)) - OVERTAKE_OFFSET_M) < 2.6:
					_overtake_target_m = 0.0
					_overtake_obstacle = ""
					_blocked_timer = 0.0
					overtake_aborts += 1
					return
		return
	var blocked: bool = not lead.is_empty() and bool(lead.get("obstacle", false)) and float(lead["gap"]) - OBSTACLE_EXTRA_GAP_M < 9.0 and absf(v) < 0.6
	_blocked_timer = _blocked_timer + dt if blocked else 0.0
	if _blocked_timer < OVERTAKE_WAIT_SEC:
		return
	var lane: Dictionary = net.get_lane(lane_id)
	if bool(lane["is_connector"]) or float(lane["length"]) - s < float(lead["gap"]) + 22.0:
		return
	# 対向車線（右側へずらした経路）に車両・歩行者がいないことを確認。対向車は接近速度に応じて遠くまで見る
	var probe_offset: float = OVERTAKE_OFFSET_M
	var scan: Array = neighbors
	if wide_query.is_valid():
		scan = wide_query.call(vehicle.global_position, OVERTAKE_SCAN_RADIUS_M) as Array
	for n in scan:
		var nd: Dictionary = n
		if String(nd["id"]) == String(lead["id"]) or String(nd["id"]) == vehicle.vehicle_id:
			continue
		var p: Vector3 = nd["pos"]
		var rel: Vector3 = p - vehicle.global_position
		var ahead: float = rel.dot(fwd)
		var oncoming_speed: float = maxf(-(nd["vel"] as Vector3).dot(fwd), 0.0)
		if ahead < -6.0 or ahead > OVERTAKE_CLEAR_AHEAD_M + oncoming_speed * OVERTAKE_ONCOMING_TIME_SEC:
			continue
		var side: float = rel.dot(fwd.cross(Vector3.UP))
		if absf(side - probe_offset) < 2.6:
			return
	_overtake_target_m = OVERTAKE_OFFSET_M
	_overtake_obstacle = String(lead["id"])
	_blocked_timer = 0.0


# ------------------------------------------------------------------ 交差点

## 停止すべき位置までの距離（停止不要なら INF）。
func _junction_gate(now: float, v: float) -> float:
	var lane: Dictionary = net.get_lane(lane_id)
	if bool(lane["is_connector"]) or plan.is_empty():
		return INF
	var conn_id: int = plan[0]
	var conn: Dictionary = net.get_lane(conn_id)
	if not bool(conn["is_connector"]):
		return INF
	var j: Dictionary = net.get_junction(String(conn["junction_id"]))
	if bool(j.get("is_dead_end", false)):
		return INF
	var dist_end: float = float(lane["length"]) - s
	var stop_gap: float = dist_end - STOP_LINE_BACKOFF_M
	if granted_conn == conn_id:
		return INF
	if bool(lane["stop_at_end"]) and not stopped_at_line:
		if absf(v) < 0.4 and dist_end < 5.0:
			stopped_at_line = true
			ic.update_approach(vehicle.vehicle_id, conn_id, 0.0, true, now)
		else:
			return stop_gap
	if dist_end > JUNCTION_REQUEST_DIST_M:
		return INF
	if ic.request(vehicle.vehicle_id, conn_id, now):
		granted_conn = conn_id
		return INF
	return stop_gap


func _blinker() -> int:
	var lane: Dictionary = net.get_lane(lane_id)
	var turn: String = String(lane["turn"]) if bool(lane["is_connector"]) else ""
	if turn == "" and not plan.is_empty():
		var nxt: Dictionary = net.get_lane(plan[0])
		if bool(nxt["is_connector"]) and float(lane["length"]) - s < 35.0:
			turn = String(nxt["turn"])
	match turn:
		"left":
			return -1
		"right", "uturn":
			return 1
	return 0


# ------------------------------------------------------------------ 操舵

func _pure_pursuit(v: float) -> float:
	if _samples.is_empty():
		return 0.0
	var ld: float = clampf(4.5 + absf(v) * 0.55, 5.0, 14.0)
	var target: Vector3 = _samples[_samples.size() - 1]["p"]
	for smp in _samples:
		if float(smp["d"]) >= ld:
			target = smp["p"]
			break
	var local: Vector3 = vehicle.global_transform.basis.inverse() * (target - vehicle.global_position)
	var dist: float = maxf(Vector2(local.x, local.z).length(), 0.5)
	var alpha: float = atan2(local.x, local.z)
	return atan(2.0 * AIVehicle.WHEELBASE_M * sin(alpha) / dist)


func get_debug_state() -> Dictionary:
	var lane: Dictionary = net.get_lane(lane_id) if lane_id >= 0 else {}
	var route: Array[String] = []
	for p in plan:
		route.append(String(net.get_lane(p).get("name", "")))
	return {
		"state": get_state_name(), "lane": String(lane.get("name", "-")), "s": s, "route": route,
		"target_kmh": target_speed_mps * 3.6 if target_speed_mps < INF else -1.0,
		"leader_gap_m": leader_gap_m if leader_gap_m < INF else -1.0, "leader": leader_id, "reason": last_reason,
		"granted": granted_conn, "lateral_error_m": lateral_error_m, "stuck_sec": stuck_timer, "overtake_offset_m": overtake_offset_m, "overtake_aborts": overtake_aborts,
	}
