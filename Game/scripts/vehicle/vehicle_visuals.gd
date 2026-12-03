class_name VehicleVisuals
extends Node3D
## 車両の表示処理（車体・車輪・ライト等のプリミティブ構築と状態反映）
## 物理制御（VehicleController）から分離し、見た目の差し替えや外部モデル移行を容易にする。

var _brake_light_mat: StandardMaterial3D
var _reverse_light_mat: StandardMaterial3D
var _is_built: bool = false


func setup_visuals(_vehicle_root: Node3D, wheels: Array[VehicleWheel3D], wheel_radius: float) -> void:
	if _is_built:
		return
	_is_built = true
	_build_body_meshes()
	_build_wheel_meshes(wheels, wheel_radius)


func update_visuals(brake_lit: bool, reverse_lit: bool) -> void:
	if _brake_light_mat != null:
		_brake_light_mat.emission_enabled = brake_lit
		_brake_light_mat.emission_energy_multiplier = 2.5 if brake_lit else 0.0
	if _reverse_light_mat != null:
		_reverse_light_mat.emission_enabled = reverse_lit
		_reverse_light_mat.emission_energy_multiplier = 2.0 if reverse_lit else 0.0


func _build_body_meshes() -> void:
	var body_paint := StandardMaterial3D.new()
	body_paint.albedo_color = Color(0.16, 0.44, 0.72)
	body_paint.roughness = 0.35
	body_paint.metallic = 0.25

	var glass_mat := StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.12, 0.18, 0.24, 0.85)
	glass_mat.roughness = 0.12
	glass_mat.metallic = 0.1

	var trim_mat := StandardMaterial3D.new()
	trim_mat.albedo_color = Color(0.12, 0.12, 0.14)
	trim_mat.roughness = 0.8

	var headlight_mat := StandardMaterial3D.new()
	headlight_mat.albedo_color = Color(0.98, 0.96, 0.85)
	headlight_mat.emission_enabled = true
	headlight_mat.emission = Color(1.0, 0.96, 0.82)
	headlight_mat.emission_energy_multiplier = 1.4

	_brake_light_mat = StandardMaterial3D.new()
	_brake_light_mat.albedo_color = Color(0.75, 0.08, 0.08)
	_brake_light_mat.emission = Color(1.0, 0.12, 0.08)
	_brake_light_mat.emission_enabled = false

	_reverse_light_mat = StandardMaterial3D.new()
	_reverse_light_mat.albedo_color = Color(0.85, 0.85, 0.85)
	_reverse_light_mat.emission = Color(1.0, 1.0, 0.95)
	_reverse_light_mat.emission_enabled = false

	# ロアボディ（全長 3.95m, 全幅 1.68m, 高さ 0.62m）
	_add_box("LowerBody", Vector3(1.68, 0.62, 3.95), Vector3(0.0, 0.62, 0.0), body_paint)
	# キャビン（ハッチバック上部）
	_add_box("Cabin", Vector3(1.48, 0.56, 2.05), Vector3(0.0, 1.18, -0.22), body_paint)
	# フロント・リア・サイドウィンドウ風ブロック
	_add_box("WindshieldFront", Vector3(1.40, 0.44, 0.08), Vector3(0.0, 1.17, 0.81), glass_mat)
	_add_box("WindshieldRear", Vector3(1.36, 0.40, 0.08), Vector3(0.0, 1.18, -1.25), glass_mat)
	_add_box("SideWindows", Vector3(1.50, 0.38, 1.65), Vector3(0.0, 1.18, -0.22), glass_mat)
	# 前後バンパー
	_add_box("FrontBumper", Vector3(1.70, 0.24, 0.18), Vector3(0.0, 0.38, 1.96), trim_mat)
	_add_box("RearBumper", Vector3(1.70, 0.24, 0.18), Vector3(0.0, 0.38, -1.96), trim_mat)
	# ヘッドライト（+Z が前方）
	_add_box("HeadlightL", Vector3(0.32, 0.14, 0.08), Vector3(0.56, 0.68, 1.98), headlight_mat)
	_add_box("HeadlightR", Vector3(0.32, 0.14, 0.08), Vector3(-0.56, 0.68, 1.98), headlight_mat)
	# ブレーキランプ（-Z が後方）
	_add_box("BrakeLightL", Vector3(0.30, 0.14, 0.08), Vector3(0.56, 0.72, -1.98), _brake_light_mat)
	_add_box("BrakeLightR", Vector3(0.30, 0.14, 0.08), Vector3(-0.56, 0.72, -1.98), _brake_light_mat)
	# バックランプ
	_add_box("ReverseLight", Vector3(0.24, 0.10, 0.08), Vector3(0.0, 0.56, -1.98), _reverse_light_mat)


func _build_wheel_meshes(wheels: Array[VehicleWheel3D], wheel_radius: float) -> void:
	var tire_mat := StandardMaterial3D.new()
	tire_mat.albedo_color = Color(0.1, 0.1, 0.11)
	tire_mat.roughness = 0.88

	var rim_mat := StandardMaterial3D.new()
	rim_mat.albedo_color = Color(0.76, 0.78, 0.82)
	rim_mat.metallic = 0.6
	rim_mat.roughness = 0.3

	var spoke_mat := StandardMaterial3D.new()
	spoke_mat.albedo_color = Color(0.25, 0.27, 0.3)
	spoke_mat.roughness = 0.5

	for wheel in wheels:
		if wheel == null:
			continue
		var wheel_visual := Node3D.new()
		wheel_visual.name = "WheelMeshRoot"
		wheel.add_child(wheel_visual)

		# タイヤ本体（CylinderMesh の軸は Y なので Z 軸周りに 90 度回転して X 軸回転に合わせる）
		var tire := MeshInstance3D.new()
		var tire_mesh := CylinderMesh.new()
		tire_mesh.top_radius = wheel_radius
		tire_mesh.bottom_radius = wheel_radius
		tire_mesh.height = 0.21
		tire_mesh.radial_segments = 20
		tire.mesh = tire_mesh
		tire.material_override = tire_mat
		tire.rotation_degrees = Vector3(0.0, 0.0, 90.0)
		wheel_visual.add_child(tire)

		# ホイールリム
		var rim := MeshInstance3D.new()
		var rim_mesh := CylinderMesh.new()
		rim_mesh.top_radius = wheel_radius * 0.62
		rim_mesh.bottom_radius = wheel_radius * 0.62
		rim_mesh.height = 0.225
		rim_mesh.radial_segments = 16
		rim.mesh = rim_mesh
		rim.material_override = rim_mat
		rim.rotation_degrees = Vector3(0.0, 0.0, 90.0)
		wheel_visual.add_child(rim)

		# 回転視認用スポークバー（回転していることが視覚的に分かるマーカー）
		var spoke := MeshInstance3D.new()
		var spoke_mesh := BoxMesh.new()
		spoke_mesh.size = Vector3(0.24, wheel_radius * 1.1, 0.05)
		spoke.mesh = spoke_mesh
		spoke.material_override = spoke_mat
		wheel_visual.add_child(spoke)


func _add_box(node_name: String, box_size: Vector3, pos: Vector3, mat: Material) -> void:
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.name = node_name
	var box := BoxMesh.new()
	box.size = box_size
	mesh_inst.mesh = box
	mesh_inst.position = pos
	mesh_inst.material_override = mat
	add_child(mesh_inst)
