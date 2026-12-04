class_name WorldManager
extends Node3D
## メインテストワールドの統括コントローラ（v0.0.5）
## ポーズ制御（Esc / Start）・車両リセット（R）・給油メニュー開閉（F / A）・
## 給油キャンセル/閉じる（B）・開発用燃料テストキー（F6〜F9）・カメラ/HUD 連携を担当する。

const DEV_FUEL_MULTIPLIERS: Array[float] = [1.0, 20.0, 100.0]

@onready var vehicle: VehicleController = get_node_or_null("PlayerVehicle") as VehicleController
@onready var follow_camera: FollowCamera = get_node_or_null("FollowCamera") as FollowCamera
@onready var hud: DrivingHud = get_node_or_null("DrivingHud") as DrivingHud
@onready var world_builder: TestWorldBuilder = get_node_or_null("TestWorldGeometry") as TestWorldBuilder

var _fuel_station: FuelStation
var _dev_multiplier_index: int = 0


func _ready() -> void:
	# ポーズ中でも Esc / Start で再開できるよう WorldManager 自身は常時処理にし、
	# ワールド配下のゲーム進行ノード（車両・地形/給油スタンド・カメラ）は明示的に PAUSABLE にする
	process_mode = Node.PROCESS_MODE_ALWAYS

	if world_builder != null:
		world_builder.process_mode = Node.PROCESS_MODE_PAUSABLE
	if follow_camera != null:
		follow_camera.process_mode = Node.PROCESS_MODE_PAUSABLE

	_fuel_station = _find_fuel_station()
	if _fuel_station != null:
		_fuel_station.process_mode = Node.PROCESS_MODE_PAUSABLE

	if vehicle != null:
		vehicle.process_mode = Node.PROCESS_MODE_PAUSABLE
		vehicle.set_spawn_transform(vehicle.global_transform)
		if follow_camera != null:
			follow_camera.set_target_vehicle(vehicle)
		if hud != null:
			hud.bind_sources(vehicle, follow_camera, _fuel_station)


func _find_fuel_station() -> FuelStation:
	if world_builder != null:
		var built_station: FuelStation = world_builder.get_fuel_station()
		if built_station != null:
			return built_station
	var found: Node = find_child("FuelStation", true, false)
	if found is FuelStation:
		return found as FuelStation
	return null


func get_fuel_station() -> FuelStation:
	if _fuel_station == null or not is_instance_valid(_fuel_station):
		_fuel_station = _find_fuel_station()
		if _fuel_station != null and hud != null:
			hud.set_fuel_station(_fuel_station)
	return _fuel_station


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("game_pause"):
		toggle_pause()
		return

	if get_tree().paused:
		return

	if event.is_action_pressed("vehicle_reset"):
		reset_player_vehicle()
		return

	if event.is_action_pressed("refuel_menu"):
		toggle_refuel_menu()
		return

	if event.is_action_pressed("ui_cancel_action"):
		handle_cancel_action()
		return

	# 開発用燃料テストキー（通常プレイで押さない限り影響しない）
	if event is InputEventKey:
		var key_ev := event as InputEventKey
		if key_ev.pressed and not key_ev.echo:
			var kc: Key = key_ev.keycode if key_ev.keycode != KEY_NONE else key_ev.physical_keycode
			match kc:
				KEY_F6:
					dev_set_low_fuel()
				KEY_F7:
					dev_cycle_fuel_multiplier()
				KEY_F8:
					dev_set_fuel_empty()
				KEY_F9:
					dev_emergency_refill()


func toggle_pause() -> void:
	var next_paused: bool = not get_tree().paused
	get_tree().paused = next_paused
	if hud != null:
		hud.set_pause_visible(next_paused)


func toggle_refuel_menu() -> void:
	var station: FuelStation = get_fuel_station()
	if hud != null:
		if station != null:
			hud.set_fuel_station(station)
		hud.toggle_refuel_menu()


func handle_cancel_action() -> void:
	var station: FuelStation = get_fuel_station()
	if station != null and station.is_refueling():
		station.cancel_refuel()
		return
	if hud != null and hud.is_refuel_menu_visible():
		hud.set_refuel_menu_visible(false)


func reset_player_vehicle() -> void:
	var station: FuelStation = get_fuel_station()
	if station != null and station.is_refueling():
		station.cancel_refuel()
	if hud != null and hud.is_refuel_menu_visible():
		hud.set_refuel_menu_visible(false)
	if vehicle != null:
		vehicle.reset_vehicle()
	if follow_camera != null:
		follow_camera.snap_to_target()


## -----------------------------------------------------------------------------
## 開発用燃料テスト操作（F6〜F9）
## -----------------------------------------------------------------------------

func dev_set_low_fuel() -> void:
	if vehicle == null or vehicle.get_fuel_system() == null:
		return
	vehicle.get_fuel_system().set_fuel_l(5.0)
	if hud != null:
		hud.show_dev_notice("[DEV] Fuel set to 5.0 L")


func dev_cycle_fuel_multiplier() -> void:
	if vehicle == null or vehicle.get_fuel_system() == null:
		return
	_dev_multiplier_index = (_dev_multiplier_index + 1) % DEV_FUEL_MULTIPLIERS.size()
	var next_mult: float = DEV_FUEL_MULTIPLIERS[_dev_multiplier_index]
	vehicle.get_fuel_system().set_consumption_multiplier(next_mult)
	if hud != null:
		hud.show_dev_notice("[DEV] Fuel rate set to x%d" % int(roundf(next_mult)))


func dev_set_fuel_empty() -> void:
	if vehicle == null or vehicle.get_fuel_system() == null:
		return
	vehicle.get_fuel_system().debug_set_empty()
	if hud != null:
		hud.show_dev_notice("[DEV] Fuel set to EMPTY (0.0 L)")


func dev_emergency_refill() -> void:
	if vehicle == null or vehicle.get_fuel_system() == null:
		return
	var added: float = vehicle.get_fuel_system().debug_refill_emergency(10.0)
	if hud != null:
		hud.show_dev_notice("[DEV] Emergency refill +%.1f L" % added)
