class_name PedestrianNetwork
extends RefCounted
## 歩行経路（TRAFFIC_SYSTEM.md §3）。TrafficNetworkData の歩行ノード・エッジから作るグラフ。
## エッジ種別：0 = 歩道、1 = 横断歩道（縞模様を追加表示）、2 = 横断歩道（既存の縞模様）。

const FLAG_SIDEWALK: int = 0
const FLAG_CROSSWALK_NEW: int = 1
const FLAG_CROSSWALK_EXISTING: int = 2

var nodes: Array[Vector3] = []
## edge: { a, b, flag, length }
var edges: Array[Dictionary] = []
## node -> Array[edge_index]
var adjacency: Array[Array] = []
var idle_nodes: Array[int] = []


static func from_data(data: TrafficNetworkData) -> PedestrianNetwork:
	var net := PedestrianNetwork.new()
	if data == null:
		return net
	for p in data.ped_nodes:
		net.nodes.append(Vector3(p.x, 0.0, p.z))
		net.adjacency.append([])
	for e in data.ped_edges:
		if e.x < 0 or e.y < 0 or e.x >= net.nodes.size() or e.y >= net.nodes.size():
			continue
		var idx: int = net.edges.size()
		net.edges.append({"a": e.x, "b": e.y, "flag": e.z, "length": net.nodes[e.x].distance_to(net.nodes[e.y])})
		net.adjacency[e.x].append(idx)
		net.adjacency[e.y].append(idx)
	for i in data.ped_idle_nodes:
		if i >= 0 and i < net.nodes.size() and not net.adjacency[i].is_empty():
			net.idle_nodes.append(i)
	return net


func is_crosswalk(edge_index: int) -> bool:
	return edge_index >= 0 and edge_index < edges.size() and int(edges[edge_index]["flag"]) != FLAG_SIDEWALK


func edge_between(a: int, b: int) -> int:
	for ei in adjacency[a]:
		var e: Dictionary = edges[ei]
		if (int(e["a"]) == a and int(e["b"]) == b) or (int(e["a"]) == b and int(e["b"]) == a):
			return int(ei)
	return -1


func connected_nodes() -> Array[int]:
	var out: Array[int] = []
	for i in range(nodes.size()):
		if not adjacency[i].is_empty():
			out.append(i)
	return out


## Dijkstra（ノード数が少ないので単純実装）。到達不能なら空配列。
func find_path(from_node: int, to_node: int) -> Array[int]:
	var n: int = nodes.size()
	var dist: Array[float] = []
	var prev: Array[int] = []
	var done: Array[bool] = []
	dist.resize(n)
	prev.resize(n)
	done.resize(n)
	for i in range(n):
		dist[i] = INF
		prev[i] = -1
		done[i] = false
	dist[from_node] = 0.0
	for _iter in range(n):
		var u: int = -1
		var best: float = INF
		for i in range(n):
			if not done[i] and dist[i] < best:
				best = dist[i]
				u = i
		if u < 0 or u == to_node:
			break
		done[u] = true
		for ei in adjacency[u]:
			var e: Dictionary = edges[ei]
			var w: int = int(e["b"]) if int(e["a"]) == u else int(e["a"])
			var nd: float = dist[u] + float(e["length"]) + (6.0 if int(e["flag"]) != FLAG_SIDEWALK else 0.0)
			if nd < dist[w]:
				dist[w] = nd
				prev[w] = u
	var path: Array[int] = []
	if dist[to_node] == INF:
		return path
	var c: int = to_node
	while c >= 0:
		path.push_front(c)
		c = prev[c]
	return path


func nearest_node(p: Vector3) -> int:
	var best: int = -1
	var best_d: float = INF
	for i in range(nodes.size()):
		if adjacency[i].is_empty():
			continue
		var d: float = Vector2(nodes[i].x - p.x, nodes[i].z - p.z).length()
		if d < best_d:
			best_d = d
			best = i
	return best


## 歩道・横断歩道の簡易表示（衝突なし）。追加分の横断歩道には縞模様を描く。
func build_visuals(parent: Node3D, sidewalk_width_m: float) -> Node3D:
	var root := Node3D.new()
	root.name = "PedestrianPaths"
	parent.add_child(root)
	var walk_mat := StandardMaterial3D.new()
	walk_mat.albedo_color = Color(0.62, 0.60, 0.56)
	walk_mat.roughness = 0.95
	var stripe_mat := StandardMaterial3D.new()
	stripe_mat.albedo_color = Color(0.92, 0.92, 0.90)
	stripe_mat.roughness = 0.7
	for i in range(edges.size()):
		var e: Dictionary = edges[i]
		var a: Vector3 = nodes[int(e["a"])]
		var b: Vector3 = nodes[int(e["b"])]
		var flag: int = int(e["flag"])
		var dir: Vector3 = b - a
		var length: float = dir.length()
		if length < 0.1:
			continue
		var yaw: float = atan2(dir.x, dir.z)
		if flag == FLAG_SIDEWALK:
			var mi := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(sidewalk_width_m, 0.02, length)
			mi.mesh = bm
			mi.material_override = walk_mat
			mi.position = (a + b) * 0.5 + Vector3.UP * 0.008
			mi.rotation.y = yaw
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(mi)
		elif flag == FLAG_CROSSWALK_NEW:
			var count: int = int(length / 1.0)
			for k in range(1, count):
				var mi := MeshInstance3D.new()
				var bm := BoxMesh.new()
				bm.size = Vector3(2.4, 0.01, 0.45)
				mi.mesh = bm
				mi.material_override = stripe_mat
				mi.position = a + dir * (float(k) / float(count)) + Vector3.UP * 0.034
				mi.rotation.y = yaw
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				root.add_child(mi)
	return root
