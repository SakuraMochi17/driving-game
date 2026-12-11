class_name CargoHold
extends RefCounted
## 車両の積載荷物（Phase 9-F）。個人インベントリ（ItemInventory）とは別。
## 荷物（parcel）は Dictionary: {parcel_id, job_id, dest_facility_id, content_key, reward_yen, weight_kg, volume_m3}
## 容量（重量・容積）は車両 ID ごとに LifeData から引く（将来の車種追加は JSON だけで済む）。

signal changed

var vehicle_id: String = ""
var _parcels: Dictionary = {}   # parcel_id -> Dictionary
var _order: Array[String] = []


func _init(p_vehicle_id: String = "") -> void:
	vehicle_id = p_vehicle_id


func get_max_weight_kg() -> float:
	return maxf(float(LifeData.cargo_capacity(vehicle_id).get("max_weight_kg", 0.0)), 0.0)


func get_max_volume_m3() -> float:
	return maxf(float(LifeData.cargo_capacity(vehicle_id).get("max_volume_m3", 0.0)), 0.0)


func get_weight_kg() -> float:
	var w: float = 0.0
	for p in _parcels.values():
		w += float((p as Dictionary).get("weight_kg", 0.0))
	return w


func get_volume_m3() -> float:
	var v: float = 0.0
	for p in _parcels.values():
		v += float((p as Dictionary).get("volume_m3", 0.0))
	return v


func has_parcel(parcel_id: String) -> bool:
	return _parcels.has(parcel_id)


func get_parcel(parcel_id: String) -> Dictionary:
	var p: Variant = _parcels.get(parcel_id, {})
	return (p as Dictionary).duplicate(true) if p is Dictionary else {}


func get_parcel_ids() -> Array[String]:
	var out: Array[String] = []
	for id in _order:
		if _parcels.has(id):
			out.append(id)
	return out


func size() -> int:
	return _parcels.size()


## 荷物の集合がまとめて載るか（重量・容積）。理由キー付き
func can_fit(parcels: Array) -> Dictionary:
	var w: float = get_weight_kg()
	var v: float = get_volume_m3()
	for p in parcels:
		var d: Dictionary = p as Dictionary
		if _parcels.has(str(d.get("parcel_id", ""))):
			return {"ok": false, "reason_key": "CARGO_ERR_DUPLICATE"}
		w += float(d.get("weight_kg", 0.0))
		v += float(d.get("volume_m3", 0.0))
	if w > get_max_weight_kg() + 0.0001:
		return {"ok": false, "reason_key": "CARGO_ERR_TOO_HEAVY"}
	if v > get_max_volume_m3() + 0.0001:
		return {"ok": false, "reason_key": "CARGO_ERR_TOO_BULKY"}
	return {"ok": true, "reason_key": ""}


## 全部載るときだけ載せる（原子的）
func load_parcels(parcels: Array) -> Dictionary:
	var chk: Dictionary = can_fit(parcels)
	if not bool(chk["ok"]):
		return chk
	for p in parcels:
		var d: Dictionary = (p as Dictionary).duplicate(true)
		var id: String = str(d.get("parcel_id", ""))
		_parcels[id] = d
		_order.append(id)
	changed.emit()
	return {"ok": true, "reason_key": ""}


## 取り出す（荷物は車両から消え、戻り値にだけ存在する。複製されない）
func take_out(parcel_id: String) -> Dictionary:
	if not _parcels.has(parcel_id):
		return {}
	var p: Dictionary = (_parcels[parcel_id] as Dictionary).duplicate(true)
	_parcels.erase(parcel_id)
	_order.erase(parcel_id)
	changed.emit()
	return p


func remove_job(job_id: String) -> int:
	var n: int = 0
	for id in get_parcel_ids():
		if str((_parcels[id] as Dictionary).get("job_id", "")) == job_id:
			_parcels.erase(id)
			_order.erase(id)
			n += 1
	if n > 0:
		changed.emit()
	return n


func clear() -> void:
	_parcels.clear()
	_order.clear()
	changed.emit()


func export_state() -> Dictionary:
	var list: Array = []
	for id in get_parcel_ids():
		list.append((_parcels[id] as Dictionary).duplicate(true))
	return {"vehicle_id": vehicle_id, "parcels": list}


func restore_state(d: Dictionary) -> void:
	_parcels.clear()
	_order.clear()
	var raw: Variant = d.get("parcels", [])
	if raw is Array:
		for item in raw:
			if not (item is Dictionary):
				continue
			var p: Dictionary = DeliveryJobSystem.sanitize_parcel(item as Dictionary)
			if p.is_empty() or _parcels.has(str(p["parcel_id"])):
				continue
			_parcels[str(p["parcel_id"])] = p
			_order.append(str(p["parcel_id"]))
	changed.emit()
