class_name DamageHud
extends CanvasLayer
## Phase 9-E の HUD 追加分（DrivingHud のシーンは変えず、別レイヤーで重ねる）。
## - 状態行：HP と負傷段階、車両警告（損傷・パンク位置・灯火故障・走行不能）。異常がないときは出さない
## - F3（デバッグ HUD 表示中）：部位損傷・事故ログ・交通 AI の詳細
## - F5：開発用デバッグパネル（AI 切替・交通量・HP・車両損傷・パンク・灯火・車線表示）。
##   ここの回復・修理は開発用で、通常プレイの回復手段ではない（R とも別）

const TIRE_KEYS: Array[String] = ["TIRE_FL", "TIRE_FR", "TIRE_RL", "TIRE_RR"]
const TRAFFIC_PRESETS: Array[Vector2i] = [Vector2i(0, 0), Vector2i(4, 6), Vector2i(8, 12), Vector2i(16, 24)]
const DAMAGE_PARTS: Array[String] = ["engine", "drivetrain", "steering", "suspension", "brakes", "body"]

var coordinator: DamageTrafficCoordinator
var driving_hud: Node
var status_label: Label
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
	status_label = Label.new()
	status_label.name = "DamageStatus"
	status_label.position = Vector2(16, 168)
	status_label.add_theme_font_size_override("font_size", 18)
	status_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	status_label.add_theme_constant_override("outline_size", 5)
	status_label.visible = false
	add_child(status_label)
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


func _build_debug_panel() -> void:
	debug_panel = PanelContainer.new()
	debug_panel.name = "DamageTrafficDebugPanel"
	debug_panel.position = Vector2(16, 220)
	debug_panel.visible = false
	add_child(debug_panel)
	_debug_buttons = VBoxContainer.new()
	debug_panel.add_child(_debug_buttons)
	var title := Label.new()
	title.text = tr("DEBUG_DT_TITLE")
	_debug_buttons.add_child(title)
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
	b.pressed.connect(cb)
	_debug_buttons.add_child(b)


func set_debug_panel_visible(v: bool) -> void:
	debug_panel.visible = v
	if v and _debug_buttons.get_child_count() > 1:
		(_debug_buttons.get_child(1) as Control).grab_focus()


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


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo:
			var kc: Key = k.keycode if k.keycode != KEY_NONE else k.physical_keycode
			if kc == KEY_F5 and not get_tree().paused:
				set_debug_panel_visible(not debug_panel.visible)
				get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	_refresh_timer -= delta
	if _refresh_timer > 0.0 or coordinator == null:
		return
	_refresh_timer = 0.25
	status_label.text = build_status_text()
	status_label.visible = status_label.text != ""
	var show_detail: bool = driving_hud != null and driving_hud.has_method("is_debug_hud_visible") and bool(driving_hud.call("is_debug_hud_visible"))
	detail_label.visible = show_detail
	if show_detail:
		detail_label.text = build_detail_text()


## 異常があるときだけ 1〜2 行で出す（健康・無損傷なら空文字）。
func build_status_text() -> String:
	var lines: Array[String] = []
	var hs: PlayerHealthSystem = coordinator.health
	if hs != null and hs.get_hp() < HumanHealth.MAX_HP:
		lines.append("%s  %s" % [tr("HUD_HEALTH") % hs.get_hp(), tr(HumanHealth.stage_label_key(hs.get_stage()))])
	var dc: VehicleDamageController = coordinator.owned_damage
	if dc != null and dc.state != null and dc.state.has_any_damage():
		var st: VehicleDamageState = dc.state
		var parts: Array[String] = []
		var worst: float = 100.0
		for part in DAMAGE_PARTS:
			worst = minf(worst, st.get_part_health(part))
		parts.append(tr("HUD_VEHICLE_DAMAGE") % int(round(100.0 - worst)))
		if not st.is_engine_operable():
			parts.append(tr("HUD_VEHICLE_WARN_ENGINE"))
		var flats: Array[String] = []
		for i in st.get_punctured_tires():
			flats.append(tr(TIRE_KEYS[i]))
		if not flats.is_empty():
			parts.append(tr("HUD_VEHICLE_WARN_PUNCTURE") % ", ".join(flats))
		var broken: int = st.get_broken_lamps().size()
		if broken > 0:
			parts.append(tr("HUD_VEHICLE_WARN_LIGHTS") % broken)
		if not st.is_drivable():
			parts.append(tr("HUD_VEHICLE_WARN_UNDRIVABLE"))
		lines.append("  ".join(parts))
	return "\n".join(lines)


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
