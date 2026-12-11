class_name VehicleDamageController
extends Node
## 車両 1 台に付ける損傷コンポーネント。VehicleDamageState（個体の状態）を持ち、
## 事故イベントから部位損傷を計算して、車両の apply_damage_modifiers() へ係数を渡す。
## 自車（新旧物理）・一般車両・駐車車両で共通。

signal damage_changed(summary: Dictionary)
signal tire_punctured(index: int)
signal lamp_broken(key: String)
signal drivable_changed(drivable: bool)

var vehicle_id: String = ""
var body: Node = null
var state: VehicleDamageState

var _was_drivable: bool = true
var _known_punctures: Array[int] = []
var _known_broken: Dictionary = {}


static func find_on(node: Object) -> VehicleDamageController:
	if node == null or not (node is Node):
		return null
	return (node as Node).get_node_or_null("DamageController") as VehicleDamageController


static func vehicle_damage_pct(v_eff_mps: float) -> float:
	if not is_finite(v_eff_mps) or v_eff_mps <= 2.0:
		return 0.0
	return clampf(pow(v_eff_mps - 2.0, 1.3) * 2.2, 0.0, 100.0)


func setup(p_body: Node, p_vehicle_id: String, has_high_mount: bool = true) -> void:
	body = p_body
	vehicle_id = p_vehicle_id
	name = "DamageController"
	state = VehicleDamageState.new(has_high_mount)
	state.damage_changed.connect(_on_state_changed)
	_push_modifiers()


func get_state() -> VehicleDamageState:
	return state


func apply_accident(ev: AccidentEvent, participant: Dictionary) -> Dictionary:
	if state == null:
		return {}
	var kind: String = "collision"
	var pct: float = 0.0
	match ev.kind:
		AccidentEvent.Kind.VEHICLE_ROLLOVER:
			kind = "rollover"
			pct = clampf(15.0 + float(participant.get("rollover_speed_mps", 0.0)) * 2.5, 15.0, 70.0)
		AccidentEvent.Kind.VEHICLE_LANDING:
			kind = "landing"
			pct = vehicle_damage_pct(float(participant.get("v_eff_mps", 0.0)))
		AccidentEvent.Kind.PEDESTRIAN_HIT:
			pct = clampf((float(participant.get("pedestrian_closing_mps", 0.0)) - 6.0) * 0.8, 0.0, 8.0)
		_:
			pct = vehicle_damage_pct(float(participant.get("v_eff_mps", 0.0)))
	if pct <= 0.0:
		return {"region": participant.get("region", ""), "parts": {}, "new_punctures": [], "severity_pct": 0.0}
	var res: Dictionary = state.apply_impact(
		participant.get("contact_point_local", Vector3.ZERO),
		participant.get("impact_direction_local", Vector3.ZERO),
		pct,
		kind
	)
	res["severity_pct"] = pct
	state.damage_changed.emit(state.get_summary())
	return res


## 開発用（デバッグパネル）: 部位へ直接損傷を与える。
func debug_damage_part(part: String, amount_pct: float) -> void:
	if state != null:
		state.damage_part(part, amount_pct)


func debug_puncture(index: int) -> void:
	if state != null and state.puncture_tire(index):
		pass


func debug_break_lamp(key: String) -> void:
	if state != null:
		state.break_lamp(key)


## 開発用・Phase 9-F 修理用。R（道路復帰）からは呼ばない。
func repair_all(_reason: String) -> void:
	if state != null:
		state.repair_all()


## Phase 9-F: 部位別修理（整備工場）。R（道路復帰）からは呼ばない。
func repair_part(part: String, _reason: String = "") -> bool:
	return state != null and state.repair_part(part)


func _on_state_changed(summary: Dictionary) -> void:
	_push_modifiers()
	for i in state.get_punctured_tires():
		if not _known_punctures.has(i):
			_known_punctures.append(i)
			tire_punctured.emit(i)
	if state.get_punctured_tires().is_empty():
		_known_punctures.clear()
	var broken: Dictionary = state.get_broken_lamps()
	for k in broken.keys():
		if not _known_broken.has(k):
			lamp_broken.emit(String(k))
	_known_broken = broken
	var drivable: bool = state.is_drivable()
	if drivable != _was_drivable:
		_was_drivable = drivable
		drivable_changed.emit(drivable)
	damage_changed.emit(summary)


func _push_modifiers() -> void:
	if body != null and is_instance_valid(body) and body.has_method("apply_damage_modifiers"):
		body.call("apply_damage_modifiers", state.compute_modifiers())
