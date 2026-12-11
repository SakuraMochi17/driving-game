class_name InteriorManager
extends Node3D
## 施設の室内（Phase 9-F）。屋外ワールドとは別の「室内ポケット」を、ワールド外れ（x = 3000 m〜）に施設ごとに 1 部屋ずつ作る。
## - 入退館: 入口の InteractableTarget → enter() で室内入口へ、室内の出口ドア → exit() で施設入口前へ。
##   マップ拡張時も屋外の地形に依存しない（建物の中を屋外に実体化しない）。扉・床・壁は簡易モデル。
## - サービスは入口ではなく室内のカウンター・設備（カウンター / 商品棚 / レジ / ベッド / 冷蔵庫）で受ける。
## - 交通 AI・歩行者・駐車車両は屋外にしかいないため、室内へは影響しない。
## - 室内の位置は current_facility_id と出入口の位置で表せる（9-G のセーブ対象。ロード時は施設の入口前へ戻す）。

const ORIGIN := Vector3(3000.0, 0.0, 0.0)
const SPACING_M: float = 40.0
const ROOM_HALF_X: float = 6.0
const ROOM_HALF_Z: float = 5.0
const ROOM_HEIGHT: float = 3.4
const WALL_T: float = 0.3

const INTERIOR_TYPES: Array[String] = [
	FacilityDefinition.TYPE_HOME, FacilityDefinition.TYPE_CONVENIENCE_STORE, FacilityDefinition.TYPE_HOSPITAL,
	FacilityDefinition.TYPE_LODGING, FacilityDefinition.TYPE_REPAIR_SHOP, FacilityDefinition.TYPE_DELIVERY_DEPOT,
]

## 入っている施設。室内灯は「今いる部屋」だけ点ける（常時 6 灯が有効だと、屋外の描画でもライト処理が増えるため）
var current_facility_id: String = "":
	set(v):
		current_facility_id = v
		_update_room_lights()
var _rooms: Dictionary = {}
var _targets: Array[InteractableTarget] = []
var _mat_cache: Dictionary = {}


func _update_room_lights() -> void:
	for fid in _rooms.keys():
		var room: Node = get_node_or_null("Interior_%s" % fid)
		var lamp: Node = room.get_node_or_null("RoomLight") if room != null else null
		if lamp is Light3D:
			(lamp as Light3D).visible = (str(fid) == current_facility_id)


static func has_interior(def: FacilityDefinition) -> bool:
	return def != null and INTERIOR_TYPES.has(def.facility_type)


func build(registry: FacilityRegistry) -> void:
	for c in get_children():
		c.queue_free()
	_rooms.clear()
	_targets.clear()
	var idx: int = 0
	for def in registry.get_all():
		if has_interior(def):
			_build_room(def, idx)
			idx += 1


func get_targets() -> Array[InteractableTarget]:
	return _targets


func is_inside() -> bool:
	return current_facility_id != ""


func get_room_origin(facility_id: String) -> Vector3:
	return (_rooms.get(facility_id, {}) as Dictionary).get("origin", Vector3.ZERO)


## プレイヤーの室内入口位置（出口ドアの手前、カウンターのほうを向く）
func get_entry_transform(facility_id: String) -> Transform3D:
	var o: Vector3 = get_room_origin(facility_id)
	return Transform3D(Basis.IDENTITY, o + Vector3(2.4, 0.08, ROOM_HALF_Z - 1.4))


func get_entry_yaw_rad() -> float:
	return deg_to_rad(15.0) # -Z（カウンター側）をやや左へ向ける


func is_in_room_bounds(facility_id: String, p: Vector3) -> bool:
	var o: Vector3 = get_room_origin(facility_id)
	return absf(p.x - o.x) <= ROOM_HALF_X and absf(p.z - o.z) <= ROOM_HALF_Z and p.y > -1.0 and p.y < ROOM_HEIGHT + 1.0


func _mat(color: Color) -> StandardMaterial3D:
	var key: String = color.to_html()
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.9
	_mat_cache[key] = m
	return m


func _box(parent: Node3D, node_name: String, size: Vector3, pos: Vector3, color: Color, solid: bool = true) -> Node3D:
	var holder: Node3D
	if solid:
		var sb := StaticBody3D.new()
		sb.collision_layer = 1
		sb.collision_mask = 0
		var col := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = size
		col.shape = shape
		sb.add_child(col)
		holder = sb
	else:
		holder = Node3D.new()
	holder.name = node_name
	holder.position = pos
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = _mat(color)
	holder.add_child(mi)
	parent.add_child(holder)
	return holder


func _label(parent: Node3D, text_key: String, pos: Vector3, size_px: int = 48) -> void:
	var l := Label3D.new()
	l.text = text_key # Label3D は自動翻訳
	l.font_size = size_px
	l.pixel_size = 0.008
	l.outline_size = 8
	l.modulate = Color(1.0, 0.97, 0.86)
	l.position = pos
	parent.add_child(l)


func _target(room: Node3D, def: FacilityDefinition, target_id: String, action: String, title_key: String, action_key: String, local_pos: Vector3, collider: Node3D = null, radius: float = 2.3) -> InteractableTarget:
	var t := InteractableTarget.new()
	t.name = "T_" + target_id
	t.target_id = "%s:%s" % [def.facility_id, target_id]
	t.target_type = "interior"
	t.display_name_key = title_key
	t.action_key = action_key
	t.max_distance_m = radius
	t.aim_height_m = 1.0
	t.payload = {"interior_action": action, "facility_id": def.facility_id}
	t.position = local_pos
	if collider is CollisionObject3D:
		t.add_owned_collider(collider as CollisionObject3D)
	room.add_child(t)
	_targets.append(t)
	return t


func _build_room(def: FacilityDefinition, index: int) -> void:
	var origin: Vector3 = ORIGIN + Vector3(float(index) * SPACING_M, 0.0, 0.0)
	var room := Node3D.new()
	room.name = "Interior_%s" % def.facility_id
	room.position = origin
	add_child(room)
	_rooms[def.facility_id] = {"origin": origin}
	var wall := Color(0.78, 0.8, 0.76)
	var floor_c := Color(0.62, 0.58, 0.52)
	_box(room, "Floor", Vector3(ROOM_HALF_X * 2.0 + 1.0, 0.2, ROOM_HALF_Z * 2.0 + 1.0), Vector3(0, -0.1, 0), floor_c)
	_box(room, "Ceiling", Vector3(ROOM_HALF_X * 2.0 + 1.0, 0.2, ROOM_HALF_Z * 2.0 + 1.0), Vector3(0, ROOM_HEIGHT + 0.1, 0), Color(0.9, 0.9, 0.88))
	_box(room, "WallN", Vector3(ROOM_HALF_X * 2.0, ROOM_HEIGHT, WALL_T), Vector3(0, ROOM_HEIGHT * 0.5, -ROOM_HALF_Z), wall)
	_box(room, "WallS", Vector3(ROOM_HALF_X * 2.0, ROOM_HEIGHT, WALL_T), Vector3(0, ROOM_HEIGHT * 0.5, ROOM_HALF_Z), wall)
	_box(room, "WallW", Vector3(WALL_T, ROOM_HEIGHT, ROOM_HALF_Z * 2.0), Vector3(-ROOM_HALF_X, ROOM_HEIGHT * 0.5, 0), wall)
	_box(room, "WallE", Vector3(WALL_T, ROOM_HEIGHT, ROOM_HALF_Z * 2.0), Vector3(ROOM_HALF_X, ROOM_HEIGHT * 0.5, 0), wall)
	var lamp := OmniLight3D.new()
	lamp.name = "RoomLight"
	lamp.position = Vector3(0, ROOM_HEIGHT - 0.4, 0)
	lamp.omni_range = 16.0
	lamp.light_energy = 1.4
	lamp.shadow_enabled = false
	lamp.visible = (def.facility_id == current_facility_id)
	room.add_child(lamp)
	_label(room, def.display_name_key, Vector3(0, 2.7, -ROOM_HALF_Z + 0.25), 56)
	# 出口ドア（南壁の東寄り）
	var door := _box(room, "ExitDoor", Vector3(1.6, 2.2, 0.12), Vector3(3.4, 1.1, ROOM_HALF_Z - 0.2), Color(0.2, 0.3, 0.4))
	_target(room, def, "exit", "exit", "INTERIOR_EXIT", "INTERACT_ACTION_EXIT", Vector3(3.4, 0.0, ROOM_HALF_Z - 1.0), door, 2.6)
	match def.facility_type:
		FacilityDefinition.TYPE_CONVENIENCE_STORE:
			_build_store(room, def)
		FacilityDefinition.TYPE_HOME:
			_build_home(room, def)
		FacilityDefinition.TYPE_LODGING:
			_build_counter(room, def, "reception", "INTERIOR_RECEPTION", "INTERACT_ACTION_USE", true)
			_build_bed(room, def, Vector3(-3.6, 0.0, 2.0), "bed_lodging", "INTERIOR_BED_LODGING")
		_:
			var title: String = "INTERIOR_RECEPTION"
			if def.facility_type == FacilityDefinition.TYPE_REPAIR_SHOP:
				title = "INTERIOR_SERVICE_DESK"
			elif def.facility_type == FacilityDefinition.TYPE_DELIVERY_DEPOT:
				title = "INTERIOR_DEPOT_COUNTER"
			_build_counter(room, def, "counter", title, "INTERACT_ACTION_USE", true)


func _build_counter(room: Node3D, def: FacilityDefinition, action: String, title_key: String, action_key: String, with_clerk: bool) -> void:
	var counter := _box(room, "Counter", Vector3(5.0, 1.0, 0.9), Vector3(0, 0.5, -2.4), Color(0.66, 0.55, 0.42))
	_box(room, "CounterTop", Vector3(5.2, 0.08, 1.0), Vector3(0, 1.02, -2.4), Color(0.74, 0.66, 0.52), false)
	if with_clerk:
		_box(room, "ClerkBody", Vector3(0.55, 0.9, 0.3), Vector3(0, 1.45, -3.3), Color(0.35, 0.5, 0.65), false)
		_box(room, "ClerkHead", Vector3(0.3, 0.3, 0.3), Vector3(0, 2.1, -3.3), Color(0.85, 0.68, 0.55), false)
	_target(room, def, "counter", action, title_key, action_key, Vector3(0, 0.0, -1.5), counter, 2.4)


func _build_store(room: Node3D, def: FacilityDefinition) -> void:
	var counter := _box(room, "Counter", Vector3(3.0, 1.0, 0.9), Vector3(2.0, 0.5, -2.4), Color(0.66, 0.55, 0.42))
	_box(room, "ClerkBody", Vector3(0.55, 0.9, 0.3), Vector3(2.0, 1.45, -3.3), Color(0.3, 0.55, 0.45), false)
	_box(room, "ClerkHead", Vector3(0.3, 0.3, 0.3), Vector3(2.0, 2.1, -3.3), Color(0.85, 0.68, 0.55), false)
	_target(room, def, "register", "register", "INTERIOR_REGISTER", "INTERACT_ACTION_REGISTER", Vector3(2.0, 0.0, -1.5), counter, 2.4)
	for i in range(2):
		var x: float = -3.2 + float(i) * 2.2
		var shelf := _box(room, "Shelf%d" % i, Vector3(1.8, 1.8, 0.6), Vector3(x, 0.9, -3.8), Color(0.82, 0.82, 0.86))
		for r in range(3):
			_box(room, "Goods%d_%d" % [i, r], Vector3(1.6, 0.25, 0.4), Vector3(x, 0.4 + float(r) * 0.55, -3.5), [Color(0.9, 0.4, 0.3), Color(0.4, 0.7, 0.9), Color(0.9, 0.8, 0.3)][r], false)
		_target(room, def, "shelf%d" % i, "shelf", "INTERIOR_SHELF", "INTERACT_ACTION_SHELF", Vector3(x, 0.0, -2.8), shelf, 2.2)


func _build_home(room: Node3D, def: FacilityDefinition) -> void:
	_build_bed(room, def, Vector3(-3.6, 0.0, -2.8), "bed_home", "INTERIOR_BED_HOME")
	var table := _box(room, "Table", Vector3(2.0, 0.8, 1.0), Vector3(2.2, 0.4, -3.2), Color(0.6, 0.45, 0.3))
	_target(room, def, "table", "home_table", "INTERIOR_HOME_TABLE", "INTERACT_ACTION_USE", Vector3(2.2, 0.0, -2.3), table, 2.2)


func _build_bed(room: Node3D, def: FacilityDefinition, pos: Vector3, action: String, title_key: String) -> void:
	var bed := _box(room, "Bed", Vector3(1.4, 0.5, 2.2), pos + Vector3(0, 0.25, 0), Color(0.55, 0.6, 0.78))
	_box(room, "Pillow", Vector3(1.0, 0.15, 0.4), pos + Vector3(0, 0.58, -0.8), Color(0.95, 0.95, 0.95), false)
	_target(room, def, action, action, title_key, "INTERACT_ACTION_SLEEP", pos + Vector3(1.5, 0.0, 0.0), bed, 2.4)
