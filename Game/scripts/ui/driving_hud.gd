class_name DrivingHud
extends CanvasLayer
## 運転用 HUD（v0.0.5: 速度・RPM・シフト・燃料計・瞬間/平均燃費・推定航続距離・警告・
## ガソリンスタンド案内・給油UIパネル・デバッグ入力表示・ゲームパッド操作案内）

@onready var _speed_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/SpeedLabel") as Label
@onready var _rpm_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/RpmLabel") as Label
@onready var _rpm_bar: ProgressBar = get_node_or_null("RootControl/SpeedPanel/VBox/RpmBar") as ProgressBar
@onready var _shift_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/ShiftLabel") as Label
@onready var _engine_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/EngineLabel") as Label
@onready var _fuel_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/FuelLabel") as Label
@onready var _fuel_bar: ProgressBar = get_node_or_null("RootControl/SpeedPanel/VBox/FuelBar") as ProgressBar
@onready var _fuel_economy_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/FuelEconomyLabel") as Label
@onready var _range_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/RangeLabel") as Label
@onready var _fuel_warning_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/FuelWarningLabel") as Label
@onready var _parking_brake_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/ParkingBrakeLabel") as Label
@onready var _feedback_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/FeedbackLabel") as Label
@onready var _trip_label: Label = get_node_or_null("RootControl/SpeedPanel/VBox/TripLabel") as Label

@onready var _status_label: Label = get_node_or_null("RootControl/TopLeftPanel/VBox/StatusLabel") as Label
@onready var _input_debug_label: Label = get_node_or_null("RootControl/TopLeftPanel/VBox/InputDebugLabel") as Label
@onready var _dev_status_label: Label = get_node_or_null("RootControl/TopLeftPanel/VBox/DevStatusLabel") as Label

@onready var _station_prompt_panel: Control = get_node_or_null("RootControl/StationPromptPanel") as Control
@onready var _station_prompt_label: Label = get_node_or_null("RootControl/StationPromptPanel/StationPromptLabel") as Label

@onready var _refuel_panel: Control = get_node_or_null("RootControl/RefuelPanel") as Control
@onready var _refuel_title_label: Label = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/TitleLabel") as Label
@onready var _refuel_info_label: Label = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/InfoLabel") as Label
@onready var _refuel_tank_label: Label = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/TankLabel") as Label
@onready var _refuel_condition_label: Label = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/ConditionLabel") as Label
@onready var _refuel_cost_label: Label = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/CostLabel") as Label
@onready var _refuel_progress_bar: ProgressBar = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/RefuelProgressBar") as ProgressBar
@onready var _btn_add5: Button = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/AmountRow/BtnAdd5") as Button
@onready var _btn_add10: Button = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/AmountRow/BtnAdd10") as Button
@onready var _btn_add20: Button = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/AmountRow/BtnAdd20") as Button
@onready var _btn_full: Button = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/AmountRow/BtnFull") as Button
@onready var _btn_cancel: Button = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/ActionRow/BtnCancel") as Button
@onready var _btn_close: Button = get_node_or_null("RootControl/RefuelPanel/Margin/VBox/ActionRow/BtnClose") as Button

@onready var _pause_overlay: Control = get_node_or_null("RootControl/PauseOverlay") as Control

var _vehicle: VehicleController
var _camera: FollowCamera
var _fuel_station: FuelStation
var _refuel_menu_open: bool = false
var _refuel_status_note: String = ""
var _dev_notice_message: String = ""
var _dev_notice_timer: float = 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_pause_visible(false)
	set_refuel_menu_visible(false)
	if _parking_brake_label != null:
		_parking_brake_label.visible = false
	if _feedback_label != null:
		_feedback_label.visible = false
	if _fuel_warning_label != null:
		_fuel_warning_label.visible = false
	if _station_prompt_panel != null:
		_station_prompt_panel.visible = false
	if _dev_status_label != null:
		_dev_status_label.visible = false

	_connect_refuel_buttons()


func _connect_refuel_buttons() -> void:
	if _btn_add5 != null and not _btn_add5.pressed.is_connected(_on_refuel_amount_pressed.bind(5.0)):
		_btn_add5.pressed.connect(_on_refuel_amount_pressed.bind(5.0))
	if _btn_add10 != null and not _btn_add10.pressed.is_connected(_on_refuel_amount_pressed.bind(10.0)):
		_btn_add10.pressed.connect(_on_refuel_amount_pressed.bind(10.0))
	if _btn_add20 != null and not _btn_add20.pressed.is_connected(_on_refuel_amount_pressed.bind(20.0)):
		_btn_add20.pressed.connect(_on_refuel_amount_pressed.bind(20.0))
	if _btn_full != null and not _btn_full.pressed.is_connected(_on_refuel_full_pressed):
		_btn_full.pressed.connect(_on_refuel_full_pressed)
	if _btn_cancel != null and not _btn_cancel.pressed.is_connected(_on_refuel_cancel_pressed):
		_btn_cancel.pressed.connect(_on_refuel_cancel_pressed)
	if _btn_close != null and not _btn_close.pressed.is_connected(_on_refuel_close_pressed):
		_btn_close.pressed.connect(_on_refuel_close_pressed)


func bind_sources(vehicle: VehicleController, camera: FollowCamera, fuel_station: FuelStation = null) -> void:
	_vehicle = vehicle
	_camera = camera
	if fuel_station != null:
		set_fuel_station(fuel_station)
	if _rpm_bar != null and _vehicle != null and _vehicle.specs != null:
		_rpm_bar.max_value = _vehicle.specs.rev_limit_rpm


func set_fuel_station(station: FuelStation) -> void:
	if _fuel_station != null:
		if _fuel_station.refuel_completed.is_connected(_on_refuel_completed):
			_fuel_station.refuel_completed.disconnect(_on_refuel_completed)
		if _fuel_station.refuel_cancelled.is_connected(_on_refuel_cancelled):
			_fuel_station.refuel_cancelled.disconnect(_on_refuel_cancelled)

	_fuel_station = station
	if _fuel_station != null:
		if not _fuel_station.refuel_completed.is_connected(_on_refuel_completed):
			_fuel_station.refuel_completed.connect(_on_refuel_completed)
		if not _fuel_station.refuel_cancelled.is_connected(_on_refuel_cancelled):
			_fuel_station.refuel_cancelled.connect(_on_refuel_cancelled)


func set_pause_visible(visible_state: bool) -> void:
	if _pause_overlay != null:
		_pause_overlay.visible = visible_state


func set_refuel_menu_visible(visible_state: bool) -> void:
	if not visible_state and _fuel_station != null and _fuel_station.is_refueling():
		_refuel_status_note = "Refueling in progress. Press Cancel (B) to stop."
		return
	_refuel_menu_open = visible_state
	if _refuel_panel != null:
		_refuel_panel.visible = visible_state
	if visible_state:
		_refuel_status_note = ""
		_update_refuel_panel()


func is_refuel_menu_visible() -> bool:
	return _refuel_menu_open and _refuel_panel != null and _refuel_panel.visible


func toggle_refuel_menu() -> bool:
	if _refuel_menu_open:
		if _fuel_station != null and _fuel_station.is_refueling():
			_refuel_status_note = "Refueling in progress. Press Cancel (B) to stop."
			return true
		set_refuel_menu_visible(false)
		return false
	set_refuel_menu_visible(true)
	return true


func show_dev_notice(message: String, duration_sec: float = 3.0) -> void:
	_dev_notice_message = message
	_dev_notice_timer = maxf(duration_sec, 0.5)


func get_displayed_speed_text() -> String:
	return _speed_label.text if _speed_label != null else ""


func is_parking_brake_indicator_visible() -> bool:
	return _parking_brake_label != null and _parking_brake_label.visible


func get_displayed_fuel_text() -> String:
	return _fuel_label.text if _fuel_label != null else ""


func get_displayed_economy_text() -> String:
	return _fuel_economy_label.text if _fuel_economy_label != null else ""


func get_displayed_range_text() -> String:
	return _range_label.text if _range_label != null else ""


func get_displayed_input_debug_text() -> String:
	return _input_debug_label.text if _input_debug_label != null else ""


func is_low_fuel_warning_visible() -> bool:
	return _fuel_warning_label != null and _fuel_warning_label.visible and _fuel_warning_label.text.contains("LOW FUEL")


func is_empty_fuel_warning_visible() -> bool:
	return _fuel_warning_label != null and _fuel_warning_label.visible and _fuel_warning_label.text.contains("EMPTY FUEL")


func is_station_prompt_visible() -> bool:
	return _station_prompt_panel != null and _station_prompt_panel.visible


func get_station_prompt_text() -> String:
	return _station_prompt_label.text if _station_prompt_label != null else ""


func _on_refuel_amount_pressed(liters: float) -> void:
	if _fuel_station == null or _vehicle == null:
		return
	var started: bool = _fuel_station.start_refuel_amount(_vehicle, liters)
	if started:
		_refuel_status_note = ""
	else:
		var check: Dictionary = _fuel_station.check_refuel_conditions(_vehicle)
		_refuel_status_note = str(check.get("reason", "Cannot start refueling"))


func _on_refuel_full_pressed() -> void:
	if _fuel_station == null or _vehicle == null:
		return
	var started: bool = _fuel_station.start_refuel_full(_vehicle)
	if started:
		_refuel_status_note = ""
	else:
		var check: Dictionary = _fuel_station.check_refuel_conditions(_vehicle)
		_refuel_status_note = str(check.get("reason", "Cannot start refueling"))


func _on_refuel_cancel_pressed() -> void:
	if _fuel_station != null and _fuel_station.is_refueling():
		_fuel_station.cancel_refuel()


func _on_refuel_close_pressed() -> void:
	set_refuel_menu_visible(false)


func _on_refuel_completed(_station_id: String, _fuel_type: String, added_l: float, total_cost_yen: float, elapsed_game_sec: float) -> void:
	_refuel_status_note = "Refuel complete: +%.2f L (Provisional ¥%d, %.1fs)" % [added_l, int(roundf(total_cost_yen)), elapsed_game_sec]


func _on_refuel_cancelled(_station_id: String, _fuel_type: String, added_l: float, total_cost_yen: float, elapsed_game_sec: float) -> void:
	_refuel_status_note = "Refuel cancelled: +%.2f L kept (Provisional ¥%d, %.1fs)" % [added_l, int(roundf(total_cost_yen)), elapsed_game_sec]


func _format_shift_strip(active_pos: String) -> String:
	var parts: Array[String] = []
	for p in ["P", "R", "N", "D"]:
		parts.append("[%s]" % p if p == active_pos else p)
	return " ".join(parts)


func _process(delta: float) -> void:
	if _dev_notice_timer > 0.0:
		_dev_notice_timer = maxf(_dev_notice_timer - delta, 0.0)
		if _dev_notice_timer <= 0.0:
			_dev_notice_message = ""

	if _status_label != null:
		var fps: int = Engine.get_frames_per_second()
		var cam_mode: String = _camera.get_mode_name() if _camera != null else "N/A"
		_status_label.text = "v0.0.5 (Godot 4.7.2)\nFPS: %d | Cam: %s" % [fps, cam_mode]

	if _vehicle == null:
		return

	_update_input_debug()
	_update_driving_gauges()
	_update_fuel_display()
	_update_station_prompt()
	if _refuel_menu_open:
		_update_refuel_panel()


func _update_input_debug() -> void:
	if _input_debug_label == null:
		return
	var inp: Dictionary = _vehicle.get_input_debug_state()
	var thr_pct: int = int(roundf(clampf(float(inp.get("throttle", 0.0)), 0.0, 1.0) * 100.0))
	var brk_pct: int = int(roundf(clampf(float(inp.get("foot_brake", 0.0)), 0.0, 1.0) * 100.0))
	var steer_val: float = clampf(float(inp.get("steer", 0.0)), -1.0, 1.0)
	var dev_name: String = str(inp.get("device", "Keyboard"))
	var hb_tag: String = " | HB" if bool(inp.get("handbrake", false)) else ""
	_input_debug_label.text = "Input [%s]: Thr %3d%% | Brk %3d%% | Str %+.2f%s" % [
		dev_name,
		thr_pct,
		brk_pct,
		steer_val,
		hb_tag,
	]


func _update_driving_gauges() -> void:
	if _speed_label != null:
		_speed_label.text = "%3d km/h" % int(roundf(_vehicle.get_display_speed_kmh()))

	var rpm: float = _vehicle.get_engine_rpm()
	if _rpm_label != null:
		_rpm_label.text = "RPM: %4d" % int(roundf(rpm))
	if _rpm_bar != null:
		_rpm_bar.value = rpm

	if _shift_label != null:
		var pos_strip: String = _format_shift_strip(_vehicle.get_shift_position_name())
		_shift_label.text = "%s  |  GEAR: %s" % [pos_strip, _vehicle.get_gear_display()]

	if _engine_label != null:
		var eng_state: String = _vehicle.get_engine_state_name()
		_engine_label.text = "ENGINE: %s" % eng_state

	if _parking_brake_label != null:
		_parking_brake_label.visible = _vehicle.is_parking_brake_indicator_on()

	if _feedback_label != null:
		var fb: String = _vehicle.get_shift_feedback()
		_feedback_label.visible = fb != ""
		if fb != "":
			_feedback_label.text = fb

	if _trip_label != null:
		_trip_label.text = "TRIP: %.2f km" % _vehicle.get_trip_km()


func _update_fuel_display() -> void:
	var fuel_sys: FuelSystem = _vehicle.get_fuel_system()
	if fuel_sys == null:
		return

	var fuel_l: float = fuel_sys.get_fuel_l()
	var cap_l: float = fuel_sys.get_tank_capacity_l()
	var pct: float = fuel_sys.get_fuel_percent()

	if _fuel_label != null:
		_fuel_label.text = "FUEL: %.1f / %.1f L (%d%%)" % [fuel_l, cap_l, int(roundf(pct))]
	if _fuel_bar != null:
		_fuel_bar.max_value = 100.0
		_fuel_bar.value = pct

	# 瞬間燃費 / 停車時 L/h / 燃料カット + 平均燃費
	var inst_str: String = "--.- km/L"
	if fuel_sys.is_fuel_cut_active():
		inst_str = "FUEL CUT"
	elif not _vehicle.is_engine_running():
		inst_str = "0.00 L/h"
	elif _vehicle.is_stationary() or _vehicle.get_display_speed_kmh() < 1.0:
		inst_str = "%.2f L/h" % fuel_sys.get_idle_consumption_l_per_h()
	else:
		var inst_kml: float = fuel_sys.get_instant_economy_km_per_l()
		if inst_kml > 0.01:
			inst_str = "%.1f km/L" % inst_kml

	var avg_kml: float = fuel_sys.get_average_economy_km_per_l()
	var avg_str: String = ("%.1f km/L" % avg_kml) if avg_kml > 0.01 else "--.- km/L"

	if _fuel_economy_label != null:
		_fuel_economy_label.text = "INST: %s  |  AVG: %s" % [inst_str, avg_str]

	if _range_label != null:
		var range_km: float = fuel_sys.get_estimated_range_km()
		_range_label.text = "RANGE: %.1f km" % maxf(range_km, 0.0)

	# 残量低下 / 燃料切れ警告
	if _fuel_warning_label != null:
		if fuel_sys.is_empty():
			_fuel_warning_label.visible = true
			_fuel_warning_label.text = "(!) EMPTY FUEL"
			_fuel_warning_label.add_theme_color_override("font_color", Color(1.0, 0.22, 0.20, 1.0))
		elif fuel_sys.is_low_fuel():
			_fuel_warning_label.visible = true
			_fuel_warning_label.text = "(!) LOW FUEL"
			_fuel_warning_label.add_theme_color_override("font_color", Color(1.0, 0.72, 0.16, 1.0))
		else:
			_fuel_warning_label.visible = false

	# 開発用消費倍率（1x 以外）および開発キー一時通知
	if _dev_status_label != null:
		var dev_parts: Array[String] = []
		var mult: float = fuel_sys.get_consumption_multiplier()
		if absf(mult - 1.0) > 0.01:
			dev_parts.append("[DEV Fuel x%d]" % int(roundf(mult)))
		if _dev_notice_message != "":
			dev_parts.append(_dev_notice_message)
		if dev_parts.is_empty():
			_dev_status_label.visible = false
		else:
			_dev_status_label.visible = true
			_dev_status_label.text = "  ".join(dev_parts)


func _update_station_prompt() -> void:
	if _station_prompt_panel == null or _station_prompt_label == null:
		return
	if _fuel_station == null or not _fuel_station.is_vehicle_in_zone(_vehicle):
		_station_prompt_panel.visible = false
		return

	_station_prompt_panel.visible = true
	if _fuel_station.is_refueling():
		var summary: Dictionary = _fuel_station.get_refuel_state_summary()
		_station_prompt_label.text = "Refueling: %.2f / %.2f L (Provisional ¥%d) — Press B to Cancel" % [
			float(summary["added_l"]),
			float(summary["target_add_l"]),
			int(roundf(float(summary["current_cost_yen"]))),
		]
		_station_prompt_label.add_theme_color_override("font_color", Color(0.45, 0.90, 1.0, 1.0))
		return

	var check: Dictionary = _fuel_station.check_refuel_conditions(_vehicle)
	if bool(check["can_refuel"]):
		_station_prompt_label.text = "%s — Press F / A to Refuel" % _fuel_station.station_name
		_station_prompt_label.add_theme_color_override("font_color", Color(0.50, 0.98, 0.62, 1.0))
	elif not bool(check.get("needs_fuel", true)) and bool(check.get("is_engine_off", false)) and bool(check.get("is_park_range", false)) and bool(check.get("is_stationary", false)):
		_station_prompt_label.text = "%s — Fuel tank is full (Press F / A for menu)" % _fuel_station.station_name
		_station_prompt_label.add_theme_color_override("font_color", Color(0.75, 0.92, 1.0, 1.0))
	else:
		var reason: String = str(check.get("reason", ""))
		_station_prompt_label.text = "Gas Station: Stop, P, Engine OFF -> Press F / A (%s)" % reason
		_station_prompt_label.add_theme_color_override("font_color", Color(1.0, 0.84, 0.32, 1.0))


func _update_refuel_panel() -> void:
	if _refuel_panel == null or _vehicle == null:
		return

	var fuel_sys: FuelSystem = _vehicle.get_fuel_system()
	if _fuel_station == null or fuel_sys == null:
		if _refuel_condition_label != null:
			_refuel_condition_label.text = "No gas station linked"
		return

	var fuel_type_name: String = fuel_sys.get_fuel_type_name()
	var unit_price: float = _fuel_station.get_unit_price_yen(fuel_type_name)
	var is_busy: bool = _fuel_station.is_refueling()
	var check: Dictionary = _fuel_station.check_refuel_conditions(_vehicle)
	var can_start: bool = (not is_busy) and bool(check["can_refuel"])

	if _refuel_title_label != null:
		_refuel_title_label.text = _fuel_station.station_name
	if _refuel_info_label != null:
		_refuel_info_label.text = "Fuel: %s  |  Provisional Price: ¥%d / L  |  Rate: %.1f L/s" % [
			fuel_type_name,
			int(roundf(unit_price)),
			_fuel_station.refuel_rate_l_per_sec,
		]
	if _refuel_tank_label != null:
		_refuel_tank_label.text = "Current Fuel: %.2f / %.1f L (%d%%)" % [
			fuel_sys.get_fuel_l(),
			fuel_sys.get_tank_capacity_l(),
			int(roundf(fuel_sys.get_fuel_percent())),
		]

	if _refuel_condition_label != null:
		if is_busy:
			_refuel_condition_label.text = "Refueling in progress... Vehicle start & drive locked."
			_refuel_condition_label.add_theme_color_override("font_color", Color(0.45, 0.90, 1.0, 1.0))
		elif _refuel_status_note != "":
			_refuel_condition_label.text = _refuel_status_note
			_refuel_condition_label.add_theme_color_override("font_color", Color(0.55, 0.96, 0.65, 1.0))
		elif can_start:
			_refuel_condition_label.text = "Ready to refuel. Choose amount below."
			_refuel_condition_label.add_theme_color_override("font_color", Color(0.50, 0.98, 0.62, 1.0))
		else:
			_refuel_condition_label.text = "Cannot refuel: %s" % str(check.get("reason", ""))
			_refuel_condition_label.add_theme_color_override("font_color", Color(1.0, 0.72, 0.24, 1.0))

	if _btn_add5 != null:
		_btn_add5.disabled = not can_start
	if _btn_add10 != null:
		_btn_add10.disabled = not can_start
	if _btn_add20 != null:
		_btn_add20.disabled = not can_start
	if _btn_full != null:
		_btn_full.disabled = not can_start
	if _btn_cancel != null:
		_btn_cancel.disabled = not is_busy
	if _btn_close != null:
		_btn_close.disabled = is_busy

	if is_busy:
		var summary: Dictionary = _fuel_station.get_refuel_state_summary()
		if _refuel_cost_label != null:
			_refuel_cost_label.text = "Added: %.2f / %.2f L  |  Provisional Cost: ¥%d / ¥%d (%.1fs)" % [
				float(summary["added_l"]),
				float(summary["target_add_l"]),
				int(roundf(float(summary["current_cost_yen"]))),
				int(roundf(float(summary["estimated_total_cost_yen"]))),
				float(summary["elapsed_sec"]),
			]
		if _refuel_progress_bar != null:
			_refuel_progress_bar.value = float(summary["progress"]) * 100.0
	else:
		var est_full: Dictionary = _fuel_station.estimate_refuel(_vehicle, -1.0)
		if _refuel_cost_label != null:
			_refuel_cost_label.text = "Full Tank Est.: +%.2f L  |  Provisional ¥%d (%.1fs, no payment in v0.0.5)" % [
				float(est_full["actual_l"]),
				int(roundf(float(est_full["cost_yen"]))),
				float(est_full["duration_sec"]),
			]
		if _refuel_progress_bar != null:
			var summary_idle: Dictionary = _fuel_station.get_refuel_state_summary()
			var last_s: Dictionary = summary_idle.get("last_session", {})
			if not last_s.is_empty() and not bool(last_s.get("cancelled", false)) and _refuel_status_note != "":
				_refuel_progress_bar.value = 100.0
			else:
				_refuel_progress_bar.value = 0.0
