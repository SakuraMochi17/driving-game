class_name DebugConsoleItems
extends RefCounted
## 既存のデバッグ機能（旧 F3/F4/F6〜F12 と F5 パネル）をデバッグコンソールの項目として登録する。
## 9-F で追加した各システムの項目は、それぞれのクラスの register_debug() から DebugConsole.add_item() で登録する。

const TRAFFIC_PRESETS: Array[Vector2i] = [Vector2i(0, 0), Vector2i(4, 6), Vector2i(8, 12), Vector2i(16, 24)]
const DAMAGE_PARTS: Array[String] = ["engine", "drivetrain", "steering", "suspension", "brakes", "body"]


static func register_core(console: DebugConsole, world: Node) -> void:
	var dt: DamageTrafficCoordinator = world.call("get_damage_traffic") as DamageTrafficCoordinator
	_vehicle(console, world, dt)
	_player(console, world, dt)
	_time_economy(console, world)
	_traffic(console, world, dt)
	_visual(console, world, dt)
	_perf(console, world, dt)
	_facility(console, world)


static func _fuel(world: Node) -> FuelSystem:
	var v: PlayableVehicle = world.get("vehicle") as PlayableVehicle
	return v.get_fuel_system() if v != null else null


static func _vehicle(console: DebugConsole, world: Node, dt: DamageTrafficCoordinator) -> void:
	var idx := {"part": 0, "tire": 0, "lamp": 0}
	console.add_items("vehicle", [
		{"type": "section", "label": "DBG_SEC_FUEL"},
		{"type": "slider", "label": "DBG_FUEL_LEVEL", "min": 0.0, "max": 40.0, "step": 0.5, "fmt": "%.1f L",
			"max_get": func() -> float: return _fuel(world).get_tank_capacity_l() if _fuel(world) != null else 40.0,
			"get": func() -> float: return _fuel(world).get_fuel_l() if _fuel(world) != null else 0.0,
			"set": func(v: float) -> void:
				if _fuel(world) != null: _fuel(world).set_fuel_l(v)},
		{"type": "button", "label": "DBG_FUEL_EMPTY", "call": func() -> void: world.call("dev_set_fuel_empty")},
		{"type": "button", "label": "DBG_FUEL_5L", "call": func() -> void: world.call("dev_set_low_fuel")},
		{"type": "button", "label": "DBG_FUEL_PLUS10", "call": func() -> void: world.call("dev_emergency_refill")},
		{"type": "button", "label": "DBG_FUEL_FULL", "call": func() -> void:
			if _fuel(world) != null: _fuel(world).set_fuel_l(_fuel(world).get_tank_capacity_l())},
		{"type": "button", "label": func() -> String: return TranslationServer.translate("DBG_FUEL_RATE") % int(roundf(_fuel(world).get_consumption_multiplier() if _fuel(world) != null else 1.0)),
			"call": func() -> void: world.call("dev_cycle_fuel_multiplier")},
		{"type": "section", "label": "DBG_SEC_VEHICLE_DAMAGE"},
		{"type": "info", "label": "DBG_VEHICLE_CONDITION", "text": func() -> String:
			return "%d%%" % int(round(float(VehicleConditionSummary.compute(dt.owned_damage.state).get("overall", 100.0)))) if dt != null and dt.owned_damage != null else "-"},
		{"type": "button", "label": "DEBUG_DT_REPAIR", "call": func() -> void: dt.debug_repair_owned()},
		{"type": "button", "label": "DEBUG_DT_PART_DAMAGE", "call": func() -> void:
			var part: String = DAMAGE_PARTS[int(idx["part"]) % DAMAGE_PARTS.size()]
			idx["part"] = int(idx["part"]) + 1
			dt.debug_damage_owned(part, 40.0)},
		{"type": "button", "label": "DEBUG_DT_PUNCTURE", "call": func() -> void:
			dt.debug_puncture_owned(int(idx["tire"]) % 4)
			idx["tire"] = int(idx["tire"]) + 1},
		{"type": "button", "label": "DEBUG_DT_BREAK_LAMP", "call": func() -> void:
			var keys: Array[String] = dt.owned_damage.state.get_lamp_keys() if dt.owned_damage != null else []
			if not keys.is_empty():
				dt.debug_break_owned_lamp(keys[int(idx["lamp"]) % keys.size()])
				idx["lamp"] = int(idx["lamp"]) + 1},
		{"type": "button", "label": "DBG_VEHICLE_UNDRIVABLE", "call": func() -> void: dt.debug_damage_owned("engine", 100.0)},
	])


static func _player(console: DebugConsole, _world: Node, dt: DamageTrafficCoordinator) -> void:
	console.add_items("player", [
		{"type": "section", "label": "DBG_SEC_HP"},
		{"type": "slider", "label": "DBG_HP", "min": 0.0, "max": 100.0, "step": 1.0,
			"get": func() -> float: return float(dt.health.get_hp()),
			"set": func(v: float) -> void: dt.health.debug_set_hp(int(v))},
		{"type": "button", "label": "DEBUG_DT_HP_MINUS", "call": func() -> void: dt.debug_damage_player(20)},
		{"type": "button", "label": "DEBUG_DT_HP_SEVERE", "call": func() -> void: dt.health.debug_set_hp(20)},
		{"type": "button", "label": "DEBUG_DT_HP_ZERO", "call": func() -> void: dt.health.debug_set_hp(0)},
		{"type": "button", "label": "DEBUG_DT_HEAL", "call": func() -> void: dt.debug_heal_player()},
		{"type": "info", "label": "DBG_INJURY_STAGE", "text": func() -> String: return HumanHealth.stage_name(dt.health.get_stage())},
	])


static func _time_economy(console: DebugConsole, world: Node, ) -> void:
	console.add_items("time_economy", [
		{"type": "section", "label": "DBG_SEC_TIME"},
		{"type": "info", "label": "DBG_NOW", "text": func() -> String:
			var c: GameClock = world.call("get_game_clock") as GameClock
			return c.get_formatted_time() if c != null else "-"},
		{"type": "button", "label": "DBG_TIME_PLUS2H", "call": func() -> void: world.call("dev_advance_time_hours")},
		{"type": "button", "label": "DBG_TIME_PLUS1D", "call": func() -> void: world.call("dev_advance_time_day")},
		{"type": "button", "label": func() -> String:
			var c: GameClock = world.call("get_game_clock") as GameClock
			return TranslationServer.translate("DBG_TIME_SCALE") % int(roundf(c.get_time_scale() if c != null else 4.0)),
			"call": func() -> void: world.call("dev_cycle_time_scale")},
		{"type": "toggle", "label": "DBG_PAUSE_GAME",
			"get": func() -> bool: return console.is_debug_paused(),
			"set": func(v: bool) -> void: console.set_debug_paused(v)},
		{"type": "section", "label": "DBG_SEC_ECONOMY"},
		{"type": "info", "label": "DBG_BALANCE", "text": func() -> String:
			var e: EconomySystem = world.call("get_economy_system") as EconomySystem
			return "¥%d" % e.get_balance_yen() if e != null else "-"},
		{"type": "button", "label": "DBG_MONEY_PLUS", "call": func() -> void: world.call("dev_add_money")},
		{"type": "button", "label": "DBG_MONEY_LOW", "call": func() -> void: world.call("dev_set_low_money")},
		{"type": "button", "label": "DBG_MONEY_DEBT", "call": func() -> void:
			var e: EconomySystem = world.call("get_economy_system") as EconomySystem
			if e != null: e.dev_force_balance_yen(-5000)},
	])


static func _traffic(console: DebugConsole, _world: Node, dt: DamageTrafficCoordinator) -> void:
	var counts := {"moving": 8, "peds": 12, "preset": 2}
	console.add_items("traffic", [
		{"type": "toggle", "label": "DEBUG_DT_AI_TOGGLE",
			"get": func() -> bool: return dt.settings.ai_enabled,
			"set": func(v: bool) -> void:
				if dt.settings.ai_enabled != v: dt.debug_toggle_ai()},
		{"type": "slider", "label": "DBG_TRAFFIC_VEHICLES", "min": 0.0, "max": 16.0, "step": 1.0,
			"get": func() -> float: return float(counts["moving"]),
			"set": func(v: float) -> void:
				counts["moving"] = int(v)
				dt.debug_set_traffic_counts(int(counts["moving"]), int(counts["peds"]))},
		{"type": "slider", "label": "DBG_TRAFFIC_PEDS", "min": 0.0, "max": 24.0, "step": 1.0,
			"get": func() -> float: return float(counts["peds"]),
			"set": func(v: float) -> void:
				counts["peds"] = int(v)
				dt.debug_set_traffic_counts(int(counts["moving"]), int(counts["peds"]))},
		{"type": "button", "label": "DEBUG_DT_TRAFFIC_CYCLE", "call": func() -> void:
			counts["preset"] = (int(counts["preset"]) + 1) % TRAFFIC_PRESETS.size()
			var p: Vector2i = TRAFFIC_PRESETS[int(counts["preset"])]
			counts["moving"] = p.x
			counts["peds"] = p.y
			dt.debug_set_traffic_counts(p.x, p.y)},
	])


static func _visual(console: DebugConsole, world: Node, dt: DamageTrafficCoordinator) -> void:
	console.add_items("visual", [
		{"type": "toggle", "label": "DBG_VIS_DETAIL_HUD",
			"get": func() -> bool:
				var h: DrivingHud = world.get("hud") as DrivingHud
				return h != null and h.is_debug_hud_visible(),
			"set": func(v: bool) -> void:
				var h: DrivingHud = world.get("hud") as DrivingHud
				if h != null and h.is_debug_hud_visible() != v: world.call("toggle_debug_hud")},
		{"type": "toggle", "label": "DBG_VIS_ROAD",
			"get": func() -> bool:
				var wb: Object = world.get("world_builder")
				return wb != null and bool(wb.call("is_road_debug_overlay_visible")),
			"set": func(v: bool) -> void:
				var wb: Object = world.get("world_builder")
				if wb != null and bool(wb.call("is_road_debug_overlay_visible")) != v: world.call("toggle_road_debug_overlay")},
		{"type": "toggle", "label": "DBG_VIS_LANES",
			"get": func() -> bool: return dt.lane_overlay != null and dt.lane_overlay.visible,
			"set": func(v: bool) -> void:
				var on: bool = dt.lane_overlay != null and dt.lane_overlay.visible
				if on != v: dt.toggle_lane_overlay()},
	])


## 描画性能の切り分け用。表示の ON/OFF だけを切り替える（物理・AI・交通量のシミュレーションは止めない）。
## 使い方: 屋外で FPS 表示（詳細）を出し、項目を 1 つずつ隠して FPS・ドローコールの変化を見る（Docs/PROTOTYPE_TEST.md 参照）
static func _perf(console: DebugConsole, world: Node, dt: DamageTrafficCoordinator) -> void:
	var sm: SettingsManager = world.call("get_settings_manager") as SettingsManager
	var apply_g: Callable = func(key: String, value: Variant) -> void:
		if sm != null:
			sm.set_graphics(key, value)
			world.call("apply_graphics_settings", sm.get_all())
	var next_of: Callable = func(arr: Array, cur: Variant) -> Variant:
		return arr[(arr.find(cur) + 1) % arr.size()]
	# TrafficManager 等は Node（visible を持たない）なので、子の Node3D の表示を切り替える。
	# 隠している間に新しく出現した車両は表示される（もう一度切り替えると反映）
	var node_vis := func(n: Node) -> bool:
		if n == null:
			return false
		if n is Node3D or n is CanvasItem:
			return bool(n.get("visible"))
		for c in n.get_children():
			if c is Node3D and not (c as Node3D).visible:
				return false
		return true
	var set_vis := func(n: Node, vis: bool) -> void:
		if n == null:
			return
		if n is Node3D or n is CanvasItem:
			n.set("visible", vis)
			return
		for c in n.get_children():
			if c is Node3D:
				(c as Node3D).visible = vis
	console.add_items("perf", [
		{"type": "section", "label": "DBG_SEC_PERF_STATS"},
		{"type": "toggle", "label": "DBG_PERF_OVERLAY",
			"get": func() -> bool:
				var o: PerfOverlay = world.get("perf_overlay") as PerfOverlay
				return o != null and o.visible and o.detailed,
			"set": func(v: bool) -> void:
				var o: PerfOverlay = world.get("perf_overlay") as PerfOverlay
				if o != null:
					o.detailed = v
					o.set_overlay_visible(v or (sm != null and bool(sm.get_all().get("show_fps", false))))},
		{"type": "section", "label": "DBG_SEC_PERF_QUALITY"},
		{"type": "button", "label": func() -> String: return TranslationServer.translate("DBG_PERF_PRESET") % str(sm.get_all().get("graphics_preset", "-") if sm != null else "-"),
			"call": func() -> void: apply_g.call("graphics_preset", next_of.call(GraphicsSettings.PRESET_NAMES, str(sm.get_all().get("graphics_preset", "standard"))))},
		{"type": "button", "label": func() -> String: return TranslationServer.translate("DBG_PERF_SHADOW") % GraphicsSettings.current_shadow,
			"call": func() -> void: apply_g.call("shadow_quality", next_of.call(GraphicsSettings.SHADOW_LEVELS, GraphicsSettings.current_shadow))},
		{"type": "button", "label": func() -> String: return TranslationServer.translate("DBG_PERF_VIEW") % str(sm.get_all().get("view_distance", "-") if sm != null else "-"),
			"call": func() -> void: apply_g.call("view_distance", next_of.call(GraphicsSettings.VIEW_DISTANCE_ORDER, str(sm.get_all().get("view_distance", "normal"))))},
		{"type": "button", "label": func() -> String: return TranslationServer.translate("DBG_PERF_SCALE") % int(round(world.get_viewport().scaling_3d_scale * 100.0)),
			"call": func() -> void: apply_g.call("render_scale", next_of.call(GraphicsSettings.RENDER_SCALES, int(round(world.get_viewport().scaling_3d_scale * 100.0))))},
		{"type": "button", "label": func() -> String: return TranslationServer.translate("DBG_PERF_MSAA") % str(sm.get_all().get("msaa", "-") if sm != null else "-"),
			"call": func() -> void: apply_g.call("msaa", next_of.call(GraphicsSettings.MSAA_MODES, str(sm.get_all().get("msaa", "off"))))},
		{"type": "button", "label": func() -> String: return TranslationServer.translate("DBG_PERF_VSYNC") % str(sm.get_all().get("vsync", "on") if sm != null else "-"),
			"call": func() -> void: apply_g.call("vsync", next_of.call(GraphicsSettings.VSYNC_MODES, str(sm.get_all().get("vsync", "on"))))},
		{"type": "button", "label": func() -> String: return TranslationServer.translate("DBG_PERF_MAXFPS") % str(sm.get_all().get("max_fps", 0) if sm != null else "-"),
			"call": func() -> void: apply_g.call("max_fps", next_of.call(GraphicsSettings.MAX_FPS_VALUES, int(sm.get_all().get("max_fps", 0))))},
		{"type": "section", "label": "DBG_SEC_PERF_HIDE"},
		{"type": "toggle", "label": "DBG_PERF_HIDE_WORLD",
			"get": func() -> bool: return not node_vis.call(world.get_node_or_null("TestWorldGeometry")),
			"set": func(v: bool) -> void:
				var n: Node = world.get_node_or_null("TestWorldGeometry")
				if n != null: n.set("visible", not v)},
		{"type": "toggle", "label": "DBG_PERF_HIDE_TRAFFIC",
			"get": func() -> bool: return dt != null and not node_vis.call(dt.traffic),
			"set": func(v: bool) -> void:
				if dt != null: set_vis.call(dt.traffic, not v)},
		{"type": "toggle", "label": "DBG_PERF_HIDE_PARKED",
			"get": func() -> bool: return dt != null and not node_vis.call(dt.parked),
			"set": func(v: bool) -> void:
				if dt != null: set_vis.call(dt.parked, not v)},
		{"type": "toggle", "label": "DBG_PERF_HIDE_PEDS",
			"get": func() -> bool: return dt != null and not node_vis.call(dt.pedestrians),
			"set": func(v: bool) -> void:
				if dt != null: set_vis.call(dt.pedestrians, not v)},
		{"type": "toggle", "label": "DBG_PERF_HIDE_MINIMAP",
			"get": func() -> bool:
				var l: LifeCoordinator = world.call("get_life") as LifeCoordinator
				return l != null and l.minimap != null and not l.minimap.visible,
			"set": func(v: bool) -> void:
				var l: LifeCoordinator = world.call("get_life") as LifeCoordinator
				if l != null and l.minimap != null: l.minimap.visible = not v},
		{"type": "toggle", "label": "DBG_PERF_HIDE_HUD",
			"get": func() -> bool:
				var h: DrivingHud = world.get("hud") as DrivingHud
				return h != null and not h.visible,
			"set": func(v: bool) -> void:
				var h: DrivingHud = world.get("hud") as DrivingHud
				if h != null: h.visible = not v},
	])


static func _facility(console: DebugConsole, world: Node) -> void:
	var reg: FacilityRegistry = world.call("get_facility_registry") as FacilityRegistry
	if reg == null:
		return
	console.add_item("facility", {"type": "section", "label": "DBG_SEC_TELEPORT"})
	for def in reg.get_all():
		var d: FacilityDefinition = def
		console.add_item("facility", {"type": "button", "label": func() -> String: return TranslationServer.translate("DBG_GOTO") % TranslationServer.translate(d.display_name_key),
			"call": func() -> void: world.call("debug_teleport_to_facility", d.facility_id)})
