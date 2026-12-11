class_name DayNightController
extends Node
## 昼夜サイクル & 夜間環境照明コントローラ（v0.0.6）
## Compatibility Renderer 対応。GameClock の時刻に応じて太陽光・ProceduralSkyMaterial・
## 環境光・簡易月/星表現・ガソリンスタンド夜間照明を連続的に更新する。

const SUNRISE_HOUR: float = 6.0
const SUNSET_HOUR: float = 18.0
const MAX_SUN_ELEVATION_DEG: float = 68.0

## ガソリンスタンド夜間照明の点灯・消灯スケジュール（薄暮 17:30〜06:30 に確実に点灯）
const STATION_LIGHT_FADE_IN_START_H: float = 17.25
const STATION_LIGHT_FADE_IN_END_H: float = 18.0
const STATION_LIGHT_FADE_OUT_START_H: float = 6.0
const STATION_LIGHT_FADE_OUT_END_H: float = 6.75

const CELESTIAL_MOON_DISTANCE_M: float = 650.0
const CELESTIAL_STAR_DISTANCE_M: float = 720.0
const STAR_COUNT: int = 140
const STAR_RNG_SEED: int = 20260701

## 時間帯キーフレーム（0.0..24.0 循環補間、急激な明るさ変化を防止）
const SKY_KEYFRAMES: Array[Dictionary] = [
	{
		"hour": 0.0,
		"sun_color": Color(0.35, 0.45, 0.70),
		"sun_energy": 0.0,
		"sky_top": Color(0.02, 0.04, 0.10),
		"sky_horizon": Color(0.05, 0.08, 0.16),
		"ground_bottom": Color(0.02, 0.025, 0.04),
		"ground_horizon": Color(0.04, 0.06, 0.10),
		"ambient_color": Color(0.32, 0.42, 0.65),
		"ambient_energy": 0.16,
	},
	{
		"hour": 4.5,
		"sun_color": Color(0.45, 0.48, 0.72),
		"sun_energy": 0.0,
		"sky_top": Color(0.03, 0.05, 0.13),
		"sky_horizon": Color(0.09, 0.12, 0.22),
		"ground_bottom": Color(0.03, 0.035, 0.05),
		"ground_horizon": Color(0.06, 0.08, 0.14),
		"ambient_color": Color(0.36, 0.45, 0.68),
		"ambient_energy": 0.18,
	},
	{
		"hour": 5.5,
		"sun_color": Color(1.00, 0.56, 0.34),
		"sun_energy": 0.12,
		"sky_top": Color(0.14, 0.22, 0.44),
		"sky_horizon": Color(0.76, 0.44, 0.34),
		"ground_bottom": Color(0.08, 0.08, 0.09),
		"ground_horizon": Color(0.34, 0.26, 0.24),
		"ambient_color": Color(0.68, 0.56, 0.62),
		"ambient_energy": 0.28,
	},
	{
		"hour": 6.0,
		"sun_color": Color(1.00, 0.66, 0.38),
		"sun_energy": 0.45,
		"sky_top": Color(0.22, 0.38, 0.66),
		"sky_horizon": Color(0.95, 0.58, 0.36),
		"ground_bottom": Color(0.13, 0.14, 0.13),
		"ground_horizon": Color(0.52, 0.42, 0.36),
		"ambient_color": Color(0.84, 0.72, 0.66),
		"ambient_energy": 0.38,
	},
	{
		"hour": 7.0,
		"sun_color": Color(1.00, 0.86, 0.70),
		"sun_energy": 0.88,
		"sky_top": Color(0.24, 0.46, 0.78),
		"sky_horizon": Color(0.82, 0.76, 0.74),
		"ground_bottom": Color(0.18, 0.20, 0.18),
		"ground_horizon": Color(0.54, 0.56, 0.56),
		"ambient_color": Color(0.86, 0.86, 0.88),
		"ambient_energy": 0.48,
	},
	{
		"hour": 8.0,
		"sun_color": Color(1.00, 0.94, 0.86),
		"sun_energy": 1.08,
		"sky_top": Color(0.24, 0.48, 0.82),
		"sky_horizon": Color(0.70, 0.78, 0.88),
		"ground_bottom": Color(0.21, 0.23, 0.20),
		"ground_horizon": Color(0.55, 0.61, 0.64),
		"ambient_color": Color(0.85, 0.89, 0.94),
		"ambient_energy": 0.54,
	},
	{
		"hour": 12.0,
		"sun_color": Color(1.00, 0.98, 0.94),
		"sun_energy": 1.25,
		"sky_top": Color(0.20, 0.46, 0.86),
		"sky_horizon": Color(0.64, 0.78, 0.92),
		"ground_bottom": Color(0.23, 0.25, 0.21),
		"ground_horizon": Color(0.56, 0.64, 0.68),
		"ambient_color": Color(0.88, 0.92, 0.98),
		"ambient_energy": 0.60,
	},
	{
		"hour": 16.0,
		"sun_color": Color(1.00, 0.91, 0.78),
		"sun_energy": 1.02,
		"sky_top": Color(0.24, 0.46, 0.78),
		"sky_horizon": Color(0.78, 0.74, 0.72),
		"ground_bottom": Color(0.20, 0.21, 0.18),
		"ground_horizon": Color(0.54, 0.54, 0.52),
		"ambient_color": Color(0.86, 0.84, 0.84),
		"ambient_energy": 0.52,
	},
	{
		"hour": 17.5,
		"sun_color": Color(1.00, 0.62, 0.34),
		"sun_energy": 0.58,
		"sky_top": Color(0.22, 0.32, 0.58),
		"sky_horizon": Color(0.96, 0.52, 0.28),
		"ground_bottom": Color(0.14, 0.13, 0.12),
		"ground_horizon": Color(0.52, 0.36, 0.28),
		"ambient_color": Color(0.84, 0.66, 0.58),
		"ambient_energy": 0.38,
	},
	{
		"hour": 18.0,
		"sun_color": Color(1.00, 0.48, 0.26),
		"sun_energy": 0.28,
		"sky_top": Color(0.14, 0.20, 0.44),
		"sky_horizon": Color(0.88, 0.40, 0.26),
		"ground_bottom": Color(0.09, 0.08, 0.09),
		"ground_horizon": Color(0.38, 0.25, 0.22),
		"ambient_color": Color(0.70, 0.52, 0.56),
		"ambient_energy": 0.30,
	},
	{
		"hour": 19.0,
		"sun_color": Color(0.52, 0.44, 0.68),
		"sun_energy": 0.02,
		"sky_top": Color(0.04, 0.07, 0.18),
		"sky_horizon": Color(0.16, 0.14, 0.28),
		"ground_bottom": Color(0.03, 0.035, 0.05),
		"ground_horizon": Color(0.09, 0.09, 0.16),
		"ambient_color": Color(0.40, 0.44, 0.66),
		"ambient_energy": 0.20,
	},
	{
		"hour": 20.0,
		"sun_color": Color(0.35, 0.45, 0.70),
		"sun_energy": 0.0,
		"sky_top": Color(0.02, 0.04, 0.10),
		"sky_horizon": Color(0.05, 0.08, 0.16),
		"ground_bottom": Color(0.02, 0.025, 0.04),
		"ground_horizon": Color(0.04, 0.06, 0.10),
		"ambient_color": Color(0.32, 0.42, 0.65),
		"ambient_energy": 0.16,
	},
	{
		"hour": 24.0,
		"sun_color": Color(0.35, 0.45, 0.70),
		"sun_energy": 0.0,
		"sky_top": Color(0.02, 0.04, 0.10),
		"sky_horizon": Color(0.05, 0.08, 0.16),
		"ground_bottom": Color(0.02, 0.025, 0.04),
		"ground_horizon": Color(0.04, 0.06, 0.10),
		"ambient_color": Color(0.32, 0.42, 0.65),
		"ambient_energy": 0.16,
	},
]

@export var world_environment_path: NodePath = NodePath("../WorldEnvironment")
@export var sun_light_path: NodePath = NodePath("../SunLight")
@export var world_builder_path: NodePath = NodePath("../TestWorldGeometry")
@export var enable_celestial_visuals: bool = true

var _clock: GameClock
var _world_environment: WorldEnvironment
var _sun_light: DirectionalLight3D
var _station_lights: Array[Node] = []

var _celestial_rig: Node3D
var _moon_mesh: MeshInstance3D
var _moon_material: StandardMaterial3D
var _moon_light: DirectionalLight3D
var _star_field: MultiMeshInstance3D
var _star_material: StandardMaterial3D

var _last_time_hours: float = 8.0
var _last_sun_elevation_deg: float = 27.6
var _last_sun_azimuth_deg: float = 102.0
var _last_sun_energy: float = 1.08
var _last_ambient_energy: float = 0.54
var _last_sky_top_color: Color = Color(0.24, 0.48, 0.82)
var _last_sky_horizon_color: Color = Color(0.70, 0.78, 0.88)
var _last_station_light_factor: float = 0.0
var _last_station_lights_on: bool = false
var _last_is_night: bool = false
var _last_moon_visible: bool = false
var _last_star_alpha: float = 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_resolve_scene_references()
	if enable_celestial_visuals:
		_ensure_celestial_rig()
	force_update()


func _process(_delta: float) -> void:
	_sync_celestial_rig_to_camera()
	if _clock != null and is_instance_valid(_clock):
		_apply_time_of_day(_clock.get_time_of_day_hours())


## -----------------------------------------------------------------------------
## 公開 API
## -----------------------------------------------------------------------------

func bind_clock(clock: GameClock) -> void:
	if _clock != null and is_instance_valid(_clock):
		if _clock.time_skipped.is_connected(_on_clock_jumped_skip):
			_clock.time_skipped.disconnect(_on_clock_jumped_skip)
		if _clock.day_changed.is_connected(_on_clock_day_changed):
			_clock.day_changed.disconnect(_on_clock_day_changed)

	_clock = clock

	if _clock != null:
		if not _clock.time_skipped.is_connected(_on_clock_jumped_skip):
			_clock.time_skipped.connect(_on_clock_jumped_skip)
		if not _clock.day_changed.is_connected(_on_clock_day_changed):
			_clock.day_changed.connect(_on_clock_day_changed)
		force_update()


func bind_environment(world_env: WorldEnvironment, sun_light: DirectionalLight3D) -> void:
	_world_environment = world_env
	_sun_light = sun_light
	force_update()


func bind_station_lights(lights: Array[Node]) -> void:
	_station_lights = lights.duplicate()
	force_update()


func force_update() -> void:
	if _world_environment == null or _sun_light == null:
		_resolve_scene_references()
	_sync_celestial_rig_to_camera()
	var hours: float = _last_time_hours
	if _clock != null and is_instance_valid(_clock):
		hours = _clock.get_time_of_day_hours()
	_apply_time_of_day(hours)


func is_night() -> bool:
	var hours: float = _last_time_hours
	if _clock != null and is_instance_valid(_clock):
		hours = _clock.get_time_of_day_hours()
	return hours < SUNRISE_HOUR or hours >= SUNSET_HOUR


func get_environment_debug_state() -> Dictionary:
	return {
		"sun_elevation_deg": _last_sun_elevation_deg,
		"sun_azimuth_deg": _last_sun_azimuth_deg,
		"sun_energy": _last_sun_energy,
		"ambient_energy": _last_ambient_energy,
		"sky_top_color": _last_sky_top_color,
		"sky_horizon_color": _last_sky_horizon_color,
		"station_lights_on": _last_station_lights_on,
		"station_light_factor": _last_station_light_factor,
		"is_night": _last_is_night,
		"time_of_day_hours": _last_time_hours,
		"moon_visible": _last_moon_visible,
		"star_alpha": _last_star_alpha,
	}


## -----------------------------------------------------------------------------
## 内部更新ロジック
## -----------------------------------------------------------------------------

func _on_clock_jumped_skip(_skipped_game_sec: float, _reason: String) -> void:
	force_update()


func _on_clock_day_changed(_year: int, _month: int, _day: int) -> void:
	force_update()


func _resolve_scene_references() -> void:
	if _world_environment == null and not world_environment_path.is_empty():
		_world_environment = get_node_or_null(world_environment_path) as WorldEnvironment
	if _sun_light == null and not sun_light_path.is_empty():
		_sun_light = get_node_or_null(sun_light_path) as DirectionalLight3D
	if _station_lights.is_empty() and not world_builder_path.is_empty():
		var builder := get_node_or_null(world_builder_path) as TestWorldBuilder
		if builder != null:
			_station_lights = builder.get_station_night_lights()


func _apply_time_of_day(raw_hours: float) -> void:
	var hours: float = fposmod(raw_hours, 24.0)
	_last_time_hours = hours
	_last_is_night = hours < SUNRISE_HOUR or hours >= SUNSET_HOUR

	# 1. 太陽軌道（06:00 東=+X 日の出 -> 12:00 南=-Z 仰角68° -> 18:00 西=-X 日の入り）
	var theta: float = ((hours - SUNRISE_HOUR) / 24.0) * TAU
	var max_elev_rad: float = deg_to_rad(MAX_SUN_ELEVATION_DEG)
	var sun_dir := Vector3(
		cos(theta),
		sin(theta) * sin(max_elev_rad),
		-sin(theta) * cos(max_elev_rad)
	).normalized()

	var sun_elev_deg: float = rad_to_deg(asin(clampf(sun_dir.y, -1.0, 1.0)))
	var sun_azim_deg: float = fposmod(rad_to_deg(atan2(sun_dir.x, sun_dir.z)), 360.0)
	_last_sun_elevation_deg = sun_elev_deg
	_last_sun_azimuth_deg = sun_azim_deg

	# 2. 時間帯キーフレームの連続補間
	var sample: Dictionary = _sample_sky_keyframes(hours)
	var sun_color: Color = sample["sun_color"]
	var sun_energy: float = float(sample["sun_energy"])
	var sky_top: Color = sample["sky_top"]
	var sky_horizon: Color = sample["sky_horizon"]
	var ground_bottom: Color = sample["ground_bottom"]
	var ground_horizon: Color = sample["ground_horizon"]
	var ambient_color: Color = sample["ambient_color"]
	var ambient_energy: float = float(sample["ambient_energy"])

	_last_sun_energy = sun_energy
	_last_ambient_energy = ambient_energy
	_last_sky_top_color = sky_top
	_last_sky_horizon_color = sky_horizon

	# 3. SunLight 更新（シーンツリー外でも安全な Basis.looking_at を使用）
	if _sun_light != null and is_instance_valid(_sun_light):
		var light_basis: Basis = Basis.looking_at(-sun_dir, Vector3.UP)
		_sun_light.transform = Transform3D(light_basis, Vector3(0.0, 40.0, 0.0))
		_sun_light.light_color = sun_color
		_sun_light.light_energy = sun_energy
		_sun_light.shadow_enabled = sun_energy > 0.05 and GraphicsSettings.shadows_allowed()

	# 4. WorldEnvironment / ProceduralSkyMaterial 更新
	if _world_environment != null and is_instance_valid(_world_environment):
		var env: Environment = _world_environment.environment
		if env != null:
			env.ambient_light_color = ambient_color
			env.ambient_light_energy = ambient_energy
			if env.sky != null and env.sky.sky_material is ProceduralSkyMaterial:
				var sky_mat := env.sky.sky_material as ProceduralSkyMaterial
				sky_mat.sky_top_color = sky_top
				sky_mat.sky_horizon_color = sky_horizon
				sky_mat.ground_bottom_color = ground_bottom
				sky_mat.ground_horizon_color = ground_horizon

	# 5. 夜間の簡易月・星表現（Compatibility Renderer 軽量構成）
	_update_celestial_visuals(hours, sun_dir, sun_elev_deg)

	# 6. ガソリンスタンド夜間照明の自動制御（17:30〜06:30 に点灯）
	var station_factor: float = _compute_station_light_factor(hours)
	var lights_on: bool = station_factor > 0.01
	_last_station_light_factor = station_factor
	_last_station_lights_on = lights_on
	_update_station_lights(station_factor, lights_on)


func _sample_sky_keyframes(hours: float) -> Dictionary:
	var h: float = clampf(hours, 0.0, 24.0)
	var count: int = SKY_KEYFRAMES.size()
	var prev_kf: Dictionary = SKY_KEYFRAMES[0]
	var next_kf: Dictionary = SKY_KEYFRAMES[count - 1]

	for i in range(count - 1):
		var a: Dictionary = SKY_KEYFRAMES[i]
		var b: Dictionary = SKY_KEYFRAMES[i + 1]
		if h >= float(a["hour"]) and h <= float(b["hour"]):
			prev_kf = a
			next_kf = b
			break

	var h0: float = float(prev_kf["hour"])
	var h1: float = float(next_kf["hour"])
	var span: float = maxf(0.0001, h1 - h0)
	var t: float = clampf((h - h0) / span, 0.0, 1.0)
	# smoothstep で時間帯の繋ぎ目を滑らかにする
	var s: float = t * t * (3.0 - 2.0 * t)

	return {
		"sun_color": (prev_kf["sun_color"] as Color).lerp(next_kf["sun_color"] as Color, s),
		"sun_energy": lerpf(float(prev_kf["sun_energy"]), float(next_kf["sun_energy"]), s),
		"sky_top": (prev_kf["sky_top"] as Color).lerp(next_kf["sky_top"] as Color, s),
		"sky_horizon": (prev_kf["sky_horizon"] as Color).lerp(next_kf["sky_horizon"] as Color, s),
		"ground_bottom": (prev_kf["ground_bottom"] as Color).lerp(next_kf["ground_bottom"] as Color, s),
		"ground_horizon": (prev_kf["ground_horizon"] as Color).lerp(next_kf["ground_horizon"] as Color, s),
		"ambient_color": (prev_kf["ambient_color"] as Color).lerp(next_kf["ambient_color"] as Color, s),
		"ambient_energy": lerpf(float(prev_kf["ambient_energy"]), float(next_kf["ambient_energy"]), s),
	}


func _compute_station_light_factor(hours: float) -> float:
	if hours >= STATION_LIGHT_FADE_IN_END_H or hours < STATION_LIGHT_FADE_OUT_START_H:
		return 1.0
	if hours >= STATION_LIGHT_FADE_IN_START_H and hours < STATION_LIGHT_FADE_IN_END_H:
		var t_in: float = (hours - STATION_LIGHT_FADE_IN_START_H) / (STATION_LIGHT_FADE_IN_END_H - STATION_LIGHT_FADE_IN_START_H)
		return clampf(t_in * t_in * (3.0 - 2.0 * t_in), 0.0, 1.0)
	if hours >= STATION_LIGHT_FADE_OUT_START_H and hours < STATION_LIGHT_FADE_OUT_END_H:
		var t_out: float = (hours - STATION_LIGHT_FADE_OUT_START_H) / (STATION_LIGHT_FADE_OUT_END_H - STATION_LIGHT_FADE_OUT_START_H)
		var smooth_out: float = t_out * t_out * (3.0 - 2.0 * t_out)
		return clampf(1.0 - smooth_out, 0.0, 1.0)
	return 0.0


func _update_station_lights(factor: float, lights_on: bool) -> void:
	for node in _station_lights:
		if node != null and is_instance_valid(node):
			_apply_station_light_node(node, factor, lights_on)


func _apply_station_light_node(node: Node, factor: float, lights_on: bool) -> void:
	if node is Light3D:
		var light := node as Light3D
		var base_energy: float = float(light.get_meta("base_energy", 2.0))
		light.light_energy = base_energy * factor
		light.visible = lights_on
		return

	if node is MeshInstance3D:
		var mesh_inst := node as MeshInstance3D
		var mat := mesh_inst.material_override as StandardMaterial3D
		if mat == null:
			mat = mesh_inst.get_active_material(0) as StandardMaterial3D
		if mat != null:
			var base_emission: float = float(mesh_inst.get_meta("base_emission_energy", 1.5))
			mat.emission_enabled = true
			mat.emission_energy_multiplier = base_emission * factor
		return

	if node is Node3D:
		for child in node.get_children():
			_apply_station_light_node(child, factor, lights_on)


## -----------------------------------------------------------------------------
## 簡易月・星・月光（Compatibility Renderer 対応軽量構成）
## -----------------------------------------------------------------------------

func _ensure_celestial_rig() -> void:
	if _celestial_rig != null and is_instance_valid(_celestial_rig):
		return

	_celestial_rig = Node3D.new()
	_celestial_rig.name = "CelestialRig"
	add_child(_celestial_rig)

	# 1. 月メッシュ（無陰影スフィア）
	_moon_mesh = MeshInstance3D.new()
	_moon_mesh.name = "MoonMesh"
	var moon_sphere := SphereMesh.new()
	moon_sphere.radius = 16.0
	moon_sphere.height = 32.0
	moon_sphere.radial_segments = 16
	moon_sphere.rings = 8
	_moon_mesh.mesh = moon_sphere
	_moon_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	_moon_material = StandardMaterial3D.new()
	_moon_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_moon_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_moon_material.albedo_color = Color(0.95, 0.96, 1.0, 0.0)
	_moon_mesh.material_override = _moon_material
	_moon_mesh.visible = false
	_celestial_rig.add_child(_moon_mesh)

	# 2. 夜間補助月光（空の太陽ディスクを増やさない SKY_MODE_LIGHT_ONLY、影なし軽量）
	_moon_light = DirectionalLight3D.new()
	_moon_light.name = "MoonLight"
	_moon_light.light_color = Color(0.55, 0.68, 0.95)
	_moon_light.light_energy = 0.0
	_moon_light.shadow_enabled = false
	_moon_light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	_moon_light.visible = false
	_celestial_rig.add_child(_moon_light)

	# 3. 星空（1ドローコール MultiMeshInstance3D）
	_star_field = MultiMeshInstance3D.new()
	_star_field.name = "StarField"
	_star_field.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var star_mesh := QuadMesh.new()
	star_mesh.size = Vector2(2.6, 2.6)

	_star_material = StandardMaterial3D.new()
	_star_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_star_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_star_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_star_material.albedo_color = Color(0.92, 0.96, 1.0, 0.0)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = star_mesh
	mm.instance_count = STAR_COUNT

	var rng := RandomNumberGenerator.new()
	rng.seed = STAR_RNG_SEED
	for i in range(STAR_COUNT):
		var az: float = rng.randf_range(0.0, TAU)
		var elev: float = rng.randf_range(deg_to_rad(8.0), deg_to_rad(86.0))
		var dir := Vector3(
			cos(elev) * cos(az),
			sin(elev),
			cos(elev) * sin(az)
		).normalized()
		var up_vec: Vector3 = Vector3.UP if absf(dir.y) < 0.97 else Vector3.FORWARD
		var star_scale: float = rng.randf_range(0.55, 1.35)
		var star_basis: Basis = Basis.looking_at(-dir, up_vec).scaled(Vector3.ONE * star_scale)
		mm.set_instance_transform(i, Transform3D(star_basis, dir * CELESTIAL_STAR_DISTANCE_M))

	_star_field.multimesh = mm
	_star_field.material_override = _star_material
	_star_field.visible = false
	_celestial_rig.add_child(_star_field)


func _sync_celestial_rig_to_camera() -> void:
	if _celestial_rig == null or not is_instance_valid(_celestial_rig):
		return
	var viewport: Viewport = get_viewport()
	if viewport == null:
		return
	var cam: Camera3D = viewport.get_camera_3d()
	if cam != null and is_instance_valid(cam):
		_celestial_rig.global_position = cam.global_position


func _update_celestial_visuals(hours: float, sun_dir: Vector3, sun_elev_deg: float) -> void:
	# 夜間視認係数: 太陽仰角 +4° で 0.0、-8° 以下で 1.0
	var night_vis: float = clampf((4.0 - sun_elev_deg) / 12.0, 0.0, 1.0)
	night_vis = night_vis * night_vis * (3.0 - 2.0 * night_vis)

	var moon_dir: Vector3 = (-sun_dir).normalized()
	var moon_horizon_fade: float = clampf((moon_dir.y + 0.04) / 0.16, 0.0, 1.0)
	var moon_alpha: float = night_vis * moon_horizon_fade * 0.92
	var moon_visible: bool = moon_alpha > 0.02

	var star_alpha: float = night_vis * 0.92
	_last_moon_visible = moon_visible
	_last_star_alpha = star_alpha

	if _moon_mesh != null and is_instance_valid(_moon_mesh):
		_moon_mesh.position = moon_dir * CELESTIAL_MOON_DISTANCE_M
		_moon_mesh.visible = moon_visible
		if _moon_material != null:
			_moon_material.albedo_color = Color(0.95, 0.96, 1.0, moon_alpha)

	if _moon_light != null and is_instance_valid(_moon_light):
		if moon_dir.y > 0.02 and night_vis > 0.02:
			_moon_light.transform = Transform3D(Basis.looking_at(-moon_dir, Vector3.UP), Vector3(0.0, 40.0, 0.0))
			_moon_light.light_energy = 0.14 * night_vis * moon_horizon_fade
			_moon_light.visible = true
		else:
			_moon_light.light_energy = 0.0
			_moon_light.visible = false

	if _star_field != null and is_instance_valid(_star_field):
		_star_field.visible = star_alpha > 0.02
		_star_field.rotation.y = (hours / 24.0) * TAU * 0.25
		if _star_material != null:
			_star_material.albedo_color = Color(0.92, 0.96, 1.0, star_alpha)
