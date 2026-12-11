class_name ItemInventory
extends RefCounted
## 個人インベントリ（Phase 9-F）。車両積載（CargoHold）とは完全に別の入れ物。
## - 商品は LifeData の ID で管理し、所持容量（重量 kg）・スロット数・スタック上限を持つ。
## - すべての操作は「全部成功するか、何も変えないか」（原子的）。複製・負数・上限超過をここで防ぐ。
## - 使用（use）は満腹度などの効果適用と個数減少を 1 回で行い、効果適用に失敗したら個数を減らさない。

signal changed

var _counts: Dictionary = {}   # item_id -> int
var _order: Array[String] = [] # 表示順（入手順）


func get_max_weight_kg() -> float:
	return maxf(LifeData.num("inventory.max_weight_kg", 10.0), 0.0)


func get_slot_count() -> int:
	return maxi(LifeData.integer("inventory.slot_count", 8), 1)


func get_count(item_id: String) -> int:
	return int(_counts.get(item_id, 0))


func get_item_ids() -> Array[String]:
	var out: Array[String] = []
	for id in _order:
		if get_count(id) > 0:
			out.append(id)
	return out


func get_total_weight_kg() -> float:
	var w: float = 0.0
	for id in _counts.keys():
		w += LifeData.item_weight(str(id)) * float(_counts[id])
	return w


func get_used_slots() -> int:
	return get_item_ids().size()


func is_empty() -> bool:
	return get_used_slots() == 0


## 追加できるか（理由キー付き）。n 個すべて入る場合だけ ok
func can_add(item_id: String, n: int = 1) -> Dictionary:
	if n <= 0:
		return {"ok": false, "reason_key": "INV_ERR_BAD_AMOUNT"}
	if LifeData.item(item_id).is_empty():
		return {"ok": false, "reason_key": "INV_ERR_UNKNOWN_ITEM"}
	var cur: int = get_count(item_id)
	if cur == 0 and get_used_slots() >= get_slot_count():
		return {"ok": false, "reason_key": "INV_ERR_NO_SLOT"}
	if cur + n > LifeData.item_max_stack(item_id):
		return {"ok": false, "reason_key": "INV_ERR_STACK_FULL"}
	if get_total_weight_kg() + LifeData.item_weight(item_id) * float(n) > get_max_weight_kg() + 0.0001:
		return {"ok": false, "reason_key": "INV_ERR_TOO_HEAVY"}
	return {"ok": true, "reason_key": ""}


func add(item_id: String, n: int = 1) -> Dictionary:
	var chk: Dictionary = can_add(item_id, n)
	if not bool(chk["ok"]):
		return chk
	_counts[item_id] = get_count(item_id) + n
	if not _order.has(item_id):
		_order.append(item_id)
	changed.emit()
	return {"ok": true, "reason_key": "", "added": n}


func remove(item_id: String, n: int = 1) -> Dictionary:
	if n <= 0:
		return {"ok": false, "reason_key": "INV_ERR_BAD_AMOUNT"}
	var cur: int = get_count(item_id)
	if cur < n:
		return {"ok": false, "reason_key": "INV_ERR_NOT_ENOUGH"}
	_set_count(item_id, cur - n)
	changed.emit()
	return {"ok": true, "reason_key": "", "removed": n}


## 使う（食べる・飲む）。stats に効果を適用し、成功したときだけ 1 個減らす。
## 効果がまったく得られない（満腹度が満タンの食べ物など）場合は使用せず理由を返す（無駄遣いの防止）。
func use(item_id: String, stats: LifeStats) -> Dictionary:
	if get_count(item_id) <= 0:
		return {"ok": false, "reason_key": "INV_ERR_NOT_ENOUGH"}
	if stats == null:
		return {"ok": false, "reason_key": "INV_ERR_CANNOT_USE"}
	var effects: Dictionary = LifeData.item_effects(item_id)
	if effects.is_empty():
		return {"ok": false, "reason_key": "INV_ERR_CANNOT_USE"}
	if _would_waste(effects, stats):
		return {"ok": false, "reason_key": "INV_ERR_ALREADY_FULL"}
	var applied: Dictionary = stats.apply_effects(effects)
	_set_count(item_id, get_count(item_id) - 1)
	changed.emit()
	return {"ok": true, "reason_key": "", "applied": applied}


static func _would_waste(effects: Dictionary, stats: LifeStats) -> bool:
	var gains: bool = false
	if float(effects.get("satiety", 0.0)) > 0.0 and stats.satiety < LifeStats.MAX_VALUE:
		gains = true
	if float(effects.get("hydration", 0.0)) > 0.0 and stats.hydration < LifeStats.MAX_VALUE:
		gains = true
	if float(effects.get("fatigue", 0.0)) < 0.0 and stats.fatigue > 0.0:
		gains = true
	return not gains


func discard(item_id: String, n: int = 1) -> Dictionary:
	return remove(item_id, n)


func clear() -> void:
	_counts.clear()
	_order.clear()
	changed.emit()


func _set_count(item_id: String, value: int) -> void:
	if value <= 0:
		_counts.erase(item_id)
		_order.erase(item_id)
	else:
		_counts[item_id] = value


func export_state() -> Dictionary:
	var items: Dictionary = {}
	for id in get_item_ids():
		items[id] = get_count(id)
	return {"items": items, "order": get_item_ids()}


## 壊れた値（未知の商品・負数・型違い・容量超過）は捨てる。容量を超える分は後ろの商品から削る（決定的）。
func restore_state(d: Dictionary) -> void:
	_counts.clear()
	_order.clear()
	var raw: Variant = d.get("items", {})
	var order_raw: Variant = d.get("order", [])
	var ids: Array[String] = []
	if order_raw is Array:
		for v in order_raw:
			if raw is Dictionary and (raw as Dictionary).has(str(v)) and not ids.has(str(v)):
				ids.append(str(v))
	if raw is Dictionary:
		for k in (raw as Dictionary).keys():
			if not ids.has(str(k)):
				ids.append(str(k))
	for id in ids:
		if LifeData.item(id).is_empty():
			continue
		var cv: Variant = (raw as Dictionary).get(id, 0)
		if not (cv is int or cv is float):
			continue
		var n: int = clampi(int(cv), 0, LifeData.item_max_stack(id))
		if n <= 0 or get_used_slots() >= get_slot_count():
			continue
		# 容量内に収まる個数だけ入れる
		while n > 0 and get_total_weight_kg() + LifeData.item_weight(id) * float(n) > get_max_weight_kg() + 0.0001:
			n -= 1
		if n > 0:
			_counts[id] = n
			_order.append(id)
	changed.emit()
