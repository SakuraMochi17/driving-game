class_name AppVersion
extends RefCounted
## アプリケーションバージョン一元管理ヘルパー
## - 唯一の正本: Game/project.godot の [application] config/version
## - 開発中は "0.0.9-dev"（表示 "v0.0.9-dev"）、正式リリース時は project.godot のみ "0.0.9" に切り替える
## - user:// 保存先互換維持のため project.godot の config/name ("driving-game (v0.0.7)") は変更しない

const FALLBACK_VERSION: String = "0.0.9-dev"


static func get_version() -> String:
	var raw: String = str(ProjectSettings.get_setting("application/config/version", FALLBACK_VERSION)).strip_edges()
	if raw.begins_with("v") or raw.begins_with("V"):
		raw = raw.substr(1)
	if raw == "":
		return FALLBACK_VERSION
	return raw


static func get_display_version() -> String:
	return "v" + get_version()


static func get_engine_version_short() -> String:
	var info: Dictionary = Engine.get_version_info()
	return "%d.%d.%d" % [
		int(info.get("major", 4)),
		int(info.get("minor", 7)),
		int(info.get("patch", 2)),
	]
