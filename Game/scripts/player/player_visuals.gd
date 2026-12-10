class_name PlayerVisuals
extends Node3D
## 簡易人型 3D モデルと動作表現（Phase 9-B）
## - Godot プリミティブメッシュによる自作モデル（追加ライセンス不要）
## - 頭部パーツには「所有者の視点で隠す」印を付ける。既定はすべて RenderLayers.COMMON（歩行者 NPC は常に頭部を描画）。
##   プレイヤー本人だけが set_self_view_hidden(true) で頭部を OWN_HEAD_HIDDEN（レイヤー 3）へ移し、
##   徒歩一人称カメラで自分の頭部が視界を遮らないようにする（Phase 9-E 最終補修。旧仕様は頭部を常にレイヤー 2 に置いており、
##   同じモデルを使う NPC の頭部が運転席カメラから消えていた）
## - 待機 / 歩行 / 走行 / ジャンプ / 落下 に応じた簡易モーションを表現する

const LAYER_COMMON: int = RenderLayers.COMMON
## 頭部は印付きで COMMON に作る（所有者のみ set_self_view_hidden で移す）
const LAYER_HEAD: int = RenderLayers.COMMON

## Phase 9-E: 歩行者 NPC で同じモデルを色違いで使うための上着・ズボン色（既定値はプレイヤーと同じ）
@export var jacket_color: Color = Color(0.18, 0.42, 0.68)
@export var pants_color: Color = Color(0.18, 0.20, 0.25)

var _is_built: bool = false
var _self_view_hidden: bool = false
var _body_pivot: Node3D
var _head_pivot: Node3D
var _left_arm_pivot: Node3D
var _right_arm_pivot: Node3D
var _left_leg_pivot: Node3D
var _right_leg_pivot: Node3D

var _gait_phase: float = 0.0
var _current_facing_yaw: float = 0.0


func _ready() -> void:
	build_visuals()


func build_visuals() -> void:
	if _is_built:
		return
	_is_built = true

	var skin_mat := StandardMaterial3D.new()
	skin_mat.albedo_color = Color(0.92, 0.77, 0.65)
	skin_mat.roughness = 0.75

	var jacket_mat := StandardMaterial3D.new()
	jacket_mat.albedo_color = jacket_color
	jacket_mat.roughness = 0.72

	var shirt_mat := StandardMaterial3D.new()
	shirt_mat.albedo_color = Color(0.86, 0.88, 0.90)
	shirt_mat.roughness = 0.80

	var pants_mat := StandardMaterial3D.new()
	pants_mat.albedo_color = pants_color
	pants_mat.roughness = 0.85

	var shoe_mat := StandardMaterial3D.new()
	shoe_mat.albedo_color = Color(0.10, 0.10, 0.12)
	shoe_mat.roughness = 0.65

	var hair_mat := StandardMaterial3D.new()
	hair_mat.albedo_color = Color(0.16, 0.13, 0.11)
	hair_mat.roughness = 0.85

	_body_pivot = Node3D.new()
	_body_pivot.name = "BodyPivot"
	add_child(_body_pivot)

	# 胴体（合計高さ 1.70m 基準: 股下 ~0.78m, 胴 0.78..1.38m, 頭 1.40..1.70m）
	_add_box(_body_pivot, "TorsoChest", Vector3(0.36, 0.46, 0.22), Vector3(0.0, 1.15, 0.0), jacket_mat, LAYER_COMMON)
	_add_box(_body_pivot, "TorsoPelvis", Vector3(0.32, 0.16, 0.20), Vector3(0.0, 0.84, 0.0), pants_mat, LAYER_COMMON)
	_add_box(_body_pivot, "InnerShirt", Vector3(0.16, 0.24, 0.23), Vector3(0.0, 1.24, 0.01), shirt_mat, LAYER_COMMON)

	# 頭部（印付き。プレイヤー本人のときだけ一人称カメラから隠す）
	_head_pivot = Node3D.new()
	_head_pivot.name = "HeadPivot"
	_head_pivot.position = Vector3(0.0, 1.40, 0.0)
	_body_pivot.add_child(_head_pivot)

	RenderLayers.mark_self_hidden(_add_cylinder(_head_pivot, "Neck", 0.055, 0.10, Vector3(0.0, 0.03, 0.0), skin_mat, LAYER_HEAD))
	var head_mesh := MeshInstance3D.new()
	head_mesh.name = "Head"
	var sphere := SphereMesh.new()
	sphere.radius = 0.125
	sphere.height = 0.25
	sphere.radial_segments = 14
	sphere.rings = 10
	head_mesh.mesh = sphere
	head_mesh.position = Vector3(0.0, 0.16, 0.0)
	head_mesh.material_override = skin_mat
	head_mesh.layers = LAYER_HEAD
	RenderLayers.mark_self_hidden(head_mesh)
	_head_pivot.add_child(head_mesh)

	# 髪・目線向きガイド（-Z を正面として識別できるように配置）
	RenderLayers.mark_self_hidden(_add_box(_head_pivot, "HairCap", Vector3(0.24, 0.11, 0.24), Vector3(0.0, 0.23, 0.01), hair_mat, LAYER_HEAD))
	RenderLayers.mark_self_hidden(_add_box(_head_pivot, "FaceVisor", Vector3(0.16, 0.045, 0.04), Vector3(0.0, 0.17, -0.115), shoe_mat, LAYER_HEAD))
	if _self_view_hidden:
		RenderLayers.apply_self_hidden(self, true, RenderLayers.OWN_HEAD_HIDDEN)

	# 左右の腕（肩位置 y = 1.34）
	_left_arm_pivot = Node3D.new()
	_left_arm_pivot.name = "LeftArmPivot"
	_left_arm_pivot.position = Vector3(-0.24, 1.34, 0.0)
	_body_pivot.add_child(_left_arm_pivot)
	_add_capsule(_left_arm_pivot, "LeftArmUpper", 0.055, 0.34, Vector3(0.0, -0.16, 0.0), jacket_mat, LAYER_COMMON)
	_add_capsule(_left_arm_pivot, "LeftArmFore", 0.045, 0.28, Vector3(0.0, -0.40, 0.0), skin_mat, LAYER_COMMON)

	_right_arm_pivot = Node3D.new()
	_right_arm_pivot.name = "RightArmPivot"
	_right_arm_pivot.position = Vector3(0.24, 1.34, 0.0)
	_body_pivot.add_child(_right_arm_pivot)
	_add_capsule(_right_arm_pivot, "RightArmUpper", 0.055, 0.34, Vector3(0.0, -0.16, 0.0), jacket_mat, LAYER_COMMON)
	_add_capsule(_right_arm_pivot, "RightArmFore", 0.045, 0.28, Vector3(0.0, -0.40, 0.0), skin_mat, LAYER_COMMON)

	# 左右の脚（股関節位置 y = 0.76）
	_left_leg_pivot = Node3D.new()
	_left_leg_pivot.name = "LeftLegPivot"
	_left_leg_pivot.position = Vector3(-0.10, 0.76, 0.0)
	_body_pivot.add_child(_left_leg_pivot)
	_add_capsule(_left_leg_pivot, "LeftLeg", 0.070, 0.68, Vector3(0.0, -0.34, 0.0), pants_mat, LAYER_COMMON)
	_add_box(_left_leg_pivot, "LeftShoe", Vector3(0.11, 0.08, 0.22), Vector3(0.0, -0.72, -0.04), shoe_mat, LAYER_COMMON)

	_right_leg_pivot = Node3D.new()
	_right_leg_pivot.name = "RightLegPivot"
	_right_leg_pivot.position = Vector3(0.10, 0.76, 0.0)
	_body_pivot.add_child(_right_leg_pivot)
	_add_capsule(_right_leg_pivot, "RightLeg", 0.070, 0.68, Vector3(0.0, -0.34, 0.0), pants_mat, LAYER_COMMON)
	_add_box(_right_leg_pivot, "RightShoe", Vector3(0.11, 0.08, 0.22), Vector3(0.0, -0.72, -0.04), shoe_mat, LAYER_COMMON)


func update_pose(
	delta: float,
	locomotion_state: int,
	horizontal_speed_mps: float,
	target_body_yaw_rad: float,
	immediate_yaw: bool = false
) -> void:
	if not _is_built:
		build_visuals()
	if _body_pivot == null:
		return

	if immediate_yaw or delta <= 0.0:
		_current_facing_yaw = target_body_yaw_rad
	else:
		_current_facing_yaw = lerp_angle(_current_facing_yaw, target_body_yaw_rad, clampf(delta * 12.0, 0.0, 1.0))
	_body_pivot.rotation.y = _current_facing_yaw

	var target_leg_l: float = 0.0
	var target_leg_r: float = 0.0
	var target_arm_l: float = 0.0
	var target_arm_r: float = 0.0
	var target_body_y: float = 0.0
	var target_head_pitch: float = 0.0

	# LocomotionState: 0=IDLE, 1=WALK, 2=RUN, 3=JUMP, 4=FALL
	match locomotion_state:
		1, 2:
			var is_run: bool = (locomotion_state == 2)
			var freq: float = 10.5 if is_run else 6.8
			var amp_leg: float = 0.68 if is_run else 0.42
			var amp_arm: float = 0.62 if is_run else 0.34
			var speed_factor: float = clampf(horizontal_speed_mps / (3.33 if is_run else 1.25), 0.25, 1.15)
			_gait_phase = fposmod(_gait_phase + delta * freq * speed_factor, TAU)
			var s: float = sin(_gait_phase)
			target_leg_l = s * amp_leg
			target_leg_r = -s * amp_leg
			target_arm_l = -s * amp_arm
			target_arm_r = s * amp_arm
			target_body_y = absf(cos(_gait_phase)) * (0.035 if is_run else 0.015)
		3:
			# ジャンプ上昇姿勢
			target_leg_l = 0.35
			target_leg_r = -0.22
			target_arm_l = -0.55
			target_arm_r = -0.45
			target_head_pitch = 0.08
		4:
			# 落下姿勢
			target_leg_l = 0.18
			target_leg_r = -0.15
			target_arm_l = -0.75
			target_arm_r = -0.75
			target_head_pitch = -0.06
		_:
			_gait_phase = 0.0

	var w: float = 1.0 if delta <= 0.0 else clampf(delta * 14.0, 0.0, 1.0)
	_body_pivot.position.y = lerpf(_body_pivot.position.y, target_body_y, w)
	if _left_leg_pivot != null:
		_left_leg_pivot.rotation.x = lerpf(_left_leg_pivot.rotation.x, target_leg_l, w)
	if _right_leg_pivot != null:
		_right_leg_pivot.rotation.x = lerpf(_right_leg_pivot.rotation.x, target_leg_r, w)
	if _left_arm_pivot != null:
		_left_arm_pivot.rotation.x = lerpf(_left_arm_pivot.rotation.x, target_arm_l, w)
	if _right_arm_pivot != null:
		_right_arm_pivot.rotation.x = lerpf(_right_arm_pivot.rotation.x, target_arm_r, w)
	if _head_pivot != null:
		_head_pivot.rotation.x = lerpf(_head_pivot.rotation.x, target_head_pitch, w)


func get_head_layer_mask() -> int:
	return RenderLayers.OWN_HEAD_HIDDEN if _self_view_hidden else RenderLayers.COMMON


## プレイヤー本人のモデルだけが true にする（頭部を徒歩一人称カメラから隠す）。NPC は false のまま
func set_self_view_hidden(enabled: bool) -> void:
	_self_view_hidden = enabled
	if _is_built:
		RenderLayers.apply_self_hidden(self, enabled, RenderLayers.OWN_HEAD_HIDDEN)


func is_self_view_hidden() -> bool:
	return _self_view_hidden


func get_body_forward_world() -> Vector3:
	if _body_pivot == null:
		return Vector3(0.0, 0.0, -1.0)
	var fwd: Vector3 = -_body_pivot.global_transform.basis.z
	fwd.y = 0.0
	return fwd.normalized() if fwd.length_squared() > 0.0001 else Vector3(0.0, 0.0, -1.0)


func get_body_facing_yaw_rad() -> float:
	return _current_facing_yaw


func get_part_names() -> PackedStringArray:
	return PackedStringArray([
		"TorsoChest", "TorsoPelvis", "HeadPivot",
		"LeftArmPivot", "RightArmPivot",
		"LeftLegPivot", "RightLegPivot",
	])


func _add_box(parent_node: Node3D, node_name: String, box_size: Vector3, pos: Vector3, mat: Material, layer_mask: int) -> MeshInstance3D:
	var inst := MeshInstance3D.new()
	inst.name = node_name
	var box := BoxMesh.new()
	box.size = box_size
	inst.mesh = box
	inst.position = pos
	inst.material_override = mat
	inst.layers = layer_mask
	parent_node.add_child(inst)
	return inst


func _add_capsule(parent_node: Node3D, node_name: String, radius: float, height: float, pos: Vector3, mat: Material, layer_mask: int) -> MeshInstance3D:
	var inst := MeshInstance3D.new()
	inst.name = node_name
	var cap := CapsuleMesh.new()
	cap.radius = radius
	cap.height = height
	cap.radial_segments = 10
	cap.rings = 4
	inst.mesh = cap
	inst.position = pos
	inst.material_override = mat
	inst.layers = layer_mask
	parent_node.add_child(inst)
	return inst


func _add_cylinder(parent_node: Node3D, node_name: String, radius: float, height: float, pos: Vector3, mat: Material, layer_mask: int) -> MeshInstance3D:
	var inst := MeshInstance3D.new()
	inst.name = node_name
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = height
	cyl.radial_segments = 10
	inst.mesh = cyl
	inst.position = pos
	inst.material_override = mat
	inst.layers = layer_mask
	parent_node.add_child(inst)
	return inst
