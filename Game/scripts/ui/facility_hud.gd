class_name FacilityHud
extends Control
## 徒歩中の施設インタラクション・所有車両案内・施設情報パネル（Phase 9-D）
## - DrivingHud が生成して RootControl 配下に置く（既存 HUD シーンのレイアウトは変更しない）。
## - 施設情報パネルはモーダル UI。Esc / Pad B / F / 閉じるボタンで閉じる（金銭・時間は消費しない）。

signal facility_panel_closed

var _prompt_panel: PanelContainer
var _prompt_label: Label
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


class LocatorArrow:
	extends Control
	var angle_rad: float = 0.0:
		set(v):
			angle_rad = v
			queue_redraw()

	func _draw() -> void:
		var c: Vector2 = size * 0.5
		var r: float = minf(size.x, size.y) * 0.45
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
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_prompt()
	_build_locator()
	_build_info_panel()
	set_interaction_prompt(false)
	set_vehicle_locator(false)
	_info_panel.visible = false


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


func is_interaction_prompt_visible() -> bool:
	return _prompt_panel != null and _prompt_panel.visible


func get_interaction_prompt_text() -> String:
	return _prompt_label.text if _prompt_label != null else ""


## ---- 所有車両案内 ----
func set_vehicle_locator(visible_state: bool, distance_m: float = 0.0, relative_angle_rad: float = 0.0, label_key: String = "LOCATOR_OWNED_VEHICLE") -> void:
	if _locator_panel == null:
		return
	_locator_panel.visible = visible_state
	if not visible_state:
		return
	_locator_distance_m = distance_m
	_locator_label_key = label_key
	_locator_arrow.angle_rad = relative_angle_rad
	_refresh_locator_text()


func is_vehicle_locator_visible() -> bool:
	return _locator_panel != null and _locator_panel.visible


func get_vehicle_locator_text() -> String:
	return _locator_label.text if _locator_label != null else ""


func get_vehicle_locator_angle() -> float:
	return _locator_arrow.angle_rad if _locator_arrow != null else 0.0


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


func get_close_button() -> Button:
	return _btn_close


func _refresh_info_texts() -> void:
	if _info.is_empty():
		return
	_info_title.text = tr(str(_info.get("name_key", "")))
	_info_type.text = tr("FACILITY_PANEL_TYPE_FORMAT") % tr(str(_info.get("type_key", "")))
	_info_status.text = tr("FACILITY_PANEL_STATUS_FORMAT") % tr(str(_info.get("status_key", "")))
	_info_service.text = tr(str(_info.get("service_key", "")))
	_info_home.visible = bool(_info.get("is_home", false))
	_info_home.text = tr("FACILITY_PANEL_HOME_REGISTERED")
	_info_hint.text = tr("FACILITY_PANEL_HINT")
	_btn_close.text = tr("FACILITY_PANEL_CLOSE")


func _refresh_locator_text() -> void:
	if _locator_label == null or _locator_label_key == "":
		return
	_locator_label.text = tr("LOCATOR_DISTANCE_FORMAT") % [tr(_locator_label_key), int(round(_locator_distance_m))]


func _build_prompt() -> void:
	_prompt_panel = PanelContainer.new()
	_prompt_panel.name = "InteractionPromptPanel"
	_prompt_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt_panel.anchor_left = 0.5
	_prompt_panel.anchor_right = 0.5
	_prompt_panel.anchor_top = 1.0
	_prompt_panel.anchor_bottom = 1.0
	_prompt_panel.offset_left = -240.0
	_prompt_panel.offset_right = 240.0
	_prompt_panel.offset_top = -176.0
	_prompt_panel.offset_bottom = -138.0
	add_child(_prompt_panel)
	_prompt_label = _make_label(15, HORIZONTAL_ALIGNMENT_CENTER)
	_prompt_label.name = "InteractionPromptLabel"
	_prompt_panel.add_child(_prompt_label)


func _build_locator() -> void:
	_locator_panel = PanelContainer.new()
	_locator_panel.name = "VehicleLocatorPanel"
	_locator_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_locator_panel.anchor_left = 0.5
	_locator_panel.anchor_right = 0.5
	_locator_panel.offset_left = -110.0
	_locator_panel.offset_right = 110.0
	_locator_panel.offset_top = 118.0
	_locator_panel.offset_bottom = 150.0
	add_child(_locator_panel)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 8)
	_locator_panel.add_child(row)
	_locator_arrow = LocatorArrow.new()
	_locator_arrow.name = "LocatorArrow"
	_locator_arrow.custom_minimum_size = Vector2(24.0, 24.0)
	_locator_arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_locator_arrow)
	_locator_label = _make_label(14, HORIZONTAL_ALIGNMENT_LEFT)
	_locator_label.name = "LocatorLabel"
	row.add_child(_locator_label)


func _build_info_panel() -> void:
	_info_panel = PanelContainer.new()
	_info_panel.name = "FacilityInfoPanel"
	_info_panel.anchor_left = 0.5
	_info_panel.anchor_right = 0.5
	_info_panel.anchor_top = 0.5
	_info_panel.anchor_bottom = 0.5
	_info_panel.offset_left = -220.0
	_info_panel.offset_right = 220.0
	_info_panel.offset_top = -140.0
	_info_panel.offset_bottom = 140.0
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
	_info_hint = _make_label(12, HORIZONTAL_ALIGNMENT_CENTER)
	_info_hint.name = "HintLabel"
	_info_hint.add_theme_color_override("font_color", Color(0.6, 0.68, 0.78))
	vbox.add_child(_info_hint)


func _make_label(font_size: int, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", font_size)
	l.horizontal_alignment = align
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l
