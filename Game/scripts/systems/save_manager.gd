class_name SaveManager
extends RefCounted
## セーブ・ロード管理モジュール（v0.0.6）
## - 保存先: user://saves/save_slot_0.json（一時ファイル .tmp / バックアップ .bak）
## - 一時ファイル書き出し → 既存本体バックアップ → 原子リネームによる破損防止
## - JSON 破損・必須キー欠落・未知の schema_version を検知し、既存セーブを絶対に上書きしない
## - テスト用に set_save_dir_override() で保存先を分離可能

const SAVE_SCHEMA_VERSION: int = 1
const GAME_VERSION: String = "0.0.7"
const DEFAULT_SAVE_DIR: String = "user://saves"
const SAVE_FILE_NAME: String = "save_slot_0.json"
const TEMP_SUFFIX: String = ".tmp"
const BACKUP_SUFFIX: String = ".bak"
const MAX_SAVE_STATIONARY_SPEED_MPS: float = 0.3

const REQUIRED_TOP_LEVEL_KEYS: Array[String] = [
	"schema_version",
	"game_version",
	"saved_at_unix",
	"economy",
	"clock",
	"vehicle",
]

var _save_dir_override: String = ""


func set_save_dir_override(dir_path: String) -> void:
	var cleaned: String = dir_path.strip_edges()
	while cleaned.length() > 1 and cleaned.ends_with("/") and not cleaned.ends_with("://"):
		cleaned = cleaned.substr(0, cleaned.length() - 1)
	_save_dir_override = cleaned


func clear_save_dir_override() -> void:
	_save_dir_override = ""


func get_save_dir() -> String:
	if _save_dir_override != "":
		return _save_dir_override
	return DEFAULT_SAVE_DIR


func get_save_path() -> String:
	return _join_path(get_save_dir(), SAVE_FILE_NAME)


func get_temp_path() -> String:
	return get_save_path() + TEMP_SUFFIX


func get_backup_path() -> String:
	return get_save_path() + BACKUP_SUFFIX


func has_save() -> bool:
	return FileAccess.file_exists(get_save_path())


func has_backup() -> bool:
	return FileAccess.file_exists(get_backup_path())


func can_manual_save(vehicle: Node, fuel_station: Node = null) -> Dictionary:
	if fuel_station != null and is_instance_valid(fuel_station):
		if fuel_station.has_method("is_refueling") and bool(fuel_station.call("is_refueling")):
			return {"allowed": false, "reason_key": "SAVE_ERR_REFUELING"}
		if fuel_station.has_method("is_settling") and bool(fuel_station.call("is_settling")):
			return {"allowed": false, "reason_key": "SAVE_ERR_SETTLING"}

	if vehicle == null or not is_instance_valid(vehicle):
		return {"allowed": false, "reason_key": "SAVE_ERR_NO_VEHICLE"}

	if vehicle.has_method("is_refueling_locked") and bool(vehicle.call("is_refueling_locked")):
		return {"allowed": false, "reason_key": "SAVE_ERR_REFUELING"}

	var is_stopped: bool = true
	if vehicle.has_method("is_stationary"):
		is_stopped = bool(vehicle.call("is_stationary"))
	if is_stopped and vehicle.has_method("get_horizontal_speed_mps"):
		var horiz_speed: float = float(vehicle.call("get_horizontal_speed_mps"))
		if horiz_speed >= MAX_SAVE_STATIONARY_SPEED_MPS:
			is_stopped = false

	if not is_stopped:
		return {"allowed": false, "reason_key": "SAVE_ERR_MOVING"}

	return {"allowed": true, "reason_key": ""}


func build_save_payload(
	economy_state: Dictionary,
	clock_state: Dictionary,
	vehicle_state: Dictionary,
	extensions: Dictionary = {},
	is_autosave: bool = false
) -> Dictionary:
	return {
		"schema_version": SAVE_SCHEMA_VERSION,
		"game_version": GAME_VERSION,
		"saved_at_unix": int(Time.get_unix_time_from_system()),
		"is_autosave": is_autosave,
		"economy": economy_state.duplicate(true),
		"clock": clock_state.duplicate(true),
		"vehicle": vehicle_state.duplicate(true),
		"extensions": extensions.duplicate(true),
	}


func save_game(
	payload: Dictionary,
	is_autosave: bool = false,
	simulate_interrupt: bool = false
) -> Dictionary:
	var save_path: String = get_save_path()
	var temp_path: String = get_temp_path()
	var backup_path: String = get_backup_path()

	# 必須セクション（economy / clock / vehicle）の型を検証し、不完全なペイロードの保存を防ぐ
	var economy_raw: Variant = payload.get("economy", null)
	var clock_raw: Variant = payload.get("clock", null)
	var vehicle_raw: Variant = payload.get("vehicle", null)
	if not (economy_raw is Dictionary) or not (clock_raw is Dictionary) or not (vehicle_raw is Dictionary):
		return {
			"ok": false,
			"error_code": "INVALID_PAYLOAD",
			"error_key": "SAVE_ERR_INVALID_PAYLOAD",
			"path": save_path,
			"backup_created": false,
			"interrupted": false,
		}

	var extensions_raw: Variant = payload.get("extensions", {})
	var extensions_dict: Dictionary = (extensions_raw as Dictionary).duplicate(true) if extensions_raw is Dictionary else {}

	var save_doc: Dictionary = {
		"schema_version": SAVE_SCHEMA_VERSION,
		"game_version": str(payload.get("game_version", GAME_VERSION)),
		"saved_at_unix": _to_int(payload.get("saved_at_unix", int(Time.get_unix_time_from_system())), int(Time.get_unix_time_from_system())),
		"is_autosave": is_autosave,
		"economy": (economy_raw as Dictionary).duplicate(true),
		"clock": (clock_raw as Dictionary).duplicate(true),
		"vehicle": (vehicle_raw as Dictionary).duplicate(true),
		"extensions": extensions_dict,
	}

	var abs_dir: String = _to_absolute_path(get_save_dir())
	var mkdir_err: Error = DirAccess.make_dir_recursive_absolute(abs_dir)
	if mkdir_err != OK and not DirAccess.dir_exists_absolute(abs_dir):
		return {
			"ok": false,
			"error_code": "DIR_CREATE_FAILED",
			"error_key": "SAVE_ERR_WRITE_FAILED",
			"path": save_path,
			"backup_created": false,
			"interrupted": false,
		}

	var json_text: String = JSON.stringify(save_doc, "\t")

	# 1. 一時ファイル（.tmp）へ書き出し
	var tmp_file: FileAccess = FileAccess.open(temp_path, FileAccess.WRITE)
	if tmp_file == null:
		return {
			"ok": false,
			"error_code": "TEMP_OPEN_FAILED",
			"error_key": "SAVE_ERR_WRITE_FAILED",
			"path": save_path,
			"backup_created": false,
			"interrupted": false,
		}

	if simulate_interrupt:
		# 書き込み途中中断を再現：一時ファイルに不完全データを残して停止し、既存本体と .bak を一切触らない
		var partial_len: int = mini(json_text.length(), 32)
		tmp_file.store_string(json_text.substr(0, partial_len))
		tmp_file.flush()
		tmp_file.close()
		return {
			"ok": false,
			"error_code": "SIMULATED_INTERRUPT",
			"error_key": "SAVE_ERR_INTERRUPTED",
			"path": save_path,
			"backup_created": false,
			"interrupted": true,
		}

	tmp_file.store_string(json_text)
	tmp_file.flush()
	tmp_file.close()

	# 一時ファイルの書き戻し検証（破損ファイルを本体に置換しない）
	var verify_file: FileAccess = FileAccess.open(temp_path, FileAccess.READ)
	if verify_file == null:
		return {
			"ok": false,
			"error_code": "TEMP_VERIFY_FAILED",
			"error_key": "SAVE_ERR_WRITE_FAILED",
			"path": save_path,
			"backup_created": false,
			"interrupted": false,
		}
	var verify_text: String = verify_file.get_as_text()
	verify_file.close()
	var verify_json := JSON.new()
	if verify_json.parse(verify_text) != OK or not (verify_json.data is Dictionary):
		return {
			"ok": false,
			"error_code": "TEMP_VERIFY_FAILED",
			"error_key": "SAVE_ERR_WRITE_FAILED",
			"path": save_path,
			"backup_created": false,
			"interrupted": false,
		}

	var abs_save: String = _to_absolute_path(save_path)
	var abs_temp: String = _to_absolute_path(temp_path)
	var abs_backup: String = _to_absolute_path(backup_path)

	# 2. 既存セーブ本体があれば .bak へバックアップ
	var backup_created: bool = false
	if FileAccess.file_exists(save_path):
		var copy_err: Error = DirAccess.copy_absolute(abs_save, abs_backup)
		if copy_err != OK:
			return {
				"ok": false,
				"error_code": "BACKUP_FAILED",
				"error_key": "SAVE_ERR_WRITE_FAILED",
				"path": save_path,
				"backup_created": false,
				"interrupted": false,
			}
		backup_created = true

	# 3. 一時ファイルを本体へ原子リネーム
	var rename_err: Error = DirAccess.rename_absolute(abs_temp, abs_save)
	if rename_err != OK and FileAccess.file_exists(save_path):
		# Windows 等で既存ファイル上書きリネームが拒否された場合のフォールバック（.bak 退避済み）
		DirAccess.remove_absolute(abs_save)
		rename_err = DirAccess.rename_absolute(abs_temp, abs_save)

	if rename_err != OK:
		return {
			"ok": false,
			"error_code": "RENAME_FAILED",
			"error_key": "SAVE_ERR_WRITE_FAILED",
			"path": save_path,
			"backup_created": backup_created,
			"interrupted": false,
		}

	return {
		"ok": true,
		"error_code": "",
		"error_key": "",
		"path": save_path,
		"backup_created": backup_created,
		"interrupted": false,
	}


func load_game() -> Dictionary:
	var save_path: String = get_save_path()
	if not FileAccess.file_exists(save_path):
		return {
			"ok": false,
			"error_code": "SAVE_NOT_FOUND",
			"error_key": "LOAD_ERR_NOT_FOUND",
			"data": {},
		}

	# 読み取り専用で開く（破損・エラー時に既存ファイルを絶対に上書き・削除しない）
	var file: FileAccess = FileAccess.open(save_path, FileAccess.READ)
	if file == null:
		return {
			"ok": false,
			"error_code": "READ_FAILED",
			"error_key": "LOAD_ERR_READ_FAILED",
			"data": {},
		}

	var raw_text: String = file.get_as_text()
	file.close()

	if raw_text.strip_edges() == "":
		return {
			"ok": false,
			"error_code": "CORRUPTED_JSON",
			"error_key": "LOAD_ERR_CORRUPTED",
			"data": {},
		}

	var json := JSON.new()
	var parse_err: Error = json.parse(raw_text)
	if parse_err != OK or not (json.data is Dictionary):
		return {
			"ok": false,
			"error_code": "CORRUPTED_JSON",
			"error_key": "LOAD_ERR_CORRUPTED",
			"data": {},
		}

	return validate_save_data(json.data)


func validate_save_data(raw_data: Variant) -> Dictionary:
	if not (raw_data is Dictionary):
		return {
			"ok": false,
			"error_code": "CORRUPTED_JSON",
			"error_key": "LOAD_ERR_CORRUPTED",
			"data": {},
		}

	var parsed: Dictionary = raw_data as Dictionary

	# 必須トップレベルキー検査
	for req_key in REQUIRED_TOP_LEVEL_KEYS:
		if not parsed.has(req_key):
			return {
				"ok": false,
				"error_code": "MISSING_REQUIRED_KEYS",
				"error_key": "LOAD_ERR_CORRUPTED",
				"data": {},
			}

	# schema_version 検証（未知のバージョン・非整数を拒否）
	var ver_raw: Variant = parsed.get("schema_version")
	if not (ver_raw is int or ver_raw is float):
		return {
			"ok": false,
			"error_code": "UNSUPPORTED_SCHEMA_VERSION",
			"error_key": "LOAD_ERR_UNSUPPORTED_VERSION",
			"data": {},
		}
	var ver_float: float = float(ver_raw)
	var ver_int: int = int(roundi(ver_float))
	if absf(ver_float - float(ver_int)) > 0.0001 or ver_int != SAVE_SCHEMA_VERSION:
		return {
			"ok": false,
			"error_code": "UNSUPPORTED_SCHEMA_VERSION",
			"error_key": "LOAD_ERR_UNSUPPORTED_VERSION",
			"data": {},
		}

	# セクション型検証
	if not (parsed["economy"] is Dictionary) or not (parsed["clock"] is Dictionary) or not (parsed["vehicle"] is Dictionary):
		return {
			"ok": false,
			"error_code": "INVALID_STRUCTURE",
			"error_key": "LOAD_ERR_CORRUPTED",
			"data": {},
		}

	if parsed.has("extensions") and not (parsed["extensions"] is Dictionary):
		return {
			"ok": false,
			"error_code": "INVALID_STRUCTURE",
			"error_key": "LOAD_ERR_CORRUPTED",
			"data": {},
		}

	var normalized: Dictionary = parsed.duplicate(true)
	normalized["schema_version"] = ver_int
	normalized["game_version"] = str(parsed.get("game_version", GAME_VERSION))
	normalized["saved_at_unix"] = _to_int(parsed.get("saved_at_unix", 0), 0)
	normalized["is_autosave"] = bool(parsed.get("is_autosave", false))
	if not normalized.has("extensions"):
		normalized["extensions"] = {}

	return {
		"ok": true,
		"error_code": "",
		"error_key": "",
		"data": normalized,
	}


func delete_save() -> void:
	for path in [get_save_path(), get_temp_path(), get_backup_path()]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(_to_absolute_path(path))


func _join_path(dir_path: String, file_name: String) -> String:
	if dir_path.ends_with("/") or dir_path.ends_with("://"):
		return dir_path + file_name
	return dir_path + "/" + file_name


func _to_absolute_path(path: String) -> String:
	if path.begins_with("user://") or path.begins_with("res://"):
		return ProjectSettings.globalize_path(path)
	return path


func _to_int(val: Variant, fallback: int) -> int:
	if val is int:
		return val
	if val is float:
		return int(roundi(val))
	if val is String and str(val).is_valid_int():
		return int(str(val))
	return fallback
