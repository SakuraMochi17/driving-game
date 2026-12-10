class_name TitleScreen
extends Control
## タイトル画面（v0.0.6）
## はじめから / つづきから / 設定 / ゲーム終了を提供し、
## 既存セーブあり時の確認、破損セーブ時の安全保護、キーボード/マウス/ゲームパッド操作に対応する。

const MAIN_WORLD_SCENE_PATH: String = "res://scenes/world/main_test_world.tscn"

## タイトル画面の「つづきから」からメインワールドへ遷移する際の自動ロード連携フラグ
static var pending_load_on_world_start: bool = false

@onready var _title_label: Label = get_node_or_null("CenterContainer/MainPanel/Margin/VBox/TitleLabel") as Label
@onready var _subtitle_label: Label = get_node_or_null("CenterContainer/MainPanel/Margin/VBox/SubtitleLabel") as Label
@onready var _save_state_label: Label = get_node_or_null("CenterContainer/MainPanel/Margin/VBox/SaveStateLabel") as Label
@onready var _btn_continue: Button = get_node_or_null("CenterContainer/MainPanel/Margin/VBox/BtnContinue") as Button
@onready var _btn_new_game: Button = get_node_or_null("CenterContainer/MainPanel/Margin/VBox/BtnNewGame") as Button
@onready var _btn_settings: Button = get_node_or_null("CenterContainer/MainPanel/Margin/VBox/BtnSettings") as Button
@onready var _btn_quit: Button = get_node_or_null("CenterContainer/MainPanel/Margin/VBox/BtnQuit") as Button
@onready var _status_label: Label = get_node_or_null("CenterContainer/MainPanel/Margin/VBox/StatusLabel") as Label
@onready var _hint_label: Label = get_node_or_null("CenterContainer/MainPanel/Margin/VBox/HintLabel") as Label

@onready var _confirm_overlay: Control = get_node_or_null("ConfirmOverlay") as Control
@onready var _confirm_title: Label = get_node_or_null("ConfirmOverlay/ConfirmPanel/Margin/VBox/ConfirmTitle") as Label
@onready var _confirm_body: Label = get_node_or_null("ConfirmOverlay/ConfirmPanel/Margin/VBox/ConfirmBody") as Label
@onready var _btn_confirm_cancel: Button = get_node_or_null("ConfirmOverlay/ConfirmPanel/Margin/VBox/BtnRow/BtnConfirmCancel") as Button
@onready var _btn_confirm_ok: Button = get_node_or_null("ConfirmOverlay/ConfirmPanel/Margin/VBox/BtnRow/BtnConfirmOk") as Button

@onready var _settings_panel: SettingsPanel = get_node_or_null("SettingsPanel") as SettingsPanel

var _save_manager: SaveManager
var _settings_manager: SettingsManager


func _ready() -> void:
	get_tree().paused = false

	_settings_manager = SettingsManager.new()
	_settings_manager.load_settings()
	_settings_manager.apply_language()

	_save_manager = SaveManager.new()

	_connect_signals()
	if _settings_panel != null:
		_settings_panel.bind_settings_manager(_settings_manager)
	_setup_input_prompts()

	_refresh_save_state()
	refresh_texts()
	_focus_default_button()


func _connect_signals() -> void:
	if _btn_continue != null and not _btn_continue.pressed.is_connected(_on_continue_pressed):
		_btn_continue.pressed.connect(_on_continue_pressed)
	if _btn_new_game != null and not _btn_new_game.pressed.is_connected(_on_new_game_pressed):
		_btn_new_game.pressed.connect(_on_new_game_pressed)
	if _btn_settings != null and not _btn_settings.pressed.is_connected(_on_settings_pressed):
		_btn_settings.pressed.connect(_on_settings_pressed)
	if _btn_quit != null and not _btn_quit.pressed.is_connected(_on_quit_pressed):
		_btn_quit.pressed.connect(_on_quit_pressed)

	if _btn_confirm_cancel != null and not _btn_confirm_cancel.pressed.is_connected(_on_confirm_cancel_pressed):
		_btn_confirm_cancel.pressed.connect(_on_confirm_cancel_pressed)
	if _btn_confirm_ok != null and not _btn_confirm_ok.pressed.is_connected(_on_confirm_ok_pressed):
		_btn_confirm_ok.pressed.connect(_on_confirm_ok_pressed)

	if _settings_panel != null:
		if not _settings_panel.language_changed.is_connected(_on_language_changed):
			_settings_panel.language_changed.connect(_on_language_changed)
		if not _settings_panel.settings_closed.is_connected(_on_settings_closed):
			_settings_panel.settings_closed.connect(_on_settings_closed)


func _unhandled_input(event: InputEvent) -> void:
	if _settings_panel != null and _settings_panel.is_open():
		return

	if _confirm_overlay != null and _confirm_overlay.visible:
		if event.is_action_pressed("ui_cancel") or event.is_action_pressed("ui_cancel_action"):
			get_viewport().set_input_as_handled()
			_on_confirm_cancel_pressed()
		return


func _refresh_save_state() -> void:
	var has_save: bool = _save_manager != null and _save_manager.has_save()
	if _btn_continue != null:
		_btn_continue.disabled = not has_save
	if _save_state_label != null:
		_save_state_label.text = tr("TITLE_SAVE_FOUND") if has_save else tr("TITLE_NO_SAVE")


func _focus_default_button() -> void:
	if _btn_continue != null and not _btn_continue.disabled:
		_btn_continue.grab_focus()
	elif _btn_new_game != null:
		_btn_new_game.grab_focus()


func refresh_texts() -> void:
	if _title_label != null:
		_title_label.text = tr("APP_TITLE")
	if _subtitle_label != null:
		_subtitle_label.text = tr("TITLE_SUBTITLE") % AppVersion.get_display_version()
	if _btn_continue != null:
		_btn_continue.text = tr("TITLE_CONTINUE")
	if _btn_new_game != null:
		_btn_new_game.text = tr("TITLE_NEW_GAME")
	if _btn_settings != null:
		_btn_settings.text = tr("TITLE_SETTINGS")
	if _btn_quit != null:
		_btn_quit.text = tr("TITLE_QUIT")
	if _hint_label != null:
		_hint_label.text = ""
	if _confirm_title != null:
		_confirm_title.text = tr("TITLE_NEW_GAME_CONFIRM_TITLE")
	if _confirm_body != null:
		_confirm_body.text = tr("TITLE_NEW_GAME_CONFIRM_BODY")
	if _btn_confirm_cancel != null:
		_btn_confirm_cancel.text = tr("TITLE_NEW_GAME_CONFIRM_CANCEL")
	if _btn_confirm_ok != null:
		_btn_confirm_ok.text = tr("TITLE_NEW_GAME_CONFIRM_OK")
	_refresh_save_state()


func get_save_manager() -> SaveManager:
	return _save_manager


## Phase 9-E 実機フィードバック: 決定・戻るの操作案内をデバイス別のボタン形状で出す（旧 TITLE_HINT の置き換え）
var _input_tracker: InputDeviceTracker


func _setup_input_prompts() -> void:
	_input_tracker = InputDeviceTracker.new()
	_input_tracker.name = "InputDeviceTracker"
	add_child(_input_tracker)
	_input_tracker.set_mode(_settings_manager.get_input_prompt_mode())
	if _settings_manager != null and not _settings_manager.settings_changed.is_connected(_on_input_settings_changed):
		_settings_manager.settings_changed.connect(_on_input_settings_changed)
	if _hint_label == null:
		return
	var parent: Node = _hint_label.get_parent()
	var row := HBoxContainer.new()
	row.name = "HintPrompts"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 18)
	parent.add_child(row)
	parent.move_child(row, _hint_label.get_index())
	_hint_label.visible = false
	row.add_child(InputPromptRow.new(["ui_accept"] as Array[String], "PROMPT_CONFIRM", 20.0, 13))
	row.add_child(InputPromptRow.new(["ui_cancel"] as Array[String], "PROMPT_BACK", 20.0, 13))


func _on_input_settings_changed(settings: Dictionary) -> void:
	if _input_tracker != null:
		_input_tracker.set_mode(str(settings.get("input_prompt_mode", InputDeviceTracker.MODE_AUTO)))


func get_settings_manager() -> SettingsManager:
	return _settings_manager


func is_continue_enabled() -> bool:
	return _btn_continue != null and not _btn_continue.disabled


func is_confirm_dialog_visible() -> bool:
	return _confirm_overlay != null and _confirm_overlay.visible


func get_status_message() -> String:
	return _status_label.text if _status_label != null else ""


func open_settings() -> void:
	if _settings_panel != null:
		_settings_panel.open_panel()


func request_new_game() -> void:
	_on_new_game_pressed()


func request_continue() -> bool:
	return _attempt_continue()


func _on_new_game_pressed() -> void:
	if _status_label != null:
		_status_label.text = ""
	if _save_manager != null and _save_manager.has_save():
		if _confirm_overlay != null:
			_confirm_overlay.visible = true
			if _btn_confirm_cancel != null:
				_btn_confirm_cancel.grab_focus()
		return
	_start_new_game()


func _on_confirm_cancel_pressed() -> void:
	if _confirm_overlay != null:
		_confirm_overlay.visible = false
	if _btn_new_game != null:
		_btn_new_game.grab_focus()


func _on_confirm_ok_pressed() -> void:
	if _confirm_overlay != null:
		_confirm_overlay.visible = false
	_start_new_game()


func _start_new_game() -> void:
	pending_load_on_world_start = false
	get_tree().change_scene_to_file(MAIN_WORLD_SCENE_PATH)


func _on_continue_pressed() -> void:
	_attempt_continue()


func _attempt_continue() -> bool:
	if _save_manager == null or not _save_manager.has_save():
		if _status_label != null:
			_status_label.text = tr("LOAD_ERR_NOT_FOUND")
		_refresh_save_state()
		return false

	# 遷移前にセーブデータの整合性を検証（破損時は既存セーブを上書きせずエラー案内）
	var check_res: Dictionary = _save_manager.load_game()
	if not bool(check_res.get("ok", false)):
		var err_key: String = str(check_res.get("error_key", "LOAD_ERR_CORRUPTED"))
		if _status_label != null:
			_status_label.text = tr(err_key)
		return false

	pending_load_on_world_start = true
	get_tree().change_scene_to_file(MAIN_WORLD_SCENE_PATH)
	return true


func _on_settings_pressed() -> void:
	open_settings()


func _on_settings_closed() -> void:
	refresh_texts()
	if _btn_settings != null:
		_btn_settings.grab_focus()


func _on_language_changed(_locale: String) -> void:
	refresh_texts()


func _on_quit_pressed() -> void:
	get_tree().quit()
