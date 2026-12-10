class_name DamageHud
extends CanvasLayer
## Phase 9-E の HUD 追加分（DrivingHud のシーンは変えず、RootControl に部品を追加する）。
## - 状態ゲージ（左上、時計・所持金の下）：人体 HP（数値・ゲージ・負傷段階・段階色。徒歩中・運転中とも常時、HP 0 でも表示）と
##   車両総合状態（運転中のみ。部位別損傷から VehicleConditionSummary で導出）＋個別警告（パンク・重大部位故障・灯火・走行不能）
## - F3（デバッグ HUD 表示中）：部位損傷・事故ログ・交通 AI の詳細
## - F5：開発用デバッグパネル（AI 切替・交通量・HP・車両損傷・パンク・灯火・車線表示）。
##   開いている間はモーダル UI（マウスカーソル表示・見回し / 運転 / 徒歩入力を停止）。F5 / Esc / B / 閉じるで閉じる。
##   ゲーム世界は止めない（従来どおり）。ここの回復・修理は開発用で、通常プレイの回復手段ではない（R とも別）

const TIRE_KEYS: Array[String] = ["TIRE_FL", "TIRE_FR", "TIRE_RL", "TIRE_RR"]
const TRAFFIC_PRESETS: Array[Vector2i] = [Vector2i(0, 0), Vector2i(4, 6), Vector2i(8, 12), Vector2i(16, 24)]
const DAMAGE_PARTS: Array[String] = ["engine", "drivetrain", "steering", "suspension", "brakes", "body"]

signal debug_panel_toggled(visible_state: bool)

const VITALS_TOP_PX: float = 136.0
const VITALS_WIDTH_PX: float = 314.0

var coordinator: DamageTrafficCoordinator
var driving_hud: Node
var vitals_panel: PanelContainer
var hp_bar: ProgressBar
var hp_value_label: Label
var hp_title_label: Label
var vehicle_box: VBoxContainer
var vehicle_bar: ProgressBar
var vehicle_value_label: Label
var vehicle_title_label: Label
var warning_label: Label
var detail_label: Label
var debug_panel: PanelContainer
var _debug_buttons: VBoxContainer
var _refresh_timer: float = 0.0
var _preset_index: int = 2
var _part_index: int = 0
var _tire_index: int = 0
var _lamp_index: int = 0


func bind(p_coordinator: DamageTrafficCoordinator, p_hud: Node) -> void:
	coordinator = p_coordinator
	driving_hud = p_hud
	name = "DamageHud"
	layer = 6
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_vitals_panel()
	detail_label = Label.new()
	detail_label.name = "DamageDetail"
	detail_label.anchor_left = 1.0
	detail_label.anchor_right = 1.0
	detail_label.offset_left = -470
	detail_label.offset_right = -12
	detail_label.offset_top = 300
	detail_label.add_theme_font_size_override("font_size", 12)
	detail_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	detail_label.add_theme_constant_override("outline_size", 4)
	detail_label.visible = false
	add_child(detail_label)
	_build_debug_panel()


## 状態ゲージ。DrivingHud の RootControl に置き、ポーズ・設定画面より下に描く（FacilityHud と同じ方式）
func _build_vitals_panel() -> void:
	vitals_panel = PanelContainer.new()
	vitals_panel.name = "VitalsPanel"
	vitals_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vitals_panel.position = Vector2(16, VITALS_TOP_PX)
	vitals_panel.custom_minimum_size = Vector2(VITALS_WIDTH_PX, 0)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 2)
	vitals_panel.add_child(vb)
	var hp_row: Array = _gauge_rows(vb, "HUD_HP_TITLE")
	hp_title_label = hp_row[0]
	hp_value_label = hp_row[1]
	hp_bar = hp_row[2]
	vehicle_box = VBoxContainer.new()
	vehicle_box.add_theme_constant_override("separation", 2)
	vb.add_child(vehicle_box)
	var v_row: Array = _gauge_rows(vehicle_box, "HUD_VEHICLE_TITLE")
	vehicle_title_label = v_row[0]
	vehicle_value_label = v_row[1]
	vehicle_bar = v_row[2]
	warning_label = Label.new()
	warning_label.name = "VehicleWarnings"
	warning_label.add_theme_font_size_override("font_size", 13)
	warning_label.add_theme_color_override("font_color", Color(1.0, 0.62, 0.45))
	warning_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vehicle_box.add_child(warning_label)
	var root: Control = driving_hud.get_node_or_null("RootControl") as Control if driving_hud != null else null
	if root != null:
		root.add_child(vitals_panel)
		var pause_overlay: Node = root.get_node_or_null("PauseOverlay")
		if pause_overlay != null:
			root.move_child(vitals_panel, pause_overlay.get_index())
	else:
		add_child(vitals_panel)
	refresh_vitals()


func _gauge_rows(parent: Container, title_key: String) -> Array:
	var head := HBoxContainer.new()
	parent.add_child(head)
	var title := Label.new()
	title.text = tr(title_key)
	title.add_theme_font_size_override("font_size", 13)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var value := Label.new()
	value.add_theme_font_size_override("font_size", 13)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head.add_child(value)
	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 100.0
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 9)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.25, 0.27, 0.30, 0.9)
	bg.set_corner_radius_all(4)
	bar.add_theme_stylebox_override("background", bg)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.4, 0.78, 0.52)
	fill.set_corner_radius_all(4)
	bar.add_theme_stylebox_override("fill", fill)
	parent.add_child(bar)
	return [title, value, bar]


static func _set_bar_color(bar: ProgressBar, col: Color) -> void:
	var sb: StyleBoxFlat = bar.get_theme_stylebox("fill") as StyleBoxFlat
	if sb != null:
		sb.bg_color = col


## ゲージ・数値・段階・警告を現在値で更新する（正本は PlayerHealthSystem と VehicleDamageState）
func refresh_vitals() -> void:
	if vitals_panel == null or coordinator == null:
		return
	hp_title_label.text = tr("HUD_HP_TITLE")
	vehicle_title_label.text = tr("HUD_VEHICLE_TITLE")
	var hs: PlayerHealthSystem = coordinator.health
	var hp: int = hs.get_hp() if hs != null else HumanHealth.MAX_HP
	var stage: int = HumanHealth.stage_for_hp(hp)
	hp_bar.value = hp
	hp_value_label.text = tr("HUD_HP_VALUE_FORMAT") % [hp, HumanHealth.MAX_HP, tr(HumanHealth.stage_label_key(stage))]
	var hp_col: Color = VehicleConditionSummary.injury_color(stage)
	_set_bar_color(hp_bar, hp_col)
	hp_value_label.add_theme_color_override("font_color", hp_col.lightened(0.25))
	var driving: bool = not coordinator._is_on_foot()
	vehicle_box.visible = driving
	if driving:
		var st: VehicleDamageState = coordinator.owned_damage.state if coordinator.owned_damage != null else null
		var sm: Dictionary = VehicleConditionSummary.compute(st)
		var pct: float = float(sm["percent"])
		var grade: int = int(sm["grade"])
		vehicle_bar.value = pct
		vehicle_value_label.text = tr("HUD_VEHICLE_VALUE_FORMAT") % [int(round(pct)), tr(VehicleConditionSummary.grade_label_key(grade))]
		var vcol: Color = VehicleConditionSummary.grade_color(grade)
		_set_bar_color(vehicle_bar, vcol)
		vehicle_value_label.add_theme_color_override("font_color", vcol.lightened(0.25))
		var parts: Array[String] = []
		for w in sm["warnings"]:
			parts.append(_warning_text(w))
		warning_label.text = " / ".join(parts)
		warning_label.visible = not parts.is_empty()


func _warning_text(w: Dictionary) -> String:
	var key: String = str(w["key"])
	var arg: Variant = w["arg"]
	if arg is String and str(arg) != "":
		return "(!) " + tr(key) % tr(str(arg))
	if arg is int:
		return "(!) " + tr(key) % int(arg)
	return "(!) " + tr(key)


## テスト用: 表示中の値
func get_vitals_snapshot() -> Dictionary:
	return {
		"hp_bar": hp_bar.value, "hp_text": hp_value_label.text, "hp_color": (hp_bar.get_theme_stylebox("fill") as StyleBoxFlat).bg_color,
		"vehicle_visible": vehicle_box.is_visible_in_tree(), "vehicle_bar": vehicle_bar.value, "vehicle_text": vehicle_value_label.text,
		"warnings": warning_label.text if warning_label.visible else "", "panel_visible": vitals_panel.is_visible_in_tree(),
	}


func _build_debug_panel() -> void:
	debug_panel = PanelContainer.new()
	debug_panel.name = "DamageTrafficDebugPanel"
	# 画面中央（状態ゲージ・操作案内・メーターと重ならない）
	debug_panel.anchor_left = 0.5
	debug_panel.anchor_right = 0.5
	debug_panel.anchor_top = 0.5
	debug_panel.anchor_bottom = 0.5
	debug_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	debug_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	debug_panel.visible = false
	debug_panel.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(debug_panel)
	_debug_buttons = VBoxContainer.new()
	debug_panel.add_child(_debug_buttons)
	var title := Label.new()
	title.text = tr("DEBUG_DT_TITLE")
	_debug_buttons.add_child(title)
	var close_hint := InputPromptRow.new(["ui_cancel_action"] as Array[String], "PROMPT_CLOSE", 18.0, 12)
	close_hint.name = "CloseHint"
	_debug_buttons.add_child(close_hint)
	_add_button("DEBUG_DT_AI_TOGGLE", func(): coordinator.debug_toggle_ai())
	_add_button("DEBUG_DT_TRAFFIC_CYCLE", _cycle_traffic)
	_add_button("DEBUG_DT_HP_MINUS", func(): coordinator.debug_damage_player(20))
	_add_button("DEBUG_DT_HP_SEVERE", func(): coordinator.health.debug_set_hp(20))
	_add_button("DEBUG_DT_HP_ZERO", func(): coordinator.health.debug_set_hp(0))
	_add_button("DEBUG_DT_HEAL", func(): coordinator.debug_heal_player())
	_add_button("DEBUG_DT_PART_DAMAGE", _damage_next_part)
	_add_button("DEBUG_DT_PUNCTURE", _puncture_next)
	_add_button("DEBUG_DT_BREAK_LAMP", _break_next_lamp)
	_add_button("DEBUG_DT_REPAIR", func(): coordinator.debug_repair_owned())
	_add_button("DEBUG_DT_LANES", func(): coordinator.toggle_lane_overlay())
	_add_button("DEBUG_DT_CLOSE", func(): set_debug_panel_visible(false))


func _add_button(key: String, cb: Callable) -> void:
	var b := Button.new()
	b.text = tr(key)
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.pressed.connect(cb)
	_debug_buttons.add_child(b)


## 開閉は world 側へ通知し、InputModeManager のモーダル UI（カーソル表示・入力遮断）に入れる
func set_debug_panel_visible(v: bool) -> void:
	if debug_panel.visible == v:
		return
	debug_panel.visible = v
	if v:
		for c in _debug_buttons.get_children():
			if c is Button:
				(c as Button).grab_focus()
				break
	else:
		var f: Control = get_viewport().gui_get_focus_owner() if get_viewport() != null else null
		if f != null and debug_panel.is_ancestor_of(f):
			f.release_focus()
	debug_panel_toggled.emit(v)


func is_debug_panel_visible() -> bool:
	return debug_panel != null and debug_panel.visible


func _cycle_traffic() -> void:
	_preset_index = (_preset_index + 1) % TRAFFIC_PRESETS.size()
	var p: Vector2i = TRAFFIC_PRESETS[_preset_index]
	coordinator.debug_set_traffic_counts(p.x, p.y)
	_notice(tr("DEBUG_DT_TRAFFIC_SET") % [p.x, p.y])


func _damage_next_part() -> void:
	var part: String = DAMAGE_PARTS[_part_index % DAMAGE_PARTS.size()]
	_part_index += 1
	coordinator.debug_damage_owned(part, 40.0)
	_notice("%s -40" % part)


func _puncture_next() -> void:
	coordinator.debug_puncture_owned(_tire_index % 4)
	_tire_index += 1


func _break_next_lamp() -> void:
	var keys: Array[String] = coordinator.owned_damage.state.get_lamp_keys() if coordinator.owned_damage != null else []
	if keys.is_empty():
		return
	coordinator.debug_break_owned_lamp(keys[_lamp_index % keys.size()])
	_lamp_index += 1


func _notice(text: String) -> void:
	if driving_hud != null and driving_hud.has_method("show_notice"):
		driving_hud.call("show_notice", text, false)


## パネル表示中は Esc / B（ui_cancel 系）とポーズキーで閉じる（ポーズメニューを開かない）。
## GUI より先に受けるため _input で処理する（ボタン決定の A / Enter は GUI へ通す）
func _input(event: InputEvent) -> void:
	if debug_panel == null or not debug_panel.visible:
		return
	if event.is_action_pressed("ui_cancel", false) or event.is_action_pressed("ui_cancel_action", false) or event.is_action_pressed("game_pause", false):
		set_debug_panel_visible(false)
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo:
			var kc: Key = k.keycode if k.keycode != KEY_NONE else k.physical_keycode
			if kc == KEY_F5 and not get_tree().paused:
				if not debug_panel.visible and coordinator != null and coordinator.world != null and coordinator.world.has_method("can_open_debug_panel") and not bool(coordinator.world.call("can_open_debug_panel")):
					return
				set_debug_panel_visible(not debug_panel.visible)
				get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	_refresh_timer -= delta
	if _refresh_timer > 0.0 or coordinator == null:
		return
	_refresh_timer = 0.25
	refresh_vitals()
	var show_detail: bool = driving_hud != null and driving_hud.has_method("is_debug_hud_visible") and bool(driving_hud.call("is_debug_hud_visible"))
	detail_label.visible = show_detail
	if show_detail:
		detail_label.text = build_detail_text()


func build_detail_text() -> String:
	var d: Dictionary = coordinator.get_debug_state()
	var out: Array[String] = []
	out.append("[9-E] HP %d %s  restrict=%d" % [int(d["player_hp"]), String(d["player_stage"]), int(d["restriction"])])
	if coordinator.owned_damage != null:
		var sm: Dictionary = coordinator.owned_damage.state.get_summary()
		var ps: Array[String] = []
		for k in DAMAGE_PARTS:
			ps.append("%s:%d" % [k.substr(0, 4), int(sm.get(k, 100.0))])
		out.append("car " + " ".join(ps))
		out.append("tires " + str(sm.get("tires", [])) + " flat " + str(sm.get("tire_punctured", [])))
		out.append("lamps_broken " + str(coordinator.owned_damage.state.get_broken_lamps().keys()))
	var tr_d: Dictionary = d["traffic"]
	out.append("traffic %d/%d ai=%s  ped %d/%d  parked %d  ai %.2fms" % [int(tr_d["count"]), int(tr_d["target"]), str(tr_d["ai_enabled"]),
		int(d["pedestrians"]["count"]), int(d["pedestrians"]["target"]), int(d["parked"]["count"]), float(tr_d["ai_usec_avg"]) / 1000.0])
	out.append("junctions " + str(tr_d["intersections"]["occupied"]))
	var shown: int = 0
	for v in tr_d["vehicles"]:
		if shown >= 6:
			break
		shown += 1
		out.append("%s %s %s %.0fkm/h gap %.1f" % [v["id"], v["state"], v["lane"], float(v["speed_kmh"]), float(v["leader_gap_m"])])
	var log: Array = coordinator.accidents.get_event_log()
	for i in range(maxi(log.size() - 4, 0), log.size()):
		var e: Dictionary = log[i]
		out.append("acc %s %s v=%.1f %s" % [e.get("kind", ""), e.get("severity_label", ""), float(e.get("closing_speed_mps", 0.0)), str(e.get("involved", []))])
	return "\n".join(out)
