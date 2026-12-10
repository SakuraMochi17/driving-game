class_name FacilityWorldBuilder
extends Node3D
## 施設定義からテストワールド上の簡易施設を生成する（Phase 9-D）
## - 建物（StaticBody3D・Layer 1）、入口、看板（Label3D・翻訳キー）、駐車枠（見た目のみ・衝突なし）、InteractableTarget。
## - 見た目の作り込みは対象外。既存建物を使う施設（building_size = ZERO）は看板・駐車枠・操作点だけを置く。
## - 進入路（access_road_*）は道路網の持ち主（TestWorldBuilder.add_access_road）へ委譲し、路面判定・道路復帰と同じ道路データに載せる。

var _targets: Dictionary = {}
var _bodies: Dictionary = {}
var _mat_cache: Dictionary = {}


func build(registry: FacilityRegistry, road_network: Object = null) -> void:
	for child in get_children():
		child.queue_free()
	_targets.clear()
	_bodies.clear()
	if registry == null:
		return
	for def in registry.get_all():
		_build_facility(def)
		if def.has_access_road() and road_network != null and road_network.has_method("add_access_road"):
			road_network.call("add_access_road", "Access_%s" % def.facility_id, def.access_road_from, def.access_road_to, def.access_road_width_m)


func get_target(facility_id: String) -> InteractableTarget:
	return _targets.get(facility_id, null) as InteractableTarget


func get_building_body(facility_id: String) -> StaticBody3D:
	return _bodies.get(facility_id, null) as StaticBody3D


func get_targets() -> Array[InteractableTarget]:
	var out: Array[InteractableTarget] = []
	for t in _targets.values():
		out.append(t as InteractableTarget)
	return out


func _build_facility(def: FacilityDefinition) -> void:
	var root := Node3D.new()
	root.name = "Facility_%s" % def.facility_id
	add_child(root)

	var body: StaticBody3D = null
	if def.has_building():
		body = StaticBody3D.new()
		body.name = "Building"
		body.collision_layer = 1
		body.collision_mask = 0
		body.position = def.world_position + Vector3(0.0, def.building_size.y * 0.5, 0.0)
		body.rotation.y = deg_to_rad(def.yaw_deg)
		var col := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = def.building_size
		col.shape = shape
		body.add_child(col)
		_add_box(body, "Walls", def.building_size, Vector3.ZERO, _mat(def.building_color))
		_add_box(body, "Roof", Vector3(def.building_size.x + 0.4, 0.3, def.building_size.z + 0.4), Vector3(0.0, def.building_size.y * 0.5 + 0.15, 0.0), _mat(Color(0.32, 0.3, 0.3)))
		root.add_child(body)
		_bodies[def.facility_id] = body

	# 入口（インタラクション位置から建物側へ寄せた扉パネル）
	var front_dir := Vector3(def.interaction_position.x - def.world_position.x, 0.0, def.interaction_position.z - def.world_position.z)
	front_dir = front_dir.normalized() if front_dir.length() > 0.01 else Vector3.FORWARD
	var face_yaw: float = atan2(front_dir.x, front_dir.z)
	if def.has_building():
		var door := _add_box(root, "Entrance", Vector3(1.8, 2.3, 0.08), def.interaction_position - front_dir * 0.62 + Vector3.UP * 1.15, _mat(Color(0.18, 0.24, 0.3)))
		door.rotation.y = face_yaw
		var mat_line := _mat(Color(0.95, 0.95, 0.95))
		var step := _add_box(root, "EntranceStep", Vector3(2.4, 0.04, 1.2), def.interaction_position + Vector3.UP * 0.02, mat_line)
		step.rotation.y = face_yaw

	if def.build_sign:
		var sign := Label3D.new()
		sign.name = "Sign"
		sign.text = def.display_name_key # Label3D は自動翻訳（言語切替にも追従）
		sign.font_size = 56
		sign.pixel_size = 0.01
		sign.outline_size = 10
		sign.modulate = Color(1.0, 0.97, 0.86)
		sign.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
		var sign_h: float = (def.building_size.y + 0.9) if def.has_building() else 3.4
		sign.position = def.interaction_position - front_dir * 0.7 + Vector3.UP * sign_h
		root.add_child(sign)

	if def.has_vehicle_parking and def.build_parking_marking:
		var pad := Node3D.new()
		pad.name = "ParkingSpot"
		pad.position = def.vehicle_park_position
		pad.rotation.y = deg_to_rad(def.vehicle_park_yaw_deg)
		root.add_child(pad)
		var line_mat := _mat(Color(0.95, 0.95, 0.95))
		_add_box(pad, "LineL", Vector3(0.12, 0.012, 5.2), Vector3(-1.35, 0.028, 0.0), line_mat)
		_add_box(pad, "LineR", Vector3(0.12, 0.012, 5.2), Vector3(1.35, 0.028, 0.0), line_mat)
		_add_box(pad, "LineB", Vector3(2.82, 0.012, 0.12), Vector3(0.0, 0.028, -2.6), line_mat)

	var target := InteractableTarget.new()
	target.name = "InteractionPoint"
	target.target_id = def.facility_id
	target.target_type = def.facility_type
	target.display_name_key = def.display_name_key
	target.max_distance_m = def.interaction_radius_m
	target.enabled = def.enabled
	target.payload = {"facility_id": def.facility_id}
	target.position = def.interaction_position
	if body != null:
		target.add_owned_collider(body)
	root.add_child(target)
	_targets[def.facility_id] = target


func _add_box(parent: Node3D, node_name: String, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


func _mat(color: Color) -> StandardMaterial3D:
	var key: String = color.to_html()
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.85
	_mat_cache[key] = m
	return m
