class_name MapPanel
extends PanelContainer
## 全体地図（Phase 9-F）。モーダル UI。拡大・縮小・スクロール、ノースアップ / ヘディングアップ切替、目的地の設定・解除。
## 操作: マウス（ドラッグ = スクロール、ホイール = 拡大縮小、ボタン）/ キーボード（移動キーでスクロール、+ - ボタン）/ パッド（左スティックでスクロール、LB/RB で拡大縮小、A で決定）。
## 目的地は「中心の十字」が施設の近くなら施設、そうでなければその地点を設定する。

signal closed
signal state_changed
## ミニマップ倍率の切替要求（パッドでは十字キーが灯火操作と競合するため、地図画面のボタンから変更する）
signal minimap_zoom_requested

const PAN_SPEED_PX_PER_SEC: float = 420.0
const ZOOM_STEP: float = 1.25

var service: MapService
var view: MapView
var _title: Label
var _info: Label
var _btn_orient: Button
var _buttons: Array[Button] = []
var _dragging: bool = false
var _min_scale: float = 0.9
var _max_scale: float = 12.0
var _legend: Label


func build(p_service: MapService) -> void:
	service = p_service
	name = "MapPanel"
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_theme_stylebox_override("panel", ServicePanel.make_panel_style(0.94))
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	anchor_left = 0.5
	anchor_right = 0.5
	anchor_top = 0.5
	anchor_bottom = 0.5
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	_min_scale = LifeData.num("map.world_min_scale_px_per_m", 0.9)
	_max_scale = LifeData.num("map.world_max_scale_px_per_m", 12.0)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)
	margin.add_child(root)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 20)
	root.add_child(_title)
	view = MapView.new()
	view.service = service
	view.name = "WorldMapView"
	view.custom_minimum_size = Vector2(560, 300)
	view.show_labels = true
	view.show_scale_bar = true
	view.show_crosshair = true
	view.scale_px_per_m = 1.4
	view.mouse_filter = Control.MOUSE_FILTER_STOP
	view.gui_input.connect(_on_map_gui_input)
	root.add_child(view)
	_info = Label.new()
	_info.add_theme_font_size_override("font_size", 14)
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_info)
	_legend = Label.new()
	_legend.add_theme_font_size_override("font_size", 12)
	_legend.add_theme_color_override("font_color", Color(0.65, 0.7, 0.78))
	_legend.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_legend)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	root.add_child(row)
	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 6)
	root.add_child(row2)
	_add_button(row, "MAP_BTN_ZOOM_IN", func() -> void: zoom_by(ZOOM_STEP), "BtnZoomIn")
	_add_button(row, "MAP_BTN_ZOOM_OUT", func() -> void: zoom_by(1.0 / ZOOM_STEP), "BtnZoomOut")
	_btn_orient = _add_button(row, "MAP_BTN_ORIENT", func() -> void: toggle_heading_up(), "BtnOrient")
	_add_button(row2, "MAP_BTN_MINIMAP_ZOOM", func() -> void: minimap_zoom_requested.emit(), "BtnMinimapZoom")
	_add_button(row, "MAP_BTN_SET_DEST", func() -> void: set_destination_at_center(), "BtnSetDest")
	_add_button(row2, "MAP_BTN_CLEAR_DEST", func() -> void: clear_destination(), "BtnClearDest")
	_add_button(row2, "MAP_BTN_RECENTER", func() -> void: recenter(), "BtnRecenter")
	_add_button(row2, "MAP_BTN_NEXT_POI", func() -> void: jump_to_next_facility(), "BtnNextPoi")
	var foot := HBoxContainer.new()
	foot.alignment = BoxContainer.ALIGNMENT_CENTER
	root.add_child(foot)
	foot.add_child(InputPromptRow.new(["map_toggle", "ui_cancel"] as Array[String], "PROMPT_CLOSE", 18.0, 12))


func _add_button(parent: Container, key: String, cb: Callable, node_name: String) -> Button:
	var b := Button.new()
	b.name = node_name
	b.text = tr(key)
	b.focus_mode = Control.FOCUS_ALL
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(cb)
	b.set_meta("tr_key", key)
	parent.add_child(b)
	_buttons.append(b)
	return b


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		for b in _buttons:
			b.text = tr(str(b.get_meta("tr_key", "")))
		_refresh_texts()


func is_open() -> bool:
	return visible


func open_at(player_pos: Vector2, yaw_rad: float, heading_up: bool) -> void:
	# 小さい画面でもボタン列・凡例が画面内に収まるよう、地図の高さを画面に合わせる
	var vp_h: float = get_viewport_rect().size.y if is_inside_tree() else 648.0
	view.custom_minimum_size = Vector2(minf(560.0, maxf(get_viewport_rect().size.x - 60.0, 280.0)) if is_inside_tree() else 560.0, clampf(vp_h - 330.0, 160.0, 340.0))
	view.player_pos = player_pos
	view.player_yaw_rad = yaw_rad
	view.heading_up = heading_up
	view.center_world = player_pos
	visible = true
	_refresh_texts()
	if not _buttons.is_empty():
		_buttons[0].grab_focus()


func close_panel() -> void:
	if not visible:
		return
	visible = false
	_dragging = false
	var f: Control = get_viewport().gui_get_focus_owner() if get_viewport() != null else null
	if f != null and is_ancestor_of(f):
		f.release_focus()
	closed.emit()


func zoom_by(factor: float) -> void:
	view.scale_px_per_m = clampf(view.scale_px_per_m * factor, _min_scale, _max_scale)
	view.queue_redraw()
	_refresh_texts()


func pan_by_screen(delta_px: Vector2) -> void:
	# 画面のドラッグ量をワールド移動へ（回転込み）。ワールド範囲内にクランプ
	var d: Vector2 = (delta_px / maxf(view.scale_px_per_m, 0.0001)).rotated(-view._view_rotation())
	view.center_world = _clamp_center(view.center_world - d)
	view.queue_redraw()
	_refresh_texts()


func _clamp_center(c: Vector2) -> Vector2:
	var b: Rect2 = service.bounds
	return Vector2(clampf(c.x, b.position.x, b.end.x), clampf(c.y, b.position.y, b.end.y))


func toggle_heading_up() -> void:
	view.heading_up = not view.heading_up
	view.queue_redraw()
	state_changed.emit()
	_refresh_texts()


func recenter() -> void:
	view.center_world = view.player_pos
	view.queue_redraw()
	_refresh_texts()


func set_destination_at_center() -> void:
	var fac: Dictionary = service.find_facility_near(view.center_world, maxf(14.0 / view.scale_px_per_m, 3.0))
	if not fac.is_empty():
		service.set_destination_facility(str(fac["id"]))
	else:
		service.set_destination_point(view.center_world)
	view.queue_redraw()
	state_changed.emit()
	_refresh_texts()


func clear_destination() -> void:
	service.clear_destination()
	view.queue_redraw()
	state_changed.emit()
	_refresh_texts()


func jump_to_next_facility() -> void:
	if service.facilities.is_empty():
		return
	var best_i: int = -1
	var best_d: float = INF
	var cur: Vector2 = view.center_world
	# 現在の中心より「次」の施設（距離の昇順で、すでに中心にあるものは飛ばす）
	var order: Array = []
	for i in range(service.facilities.size()):
		order.append([(service.facilities[i]["pos"] as Vector2).distance_to(view.player_pos), i])
	order.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for o in order:
		var p: Vector2 = service.facilities[int(o[1])]["pos"]
		if p.distance_to(cur) > 1.0:
			best_i = int(o[1])
			best_d = float(o[0])
			break
	if best_i >= 0 and best_d < INF:
		# 現在中心の次に近い施設へ（中心が施設上なら、それより遠い最も近い施設）
		var cur_d: float = cur.distance_to(view.player_pos)
		for o in order:
			var p2: Vector2 = service.facilities[int(o[1])]["pos"]
			if float(o[0]) > cur_d + 0.5:
				best_i = int(o[1])
				break
		view.center_world = service.facilities[best_i]["pos"]
		view.queue_redraw()
		_refresh_texts()


func _on_map_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_by(ZOOM_STEP)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_by(1.0 / ZOOM_STEP)
	elif event is InputEventMouseMotion and _dragging:
		pan_by_screen((event as InputEventMouseMotion).relative)


func _process(delta: float) -> void:
	if not visible:
		return
	# スティック / 移動キーでのスクロール、LB / RB での拡大縮小（ポーリング）
	var v: Vector2 = Vector2.ZERO
	if InputMap.has_action("walk_left"):
		v = Input.get_vector("walk_left", "walk_right", "walk_forward", "walk_back")
	if v.length() > 0.1:
		pan_by_screen(-v * PAN_SPEED_PX_PER_SEC * delta)
	if Input.is_joy_button_pressed(0, JOY_BUTTON_RIGHT_SHOULDER):
		zoom_by(1.0 + 1.2 * delta)
	elif Input.is_joy_button_pressed(0, JOY_BUTTON_LEFT_SHOULDER):
		zoom_by(1.0 / (1.0 + 1.2 * delta))
	view.queue_redraw()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel", false) or event.is_action_pressed("ui_cancel_action", false) or (InputMap.has_action("map_toggle") and event.is_action_pressed("map_toggle", false)):
		get_viewport().set_input_as_handled()
		close_panel()


func _refresh_texts() -> void:
	if _title == null:
		return
	_title.text = tr("MAP_TITLE")
	var mode: String = tr("MAP_MODE_HEADING_UP") if view.heading_up else tr("MAP_MODE_NORTH_UP")
	var g: Dictionary = service.get_guidance(view.player_pos, Vector2(-sin(view.player_yaw_rad), -cos(view.player_yaw_rad)))
	if bool(g.get("found", false)):
		_info.text = tr("MAP_DEST_FORMAT") % [tr(str(g["name_key"])), int(round(float(g["distance_m"]))), tr(str(g["compass_dir_key"]))]
	else:
		_info.text = tr("MAP_NO_DEST")
	_legend.text = "%s | %s" % [mode, tr("MAP_LEGEND")]
