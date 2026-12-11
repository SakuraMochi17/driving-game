class_name SettingsManager
extends RefCounted
## 設定永続化モジュール（v0.0.6）
## - 保存先: user://settings.cfg（進行セーブデータとは完全分離）
## - 管理項目: language ("ja" / "en", 既定 "ja"),
##   master_volume / engine_volume / road_volume / wind_volume (0..100, 既定 80)
## - テスト用に set_settings_path_override() を提供

signal settings_changed(settings: Dictionary)
signal language_changed(lang: String)

const DEFAULT_SETTINGS_PATH: String = "user://settings.cfg"
const DEFAULT_LANGUAGE: String = "ja"
const SUPPORTED_LANGUAGES: Array[String] = ["ja", "en"]
const DEFAULT_VOLUME_PERCENT: int = 80
## 操作案内のデバイス（Phase 9-E 実機フィードバック）: auto / keyboard / gamepad
const DEFAULT_INPUT_PROMPT_MODE: String = "auto"
const INPUT_PROMPT_MODES: Array[String] = ["auto", "keyboard", "gamepad"]

const VOLUME_KEY_MAP: Dictionary = {
	"master": "master_volume",
	"master_volume": "master_volume",
	"engine": "engine_volume",
	"engine_volume": "engine_volume",
	"road": "road_volume",
	"road_volume": "road_volume",
	"wind": "wind_volume",
	"wind_volume": "wind_volume",
}

var _settings_path_override: String = ""
var _settings: Dictionary = {
	"language": DEFAULT_LANGUAGE,
	"master_volume": DEFAULT_VOLUME_PERCENT,
	"engine_volume": DEFAULT_VOLUME_PERCENT,
	"road_volume": DEFAULT_VOLUME_PERCENT,
	"wind_volume": DEFAULT_VOLUME_PERCENT,
	"input_prompt_mode": DEFAULT_INPUT_PROMPT_MODE,
	"graphics_preset": GraphicsSettings.DEFAULT_PRESET,
	"shadow_quality": GraphicsSettings.DEFAULT_SHADOW,
	"view_distance": GraphicsSettings.DEFAULT_VIEW_DISTANCE,
	"render_scale": GraphicsSettings.DEFAULT_SCALE,
	"msaa": GraphicsSettings.DEFAULT_MSAA,
	"vsync": GraphicsSettings.DEFAULT_VSYNC,
	"max_fps": GraphicsSettings.DEFAULT_MAX_FPS,
	"show_fps": false,
}


func set_settings_path_override(path: String) -> void:
	_settings_path_override = path.strip_edges()


func clear_settings_path_override() -> void:
	_settings_path_override = ""


func get_settings_path() -> String:
	if _settings_path_override != "":
		return _settings_path_override
	return DEFAULT_SETTINGS_PATH


func get_defaults() -> Dictionary:
	return {
		"language": DEFAULT_LANGUAGE,
		"master_volume": DEFAULT_VOLUME_PERCENT,
		"engine_volume": DEFAULT_VOLUME_PERCENT,
		"road_volume": DEFAULT_VOLUME_PERCENT,
		"wind_volume": DEFAULT_VOLUME_PERCENT,
		"input_prompt_mode": DEFAULT_INPUT_PROMPT_MODE,
		"graphics_preset": GraphicsSettings.DEFAULT_PRESET,
		"shadow_quality": GraphicsSettings.DEFAULT_SHADOW,
		"view_distance": GraphicsSettings.DEFAULT_VIEW_DISTANCE,
		"render_scale": GraphicsSettings.DEFAULT_SCALE,
		"msaa": GraphicsSettings.DEFAULT_MSAA,
		"vsync": GraphicsSettings.DEFAULT_VSYNC,
		"max_fps": GraphicsSettings.DEFAULT_MAX_FPS,
		"show_fps": false,
	}


func get_all() -> Dictionary:
	return _settings.duplicate(true)


func get_language() -> String:
	return str(_settings.get("language", DEFAULT_LANGUAGE))


func get_input_prompt_mode() -> String:
	return _normalize_input_prompt_mode(str(_settings.get("input_prompt_mode", DEFAULT_INPUT_PROMPT_MODE)))


func set_input_prompt_mode(mode: String) -> String:
	_settings["input_prompt_mode"] = _normalize_input_prompt_mode(mode)
	settings_changed.emit(get_all())
	return get_input_prompt_mode()


static func _normalize_input_prompt_mode(mode: String) -> String:
	var m: String = mode.strip_edges().to_lower()
	return m if m in INPUT_PROMPT_MODES else DEFAULT_INPUT_PROMPT_MODE


## 画質設定（Phase 9-F）。key: graphics_preset（light / standard / high をまとめて適用）/ shadow_quality / view_distance /
## render_scale / msaa / vsync / max_fps / show_fps。不正な値は既定値へ正規化する。
## 個別項目を変えると、4 項目がどのプリセットとも一致しなければ graphics_preset は "custom" になる
func set_graphics(key: String, value: Variant) -> void:
	match key:
		"graphics_preset":
			var name: String = str(value)
			if GraphicsSettings.PRESETS.has(name):
				for k in GraphicsSettings.PRESET_KEYS:
					_settings[k] = (GraphicsSettings.PRESETS[name] as Dictionary)[k]
		"shadow_quality":
			_settings[key] = GraphicsSettings.normalize_shadow(str(value))
		"view_distance":
			_settings[key] = GraphicsSettings.normalize_view_distance(str(value))
		"render_scale":
			_settings[key] = GraphicsSettings.normalize_scale(int(value))
		"msaa":
			_settings[key] = GraphicsSettings.normalize_msaa(str(value))
		"vsync":
			_settings[key] = GraphicsSettings.normalize_vsync(str(value))
		"max_fps":
			_settings[key] = GraphicsSettings.normalize_max_fps(int(value))
		"show_fps":
			_settings[key] = bool(value)
		_:
			return
	_settings["graphics_preset"] = GraphicsSettings.detect_preset(_settings)


func get_volume(channel: String) -> int:
	var key: String = _resolve_volume_key(channel)
	if key == "":
		return DEFAULT_VOLUME_PERCENT
	return int(_settings.get(key, DEFAULT_VOLUME_PERCENT))


func set_language(lang: String) -> String:
	var normalized: String = _normalize_language(lang)
	_settings["language"] = normalized
	apply_language()
	language_changed.emit(normalized)
	settings_changed.emit(get_all())
	return normalized


func set_volume(channel: String, percent: int) -> int:
	var key: String = _resolve_volume_key(channel)
	if key == "":
		return -1
	var clamped: int = clampi(percent, 0, 100)
	_settings[key] = clamped
	settings_changed.emit(get_all())
	return clamped


func apply_language() -> void:
	var lang: String = _normalize_language(str(_settings.get("language", DEFAULT_LANGUAGE)))
	TranslationServer.set_locale(lang)


func apply_to_audio(audio_controller: Node) -> void:
	if audio_controller != null and is_instance_valid(audio_controller) and audio_controller.has_method("apply_volume_settings"):
		audio_controller.call(
			"apply_volume_settings",
			int(_settings["master_volume"]),
			int(_settings["engine_volume"]),
			int(_settings["road_volume"]),
			int(_settings["wind_volume"])
		)


func load_settings() -> Dictionary:
	var defaults: Dictionary = get_defaults()
	_settings = defaults.duplicate(true)

	var path: String = get_settings_path()
	if FileAccess.file_exists(path):
		var cfg := ConfigFile.new()
		var err: Error = cfg.load(path)
		if err == OK:
			var raw_lang: Variant = cfg.get_value("general", "language", DEFAULT_LANGUAGE)
			_settings["language"] = _normalize_language(str(raw_lang))
			_settings["master_volume"] = _parse_volume(cfg.get_value("audio", "master_volume", DEFAULT_VOLUME_PERCENT), DEFAULT_VOLUME_PERCENT)
			_settings["engine_volume"] = _parse_volume(cfg.get_value("audio", "engine_volume", DEFAULT_VOLUME_PERCENT), DEFAULT_VOLUME_PERCENT)
			_settings["road_volume"] = _parse_volume(cfg.get_value("audio", "road_volume", DEFAULT_VOLUME_PERCENT), DEFAULT_VOLUME_PERCENT)
			_settings["wind_volume"] = _parse_volume(cfg.get_value("audio", "wind_volume", DEFAULT_VOLUME_PERCENT), DEFAULT_VOLUME_PERCENT)
			_settings["input_prompt_mode"] = _normalize_input_prompt_mode(str(cfg.get_value("general", "input_prompt_mode", DEFAULT_INPUT_PROMPT_MODE)))
			for gk in ["shadow_quality", "view_distance", "render_scale", "msaa", "vsync", "max_fps", "show_fps"]:
				set_graphics(gk, cfg.get_value("graphics", gk, _settings[gk]))

	apply_language()
	settings_changed.emit(get_all())
	return get_all()


func save_settings() -> bool:
	var path: String = get_settings_path()
	var abs_path: String = _to_absolute_path(path)
	var parent_dir: String = abs_path.get_base_dir()
	if parent_dir != "":
		var mkdir_err: Error = DirAccess.make_dir_recursive_absolute(parent_dir)
		if mkdir_err != OK and not DirAccess.dir_exists_absolute(parent_dir):
			return false

	var cfg := ConfigFile.new()
	cfg.set_value("general", "language", _normalize_language(str(_settings.get("language", DEFAULT_LANGUAGE))))
	cfg.set_value("general", "input_prompt_mode", get_input_prompt_mode())
	for gk in ["shadow_quality", "view_distance", "render_scale", "msaa", "vsync", "max_fps", "show_fps"]:
		cfg.set_value("graphics", gk, _settings.get(gk))
	cfg.set_value("audio", "master_volume", clampi(int(_settings.get("master_volume", DEFAULT_VOLUME_PERCENT)), 0, 100))
	cfg.set_value("audio", "engine_volume", clampi(int(_settings.get("engine_volume", DEFAULT_VOLUME_PERCENT)), 0, 100))
	cfg.set_value("audio", "road_volume", clampi(int(_settings.get("road_volume", DEFAULT_VOLUME_PERCENT)), 0, 100))
	cfg.set_value("audio", "wind_volume", clampi(int(_settings.get("wind_volume", DEFAULT_VOLUME_PERCENT)), 0, 100))

	return cfg.save(path) == OK


func reset_to_defaults() -> Dictionary:
	_settings = get_defaults()
	apply_language()
	language_changed.emit(get_language())
	settings_changed.emit(get_all())
	return get_all()


func _normalize_language(lang: String) -> String:
	var lower: String = lang.strip_edges().to_lower()
	if lower in SUPPORTED_LANGUAGES:
		return lower
	if lower.begins_with("ja"):
		return "ja"
	if lower.begins_with("en"):
		return "en"
	return DEFAULT_LANGUAGE


func _resolve_volume_key(channel: String) -> String:
	var lower: String = channel.strip_edges().to_lower()
	return str(VOLUME_KEY_MAP.get(lower, ""))


func _parse_volume(raw: Variant, fallback: int) -> int:
	if raw is int:
		return clampi(raw, 0, 100)
	if raw is float:
		return clampi(int(roundi(raw)), 0, 100)
	if raw is String and str(raw).is_valid_int():
		return clampi(int(str(raw)), 0, 100)
	return fallback


func _to_absolute_path(path: String) -> String:
	if path.begins_with("user://") or path.begins_with("res://"):
		return ProjectSettings.globalize_path(path)
	return path
