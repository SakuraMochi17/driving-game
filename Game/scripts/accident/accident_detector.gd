class_name AccidentDetector
extends Node
## RigidBody3D（自車＝新旧物理、一般車両、駐車車両）に付ける接触観測コンポーネント。
## contact_monitor の接触力積と、物理フレームごとの速度履歴から「衝突窓」をまとめ、
## AccidentManager へ報告する（閾値判定・重複排除・イベント生成は AccidentManager が行う）。
## Jolt では接触力積が速度変化の 1 物理フレーム後に報告されるため、3 フレームの窓で集計する。

const GROUND_NORMAL_Y: float = 0.72
const GROUND_CLOSING_Y_MPS: float = 3.2
const WINDOW_FRAMES: int = 3
const HISTORY_FRAMES: int = 6
const ROLLOVER_UP_DOT: float = 0.25
const UPRIGHT_UP_DOT: float = 0.80
const LANDING_MIN_FALL_MPS: float = 5.0
const LANDING_MIN_DV_MPS: float = 4.0
const SPAWN_SUPPRESS_SEC: float = 0.5
const RESET_SUPPRESS_SEC: float = 0.25

var body: RigidBody3D
var participant_id: String = ""
## "player_vehicle" / "ai_vehicle" / "parked_vehicle"
var category: String = "ai_vehicle"
var manager: Node = null

var _hist_frames: PackedInt64Array = PackedInt64Array()
var _hist_vel: PackedVector3Array = PackedVector3Array()
var _prev_pos: Vector3 = Vector3.ZERO
var _has_prev_pos: bool = false
var _suppress_until_msec: int = 0
var _suppress_frames: int = 0
var _windows: Dictionary = {}
var _rolled_latched: bool = false
var _suppressed_count: int = 0


func setup(p_body: RigidBody3D, p_id: String, p_category: String, p_manager: Node) -> void:
	body = p_body
	participant_id = p_id
	category = p_category
	manager = p_manager
	if body != null:
		body.contact_monitor = true
		body.max_contacts_reported = maxi(body.max_contacts_reported, 8)
		if body.has_signal("vehicle_reset_completed") and not body.is_connected("vehicle_reset_completed", _on_body_reset):
			body.connect("vehicle_reset_completed", _on_body_reset)
	suppress(SPAWN_SUPPRESS_SEC)


func _ready() -> void:
	process_physics_priority = -10


## 道路復帰・セーブロード・スポーン・テレポート直後は判定しない（DAMAGE_SYSTEM §1.2 フィルタ 1）。
func suppress(seconds: float) -> void:
	_suppress_until_msec = maxi(_suppress_until_msec, Time.get_ticks_msec() + int(seconds * 1000.0))
	# 固定 FPS 早送り時も最低限の物理フレーム数は抑止する
	_suppress_frames = maxi(_suppress_frames, int(ceil(seconds * float(Engine.physics_ticks_per_second))))
	_windows.clear()
	_reset_history()


func is_suppressed() -> bool:
	return _suppress_frames > 0 or Time.get_ticks_msec() < _suppress_until_msec


func get_suppressed_window_count() -> int:
	return _suppressed_count


func velocity_at_frame(frame: int) -> Vector3:
	for i in range(_hist_frames.size() - 1, -1, -1):
		if _hist_frames[i] <= frame:
			return _hist_vel[i]
	return _hist_vel[0] if _hist_vel.size() > 0 else (body.linear_velocity if body != null else Vector3.ZERO)


func get_mass_kg() -> float:
	return maxf(body.mass, 1.0) if body != null else 1.0


func _on_body_reset() -> void:
	suppress(RESET_SUPPRESS_SEC)


func _reset_history() -> void:
	_hist_frames = PackedInt64Array()
	_hist_vel = PackedVector3Array()
	_has_prev_pos = false


func _physics_process(_delta: float) -> void:
	if body == null or not is_instance_valid(body) or not body.is_inside_tree():
		return
	var frame: int = Engine.get_physics_frames()
	var v: Vector3 = body.linear_velocity
	var pos: Vector3 = body.global_position
	if not v.is_finite() or not pos.is_finite():
		_reset_history()
		return
	# 外部テレポート（> 1.2 m の不連続移動）や物理側テレポート待ちは自動的に抑止
	var teleporting: bool = false
	if body.has_method("get_physics"):
		var ph: Object = body.call("get_physics")
		if ph != null and ph.has_method("is_teleport_pending") and bool(ph.call("is_teleport_pending")):
			teleporting = true
	var dt: float = 1.0 / float(maxi(Engine.physics_ticks_per_second, 1))
	if _has_prev_pos and pos.distance_to(_prev_pos) > v.length() * dt * 3.0 + 1.2:
		teleporting = true
	_prev_pos = pos
	_has_prev_pos = true
	if teleporting:
		suppress(RESET_SUPPRESS_SEC)
		_prev_pos = pos
		_has_prev_pos = true
	if _suppress_frames > 0:
		_suppress_frames -= 1
	var suppressed: bool = is_suppressed()

	if not suppressed:
		_scan_contacts(frame)
		_check_rollover_and_landing(frame, v)
		_finalize_windows(frame, v)
	else:
		if not _windows.is_empty():
			_suppressed_count += 1
		_windows.clear()
		_rolled_latched = body.global_transform.basis.y.dot(Vector3.UP) < UPRIGHT_UP_DOT

	_hist_frames.append(frame)
	_hist_vel.append(v)
	if _hist_frames.size() > HISTORY_FRAMES:
		_hist_frames = _hist_frames.slice(_hist_frames.size() - HISTORY_FRAMES)
		_hist_vel = _hist_vel.slice(_hist_vel.size() - HISTORY_FRAMES)


func _scan_contacts(frame: int) -> void:
	var st: PhysicsDirectBodyState3D = PhysicsServer3D.body_get_direct_state(body.get_rid())
	if st == null:
		return
	var n: int = st.get_contact_count()
	if n <= 0:
		return
	var pre_v: Vector3 = _hist_vel[_hist_vel.size() - 1] if _hist_vel.size() > 0 else body.linear_velocity
	for i in range(n):
		var col: Object = st.get_contact_collider_object(i)
		if col == null or not is_instance_valid(col):
			continue
		# 人（プレイヤー・歩行者）との接触は AccidentManager の人体接触判定が扱う
		if col is CharacterBody3D:
			continue
		var normal: Vector3 = st.get_contact_local_normal(i)
		if not normal.is_finite():
			continue
		var other_v: Vector3 = st.get_contact_collider_velocity_at_position(i)
		var closing_y: float = -(pre_v.y - other_v.y)
		# 通常の路面接地・底擦り・スロープ進入は除外（DAMAGE_SYSTEM §1.2 フィルタ 2）
		if normal.y > GROUND_NORMAL_Y and closing_y < GROUND_CLOSING_Y_MPS:
			continue
		var cid: int = col.get_instance_id()
		var imp: Vector3 = st.get_contact_impulse(i)
		if not imp.is_finite():
			imp = Vector3.ZERO
		var w: Dictionary = _windows.get(cid, {})
		if w.is_empty():
			var other_det: AccidentDetector = _find_detector(col)
			w = {
				"collider": col,
				"collider_id": cid,
				"other_detector": other_det,
				"start_frame": frame,
				"last_frame": frame,
				"pre_velocity": pre_v,
				"other_pre_velocity": other_det.velocity_at_frame(frame - 1) if other_det != null else other_v,
				"impulse": Vector3.ZERO,
				"impulse_mag": 0.0,
				"normal_sum": Vector3.ZERO,
				"point_sum": Vector3.ZERO,
				"samples": 0,
				"max_dv": 0.0,
			}
			_windows[cid] = w
		w["last_frame"] = frame
		w["impulse"] = (w["impulse"] as Vector3) + imp
		w["impulse_mag"] = float(w["impulse_mag"]) + imp.length()
		var weight: float = maxf(imp.length(), 1.0)
		w["normal_sum"] = (w["normal_sum"] as Vector3) + normal * weight
		w["point_sum"] = (w["point_sum"] as Vector3) + st.get_contact_collider_position(i) * weight
		w["samples"] = int(w["samples"]) + 1
		w["weight_sum"] = float(w.get("weight_sum", 0.0)) + weight


func _finalize_windows(frame: int, v_now: Vector3) -> void:
	if _windows.is_empty():
		return
	var done: Array = []
	for cid in _windows.keys():
		var w: Dictionary = _windows[cid]
		var dv: float = (v_now - (w["pre_velocity"] as Vector3)).length()
		w["max_dv"] = maxf(float(w["max_dv"]), dv)
		if frame - int(w["start_frame"]) >= WINDOW_FRAMES or frame - int(w["last_frame"]) >= 2:
			done.append(cid)
	for cid in done:
		var w: Dictionary = _windows[cid]
		_windows.erase(cid)
		_emit_window(w, frame, v_now)


func _emit_window(w: Dictionary, frame: int, v_now: Vector3) -> void:
	if manager == null or not is_instance_valid(manager):
		return
	var wsum: float = maxf(float(w.get("weight_sum", 1.0)), 0.0001)
	var normal: Vector3 = (w["normal_sum"] as Vector3)
	normal = normal.normalized() if normal.length_squared() > 0.000001 else Vector3.ZERO
	var point: Vector3 = (w["point_sum"] as Vector3) / wsum
	var pre_v: Vector3 = w["pre_velocity"]
	var other_pre: Vector3 = w["other_pre_velocity"]
	var other_det: AccidentDetector = w["other_detector"] as AccidentDetector
	var other_post: Vector3 = Vector3.ZERO
	if other_det != null and is_instance_valid(other_det) and other_det.body != null:
		other_post = other_det.body.linear_velocity
	# 法線は相手→自分。接近速度は相対速度の法線逆方向成分
	var closing: float = maxf((pre_v - other_pre).dot(-normal), 0.0) if normal != Vector3.ZERO else 0.0
	var report: Dictionary = {
		"detector": self,
		"participant_id": participant_id,
		"category": category,
		"body": body,
		"mass_kg": get_mass_kg(),
		"collider": w["collider"],
		"collider_id": int(w["collider_id"]),
		"other_detector": other_det,
		"frame": int(w["start_frame"]),
		"end_frame": frame,
		"pre_velocity": pre_v,
		"post_velocity": v_now,
		"other_pre_velocity": other_pre,
		"other_post_velocity": other_post,
		"delta_v_mps": float(w["max_dv"]),
		"impulse_ns": float(w["impulse_mag"]),
		"impulse_vec": w["impulse"],
		"normal_world": normal,
		"contact_point_world": point,
		"closing_speed_mps": closing,
	}
	manager.call("submit_collision_report", report)


func _check_rollover_and_landing(frame: int, v_now: Vector3) -> void:
	var up_dot: float = body.global_transform.basis.y.dot(Vector3.UP)
	if not _rolled_latched and up_dot < ROLLOVER_UP_DOT:
		_rolled_latched = true
		if manager != null and is_instance_valid(manager):
			var speed: float = 0.0
			for vv in _hist_vel:
				speed = maxf(speed, vv.length())
			manager.call("submit_special_report", {
				"kind": "rollover", "detector": self, "participant_id": participant_id, "category": category,
				"body": body, "frame": frame, "speed_mps": speed, "up_dot": up_dot,
				"contact_point_world": body.global_position + Vector3.UP * 1.2,
				"pre_velocity": _hist_vel[0] if _hist_vel.size() > 0 else v_now, "post_velocity": v_now,
			})
	elif _rolled_latched and up_dot > UPRIGHT_UP_DOT:
		_rolled_latched = false
	# 着地衝撃: 下向き 5 m/s 以上から数フレームで急減速（段差・坂道の通常走行は対象外）
	if _hist_vel.size() >= 3:
		var vy_old: float = _hist_vel[_hist_vel.size() - 3].y
		if vy_old <= -LANDING_MIN_FALL_MPS and v_now.y - vy_old >= LANDING_MIN_DV_MPS and up_dot > ROLLOVER_UP_DOT:
			if manager != null and is_instance_valid(manager):
				manager.call("submit_special_report", {
					"kind": "landing", "detector": self, "participant_id": participant_id, "category": category,
					"body": body, "frame": frame, "fall_speed_mps": -vy_old, "delta_v_mps": v_now.y - vy_old,
					"contact_point_world": body.global_position,
					"pre_velocity": _hist_vel[_hist_vel.size() - 3], "post_velocity": v_now,
				})
			# 同じ着地を二重計上しない
			_hist_vel[_hist_vel.size() - 3] = v_now
			_hist_vel[_hist_vel.size() - 2] = v_now
			_hist_vel[_hist_vel.size() - 1] = v_now


static func find_on(node: Object) -> AccidentDetector:
	if node == null or not (node is Node):
		return null
	return (node as Node).get_node_or_null("AccidentDetector") as AccidentDetector


func _find_detector(col: Object) -> AccidentDetector:
	return find_on(col)
