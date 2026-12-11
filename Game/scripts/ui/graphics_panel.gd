class_name GraphicsPanel
extends PanelContainer
## 画質設定（設定画面から開くサブ画面）。プリセット（軽量 / 標準 / 高品質）と、影・描画距離・3D 描画解像度・
## アンチエイリアス（MSAA）・垂直同期・最大 FPS・FPS 表示。変更は即時反映・永続化（SettingsManager）。
## Compatibility レンダラーで有効な項目だけを置く（FXAA / TAA / SSAO / SDFGI などは非対応なので載せない）。
## 画質は描画だけを変える。車両物理・交通 AI・ゲーム内時間・経済・事故判定は変えない。

signal changed(settings: Dictionary)
signal closed

## [設定キー, ラベルの翻訳キー, 値の翻訳キー接頭辞, 値の並び]
const ROWS: Array = [
	["graphics_preset", "GFX_PRESET", "GFX_PRESET_", ["light", "standard", "high"]],
	["shadow_quality", "GFX_SHADOW", "GFX_SHADOW_", GraphicsSettings.SHADOW_LEVELS],
	["view_distance", "GFX_VIEW_DISTANCE", "GFX_VIEW_", GraphicsSettings.VIEW_DISTANCE_ORDER],
	["render_scale", "GFX_SCALE", "", GraphicsSettings.RENDER_SCALES],
	["msaa", "GFX_MSAA", "GFX_MSAA_", GraphicsSettings.MSAA_MODES],
	["vsync", "GFX_VSYNC", "GFX_VSYNC_", GraphicsSettings.VSYNC_MODES],
	["max_fps", "GFX_MAX_FPS", "", GraphicsSettings.MAX_FPS_VALUES],
	["show_fps", "GFX_FPS", "GFX_FPS_", ["off", "on"]],
]

var _manager: SettingsManager
var _rows: Dictionary = {}     # key -> {"label": Label, "buttons": {value: Button}}
var _title: Label
var _note: Label
var _btn_close: Button
var _syncing: bool = false


func _ready() -> void:
	name = "GraphicsPanel"
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	anchor_left = 0.5
	anchor_right = 0.5
	anchor_top = 0.5
	anchor_bottom = 0.5
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	add_theme_stylebox_override("panel", ServicePanel.make_panel_style(0.97))
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 7)
	margin.add_child(root)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 22)
	root.add_child(_title)
	for spec in ROWS:
		var key: String = str(spec[0])
		var row := HBoxContainer.new()
		row.name = "Row_" + key
		row.add_theme_constant_override("separation", 6)
		root.add_child(row)
		var lab := Label.new()
		lab.custom_minimum_size = Vector2(170, 0)
		lab.add_theme_font_size_override("font_size", 15)
		row.add_child(lab)
		var group := ButtonGroup.new()
		group.allow_unpress = (key == "graphics_preset")   # 「カスタム」状態では何も選ばれない
		var btns: Dictionary = {}
		for v in spec[3]:
			var b := Button.new()
			b.name = "Btn_%s_%s" % [key, str(v)]
			b.toggle_mode = true
			b.button_group = group
			b.focus_mode = Control.FOCUS_ALL
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.custom_minimum_size = Vector2(70, 34)
			b.clip_text = true
			b.pressed.connect(_on_pressed.bind(key, v))
			row.add_child(b)
			btns[v] = b
		_rows[key] = {"label": lab, "buttons": btns}
	_note = Label.new()
	_note.add_theme_font_size_override("font_size", 12)
	_note.add_theme_color_override("font_color", Color(0.7, 0.76, 0.85))
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size = Vector2(560, 0)
	root.add_child(_note)
	_btn_close = Button.new()
	_btn_close.name = "BtnGraphicsClose"
	_btn_close.custom_minimum_size = Vector2(0, 36)
	_btn_close.pressed.connect(close_panel)
	root.add_child(_btn_close)
	refresh_texts()


func bind(manager: SettingsManager) -> void:
	_manager = manager


func open_panel() -> void:
	sync_from_manager()
	refresh_texts()
	visible = true
	var b: Button = get_button("graphics_preset", "standard")
	if b != null:
		b.grab_focus()


func close_panel() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


func get_button(key: String, value: Variant) -> Button:
	if not _rows.has(key):
		return null
	return (_rows[key]["buttons"] as Dictionary).get(value) as Button


func _input(event: InputEvent) -> void:
	if visible and (event.is_action_pressed("ui_cancel") or event.is_action_pressed("ui_cancel_action") or event.is_action_pressed("game_pause")):
		get_viewport().set_input_as_handled()
		close_panel()


func _on_pressed(key: String, value: Variant) -> void:
	if _syncing or _manager == null:
		return
	_manager.set_graphics(key, (str(value) == "on") if key == "show_fps" else value)
	_manager.save_settings()
	sync_from_manager()
	changed.emit(_manager.get_all())


func sync_from_manager() -> void:
	if _manager == null:
		return
	_syncing = true
	var data: Dictionary = _manager.get_all()
	for key in _rows.keys():
		var cur: Variant = data.get(key, null)
		if key == "show_fps":
			cur = "on" if bool(cur) else "off"
		for v in (_rows[key]["buttons"] as Dictionary).keys():
			((_rows[key]["buttons"] as Dictionary)[v] as Button).set_pressed_no_signal(v == cur)
	_syncing = false


func refresh_texts() -> void:
	if _title == null:
		return
	_title.text = tr("GFX_TITLE")
	for spec in ROWS:
		var key: String = str(spec[0])
		(_rows[key]["label"] as Label).text = tr(str(spec[1]))
		for v in (_rows[key]["buttons"] as Dictionary).keys():
			var b: Button = (_rows[key]["buttons"] as Dictionary)[v] as Button
			if key == "render_scale":
				b.text = "%d%%" % int(v)
			elif key == "max_fps":
				b.text = tr("GFX_FPS_UNLIMITED") if int(v) == 0 else str(int(v))
			else:
				b.text = tr(str(spec[2]) + str(v).to_upper())
	_note.text = tr("GFX_NOTE")
	_btn_close.text = tr("SETTINGS_CLOSE")


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		refresh_texts()
