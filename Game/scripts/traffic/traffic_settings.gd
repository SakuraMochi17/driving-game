class_name TrafficSettings
extends RefCounted
## 交通量の設定（TRAFFIC_SYSTEM.md §6）。
## 既定値は TrafficNetworkData（通常プレイ 8 台 / 12 人 / 駐車 6 台）。
## ヘッドレステスト（--script 実行）では決定的に動かすため既定 0。`-- --traffic=8,12,6` で明示的に指定できる。

const MAX_MOVING: int = 24
const MAX_PEDESTRIANS: int = 32
const MAX_PARKED: int = 12

var moving_vehicles: int = 8
var pedestrians: int = 12
var parked_vehicles: int = 6
var ai_enabled: bool = true


static func from_environment(data: TrafficNetworkData) -> TrafficSettings:
	var t := TrafficSettings.new()
	if data != null:
		t.moving_vehicles = data.default_moving_vehicles
		t.pedestrians = data.default_pedestrians
		t.parked_vehicles = data.default_parked_vehicles
	var is_script_run: bool = OS.get_cmdline_args().has("--script")
	if is_script_run:
		t.moving_vehicles = 0
		t.pedestrians = 0
		t.parked_vehicles = 0
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--traffic="):
			var parts: PackedStringArray = arg.substr(10).split(",")
			if parts.size() >= 1:
				t.moving_vehicles = int(parts[0])
			if parts.size() >= 2:
				t.pedestrians = int(parts[1])
			if parts.size() >= 3:
				t.parked_vehicles = int(parts[2])
	t.clamp_values()
	return t


func clamp_values() -> void:
	moving_vehicles = clampi(moving_vehicles, 0, MAX_MOVING)
	pedestrians = clampi(pedestrians, 0, MAX_PEDESTRIANS)
	parked_vehicles = clampi(parked_vehicles, 0, MAX_PARKED)


func to_dictionary() -> Dictionary:
	return {"moving_vehicles": moving_vehicles, "pedestrians": pedestrians, "parked_vehicles": parked_vehicles, "ai_enabled": ai_enabled}
