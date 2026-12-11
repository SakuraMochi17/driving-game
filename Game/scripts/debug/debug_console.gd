class_name DebugConsole
extends Node
## 統一デバッグコンソール（Phase 9-F 追加要望）。F5 だけで開閉し、旧 F3〜F12 のデバッグ機能と 9-F のテスト機能を
## カテゴリ別のボタン・チェックボックス・スライダーに集約する。
## - ホスト: 独立 OS ウィンドウ（別モニターへ移動可）。使えない環境（ヘッドレス・サブウィンドウ非対応）ではゲーム内パネルへフォールバック。
## - 入力: ゲーム内パネルは従来の F5 と同じモーダル UI（運転・徒歩・見回しを遮断）。独立ウィンドウは「デバッグウィンドウに
##   フォーカスがある間」だけゲーム入力を遮断し、ゲーム側をクリックすると通常操作へ戻る（進行は止めない）。
## - 一時停止: コンソールの「ゲーム一時停止」で SceneTree を止める（ポーズメニューは出さない）。ポーズ中もコンソールは操作できる。
## - 正式配布: is_enabled() が false なら生成も F5 受付もしない（export の release テンプレートでは false）。
##   `--no-debug-console` でも無効化できる。デバッグ機能のコードは scripts/debug/ と各システムの register_debug() に限る。

signal open_changed(is_open: bool)
signal capture_changed(is_capturing: bool)
signal log_added(text: String)

const CATEGORIES: Array[String] = ["vehicle", "player", "life", "time_economy", "traffic", "visual", "perf", "facility"]
const WINDOW_SIZE := Vector2i(500, 680)
const LOG_MAX: int = 40

var world: Node
var hud_overlay: Node
var view: DebugConsoleView
var host_mode: String = "ingame"   # "window" / "ingame"（開くたびに決める）
var always_on_top: bool = true
## true にすると独立ウィンドウを使わずゲーム内パネルにする（テスト・サブウィンドウ不具合時の逃げ道）
var force_in_game: bool = false

var _items: Dictionary = {}        # category -> Array[Dictionary]
var _open: bool = false
var _capturing: bool = false
var _window: Window
var _logs: Array[String] = []
var _debug_paused: bool = false
var _main_has_focus: bool = true


static func is_enabled() -> bool:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if "--no-debug-console" in args:
		return false
	return OS.has_feature("debug") or OS.has_feature("editor") or "--debug-console" in args


func setup(p_world: Node, p_hud_overlay: Node) -> void:
	name = "DebugConsole"
	process_mode = Node.PROCESS_MODE_ALWAYS
	world = p_world
	hud_overlay = p_hud_overlay
	for c in CATEGORIES:
		_items[c] = []
	view = DebugConsoleView.new()
	view.name = "DebugConsoleView"
	view.build(self)
	view.visible = false
	add_child(view) # 閉じている間もツリー内に置く（終了時のリーク防止）。開くとホストへ移す
	var root: Window = get_tree().root
	if not root.focus_entered.is_connected(_on_main_focus_in):
		root.focus_entered.connect(_on_main_focus_in)


## ---- 項目登録（各システムが register_debug() から呼ぶ）----
## item: {"type": "button"/"toggle"/"slider"/"info"/"section", "label": 翻訳キーまたは文字列, ...}
##  button: call(Callable)   toggle: get(Callable->bool), set(Callable(bool))
##  slider: min, max, step, get(->float), set(Callable(float)), fmt(省略可 "%.0f")   info: text(Callable->String)
func add_item(category: String, item: Dictionary) -> void:
	if not _items.has(category):
		_items[category] = []
	(_items[category] as Array).append(item)
	if view != null:
		view.rebuild()


func add_items(category: String, items: Array) -> void:
	if not _items.has(category):
		_items[category] = []
	for it in items:
		(_items[category] as Array).append(it)
	if view != null:
		view.rebuild()


func get_items(category: String) -> Array:
	return (_items.get(category, []) as Array).duplicate()


func get_item_count() -> int:
	var n: int = 0
	for c in _items.keys():
		n += (_items[c] as Array).size()
	return n


func log_message(text: String) -> void:
	_logs.append(text)
	while _logs.size() > LOG_MAX:
		_logs.remove_at(0)
	log_added.emit(text)


func get_logs() -> Array[String]:
	return _logs.duplicate()


func get_last_log() -> String:
	return _logs[_logs.size() - 1] if not _logs.is_empty() else ""


## ---- 開閉 ----
func is_open() -> bool:
	return _open


## ゲーム入力を止めているか（WorldManager のモーダル判定が参照する）
func is_input_capturing() -> bool:
	return _open and _capturing


func is_window_mode() -> bool:
	return _open and host_mode == "window"


## main_window_mode / screen_count は判定ロジックのテスト用（-1 なら実環境の値を使う）
func _choose_host_mode(main_window_mode: int = -1, screen_count: int = -1) -> String:
	if force_in_game or DisplayServer.get_name() == "headless":
		return "ingame"
	if not DisplayServer.has_feature(DisplayServer.FEATURE_SUBWINDOWS):
		return "ingame"
	var wm: int = main_window_mode if main_window_mode >= 0 else int(DisplayServer.window_get_mode())
	var screens: int = screen_count if screen_count >= 0 else DisplayServer.get_screen_count()
	# 排他的フルスクリーンでは別ウィンドウが隠れる・フォーカスできないため、ゲーム内パネルを使う。
	# フルスクリーン（非排他）でも画面が 1 枚だけなら同様（別モニターがあれば独立ウィンドウを使える）
	if wm == int(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN):
		return "ingame"
	if wm == int(DisplayServer.WINDOW_MODE_FULLSCREEN) and screens < 2:
		return "ingame"
	return "window"


func set_open(value: bool) -> void:
	if value == _open:
		return
	if value:
		if not is_enabled():
			return
		if get_tree().paused and not _debug_paused:
			return # ポーズメニュー表示中は開かない（従来の F5 と同じ）
		if world != null and world.has_method("can_open_debug_panel") and not bool(world.call("can_open_debug_panel")):
			return
		host_mode = _choose_host_mode()
		if host_mode == "window" and not _open_window():
			host_mode = "ingame"
		if host_mode == "ingame":
			_open_ingame()
		_open = true
		_set_capturing(true)
		view.refresh()
		log_message("[OK] Debug console opened (%s)" % host_mode)
	else:
		_open = false
		_close_hosts()
		# コンソールを閉じたあとにゲームが止まったままにならないよう、デバッグ一時停止は必ず解除する
		if _debug_paused:
			set_debug_paused(false)
		_set_capturing(false)
	open_changed.emit(_open)


func toggle() -> void:
	set_open(not _open)


func _set_capturing(v: bool) -> void:
	if _capturing == v:
		return
	_capturing = v
	if v:
		_release_game_actions()
	capture_changed.emit(_capturing)


## ゲーム側で押されたままの操作（アクセル・ブレーキ・歩行・ボタン）を離す。別ウィンドウへフォーカスが移ると
## 離したイベントがゲーム側へ届かず、戻ったときに押しっぱなしとして残る恐れがあるため
func _release_game_actions() -> void:
	for a in InputMap.get_actions():
		if Input.is_action_pressed(a):
			Input.action_release(a)


func _open_ingame() -> void:
	if hud_overlay == null or not ("debug_panel" in hud_overlay):
		return
	var panel: Control = hud_overlay.get("debug_panel") as Control
	_reparent_view(panel)
	panel.visible = true
	view.focus_first()


func _open_window() -> bool:
	if _window == null:
		_window = Window.new()
		_window.name = "DebugConsoleWindow"
		_window.title = "Driving Game — Debug Console"
		_window.size = WINDOW_SIZE
		_window.min_size = Vector2i(420, 480)
		_window.force_native = true
		_window.wrap_controls = false
		_window.transient = false
		_window.exclusive = false
		_window.process_mode = Node.PROCESS_MODE_ALWAYS
		_window.close_requested.connect(func() -> void: set_open(false))
		_window.focus_entered.connect(_on_window_focus_in)
		add_child(_window)
		var main_pos: Vector2i = DisplayServer.window_get_position()
		var main_size: Vector2i = DisplayServer.window_get_size()
		var screen_rect: Rect2i = DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen())
		var x: int = main_pos.x + main_size.x + 8
		if x + WINDOW_SIZE.x > screen_rect.position.x + screen_rect.size.x:
			x = maxi(main_pos.x + main_size.x - WINDOW_SIZE.x - 16, screen_rect.position.x)
		_window.position = Vector2i(x, maxi(main_pos.y, screen_rect.position.y))
	_window.always_on_top = always_on_top
	_reparent_view(_window)
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_window.visible = true
	# サブウィンドウが埋め込みになった（ネイティブ不可）場合はゲーム内扱いに切り替える
	if _window.is_embedded():
		_window.visible = false
		return false
	_main_has_focus = false
	return true


func _reparent_view(new_parent: Node) -> void:
	view.visible = true
	if view.get_parent() == new_parent:
		return
	if view.get_parent() != null:
		view.get_parent().remove_child(view)
	new_parent.add_child(view)


func _close_hosts() -> void:
	if view != null:
		view.visible = false
	if _window != null:
		_window.visible = false
	if hud_overlay != null and ("debug_panel" in hud_overlay):
		var panel: Control = hud_overlay.get("debug_panel") as Control
		if panel != null:
			var f: Control = panel.get_viewport().gui_get_focus_owner() if panel.get_viewport() != null else null
			if f != null and panel.is_ancestor_of(f):
				f.release_focus()
			panel.visible = false


func _on_window_focus_in() -> void:
	if _open and host_mode == "window":
		_main_has_focus = false
		_set_capturing(true)


func _on_main_focus_in() -> void:
	# ゲーム側に戻ったら通常操作へ（独立ウィンドウは開いたまま・ゲーム進行は止めない）
	if _open and host_mode == "window":
		_main_has_focus = true
		_set_capturing(false)


## ---- 一時停止（ポーズメニューとは別。コンソールだけが解除できる）----
func is_debug_paused() -> bool:
	return _debug_paused


func set_debug_paused(v: bool) -> void:
	if v == _debug_paused:
		return
	if v and get_tree().paused:
		return # すでにポーズメニューで止まっている
	_debug_paused = v
	get_tree().paused = v
	log_message("[OK] Game %s" % ("paused" if v else "resumed"))
	if world != null and world.has_method("_sync_vehicle_input_block"):
		world.call("_sync_vehicle_input_block")


## ポーズメニューなど外部要因で止まった/再開したときに状態を合わせる
func notify_external_pause_changed() -> void:
	if _debug_paused and not get_tree().paused:
		_debug_paused = false


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not is_enabled():
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	var kc: Key = k.keycode if k.keycode != KEY_NONE else k.physical_keycode
	if kc == KEY_F5:
		toggle()
		get_viewport().set_input_as_handled()
