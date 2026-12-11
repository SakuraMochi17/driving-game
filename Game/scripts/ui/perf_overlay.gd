class_name PerfOverlay
extends CanvasLayer
## FPS・フレーム時間・描画統計の重ね表示（Phase 9-F 実機フィードバック）。
## 設定の「FPS 表示」とデバッグコンソールの「描画性能」から切り替える。更新は 0.5 秒ごと（毎フレーム文字列を作らない）。
## 描画統計（ドローコール・オブジェクト・プリミティブ）は RenderingServer のビューポート統計。ヘッドレスでは 0。

var label: Label
var detailed: bool = false
var _acc_t: float = 0.0
var _acc_n: int = 0
var _worst_ms: float = 0.0


func _ready() -> void:
	name = "PerfOverlay"
	layer = 110
	process_mode = Node.PROCESS_MODE_ALWAYS
	label = Label.new()
	label.position = Vector2(12, 8)
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", Color(0.85, 1.0, 0.85))
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.95))
	label.add_theme_constant_override("outline_size", 4)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(label)
	visible = false
	set_process(false)


func set_overlay_visible(v: bool) -> void:
	visible = v
	set_process(v)
	_acc_t = 0.0
	_acc_n = 0
	_worst_ms = 0.0


func _process(delta: float) -> void:
	_acc_t += delta
	_acc_n += 1
	_worst_ms = maxf(_worst_ms, delta * 1000.0)
	if _acc_t < 0.5:
		return
	var avg_ms: float = _acc_t / float(_acc_n) * 1000.0
	var txt: String = "%d FPS  (%.1f ms, worst %.1f ms)" % [int(round(1000.0 / maxf(avg_ms, 0.001))), avg_ms, _worst_ms]
	if detailed:
		var vp: RID = get_viewport().get_viewport_rid()
		var calls: int = int(RenderingServer.viewport_get_render_info(vp, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME))
		var objs: int = int(RenderingServer.viewport_get_render_info(vp, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_OBJECTS_IN_FRAME))
		var prims: int = int(RenderingServer.viewport_get_render_info(vp, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME))
		txt += "\ndraw calls %d / objects %d / primitives %d" % [calls, objs, prims]
		txt += "\nprocess %.1f ms / physics %.1f ms / nodes %d" % [Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))]
		var cam: Camera3D = get_viewport().get_camera_3d()
		txt += "\nvsync %s / shadow %s / scale %d%% / msaa %d / far %.0f m / max_fps %d" % [_vsync_name(), GraphicsSettings.current_shadow, int(round(get_viewport().scaling_3d_scale * 100.0)), get_viewport().msaa_3d, cam.far if cam != null else 0.0, Engine.max_fps]
	label.text = txt
	_acc_t = 0.0
	_acc_n = 0
	_worst_ms = 0.0


func _vsync_name() -> String:
	match DisplayServer.window_get_vsync_mode():
		DisplayServer.VSYNC_DISABLED:
			return "off"
		DisplayServer.VSYNC_ADAPTIVE:
			return "adaptive"
		DisplayServer.VSYNC_MAILBOX:
			return "mailbox"
	return "on"
