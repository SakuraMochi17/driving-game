class_name WorldManager
extends Node3D
## メインテストワールドの統括コントローラ
## ポーズ制御（Esc）・車両リセット（R）・カメラ/HUD 連携を担当し、車両物理本体とゲーム進行を分離する。

@onready var vehicle: VehicleController = get_node_or_null("PlayerVehicle") as VehicleController
@onready var follow_camera: FollowCamera = get_node_or_null("FollowCamera") as FollowCamera
@onready var hud: DrivingHud = get_node_or_null("DrivingHud") as DrivingHud


func _ready() -> void:
	# ポーズ中でも Esc キーで再開できるよう常時処理にする
	process_mode = Node.PROCESS_MODE_ALWAYS

	if vehicle != null:
		vehicle.set_spawn_transform(vehicle.global_transform)
		if follow_camera != null:
			follow_camera.set_target_vehicle(vehicle)
		if hud != null:
			hud.bind_sources(vehicle, follow_camera)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("game_pause"):
		toggle_pause()
	elif event.is_action_pressed("vehicle_reset") and not get_tree().paused:
		reset_player_vehicle()


func toggle_pause() -> void:
	var next_paused: bool = not get_tree().paused
	get_tree().paused = next_paused
	if hud != null:
		hud.set_pause_visible(next_paused)


func reset_player_vehicle() -> void:
	if vehicle != null:
		vehicle.reset_vehicle()
	if follow_camera != null:
		follow_camera.snap_to_target()
