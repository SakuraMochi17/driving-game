class_name VehicleVisuals
extends Node3D
## 車両の表示処理（車体・車輪・ライト・簡易インテリアのプリミティブ構築と状態反映）
## 物理制御（VehicleController）から分離し、見た目の差し替えや外部モデル移行を容易にする。
##
## 表示レイヤー運用:
##   Layer 1 (bit 1): 後方追従カメラ・運転席カメラ共通で描画（ボンネット、ピラー、屋根、簡易内装、車輪など）
##   Layer 2 (bit 2): 後方追従カメラ専用（運転席カメラでは cull_mask で非表示にし前方視界を完全に確保）

const LAYER_COMMON: int = 1
const LAYER_EXTERIOR_ONLY: int = 2

# ダッシュボード・ステアリング配置定数（非貫通の幾何検証にも利用）
const DASHBOARD_POS := Vector3(0.0, 0.90, 0.72)
const DASHBOARD_SIZE := Vector3(1.36, 0.14, 0.34)
const STEERING_MOUNT_POS := Vector3(-0.36, 1.04, 0.42)
const STEERING_TILT_X_DEG: float = -18.0
const STEERING_OUTER_RADIUS: float = 0.145

@export var light_profile: VehicleLightProfile

var _headlight_mat: StandardMaterial3D
var _tail_light_mat: StandardMaterial3D
var _brake_light_mat: StandardMaterial3D
var _high_mount_stop_mat: StandardMaterial3D
var _left_blinker_mat: StandardMaterial3D
var _right_blinker_mat: StandardMaterial3D
var _reverse_light_mat: StandardMaterial3D
var _headlight_spot_l: SpotLight3D
var _headlight_spot_r: SpotLight3D
var _steering_wheel_pivot: Node3D
var _has_high_mount_stop_mesh: bool = false
var _is_built: bool = false
var _raycast_wheel_entries: Array[Dictionary] = []


func setup_visuals(
	_vehicle_root: Node3D,
	wheels: Array,
	wheel_radius: float,
	p_light_profile: VehicleLightProfile = null
) -> void:
	if p_light_profile != null:
		light_profile = p_light_profile
	if light_profile == null:
		light_profile = VehicleLightProfile.new()
	if _is_built:
		return
	_is_built = true
	_build_body_meshes()
	_build_simple_interior()
	_build_wheel_meshes(wheels, wheel_radius)


func apply_light_state(light_state: Dictionary, steer_rad: float = 0.0) -> void:
	var profile: VehicleLightProfile = light_profile if light_profile != null else VehicleLightProfile.new()
	var headlights_on: bool = bool(light_state.get("headlights_on", false))
	var tail_lights_on: bool = bool(light_state.get("tail_lights_on", false))
	var brake_lights_on: bool = bool(light_state.get("brake_lights_on", false))
	var high_mount_stop_on: bool = bool(light_state.get("high_mount_stop_on", false)) and _has_high_mount_stop_mesh
	var left_blinker_lit: bool = bool(light_state.get("left_blinker_lit", false))
	var right_blinker_lit: bool = bool(light_state.get("right_blinker_lit", false))
	var reverse_lights_on: bool = bool(light_state.get("reverse_lights_on", false))

	if _headlight_mat != null:
		_headlight_mat.emission_enabled = headlights_on
		_headlight_mat.emission_energy_multiplier = profile.headlight_energy if headlights_on else 0.0
	if _headlight_spot_l != null:
		_headlight_spot_l.visible = headlights_on
	if _headlight_spot_r != null:
		_headlight_spot_r.visible = headlights_on
	if _tail_light_mat != null:
		_tail_light_mat.emission_enabled = tail_lights_on
		_tail_light_mat.emission_energy_multiplier = profile.tail_energy if tail_lights_on else 0.0
	if _brake_light_mat != null:
		_brake_light_mat.emission_enabled = brake_lights_on
		_brake_light_mat.emission_energy_multiplier = profile.brake_energy if brake_lights_on else 0.0
	if _high_mount_stop_mat != null:
		_high_mount_stop_mat.emission_enabled = high_mount_stop_on
		_high_mount_stop_mat.emission_energy_multiplier = profile.high_mount_energy if high_mount_stop_on else 0.0
	if _left_blinker_mat != null:
		_left_blinker_mat.emission_enabled = left_blinker_lit
		_left_blinker_mat.emission_energy_multiplier = profile.blinker_energy if left_blinker_lit else 0.0
	if _right_blinker_mat != null:
		_right_blinker_mat.emission_enabled = right_blinker_lit
		_right_blinker_mat.emission_energy_multiplier = profile.blinker_energy if right_blinker_lit else 0.0
	if _reverse_light_mat != null:
		_reverse_light_mat.emission_enabled = reverse_lights_on
		_reverse_light_mat.emission_energy_multiplier = profile.reverse_energy if reverse_lights_on else 0.0
	if _steering_wheel_pivot != null:
		# 前輪舵角に連動して簡易ステアリングホイールを回転させる
		_steering_wheel_pivot.rotation.z = -steer_rad * 2.4
	sync_wheel_visuals()


func update_visuals(
	brake_lit: bool,
	reverse_lit: bool,
	steer_rad: float = 0.0,
	headlights_on: bool = false,
	tail_lights_on: bool = false
) -> void:
	apply_light_state(
		{
			"headlights_on": headlights_on,
			"tail_lights_on": tail_lights_on,
			"brake_lights_on": brake_lit,
			"high_mount_stop_on": brake_lit and _has_high_mount_stop_mesh,
			"reverse_lights_on": reverse_lit,
			"left_blinker_lit": false,
			"right_blinker_lit": false,
		},
		steer_rad
	)


func is_headlights_lit() -> bool:
	return _headlight_mat != null and _headlight_mat.emission_enabled


func is_tail_lights_lit() -> bool:
	return _tail_light_mat != null and _tail_light_mat.emission_enabled


func get_headlight_spot_lights() -> Array[SpotLight3D]:
	var lights: Array[SpotLight3D] = []
	if _headlight_spot_l != null:
		lights.append(_headlight_spot_l)
	if _headlight_spot_r != null:
		lights.append(_headlight_spot_r)
	return lights


func is_brake_light_lit() -> bool:
	return _brake_light_mat != null and _brake_light_mat.emission_enabled


func is_high_mount_stop_lit() -> bool:
	return _high_mount_stop_mat != null and _high_mount_stop_mat.emission_enabled


func is_left_blinker_lit() -> bool:
	return _left_blinker_mat != null and _left_blinker_mat.emission_enabled


func is_right_blinker_lit() -> bool:
	return _right_blinker_mat != null and _right_blinker_mat.emission_enabled


func is_reverse_light_lit() -> bool:
	return _reverse_light_mat != null and _reverse_light_mat.emission_enabled


func has_high_mount_stop_lamp() -> bool:
	return _has_high_mount_stop_mesh


func get_light_profile() -> VehicleLightProfile:
	if light_profile == null:
		light_profile = VehicleLightProfile.new()
	return light_profile


func get_interior_clearance_info() -> Dictionary:
	var dash_rear_z: float = DASHBOARD_POS.z - DASHBOARD_SIZE.z * 0.5
	var wheel_front_z: float = STEERING_MOUNT_POS.z + STEERING_OUTER_RADIUS * sin(deg_to_rad(absf(STEERING_TILT_X_DEG)))
	var wheel_bottom_y: float = STEERING_MOUNT_POS.y - STEERING_OUTER_RADIUS * cos(deg_to_rad(absf(STEERING_TILT_X_DEG)))
	var wheel_top_y: float = STEERING_MOUNT_POS.y + STEERING_OUTER_RADIUS * cos(deg_to_rad(absf(STEERING_TILT_X_DEG)))
	return {
		"dash_rear_z": dash_rear_z,
		"wheel_front_z": wheel_front_z,
		"z_clearance_m": dash_rear_z - wheel_front_z,
		"wheel_bottom_y": wheel_bottom_y,
		"wheel_top_y": wheel_top_y,
	}


func _build_body_meshes() -> void:
	var body_paint := StandardMaterial3D.new()
	body_paint.albedo_color = Color(0.16, 0.44, 0.72)
	body_paint.roughness = 0.35
	body_paint.metallic = 0.25

	var glass_mat := StandardMaterial3D.new()
	glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass_mat.albedo_color = Color(0.55, 0.75, 0.88, 0.32)
	glass_mat.roughness = 0.10
	glass_mat.metallic = 0.15

	var trim_mat := StandardMaterial3D.new()
	trim_mat.albedo_color = Color(0.12, 0.12, 0.14)
	trim_mat.roughness = 0.8

	var profile: VehicleLightProfile = get_light_profile()

	_headlight_mat = StandardMaterial3D.new()
	_headlight_mat.albedo_color = Color(0.86, 0.88, 0.90)
	_headlight_mat.emission_enabled = false
	_headlight_mat.emission = profile.headlight_color
	_headlight_mat.emission_energy_multiplier = 0.0

	_tail_light_mat = StandardMaterial3D.new()
	_tail_light_mat.albedo_color = Color(0.55, 0.06, 0.06)
	_tail_light_mat.emission = profile.tail_color
	_tail_light_mat.emission_enabled = false
	_tail_light_mat.emission_energy_multiplier = 0.0

	_brake_light_mat = StandardMaterial3D.new()
	_brake_light_mat.albedo_color = Color(0.75, 0.08, 0.08)
	_brake_light_mat.emission = profile.brake_color
	_brake_light_mat.emission_enabled = false
	_brake_light_mat.emission_energy_multiplier = 0.0

	_high_mount_stop_mat = StandardMaterial3D.new()
	_high_mount_stop_mat.albedo_color = Color(0.68, 0.07, 0.07)
	_high_mount_stop_mat.emission = profile.high_mount_color
	_high_mount_stop_mat.emission_enabled = false
	_high_mount_stop_mat.emission_energy_multiplier = 0.0

	_left_blinker_mat = StandardMaterial3D.new()
	_left_blinker_mat.albedo_color = Color(0.62, 0.36, 0.04)
	_left_blinker_mat.emission = profile.blinker_color
	_left_blinker_mat.emission_enabled = false
	_left_blinker_mat.emission_energy_multiplier = 0.0

	_right_blinker_mat = StandardMaterial3D.new()
	_right_blinker_mat.albedo_color = Color(0.62, 0.36, 0.04)
	_right_blinker_mat.emission = profile.blinker_color
	_right_blinker_mat.emission_enabled = false
	_right_blinker_mat.emission_energy_multiplier = 0.0

	_reverse_light_mat = StandardMaterial3D.new()
	_reverse_light_mat.albedo_color = Color(0.85, 0.85, 0.85)
	_reverse_light_mat.emission = profile.reverse_color
	_reverse_light_mat.emission_enabled = false
	_reverse_light_mat.emission_energy_multiplier = 0.0

	# ロアボディ（全長 3.95m, 全幅 1.68m, 上面 y = 0.90）
	_add_box("LowerBody", Vector3(1.68, 0.56, 3.95), Vector3(0.0, 0.62, 0.0), body_paint, LAYER_COMMON)
	# ボンネット上面（運転席から前方の距離感を確認できる）
	_add_box("Hood", Vector3(1.48, 0.08, 1.12), Vector3(0.0, 0.93, 1.32), body_paint, LAYER_COMMON)

	# キャビン構造（屋根を y=1.48 にして運転席目線 y=1.25 からの上方・前方視界を確保）
	_add_box("CabinRoof", Vector3(1.46, 0.08, 1.98), Vector3(0.0, 1.48, -0.22), body_paint, LAYER_COMMON)
	# 左右 A ピラー（フロント左右の細い柱）
	_add_box("APillarL", Vector3(0.065, 0.56, 0.075), Vector3(0.70, 1.19, 0.74), body_paint, LAYER_COMMON)
	_add_box("APillarR", Vector3(0.065, 0.56, 0.075), Vector3(-0.70, 1.19, 0.74), body_paint, LAYER_COMMON)
	# 左右 B ピラー・C ピラー・リアフレーム（運転席より後方）
	_add_box("BPillarL", Vector3(0.07, 0.56, 0.10), Vector3(0.70, 1.19, -0.22), body_paint, LAYER_COMMON)
	_add_box("BPillarR", Vector3(0.07, 0.56, 0.10), Vector3(-0.70, 1.19, -0.22), body_paint, LAYER_COMMON)
	_add_box("CPillarL", Vector3(0.09, 0.56, 0.18), Vector3(0.69, 1.19, -1.12), body_paint, LAYER_COMMON)
	_add_box("CPillarR", Vector3(0.09, 0.56, 0.18), Vector3(-0.69, 1.19, -1.12), body_paint, LAYER_COMMON)
	_add_box("RearHeader", Vector3(1.42, 0.14, 0.12), Vector3(0.0, 0.97, -1.16), body_paint, LAYER_COMMON)

	# 半透明ガラス（後方追従視点で外観のガラス表現を維持しつつ、運転席視点では Layer 2 除外で完全クリア視界を保証）
	_add_box("WindshieldFront", Vector3(1.34, 0.50, 0.03), Vector3(0.0, 1.21, 0.74), glass_mat, LAYER_EXTERIOR_ONLY)
	_add_box("WindshieldRear", Vector3(1.30, 0.44, 0.03), Vector3(0.0, 1.24, -1.18), glass_mat, LAYER_EXTERIOR_ONLY)
	_add_box("SideWindowL", Vector3(0.03, 0.46, 1.76), Vector3(0.72, 1.21, -0.20), glass_mat, LAYER_EXTERIOR_ONLY)
	_add_box("SideWindowR", Vector3(0.03, 0.46, 1.76), Vector3(-0.72, 1.21, -0.20), glass_mat, LAYER_EXTERIOR_ONLY)

	# 前後バンパー
	_add_box("FrontBumper", Vector3(1.70, 0.24, 0.18), Vector3(0.0, 0.38, 1.96), trim_mat, LAYER_COMMON)
	_add_box("RearBumper", Vector3(1.70, 0.24, 0.18), Vector3(0.0, 0.38, -1.96), trim_mat, LAYER_COMMON)
	# ヘッドライト（+Z が前方）＋ 夜間照射用 SpotLight3D（左右 2 灯・Compatibility Renderer 対応）
	_add_box("HeadlightL", Vector3(0.32, 0.14, 0.08), Vector3(0.56, 0.68, 1.98), _headlight_mat, LAYER_COMMON)
	_add_box("HeadlightR", Vector3(0.32, 0.14, 0.08), Vector3(-0.56, 0.68, 1.98), _headlight_mat, LAYER_COMMON)
	_headlight_spot_l = _add_headlight_spot("HeadlightSpotL", Vector3(0.56, 0.68, 2.04))
	_headlight_spot_r = _add_headlight_spot("HeadlightSpotR", Vector3(-0.56, 0.68, 2.04))
	# ブレーキランプ（-Z が後方）
	_add_box("BrakeLightL", profile.brake_light_size, profile.brake_light_left_position, _brake_light_mat, LAYER_COMMON)
	_add_box("BrakeLightR", profile.brake_light_size, profile.brake_light_right_position, _brake_light_mat, LAYER_COMMON)
	# ハイマウントストップランプ（車種プロファイル設定に応じて生成）
	_has_high_mount_stop_mesh = profile.has_high_mount_stop_lamp
	if _has_high_mount_stop_mesh:
		_add_box("HighMountStopLamp", profile.high_mount_stop_size, profile.high_mount_stop_position, _high_mount_stop_mat, LAYER_COMMON)
	# テールランプ（ブレーキランプと独立した専用メッシュ・マテリアル）
	_add_box("TailLightL", profile.tail_light_size, profile.tail_light_left_position, _tail_light_mat, LAYER_COMMON)
	_add_box("TailLightR", profile.tail_light_size, profile.tail_light_right_position, _tail_light_mat, LAYER_COMMON)
	# 前後ウインカー（アンバー発光マテリアル）
	_add_box("FrontBlinkerL", profile.front_blinker_size, profile.front_blinker_left_position, _left_blinker_mat, LAYER_COMMON)
	_add_box("FrontBlinkerR", profile.front_blinker_size, profile.front_blinker_right_position, _right_blinker_mat, LAYER_COMMON)
	_add_box("RearBlinkerL", profile.rear_blinker_size, profile.rear_blinker_left_position, _left_blinker_mat, LAYER_COMMON)
	_add_box("RearBlinkerR", profile.rear_blinker_size, profile.rear_blinker_right_position, _right_blinker_mat, LAYER_COMMON)
	# 将来拡張用ミラーウインカー（配列が空なら生成しない）
	for i in range(profile.mirror_blinker_left_positions.size()):
		_add_box("MirrorBlinkerL%d" % i, profile.mirror_blinker_size, profile.mirror_blinker_left_positions[i], _left_blinker_mat, LAYER_COMMON)
	for i in range(profile.mirror_blinker_right_positions.size()):
		_add_box("MirrorBlinkerR%d" % i, profile.mirror_blinker_size, profile.mirror_blinker_right_positions[i], _right_blinker_mat, LAYER_COMMON)
	# バックランプ
	_add_box("ReverseLight", profile.reverse_light_size, profile.reverse_light_position, _reverse_light_mat, LAYER_COMMON)


func _build_simple_interior() -> void:
	# 運転席視点（日本風・右ハンドル: x = -0.36）用の簡易ダッシュボード・メーターフード・ステアリング
	# ダッシュボード後端 (z = 0.55) に対してステアリング前端 (z ≈ 0.465) を手前に配置し、貫通を完全に防ぐ
	var dash_mat := StandardMaterial3D.new()
	dash_mat.albedo_color = Color(0.16, 0.17, 0.19)
	dash_mat.roughness = 0.85

	var wheel_mat := StandardMaterial3D.new()
	wheel_mat.albedo_color = Color(0.10, 0.10, 0.12)
	wheel_mat.roughness = 0.65

	var gauge_mat := StandardMaterial3D.new()
	gauge_mat.albedo_color = Color(0.10, 0.26, 0.34)
	gauge_mat.emission_enabled = true
	gauge_mat.emission = Color(0.18, 0.58, 0.72)
	gauge_mat.emission_energy_multiplier = 0.6

	# ダッシュボード本体（後端 z = 0.55, 上面 y = 0.97）
	_add_box("Dashboard", DASHBOARD_SIZE, DASHBOARD_POS, dash_mat, LAYER_COMMON)
	# 右ハンドル側メーターフードと簡易メーターパネル（ダッシュボード奥側に配置）
	_add_box("MeterHood", Vector3(0.40, 0.08, 0.22), Vector3(-0.36, 1.01, 0.74), dash_mat, LAYER_COMMON)
	_add_box("MeterFace", Vector3(0.32, 0.06, 0.02), Vector3(-0.36, 1.00, 0.625), gauge_mat, LAYER_COMMON)

	# ステアリングコラム（ダッシュボードからステアリングハブへ伸びる軸）
	var col_pivot := Node3D.new()
	col_pivot.name = "SteeringColumnMount"
	col_pivot.position = Vector3(-0.36, 1.01, 0.51)
	col_pivot.rotation_degrees = Vector3(STEERING_TILT_X_DEG, 0.0, 0.0)
	add_child(col_pivot)
	_add_box_to(col_pivot, "SteeringColumn", Vector3(0.075, 0.075, 0.18), Vector3.ZERO, dash_mat, LAYER_COMMON)

	# 簡易ステアリングホイール（右ハンドル位置 x = -0.36、全体がダッシュボード手前に収まる）
	var steering_mount := Node3D.new()
	steering_mount.name = "SteeringMount"
	steering_mount.position = STEERING_MOUNT_POS
	steering_mount.rotation_degrees = Vector3(STEERING_TILT_X_DEG, 0.0, 0.0)
	add_child(steering_mount)

	_steering_wheel_pivot = Node3D.new()
	_steering_wheel_pivot.name = "SteeringWheelPivot"
	steering_mount.add_child(_steering_wheel_pivot)

	# ステアリングリム（TorusMesh: 外径 0.145m）
	var rim := MeshInstance3D.new()
	rim.name = "SteeringRim"
	var torus := TorusMesh.new()
	torus.inner_radius = STEERING_OUTER_RADIUS - 0.025
	torus.outer_radius = STEERING_OUTER_RADIUS
	torus.rings = 16
	torus.ring_segments = 10
	rim.mesh = torus
	rim.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	rim.material_override = wheel_mat
	rim.layers = LAYER_COMMON
	_steering_wheel_pivot.add_child(rim)

	# ステアリング中央ハブとスポーク
	_add_box_to(_steering_wheel_pivot, "SteeringHub", Vector3(0.08, 0.07, 0.035), Vector3.ZERO, wheel_mat, LAYER_COMMON)
	_add_box_to(_steering_wheel_pivot, "SteeringSpokeH", Vector3(0.24, 0.024, 0.022), Vector3.ZERO, wheel_mat, LAYER_COMMON)
	_add_box_to(_steering_wheel_pivot, "SteeringSpokeV", Vector3(0.026, 0.12, 0.022), Vector3(0.0, -0.06, 0.0), wheel_mat, LAYER_COMMON)


func sync_wheel_visuals() -> void:
	for entry in _raycast_wheel_entries:
		var rw: RaycastWheelSuspension = entry.get("wheel", null) as RaycastWheelSuspension
		var steer_pivot: Node3D = entry.get("steer_pivot", null) as Node3D
		var spin_pivot: Node3D = entry.get("spin_pivot", null) as Node3D
		if rw == null or not is_instance_valid(rw) or steer_pivot == null or spin_pivot == null:
			continue
		steer_pivot.position = Vector3(0.0, rw.hub_local_y - rw.position.y, 0.0)
		steer_pivot.rotation = Vector3(0.0, rw.steer_angle_rad, 0.0)
		spin_pivot.rotation = Vector3(rw.spin_angle_rad, 0.0, 0.0)


func _build_wheel_meshes(wheels: Array, wheel_radius: float) -> void:
	_raycast_wheel_entries.clear()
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

	for wheel_var in wheels:
		if wheel_var == null or not (wheel_var is Node3D):
			continue
		var wheel_node := wheel_var as Node3D
		var eff_radius: float = wheel_radius
		var eff_width: float = 0.21
		var mesh_parent: Node3D = null

		if wheel_node is RaycastWheelSuspension:
			var rw := wheel_node as RaycastWheelSuspension
			if rw.wheel_radius_m > 0.05:
				eff_radius = rw.wheel_radius_m
			if rw.wheel_width_m > 0.05:
				eff_width = rw.wheel_width_m
			var steer_pivot := Node3D.new()
			steer_pivot.name = "WheelMeshRoot"
			steer_pivot.position = Vector3(0.0, rw.hub_local_y - rw.position.y, 0.0)
			steer_pivot.rotation = Vector3(0.0, rw.steer_angle_rad, 0.0)
			rw.add_child(steer_pivot)

			var spin_pivot := Node3D.new()
			spin_pivot.name = "WheelSpinPivot"
			spin_pivot.rotation = Vector3(rw.spin_angle_rad, 0.0, 0.0)
			steer_pivot.add_child(spin_pivot)
			mesh_parent = spin_pivot
			_raycast_wheel_entries.append({
				"wheel": rw,
				"steer_pivot": steer_pivot,
				"spin_pivot": spin_pivot,
			})
		else:
			var wheel_visual := Node3D.new()
			wheel_visual.name = "WheelMeshRoot"
			wheel_node.add_child(wheel_visual)
			mesh_parent = wheel_visual

		var tire := MeshInstance3D.new()
		tire.name = "TireMesh"
		var tire_mesh := CylinderMesh.new()
		tire_mesh.top_radius = eff_radius
		tire_mesh.bottom_radius = eff_radius
		tire_mesh.height = eff_width
		tire_mesh.radial_segments = 20
		tire.mesh = tire_mesh
		tire.material_override = tire_mat
		tire.rotation_degrees = Vector3(0.0, 0.0, 90.0)
		tire.layers = LAYER_COMMON
		mesh_parent.add_child(tire)

		var rim := MeshInstance3D.new()
		rim.name = "RimMesh"
		var rim_mesh := CylinderMesh.new()
		rim_mesh.top_radius = eff_radius * 0.62
		rim_mesh.bottom_radius = eff_radius * 0.62
		rim_mesh.height = eff_width + 0.015
		rim_mesh.radial_segments = 16
		rim.mesh = rim_mesh
		rim.material_override = rim_mat
		rim.rotation_degrees = Vector3(0.0, 0.0, 90.0)
		rim.layers = LAYER_COMMON
		mesh_parent.add_child(rim)

		var spoke := MeshInstance3D.new()
		spoke.name = "SpokeMesh"
		var spoke_mesh := BoxMesh.new()
		spoke_mesh.size = Vector3(eff_width + 0.03, eff_radius * 1.1, 0.05)
		spoke.mesh = spoke_mesh
		spoke.material_override = spoke_mat
		spoke.layers = LAYER_COMMON
		mesh_parent.add_child(spoke)


func _add_headlight_spot(node_name: String, pos: Vector3) -> SpotLight3D:
	var spot := SpotLight3D.new()
	spot.name = node_name
	spot.position = pos
	# 車両前方は +Z、SpotLight3D の照射方向は -Z のため Y 180 度回転＋路面照射用に -6 度下向き
	spot.rotation_degrees = Vector3(-6.0, 180.0, 0.0)
	spot.light_color = Color(1.0, 0.96, 0.86)
	spot.light_energy = 6.0
	spot.spot_range = 52.0
	spot.spot_angle = 36.0
	spot.spot_attenuation = 1.4
	spot.spot_angle_attenuation = 1.2
	spot.shadow_enabled = false
	spot.visible = false
	add_child(spot)
	return spot


func _add_box(node_name: String, box_size: Vector3, pos: Vector3, mat: Material, layer_mask: int = LAYER_COMMON) -> void:
	_add_box_to(self, node_name, box_size, pos, mat, layer_mask)


func _add_box_to(parent_node: Node3D, node_name: String, box_size: Vector3, pos: Vector3, mat: Material, layer_mask: int = LAYER_COMMON) -> void:
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.name = node_name
	var box := BoxMesh.new()
	box.size = box_size
	mesh_inst.mesh = box
	mesh_inst.position = pos
	mesh_inst.material_override = mat
	mesh_inst.layers = layer_mask
	parent_node.add_child(mesh_inst)
