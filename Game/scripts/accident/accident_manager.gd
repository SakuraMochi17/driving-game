class_name AccidentManager
extends Node
## 共通事故判定の中枢（DAMAGE_SYSTEM.md §1）。
## - AccidentDetector（剛体車両）からの衝突窓を統合し、同じ衝突の双方の報告を 1 件の AccidentEvent にまとめる
## - 閾値（誤検知防止）・ペア単位クールダウン（同一事故の二重計上防止）・二次衝突の分離
## - 人（プレイヤー徒歩・歩行者 NPC）と車両の接触は、車体箱とカプセルの近接判定で検出する
##   （CharacterBody3D は運動学的で剛体を押し返すため、接触前に検出して双方へ物理反応を与える）
## - 車両損傷（VehicleDamageController）・乗車中の人体損傷・歩行者の負傷へ配信する

signal accident_occurred(event: AccidentEvent)

## 車両同士・固定物: 接近速度 2.8 m/s 以上かつ（力積 1,800 N·s 以上 または Δv 2.2 m/s 以上）
const VEHICLE_MIN_CLOSING_MPS: float = 2.8
const VEHICLE_MIN_IMPULSE_NS: float = 1800.0
const VEHICLE_MIN_DELTA_V_MPS: float = 2.2
const PAIR_COOLDOWN_SEC: float = 0.40
const SECONDARY_NORMAL_DOT: float = 0.3
const SECONDARY_MIN_CLOSING_MPS: float = 4.0
## 人と車両: 接近速度 2.5 m/s 以上で負傷（DAMAGE_SYSTEM §2.4 B）
const HUMAN_HIT_MIN_CLOSING_MPS: float = 2.5
const HUMAN_PUSH_MIN_CLOSING_MPS: float = 0.4
const HUMAN_PAIR_COOLDOWN_SEC: float = 0.8
const HUMAN_COLLISION_EXCEPTION_SEC: float = 0.8
const HUMAN_MASS_KG: float = 70.0
const LOG_CAPACITY: int = 64
const VEHICLE_GRID_CELL_M: float = 12.0

## 乗車中プレイヤーの負傷処理（event, participant）-> int（与えたダメージ）
var mounted_injury_handler: Callable
## 時刻取得（ゲーム内経過秒）
var game_time_provider: Callable

var _vehicles: Dictionary = {}      # id -> info
var _humans: Dictionary = {}        # id -> info
var _pending: Array[Dictionary] = []
var _pair_last: Dictionary = {}     # pair_key -> {frame, normal, closing}（クールダウン等はすべて物理フレーム＝シミュレーション時間で数える）
var _human_pair_last: Dictionary = {}
var _exceptions: Array[Dictionary] = []
var _log: Array[Dictionary] = []
var _events_by_kind: Dictionary = {}
var _total_events: int = 0
var _rejected_minor: int = 0
var _resting_windows: int = 0
## 事故にしなかった接触（閾値未満）をペア単位で集約する（ログ肥大防止と原因調査用）。
## pair_key -> {a, a_cat, b, b_cat, b_kind, reports, frames_contact, streak_frames, max_streak_frames,
##              first_frame, last_frame, max_closing, max_impulse, max_dv, last_point, last_normal, class}
var _minor_contacts: Dictionary = {}
const MINOR_STREAK_GAP_FRAMES: int = 6
const MINOR_TABLE_CAPACITY: int = 256
var _vehicle_grid := SpatialHash2D.new(VEHICLE_GRID_CELL_M)
var _last_event: AccidentEvent


func _ready() -> void:
	process_physics_priority = 10


# ---------------------------------------------------------------- 登録

func register_vehicle(id: String, body: RigidBody3D, category: String, damage_controller: Node = null, half_extents: Vector3 = Vector3(0.85, 0.49, 1.85), center_offset: Vector3 = Vector3(0.0, 0.67, 0.0)) -> AccidentDetector:
	if body == null:
		return null
	var det: AccidentDetector = AccidentDetector.find_on(body)
	if det == null:
		det = AccidentDetector.new()
		det.name = "AccidentDetector"
		body.add_child(det)
	det.setup(body, id, category, self)
	_vehicles[id] = {
		"id": id, "body": body, "category": category, "detector": det,
		"damage_controller": damage_controller, "half": half_extents, "center": center_offset,
	}
	return det


func unregister_vehicle(id: String) -> void:
	_vehicles.erase(id)


func register_human(id: String, node: CharacterBody3D, health: HumanHealth, category: String, on_hit: Callable, is_active: Callable, on_push: Callable = Callable()) -> void:
	_humans[id] = {
		"id": id, "node": node, "health": health, "category": category,
		"on_hit": on_hit, "is_active": is_active, "on_push": on_push, "radius": 0.32,
	}


func unregister_human(id: String) -> void:
	_humans.erase(id)


func get_vehicle_info(id: String) -> Dictionary:
	return _vehicles.get(id, {})


func get_vehicle_id_for_body(body: Object) -> String:
	for id in _vehicles.keys():
		if (_vehicles[id] as Dictionary).get("body") == body:
			return String(id)
	return ""


func suppress_vehicle(id: String, seconds: float) -> void:
	var info: Dictionary = _vehicles.get(id, {})
	var det: AccidentDetector = info.get("detector") as AccidentDetector
	if det != null:
		det.suppress(seconds)


func suppress_all(seconds: float) -> void:
	for id in _vehicles.keys():
		suppress_vehicle(String(id), seconds)


# ---------------------------------------------------------------- 報告受付

func submit_collision_report(report: Dictionary) -> void:
	_pending.append(report)


func submit_special_report(report: Dictionary) -> void:
	var kind: String = String(report.get("kind", ""))
	var info: Dictionary = _vehicles.get(String(report.get("participant_id", "")), {})
	if info.is_empty():
		return
	var ev := AccidentEvent.new()
	ev.event_id = AccidentEvent.make_id()
	_stamp(ev)
	var body: RigidBody3D = info["body"]
	var p: Dictionary = _vehicle_participant(info, report.get("pre_velocity", Vector3.ZERO), report.get("post_velocity", Vector3.ZERO), Vector3.UP, report.get("contact_point_world", body.global_position), 0.0)
	if kind == "rollover":
		ev.kind = AccidentEvent.Kind.VEHICLE_ROLLOVER
		var speed: float = float(report.get("speed_mps", 0.0))
		p["v_eff_mps"] = speed
		p["region"] = "underbody"
		p["rollover_speed_mps"] = speed
		ev.delta_v_mps = speed
	else:
		ev.kind = AccidentEvent.Kind.VEHICLE_LANDING
		var dv: float = float(report.get("delta_v_mps", 0.0))
		p["delta_v_mps"] = dv
		p["v_eff_mps"] = dv
		p["region"] = "underbody"
		ev.delta_v_mps = dv
		ev.closing_speed_mps = float(report.get("fall_speed_mps", 0.0))
	ev.contact_point_world = report.get("contact_point_world", body.global_position)
	ev.contact_normal_world = Vector3.UP
	ev.participants.append(p)
	_finish_event(ev)


## 人（プレイヤー徒歩・歩行者 NPC）の転落。damage は呼び出し側の HumanHealth へは適用しない（ここで適用する）。
func report_fall(human_id: String, fall_speed_mps: float) -> AccidentEvent:
	var info: Dictionary = _humans.get(human_id, {})
	var dmg: int = HumanHealth.compute_fall_damage(fall_speed_mps)
	if info.is_empty() or dmg <= 0:
		return null
	var node: CharacterBody3D = info["node"]
	var ev := AccidentEvent.new()
	ev.event_id = AccidentEvent.make_id()
	_stamp(ev)
	ev.kind = AccidentEvent.Kind.PLAYER_FALL if String(info["category"]) == "player" else AccidentEvent.Kind.NPC_FALL
	ev.contact_point_world = node.global_position
	ev.contact_normal_world = Vector3.UP
	ev.delta_v_mps = fall_speed_mps
	var p: Dictionary = {"id": human_id, "category": info["category"], "node": node, "mass_kg": HUMAN_MASS_KG, "delta_v_mps": fall_speed_mps, "v_eff_mps": fall_speed_mps, "region": "body"}
	var health: HumanHealth = info["health"]
	if health != null:
		p["human_damage"] = health.apply_damage(dmg, {"reason": "fall", "event_id": ev.event_id, "fall_speed_mps": fall_speed_mps})
	ev.participants.append(p)
	_finish_event(ev)
	return ev


# ---------------------------------------------------------------- 毎物理フレーム

func _physics_process(delta: float) -> void:
	_expire_exceptions()
	if Engine.get_physics_frames() % 600 == 0:
		_prune_pair_history()
	if not _pending.is_empty():
		_process_pending()
	_check_human_contacts(delta)


func _process_pending() -> void:
	var frame: int = Engine.get_physics_frames()
	var groups: Dictionary = {}
	var keep: Array[Dictionary] = []
	for r in _pending:
		var det: AccidentDetector = r["detector"]
		var other_det: AccidentDetector = r.get("other_detector") as AccidentDetector
		var a_id: int = det.get_instance_id() if det != null else 0
		var b_id: int = other_det.get_instance_id() if other_det != null else int(r["collider_id"])
		var key: String = "%d_%d" % [mini(a_id, b_id), maxi(a_id, b_id)]
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append(r)
	for key in groups.keys():
		var reps: Array = groups[key]
		var r0: Dictionary = reps[0]
		var other_det: AccidentDetector = r0.get("other_detector") as AccidentDetector
		# 相手にも検出器があり報告が未着なら 1 フレームだけ待つ
		if reps.size() == 1 and other_det != null and is_instance_valid(other_det) and frame - int(r0["end_frame"]) < 1:
			keep.append(r0)
			continue
		_build_collision_event(reps)
	_pending = keep


func _build_collision_event(reps: Array) -> void:
	var primary: Dictionary = reps[0]
	# 主報告はより大きな接近速度を持つ側
	for r in reps:
		if float(r["closing_speed_mps"]) > float(primary["closing_speed_mps"]):
			primary = r
	var closing: float = 0.0
	var dv_max: float = 0.0
	var imp_max: float = 0.0
	for r in reps:
		closing = maxf(closing, float(r["closing_speed_mps"]))
		dv_max = maxf(dv_max, float(r["delta_v_mps"]))
		imp_max = maxf(imp_max, float(r["impulse_ns"]))
	# 誤検知防止（フィルタ 3: 有効衝突エネルギーのデッドゾーン）
	if closing < VEHICLE_MIN_CLOSING_MPS or (imp_max < VEHICLE_MIN_IMPULSE_NS and dv_max < VEHICLE_MIN_DELTA_V_MPS):
		_rejected_minor += 1
		_record_minor_contact(primary, closing, imp_max, dv_max)
		return
	var det: AccidentDetector = primary["detector"]
	var other_det: AccidentDetector = primary.get("other_detector") as AccidentDetector
	var pair_key: String = _pair_key(det.participant_id, other_det.participant_id if other_det != null else "static_%d" % int(primary["collider_id"]))
	var normal: Vector3 = primary["normal_world"]
	# フィルタ 4: 同一ペアの連続フレーム重複を防止（別方向・再接近の強い衝突は二次衝突として許可）
	if _pair_last.has(pair_key):
		var last: Dictionary = _pair_last[pair_key]
		var within: bool = Engine.get_physics_frames() - int(last["frame"]) < int(PAIR_COOLDOWN_SEC * Engine.physics_ticks_per_second)
		if within:
			var same_dir: bool = (last["normal"] as Vector3).dot(normal) >= SECONDARY_NORMAL_DOT
			if same_dir and closing < SECONDARY_MIN_CLOSING_MPS:
				return
			if same_dir and Engine.get_physics_frames() - int(last["frame"]) < 6:
				return
	_pair_last[pair_key] = {"frame": Engine.get_physics_frames(), "normal": normal, "closing": closing}

	var ev := AccidentEvent.new()
	ev.event_id = AccidentEvent.make_id()
	_stamp(ev)
	ev.kind = AccidentEvent.Kind.VEHICLE_COLLISION
	ev.contact_point_world = primary["contact_point_world"]
	ev.contact_normal_world = normal
	ev.closing_speed_mps = closing
	ev.delta_v_mps = dv_max
	ev.impulse_ns = imp_max
	var seen: Dictionary = {}
	for r in reps:
		var rid: String = String(r["participant_id"])
		if seen.has(rid):
			continue
		seen[rid] = true
		var info: Dictionary = _vehicles.get(rid, {})
		if info.is_empty():
			continue
		var p: Dictionary = _vehicle_participant(info, r["pre_velocity"], r["post_velocity"], r["normal_world"], r["contact_point_world"], float(r["impulse_ns"]))
		p["delta_v_mps"] = float(r["delta_v_mps"])
		p["closing_speed_mps"] = float(r["closing_speed_mps"])
		p["v_eff_mps"] = _v_eff(float(r["delta_v_mps"]), float(r["closing_speed_mps"]), float(r["impulse_ns"]), float(r["mass_kg"]))
		ev.participants.append(p)
	# 相手側の報告が無い車両（例: 相手の窓が閾値未満で閉じた）も関与者として記録する
	if other_det != null and is_instance_valid(other_det) and not seen.has(other_det.participant_id):
		var oinfo: Dictionary = _vehicles.get(other_det.participant_id, {})
		if not oinfo.is_empty():
			var opre: Vector3 = primary["other_pre_velocity"]
			var opost: Vector3 = (oinfo["body"] as RigidBody3D).linear_velocity
			var op: Dictionary = _vehicle_participant(oinfo, opre, opost, -normal, primary["contact_point_world"], float(primary["impulse_ns"]))
			op["delta_v_mps"] = (opost - opre).length()
			op["closing_speed_mps"] = closing
			op["v_eff_mps"] = _v_eff(op["delta_v_mps"], closing, float(primary["impulse_ns"]), other_det.get_mass_kg())
			ev.participants.append(op)
	if other_det == null:
		var col: Object = primary["collider"]
		var cname: String = (col as Node).name if col is Node else "Static"
		ev.collider_category = "static"
		ev.participants.append({"id": cname, "category": "static", "node": col, "mass_kg": 0.0, "region": ""})
	else:
		ev.collider_category = other_det.category
	# 主原因: 相手方向の接近速度成分が大きい車両
	var best: float = -INF
	for p in ev.participants:
		if not String(p.get("category", "")).ends_with("vehicle"):
			continue
		var toward: float = (p.get("pre_velocity", Vector3.ZERO) as Vector3).dot(-(p.get("normal_world", Vector3.ZERO) as Vector3))
		if toward > best:
			best = toward
			ev.caused_by_vehicle_id = String(p["id"])
	_finish_event(ev)


func _vehicle_participant(info: Dictionary, pre_v: Vector3, post_v: Vector3, normal_world: Vector3, point_world: Vector3, impulse: float) -> Dictionary:
	var body: RigidBody3D = info["body"]
	var inv: Transform3D = body.global_transform.affine_inverse()
	var local_point: Vector3 = inv * point_world
	var local_dir: Vector3 = (body.global_transform.basis.inverse() * (-normal_world)).normalized() if normal_world != Vector3.ZERO else Vector3.ZERO
	return {
		"id": info["id"],
		"category": info["category"],
		"node": body,
		"mass_kg": maxf(body.mass, 1.0),
		"pre_velocity": pre_v,
		"post_velocity": post_v,
		"normal_world": normal_world,
		"impulse_ns": impulse,
		"impact_direction_local": local_dir,
		"contact_point_local": local_point,
		"region": VehicleDamageState.classify_region(local_point, local_dir, "collision"),
		"is_player_mounted": false,
	}


static func _v_eff(dv: float, closing: float, impulse: float, mass: float) -> float:
	return maxf(dv, maxf(0.7 * closing, impulse / maxf(mass, 1.0)))


func _finish_event(ev: AccidentEvent) -> void:
	var max_v: float = 0.0
	for p in ev.participants:
		var pid: String = String(p.get("id", ""))
		ev.involved_ids.append(pid)
		var cat: String = String(p.get("category", ""))
		if cat.ends_with("vehicle"):
			ev.involved_vehicle_ids.append(pid)
		if cat == "player_vehicle":
			ev.owned_vehicle_involved = true
		if cat == "player":
			ev.player_involved = true
		max_v = maxf(max_v, float(p.get("v_eff_mps", 0.0)))
	ev.severity = max_v / 15.0
	ev.severity_label = AccidentEvent.classify_severity(max_v)
	# 車両損傷・乗車中の人体損傷を配信
	for p in ev.participants:
		var info: Dictionary = _vehicles.get(String(p.get("id", "")), {})
		if info.is_empty():
			continue
		var dc: Node = info.get("damage_controller")
		if dc != null and is_instance_valid(dc) and dc.has_method("apply_accident"):
			p["damage_applied"] = dc.call("apply_accident", ev, p)
		if String(info["category"]) == "player_vehicle" and mounted_injury_handler.is_valid():
			var hd: int = int(mounted_injury_handler.call(ev, p))
			if hd >= 0 and bool(p.get("is_player_mounted", false)):
				ev.player_involved = true
				p["human_damage"] = hd
	_total_events += 1
	var kname: String = ev.get_kind_name()
	_events_by_kind[kname] = int(_events_by_kind.get(kname, 0)) + 1
	_log.append(ev.to_log_dictionary())
	if _log.size() > LOG_CAPACITY:
		_log.pop_front()
	_last_event = ev
	accident_occurred.emit(ev)


func _stamp(ev: AccidentEvent) -> void:
	ev.ticks_msec = Time.get_ticks_msec()
	ev.physics_frame = Engine.get_physics_frames()
	if game_time_provider.is_valid():
		ev.game_time_sec = float(game_time_provider.call())


static func _pair_key(a: String, b: String) -> String:
	return (a + "|" + b) if a < b else (b + "|" + a)


## 閾値未満の接触をペア単位で集約する。分類は路面（上向き法線）・壁/段差（固定物の側面）・車両同士。
func _record_minor_contact(r: Dictionary, closing: float, impulse: float, dv: float) -> void:
	var det: AccidentDetector = r["detector"]
	var other_det: AccidentDetector = r.get("other_detector") as AccidentDetector
	var col: Object = r.get("collider")
	var b_id: String
	var b_cat: String
	if other_det != null and is_instance_valid(other_det):
		b_id = other_det.participant_id
		b_cat = other_det.category
	else:
		b_id = (col as Node).name if col is Node and is_instance_valid(col) else "static_%d" % int(r["collider_id"])
		b_cat = "static"
	var key: String = _pair_key(det.participant_id, b_id)
	var frame: int = int(r["end_frame"])
	var normal: Vector3 = r["normal_world"]
	var e: Dictionary = _minor_contacts.get(key, {})
	if e.is_empty():
		if _minor_contacts.size() >= MINOR_TABLE_CAPACITY:
			_evict_oldest_minor()
		e = {"a": det.participant_id, "a_cat": det.category, "b": b_id, "b_cat": b_cat,
			"b_kind": col.get_class() if col != null and is_instance_valid(col) else "",
			"reports": 0, "frames_contact": 0, "streak_frames": 0, "max_streak_frames": 0,
			"first_frame": int(r["frame"]), "last_frame": -100000, "max_closing": 0.0, "max_impulse": 0.0, "max_dv": 0.0}
		_minor_contacts[key] = e
	var span: int = maxi(frame - int(r["frame"]) + 1, 1)
	if int(r["frame"]) - int(e["last_frame"]) <= MINOR_STREAK_GAP_FRAMES:
		e["streak_frames"] = int(e["streak_frames"]) + (frame - int(e["last_frame"]))
	else:
		e["streak_frames"] = span
	e["max_streak_frames"] = maxi(int(e["max_streak_frames"]), int(e["streak_frames"]))
	e["reports"] = int(e["reports"]) + 1
	e["frames_contact"] = int(e["frames_contact"]) + span
	e["last_frame"] = frame
	e["max_closing"] = maxf(float(e["max_closing"]), closing)
	e["max_impulse"] = maxf(float(e["max_impulse"]), impulse)
	e["max_dv"] = maxf(float(e["max_dv"]), dv)
	e["last_point"] = r["contact_point_world"]
	e["last_normal"] = normal
	e["rel_speed"] = ((r["pre_velocity"] as Vector3) - (r["other_pre_velocity"] as Vector3)).length()
	e["self_speed"] = (r["post_velocity"] as Vector3).length()
	e["class"] = classify_minor_contact(b_cat, normal)


## AccidentDetector が集約した静止継続接触の要約（窓ごとの報告の代わり）。事故判定には使わない。
func note_resting_contact(summary: Dictionary) -> void:
	var det: AccidentDetector = summary["detector"]
	var other_det: AccidentDetector = summary.get("other_detector") as AccidentDetector
	var col: Object = summary.get("collider")
	var b_id: String
	var b_cat: String
	if other_det != null and is_instance_valid(other_det):
		b_id = other_det.participant_id
		b_cat = other_det.category
	else:
		b_id = (col as Node).name if col is Node and is_instance_valid(col) else "static_%d" % int(summary["collider_id"])
		b_cat = "static"
	var key: String = _pair_key(det.participant_id, b_id)
	var e: Dictionary = _minor_contacts.get(key, {})
	if e.is_empty():
		if _minor_contacts.size() >= MINOR_TABLE_CAPACITY:
			_evict_oldest_minor()
		e = {"a": det.participant_id, "a_cat": det.category, "b": b_id, "b_cat": b_cat,
			"b_kind": col.get_class() if col != null and is_instance_valid(col) else "",
			"reports": 0, "frames_contact": 0, "streak_frames": 0, "max_streak_frames": 0,
			"first_frame": int(summary["since_frame"]), "last_frame": -100000, "max_closing": 0.0, "max_impulse": 0.0, "max_dv": 0.0}
		_minor_contacts[key] = e
	var windows: int = int(summary["windows"])
	var frames: int = int(summary["frames"])
	_resting_windows += windows
	e["resting_windows"] = int(e.get("resting_windows", 0)) + windows
	e["frames_contact"] = int(e["frames_contact"]) + frames
	e["streak_frames"] = int(e["streak_frames"]) + frames
	e["max_streak_frames"] = maxi(int(e["max_streak_frames"]), int(e["streak_frames"]))
	e["last_frame"] = int(summary["last_frame"])
	e["max_closing"] = maxf(float(e["max_closing"]), float(summary["max_closing"]))
	e["max_impulse"] = maxf(float(e["max_impulse"]), float(summary["max_impulse"]))
	e["last_point"] = summary["point"]
	e["last_normal"] = summary["normal"]
	e["resting"] = not bool(summary["ended"])
	e["class"] = classify_minor_contact(b_cat, summary["normal"])


static func classify_minor_contact(b_cat: String, normal: Vector3) -> String:
	if b_cat.ends_with("vehicle"):
		return "vehicle_vehicle"
	if normal.y > AccidentDetector.GROUND_NORMAL_Y:
		return "ground"
	return "static_side"


func _evict_oldest_minor() -> void:
	var oldest_key: String = ""
	var oldest: int = 1 << 62
	for k in _minor_contacts.keys():
		var lf: int = int((_minor_contacts[k] as Dictionary)["last_frame"])
		if lf < oldest:
			oldest = lf
			oldest_key = String(k)
	if oldest_key != "":
		_minor_contacts.erase(oldest_key)


## 閾値未満接触の集約表（報告数の多い順）。recent_frames > 0 なら最近接触したものだけ。
func get_minor_contact_summary(limit: int = 16, recent_frames: int = 0) -> Array[Dictionary]:
	var now: int = Engine.get_physics_frames()
	var list: Array[Dictionary] = []
	for k in _minor_contacts.keys():
		var e: Dictionary = _minor_contacts[k]
		if recent_frames > 0 and now - int(e["last_frame"]) > recent_frames:
			continue
		var d: Dictionary = e.duplicate()
		d["key"] = k
		list.append(d)
	list.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return int(x["reports"]) > int(y["reports"]))
	return list.slice(0, limit)


func get_minor_contact_counts_by_class() -> Dictionary:
	var out: Dictionary = {}
	for k in _minor_contacts.keys():
		var e: Dictionary = _minor_contacts[k]
		var c: String = String(e.get("class", "?"))
		out[c] = int(out.get(c, 0)) + int(e["reports"]) + int(e.get("resting_windows", 0))
	return out


# ---------------------------------------------------------------- 人と車両

func _check_human_contacts(delta: float) -> void:
	if _humans.is_empty() or _vehicles.is_empty():
		return
	_vehicle_grid.clear()
	for id in _vehicles.keys():
		var info: Dictionary = _vehicles[id]
		var b: RigidBody3D = info["body"]
		if b == null or not is_instance_valid(b) or not b.is_inside_tree():
			continue
		_vehicle_grid.insert(info, b.global_position)
	var now_frame: int = Engine.get_physics_frames()
	var cooldown_frames: int = int(HUMAN_PAIR_COOLDOWN_SEC * Engine.physics_ticks_per_second)
	var dt: float = maxf(delta, 1.0 / 120.0)
	for hid in _humans.keys():
		var h: Dictionary = _humans[hid]
		var node: CharacterBody3D = h["node"]
		if node == null or not is_instance_valid(node) or not node.is_inside_tree():
			continue
		var active_cb: Callable = h["is_active"]
		if active_cb.is_valid() and not bool(active_cb.call()):
			continue
		var hpos: Vector3 = node.global_position + Vector3.UP * 0.9
		for info_v in _vehicle_grid.query(hpos, 6.0):
			var info: Dictionary = info_v
			var body: RigidBody3D = info["body"]
			var xf: Transform3D = body.global_transform
			var local: Vector3 = xf.affine_inverse() * hpos - (info["center"] as Vector3)
			var half: Vector3 = info["half"]
			if absf(local.y) > half.y + 0.9:
				continue
			var vel_rel: Vector3 = body.linear_velocity - node.velocity
			var margin: float = float(h["radius"]) + 0.05 + vel_rel.length() * dt * 1.5
			var cx: float = clampf(local.x, -half.x, half.x)
			var cz: float = clampf(local.z, -half.z, half.z)
			var dx: float = local.x - cx
			var dz: float = local.z - cz
			var dist: float = sqrt(dx * dx + dz * dz)
			if dist > margin:
				continue
			var n_local: Vector3
			if dist > 0.0001:
				n_local = Vector3(dx, 0.0, dz) / dist
			else:
				var px: float = half.x - absf(local.x)
				var pz: float = half.z - absf(local.z)
				n_local = Vector3(signf(local.x), 0.0, 0.0) if px < pz else Vector3(0.0, 0.0, signf(local.z))
			var n_world: Vector3 = (xf.basis * n_local)
			n_world.y = 0.0
			n_world = n_world.normalized() if n_world.length_squared() > 0.0001 else Vector3.FORWARD
			var point_world: Vector3 = xf * (Vector3(cx, local.y, cz) + (info["center"] as Vector3))
			var v_pt: Vector3 = body.linear_velocity + body.angular_velocity.cross(point_world - body.global_position)
			# 車両側が人へ向かう速度だけで判定する。人が止まっている車へ歩いて（走って）当たっても事故・押し出しにはしない
			var closing: float = v_pt.dot(n_world)
			var pair_key: String = _pair_key(String(hid), String(info["id"]))
			if closing >= HUMAN_HIT_MIN_CLOSING_MPS:
				if _human_pair_last.has(pair_key) and now_frame - int(_human_pair_last[pair_key]) < cooldown_frames:
					continue
				_human_pair_last[pair_key] = now_frame
				_human_hit(h, info, n_world, point_world, closing, v_pt)
			elif closing >= HUMAN_PUSH_MIN_CLOSING_MPS:
				var push_cb: Callable = h.get("on_push", Callable())
				if push_cb.is_valid():
					push_cb.call(n_world, v_pt)


func _human_hit(h: Dictionary, vinfo: Dictionary, n_world: Vector3, point_world: Vector3, closing: float, v_pt: Vector3) -> void:
	var node: CharacterBody3D = h["node"]
	var body: RigidBody3D = vinfo["body"]
	# 運動学的な人の体で車両が壁のように止まらないよう、短時間だけ衝突を除外する
	body.add_collision_exception_with(node)
	_exceptions.append({"body": body, "node": node, "frames": int(HUMAN_COLLISION_EXCEPTION_SEC * Engine.physics_ticks_per_second)})
	# 車両側の反作用（人の運動量分）。質量比が大きいので小さな速度変化になる
	var reaction: Vector3 = -n_world * HUMAN_MASS_KG * closing * 0.8
	body.apply_impulse(reaction, point_world - body.global_position)
	var knock: Vector3 = n_world * (closing * 0.75 + 1.0) + Vector3(v_pt.x, 0.0, v_pt.z) * 0.15
	knock.y = minf(1.5 + closing * 0.15, 4.0)

	var ev := AccidentEvent.new()
	ev.event_id = AccidentEvent.make_id()
	_stamp(ev)
	ev.kind = AccidentEvent.Kind.PEDESTRIAN_HIT
	ev.contact_point_world = point_world
	ev.contact_normal_world = n_world
	ev.closing_speed_mps = closing
	ev.delta_v_mps = closing
	ev.impulse_ns = HUMAN_MASS_KG * closing
	ev.collider_category = String(h["category"])
	ev.caused_by_vehicle_id = String(vinfo["id"])
	var vp: Dictionary = _vehicle_participant(vinfo, body.linear_velocity, body.linear_velocity, -n_world, point_world, HUMAN_MASS_KG * closing)
	vp["v_eff_mps"] = HUMAN_MASS_KG * closing / maxf(body.mass, 1.0)
	vp["closing_speed_mps"] = closing
	vp["pedestrian_closing_mps"] = closing
	ev.participants.append(vp)
	var hp: Dictionary = {"id": h["id"], "category": h["category"], "node": node, "mass_kg": HUMAN_MASS_KG,
		"pre_velocity": node.velocity, "post_velocity": knock, "delta_v_mps": closing, "v_eff_mps": closing,
		"closing_speed_mps": closing, "region": "body"}
	var health: HumanHealth = h["health"]
	var dmg: int = HumanHealth.compute_pedestrian_damage(closing)
	if health != null:
		hp["human_damage"] = health.apply_damage(dmg, {"reason": "vehicle_hit", "event_id": ev.event_id, "vehicle_id": vinfo["id"], "closing_mps": closing})
	ev.participants.append(hp)
	var cb: Callable = h["on_hit"]
	if cb.is_valid():
		cb.call(ev, knock)
	_finish_event(ev)


## ペア単位クールダウン履歴は期限を過ぎたら不要。長時間の交通で辞書が増え続けないよう間引く。
func _prune_pair_history() -> void:
	var frame: int = Engine.get_physics_frames()
	for k in _pair_last.keys():
		if frame - int((_pair_last[k] as Dictionary)["frame"]) > 600:
			_pair_last.erase(k)
	for k in _human_pair_last.keys():
		if frame - int(_human_pair_last[k]) > 600:
			_human_pair_last.erase(k)
	for k in _minor_contacts.keys():
		if frame - int((_minor_contacts[k] as Dictionary)["last_frame"]) > 36000:
			_minor_contacts.erase(k)


func _expire_exceptions() -> void:
	if _exceptions.is_empty():
		return
	var keep: Array[Dictionary] = []
	for e in _exceptions:
		e["frames"] = int(e["frames"]) - 1
		var body: RigidBody3D = e["body"]
		var node: Node = e["node"]
		if not is_instance_valid(body) or not is_instance_valid(node):
			continue
		if int(e["frames"]) <= 0:
			body.remove_collision_exception_with(node)
		else:
			keep.append(e)
	_exceptions = keep


# ---------------------------------------------------------------- 照会

func get_event_log() -> Array[Dictionary]:
	return _log.duplicate()


func get_last_event() -> AccidentEvent:
	return _last_event


func get_total_event_count() -> int:
	return _total_events


func get_event_count(kind_name: String) -> int:
	return int(_events_by_kind.get(kind_name, 0))


func get_rejected_minor_count() -> int:
	return _rejected_minor


func get_debug_state() -> Dictionary:
	return {
		"vehicles": _vehicles.size(),
		"humans": _humans.size(),
		"events": _total_events,
		"by_kind": _events_by_kind.duplicate(),
		"rejected_minor": _rejected_minor,
		"minor_pairs": _minor_contacts.size(),
		"resting_windows": _resting_windows,
		"pair_history": _pair_last.size() + _human_pair_last.size(),
		"active_exceptions": _exceptions.size(),
	}


func clear_log() -> void:
	_log.clear()
