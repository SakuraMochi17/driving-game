class_name IntersectionController
extends RefCounted
## 交差点の占有管理（TRAFFIC_SYSTEM.md §5）。
## - 交差点内の接続車線（右左折・直進）ごとに通過権を予約し、交差する接続車線を同時に使わせない
## - 全方向一時停止（all_way_stop）は停止線に着いた順（FIFO）、優先道路（priority）は従道路側が待つ
## - 右折（左側通行で対向車線を横切る）は対向の直進・左折車が近い間は待つ
## - 出口側の車線が詰まっていれば進入しない
## - 予約は通過後・車両削除時・タイムアウトで必ず解放し、長く待った車両は優先規則を緩めて詰まりを防ぐ

const APPROACH_STALE_SEC: float = 0.6
const MAJOR_ETA_YIELD_SEC: float = 4.5
const OPPOSING_ETA_YIELD_SEC: float = 4.0
const PATIENCE_RELAX_SEC: float = 10.0
const GRANT_TIMEOUT_SEC: float = 25.0

var net: LaneNetwork
var signals: TrafficSignalProvider = TrafficSignalProvider.new()
## exit_blocked(conn_id: int, vehicle_id: String) -> bool
var exit_blocked_cb: Callable

## conn_id -> { vehicle_id: granted_time }
var _occupants: Dictionary = {}
## vehicle_id -> conn_id
var _held: Dictionary = {}
## vehicle_id -> { conn, junction, eta, stopped, arrival, major, turn, updated }
var _approach: Dictionary = {}
var grants_total: int = 0
var releases_total: int = 0
var timeouts_total: int = 0


func _init(p_net: LaneNetwork) -> void:
	net = p_net


func update_approach(vehicle_id: String, conn_id: int, eta_sec: float, stopped_at_line: bool, now: float) -> void:
	var conn: Dictionary = net.get_lane(conn_id)
	if conn.is_empty():
		return
	var prev: Dictionary = _approach.get(vehicle_id, {})
	var arrival: float = now
	if not prev.is_empty() and int(prev["conn"]) == conn_id:
		arrival = float(prev["arrival"])
	if stopped_at_line and (prev.is_empty() or not bool(prev.get("stopped", false))):
		arrival = now
	elif not prev.is_empty() and bool(prev.get("stopped", false)):
		arrival = float(prev["arrival"])
	_approach[vehicle_id] = {
		"conn": conn_id, "junction": String(conn["junction_id"]), "eta": eta_sec, "stopped": stopped_at_line,
		"arrival": arrival, "major": bool(conn["major"]), "turn": String(conn["turn"]), "updated": now,
		"since": float(prev.get("since", now)) if not prev.is_empty() else now,
	}


func clear_approach(vehicle_id: String) -> void:
	_approach.erase(vehicle_id)


## 通過権を要求する。許可されれば占有に登録して true。
func request(vehicle_id: String, conn_id: int, now: float) -> bool:
	if int(_held.get(vehicle_id, -1)) == conn_id:
		return true
	var conn: Dictionary = net.get_lane(conn_id)
	if conn.is_empty():
		return false
	var jid: String = String(conn["junction_id"])
	var j: Dictionary = net.get_junction(jid)
	var sig: int = signals.get_state(jid, int(conn["from_lane"]))
	if sig == TrafficSignalProvider.State.RED or sig == TrafficSignalProvider.State.YELLOW:
		return false
	for other in (j["conflicts"] as Dictionary).get(conn_id, []):
		for vid in (_occupants.get(other, {}) as Dictionary).keys():
			if vid != vehicle_id:
				return false
	if exit_blocked_cb.is_valid() and bool(exit_blocked_cb.call(conn_id, vehicle_id)):
		return false
	var me: Dictionary = _approach.get(vehicle_id, {})
	var waited: float = now - float(me.get("since", now))
	if waited < PATIENCE_RELAX_SEC and not _priority_allows(vehicle_id, conn, me, j, now):
		return false
	release(vehicle_id)
	if not _occupants.has(conn_id):
		_occupants[conn_id] = {}
	(_occupants[conn_id] as Dictionary)[vehicle_id] = now
	_held[vehicle_id] = conn_id
	grants_total += 1
	return true


func _priority_allows(vehicle_id: String, conn: Dictionary, me: Dictionary, j: Dictionary, now: float) -> bool:
	var control: String = String(j["control"])
	var my_conn: int = int(conn["id"])
	var my_major: bool = bool(conn["major"])
	var my_turn: String = String(conn["turn"])
	for vid in _approach.keys():
		if vid == vehicle_id:
			continue
		var a: Dictionary = _approach[vid]
		if String(a["junction"]) != String(j["id"]) or now - float(a["updated"]) > APPROACH_STALE_SEC:
			continue
		if _held.has(vid):
			continue
		var a_conn: int = int(a["conn"])
		if not net.connectors_conflict(my_conn, a_conn):
			continue
		if control == "all_way_stop":
			if bool(a["stopped"]) and (me.is_empty() or float(a["arrival"]) < float(me.get("arrival", now)) - 0.01):
				return false
			continue
		var a_major: bool = bool(a["major"])
		if a_major and not my_major and float(a["eta"]) < MAJOR_ETA_YIELD_SEC:
			return false
		if a_major == my_major and my_turn == "right" and String(a["turn"]) != "right" and float(a["eta"]) < OPPOSING_ETA_YIELD_SEC:
			return false
	return true


func release(vehicle_id: String) -> void:
	if not _held.has(vehicle_id):
		return
	var c: int = int(_held[vehicle_id])
	_held.erase(vehicle_id)
	var occ: Dictionary = _occupants.get(c, {})
	occ.erase(vehicle_id)
	if occ.is_empty():
		_occupants.erase(c)
	releases_total += 1


func forget_vehicle(vehicle_id: String) -> void:
	release(vehicle_id)
	_approach.erase(vehicle_id)


func holds(vehicle_id: String) -> int:
	return int(_held.get(vehicle_id, -1))


## 古い接近情報と、異常に長い占有（スタック・削除漏れ）を解放する。
func update(now: float) -> void:
	for vid in _approach.keys():
		if now - float(_approach[vid]["updated"]) > APPROACH_STALE_SEC * 4.0:
			_approach.erase(vid)
	for c in _occupants.keys():
		var occ: Dictionary = _occupants[c]
		for vid in occ.keys():
			if now - float(occ[vid]) > GRANT_TIMEOUT_SEC:
				timeouts_total += 1
				release(vid)


func get_occupied_count() -> int:
	return _held.size()


func get_debug_state() -> Dictionary:
	var occ: Dictionary = {}
	for vid in _held.keys():
		occ[vid] = net.get_lane(int(_held[vid])).get("name", "")
	return {"occupied": occ, "approaching": _approach.size(), "grants": grants_total, "releases": releases_total, "timeouts": timeouts_total}
