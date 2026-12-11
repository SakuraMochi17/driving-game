class_name FacilityHud
extends Control
## 徒歩中の施設インタラクション・所有車両案内・施設情報パネル（Phase 9-D）
## - DrivingHud が生成して RootControl 配下に置く（既存 HUD シーンのレイアウトは変更しない）。
## - 施設情報パネルはモーダル UI。Esc / Pad B / F / 閉じるボタンで閉じる（金銭・時間は消費しない）。

signal facility_panel_closed

## レイアウト（画面サイズに追従。固定座標ではなくアンカー＋成長方向＋最小サイズで決める）
const SCREEN_MARGIN_PX := 16.0
const PROMPT_MAX_WIDTH_PX := 520.0
## 画面下端からプロンプト下端まで（左下のヘルプ表示 152 px の上に置く）
const PROMPT_BOTTOM_OFFSET_PX := 168.0
const PROMPT_MIN_HEIGHT_PX := 30.0
const LOCATOR_TOP_OFFSET_PX := 118.0
const INFO_PANEL_WIDTH_PX := 460.0
const ARROW_SIZE_PX := 30.0

var _prompt_panel: PanelContainer
var _prompt_label: Label
var _prompt_glyphs: InputPromptRow
var _hint_glyphs: InputPromptRow
var _locator_panel: PanelContainer
var _locator_arrow: LocatorArrow
var _locator_label: Label
var _info_panel: PanelContainer
var _info_title: Label
var _info_type: Label
var _info_status: Label
var _info_service: Label
var _info_home: Label
var _info_hint: Label
var _btn_close: Button

var _info: Dictionary = {}
var _locator_distance_m: float = 0.0
var _locator_label_key: String = ""
var _locator_dir_key: String = ""


class LocatorArrow:
	extends Control
	var angle_rad: float = 0.0:
		set(v):
			angle_rad = v
			queue_redraw()

	## 画面上方向（-Y）= カメラ前方。angle_rad は右回り（右 = 正）で、Godot 2D の回転方向（Y 下向きで時計回り）と一致する
	func _draw() -> void:
		var c: Vector2 = size * 0.5
		var r: float = minf(size.x, size.y) * 0.45
		draw_arc(c, r, 0.0, TAU, 32, Color(1.0, 1.0, 1.0, 0.35), 1.5, true)
		r *= 0.86
		var rot := Transform2D(angle_rad, c)
		var pts := PackedVector2Array([
			rot * Vector2(0.0, -r),
			rot * Vector2(r * 0.62, r * 0.7),
			rot * Vector2(0.0, r * 0.32),
			rot * Vector2(-r * 0.62, r * 0.7),
		])
		draw_colored_polygon(pts, Color(0.55, 0.96, 0.65, 1.0))


func _ready() -> void:
	name = "FacilityHud"
	# 親（RootControl）全面に広げる。set_anchors_preset() は既定で現在の位置・大きさ（生成直後は 0×0）を
	# 保つようオフセットを再計算するため、子の中央/下端アンカーが画面左上 (0,0) 基準になっていた（9-D 実機不具合）
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_prompt()
	_build_locator()
	_build_info_panel()
	set_interaction_prompt(false)
	set_vehicle_locator(false)
	_info_panel.visible = false
	resized.connect(_apply_responsive_layout)
	_apply_responsive_layout()


## 画面サイズ依存の最小幅だけをここで更新する（位置はアンカー＋成長方向で自動決定）
func _apply_responsive_layout() -> void:
	var avail_w: float = maxf(size.x - SCREEN_MARGIN_PX * 2.0, 0.0)
	if _prompt_panel != null:
		_prompt_panel.custom_minimum_size.x = minf(PROMPT_MAX_WIDTH_PX, avail_w)
	if _info_panel != null:
		_info_panel.custom_minimum_size.x = minf(INFO_PANEL_WIDTH_PX, avail_w)


## アンカー点に対して min サイズ分を左右（必要なら上下）へ均等に広げる配置
static func _anchor_grow(c: Control, ax: float, ay: float, offset_y: float, grow_v: Control.GrowDirection) -> void:
	c.anchor_left = ax
	c.anchor_right = ax
	c.anchor_top = ay
	c.anchor_bottom = ay
	c.offset_left = 0.0
	c.offset_right = 0.0
	c.offset_top = offset_y
	c.offset_bottom = offset_y
	c.grow_horizontal = Control.GROW_DIRECTION_BOTH
	c.grow_vertical = grow_v


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and _info_panel != null:
		_refresh_info_texts()
		_refresh_locator_text()


func _input(event: InputEvent) -> void:
	if not is_facility_panel_visible() or get_tree().paused:
		return
	var close_req: bool = (
		event.is_action_pressed("ui_cancel", false)
		or event.is_action_pressed("ui_cancel_action", false)
		or (InputMap.has_action("interact") and event.is_action_pressed("interact", false))
	)
	if close_req:
		get_viewport().set_input_as_handled()
		close_facility_panel()


## ---- インタラクションプロンプト ----
func set_interaction_prompt(visible_state: bool, text: String = "", available: bool = true) -> void:
	if _prompt_panel == null:
		return
	_prompt_panel.visible = visible_state and text != ""
	_prompt_label.text = text
	_prompt_label.add_theme_color_override("font_color", Color(0.76, 0.94, 1.0) if available else Color(1.0, 0.72, 0.4))
	# 利用できない対象ではボタン形状を出さない（押しても何も起きないため）
	_prompt_glyphs.visible = available


func is_interaction_prompt_visible() -> bool:
	return _prompt_panel != null and _prompt_panel.visible


func get_interaction_prompt_text() -> String:
	return _prompt_label.text if _prompt_label != null else ""


## ---- 所有車両案内 ----
func set_vehicle_locator(visible_state: bool, distance_m: float = 0.0, relative_angle_rad: float = 0.0, label_key: String = "LOCATOR_OWNED_VEHICLE", dir_key: String = "") -> void:
	if _locator_panel == null:
		return
	_locator_panel.visible = visible_state
	if not visible_state:
		return
	_locator_distance_m = distance_m
	_locator_label_key = label_key
	_locator_dir_key = dir_key
	_locator_arrow.angle_rad = relative_angle_rad
	_refresh_locator_text()


func is_vehicle_locator_visible() -> bool:
	return _locator_panel != null and _locator_panel.visible


func get_vehicle_locator_text() -> String:
	return _locator_label.text if _locator_label != null else ""


func get_vehicle_locator_angle() -> float:
	return _locator_arrow.angle_rad if _locator_arrow != null else 0.0


## 画面上の矩形（テスト・診断用）。name: "prompt" / "locator" / "locator_arrow" / "info" / "close"
func get_layout_rect(part: String) -> Rect2:
	var c: Control = null
	match part:
		"prompt": c = _prompt_panel
		"locator": c = _locator_panel
		"locator_arrow": c = _locator_arrow
		"info": c = _info_panel
		"close": c = _btn_close
	return c.get_global_rect() if c != null else Rect2()


## ---- 施設情報パネル ----
## info: {"facility_id", "name_key", "type_key", "status_key", "service_key", "is_home"}
func open_facility_panel(info: Dictionary) -> void:
	_info = info.duplicate()
	_refresh_info_texts()
	_info_panel.visible = true
	set_interaction_prompt(false)
	_btn_close.grab_focus()


func close_facility_panel() -> void:
	if not is_facility_panel_visible():
		return
	_info_panel.visible = false
	if _btn_close.has_focus():
		_btn_close.release_focus()
	facility_panel_closed.emit()


func is_facility_panel_visible() -> bool:
	return _info_panel != null and _info_panel.visible


func get_open_facility_id() -> String:
	return str(_info.get("facility_id", "")) if is_facility_panel_visible() else ""


func get_facility_panel_texts() -> Dictionary:
	return {
		"title": _info_title.text,
		"type": _info_type.text,
		"status": _info_status.text,
		"service": _info_service.text,
		"home": _info_home.text if _info_home.visible else "",
	}


func get_prompt_glyphs() -> InputPromptRow:
	return _prompt_glyphs


func get_close_button() -> Button:
	return _btn_close


func _refresh_info_texts() -> void:
	if _info.is_empty():
		return
	_info_title.text = tr(str(_info.get("name_key", "")))
	_info_type.text = tr("FACILITY_PANEL_TYPE_FORMAT") % tr(str(_info.get("type_key", "")))
	_info_status.text = tr("FACILITY_PANEL_STATUS_FORMAT") % tr(str(_info.get("status_key", "")))
	_info_service.text = InputPromptDb.tr_input(str(_info.get("service_key", "")))
	_info_home.visible = bool(_info.get("is_home", false))
	_info_home.text = tr("FACILITY_PANEL_HOME_REGISTERED")
	_info_hint.text = tr("FACILITY_PANEL_HINT")
	_btn_close.text = tr("FACILITY_PANEL_CLOSE")


func _refresh_locator_text() -> void:
	if _locator_label == null or _locator_label_key == "":
		return
	_locator_label.text = tr("LOCATOR_DISTANCE_FORMAT") % [tr(_locator_label_key), int(round(_locator_distance_m))]
	if _locator_dir_key != "":
		_locator_label.text += "  " + tr(_locator_dir_key)


func _build_prompt() -> void:
	_prompt_panel = PanelContainer.new()
	_prompt_panel.add_theme_stylebox_override("panel", ServicePanel.make_hud_style())
	_prompt_panel.name = "InteractionPromptPanel"
	_prompt_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# 画面下部中央。下端を固定して上へ伸びる（長い英語は折り返し）
	_anchor_grow(_prompt_panel, 0.5, 1.0, -PROMPT_BOTTOM_OFFSET_PX, Control.GROW_DIRECTION_BEGIN)
	add_child(_prompt_panel)
	# [調べるボタンの形] + 説明（9-E 実機フィードバック: デバイス別の操作案内）
	var row := HBoxContainer.new()
	row.name = "InteractionPromptRow"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 8)
	_prompt_panel.add_child(row)
	_prompt_glyphs = InputPromptRow.new(["interact"] as Array[String], "", 22.0, 14)
	_prompt_glyphs.name = "Glyphs"
	row.add_child(_prompt_glyphs)
	_prompt_label = _make_label(15, HORIZONTAL_ALIGNMENT_CENTER)
	_prompt_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_prompt_label.custom_minimum_size.y = PROMPT_MIN_HEIGHT_PX
	_prompt_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_prompt_label.name = "InteractionPromptLabel"
	row.add_child(_prompt_label)


func _build_locator() -> void:
	_locator_panel = PanelContainer.new()
	_locator_panel.add_theme_stylebox_override("panel", ServicePanel.make_hud_style())
	_locator_panel.name = "VehicleLocatorPanel"
	_locator_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# 画面上部中央（乗車プロンプトの下）。内容幅に合わせて左右均等に伸びる
	_anchor_grow(_locator_panel, 0.5, 0.0, LOCATOR_TOP_OFFSET_PX, Control.GROW_DIRECTION_END)
	add_child(_locator_panel)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 8)
	_locator_panel.add_child(row)
	_locator_arrow = LocatorArrow.new()
	_locator_arrow.name = "LocatorArrow"
	_locator_arrow.custom_minimum_size = Vector2(ARROW_SIZE_PX, ARROW_SIZE_PX)
	_locator_arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_locator_arrow)
	_locator_label = _make_label(14, HORIZONTAL_ALIGNMENT_LEFT)
	_locator_label.name = "LocatorLabel"
	row.add_child(_locator_label)


func _build_info_panel() -> void:
	_info_panel = PanelContainer.new()
	_info_panel.add_theme_stylebox_override("panel", ServicePanel.make_hud_style())
	_info_panel.name = "FacilityInfoPanel"
	# 画面中央。内容の最小サイズ分を上下左右へ均等に広げる
	_anchor_grow(_info_panel, 0.5, 0.5, 0.0, Control.GROW_DIRECTION_BOTH)
	add_child(_info_panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	_info_panel.add_child(margin)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	margin.add_child(vbox)
	_info_title = _make_label(22, HORIZONTAL_ALIGNMENT_CENTER)
	_info_title.name = "TitleLabel"
	_info_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(_info_title)
	_info_type = _make_label(14, HORIZONTAL_ALIGNMENT_LEFT)
	_info_type.name = "TypeLabel"
	vbox.add_child(_info_type)
	_info_status = _make_label(14, HORIZONTAL_ALIGNMENT_LEFT)
	_info_status.name = "StatusLabel"
	vbox.add_child(_info_status)
	_info_service = _make_label(14, HORIZONTAL_ALIGNMENT_LEFT)
	_info_service.name = "ServiceLabel"
	_info_service.add_theme_color_override("font_color", Color(1.0, 0.84, 0.34))
	_info_service.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(_info_service)
	_info_home = _make_label(14, HORIZONTAL_ALIGNMENT_LEFT)
	_info_home.name = "HomeLabel"
	_info_home.add_theme_color_override("font_color", Color(0.55, 0.96, 0.65))
	vbox.add_child(_info_home)
	_btn_close = Button.new()
	_btn_close.name = "BtnClose"
	_btn_close.custom_minimum_size = Vector2(160.0, 36.0)
	_btn_close.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_btn_close.pressed.connect(close_facility_panel)
	vbox.add_child(_btn_close)
	var hint_row := HBoxContainer.new()
	hint_row.name = "HintRow"
	hint_row.alignment = BoxContainer.ALIGNMENT_CENTER
	hint_row.add_theme_constant_override("separation", 6)
	vbox.add_child(hint_row)
	_hint_glyphs = InputPromptRow.new(["ui_cancel", "interact"] as Array[String], "", 18.0, 12)
	_hint_glyphs.name = "Glyphs"
	hint_row.add_child(_hint_glyphs)
	_info_hint = _make_label(12, HORIZONTAL_ALIGNMENT_CENTER)
	_info_hint.name = "HintLabel"
	_info_hint.add_theme_color_override("font_color", Color(0.6, 0.68, 0.78))
	hint_row.add_child(_info_hint)


func _make_label(font_size: int, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", font_size)
	l.horizontal_alignment = align
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l
