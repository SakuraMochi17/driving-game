class_name DrivingHud
extends CanvasLayer
## 運転用 HUD（v0.0.7: 通常走行HUDと詳細HUD分離、ゲーム内時計/季節/所持金/ヘッドライト/ウインカー表示、
## パーキングブレーキON/OFF表示、ポーズメニュー・設定画面連携、経済連携給油UI、日英多言語対応）

signal pause_resume_requested
signal pause_save_requested
signal pause_load_requested
signal pause_title_requested
signal pause_quit_requested
## ポーズメニューから生活系の画面（map / inventory / roadside / cargo）を開く要求（パッドのボタン割り当て競合を避けるための入口）
signal pause_life_requested(kind: String)
signal settings_updated(settings: Dictionary)
signal menu_state_changed

# 通常走行 HUD（左上: 日時・所持金・ライト・ウインカー）
@onready var _date_time_label: Label = get_node_or_null("RootControl/TopInfoPanel/VBox/DateTimeLabel") as Label
@onready var _balance_label: Label = get_node_or_null("RootControl/TopInfoPanel/VBox/BalanceLabel") as Label
@onready var _headlights_label: Label = get_node_or_null("RootControl/TopInfoPanel/VBox/HeadlightsLabel") as Label
@onready var _blinker_label: Label = get_node_or_null("RootControl/TopInfoPanel/VBox/BlinkerLabel") as Label

# 開発用詳細 HUD（右上、F3 で切替）
@onready var _debug_panel: Control = get_node_or_null("RootControl/DebugPanel") as Control
@onready var _status_label: Label = get_node_or_null("RootControl/DebugPanel/VBox/StatusLabel") as Label
@onready var _input_debug_label: Label = get_node_or_null("RootControl/DebugPanel/VBox/InputDebugLabel") as Label
@onready var _env_debug_label: Label = get_node_or_null("RootControl/DebugPanel/VBox/EnvDebugLabel") as Label
@onready var _road_debug_label: Label = get_node_or_null("RootControl/DebugPanel/VBox/RoadDebugLabel") as Label
@onready var _dev_status_label: Label = get_node_or_null("RootControl/DebugPanel/VBox/DevStatusLabel") as Label

# 通知・ガソリンスタンド案内・操作説明
@onready var _notice_panel: Control = get_node_or_null("RootControl/NoticePanel") as Control
@onready var _notice_label: Label = get_node_or_null("RootControl/NoticePanel/NoticeLabel") as Label
@onready var _station_prompt_panel: Control = get_node_or_null("RootControl/StationPromptPanel") as Control
@onready var _station_prompt_label: Label = get_node_or_null("RootControl/StationPromptPanel/StationPromptLabel") as Label
@onready var _boarding_prompt_panel: Control = get_node_or_null("RootControl/BoardingPromptPanel") as Control
@onready var _boarding_prompt_label: Label = get_node_or_null("RootControl/BoardingPromptPanel/BoardingPromptLabel") as Label
@onready var _help_label: Label = get_node_or_null("RootControl/HelpPanel/HelpLabel") as Label

# メーター類（右下）
@onready var _speed_panel: Control = get_node_or_null("RootControl/SpeedPanel") as Control
@onready var _speed_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/SpeedLabel") as Label
@onready var _rpm_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/RpmLabel") as Label
@onready var _rpm_bar: ProgressBar = get_node_or_null("RootControl/SpeedPanel/VBox/RpmBar") as ProgressBar
@onready var _shift_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/ShiftLabel") as Label
@onready var _engine_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/EngineLabel") as Label
@onready var _fuel_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/FuelLabel") as Label
@onready var _fuel_bar: ProgressBar = get_node_or_null("RootControl/SpeedPanel/VBox/FuelBar") as ProgressBar
@onready var _fuel_economy_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/FuelEconomyLabel") as Label
@onready var _range_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/RangeLabel") as Label
@onready var _fuel_warning_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/FuelWarningLabel") as Label
@onready var _parking_brake_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/ParkingBrakeLabel") as Label
@onready var _feedback_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/FeedbackLabel") as Label
@onready var _trip_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/TripLabel") as Label

# 給油パネル
@onready var _refuel_panel: Control = get_node_or_null("RootControl/RefuelPanel") as Control
@onready var _refuel_title_label: Label = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/TitleLabel") as Label
@onready var _refuel_info_label: Label = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/InfoLabel") as Label
@onready var _refuel_balance_label: Label = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/BalanceLabel") as Label
@onready var _refuel_tank_label: Label = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/TankLabel") as Label
@onready var _refuel_condition_label: Label = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/ConditionLabel") as Label
@onready var _refuel_cost_label: Label = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/CostLabel") as Label
@onready var _refuel_progress_bar: ProgressBar = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/RefuelProgressBar") as ProgressBar
@onready var _btn_add5: Button = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/AmountRow/BtnAdd5") as Button
@onready var _btn_add10: Button = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/AmountRow/BtnAdd10") as Button
@onready var _btn_add20: Button = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/AmountRow/BtnAdd20") as Button
@onready var _btn_full: Button = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/AmountRow/BtnFull") as Button
@onready var _btn_cancel: Button = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/ActionRow/BtnCancel") as Button
@onready var _btn_close: Button = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/ActionRow/BtnClose") as Button

# ポーズメニュー & 設定画面
@onready var _pause_overlay: Control = get_node_or_null("RootControl/PauseOverlay") as Control
@onready var _pause_title_label: Label = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/PauseTitleLabel") as Label
@onready var _pause_status_label: Label = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/PauseStatusLabel") as Label
@onready var _btn_pause_resume: Button = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/BtnResume") as Button
@onready var _btn_pause_save: Button = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/BtnSave") as Button
@onready var _btn_pause_map: Button = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/LifeMenuGrid/BtnMap") as Button
@onready var _btn_pause_inventory: Button = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/LifeMenuGrid/BtnInventory") as Button
@onready var _btn_pause_roadside: Button = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/LifeMenuGrid/BtnRoadside") as Button
@onready var _btn_pause_job: Button = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/LifeMenuGrid/BtnJob") as Button
@onready var _btn_pause_load: Button = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/BtnLoad") as Button
@onready var _btn_pause_settings: Button = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/BtnSettings") as Button
@onready var _btn_pause_title: Button = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/BtnTitle") as Button
@onready var _btn_pause_quit: Button = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/BtnQuit") as Button
@onready var _pause_hint_label: Label = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/PauseHintLabel") as Label
@onready var _pause_version_label: Label = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel/Margin/VBox/PauseVersionLabel") as Label
@onready var _settings_panel: SettingsPanel = get_node_or_null("RootControl/SettingsPanel") as SettingsPanel

var _vehicle: PlayableVehicle
var _camera: FollowCamera
var _fuel_station: FuelStation
var _game_clock: GameClock
var _economy_system: EconomySystem
var _save_manager: SaveManager
var _settings_manager: SettingsManager
var _day_night: DayNightController

var _refuel_menu_open: bool = false
var _debug_hud_visible: bool = false
var _preview_liters: float = -1.0
var _refuel_status_note: String = ""
var _dev_notice_message: String = ""
var _dev_notice_timer: float = 0.0
var _notice_message: String = ""
var _notice_timer: float = 0.0
var _is_on_foot: bool = false
var _facility_hud: FacilityHud
var _notice_is_error: bool = false
## Phase 9-E 実機フィードバック: 入力デバイス別の操作案内
var _input_tracker: InputDeviceTracker
var _help_grid: GridContainer
var _help_title: Label
var _help_dev_label: Label
var _help_built_for: String = ""
var _boarding_glyphs: InputPromptRow
var _station_glyphs: InputPromptRow
var _pause_hint_row: InputPromptRow

## 操作案内（運転中 / 徒歩中）。[アクション..., 説明キー]。キーは InputMap から引く
const HELP_DRIVING: Array = [
	[["drive_throttle"], "PROMPT_ACCEL"], [["drive_brake"], "PROMPT_BRAKE"], [["@steer"], "PROMPT_STEER"],
	[["shift_towards_p", "shift_towards_d"], "PROMPT_SHIFT"], [["drive_handbrake"], "PROMPT_PARKING_BRAKE"], [["engine_toggle"], "PROMPT_ENGINE"],
	[["headlight_toggle"], "PROMPT_LIGHTS"], [["blinker_left", "blinker_right"], "PROMPT_BLINKERS"], [["hazard_toggle"], "PROMPT_HAZARD"],
	[["vehicle_enter_exit"], "PROMPT_EXIT"], [["camera_toggle"], "PROMPT_CAMERA"], [["vehicle_reset"], "PROMPT_RECOVER"],
	[["game_pause"], "PROMPT_PAUSE"],
]
const HELP_ON_FOOT: Array = [
	[["@move"], "PROMPT_MOVE"], [["walk_sprint"], "PROMPT_RUN"], [["walk_jump"], "PROMPT_JUMP"],
	[["@look"], "PROMPT_LOOK"], [["camera_toggle"], "PROMPT_CAMERA"], [["camera_recenter"], "PROMPT_RECENTER"],
	[["vehicle_enter_exit"], "PROMPT_BOARD"], [["interact"], "PROMPT_INTERACT"], [["game_pause"], "PROMPT_PAUSE"],
]


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var root_ctl: Node = get_node_or_null("RootControl")
	if root_ctl != null:
		for c in root_ctl.get_children():
			if c is PanelContainer:
				(c as PanelContainer).add_theme_stylebox_override("panel", ServicePanel.make_hud_style())
	var pause_panel: Node = get_node_or_null("RootControl/PauseOverlay/PauseMenuPanel")
	if pause_panel is PanelContainer:
		(pause_panel as PanelContainer).add_theme_stylebox_override("panel", ServicePanel.make_panel_style(0.95))
	set_pause_visible(false)
	set_refuel_menu_visible(false)
	set_debug_hud_visible(false)

	if _parking_brake_label != null:
		_parking_brake_label.visible = true
	if _feedback_label != null:
		_feedback_label.visible = false
	if _fuel_warning_label != null:
		_fuel_warning_label.visible = false
	if _station_prompt_panel != null:
		_station_prompt_panel.visible = false
	if _notice_panel != null:
		_notice_panel.visible = false
	if _dev_status_label != null:
		_dev_status_label.visible = false

	_connect_refuel_buttons()
	_connect_pause_buttons()
	_setup_input_prompts()
	_create_facility_hud()
	refresh_localized_texts()


## 操作案内の部品を既存ラベルに付ける（シーン構成は変えず、ラベルを横並びコンテナへ移して先頭にボタン形状を置く）
func _setup_input_prompts() -> void:
	_input_tracker = InputDeviceTracker.new()
	_input_tracker.name = "InputDeviceTracker"
	add_child(_input_tracker)
	_input_tracker.device_changed.connect(func(_d: String) -> void: refresh_localized_texts())
	if _boarding_prompt_label != null:
		_boarding_glyphs = _wrap_label_with_glyphs(_boarding_prompt_label, ["vehicle_enter_exit"] as Array[String])
	if _station_prompt_label != null:
		_station_glyphs = _wrap_label_with_glyphs(_station_prompt_label, ["refuel_menu"] as Array[String])
	if _pause_hint_label != null:
		_pause_hint_row = _wrap_label_with_glyphs(_pause_hint_label, ["game_pause", "ui_cancel"] as Array[String])
	_attach_button_glyph(_btn_cancel, "ui_cancel")
	_attach_button_glyph(_btn_close, "ui_cancel")
	var help_panel: Control = get_node_or_null("RootControl/HelpPanel") as Control
	if help_panel != null and _help_label != null:
		_help_label.visible = false
		var vb := VBoxContainer.new()
		vb.name = "HelpPrompts"
		vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_theme_constant_override("separation", 3)
		help_panel.add_child(vb)
		_help_title = Label.new()
		_help_title.add_theme_font_size_override("font_size", 12)
		vb.add_child(_help_title)
		_help_grid = GridContainer.new()
		_help_grid.name = "HelpGrid"
		_help_grid.columns = 3
		_help_grid.add_theme_constant_override("h_separation", 14)
		_help_grid.add_theme_constant_override("v_separation", 3)
		vb.add_child(_help_grid)
		_help_dev_label = Label.new()
		_help_dev_label.add_theme_font_size_override("font_size", 11)
		_help_dev_label.add_theme_color_override("font_color", Color(0.75, 0.78, 0.82))
		vb.add_child(_help_dev_label)


func _wrap_label_with_glyphs(label: Label, actions: Array[String]) -> InputPromptRow:
	var parent: Node = label.get_parent()
	var idx: int = label.get_index()
	var hb := HBoxContainer.new()
	hb.name = String(label.name) + "Row"
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_theme_constant_override("separation", 8)
	parent.add_child(hb)
	parent.move_child(hb, idx)
	parent.remove_child(label)
	hb.add_child(label)
	var row := InputPromptRow.new(actions, "", 20.0, 13)
	row.name = "Glyphs"
	hb.add_child(row)
	hb.move_child(row, 0)
	return row


## ボタン右端にボタン形状を重ねる（文字と重ならないよう右側に余白を取る）
func _attach_button_glyph(btn: Button, action: String) -> void:
	if btn == null:
		return
	var row := InputPromptRow.new([action] as Array[String], "", 18.0, 12)
	row.name = "Glyph"
	row.anchor_left = 1.0
	row.anchor_right = 1.0
	row.anchor_top = 0.5
	row.anchor_bottom = 0.5
	row.offset_left = -34.0
	row.offset_right = -6.0
	row.offset_top = -10.0
	row.offset_bottom = 10.0
	row.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	btn.add_child(row)
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.custom_minimum_size.x = maxf(btn.custom_minimum_size.x, 150.0)


func get_input_tracker() -> InputDeviceTracker:
	return _input_tracker


func apply_input_prompt_mode(mode: String) -> void:
	if _input_tracker != null:
		_input_tracker.set_mode(mode)


## 運転中 / 徒歩中・デバイスに合わせて操作案内を作り直す（同じ内容なら何もしない）
func _rebuild_help() -> void:
	if _help_grid == null:
		return
	var dev: String = InputDeviceTracker.current_device()
	var sig: String = "%s|%s|%s" % [dev, str(_is_on_foot), TranslationServer.get_locale()]
	_help_title.text = tr("HELP_FOOT_TITLE") if _is_on_foot else tr("HELP_TITLE")
	_help_dev_label.text = tr("HELP_LINE_DEV")
	_help_dev_label.visible = not InputPromptDb.is_gamepad(dev)
	if sig == _help_built_for:
		return
	_help_built_for = sig
	for c in _help_grid.get_children():
		_help_grid.remove_child(c)
		c.queue_free()
	for entry in (HELP_ON_FOOT if _is_on_foot else HELP_DRIVING):
		var acts: Array[String] = []
		for a in entry[0]:
			acts.append(str(a))
		var row := InputPromptRow.new(acts, str(entry[1]), 18.0, 12)
		row.hide_when_unbound = true
		_help_grid.add_child(row)


func get_help_rows() -> Array[InputPromptRow]:
	var out: Array[InputPromptRow] = []
	if _help_grid != null:
		for c in _help_grid.get_children():
			if c is InputPromptRow and not c.is_queued_for_deletion():
				out.append(c)
	return out


func get_station_prompt_glyphs() -> InputPromptRow:
	return _station_glyphs


func get_boarding_prompt_glyphs() -> InputPromptRow:
	return _boarding_glyphs


## Phase 9-D: 施設インタラクション・所有車両案内・施設情報パネル（ポーズ/設定より下に描画）
func _create_facility_hud() -> void:
	var root_control: Control = get_node_or_null("RootControl") as Control
	if root_control == null:
		return
	_facility_hud = FacilityHud.new()
	root_control.add_child(_facility_hud)
	var pause_overlay: Node = get_node_or_null("RootControl/PauseOverlay")
	if pause_overlay != null:
		root_control.move_child(_facility_hud, pause_overlay.get_index())
	_facility_hud.facility_panel_closed.connect(func() -> void: menu_state_changed.emit())


func get_facility_hud() -> FacilityHud:
	return _facility_hud


func is_facility_panel_visible() -> bool:
	return _facility_hud != null and _facility_hud.is_facility_panel_visible()


func open_facility_panel(info: Dictionary) -> void:
	if _facility_hud != null:
		_facility_hud.open_facility_panel(info)
		menu_state_changed.emit()


func close_facility_panel() -> void:
	if _facility_hud != null:
		_facility_hud.close_facility_panel()


func set_interaction_prompt(visible_state: bool, text: String = "", available: bool = true) -> void:
	if _facility_hud != null:
		_facility_hud.set_interaction_prompt(visible_state, text, available)


func set_vehicle_locator(visible_state: bool, distance_m: float = 0.0, relative_angle_rad: float = 0.0, dir_key: String = "") -> void:
	if _facility_hud != null:
		_facility_hud.set_vehicle_locator(visible_state, distance_m, relative_angle_rad, "LOCATOR_OWNED_VEHICLE", dir_key)


func _connect_refuel_buttons() -> void:
	if _btn_add5 != null:
		if not _btn_add5.pressed.is_connected(_on_refuel_amount_pressed.bind(5.0)):
			_btn_add5.pressed.connect(_on_refuel_amount_pressed.bind(5.0))
		if not _btn_add5.mouse_entered.is_connected(_set_preview_liters.bind(5.0)):
			_btn_add5.mouse_entered.connect(_set_preview_liters.bind(5.0))
		if not _btn_add5.focus_entered.is_connected(_set_preview_liters.bind(5.0)):
			_btn_add5.focus_entered.connect(_set_preview_liters.bind(5.0))
	if _btn_add10 != null:
		if not _btn_add10.pressed.is_connected(_on_refuel_amount_pressed.bind(10.0)):
			_btn_add10.pressed.connect(_on_refuel_amount_pressed.bind(10.0))
		if not _btn_add10.mouse_entered.is_connected(_set_preview_liters.bind(10.0)):
			_btn_add10.mouse_entered.connect(_set_preview_liters.bind(10.0))
		if not _btn_add10.focus_entered.is_connected(_set_preview_liters.bind(10.0)):
			_btn_add10.focus_entered.connect(_set_preview_liters.bind(10.0))
	if _btn_add20 != null:
		if not _btn_add20.pressed.is_connected(_on_refuel_amount_pressed.bind(20.0)):
			_btn_add20.pressed.connect(_on_refuel_amount_pressed.bind(20.0))
		if not _btn_add20.mouse_entered.is_connected(_set_preview_liters.bind(20.0)):
			_btn_add20.mouse_entered.connect(_set_preview_liters.bind(20.0))
		if not _btn_add20.focus_entered.is_connected(_set_preview_liters.bind(20.0)):
			_btn_add20.focus_entered.connect(_set_preview_liters.bind(20.0))
	if _btn_full != null:
		if not _btn_full.pressed.is_connected(_on_refuel_full_pressed):
			_btn_full.pressed.connect(_on_refuel_full_pressed)
		if not _btn_full.mouse_entered.is_connected(_set_preview_liters.bind(-1.0)):
			_btn_full.mouse_entered.connect(_set_preview_liters.bind(-1.0))
		if not _btn_full.focus_entered.is_connected(_set_preview_liters.bind(-1.0)):
			_btn_full.focus_entered.connect(_set_preview_liters.bind(-1.0))
	if _btn_cancel != null and not _btn_cancel.pressed.is_connected(_on_refuel_cancel_pressed):
		_btn_cancel.pressed.connect(_on_refuel_cancel_pressed)
	if _btn_close != null and not _btn_close.pressed.is_connected(_on_refuel_close_pressed):
		_btn_close.pressed.connect(_on_refuel_close_pressed)


func _connect_pause_buttons() -> void:
	for pair in [[_btn_pause_map, "map"], [_btn_pause_inventory, "inventory"], [_btn_pause_roadside, "roadside"], [_btn_pause_job, "cargo"]]:
		var b: Button = pair[0] as Button
		if b != null and not b.pressed.is_connected(_on_pause_life_pressed.bind(str(pair[1]))):
			b.pressed.connect(_on_pause_life_pressed.bind(str(pair[1])))
	if _btn_pause_resume != null and not _btn_pause_resume.pressed.is_connected(_on_pause_resume_pressed):
		_btn_pause_resume.pressed.connect(_on_pause_resume_pressed)
	if _btn_pause_save != null and not _btn_pause_save.pressed.is_connected(_on_pause_save_pressed):
		_btn_pause_save.pressed.connect(_on_pause_save_pressed)
	if _btn_pause_load != null and not _btn_pause_load.pressed.is_connected(_on_pause_load_pressed):
		_btn_pause_load.pressed.connect(_on_pause_load_pressed)
	if _btn_pause_settings != null and not _btn_pause_settings.pressed.is_connected(_on_pause_settings_pressed):
		_btn_pause_settings.pressed.connect(_on_pause_settings_pressed)
	if _btn_pause_title != null and not _btn_pause_title.pressed.is_connected(_on_pause_title_pressed):
		_btn_pause_title.pressed.connect(_on_pause_title_pressed)
	if _btn_pause_quit != null and not _btn_pause_quit.pressed.is_connected(_on_pause_quit_pressed):
		_btn_pause_quit.pressed.connect(_on_pause_quit_pressed)

	if _settings_panel != null:
		if not _settings_panel.settings_changed.is_connected(_on_settings_changed):
			_settings_panel.settings_changed.connect(_on_settings_changed)
		if not _settings_panel.language_changed.is_connected(_on_language_changed):
			_settings_panel.language_changed.connect(_on_language_changed)
		if not _settings_panel.settings_closed.is_connected(_on_settings_closed):
			_settings_panel.settings_closed.connect(_on_settings_closed)


func bind_sources(
	vehicle: PlayableVehicle,
	camera: FollowCamera,
	fuel_station: FuelStation = null,
	game_clock: GameClock = null,
	economy_system: EconomySystem = null,
	save_manager: SaveManager = null,
	settings_manager: SettingsManager = null,
	day_night: DayNightController = null
) -> void:
	_vehicle = vehicle
	_camera = camera
	_game_clock = game_clock
	_economy_system = economy_system
	_save_manager = save_manager
	_settings_manager = settings_manager
	_day_night = day_night

	if fuel_station != null:
		set_fuel_station(fuel_station)
	if _settings_panel != null and _settings_manager != null:
		_settings_panel.bind_settings_manager(_settings_manager)
	if _settings_manager != null:
		apply_input_prompt_mode(_settings_manager.get_input_prompt_mode())
	if _rpm_bar != null and _vehicle != null and _vehicle.specs != null:
		_rpm_bar.max_value = _vehicle.specs.rev_limit_rpm
	refresh_localized_texts()


func set_fuel_station(station: FuelStation) -> void:
	if _fuel_station != null:
		if _fuel_station.refuel_completed.is_connected(_on_refuel_completed):
			_fuel_station.refuel_completed.disconnect(_on_refuel_completed)
		if _fuel_station.refuel_cancelled.is_connected(_on_refuel_cancelled):
			_fuel_station.refuel_cancelled.disconnect(_on_refuel_cancelled)

	_fuel_station = station
	if _fuel_station != null:
		if not _fuel_station.refuel_completed.is_connected(_on_refuel_completed):
			_fuel_station.refuel_completed.connect(_on_refuel_completed)
		if not _fuel_station.refuel_cancelled.is_connected(_on_refuel_cancelled):
			_fuel_station.refuel_cancelled.connect(_on_refuel_cancelled)


func set_pause_visible(visible_state: bool) -> void:
	if _pause_overlay != null:
		_pause_overlay.visible = visible_state
	if not visible_state and _settings_panel != null and _settings_panel.is_open():
		_settings_panel.close_panel()
	if visible_state:
		if _pause_status_label != null:
			_pause_status_label.text = ""
		_refresh_pause_buttons_state()
		refresh_localized_texts()
		if _btn_pause_resume != null:
			_btn_pause_resume.grab_focus()
	menu_state_changed.emit()


func is_pause_visible() -> bool:
	return _pause_overlay != null and _pause_overlay.visible


func is_settings_open() -> bool:
	return _settings_panel != null and _settings_panel.is_open()


func open_settings_panel() -> void:
	if _settings_panel != null:
		_settings_panel.open_panel()
		menu_state_changed.emit()


func set_debug_hud_visible(visible_state: bool) -> void:
	_debug_hud_visible = visible_state
	if _debug_panel != null:
		_debug_panel.visible = visible_state


func is_debug_hud_visible() -> bool:
	return _debug_hud_visible and _debug_panel != null and _debug_panel.visible


func toggle_debug_hud() -> bool:
	set_debug_hud_visible(not _debug_hud_visible)
	return _debug_hud_visible


func set_refuel_menu_visible(visible_state: bool) -> void:
	if not visible_state and _fuel_station != null and _fuel_station.is_refueling():
		_refuel_status_note = InputPromptDb.tr_input("REFUEL_IN_PROGRESS_CLOSE_BLOCK")
		return
	_refuel_menu_open = visible_state
	if _refuel_panel != null:
		_refuel_panel.visible = visible_state
	if visible_state:
		_preview_liters = -1.0
		_refuel_status_note = ""
		_update_refuel_panel()
		_focus_refuel_default_button()
	menu_state_changed.emit()


func _focus_refuel_default_button() -> void:
	for btn in [_btn_full, _btn_add20, _btn_add10, _btn_add5, _btn_cancel, _btn_close]:
		if btn != null and not btn.disabled:
			btn.grab_focus()
			return


func _input(event: InputEvent) -> void:
	if not is_refuel_menu_visible() or is_pause_visible() or is_settings_open():
		return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("ui_cancel_action"):
		get_viewport().set_input_as_handled()
		if _fuel_station != null and _fuel_station.is_refueling():
			_fuel_station.cancel_refuel()
		else:
			set_refuel_menu_visible(false)


func is_refuel_menu_visible() -> bool:
	return _refuel_menu_open and _refuel_panel != null and _refuel_panel.visible


func toggle_refuel_menu() -> bool:
	if _refuel_menu_open:
		if _fuel_station != null and _fuel_station.is_refueling():
			_refuel_status_note = InputPromptDb.tr_input("REFUEL_IN_PROGRESS_CLOSE_BLOCK")
			return true
		set_refuel_menu_visible(false)
		return false
	set_refuel_menu_visible(true)
	return true


func show_notice(message: String, is_error: bool = false, duration_sec: float = 3.2) -> void:
	_notice_message = message
	_notice_is_error = is_error
	_notice_timer = maxf(duration_sec, 0.5)
	if _notice_panel != null and _notice_label != null:
		_notice_panel.visible = true
		_notice_label.text = message
		var col: Color = Color(1.0, 0.42, 0.36, 1.0) if is_error else Color(0.55, 0.96, 0.65, 1.0)
		_notice_label.add_theme_color_override("font_color", col)
	if is_pause_visible() and _pause_status_label != null:
		_pause_status_label.text = message
		var pcol: Color = Color(1.0, 0.42, 0.36, 1.0) if is_error else Color(0.55, 0.96, 0.65, 1.0)
		_pause_status_label.add_theme_color_override("font_color", pcol)


func show_dev_notice(message: String, duration_sec: float = 3.0) -> void:
	_dev_notice_message = message
	_dev_notice_timer = maxf(duration_sec, 0.5)


func set_play_mode_on_foot(on_foot: bool) -> void:
	_is_on_foot = on_foot
	if _speed_panel != null:
		_speed_panel.visible = not on_foot
	refresh_localized_texts()


func is_on_foot_hud() -> bool:
	return _is_on_foot


func set_boarding_prompt(visible_state: bool, text: String = "", ready_style: bool = false) -> void:
	if _boarding_prompt_panel == null or _boarding_prompt_label == null:
		return
	_boarding_prompt_panel.visible = visible_state and text != ""
	_boarding_prompt_label.text = text
	var col: Color = Color(0.55, 0.96, 0.65, 1.0) if ready_style else Color(1.0, 0.84, 0.34, 1.0)
	_boarding_prompt_label.add_theme_color_override("font_color", col)


func is_boarding_prompt_visible() -> bool:
	return _boarding_prompt_panel != null and _boarding_prompt_panel.visible


func get_boarding_prompt_text() -> String:
	return _boarding_prompt_label.text if _boarding_prompt_label != null else ""


func refresh_localized_texts() -> void:
	_rebuild_help()

	if _pause_title_label != null:
		_pause_title_label.text = tr("PAUSE_TITLE")
	if _btn_pause_resume != null:
		_btn_pause_resume.text = tr("PAUSE_RESUME")
	if _btn_pause_map != null:
		_btn_pause_map.text = tr("PAUSE_MAP")
	if _btn_pause_inventory != null:
		_btn_pause_inventory.text = tr("PAUSE_INVENTORY")
	if _btn_pause_roadside != null:
		_btn_pause_roadside.text = tr("PAUSE_ROADSIDE")
	if _btn_pause_job != null:
		_btn_pause_job.text = tr("PAUSE_JOB")
	if _btn_pause_save != null:
		_btn_pause_save.text = tr("PAUSE_SAVE")
	if _btn_pause_load != null:
		_btn_pause_load.text = tr("PAUSE_LOAD")
	if _btn_pause_settings != null:
		_btn_pause_settings.text = tr("PAUSE_SETTINGS")
	if _btn_pause_title != null:
		_btn_pause_title.text = tr("PAUSE_TITLE_SCREEN")
	if _btn_pause_quit != null:
		_btn_pause_quit.text = tr("PAUSE_QUIT")
	if _pause_hint_label != null:
		_pause_hint_label.text = tr("PAUSE_HINT")
	if _pause_version_label != null:
		_pause_version_label.text = tr("PAUSE_VERSION_FORMAT") % AppVersion.get_display_version()

	if _btn_add5 != null:
		_btn_add5.text = tr("REFUEL_BTN_ADD5")
	if _btn_add10 != null:
		_btn_add10.text = tr("REFUEL_BTN_ADD10")
	if _btn_add20 != null:
		_btn_add20.text = tr("REFUEL_BTN_ADD20")
	if _btn_cancel != null:
		_btn_cancel.text = tr("REFUEL_BTN_CANCEL")
	if _btn_close != null:
		_btn_close.text = tr("REFUEL_BTN_CLOSE")
	if _parking_brake_label != null:
		var pb_on: bool = _vehicle != null and _vehicle.is_parking_brake_indicator_on()
		_parking_brake_label.text = tr("HUD_PARKING_BRAKE_ON") if pb_on else tr("HUD_PARKING_BRAKE_OFF")
	if _blinker_label != null:
		_blinker_label.text = tr("HUD_BLINKER_OFF")

	if _settings_panel != null:
		_settings_panel.refresh_texts()


func get_displayed_speed_text() -> String:
	return _speed_label.text if _speed_label != null else ""


func is_parking_brake_indicator_visible() -> bool:
	return _parking_brake_label != null and _parking_brake_label.visible and (_vehicle != null and _vehicle.is_parking_brake_indicator_on())


func get_displayed_parking_brake_text() -> String:
	return _parking_brake_label.text if _parking_brake_label != null else ""


func get_displayed_blinker_text() -> String:
	return _blinker_label.text if _blinker_label != null else ""


func get_displayed_fuel_text() -> String:
	return _fuel_label.text if _fuel_label != null else ""


func get_displayed_economy_text() -> String:
	return _fuel_economy_label.text if _fuel_economy_label != null else ""


func get_displayed_range_text() -> String:
	return _range_label.text if _range_label != null else ""


func get_displayed_input_debug_text() -> String:
	return _input_debug_label.text if _input_debug_label != null else ""


func get_displayed_road_debug_text() -> String:
	return _road_debug_label.text if _road_debug_label != null else ""


func get_displayed_datetime_text() -> String:
	return _date_time_label.text if _date_time_label != null else ""


func get_displayed_balance_text() -> String:
	return _balance_label.text if _balance_label != null else ""


func get_displayed_headlights_text() -> String:
	return _headlights_label.text if _headlights_label != null else ""


func get_notice_text() -> String:
	return _notice_label.text if (_notice_label != null and _notice_panel != null and _notice_panel.visible) else ""


func is_low_fuel_warning_visible() -> bool:
	return _fuel_warning_label != null and _fuel_warning_label.visible and (
		_fuel_warning_label.text == tr("HUD_LOW_FUEL") or _fuel_warning_label.text.contains("LOW FUEL")
	)


func is_empty_fuel_warning_visible() -> bool:
	return _fuel_warning_label != null and _fuel_warning_label.visible and (
		_fuel_warning_label.text == tr("HUD_EMPTY_FUEL") or _fuel_warning_label.text.contains("EMPTY FUEL")
	)


func is_station_prompt_visible() -> bool:
	return _station_prompt_panel != null and _station_prompt_panel.visible


func get_station_prompt_text() -> String:
	return _station_prompt_label.text if _station_prompt_label != null else ""


func _set_preview_liters(liters: float) -> void:
	_preview_liters = liters


func _on_refuel_amount_pressed(liters: float) -> void:
	if _fuel_station == null or _vehicle == null:
		return
	var started: bool = _fuel_station.start_refuel_amount(_vehicle, liters)
	if started:
		_refuel_status_note = ""
	else:
		var check: Dictionary = _fuel_station.check_refuel_conditions(_vehicle)
		_refuel_status_note = _localize_refuel_reason(check)


func _on_refuel_full_pressed() -> void:
	if _fuel_station == null or _vehicle == null:
		return
	var started: bool = _fuel_station.start_refuel_full(_vehicle)
	if started:
		_refuel_status_note = ""
	else:
		var check: Dictionary = _fuel_station.check_refuel_conditions(_vehicle)
		_refuel_status_note = _localize_refuel_reason(check)


func _on_refuel_cancel_pressed() -> void:
	if _fuel_station != null and _fuel_station.is_refueling():
		_fuel_station.cancel_refuel()


func _on_refuel_close_pressed() -> void:
	set_refuel_menu_visible(false)


func _on_refuel_completed(_station_id: String, _fuel_type: String, added_l: float, total_cost_yen: float, _elapsed_game_sec: float) -> void:
	var paid: int = int(roundf(total_cost_yen))
	var bal: int = _economy_system.get_balance_yen() if _economy_system != null else 0
	_refuel_status_note = tr("REFUEL_COMPLETED_MSG") % [added_l, _format_yen(paid), _format_yen(bal)]


func _on_refuel_cancelled(_station_id: String, _fuel_type: String, added_l: float, total_cost_yen: float, _elapsed_game_sec: float) -> void:
	var paid: int = int(roundf(total_cost_yen))
	var bal: int = _economy_system.get_balance_yen() if _economy_system != null else 0
	_refuel_status_note = tr("REFUEL_CANCELLED_MSG") % [added_l, _format_yen(paid), _format_yen(bal)]


func _on_pause_life_pressed(kind: String) -> void:
	pause_life_requested.emit(kind)


func _on_pause_resume_pressed() -> void:
	pause_resume_requested.emit()


func _on_pause_save_pressed() -> void:
	pause_save_requested.emit()
	_refresh_pause_buttons_state()


func _on_pause_load_pressed() -> void:
	pause_load_requested.emit()


func _on_pause_settings_pressed() -> void:
	open_settings_panel()


func _on_pause_title_pressed() -> void:
	pause_title_requested.emit()


func _on_pause_quit_pressed() -> void:
	pause_quit_requested.emit()


func _on_settings_changed(settings: Dictionary) -> void:
	apply_input_prompt_mode(str(settings.get("input_prompt_mode", InputDeviceTracker.MODE_AUTO)))
	settings_updated.emit(settings)


func _on_language_changed(_locale: String) -> void:
	refresh_localized_texts()


func _on_settings_closed() -> void:
	refresh_localized_texts()
	if is_pause_visible() and _btn_pause_settings != null:
		_btn_pause_settings.grab_focus()
	menu_state_changed.emit()


func _refresh_pause_buttons_state() -> void:
	if _btn_pause_load != null:
		_btn_pause_load.disabled = (_save_manager == null or not _save_manager.has_save())


static func _format_yen(amount: int) -> String:
	var neg: bool = amount < 0
	var s: String = str(absi(amount))
	var out: String = ""
	var count: int = 0
	for i in range(s.length() - 1, -1, -1):
		if count > 0 and count % 3 == 0:
			out = "," + out
		out = s[i] + out
		count += 1
	return ("-" + out) if neg else out


func _format_shift_strip(active_pos: String) -> String:
	var parts: Array[String] = []
	for p in ["P", "R", "N", "D"]:
		parts.append("[%s]" % p if p == active_pos else p)
	return " ".join(parts)


func _localize_station_name(station: FuelStation) -> String:
	if station == null:
		return ""
	if station.station_id == "station_central_01":
		return tr("STATION_NAME_CENTRAL")
	return station.station_name


func _localize_fuel_type(fuel_type_name: String) -> String:
	var lower: String = fuel_type_name.to_lower()
	if lower.contains("diesel"):
		return tr("FUEL_TYPE_DIESEL")
	if lower.contains("hybrid"):
		return tr("FUEL_TYPE_HYBRID")
	if lower.contains("electric"):
		return tr("FUEL_TYPE_ELECTRIC")
	return tr("FUEL_TYPE_GASOLINE")


func _localize_refuel_reason(check: Dictionary) -> String:
	var raw_key: String = str(check.get("reason_key", ""))
	if raw_key != "":
		return InputPromptDb.tr_input(raw_key)
	var raw_reason: String = str(check.get("reason", ""))
	if raw_reason == "":
		return ""
	if raw_reason.begins_with("REFUEL_ERR_"):
		return tr(raw_reason)
	match raw_reason:
		"No vehicle detected":
			return tr("REFUEL_ERR_NO_VEHICLE")
		"Fuel system unavailable":
			return tr("REFUEL_ERR_NO_FUEL_SYSTEM")
		"Drive into the gas station lane":
			return tr("REFUEL_ERR_OUT_OF_ZONE")
		"Stop the vehicle completely":
			return tr("REFUEL_ERR_NOT_STATIONARY")
		"Shift to P range":
			return tr("REFUEL_ERR_NOT_PARK")
		"Turn OFF the engine (Press I)":
			return InputPromptDb.tr_input("REFUEL_ERR_ENGINE_ON")
		"Fuel tank is already full":
			return tr("REFUEL_ERR_TANK_FULL")
		"Insufficient funds":
			return tr("REFUEL_ERR_INSUFFICIENT_FUNDS")
		_:
			return tr(raw_reason)


func _localize_vehicle_feedback(raw_text: String, feedback_key: String = "") -> String:
	if feedback_key != "":
		return InputPromptDb.tr_input(feedback_key)
	if raw_text == "":
		return ""
	if raw_text.begins_with("FEEDBACK_"):
		return InputPromptDb.tr_input(raw_text)
	var lower: String = raw_text.to_lower()
	if lower.contains("refuel") and lower.contains("start"):
		return tr("FEEDBACK_CANNOT_START_REFUELING")
	if lower.contains("refuel") and lower.contains("shift"):
		return tr("FEEDBACK_CANNOT_SHIFT_REFUELING")
	if lower.contains("refuel") and lower.contains("drive"):
		return tr("FEEDBACK_CANNOT_DRIVE_REFUELING")
	if lower.contains("fuel empty") and lower.contains("start"):
		return tr("FEEDBACK_CANNOT_START_EMPTY")
	if lower.contains("fuel empty"):
		return tr("FEEDBACK_FUEL_EMPTY_STOPPED")
	if lower.contains("brake") and lower.contains("p"):
		return InputPromptDb.tr_input("FEEDBACK_PRESS_BRAKE_FOR_P")
	if lower.contains("shift to p") or lower.contains("for p"):
		return tr("FEEDBACK_STOP_TO_ENTER_P")
	if lower.contains("reverse") or lower.contains("to r"):
		return tr("FEEDBACK_NO_R_WHILE_FORWARD")
	if lower.contains("to d"):
		return tr("FEEDBACK_NO_D_WHILE_REVERSE")
	return tr(raw_text)


func _process(delta: float) -> void:
	if _dev_notice_timer > 0.0:
		_dev_notice_timer = maxf(_dev_notice_timer - delta, 0.0)
		if _dev_notice_timer <= 0.0:
			_dev_notice_message = ""

	if _notice_timer > 0.0:
		_notice_timer = maxf(_notice_timer - delta, 0.0)
		if _notice_timer <= 0.0 and _notice_panel != null:
			_notice_panel.visible = false
			_notice_message = ""

	_update_world_info()
	_update_debug_panel()

	if _vehicle == null:
		return

	_update_driving_gauges()
	_update_fuel_display()
	_update_station_prompt()
	if _refuel_menu_open:
		_update_refuel_panel()


func _update_world_info() -> void:
	if _date_time_label != null and _game_clock != null:
		var wd: String = tr(_game_clock.get_weekday_key())
		var season: String = tr(_game_clock.get_season_key())
		_date_time_label.text = tr("HUD_DATE_FORMAT") % [
			_game_clock.get_year(),
			_game_clock.get_month(),
			_game_clock.get_day(),
			wd,
			season,
			_game_clock.get_formatted_time(),
		]

	if _balance_label != null and _economy_system != null:
		_balance_label.text = tr("HUD_BALANCE_FORMAT") % _format_yen(_economy_system.get_balance_yen())

	if _headlights_label != null and _vehicle != null:
		var hl_on: bool = _vehicle.is_headlights_on()
		_headlights_label.text = tr("HUD_HEADLIGHTS_ON") if hl_on else tr("HUD_HEADLIGHTS_OFF")
		var hl_col: Color = Color(1.0, 0.96, 0.62, 1.0) if hl_on else Color(0.68, 0.76, 0.84, 1.0)
		_headlights_label.add_theme_color_override("font_color", hl_col)

	if _blinker_label != null and _vehicle != null:
		var light_state: Dictionary = _vehicle.get_light_state()
		var hazard_active: bool = bool(light_state.get("hazard_active", false))
		var left_active: bool = bool(light_state.get("left_blinker_active", false))
		var right_active: bool = bool(light_state.get("right_blinker_active", false))
		var left_lit: bool = bool(light_state.get("left_blinker_lit", false))
		var right_lit: bool = bool(light_state.get("right_blinker_lit", false))
		if hazard_active:
			_blinker_label.text = tr("HUD_BLINKER_HAZARD")
			var h_col: Color = Color(1.0, 0.68, 0.12, 1.0) if (left_lit or right_lit) else Color(0.55, 0.38, 0.14, 1.0)
			_blinker_label.add_theme_color_override("font_color", h_col)
		elif left_active:
			_blinker_label.text = tr("HUD_BLINKER_LEFT")
			var l_col: Color = Color(0.42, 0.96, 0.45, 1.0) if left_lit else Color(0.30, 0.52, 0.32, 1.0)
			_blinker_label.add_theme_color_override("font_color", l_col)
		elif right_active:
			_blinker_label.text = tr("HUD_BLINKER_RIGHT")
			var r_col: Color = Color(0.42, 0.96, 0.45, 1.0) if right_lit else Color(0.30, 0.52, 0.32, 1.0)
			_blinker_label.add_theme_color_override("font_color", r_col)
		else:
			_blinker_label.text = tr("HUD_BLINKER_OFF")
			_blinker_label.add_theme_color_override("font_color", Color(0.62, 0.68, 0.74, 1.0))


func _update_debug_panel() -> void:
	if _status_label != null:
		var fps: int = Engine.get_frames_per_second()
		var cam_mode: String = "N/A"
		if _camera != null:
			var raw_cam: String = _camera.get_mode_name()
			cam_mode = tr("HUD_CAM_DRIVER") if raw_cam == "Driver" else tr("HUD_CAM_CHASE")
		_status_label.text = tr("HUD_VERSION_FPS_CAM") % [
			AppVersion.get_display_version(),
			AppVersion.get_engine_version_short(),
			fps,
			cam_mode,
		]

	if _input_debug_label != null and _vehicle != null:
		var inp: Dictionary = _vehicle.get_input_debug_state()
		var thr_pct: int = int(roundf(clampf(float(inp.get("throttle", 0.0)), 0.0, 1.0) * 100.0))
		var brk_pct: int = int(roundf(clampf(float(inp.get("foot_brake", 0.0)), 0.0, 1.0) * 100.0))
		var steer_val: float = clampf(float(inp.get("steer", 0.0)), -1.0, 1.0)
		var raw_dev: String = str(inp.get("device", "Keyboard"))
		var dev_label: String = tr("HUD_DEVICE_GAMEPAD") if raw_dev == "Gamepad" else tr("HUD_DEVICE_KEYBOARD")
		var hb_tag: String = " | HB" if bool(inp.get("handbrake", false)) else ""
		_input_debug_label.text = tr("HUD_INPUT_DEBUG") % [dev_label, thr_pct, brk_pct, steer_val, hb_tag]

	if _env_debug_label != null and _day_night != null:
		var env: Dictionary = _day_night.get_environment_debug_state()
		var elev: float = float(env.get("sun_elevation_deg", 0.0))
		var night_s: String = tr("HUD_ON") if bool(env.get("is_night", false)) else tr("HUD_OFF")
		var light_s: String = tr("HUD_ON") if bool(env.get("station_lights_on", false)) else tr("HUD_OFF")
		_env_debug_label.text = tr("HUD_ENV_DEBUG") % [elev, night_s, light_s]

	if _road_debug_label != null and _vehicle != null:
		var rd: Dictionary = _vehicle.get_road_recovery_debug_state()
		var on_road_s: String = tr("HUD_TRUE") if bool(rd.get("on_road", false)) else tr("HUD_FALSE")
		var vpos: Vector3 = rd.get("vehicle_pos", _vehicle.body.global_position)
		var ov_s: String = tr("HUD_ON") if bool(rd.get("road_debug_overlay_visible", false)) else tr("HUD_OFF")
		var has_cp: bool = bool(rd.get("has_safe_checkpoint", false))
		var cp_pos: Vector3 = rd.get("safe_checkpoint_pos", Vector3.ZERO)
		var cp_s: String = "(%.1f, %.1f, %.1f)" % [cp_pos.x, cp_pos.y, cp_pos.z] if has_cp else tr("HUD_NONE")
		var rfwd: Vector3 = rd.get("road_forward", Vector3.ZERO)
		var last_rkey: String = str(rd.get("last_reset_reason_key", ""))
		var last_rpos: Vector3 = rd.get("last_reset_pos", Vector3.ZERO)
		var last_pos_s: String = "(%.1f, %.1f, %.1f)" % [last_rpos.x, last_rpos.y, last_rpos.z] if last_rkey != "" else tr("HUD_NONE")
		var last_reason_s: String = tr(last_rkey) if last_rkey != "" else "-"
		var last_ok_s: String = ("OK" if bool(rd.get("last_reset_verified_on_road", false)) else "NG") if last_rkey != "" else "-"
		_road_debug_label.text = "\n".join([
			tr("HUD_ROAD_DEBUG_LINE1") % [on_road_s, vpos.x, vpos.y, vpos.z, ov_s],
			tr("HUD_ROAD_DEBUG_LINE2") % [cp_s, rfwd.x, rfwd.z],
			tr("HUD_ROAD_DEBUG_LINE3") % [last_pos_s, last_reason_s, last_ok_s],
		])

	if _dev_status_label != null:
		var dev_parts: Array[String] = []
		if _vehicle != null and _vehicle.get_fuel_system() != null:
			var mult: float = _vehicle.get_fuel_system().get_consumption_multiplier()
			if absf(mult - 1.0) > 0.01:
				dev_parts.append(tr("HUD_DEV_FUEL_RATE") % int(roundf(mult)))
		if _game_clock != null:
			var tscale: float = _game_clock.get_time_scale()
			if absf(tscale - 4.0) > 0.1:
				dev_parts.append(tr("HUD_DEV_TIME_SCALE") % int(roundf(tscale)))
		if _dev_notice_message != "":
			dev_parts.append(_dev_notice_message)
		if dev_parts.is_empty():
			_dev_status_label.visible = false
		else:
			_dev_status_label.visible = true
			_dev_status_label.text = "  ".join(dev_parts)


func _update_driving_gauges() -> void:
	if _speed_label != null:
		_speed_label.text = tr("HUD_SPEED_FORMAT") % int(roundf(_vehicle.get_display_speed_kmh()))

	var rpm: float = _vehicle.get_engine_rpm()
	if _rpm_label != null:
		_rpm_label.text = tr("HUD_RPM_FORMAT") % int(roundf(rpm))
	if _rpm_bar != null:
		_rpm_bar.value = rpm

	if _shift_label != null:
		var pos_strip: String = _format_shift_strip(_vehicle.get_shift_position_name())
		_shift_label.text = tr("HUD_SHIFT_GEAR_FORMAT") % [pos_strip, _vehicle.get_gear_display()]

	if _engine_label != null:
		var eng_raw: String = _vehicle.get_engine_state_name()
		var eng_loc: String = tr("HUD_ENGINE_OFF")
		if eng_raw == "ON":
			eng_loc = tr("HUD_ENGINE_ON")
		elif eng_raw == "STARTING":
			eng_loc = tr("HUD_ENGINE_STARTING")
		_engine_label.text = tr("HUD_ENGINE_FORMAT") % eng_loc

	if _parking_brake_label != null:
		var pb_on: bool = _vehicle.is_parking_brake_indicator_on()
		_parking_brake_label.visible = true
		_parking_brake_label.text = tr("HUD_PARKING_BRAKE_ON") if pb_on else tr("HUD_PARKING_BRAKE_OFF")
		var pb_col: Color = Color(1.0, 0.28, 0.24, 1.0) if pb_on else Color(0.62, 0.68, 0.74, 1.0)
		_parking_brake_label.add_theme_color_override("font_color", pb_col)

	if _feedback_label != null:
		var fb: String = _vehicle.get_shift_feedback()
		var fb_key: String = _vehicle.get_shift_feedback_key()
		_feedback_label.visible = (fb != "" or fb_key != "")
		if _feedback_label.visible:
			_feedback_label.text = _localize_vehicle_feedback(fb, fb_key)

	if _trip_label != null:
		_trip_label.text = tr("HUD_TRIP_FORMAT") % _vehicle.get_trip_km()


func _update_fuel_display() -> void:
	var fuel_sys: FuelSystem = _vehicle.get_fuel_system()
	if fuel_sys == null:
		return

	var fuel_l: float = fuel_sys.get_fuel_l()
	var cap_l: float = fuel_sys.get_tank_capacity_l()
	var pct: float = fuel_sys.get_fuel_percent()

	if _fuel_label != null:
		_fuel_label.text = tr("HUD_FUEL_FORMAT") % [fuel_l, cap_l, int(roundf(pct))]
	if _fuel_bar != null:
		_fuel_bar.max_value = 100.0
		_fuel_bar.value = pct

	var inst_str: String = "--.- km/L"
	if fuel_sys.is_fuel_cut_active():
		inst_str = tr("HUD_FUEL_CUT")
	elif not _vehicle.is_engine_running():
		inst_str = "0.00 L/h"
	elif _vehicle.is_stationary() or _vehicle.get_display_speed_kmh() < 1.0:
		inst_str = "%.2f L/h" % fuel_sys.get_idle_consumption_l_per_h()
	else:
		var inst_kml: float = fuel_sys.get_instant_economy_km_per_l()
		if inst_kml > 0.01:
			inst_str = "%.1f km/L" % inst_kml

	var avg_kml: float = fuel_sys.get_average_economy_km_per_l()
	var avg_str: String = ("%.1f km/L" % avg_kml) if avg_kml > 0.01 else "--.- km/L"

	if _fuel_economy_label != null:
		_fuel_economy_label.text = tr("HUD_ECONOMY_FORMAT") % [inst_str, avg_str]

	if _range_label != null:
		var range_km: float = fuel_sys.get_estimated_range_km()
		_range_label.text = tr("HUD_RANGE_FORMAT") % maxf(range_km, 0.0)

	if _fuel_warning_label != null:
		if fuel_sys.is_empty():
			_fuel_warning_label.visible = true
			_fuel_warning_label.text = tr("HUD_EMPTY_FUEL")
			_fuel_warning_label.add_theme_color_override("font_color", Color(1.0, 0.22, 0.20, 1.0))
		elif fuel_sys.is_low_fuel():
			_fuel_warning_label.visible = true
			_fuel_warning_label.text = tr("HUD_LOW_FUEL")
			_fuel_warning_label.add_theme_color_override("font_color", Color(1.0, 0.72, 0.16, 1.0))
		else:
			_fuel_warning_label.visible = false


func _update_station_prompt() -> void:
	if _station_prompt_panel == null or _station_prompt_label == null:
		return
	if _fuel_station == null or not _fuel_station.is_vehicle_in_zone(_vehicle) or (_is_on_foot and not _fuel_station.is_refueling()):
		_station_prompt_panel.visible = false
		return

	_station_prompt_panel.visible = true
	var st_name: String = _localize_station_name(_fuel_station)
	var glyph_action: String = "ui_cancel" if _fuel_station.is_refueling() else "refuel_menu"
	if _station_glyphs != null and (_station_glyphs.actions.size() != 1 or _station_glyphs.actions[0] != glyph_action):
		_station_glyphs.set_prompt([glyph_action] as Array[String], "")

	if _fuel_station.is_refueling():
		var summary: Dictionary = _fuel_station.get_refuel_state_summary()
		var cur_cost: int = int(roundf(float(summary.get("current_cost_yen", 0.0))))
		_station_prompt_label.text = tr("STATION_PROMPT_REFUELING") % [
			float(summary.get("added_l", 0.0)),
			float(summary.get("target_add_l", 0.0)),
			_format_yen(cur_cost),
		]
		_station_prompt_label.add_theme_color_override("font_color", Color(0.45, 0.90, 1.0, 1.0))
		return

	var check: Dictionary = _fuel_station.check_refuel_conditions(_vehicle)
	if bool(check.get("can_refuel", false)):
		_station_prompt_label.text = tr("STATION_PROMPT_READY") % st_name
		_station_prompt_label.add_theme_color_override("font_color", Color(0.50, 0.98, 0.62, 1.0))
	elif (
		not bool(check.get("needs_fuel", true))
		and bool(check.get("is_engine_off", false))
		and bool(check.get("is_park_range", false))
		and bool(check.get("is_stationary", false))
	):
		_station_prompt_label.text = tr("STATION_PROMPT_FULL") % st_name
		_station_prompt_label.add_theme_color_override("font_color", Color(0.75, 0.92, 1.0, 1.0))
	else:
		var reason: String = _localize_refuel_reason(check)
		_station_prompt_label.text = tr("STATION_PROMPT_COND") % reason
		_station_prompt_label.add_theme_color_override("font_color", Color(1.0, 0.84, 0.32, 1.0))


func _update_refuel_panel() -> void:
	if _refuel_panel == null or _vehicle == null:
		return

	var fuel_sys: FuelSystem = _vehicle.get_fuel_system()
	if _fuel_station == null or fuel_sys == null:
		if _refuel_condition_label != null:
			_refuel_condition_label.text = tr("REFUEL_ERR_NO_STATION")
		return

	var fuel_type_raw: String = fuel_sys.get_fuel_type_name()
	var fuel_type_loc: String = _localize_fuel_type(fuel_type_raw)
	var unit_price: float = _fuel_station.get_unit_price_yen(fuel_type_raw)
	var is_busy: bool = _fuel_station.is_refueling()
	var check: Dictionary = _fuel_station.check_refuel_conditions(_vehicle)
	var can_start: bool = (not is_busy) and bool(check.get("can_refuel", false))
	var balance_yen: int = int(check.get("balance_yen", _economy_system.get_balance_yen() if _economy_system != null else 0))
	var missing_l: float = fuel_sys.get_missing_fuel_l()
	var max_affordable_l: float = float(check.get("max_affordable_l", _fuel_station.get_max_affordable_liters(_vehicle)))
	var is_balance_limited: bool = (max_affordable_l + 0.01 < missing_l) and (max_affordable_l > 0.01)

	if _refuel_title_label != null:
		_refuel_title_label.text = _localize_station_name(_fuel_station)
	if _refuel_info_label != null:
		_refuel_info_label.text = tr("REFUEL_INFO_FORMAT") % [
			fuel_type_loc,
			int(roundf(unit_price)),
			_fuel_station.refuel_rate_l_per_sec,
		]
	if _refuel_balance_label != null:
		_refuel_balance_label.text = tr("REFUEL_BALANCE_FORMAT") % [_format_yen(balance_yen), max_affordable_l]
	if _refuel_tank_label != null:
		_refuel_tank_label.text = tr("REFUEL_TANK_FORMAT") % [
			fuel_sys.get_fuel_l(),
			fuel_sys.get_tank_capacity_l(),
			int(roundf(fuel_sys.get_fuel_percent())),
		]

	if _btn_full != null:
		_btn_full.text = tr("REFUEL_BTN_MAX") if is_balance_limited else tr("REFUEL_BTN_FULL")

	if _refuel_condition_label != null:
		if is_busy:
			_refuel_condition_label.text = tr("REFUEL_IN_PROGRESS")
			_refuel_condition_label.add_theme_color_override("font_color", Color(0.45, 0.90, 1.0, 1.0))
		elif _refuel_status_note != "":
			_refuel_condition_label.text = _refuel_status_note
			_refuel_condition_label.add_theme_color_override("font_color", Color(0.55, 0.96, 0.65, 1.0))
		elif can_start:
			if is_balance_limited:
				var max_cost: int = FuelStation.calculate_cost_yen(max_affordable_l, unit_price)
				_refuel_condition_label.text = tr("REFUEL_PARTIAL_FUNDS_NOTE") % [max_affordable_l, _format_yen(max_cost)]
				_refuel_condition_label.add_theme_color_override("font_color", Color(1.0, 0.84, 0.32, 1.0))
			else:
				_refuel_condition_label.text = tr("REFUEL_READY")
				_refuel_condition_label.add_theme_color_override("font_color", Color(0.50, 0.98, 0.62, 1.0))
		else:
			_refuel_condition_label.text = tr("REFUEL_CANNOT_FORMAT") % _localize_refuel_reason(check)
			_refuel_condition_label.add_theme_color_override("font_color", Color(1.0, 0.72, 0.24, 1.0))

	if _btn_add5 != null:
		_btn_add5.disabled = not can_start
	if _btn_add10 != null:
		_btn_add10.disabled = not can_start
	if _btn_add20 != null:
		_btn_add20.disabled = not can_start
	if _btn_full != null:
		_btn_full.disabled = not can_start
	if _btn_cancel != null:
		_btn_cancel.disabled = not is_busy
	if _btn_close != null:
		_btn_close.disabled = is_busy

	if _refuel_menu_open:
		var vp: Viewport = get_viewport()
		if vp != null:
			var focused: Control = vp.gui_get_focus_owner()
			if focused == null or (focused is Button and (focused as Button).disabled):
				_focus_refuel_default_button()

	if is_busy:
		var summary: Dictionary = _fuel_station.get_refuel_state_summary()
		var cur_cost: int = int(roundf(float(summary.get("current_cost_yen", 0.0))))
		var est_cost: int = int(roundf(float(summary.get("estimated_total_cost_yen", 0.0))))
		if _refuel_cost_label != null:
			_refuel_cost_label.text = tr("REFUEL_PROGRESS_COST_FORMAT") % [
				float(summary.get("added_l", 0.0)),
				float(summary.get("target_add_l", 0.0)),
				_format_yen(cur_cost),
				_format_yen(est_cost),
				float(summary.get("elapsed_sec", 0.0)),
			]
		if _refuel_progress_bar != null:
			_refuel_progress_bar.value = float(summary.get("progress", 0.0)) * 100.0
	else:
		var preview_req: float = max_affordable_l if _preview_liters < 0.0 else minf(_preview_liters, max_affordable_l)
		var est_cost_yen: int = FuelStation.calculate_cost_yen(preview_req, unit_price)
		var bal_after: int = maxi(balance_yen - est_cost_yen, 0)
		if _refuel_cost_label != null:
			_refuel_cost_label.text = tr("REFUEL_ESTIMATE_FORMAT") % [
				preview_req,
				_format_yen(est_cost_yen),
				_format_yen(bal_after),
			]
		if _refuel_progress_bar != null:
			var summary_idle: Dictionary = _fuel_station.get_refuel_state_summary()
			var last_s: Dictionary = summary_idle.get("last_session", {})
			if not last_s.is_empty() and not bool(last_s.get("cancelled", false)) and _refuel_status_note != "":
				_refuel_progress_bar.value = 100.0
			else:
				_refuel_progress_bar.value = 0.0
