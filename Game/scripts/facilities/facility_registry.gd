class_name FacilityRegistry
extends RefCounted
## 施設の登録・検索（Phase 9-D）
## - facility_id は一意。重複・不正データは登録を拒否する（既存登録は変更しない）。
## - 将来のチャンク読み込み/破棄に備え、個別登録・解除とカタログ単位の一括登録を提供する。

signal facility_registered(facility_id: String)
signal facility_unregistered(facility_id: String)

var world_half_extent_m: float = FacilityDefinition.DEFAULT_WORLD_HALF_EXTENT_M
var _by_id: Dictionary = {}
var _order: Array[String] = []


func register(def: FacilityDefinition) -> Dictionary:
	if def == null:
		return {"ok": false, "reason": "null_definition"}
	var problems: Array[String] = def.validate(world_half_extent_m)
	if not problems.is_empty():
		return {"ok": false, "reason": "invalid", "problems": problems, "facility_id": def.facility_id}
	if _by_id.has(def.facility_id):
		return {"ok": false, "reason": "duplicate_id", "facility_id": def.facility_id}
	_by_id[def.facility_id] = def
	_order.append(def.facility_id)
	facility_registered.emit(def.facility_id)
	return {"ok": true, "facility_id": def.facility_id}


func unregister(facility_id: String) -> bool:
	if not _by_id.has(facility_id):
		return false
	_by_id.erase(facility_id)
	_order.erase(facility_id)
	facility_unregistered.emit(facility_id)
	return true


## カタログを一括登録する。1 件の不正で他の登録を止めない。
func load_catalog(catalog: FacilityCatalog) -> Dictionary:
	var registered: Array[String] = []
	var rejected: Array[Dictionary] = []
	if catalog == null:
		return {"ok": false, "registered": registered, "rejected": rejected}
	for def in catalog.get_definitions():
		var res: Dictionary = register(def)
		if bool(res.get("ok", false)):
			registered.append(def.facility_id)
		else:
			rejected.append(res)
	return {"ok": rejected.is_empty(), "registered": registered, "rejected": rejected}


func clear() -> void:
	for id in _order.duplicate():
		unregister(id)


func has_facility(facility_id: String) -> bool:
	return _by_id.has(facility_id)


func get_by_id(facility_id: String) -> FacilityDefinition:
	return _by_id.get(facility_id, null) as FacilityDefinition


func get_by_type(facility_type: String) -> Array[FacilityDefinition]:
	var out: Array[FacilityDefinition] = []
	for id in _order:
		var def := _by_id[id] as FacilityDefinition
		if def.facility_type == facility_type:
			out.append(def)
	return out


func get_all() -> Array[FacilityDefinition]:
	var out: Array[FacilityDefinition] = []
	for id in _order:
		out.append(_by_id[id] as FacilityDefinition)
	return out


func get_ids() -> Array[String]:
	return _order.duplicate()


func size() -> int:
	return _order.size()


## 指定地点から最も近い（任意で種類を限定）施設
func find_nearest(world_pos: Vector3, facility_type: String = "") -> FacilityDefinition:
	var best: FacilityDefinition = null
	var best_d: float = INF
	for id in _order:
		var def := _by_id[id] as FacilityDefinition
		if facility_type != "" and def.facility_type != facility_type:
			continue
		var d: float = Vector2(def.interaction_position.x - world_pos.x, def.interaction_position.z - world_pos.z).length()
		if d < best_d:
			best_d = d
			best = def
	return best
