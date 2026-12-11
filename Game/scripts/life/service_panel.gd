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
## 背景の不透明度。3D の明るい背景の上でも文字が読めるよう、HUD の半透明パネル（約 0.6）より濃くする
const BG_ALPHA: float = 0.94
## フッター（合計金額・購入ボタンなど）に固定する末尾セクションの上限。これを超える場合は固定しない
const MAX_PINNED_SECTIONS: int = 6

var _vm: Dictionary = {}
var _body: VBoxContainer
var _title: Label
var _subtitle: Label
var _right: Label
var _scroll: ScrollContainer
var _footer: VBoxContainer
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
	add_theme_stylebox_override("panel", make_panel_style(BG_ALPHA))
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
	_scroll.follow_focus = true
	_scroll.custom_minimum_size = Vector2(0, 220)
	root.add_child(_scroll)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 8)
	_scroll.add_child(_body)
	# 合計金額・購入 / 実行ボタンなど「常に見えているべき」末尾セクションはスクロールの外に固定する
	_footer = VBoxContainer.new()
	_footer.add_theme_constant_override("separation", 8)
	root.add_child(_footer)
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
	# 見出し・固定フッター・案内行・余白で約 300px を使うので、残りをスクロール領域に充てる（小さい画面でも全体が画面内に収まる）
	_scroll.custom_minimum_size.y = clampf(vp.y - 380.0, 110.0, 380.0)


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
	for c in _footer.get_children():
		_footer.remove_child(c)
		c.queue_free()
	_buttons.clear()
	_title.text = str(_vm.get("title", ""))
	_right.text = str(_vm.get("right_text", ""))
	_subtitle.text = str(_vm.get("subtitle", ""))
	_subtitle.visible = _subtitle.text != ""
	var secs: Array = _vm.get("sections", []) as Array
	var pin_from: int = _pinned_start(secs)
	for i in range(secs.size()):
		_add_section(secs[i] as Dictionary, _footer if i >= pin_from else _body)


## 末尾の「合計・ボタン・補足テキスト」のまとまりの開始位置。全体が末尾だけ・長すぎる場合は固定しない（= secs.size()）
static func _pinned_start(secs: Array) -> int:
	var i: int = secs.size()
	while i > 0 and str((secs[i - 1] as Dictionary).get("kind", "text")) in ["buttons", "total", "text", "sep"]:
		i -= 1
	# 先頭が本文のセクション（グリッド / リスト / バー等）でなければ固定しない。ボタンが 1 つも無い末尾も固定しない
	var has_button: bool = false
	for j in range(i, secs.size()):
		if str((secs[j] as Dictionary).get("kind", "")) == "buttons":
			has_button = true
	if i == 0 or not has_button or secs.size() - i > MAX_PINNED_SECTIONS:
		return secs.size()
	# 先頭の区切り線は本文側に残す
	while i < secs.size() and str((secs[i] as Dictionary).get("kind", "")) == "sep":
		i += 1
	return i


static func make_panel_style(alpha: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.09, 0.13, alpha)
	sb.border_color = Color(0.45, 0.55, 0.72, 0.9)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(8)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 8
	return sb


## HUD の常駐パネル用（明るい空や壁の上でも文字が読めるよう、既定の約 0.6 より濃い 0.82）
static func make_hud_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.08, 0.12, 0.82)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(8)
	return sb


func _add_section(sec: Dictionary, into: Container) -> void:
	match str(sec.get("kind", "text")):
		"text":
			var l := _label(str(sec.get("text", "")), 14)
			if sec.has("color"):
				l.add_theme_color_override("font_color", sec["color"])
			into.add_child(l)
		"kv":
			for row in sec.get("rows", []) as Array:
				var h := HBoxContainer.new()
				var k := _label(str((row as Array)[0]), 14)
				k.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				h.add_child(k)
				h.add_child(_label(str((row as Array)[1]), 14, false))
				into.add_child(h)
		"bar":
			var h2 := HBoxContainer.new()
			var k2 := _label(str(sec.get("label", "")), 14)
			k2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			h2.add_child(k2)
			h2.add_child(_label(str(sec.get("text", "")), 14, false))
			into.add_child(h2)
			into.add_child(_bar(float(sec.get("value", 0.0)), sec.get("color", Color(0.4, 0.78, 0.52))))
		"sep":
			into.add_child(HSeparator.new())
		"total":
			var h3 := HBoxContainer.new()
			var k3 := _label(str(sec.get("label", "")), 16)
			k3.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			h3.add_child(k3)
			h3.add_child(_label(str(sec.get("value", "")), 24, false))
			into.add_child(h3)
		"grid":
			var g := GridContainer.new()
			g.columns = int(sec.get("columns", 3))
			g.add_theme_constant_override("h_separation", 6)
			g.add_theme_constant_override("v_separation", 6)
			into.add_child(g)
			for card in sec.get("cards", []) as Array:
				var cd: Dictionary = card as Dictionary
				var txt: String = str(cd.get("title", ""))
				if str(cd.get("line1", "")) != "":
					txt += "\n" + str(cd["line1"])
				if str(cd.get("line2", "")) != "":
					txt += "\n" + str(cd["line2"])
				var b: Button = _button(txt, str(cd.get("id", "")), cd.get("arg", null), bool(cd.get("dim", false)))
				b.custom_minimum_size = Vector2(0, 84)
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
				left.custom_minimum_size.x = 120.0
				if str(rd.get("sub", "")) != "":
					var sub := _label(str(rd["sub"]), 12)
					sub.add_theme_color_override("font_color", Color(0.65, 0.7, 0.78))
					left.add_child(sub)
				top.add_child(left)
				if str(rd.get("right", "")) != "":
					var rl := _label(str(rd["right"]), 14, false)
					rl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
					top.add_child(rl)
				if rd.has("button"):
					var bd: Dictionary = rd["button"] as Dictionary
					var rb: Button = _button(str(bd.get("label", "")), str(bd.get("id", "")), bd.get("arg", null), bool(bd.get("dim", false)))
					# 「－」「＋」のような短いラベルは小さく、それ以外は 110px。縦は行の高さに引き伸ばされないよう中央に寄せる
					var short: bool = str(bd.get("label", "")).length() <= 2
					rb.custom_minimum_size = Vector2(44 if short else 110, 32)
					rb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
					rb.size_flags_horizontal = Control.SIZE_SHRINK_END
					top.add_child(rb)
				box.add_child(top)
				if rd.has("bar"):
					box.add_child(_bar(float(rd["bar"]), rd.get("bar_color", Color(0.4, 0.78, 0.52))))
				into.add_child(box)
		"buttons":
			var hb := HBoxContainer.new()
			hb.add_theme_constant_override("separation", 6)
			into.add_child(hb)
			for bd in sec.get("buttons", []) as Array:
				var bdd: Dictionary = bd as Dictionary
				var bb: Button = _button(str(bdd.get("label", "")), str(bdd.get("id", "")), bdd.get("arg", null), bool(bdd.get("dim", false)))
				bb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				bb.custom_minimum_size = Vector2(0, 36)
				hb.add_child(bb)


## wrap=true は「横幅いっぱいに広がる本文」用。値・金額のような幅を取らないラベルは wrap=false にする
## （折り返しありのラベルは HBox 内で最小幅がほぼ 0 になり、1 文字ずつ縦に折り返してしまう）
func _label(text: String, size: int, wrap: bool = true) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = 60.0
	else:
		l.autowrap_mode = TextServer.AUTOWRAP_OFF
		l.size_flags_horizontal = Control.SIZE_SHRINK_END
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
	# 長い文言でボタン（とパネル全体）が横に伸びて画面外へはみ出さないよう、ボタン内で折り返す
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.clip_text = true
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
