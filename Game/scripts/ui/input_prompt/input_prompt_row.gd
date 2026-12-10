class_name InputPromptRow
extends HBoxContainer
## 共通の操作案内部品：[ボタン/キーの形] + 説明文（Phase 9-E 実機フィードバック補修）。
## 現在のデバイス（InputDeviceTracker）に合わせて自動で描き直す。日英は説明文の翻訳キーで切り替わる。
## actions: InputMap のアクション名（または InputPromptDb の疑似アクション）。複数なら並べて表示。

var actions: Array[String] = []
var text_key: String = ""
var text_args: Array = []
var raw_text: String = ""
var glyph_height: float = 22.0
var font_size: int = 14
## 現在のデバイスに割り当てがない操作なら行ごと隠す（例: パッドの道路復帰）
var hide_when_unbound: bool = false
var label: Label
var _glyph_box: HBoxContainer
var _device: String = ""


func _init(p_actions: Array[String] = [], p_text_key: String = "", p_glyph_height: float = 22.0, p_font_size: int = 14) -> void:
	actions = p_actions
	text_key = p_text_key
	glyph_height = p_glyph_height
	font_size = p_font_size
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 6)
	_glyph_box = HBoxContainer.new()
	_glyph_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glyph_box.add_theme_constant_override("separation", 3)
	add_child(_glyph_box)
	label = Label.new()
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	label.add_theme_constant_override("outline_size", 3)
	add_child(label)


func _ready() -> void:
	refresh()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and label != null:
		_refresh_text()


func _process(_delta: float) -> void:
	# デバイスが変わったときだけ描き直す（トラッカーはシーンごとに作られるため static で参照）
	var dev: String = InputDeviceTracker.current_device()
	if dev != _device:
		refresh()


func set_prompt(p_actions: Array[String], p_text_key: String, p_args: Array = []) -> void:
	actions = p_actions
	text_key = p_text_key
	text_args = p_args
	raw_text = ""
	refresh()


## 翻訳済みの文字列をそのまま出す（施設名などを含む場合）
func set_prompt_text(p_actions: Array[String], text: String) -> void:
	actions = p_actions
	text_key = ""
	raw_text = text
	refresh()


func refresh() -> void:
	_device = InputDeviceTracker.current_device()
	for c in _glyph_box.get_children():
		_glyph_box.remove_child(c)
		c.queue_free()
	var seen: Array[String] = []
	for a in actions:
		var g: Dictionary = InputPromptDb.glyph_for(a, _device)
		if g.is_empty():
			continue
		var sig: String = "%s|%s|%s" % [g["kind"], g["label"], g["dir"]]
		if sig in seen:
			continue
		seen.append(sig)
		_glyph_box.add_child(InputGlyph.new(g, glyph_height))
	_glyph_box.visible = not seen.is_empty()
	if hide_when_unbound:
		visible = not seen.is_empty()
	_refresh_text()


func _refresh_text() -> void:
	if raw_text != "" or text_key == "":
		label.text = raw_text
	elif text_args.is_empty():
		label.text = tr(text_key)
	else:
		label.text = tr(text_key) % text_args
	label.visible = label.text != ""


func get_device() -> String:
	return _device


func get_glyphs() -> Array[InputGlyph]:
	var out: Array[InputGlyph] = []
	for c in _glyph_box.get_children():
		if c is InputGlyph and not c.is_queued_for_deletion():
			out.append(c)
	return out


func get_text() -> String:
	return label.text
