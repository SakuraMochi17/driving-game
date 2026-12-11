class_name SettingsPanel
extends Control
## 共通設定画面（v0.0.6: タイトル画面・ポーズ画面の両方から利用可能）
## 言語切替（日本語 / English）と音量設定（マスター/エンジン/ロードノイズ/風切り音 0〜100%）を
## SettingsManager 経由で即時反映・永続化する。キーボード/マウス/ゲームパッド対応。

signal settings_changed(settings: Dictionary)
signal language_changed(locale: String)
signal settings_closed

@onready var _title_label: Label = get_node_or_null("Panel/Margin/VBox/TitleLabel") as Label
@onready var _lang_label: Label = get_node_or_null("Panel/Margin/VBox/LangRow/LangLabel") as Label
@onready var _btn_lang_ja: Button = get_node_or_null("Panel/Margin/VBox/LangRow/BtnLangJa") as Button
@onready var _btn_lang_en: Button = get_node_or_null("Panel/Margin/VBox/LangRow/BtnLangEn") as Button

@onready var _master_label: Label = get_node_or_null("Panel/Margin/VBox/MasterRow/MasterLabel") as Label
@onready var _master_slider: HSlider = get_node_or_null("Panel/Margin/VBox/MasterRow/MasterSlider") as HSlider
@onready var _master_value: Label = get_node_or_null("Panel/Margin/VBox/MasterRow/MasterValue") as Label

@onready var _engine_label: Label = get_node_or_null("Panel/Margin/VBox/EngineRow/EngineLabel") as Label
@onready var _engine_slider: HSlider = get_node_or_null("Panel/Margin/VBox/EngineRow/EngineSlider") as HSlider
@onready var _engine_value: Label = get_node_or_null("Panel/Margin/VBox/EngineRow/EngineValue") as Label

@onready var _road_label: Label = get_node_or_null("Panel/Margin/VBox/RoadRow/RoadLabel") as Label
@onready var _road_slider: HSlider = get_node_or_null("Panel/Margin/VBox/RoadRow/RoadSlider") as HSlider
@onready var _road_value: Label = get_node_or_null("Panel/Margin/VBox/RoadRow/RoadValue") as Label

@onready var _wind_label: Label = get_node_or_null("Panel/Margin/VBox/WindRow/WindLabel") as Label
@onready var _wind_slider: HSlider = get_node_or_null("Panel/Margin/VBox/WindRow/WindSlider") as HSlider
@onready var _wind_value: Label = get_node_or_null("Panel/Margin/VBox/WindRow/WindValue") as Label

@onready var _status_label: Label = get_node_or_null("Panel/Margin/VBox/StatusLabel") as Label
@onready var _btn_reset: Button = get_node_or_null("Panel/Margin/VBox/ActionRow/BtnReset") as Button
@onready var _btn_close: Button = get_node_or_null("Panel/Margin/VBox/ActionRow/BtnClose") as Button

var _settings_manager: SettingsManager
var _syncing_ui: bool = false
## 操作案内（自動 / キーボード固定 / ゲームパッド固定）。Phase 9-E 実機フィードバックで追加（シーンは変えずコードで追加）
var _prompt_label: Label
var _prompt_buttons: Dictionary = {}
## 画質設定（サブ画面）。開くボタンは「操作案内」の次の行（コードで追加）
var _gfx_panel: GraphicsPanel
var _btn_graphics: Button


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if _settings_manager == null:
		_settings_manager = SettingsManager.new()
		_settings_manager.load_settings()

	_build_input_prompt_row()
	_build_graphics_entry()
	_connect_signals()
	_sync_from_manager()
	refresh_texts()


func _build_input_prompt_row() -> void:
	var lang_row: Node = get_node_or_null("Panel/Margin/VBox/LangRow")
	if lang_row == null:
		return
	var vbox: Node = lang_row.get_parent()
	var row := HBoxContainer.new()
	row.name = "InputPromptRow"
	row.add_theme_constant_override("separation", 10)
	vbox.add_child(row)
	vbox.move_child(row, lang_row.get_index() + 1)
	_prompt_label = Label.new()
	_prompt_label.name = "InputPromptLabel"
	var ref_label: Label = _lang_label
	if ref_label != null:
		_prompt_label.custom_minimum_size = ref_label.custom_minimum_size
		_prompt_label.size_flags_horizontal = ref_label.size_flags_horizontal
		_prompt_label.add_theme_font_size_override("font_size", 15)
	row.add_child(_prompt_label)
	var group := ButtonGroup.new()
	for mode in SettingsManager.INPUT_PROMPT_MODES:
		var b := Button.new()
		b.name = "BtnInput" + mode.capitalize()
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = Control.FOCUS_ALL
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(_on_input_prompt_mode_selected.bind(mode))
		row.add_child(b)
		_prompt_buttons[mode] = b


func _build_graphics_entry() -> void:
	var anchor: Node = get_node_or_null("Panel/Margin/VBox/InputPromptRow")
	if anchor == null:
		return
	_btn_graphics = Button.new()
	_btn_graphics.name = "BtnGraphics"
	_btn_graphics.focus_mode = Control.FOCUS_ALL
	_btn_graphics.custom_minimum_size = Vector2(0, 34)
	_btn_graphics.pressed.connect(open_graphics)
	var vbox: Node = anchor.get_parent()
	vbox.add_child(_btn_graphics)
	vbox.move_child(_btn_graphics, anchor.get_index() + 1)
	_gfx_panel = GraphicsPanel.new()
	add_child(_gfx_panel)
	_gfx_panel.changed.connect(func(s: Dictionary) -> void: settings_changed.emit(s))
	_gfx_panel.closed.connect(func() -> void:
		if _btn_graphics != null:
			_btn_graphics.grab_focus())


func open_graphics() -> void:
	if _gfx_panel != null and _settings_manager != null:
		_gfx_panel.bind(_settings_manager)
		_gfx_panel.open_panel()


func get_graphics_panel() -> GraphicsPanel:
	return _gfx_panel


func get_input_prompt_button(mode: String) -> Button:
	return _prompt_buttons.get(mode) as Button


func _on_input_prompt_mode_selected(mode: String) -> void:
	if _syncing_ui or _settings_manager == null:
		return
	_settings_manager.set_input_prompt_mode(mode)
	_settings_manager.save_settings()
	if _status_label != null:
		_status_label.text = tr("SETTINGS_SAVED")
	settings_changed.emit(_settings_manager.get_all())


func bind_settings_manager(manager: SettingsManager) -> void:
	if manager == null:
		return
	_settings_manager = manager
	_sync_from_manager()
	refresh_texts()


func get_settings_manager() -> SettingsManager:
	return _settings_manager


func open_panel() -> void:
	visible = true
	if _status_label != null:
		_status_label.text = ""
	_sync_from_manager()
	refresh_texts()
	if _btn_lang_ja != null:
		_btn_lang_ja.grab_focus()


func close_panel() -> void:
	if not visible:
		return
	visible = false
	settings_closed.emit()


func is_open() -> bool:
	return visible


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if _gfx_panel != null and _gfx_panel.is_open():
		return   # 画質のサブ画面が自分で閉じる
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("ui_cancel_action") or event.is_action_pressed("game_pause"):
		get_viewport().set_input_as_handled()
		close_panel()


func _connect_signals() -> void:
	if _btn_lang_ja != null and not _btn_lang_ja.pressed.is_connected(_on_language_selected.bind("ja")):
		_btn_lang_ja.pressed.connect(_on_language_selected.bind("ja"))
	if _btn_lang_en != null and not _btn_lang_en.pressed.is_connected(_on_language_selected.bind("en")):
		_btn_lang_en.pressed.connect(_on_language_selected.bind("en"))

	if _master_slider != null and not _master_slider.value_changed.is_connected(_on_volume_slider_changed.bind("master")):
		_master_slider.value_changed.connect(_on_volume_slider_changed.bind("master"))
	if _engine_slider != null and not _engine_slider.value_changed.is_connected(_on_volume_slider_changed.bind("engine")):
		_engine_slider.value_changed.connect(_on_volume_slider_changed.bind("engine"))
	if _road_slider != null and not _road_slider.value_changed.is_connected(_on_volume_slider_changed.bind("road")):
		_road_slider.value_changed.connect(_on_volume_slider_changed.bind("road"))
	if _wind_slider != null and not _wind_slider.value_changed.is_connected(_on_volume_slider_changed.bind("wind")):
		_wind_slider.value_changed.connect(_on_volume_slider_changed.bind("wind"))

	if _btn_reset != null and not _btn_reset.pressed.is_connected(_on_reset_pressed):
		_btn_reset.pressed.connect(_on_reset_pressed)
	if _btn_close != null and not _btn_close.pressed.is_connected(_on_close_pressed):
		_btn_close.pressed.connect(_on_close_pressed)


func _sync_from_manager() -> void:
	if _settings_manager == null:
		return
	_syncing_ui = true
	var data: Dictionary = _settings_manager.get_all()
	var lang: String = str(data.get("language", "ja"))
	if _btn_lang_ja != null:
		_btn_lang_ja.button_pressed = (lang == "ja")
	if _btn_lang_en != null:
		_btn_lang_en.button_pressed = (lang == "en")

	var pmode: String = str(data.get("input_prompt_mode", SettingsManager.DEFAULT_INPUT_PROMPT_MODE))
	for k in _prompt_buttons.keys():
		(_prompt_buttons[k] as Button).button_pressed = (k == pmode)

	var m_val: int = int(data.get("master_volume", 80))
	var e_val: int = int(data.get("engine_volume", 80))
	var r_val: int = int(data.get("road_volume", 80))
	var w_val: int = int(data.get("wind_volume", 80))

	if _master_slider != null:
		_master_slider.value = float(m_val)
	if _engine_slider != null:
		_engine_slider.value = float(e_val)
	if _road_slider != null:
		_road_slider.value = float(r_val)
	if _wind_slider != null:
		_wind_slider.value = float(w_val)

	_update_volume_value_labels(m_val, e_val, r_val, w_val)
	_syncing_ui = false


func _update_volume_value_labels(m_val: int, e_val: int, r_val: int, w_val: int) -> void:
	if _master_value != null:
		_master_value.text = "%d%%" % m_val
	if _engine_value != null:
		_engine_value.text = "%d%%" % e_val
	if _road_value != null:
		_road_value.text = "%d%%" % r_val
	if _wind_value != null:
		_wind_value.text = "%d%%" % w_val


func refresh_texts() -> void:
	if _title_label != null:
		_title_label.text = tr("SETTINGS_TITLE")
	if _lang_label != null:
		_lang_label.text = tr("SETTINGS_LANGUAGE")
	if _btn_lang_ja != null:
		_btn_lang_ja.text = tr("SETTINGS_LANG_JA")
	if _btn_lang_en != null:
		_btn_lang_en.text = tr("SETTINGS_LANG_EN")
	if _btn_graphics != null:
		_btn_graphics.text = tr("SETTINGS_GRAPHICS")
	if _prompt_label != null:
		_prompt_label.text = tr("SETTINGS_INPUT_PROMPT")
	for k in _prompt_buttons.keys():
		(_prompt_buttons[k] as Button).text = tr("SETTINGS_INPUT_" + str(k).to_upper())
	if _master_label != null:
		_master_label.text = tr("SETTINGS_MASTER_VOL")
	if _engine_label != null:
		_engine_label.text = tr("SETTINGS_ENGINE_VOL")
	if _road_label != null:
		_road_label.text = tr("SETTINGS_ROAD_VOL")
	if _wind_label != null:
		_wind_label.text = tr("SETTINGS_WIND_VOL")
	if _btn_reset != null:
		_btn_reset.text = tr("SETTINGS_RESET")
	if _btn_close != null:
		_btn_close.text = tr("SETTINGS_CLOSE")


func _on_language_selected(lang: String) -> void:
	if _syncing_ui or _settings_manager == null:
		return
	_settings_manager.set_language(lang)
	_settings_manager.apply_language()
	_settings_manager.save_settings()
	_sync_from_manager()
	refresh_texts()
	if _status_label != null:
		_status_label.text = tr("SETTINGS_SAVED")
	language_changed.emit(lang)
	settings_changed.emit(_settings_manager.get_all())


func _on_volume_slider_changed(new_value: float, channel: String) -> void:
	if _syncing_ui or _settings_manager == null:
		return
	var pct: int = clampi(int(roundf(new_value)), 0, 100)
	_settings_manager.set_volume(channel, pct)
	_settings_manager.save_settings()
	var data: Dictionary = _settings_manager.get_all()
	_update_volume_value_labels(
		int(data.get("master_volume", 80)),
		int(data.get("engine_volume", 80)),
		int(data.get("road_volume", 80)),
		int(data.get("wind_volume", 80))
	)
	if _status_label != null:
		_status_label.text = tr("SETTINGS_SAVED")
	settings_changed.emit(data)


func _on_reset_pressed() -> void:
	if _settings_manager == null:
		return
	var data: Dictionary = _settings_manager.reset_to_defaults()
	_settings_manager.apply_language()
	_settings_manager.save_settings()
	_sync_from_manager()
	refresh_texts()
	if _status_label != null:
		_status_label.text = tr("SETTINGS_RESET_DONE")
	language_changed.emit(str(data.get("language", "ja")))
	settings_changed.emit(data)


func _on_close_pressed() -> void:
	close_panel()
