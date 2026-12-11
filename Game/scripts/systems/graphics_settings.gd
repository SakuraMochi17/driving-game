class_name GraphicsSettings
extends RefCounted
## 画質設定（Phase 9-F 実機フィードバック: ノート PC の屋外が約 30 FPS）。
## プリセット（軽量・標準・高品質）と、影・描画距離・3D 描画解像度・アンチエイリアス（MSAA）・VSync・最大 FPS・FPS 表示を、設定画面とデバッグコンソールから切り替える。
## 物理・交通量・車両の見た目の品質は変えない。値は SettingsManager（user://settings.cfg の [graphics]）に永続化する。
##
## 根拠（`tests/dev_render_audit.gd` の見積り、標準交通 8/12/6）: 屋外の視錐台内に約 460 サーフェス（≒ドローコール）、
## うち約 365 が影を落とす。太陽の影は 4 分割（PSSM）なので、影パスだけで最大 約 1,400 回の描画が加わる。
## 室内は視錐台内が約 70 サーフェス・影の対象も部屋だけなので、60 FPS と屋外 30 FPS の差の主因と推定される（実機で要確認）。

const SHADOW_LEVELS: Array[String] = ["high", "medium", "low", "off"]
const RENDER_SCALES: Array[int] = [100, 85, 70]
const VSYNC_MODES: Array[String] = ["on", "adaptive", "off"]
## 描画距離（カメラの far）。far = 従来値（1000 m）。マップ拡張時はここへ段階を足す
const VIEW_DISTANCES: Dictionary = {"far": 1000.0, "normal": 600.0, "near": 200.0}
const VIEW_DISTANCE_ORDER: Array[String] = ["far", "normal", "near"]
## アンチエイリアスは MSAA のみ（Compatibility レンダラーは FXAA / TAA / スクリーンスペース AA 非対応）
const MSAA_MODES: Array[String] = ["off", "2x", "4x"]
const MAX_FPS_VALUES: Array[int] = [0, 30, 60, 120]
const PRESET_NAMES: Array[String] = ["light", "standard", "high"]
const DEFAULT_PRESET: String = "standard"
const DEFAULT_SHADOW: String = "medium"
const DEFAULT_SCALE: int = 100
const DEFAULT_VSYNC: String = "on"
const DEFAULT_VIEW_DISTANCE: String = "normal"
const DEFAULT_MSAA: String = "off"
const DEFAULT_MAX_FPS: int = 0

## プリセットが決める項目（VSync・最大 FPS・FPS 表示は環境依存なのでプリセットに含めない）。
## standard が既定。high は 9-F 実機確認前の見た目（影 4 分割・描画距離 1000 m）に 2x MSAA を加えたもの
const PRESETS: Dictionary = {
	"light": {"shadow_quality": "low", "view_distance": "near", "render_scale": 85, "msaa": "off"},
	"standard": {"shadow_quality": "medium", "view_distance": "normal", "render_scale": 100, "msaa": "off"},
	"high": {"shadow_quality": "high", "view_distance": "far", "render_scale": 100, "msaa": "2x"},
}
const PRESET_KEYS: Array[String] = ["shadow_quality", "view_distance", "render_scale", "msaa"]

## 影の段階 → [PSSM 分割, 最大距離 m]。high は 9-F までの設定（4 分割・100 m）
const SHADOW_PARAMS: Dictionary = {
	"high": [DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS, 100.0],
	"medium": [DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, 80.0],
	"low": [DirectionalLight3D.SHADOW_ORTHOGONAL, 50.0],
}

## 現在の影の段階（DayNightController が毎フレーム影の ON/OFF を決めるときに参照する）
static var current_shadow: String = DEFAULT_SHADOW


static func shadows_allowed() -> bool:
	return current_shadow != "off"


static func normalize_shadow(v: String) -> String:
	return v if SHADOW_LEVELS.has(v) else DEFAULT_SHADOW


static func normalize_scale(v: int) -> int:
	return v if RENDER_SCALES.has(v) else DEFAULT_SCALE


static func normalize_vsync(v: String) -> String:
	return v if VSYNC_MODES.has(v) else DEFAULT_VSYNC


static func normalize_view_distance(v: String) -> String:
	return v if VIEW_DISTANCES.has(v) else DEFAULT_VIEW_DISTANCE


static func normalize_msaa(v: String) -> String:
	return v if MSAA_MODES.has(v) else DEFAULT_MSAA


static func normalize_max_fps(v: int) -> int:
	return v if MAX_FPS_VALUES.has(v) else DEFAULT_MAX_FPS


## 4 項目がちょうどあるプリセットと一致すればその名前、そうでなければ "custom"
static func detect_preset(settings: Dictionary) -> String:
	for name in PRESET_NAMES:
		var p: Dictionary = PRESETS[name]
		var same: bool = true
		for k in PRESET_KEYS:
			if str(settings.get(k, "")) != str(p[k]):
				same = false
		if same:
			return name
	return "custom"


static func apply_view_distance(mode: String, root: Node) -> int:
	var far_m: float = float(VIEW_DISTANCES[normalize_view_distance(mode)])
	var n: int = 0
	for c in root.find_children("*", "Camera3D", true, false):
		(c as Camera3D).far = far_m
		n += 1
	return n


static func apply_msaa(mode: String, vp: Viewport) -> void:
	if vp == null:
		return
	match normalize_msaa(mode):
		"2x":
			vp.msaa_3d = Viewport.MSAA_2X
		"4x":
			vp.msaa_3d = Viewport.MSAA_4X
		_:
			vp.msaa_3d = Viewport.MSAA_DISABLED


static func apply_max_fps(fps: int) -> void:
	Engine.max_fps = normalize_max_fps(fps)


static func apply_shadow(level: String, root: Node) -> int:
	current_shadow = normalize_shadow(level)
	var n: int = 0
	for l in root.find_children("*", "DirectionalLight3D", true, false):
		var d := l as DirectionalLight3D
		if SHADOW_PARAMS.has(current_shadow):
			var p: Array = SHADOW_PARAMS[current_shadow]
			d.directional_shadow_mode = int(p[0]) as DirectionalLight3D.ShadowMode
			d.directional_shadow_max_distance = float(p[1])
		else:
			d.shadow_enabled = false
		n += 1
	return n


static func apply_render_scale(percent: int, vp: Viewport) -> void:
	if vp != null:
		vp.scaling_3d_scale = float(normalize_scale(percent)) / 100.0


static func apply_vsync(mode: String) -> void:
	var m: int = DisplayServer.VSYNC_ENABLED
	match normalize_vsync(mode):
		"adaptive":
			m = DisplayServer.VSYNC_ADAPTIVE
		"off":
			m = DisplayServer.VSYNC_DISABLED
	DisplayServer.window_set_vsync_mode(m as DisplayServer.VSyncMode)


## settings（SettingsManager.get_all()）をまとめて反映する。root はワールドのルート（ライトの検索元）
static func apply_all(settings: Dictionary, root: Node) -> void:
	apply_shadow(str(settings.get("shadow_quality", DEFAULT_SHADOW)), root)
	if root != null:
		apply_view_distance(str(settings.get("view_distance", DEFAULT_VIEW_DISTANCE)), root)
		if root.get_viewport() != null:
			apply_render_scale(int(settings.get("render_scale", DEFAULT_SCALE)), root.get_viewport())
			apply_msaa(str(settings.get("msaa", DEFAULT_MSAA)), root.get_viewport())
	apply_vsync(str(settings.get("vsync", DEFAULT_VSYNC)))
	apply_max_fps(int(settings.get("max_fps", DEFAULT_MAX_FPS)))
