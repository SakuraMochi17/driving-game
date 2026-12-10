class_name ParkedVehicleManager
extends Node
## 施設駐車場の NPC 駐車車両（TRAFFIC_SYSTEM.md §7）。
## 位置は施設データ（FacilityDefinition.npc_parking_slots）だけから取り、コードに座標を持たない。
## 置く前に、自車の予約枠（HOME・病院・修理工場などの vehicle_park_position）、給油所、走行車線、
## 他の駐車車両との重なりを再確認し、ぶつかる枠は使わない。乗車はできない（BoardingService の対象外）。

const RESERVED_CLEARANCE_M: float = 3.4
const FUEL_STATION_CLEARANCE_M: float = 16.0
const LANE_CLEARANCE_M: float = 4.6
const SLOT_MIN_SPACING_M: float = 3.6
const PARKED_COLORS: Array[Color] = [
	Color(0.55, 0.56, 0.58), Color(0.12, 0.12, 0.14), Color(0.62, 0.12, 0.10), Color(0.88, 0.88, 0.86),
	Color(0.20, 0.30, 0.22), Color(0.70, 0.62, 0.42), Color(0.30, 0.34, 0.50), Color(0.45, 0.20, 0.30),
]

var vehicles: Array[AIVehicle] = []
var accident_manager_ref: AccidentManager
var rejected_slots: Array[Dictionary] = []
var _slots: Array[Dictionary] = []


## 使える枠を施設データから集める。reserved: 自車用の予約位置（ワールド座標）。
func collect_slots(registry: FacilityRegistry, net: LaneNetwork, reserved: Array[Vector3]) -> Array[Dictionary]:
	_slots.clear()
	rejected_slots.clear()
	if registry == null:
		return _slots
	var fuel_positions: Array[Vector3] = []
	for def in registry.get_all():
		if def.facility_type == "fuel_station":
			fuel_positions.append(def.world_position)
	for def in registry.get_all():
		for raw in def.npc_parking_slots:
			var v: Vector3 = raw
			var pos := Vector3(v.x, 0.0, v.y)
			var reason: String = ""
			for r in reserved:
				if Vector2(r.x - pos.x, r.z - pos.z).length() < RESERVED_CLEARANCE_M:
					reason = "reserved_slot"
			for f in fuel_positions:
				if Vector2(f.x - pos.x, f.z - pos.z).length() < FUEL_STATION_CLEARANCE_M:
					reason = "fuel_station"
			if net != null and not net.find_nearest_lane(pos, Vector3.ZERO, LANE_CLEARANCE_M).is_empty():
				reason = "traffic_lane"
			for other in _slots:
				if (other["position"] as Vector3).distance_to(pos) < SLOT_MIN_SPACING_M:
					reason = "overlap"
			if reason != "":
				rejected_slots.append({"facility_id": def.facility_id, "position": pos, "reason": reason})
				continue
			_slots.append({"facility_id": def.facility_id, "position": pos, "yaw_deg": v.z})
	return _slots


func get_slot_count() -> int:
	return _slots.size()


func spawn(count: int, profile: VehicleLightProfile, accidents: AccidentManager, ground_exclude: Array[RID]) -> void:
	clear()
	accident_manager_ref = accidents
	for i in range(mini(count, _slots.size())):
		var slot: Dictionary = _slots[i]
		var car := AIVehicle.new()
		car.configure("parked_%02d" % i, PARKED_COLORS[i % PARKED_COLORS.size()], profile, true, 1050.0)
		car.ground_exclude = ground_exclude
		car.set_meta("facility_id", slot["facility_id"])
		add_child(car)
		car.global_transform = Transform3D(Basis(Vector3.UP, deg_to_rad(float(slot["yaw_deg"]))), (slot["position"] as Vector3) + Vector3.UP * 0.02)
		car.sleeping = true
		if accidents != null:
			accidents.register_vehicle(car.vehicle_id, car, "parked_vehicle", car.damage)
		vehicles.append(car)


func clear() -> void:
	for car in vehicles:
		if is_instance_valid(car):
			if accident_manager_ref != null:
				accident_manager_ref.unregister_vehicle(car.vehicle_id)
			car.queue_free()
	vehicles.clear()


func get_debug_state() -> Dictionary:
	var list: Array[Dictionary] = []
	for car in vehicles:
		if is_instance_valid(car):
			list.append({"id": car.vehicle_id, "facility": car.get_meta("facility_id", ""), "position": car.global_position, "disabled": car.is_disabled()})
	return {"count": list.size(), "slots": _slots.size(), "rejected": rejected_slots.size(), "vehicles": list}
