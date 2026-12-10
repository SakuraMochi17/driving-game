class_name SpatialHash2D
extends RefCounted
## XZ 平面の簡易空間ハッシュ。毎フレーム rebuild() し、近傍検索で総当たりを避ける。

var cell_size: float = 16.0
var _cells: Dictionary = {}


func _init(p_cell_size: float = 16.0) -> void:
	cell_size = maxf(p_cell_size, 1.0)


func clear() -> void:
	_cells.clear()


func cell_of(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / cell_size), floori(p.z / cell_size))


func insert(item: Variant, p: Vector3) -> void:
	var c: Vector2i = cell_of(p)
	if not _cells.has(c):
		_cells[c] = []
	(_cells[c] as Array).append(item)


## 半径内のセルに入っている要素（候補）を返す。正確な距離判定は呼び出し側で行う。
func query(p: Vector3, radius: float) -> Array:
	var out: Array = []
	var r: int = int(ceil(radius / cell_size))
	var c: Vector2i = cell_of(p)
	for dx in range(-r, r + 1):
		for dz in range(-r, r + 1):
			var key := Vector2i(c.x + dx, c.y + dz)
			if _cells.has(key):
				out.append_array(_cells[key] as Array)
	return out


func get_cell_count() -> int:
	return _cells.size()
