class_name DebugConsoleView
extends PanelContainer
## DebugConsole の見た目。ヘッダー（状態・版・FPS）、カテゴリのタブ、項目ページ、ログ、フッターで構成する。
## ゲームパッド: 上下でフォーカス移動、A で決定、LB/RB でタブ切替、B / Esc で閉じる。

const REFRESH_SEC: float = 0.25
const TAB_NAMES: Dictionary = {
	"vehicle": "DBG_CAT_VEHICLE", "player": "DBG_CAT_PLAYER", "life": "DBG_CAT_LIFE",
	"time_economy": "DBG_CAT_TIME_ECON", "traffic": "DBG_CAT_TRAFFIC", "visual": "DBG_CAT_VISUAL", "perf": "DBG_CAT_PERF", "facility": "DBG_CAT_FACILITY",
}

var console: DebugConsole
var _tab_row: HBoxContainer
var _page_holder: VBoxContainer
var _scroll: ScrollContainer
var _status_label: Label
var _version_label: Label
var _log_label: Label
var _hint_label: Label
var _pages: Dictionary = {}
var _tab_buttons: Dictionary = {}
var _refreshers: Array[Callable] = []
var _current: String = "vehicle"
var _timer: float = 0.0


func build(p_console: DebugConsole) -> void:
	console = p_console
	process_mode = Node.PROCESS_MODE_ALWAYS
	custom_minimum_size = Vector2(480, 520)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)
	margin.add_child(root)
	var head := HBoxContainer.new()
	root.add_child(head)
	_status_label = Label.new()
	_status_label.name = "StatusLabel"
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_status_label)
	_version_label = Label.new()
	_version_label.name = "VersionLabel"
	head.add_child(_version_label)
	_tab_row = HBoxContainer.new()
	_tab_row.name = "Tabs"
	_tab_row.add_theme_constant_override("separation", 4)
	root.add_child(_tab_row)
	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.custom_minimum_size = Vector2(0, 300)
	root.add_child(_scroll)
	_page_holder = VBoxContainer.new()
	_page_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_page_holder)
	_log_label = Label.new()
	_log_label.name = "LogLabel"
	_log_label.add_theme_font_size_override("font_size", 12)
	_log_label.add_theme_color_override("font_color", Color(0.55, 0.9, 0.6))
	_log_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_log_label.custom_minimum_size = Vector2(0, 34)
	root.add_child(_log_label)
	var foot := HBoxContainer.new()
	root.add_child(foot)
	_hint_label = Label.new()
	_hint_label.add_theme_font_size_override("font_size", 12)
	_hint_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(_hint_label)
	var dev_only := Label.new()
	dev_only.name = "DevOnlyLabel"
	dev_only.add_theme_font_size_override("font_size", 12)
	dev_only.add_theme_color_override("font_color", Color(0.6, 0.75, 1.0))
	dev_only.text = "DBG_DEV_ONLY"
	foot.add_child(dev_only)
	console.log_added.connect(func(_t: String) -> void: _refresh_log())
	rebuild()


func rebuild() -> void:
	if _tab_row == null:
		return
	for c in _tab_row.get_children():
		c.queue_free()
	for c in _page_holder.get_children():
		c.queue_free()
	_pages.clear()
	_tab_buttons.clear()
	_refreshers.clear()
	for cat in DebugConsole.CATEGORIES:
		var btn := Button.new()
		btn.name = "Tab_" + cat
		btn.text = tr(str(TAB_NAMES.get(cat, cat)))
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_ALL
		btn.add_theme_font_size_override("font_size", 13)
		btn.pressed.connect(select_category.bind(cat))
		_tab_row.add_child(btn)
		_tab_buttons[cat] = btn
		var page := VBoxContainer.new()
		page.name = "Page_" + cat
		page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		page.add_theme_constant_override("separation", 6)
		page.visible = false
		_page_holder.add_child(page)
		_pages[cat] = page
		_fill_page(page, console.get_items(cat))
	select_category(_current if _pages.has(_current) else "vehicle")
	_hint_label.text = tr("DBG_HINT_F5")
	refresh()


func select_category(cat: String) -> void:
	if not _pages.has(cat):
		return
	_current = cat
	for k in _pages.keys():
		(_pages[k] as Control).visible = (k == cat)
		(_tab_buttons[k] as Button).button_pressed = (k == cat)
	if _scroll != null:
		_scroll.scroll_vertical = 0


func get_current_category() -> String:
	return _current


func _fill_page(page: VBoxContainer, items: Array) -> void:
	var grid: GridContainer = null
	for it in items:
		var d: Dictionary = it as Dictionary
		var t: String = str(d.get("type", "button"))
		if t != "button":
			grid = null
		match t:
			"button":
				if grid == null:
					grid = GridContainer.new()
					grid.columns = 2
					grid.add_theme_constant_override("h_separation", 6)
					grid.add_theme_constant_override("v_separation", 6)
					grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
					page.add_child(grid)
				grid.add_child(_make_button(d))
			"toggle":
				page.add_child(_make_toggle(d))
			"slider":
				page.add_child(_make_slider(d))
			"info":
				page.add_child(_make_info(d))
			"section":
				var l := Label.new()
				l.text = tr(str(d.get("label", "")))
				l.add_theme_font_size_override("font_size", 15)
				l.add_theme_color_override("font_color", Color(0.85, 0.9, 1.0))
				page.add_child(l)


func _label_text(d: Dictionary) -> String:
	var lab: Variant = d.get("label", "")
	if lab is Callable:
		return str((lab as Callable).call())
	return tr(str(lab))


func _make_button(d: Dictionary) -> Button:
	var b := Button.new()
	b.text = _label_text(d)
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size = Vector2(0, 32)
	var cb: Callable = d.get("call", Callable()) as Callable
	var lab_src: Variant = d.get("label", "")
	b.pressed.connect(func() -> void:
		if cb.is_valid():
			cb.call()
		console.log_message("[OK] " + (str((lab_src as Callable).call()) if lab_src is Callable else tr(str(lab_src))))
		refresh())
	if lab_src is Callable:
		_refreshers.append(func() -> void: b.text = str((lab_src as Callable).call()))
	return b


func _make_toggle(d: Dictionary) -> CheckBox:
	var c := CheckBox.new()
	c.text = _label_text(d)
	c.focus_mode = Control.FOCUS_ALL
	var getter: Callable = d.get("get", Callable()) as Callable
	var setter: Callable = d.get("set", Callable()) as Callable
	c.toggled.connect(func(on: bool) -> void:
		if setter.is_valid():
			setter.call(on)
		console.log_message("[OK] %s: %s" % [c.text, "ON" if on else "OFF"]))
	_refreshers.append(func() -> void:
		if getter.is_valid():
			var v: bool = bool(getter.call())
			if c.button_pressed != v:
				c.set_pressed_no_signal(v))
	return c


func _make_slider(d: Dictionary) -> Control:
	var box := VBoxContainer.new()
	var row := HBoxContainer.new()
	box.add_child(row)
	var lab := Label.new()
	lab.text = _label_text(d)
	lab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(lab)
	var val := Label.new()
	row.add_child(val)
	var s := HSlider.new()
	s.min_value = float(d.get("min", 0.0))
	s.max_value = float(d.get("max", 100.0))
	s.step = float(d.get("step", 1.0))
	s.focus_mode = Control.FOCUS_ALL
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(s)
	var getter: Callable = d.get("get", Callable()) as Callable
	var setter: Callable = d.get("set", Callable()) as Callable
	var fmt: String = str(d.get("fmt", "%.0f"))
	var max_getter: Variant = d.get("max_get", null)
	s.value_changed.connect(func(v: float) -> void:
		val.text = fmt % v
		if setter.is_valid():
			setter.call(v))
	_refreshers.append(func() -> void:
		if max_getter is Callable:
			s.max_value = maxf(float((max_getter as Callable).call()), s.min_value + s.step)
		if getter.is_valid() and not s.has_focus():
			var v: float = float(getter.call())
			s.set_value_no_signal(v)
			val.text = fmt % v)
	return box


func _make_info(d: Dictionary) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", 13)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var tg: Callable = d.get("text", Callable()) as Callable
	var prefix: String = tr(str(d.get("label", ""))) if str(d.get("label", "")) != "" else ""
	_refreshers.append(func() -> void:
		if tg.is_valid():
			l.text = (prefix + ": " if prefix != "" else "") + str(tg.call()))
	return l


func refresh() -> void:
	for r in _refreshers:
		r.call()
	if _status_label != null:
		var mode_text: String = "WINDOW" if console.host_mode == "window" else "IN-GAME"
		var paused_text: String = " | PAUSED" if console.is_debug_paused() else ""
		_status_label.text = "● %s%s" % [mode_text, paused_text]
		_version_label.text = "v%s | %d FPS" % [AppVersion.get_version(), int(Engine.get_frames_per_second())]
	_refresh_log()


func _refresh_log() -> void:
	if _log_label != null:
		_log_label.text = console.get_last_log() if console != null else ""


func focus_first() -> void:
	var page: Control = _pages.get(_current) as Control
	if page == null:
		return
	for b in page.find_children("*", "Button", true, false):
		if (b as Button).is_visible_in_tree():
			(b as Button).grab_focus()
			return
	var tb: Button = _tab_buttons.get(_current) as Button
	if tb != null:
		tb.grab_focus()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_timer -= delta
	if _timer <= 0.0:
		_timer = REFRESH_SEC
		refresh()


## Esc / B で閉じる、F5 でも閉じる（独立ウィンドウでは F5 がこのビューに届く）、LB/RB でタブ切替
func _input(event: InputEvent) -> void:
	if console == null or not console.is_open() or not is_visible_in_tree():
		return
	var closing: bool = event.is_action_pressed("ui_cancel", false) or event.is_action_pressed("ui_cancel_action", false)
	if closing:
		console.set_open(false)
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey:
		var k := event as InputEventKey
		var kc: Key = k.keycode if k.keycode != KEY_NONE else k.physical_keycode
		if k.pressed and not k.echo and kc == KEY_F5 and console.is_window_mode():
			console.set_open(false)
			get_viewport().set_input_as_handled()
	elif event is InputEventJoypadButton and event.pressed:
		var jb := event as InputEventJoypadButton
		if jb.button_index == JOY_BUTTON_LEFT_SHOULDER or jb.button_index == JOY_BUTTON_RIGHT_SHOULDER:
			var idx: int = DebugConsole.CATEGORIES.find(_current)
			idx = posmod(idx + (1 if jb.button_index == JOY_BUTTON_RIGHT_SHOULDER else -1), DebugConsole.CATEGORIES.size())
			select_category(DebugConsole.CATEGORIES[idx])
			focus_first()
			get_viewport().set_input_as_handled()
