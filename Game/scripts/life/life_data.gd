class_name LifeData
extends RefCounted
## Phase 9-F のデータ駆動バランス値（res://resources/life/life_balance.json）の読み込み口。
## 数値・商品・案件・料金はすべて JSON 側に置き、コードへ直書きしない（拡張は JSON の追記だけで済む）。
## 読み込めない・欠けた項目は安全な既定値へ落とす（例外・NaN を出さない）。

const PATH: String = "res://resources/life/life_balance.json"

static var _cache: Dictionary = {}
static var _loaded: bool = false


static func data() -> Dictionary:
	if not _loaded:
		_loaded = true
		_cache = _load(PATH)
	return _cache


## テスト用: 別データで差し替える / 読み直す
static func reload(path: String = PATH) -> void:
	_loaded = true
	_cache = _load(path)


static func _load(path: String) -> Dictionary:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_warning("LifeData: cannot open %s" % path)
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if parsed is Dictionary:
		return parsed as Dictionary
	push_warning("LifeData: invalid JSON %s" % path)
	return {}


## "a.b.c" 形式のパスで取り出す。無ければ fallback
static func get_path_value(path: String, fallback: Variant = null) -> Variant:
	var cur: Variant = data()
	for key in path.split("."):
		if cur is Dictionary and (cur as Dictionary).has(key):
			cur = (cur as Dictionary)[key]
		else:
			return fallback
	return cur


static func num(path: String, fallback: float = 0.0) -> float:
	var v: Variant = get_path_value(path, fallback)
	if v is int or v is float:
		var f: float = float(v)
		return f if is_finite(f) else fallback
	return fallback


static func integer(path: String, fallback: int = 0) -> int:
	return int(round(num(path, float(fallback))))


static func dict(path: String) -> Dictionary:
	var v: Variant = get_path_value(path, {})
	return v as Dictionary if v is Dictionary else {}


## 商品 ID → 定義（無ければ空）
static func item(item_id: String) -> Dictionary:
	var items: Dictionary = dict("items")
	var d: Variant = items.get(item_id, {})
	return d as Dictionary if d is Dictionary else {}


static func item_ids() -> Array[String]:
	var out: Array[String] = []
	for k in dict("items").keys():
		out.append(str(k))
	return out


static func item_effects(item_id: String) -> Dictionary:
	var e: Variant = item(item_id).get("effects", {})
	return e as Dictionary if e is Dictionary else {}


static func item_weight(item_id: String) -> float:
	return maxf(float(item(item_id).get("weight_kg", 0.0)), 0.0)


static func item_price(item_id: String) -> int:
	return maxi(int(item(item_id).get("price", 0)), 0)


static func item_max_stack(item_id: String) -> int:
	return maxi(int(item(item_id).get("max_stack", 1)), 1)


static func shop_stock(facility_id: String) -> Array[String]:
	var out: Array[String] = []
	var shops: Dictionary = dict("shops")
	var s: Variant = shops.get(facility_id, {})
	if s is Dictionary:
		for id in (s as Dictionary).get("stock", []):
			if not item(str(id)).is_empty():
				out.append(str(id))
	return out


static func cargo_capacity(vehicle_id: String) -> Dictionary:
	var by_v: Dictionary = dict("cargo.by_vehicle")
	var d: Variant = by_v.get(vehicle_id, null)
	if d is Dictionary:
		return d as Dictionary
	return dict("cargo.default")


static func job_ids() -> Array[String]:
	var out: Array[String] = []
	for k in dict("delivery.jobs").keys():
		out.append(str(k))
	return out


static func job(job_id: String) -> Dictionary:
	var jobs: Dictionary = dict("delivery.jobs")
	var j: Variant = jobs.get(job_id, {})
	return j as Dictionary if j is Dictionary else {}
