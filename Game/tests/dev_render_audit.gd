## 開発用の描画負荷の見積り（自動テストではない）。ヘッドレスでは GPU 時間は測れないので、
## 描画コストの代理指標（可視メッシュ・サーフェス数 ≒ ドローコール、影を落とすメッシュ、ライト、透明マテリアル）を
## 「カメラの視錐台内」と「全体」で数え、カテゴリ別に出す。実機の FPS は F5 デバッグコンソールの「描画性能」で測る。
## 実行: Game で `godot --headless --path . --fixed-fps 60 --script res://tests/dev_render_audit.gd`
extends SceneTree


func _init() -> void:
	var w = (load("res://scenes/world/main_test_world.tscn") as PackedScene).instantiate()
	get_root().add_child(w)
	for i in range(600):
		await physics_frame
	var cam: Camera3D = get_root().get_viewport().get_camera_3d()
	print("AUDIT camera=%s" % [cam])
	var cats: Dictionary = {}
	var lights: Array[String] = []
	var total_nodes: int = 0
	_walk(get_root(), cam, cats, lights)
	for n in cats.keys():
		var c: Dictionary = cats[n]
		print("AUDIT %-28s meshes=%4d (in_view=%4d) surfaces=%4d (in_view=%4d) shadow_casters_in_view=%4d transparent=%3d" % [n, c["meshes"], c["m_view"], c["surf"], c["s_view"], c["shadow_view"], c["transp"]])
	for l in lights:
		print("AUDIT light " + l)
	var env: Environment = (w.get_node_or_null("WorldEnvironment") as WorldEnvironment).environment if w.get_node_or_null("WorldEnvironment") != null else null
	print("AUDIT env=%s" % [env])
	print("AUDIT viewport msaa3d=%d scaling_3d=%.2f" % [get_root().msaa_3d, get_root().scaling_3d_scale])
	quit()


func _top(n: Node) -> String:
	var p: Node = n
	var chain: Array[String] = []
	while p != null and p != get_root():
		chain.push_front(p.name)
		p = p.get_parent()
	if chain.size() >= 3:
		return "%s/%s" % [chain[1], chain[2]]
	return "/".join(chain)


func _walk(n: Node, cam: Camera3D, cats: Dictionary, lights: Array[String]) -> void:
	if n is Light3D:
		var l := n as Light3D
		lights.append("%s %s energy=%.2f shadow=%s visible=%s" % [l.get_class(), n.get_path(), l.light_energy, l.shadow_enabled, l.is_visible_in_tree()])
		if l is DirectionalLight3D:
			var d := l as DirectionalLight3D
			lights.append("   dir shadow_mode=%d max_dist=%.0f split1=%.2f blur=%.2f" % [d.directional_shadow_mode, d.directional_shadow_max_distance, d.directional_shadow_split_1, d.shadow_blur])
	if n is MeshInstance3D and (n as MeshInstance3D).is_visible_in_tree():
		var m := n as MeshInstance3D
		var key: String = _top(n)
		if not cats.has(key):
			cats[key] = {"meshes": 0, "m_view": 0, "surf": 0, "s_view": 0, "shadow_view": 0, "transp": 0}
		var c: Dictionary = cats[key]
		var sc: int = m.mesh.get_surface_count() if m.mesh != null else 0
		c["meshes"] += 1
		c["surf"] += sc
		var inview: bool = cam != null and cam.is_position_in_frustum(m.global_transform * m.get_aabb().get_center())
		var dist: float = cam.global_position.distance_to(m.global_position) if cam != null else 0.0
		if inview:
			c["m_view"] += 1
			c["s_view"] += sc
			if m.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF and dist < 150.0:
				c["shadow_view"] += sc
		if m.material_override is BaseMaterial3D and (m.material_override as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			c["transp"] += 1
	for ch in n.get_children():
		_walk(ch, cam, cats, lights)
