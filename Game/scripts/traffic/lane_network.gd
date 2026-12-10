class_name LaneNetwork
extends RefCounted
## 車線ネットワーク（TRAFFIC_SYSTEM.md §2）。TestWorldBuilder の道路区間（直線・カーブ分割区間）から
## 道路中心線を復元し、交差点データ（TrafficNetworkData.junctions）で切断して、左側通行の車線を生成する。
## 交差点内は「進入車線 → 退出車線」の接続車線（右左折・直進）を Bezier 曲線で自動生成し、
## 行き止まりは U ターン用の接続車線で反対車線へつなぐ。

const RESAMPLE_M: float = 0.5
const LANE_SAMPLE_M: float = 3.0
const GRID_CELL_M: float = 24.0
const CONTINUITY_JOIN_M: float = 3.0
const CONFLICT_DIST_M: float = 2.2
const STRAIGHT_MAX_DEG: float = 35.0
const MAX_TURN_DEG: float = 150.0
const CONNECTOR_SPEED_KMH: Dictionary = {"straight": 30.0, "left": 18.0, "right": 15.0, "uturn": 10.0}
const TRAFFIC_ROAD_TYPES: Array[String] = ["arterial", "loop", "curve"]

## lane: { id, name, road_id, points: PackedVector3Array, cum: PackedFloat32Array, length, width, speed_kmh,
##   next: Array[int], prev: Array[int], start_node, end_node, is_connector, turn, junction_id,
##   from_lane, to_lane, stop_at_end, major, piece, dir }
var lanes: Array[Dictionary] = []
## junction: { id, center, radius_m, control, priority_roads, incoming: Array[int], outgoing: Array[int],
##   connectors: Array[int], conflicts: Dictionary(conn_id -> Array[int]), is_dead_end }
var junctions: Dictionary = {}
var _grid: Dictionary = {}
var _pieces: Array[Dictionary] = []


static func build(world_builder: TestWorldBuilder, data: TrafficNetworkData) -> LaneNetwork:
	var net := LaneNetwork.new()
	if world_builder == null:
		return net
	net._build(world_builder, data if data != null else TrafficNetworkData.new())
	return net


func _build(wb: TestWorldBuilder, data: TrafficNetworkData) -> void:
	for j in data.junctions:
		var jd: Dictionary = j
		junctions[String(jd["id"])] = {
			"id": String(jd["id"]), "center": jd.get("center", Vector3.ZERO), "radius_m": float(jd.get("radius_m", 7.0)),
			"control": String(jd.get("control", "priority")), "priority_roads": jd.get("priority_roads", []),
			"incoming": [], "outgoing": [], "connectors": [], "conflicts": {}, "is_dead_end": false,
		}
	var lines: Array[Dictionary] = _collect_road_lines(wb)
	for line in lines:
		_cut_line_into_pieces(line)
	_handle_dead_ends(data.dead_end_trim_m)
	for i in range(_pieces.size()):
		_make_piece_lanes(i)
	_connect_continuity()
	for jid in junctions.keys():
		_build_junction_connectors(String(jid))
	_compute_conflicts()
	_build_grid()


# ------------------------------------------------------------------ 中心線の復元

func _collect_road_lines(wb: TestWorldBuilder) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var curves: Dictionary = {}
	for seg in wb.get_road_segments():
		var rtype: String = String(seg.get("road_type", ""))
		if not TRAFFIC_ROAD_TYPES.has(rtype) or not bool(seg.get("allow_recovery", true)):
			continue
		var name: String = String(seg["name"])
		var c: Vector3 = seg["center"]
		var f: Vector3 = seg["forward"]
		var hl: float = float(seg["length"]) * 0.5
		if rtype == "curve" and name.contains("/"):
			var group: String = name.get_slice("/", 0)
			if not curves.has(group):
				curves[group] = []
			(curves[group] as Array).append(seg)
			continue
		out.append({"road_id": name, "points": PackedVector3Array([c - f * hl, c + f * hl]), "width": float(seg["width"]), "speed_kmh": float(seg.get("speed_limit_kmh", 50))})
	for group in curves.keys():
		var segs: Array = curves[group]
		segs.sort_custom(func(a, b): return int(String(a["name"]).get_slice("_", 1)) < int(String(b["name"]).get_slice("_", 1)))
		var pts := PackedVector3Array()
		for i in range(segs.size()):
			var s: Dictionary = segs[i]
			var c: Vector3 = s["center"]
			var f: Vector3 = s["forward"]
			# 区間長は重なり分 1.12 倍で登録されているため実弦長に戻す
			var half_chord: float = float(s["length"]) / 1.12 * 0.5
			if i == 0:
				pts.append(c - f * half_chord)
			pts.append(c)
			pts.append(c + f * half_chord)
		out.append({"road_id": String(group), "points": pts, "width": float(segs[0]["width"]), "speed_kmh": float(segs[0].get("speed_limit_kmh", 40))})
	return out


func _cut_line_into_pieces(line: Dictionary) -> void:
	var dense: PackedVector3Array = _resample(line["points"], RESAMPLE_M)
	var width: float = float(line["width"])
	var hits: Array[String] = []
	for jid in junctions.keys():
		var j: Dictionary = junctions[jid]
		if _distance_to_polyline(j["center"], dense) <= width * 0.5 + 0.5:
			hits.append(String(jid))
	var run := PackedVector3Array()
	var run_start_tag: String = ""
	var prev_inside: String = ""
	for p in dense:
		var inside: String = ""
		for jid in hits:
			var j: Dictionary = junctions[jid]
			if Vector2(p.x - (j["center"] as Vector3).x, p.z - (j["center"] as Vector3).z).length() < float(j["radius_m"]):
				inside = jid
				break
		if inside == "":
			if run.is_empty():
				run_start_tag = prev_inside
			run.append(p)
		else:
			if not run.is_empty():
				_add_piece(line, run, run_start_tag, inside)
				run = PackedVector3Array()
		prev_inside = inside
	if not run.is_empty():
		_add_piece(line, run, run_start_tag, "")


func _add_piece(line: Dictionary, pts: PackedVector3Array, start_tag: String, end_tag: String) -> void:
	if pts.size() < 2 or _polyline_length(pts) < 2.0:
		return
	_pieces.append({"road_id": line["road_id"], "points": pts, "width": line["width"], "speed_kmh": line["speed_kmh"], "start_tag": start_tag, "end_tag": end_tag})


func _handle_dead_ends(trim_m: float) -> void:
	# 他の区間の端点ともつながらず交差点にも属さない端は行き止まり（U ターン点）にする
	var de_index: int = 0
	for i in range(_pieces.size()):
		for end_is_start in [true, false]:
			var piece: Dictionary = _pieces[i]
			var tag_key: String = "start_tag" if end_is_start else "end_tag"
			if String(piece[tag_key]) != "":
				continue
			var pts: PackedVector3Array = piece["points"]
			var ep: Vector3 = pts[0] if end_is_start else pts[pts.size() - 1]
			var linked: bool = false
			for k in range(_pieces.size()):
				if k == i:
					continue
				var o: PackedVector3Array = _pieces[k]["points"]
				if ep.distance_to(o[0]) < CONTINUITY_JOIN_M or ep.distance_to(o[o.size() - 1]) < CONTINUITY_JOIN_M:
					linked = true
					break
			if linked:
				continue
			var trimmed: PackedVector3Array = _trim(pts, trim_m, end_is_start)
			piece["points"] = trimmed
			var jid: String = "DE%d" % de_index
			de_index += 1
			var center: Vector3 = trimmed[0] if end_is_start else trimmed[trimmed.size() - 1]
			junctions[jid] = {"id": jid, "center": center, "radius_m": 0.0, "control": "dead_end", "priority_roads": [],
				"incoming": [], "outgoing": [], "connectors": [], "conflicts": {}, "is_dead_end": true}
			piece[tag_key] = jid


# ------------------------------------------------------------------ 車線生成

func _make_piece_lanes(piece_idx: int) -> void:
	var piece: Dictionary = _pieces[piece_idx]
	var pts: PackedVector3Array = piece["points"]
	var off: float = float(piece["width"]) * 0.25
	var fwd_pts: PackedVector3Array = _resample(_offset_left(pts, off), LANE_SAMPLE_M)
	var rev := PackedVector3Array()
	for i in range(pts.size() - 1, -1, -1):
		rev.append(pts[i])
	var rev_pts: PackedVector3Array = _resample(_offset_left(rev, off), LANE_SAMPLE_M)
	_add_lane(piece, piece_idx, "F", fwd_pts, String(piece["start_tag"]), String(piece["end_tag"]))
	_add_lane(piece, piece_idx, "R", rev_pts, String(piece["end_tag"]), String(piece["start_tag"]))


func _add_lane(piece: Dictionary, piece_idx: int, dir: String, pts: PackedVector3Array, start_node: String, end_node: String) -> int:
	var id: int = lanes.size()
	var lane: Dictionary = {
		"id": id, "name": "%s:%d%s" % [piece["road_id"], piece_idx, dir], "road_id": piece["road_id"],
		"points": pts, "cum": _cumulative(pts), "width": float(piece["width"]) * 0.5,
		"speed_kmh": float(piece["speed_kmh"]), "next": [], "prev": [], "start_node": start_node, "end_node": end_node,
		"is_connector": false, "turn": "", "junction_id": "", "from_lane": -1, "to_lane": -1,
		"stop_at_end": false, "major": true, "piece": piece_idx, "dir": dir,
	}
	lane["length"] = (lane["cum"] as PackedFloat32Array)[pts.size() - 1]
	lanes.append(lane)
	if end_node != "" and junctions.has(end_node):
		(junctions[end_node]["incoming"] as Array).append(id)
	if start_node != "" and junctions.has(start_node):
		(junctions[start_node]["outgoing"] as Array).append(id)
	return id


func _connect_continuity() -> void:
	for a in lanes:
		if a["is_connector"] or String(a["end_node"]) != "":
			continue
		var ap: PackedVector3Array = a["points"]
		var a_end: Vector3 = ap[ap.size() - 1]
		var a_dir: Vector3 = (ap[ap.size() - 1] - ap[ap.size() - 2]).normalized()
		for b in lanes:
			if b["id"] == a["id"] or b["is_connector"] or String(b["start_node"]) != "" or int(b["piece"]) == int(a["piece"]):
				continue
			var bp: PackedVector3Array = b["points"]
			if a_end.distance_to(bp[0]) < CONTINUITY_JOIN_M and a_dir.dot((bp[1] - bp[0]).normalized()) > 0.7:
				(a["next"] as Array).append(b["id"])
				(b["prev"] as Array).append(a["id"])


func _build_junction_connectors(jid: String) -> void:
	var j: Dictionary = junctions[jid]
	var control: String = String(j["control"])
	for in_id in j["incoming"]:
		var lin: Dictionary = lanes[in_id]
		var lp: PackedVector3Array = lin["points"]
		var p0: Vector3 = lp[lp.size() - 1]
		var d0: Vector3 = (lp[lp.size() - 1] - lp[lp.size() - 2]).normalized()
		var major: bool = control == "priority" and (j["priority_roads"] as Array).has(lin["road_id"])
		lin["major"] = major
		lin["stop_at_end"] = control == "all_way_stop" or (control == "priority" and not major)
		for out_id in j["outgoing"]:
			var lout: Dictionary = lanes[out_id]
			var same_piece: bool = int(lout["piece"]) == int(lin["piece"])
			if same_piece and not bool(j["is_dead_end"]):
				continue
			var op: PackedVector3Array = lout["points"]
			var p3: Vector3 = op[0]
			var d3: Vector3 = (op[1] - op[0]).normalized()
			var ang: float = rad_to_deg(atan2(d0.cross(d3).y, d0.dot(d3)))
			var turn: String = "straight"
			if bool(j["is_dead_end"]):
				turn = "uturn"
			elif absf(ang) > MAX_TURN_DEG:
				continue
			elif ang > STRAIGHT_MAX_DEG:
				turn = "left"
			elif ang < -STRAIGHT_MAX_DEG:
				turn = "right"
			var k: float = 7.0 if turn == "uturn" else maxf(p0.distance_to(p3) * 0.45, 2.0)
			var pts := PackedVector3Array()
			for i in range(13):
				var t: float = float(i) / 12.0
				pts.append(_bezier(p0, p0 + d0 * k, p3 - d3 * k, p3, t))
			var conn: Dictionary = {
				"id": lanes.size(), "name": "%s:%s>%s" % [jid, lin["name"], lout["name"]], "road_id": jid,
				"points": pts, "cum": _cumulative(pts), "width": float(lin["width"]),
				"speed_kmh": minf(float(CONNECTOR_SPEED_KMH[turn]), float(lin["speed_kmh"])),
				"next": [out_id], "prev": [in_id], "start_node": jid, "end_node": jid, "is_connector": true,
				"turn": turn, "junction_id": jid, "from_lane": in_id, "to_lane": out_id,
				"stop_at_end": false, "major": major, "piece": -1, "dir": "",
			}
			conn["length"] = (conn["cum"] as PackedFloat32Array)[pts.size() - 1]
			lanes.append(conn)
			(lin["next"] as Array).append(conn["id"])
			(j["connectors"] as Array).append(conn["id"])


func _compute_conflicts() -> void:
	for jid in junctions.keys():
		var j: Dictionary = junctions[jid]
		var conns: Array = j["connectors"]
		var table: Dictionary = {}
		for a in conns:
			table[a] = []
		for ia in range(conns.size()):
			for ib in range(ia + 1, conns.size()):
				var a: Dictionary = lanes[conns[ia]]
				var b: Dictionary = lanes[conns[ib]]
				if int(a["from_lane"]) == int(b["from_lane"]):
					continue
				var conflict: bool = int(a["to_lane"]) == int(b["to_lane"]) or _polylines_close(a["points"], b["points"], CONFLICT_DIST_M)
				if conflict:
					(table[conns[ia]] as Array).append(conns[ib])
					(table[conns[ib]] as Array).append(conns[ia])
		j["conflicts"] = table


func _build_grid() -> void:
	_grid.clear()
	for lane in lanes:
		var pts: PackedVector3Array = lane["points"]
		for p in pts:
			var c := Vector2i(floori(p.x / GRID_CELL_M), floori(p.z / GRID_CELL_M))
			if not _grid.has(c):
				_grid[c] = {}
			(_grid[c] as Dictionary)[lane["id"]] = true


# ------------------------------------------------------------------ 照会

func get_lane(id: int) -> Dictionary:
	return lanes[id] if id >= 0 and id < lanes.size() else {}


func get_lane_count(include_connectors: bool = true) -> int:
	if include_connectors:
		return lanes.size()
	var n: int = 0
	for l in lanes:
		if not l["is_connector"]:
			n += 1
	return n


func get_junction(jid: String) -> Dictionary:
	return junctions.get(jid, {})


func position_at(lane_id: int, s: float) -> Vector3:
	var lane: Dictionary = lanes[lane_id]
	var pts: PackedVector3Array = lane["points"]
	var cum: PackedFloat32Array = lane["cum"]
	var sc: float = clampf(s, 0.0, float(lane["length"]))
	var i: int = _segment_index(cum, sc)
	var seg_len: float = maxf(cum[i + 1] - cum[i], 0.0001)
	return pts[i].lerp(pts[i + 1], (sc - cum[i]) / seg_len)


func tangent_at(lane_id: int, s: float) -> Vector3:
	var lane: Dictionary = lanes[lane_id]
	var pts: PackedVector3Array = lane["points"]
	var cum: PackedFloat32Array = lane["cum"]
	var i: int = _segment_index(cum, clampf(s, 0.0, float(lane["length"])))
	var t: Vector3 = pts[i + 1] - pts[i]
	t.y = 0.0
	return t.normalized() if t.length_squared() > 0.000001 else Vector3.FORWARD


## 車線上の最近点の弧長 s（hint_s があればその周辺だけを探す）。
func project(lane_id: int, pos: Vector3, hint_s: float = -1.0) -> float:
	var lane: Dictionary = lanes[lane_id]
	var pts: PackedVector3Array = lane["points"]
	var cum: PackedFloat32Array = lane["cum"]
	var i0: int = 0
	var i1: int = pts.size() - 2
	if hint_s >= 0.0:
		var hi: int = _segment_index(cum, clampf(hint_s, 0.0, float(lane["length"])))
		i0 = maxi(hi - 4, 0)
		i1 = mini(hi + 6, pts.size() - 2)
	var best_s: float = 0.0
	var best_d: float = INF
	for i in range(i0, i1 + 1):
		var a: Vector3 = pts[i]
		var b: Vector3 = pts[i + 1]
		var ab := Vector2(b.x - a.x, b.z - a.z)
		var ap := Vector2(pos.x - a.x, pos.z - a.z)
		var l2: float = maxf(ab.length_squared(), 0.000001)
		var t: float = clampf(ap.dot(ab) / l2, 0.0, 1.0)
		var d: float = (ap - ab * t).length_squared()
		if d < best_d:
			best_d = d
			best_s = cum[i] + (cum[i + 1] - cum[i]) * t
	return best_s


## 位置に最も近い車線（進行方向 heading が与えられれば向きの合う車線を優先）。
func find_nearest_lane(pos: Vector3, heading: Vector3 = Vector3.ZERO, max_dist_m: float = 8.0, include_connectors: bool = false) -> Dictionary:
	var best: Dictionary = {}
	var best_score: float = INF
	var c := Vector2i(floori(pos.x / GRID_CELL_M), floori(pos.z / GRID_CELL_M))
	for dx in [-1, 0, 1]:
		for dz in [-1, 0, 1]:
			var cell: Dictionary = _grid.get(Vector2i(c.x + dx, c.y + dz), {})
			for lid in cell.keys():
				var lane: Dictionary = lanes[lid]
				if lane["is_connector"] and not include_connectors:
					continue
				var s: float = project(lid, pos)
				var p: Vector3 = position_at(lid, s)
				var d: float = Vector2(p.x - pos.x, p.z - pos.z).length()
				if d > max_dist_m:
					continue
				var score: float = d
				if heading.length_squared() > 0.0001:
					var align: float = tangent_at(lid, s).dot(Vector3(heading.x, 0.0, heading.z).normalized())
					score += (1.0 - align) * 6.0
				if score < best_score:
					best_score = score
					best = {"lane_id": lid, "s": s, "distance_m": d, "position": p}
	return best


func get_lane_ids_near(pos: Vector3, radius_m: float) -> Array[int]:
	var out: Array[int] = []
	var seen: Dictionary = {}
	var r: int = int(ceil(radius_m / GRID_CELL_M))
	var c := Vector2i(floori(pos.x / GRID_CELL_M), floori(pos.z / GRID_CELL_M))
	for dx in range(-r, r + 1):
		for dz in range(-r, r + 1):
			var cell: Dictionary = _grid.get(Vector2i(c.x + dx, c.y + dz), {})
			for lid in cell.keys():
				if not seen.has(lid):
					seen[lid] = true
					out.append(int(lid))
	return out


func connectors_conflict(a_id: int, b_id: int) -> bool:
	if a_id == b_id:
		return false
	var a: Dictionary = lanes[a_id]
	var j: Dictionary = junctions.get(String(a["junction_id"]), {})
	if j.is_empty():
		return false
	return ((j["conflicts"] as Dictionary).get(a_id, []) as Array).has(b_id)


func get_spawnable_lanes(min_length_m: float = 24.0) -> Array[int]:
	var out: Array[int] = []
	for l in lanes:
		if not l["is_connector"] and float(l["length"]) >= min_length_m:
			out.append(int(l["id"]))
	return out


## 最大曲率に基づく安全速度 [m/s]（横加速度 a_lat 上限）。from_s から ahead_m 先までを調べる。
func curve_speed_limit_mps(lane_id: int, from_s: float, a_lat_mps2: float = 2.6) -> float:
	var lane: Dictionary = lanes[lane_id]
	var pts: PackedVector3Array = lane["points"]
	if pts.size() < 3:
		return INF
	var cum: PackedFloat32Array = lane["cum"]
	var i0: int = _segment_index(cum, clampf(from_s, 0.0, float(lane["length"])))
	var vmin: float = INF
	for i in range(maxi(i0, 1), pts.size() - 1):
		var a: Vector3 = pts[i - 1]
		var b: Vector3 = pts[i]
		var c: Vector3 = pts[i + 1]
		var r: float = _circumradius(a, b, c)
		if r < INF:
			vmin = minf(vmin, sqrt(a_lat_mps2 * r))
	return vmin


func get_stats() -> Dictionary:
	var conn: int = 0
	var stop_lanes: int = 0
	for l in lanes:
		if l["is_connector"]:
			conn += 1
		if l["stop_at_end"]:
			stop_lanes += 1
	var de: int = 0
	for jid in junctions.keys():
		if junctions[jid]["is_dead_end"]:
			de += 1
	return {"lanes": lanes.size() - conn, "connectors": conn, "junctions": junctions.size() - de, "dead_ends": de, "stop_lines": stop_lanes, "pieces": _pieces.size()}


# ------------------------------------------------------------------ 幾何ユーティリティ

static func _cumulative(pts: PackedVector3Array) -> PackedFloat32Array:
	var cum := PackedFloat32Array()
	cum.resize(pts.size())
	var acc: float = 0.0
	for i in range(pts.size()):
		if i > 0:
			acc += pts[i].distance_to(pts[i - 1])
		cum[i] = acc
	return cum


static func _segment_index(cum: PackedFloat32Array, s: float) -> int:
	var lo: int = 0
	var hi: int = cum.size() - 2
	while lo < hi:
		var mid: int = (lo + hi + 1) >> 1
		if cum[mid] <= s:
			lo = mid
		else:
			hi = mid - 1
	return clampi(lo, 0, maxi(cum.size() - 2, 0))


static func _polyline_length(pts: PackedVector3Array) -> float:
	var l: float = 0.0
	for i in range(1, pts.size()):
		l += pts[i].distance_to(pts[i - 1])
	return l


static func _resample(pts: PackedVector3Array, step: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	if pts.size() < 2:
		return pts
	var total: float = _polyline_length(pts)
	var n: int = maxi(int(ceil(total / step)), 1)
	var cum: PackedFloat32Array = _cumulative(pts)
	for k in range(n + 1):
		var s: float = total * float(k) / float(n)
		var i: int = _segment_index(cum, s)
		var seg: float = maxf(cum[i + 1] - cum[i], 0.000001)
		out.append(pts[i].lerp(pts[i + 1], clampf((s - cum[i]) / seg, 0.0, 1.0)))
	return out


static func _offset_left(pts: PackedVector3Array, off: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in range(pts.size()):
		var a: Vector3 = pts[maxi(i - 1, 0)]
		var b: Vector3 = pts[mini(i + 1, pts.size() - 1)]
		var t: Vector3 = b - a
		t.y = 0.0
		t = t.normalized() if t.length_squared() > 0.000001 else Vector3.FORWARD
		var left: Vector3 = Vector3.UP.cross(t).normalized()
		out.append(pts[i] + left * off)
	return out


static func _trim(pts: PackedVector3Array, trim_m: float, at_start: bool) -> PackedVector3Array:
	var total: float = _polyline_length(pts)
	if total <= trim_m + 4.0:
		return pts
	var dense: PackedVector3Array = _resample(pts, 1.0)
	var cum: PackedFloat32Array = _cumulative(dense)
	var out := PackedVector3Array()
	for i in range(dense.size()):
		if at_start and cum[i] < trim_m:
			continue
		if not at_start and cum[i] > total - trim_m:
			continue
		out.append(dense[i])
	return out


static func _distance_to_polyline(p: Vector3, pts: PackedVector3Array) -> float:
	var best: float = INF
	for i in range(pts.size() - 1):
		var a := Vector2(pts[i].x, pts[i].z)
		var b := Vector2(pts[i + 1].x, pts[i + 1].z)
		var q := Vector2(p.x, p.z)
		var ab: Vector2 = b - a
		var t: float = clampf((q - a).dot(ab) / maxf(ab.length_squared(), 0.000001), 0.0, 1.0)
		best = minf(best, (q - (a + ab * t)).length())
	return best


static func _polylines_close(a: PackedVector3Array, b: PackedVector3Array, dist: float) -> bool:
	for p in a:
		if _distance_to_polyline(p, b) < dist:
			return true
	return false


static func _bezier(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var u: float = 1.0 - t
	return p0 * (u * u * u) + p1 * (3.0 * u * u * t) + p2 * (3.0 * u * t * t) + p3 * (t * t * t)


static func _circumradius(a: Vector3, b: Vector3, c: Vector3) -> float:
	var A := Vector2(a.x, a.z)
	var B := Vector2(b.x, b.z)
	var C := Vector2(c.x, c.z)
	var ab: float = A.distance_to(B)
	var bc: float = B.distance_to(C)
	var ca: float = C.distance_to(A)
	var cross: float = absf((B - A).cross(C - A))
	if cross < 0.0001:
		return INF
	return ab * bc * ca / (2.0 * cross)
