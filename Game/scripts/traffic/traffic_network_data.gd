class_name TrafficNetworkData
extends Resource
## 交通ネットワークの補助データ（TRAFFIC_SYSTEM.md §2）。
## 車線そのものは TestWorldBuilder の道路区間から自動生成し、ここには道路データだけでは決まらない
## 「交差点の種類・優先道路」「横断歩道」「歩行経路」「交通量の初期値」だけを置く。

@export_group("Junctions")
## { id, center: Vector3, radius_m, control: "all_way_stop" / "priority", priority_roads: Array[String] }
@export var junctions: Array[Dictionary] = []
## 行き止まりで U ターンさせる際に車線端を手前へ詰める距離 [m]
@export var dead_end_trim_m: float = 8.0

@export_group("Pedestrians")
## 歩行経路ノード（ワールド座標、y = 0）
@export var ped_nodes: Array[Vector3] = []
## 歩行経路エッジ Vector3i(a, b, flag)。flag: 0 = 歩道、1 = 横断歩道（縞模様を追加表示）、2 = 横断歩道（既存の縞模様あり）
@export var ped_edges: Array[Vector3i] = []
## 施設周辺の待機点（ped_nodes の添字）。施設入口前の歩行経路終端で、駐車枠・予約駐車位置を避けた位置に置く
@export var ped_idle_nodes: Array[int] = []
## 歩道として舗装表示する幅 [m]（見た目のみ、衝突なし）
@export var sidewalk_visual_width_m: float = 1.1

@export_group("Default Volume")
@export var default_moving_vehicles: int = 8
@export var default_pedestrians: int = 12
@export var default_parked_vehicles: int = 6
