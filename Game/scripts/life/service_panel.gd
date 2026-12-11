class_name ServicePanel
extends PanelContainer
## 施設サービス・インベントリ・積載・ロードサービスで共通のモーダルパネル（Phase 9-F）。
## 中身は view model（Dictionary）で渡し、ボタンが押されたら action(id, arg) を出す。決済や状態変更は持たない。
## view model: {"title", "subtitle", "right_text", "sections": [...], "hint": bool}
##  sections: {"kind": "text", "text", "color"} / {"kind": "kv", "rows": [[k, v]]} / {"kind": "bar", "label", "value"(0..1), "text", "color"}
##            {"kind": "grid", "columns", "cards": [{"id", "arg", "title", "line1", "line2", "dim"}]}
##            {"kind": "list", "rows": [{"title", "sub", "right", "bar", "bar_color", "button": {"id", "arg", "label", "dim"}}]}
##            {"kind": "buttons", "buttons": [{"id", "arg", "label", "dim"}]} / {"kind": "sep"} / {"kind": "total", "label", "value"}
## 条件不足のボタンは押せない状態にせず、押されたときにだけ理由を通知する（PLAYER_SYSTEM.md §6.1）。

signal action(action_id: String, arg: Variant)
signal closed

const WIDTH_PX: float = 600.0

var _vm: Dictionary = {}
var _body: VBoxContainer
var _title: Label
var _subtitle: Label
var _right: Label
var _scroll: ScrollContainer
var _hint_glyphs: InputPromptRow
var _focus_index: int = 0
var _buttons: Array[Button] = []


func _ready() -> void:
	name = "ServicePanel"
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	anchor_left = 0.5
	anchor_right = 0.5
	anchor_top = 0.5
	anchor_bottom = 0.5
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	custom_minimum_size = Vector2(WIDTH_PX, 0)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 14)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	margin.add_child(root)
	var head := HBoxContainer.new()
	root.add_child(head)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 22)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_title)
	_right = Label.new()
	_right.add_theme_font_size_override("font_size", 15)
	head.add_child(_right)
	_subtitle = Label.new()
	_subtitle.add_theme_font_size_override("font_size", 13)
	_subtitle.add_theme_color_override("font_color", Color(0.7, 0.76, 0.85))
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_subtitle)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.custom_minimum_size = Vector2(0, 220)
	root.add_child(_scroll)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 8)
	_scroll.add_child(_body)
	var foot := HBoxContainer.new()
	foot.alignment = BoxContainer.ALIGNMENT_CENTER
	foot.add_theme_constant_override("separation", 6)
	root.add_child(foot)
	_hint_glyphs = InputPromptRow.new(["ui_cancel", "ui_cancel_action"] as Array[String], "PROMPT_CLOSE", 18.0, 12)
	foot.add_child(_hint_glyphs)
	resized.connect(_fit_to_screen)


func _fit_to_screen() -> void:
	var vp: Vector2 = get_viewport_rect().size if is_inside_tree() else Vector2(1152, 648)
	custom_minimum_size.x = minf(WIDTH_PX, maxf(vp.x - 32.0, 280.0))
	_scroll.custom_minimum_size.y = clampf(vp.y - 220.0, 140.0, 420.0)


func is_open() -> bool:
	return visible


func get_view_model() -> Dictionary:
	return _vm


func open_view(vm: Dictionary) -> void:
	var was_open: bool = visible
	_vm = vm
	_fit_to_screen()
	_rebuild()
	visible = true
	if not was_open:
		_focus_index = 0
	_restore_focus()


func refresh_view(vm: Dictionary) -> void:
	if not visible:
		return
	_vm = vm
	_rebuild()
	_restore_focus()


func close_panel() -> void:
	if not visible:
		return
	visible = false
	var f: Control = get_viewport().gui_get_focus_owner() if get_viewport() != null else null
	if f != null and is_ancestor_of(f):
		f.release_focus()
	closed.emit()


func get_buttons() -> Array[Button]:
	return _buttons


func find_button(action_id: String, arg: Variant = null) -> Button:
	for b in _buttons:
		if str(b.get_meta("action_id", "")) == action_id and (arg == null or b.get_meta("arg", null) == arg):
			return b
	return null


func _restore_focus() -> void:
	if _buttons.is_empty():
		return
	_focus_index = clampi(_focus_index, 0, _buttons.size() - 1)
	_buttons[_focus_index].grab_focus()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel", false) or event.is_action_pressed("ui_cancel_action", false):
		get_viewport().set_input_as_handled()
		close_panel()


func _rebuild() -> void:
	for c in _body.get_children():
		_body.remove_child(c)
		c.queue_free()
	_buttons.clear()
	_title.text = str(_vm.get("title", ""))
	_right.text = str(_vm.get("right_text", ""))
	_subtitle.text = str(_vm.get("subtitle", ""))
	_subtitle.visible = _subtitle.text != ""
	for sec in _vm.get("sections", []) as Array:
		_add_section(sec as Dictionary)


func _add_section(sec: Dictionary) -> void:
	match str(sec.get("kind", "text")):
		"text":
			var l := _label(str(sec.get("text", "")), 14)
			if sec.has("color"):
				l.add_theme_color_override("font_color", sec["color"])
			_body.add_child(l)
		"kv":
			for row in sec.get("rows", []) as Array:
				var h := HBoxContainer.new()
				var k := _label(str((row as Array)[0]), 14)
				k.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				h.add_child(k)
				h.add_child(_label(str((row as Array)[1]), 14))
				_body.add_child(h)
		"bar":
			var h2 := HBoxContainer.new()
			var k2 := _label(str(sec.get("label", "")), 14)
			k2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			h2.add_child(k2)
			h2.add_child(_label(str(sec.get("text", "")), 14))
			_body.add_child(h2)
			_body.add_child(_bar(float(sec.get("value", 0.0)), sec.get("color", Color(0.4, 0.78, 0.52))))
		"sep":
			_body.add_child(HSeparator.new())
		"total":
			var h3 := HBoxContainer.new()
			var k3 := _label(str(sec.get("label", "")), 16)
			k3.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			h3.add_child(k3)
			h3.add_child(_label(str(sec.get("value", "")), 24))
			_body.add_child(h3)
		"grid":
			var g := GridContainer.new()
			g.columns = int(sec.get("columns", 3))
			g.add_theme_constant_override("h_separation", 6)
			g.add_theme_constant_override("v_separation", 6)
			_body.add_child(g)
			for card in sec.get("cards", []) as Array:
				var cd: Dictionary = card as Dictionary
				var txt: String = str(cd.get("title", ""))
				if str(cd.get("line1", "")) != "":
					txt += "\n" + str(cd["line1"])
				if str(cd.get("line2", "")) != "":
					txt += "\n" + str(cd["line2"])
				var b: Button = _button(txt, str(cd.get("id", "")), cd.get("arg", null), bool(cd.get("dim", false)))
				b.custom_minimum_size = Vector2(0, 72)
				b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				g.add_child(b)
		"list":
			for row in sec.get("rows", []) as Array:
				var rd: Dictionary = row as Dictionary
				var box := VBoxContainer.new()
				var top := HBoxContainer.new()
				var left := VBoxContainer.new()
				left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				left.add_child(_label(str(rd.get("title", "")), 15))
				if str(rd.get("sub", "")) != "":
					var sub := _label(str(rd["sub"]), 12)
					sub.add_theme_color_override("font_color", Color(0.65, 0.7, 0.78))
					left.add_child(sub)
				top.add_child(left)
				if str(rd.get("right", "")) != "":
					var rl := _label(str(rd["right"]), 14)
					rl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
					top.add_child(rl)
				if rd.has("button"):
					var bd: Dictionary = rd["button"] as Dictionary
					var rb: Button = _button(str(bd.get("label", "")), str(bd.get("id", "")), bd.get("arg", null), bool(bd.get("dim", false)))
					rb.custom_minimum_size = Vector2(110, 30)
					top.add_child(rb)
				box.add_child(top)
				if rd.has("bar"):
					box.add_child(_bar(float(rd["bar"]), rd.get("bar_color", Color(0.4, 0.78, 0.52))))
				_body.add_child(box)
		"buttons":
			var hb := HBoxContainer.new()
			hb.add_theme_constant_override("separation", 6)
			_body.add_child(hb)
			for bd in sec.get("buttons", []) as Array:
				var bdd: Dictionary = bd as Dictionary
				var bb: Button = _button(str(bdd.get("label", "")), str(bdd.get("id", "")), bdd.get("arg", null), bool(bdd.get("dim", false)))
				bb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				bb.custom_minimum_size = Vector2(0, 36)
				hb.add_child(bb)


func _label(text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _bar(value: float, color: Color) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.value = clampf(value, 0.0, 1.0)
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 8)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.25, 0.27, 0.30, 0.9)
	bg.set_corner_radius_all(4)
	bar.add_theme_stylebox_override("background", bg)
	var fill := StyleBoxFlat.new()
	fill.bg_color = color
	fill.set_corner_radius_all(4)
	bar.add_theme_stylebox_override("fill", fill)
	return bar


func _button(text: String, action_id: String, arg: Variant, dim: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.set_meta("action_id", action_id)
	b.set_meta("arg", arg)
	if dim:
		b.modulate = Color(1, 1, 1, 0.55)
	var idx: int = _buttons.size()
	b.pressed.connect(func() -> void:
		_focus_index = idx
		action.emit(action_id, arg))
	_buttons.append(b)
	return b
