class_name AccidentEvent
extends RefCounted
## 共通事故イベント（DAMAGE_SYSTEM.md §1.2）。人体損傷・車両損傷・HUD・後続フェーズ（9-F 搬送判定）
## へ同じインスタンスを配信する。participants には関与者ごとの局所情報（接触部位・Δv など）を持つ。

enum Kind { VEHICLE_COLLISION, VEHICLE_ROLLOVER, VEHICLE_LANDING, PEDESTRIAN_HIT, PLAYER_FALL, NPC_FALL }

const SEVERITY_MINOR: String = "minor"
const SEVERITY_MODERATE: String = "moderate"
const SEVERITY_SEVERE: String = "severe"

static var _next_serial: int = 1

var event_id: String = ""
var kind: int = Kind.VEHICLE_COLLISION
## 発生時刻（ゲーム内経過秒と実時間 ms）
var game_time_sec: float = 0.0
var ticks_msec: int = 0
var physics_frame: int = 0
## 関与者 ID（車両 ID・"player"・歩行者 NPC ID・固定障害物名）
var involved_ids: Array[String] = []
var involved_vehicle_ids: Array[String] = []
var caused_by_vehicle_id: String = ""
var owned_vehicle_involved: bool = false
var player_involved: bool = false
var contact_point_world: Vector3 = Vector3.ZERO
## ワールド法線（主関与者から見た相手側→自分側）
var contact_normal_world: Vector3 = Vector3.ZERO
var closing_speed_mps: float = 0.0
var delta_v_mps: float = 0.0
var impulse_ns: float = 0.0
## 正規化深刻度（0..1+、損傷計算の共通指標）と区分
var severity: float = 0.0
var severity_label: String = SEVERITY_MINOR
var collider_category: String = ""
## participant: { id, category("player_vehicle"/"ai_vehicle"/"parked_vehicle"/"static"/"player"/"pedestrian"),
##   node, mass_kg, pre_velocity, post_velocity, delta_v_mps, impulse_ns, impact_direction_local,
##   contact_point_local, region, v_eff_mps, is_player_mounted, damage_applied(Dictionary) }
var participants: Array[Dictionary] = []


static func make_id() -> String:
	var id: String = "acc_%d_%d" % [Time.get_ticks_msec(), _next_serial]
	_next_serial += 1
	return id


static func kind_name(k: int) -> String:
	match k:
		Kind.VEHICLE_COLLISION:
			return "vehicle_collision"
		Kind.VEHICLE_ROLLOVER:
			return "vehicle_rollover"
		Kind.VEHICLE_LANDING:
			return "vehicle_landing"
		Kind.PEDESTRIAN_HIT:
			return "pedestrian_hit"
		Kind.PLAYER_FALL:
			return "player_fall"
		Kind.NPC_FALL:
			return "npc_fall"
	return "unknown"


## 有効衝突速度 v_eff = max(Δv, 0.7·v_close, J/m) から深刻度区分を決める。
static func classify_severity(v_eff_mps: float) -> String:
	if v_eff_mps >= 11.0:
		return SEVERITY_SEVERE
	if v_eff_mps >= 6.0:
		return SEVERITY_MODERATE
	return SEVERITY_MINOR


func get_kind_name() -> String:
	return kind_name(kind)


func get_participant(id: String) -> Dictionary:
	for p in participants:
		if String(p.get("id", "")) == id:
			return p
	return {}


func to_log_dictionary() -> Dictionary:
	var parts: Array = []
	for p in participants:
		parts.append({
			"id": p.get("id", ""),
			"category": p.get("category", ""),
			"region": p.get("region", ""),
			"delta_v_mps": snappedf(float(p.get("delta_v_mps", 0.0)), 0.01),
			"v_eff_mps": snappedf(float(p.get("v_eff_mps", 0.0)), 0.01),
			"impulse_ns": snappedf(float(p.get("impulse_ns", 0.0)), 1.0),
			"damage": p.get("damage_applied", {}),
		})
	return {
		"event_id": event_id,
		"kind": get_kind_name(),
		"game_time_sec": snappedf(game_time_sec, 0.1),
		"involved": involved_ids,
		"collider_category": collider_category,
		"caused_by_vehicle_id": caused_by_vehicle_id,
		"owned_vehicle_involved": owned_vehicle_involved,
		"player_involved": player_involved,
		"position": contact_point_world,
		"closing_speed_mps": snappedf(closing_speed_mps, 0.01),
		"delta_v_mps": snappedf(delta_v_mps, 0.01),
		"impulse_ns": snappedf(impulse_ns, 1.0),
		"severity": snappedf(severity, 0.01),
		"severity_label": severity_label,
		"participants": parts,
	}
