class_name InputPromptDb
extends RefCounted
## InputMap のアクションから、デバイス別の操作案内（キー名・ボタン形状）を引く（Phase 9-E 実機フィードバック補修）。
## キーやボタンを UI 側へハードコードせず、project.godot の InputMap を正本にする。
## 返す glyph は Dictionary: { kind, label, color, text_color, dir }
##   kind: key（キーボード） / mouse / face（A・B・X・Y 円形） / shoulder（LB・RB） / trigger（LT・RT）
##         / stick（LS・RS・L3・R3） / dpad（十字キー、dir で方向） / menu（View・Menu）
## InputMap にない操作（移動・操舵・見回し）は「@」で始まる疑似アクションで表す。

const PSEUDO_MOVE: String = "@move"
const PSEUDO_STEER: String = "@steer"
const PSEUDO_LOOK: String = "@look"

const FACE_COLORS: Dictionary = {
	"A": Color(0.24, 0.62, 0.32),
	"B": Color(0.80, 0.27, 0.25),
	"X": Color(0.22, 0.45, 0.85),
	"Y": Color(0.90, 0.74, 0.16),
}
const NEUTRAL_COLOR: Color = Color(0.42, 0.44, 0.48)
const KEY_COLOR: Color = Color(0.10, 0.11, 0.13)

## 文中に操作キーを含む翻訳キー → 埋め込むアクション（文中の %s に現在デバイスの表記が入る）
const TEXT_ACTIONS: Dictionary = {
	"FEEDBACK_PRESS_BRAKE_FOR_P": "drive_brake",
	"FEEDBACK_ENGINE_START_NEED_BRAKE": "drive_brake",
	"REFUEL_ERR_ENGINE_ON": "engine_toggle",
	"FEEDBACK_RESET_DISABLED_ON_FOOT": "vehicle_reset",
	"REFUEL_IN_PROGRESS_CLOSE_BLOCK": "ui_cancel",
	"FACILITY_SERVICE_VEHICLE_ONLY": "refuel_menu",
}

const KEY_LABEL_OVERRIDES: Dictionary = {
	"Up": "↑", "Down": "↓", "Left": "←", "Right": "→",
	"Escape": "Esc", "Enter": "Enter", "Space": "Space", "Shift": "Shift",
}


static func is_gamepad(device: String) -> bool:
	return device == InputDeviceTracker.DEVICE_GAMEPAD


## アクションのグリフ（見つからなければ空 Dictionary）
static func glyph_for(action: String, device: String) -> Dictionary:
	var pad: bool = is_gamepad(device)
	match action:
		PSEUDO_MOVE:
			return _stick("LS") if pad else _key(_key_text_for("walk_forward") + _key_text_for("walk_left") + _key_text_for("walk_back") + _key_text_for("walk_right"))
		PSEUDO_STEER:
			return _stick("LS") if pad else _key(_key_text_for("drive_steer_left") + " " + _key_text_for("drive_steer_right"))
		PSEUDO_LOOK:
			return _stick("RS") if pad else {"kind": "mouse", "label": "", "color": KEY_COLOR, "text_color": Color.WHITE, "dir": ""}
	if not InputMap.has_action(action):
		return {}
	for ev in InputMap.action_get_events(action):
		if pad:
			if ev is InputEventJoypadButton:
				return _pad_button((ev as InputEventJoypadButton).button_index)
			if ev is InputEventJoypadMotion:
				return _pad_axis((ev as InputEventJoypadMotion).axis, (ev as InputEventJoypadMotion).axis_value)
		else:
			if ev is InputEventKey:
				return _key(_key_label(ev as InputEventKey))
			if ev is InputEventMouseButton:
				return {"kind": "mouse", "label": _mouse_label((ev as InputEventMouseButton).button_index), "color": KEY_COLOR, "text_color": Color.WHITE, "dir": ""}
	return {}


## 翻訳して、文中の操作キーを現在デバイスの表記にする（対象外のキーは tr と同じ）
static func tr_input(key: String) -> String:
	var t: String = TranslationServer.translate(key)
	if TEXT_ACTIONS.has(key) and t.contains("%s"):
		return t % text_now(str(TEXT_ACTIONS[key]))
	return t


## 通知文などテキストに埋め込む短い表記（例: "S" / "LT" / "十字↑"）。
## そのデバイスに割り当てがない操作（例: パッドの道路復帰）はキーボードの表記を返す
static func text_for(action: String, device: String) -> String:
	var g: Dictionary = glyph_for(action, device)
	if g.is_empty() and is_gamepad(device):
		g = glyph_for(action, InputDeviceTracker.DEVICE_KEYBOARD)
	if g.is_empty():
		return "?"
	if str(g["kind"]) == "mouse":
		var lbl: String = str(g["label"])
		return TranslationServer.translate("INPUT_MOUSE") + (" " + lbl if lbl != "" else "")
	if str(g["kind"]) == "dpad":
		return TranslationServer.translate("INPUT_DPAD") + _dpad_arrow(str(g["dir"]))
	return str(g["label"])


## 現在の案内デバイスでのテキスト表記
static func text_now(action: String) -> String:
	return text_for(action, InputDeviceTracker.current_device())


static func _key_text_for(action: String) -> String:
	if not InputMap.has_action(action):
		return ""
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			return _key_label(ev as InputEventKey)
	return ""


static func _key_label(k: InputEventKey) -> String:
	var code: Key = k.keycode if k.keycode != KEY_NONE else k.physical_keycode
	var s: String = OS.get_keycode_string(code)
	return str(KEY_LABEL_OVERRIDES.get(s, s))


static func _mouse_label(index: int) -> String:
	match index:
		MOUSE_BUTTON_LEFT:
			return "L"
		MOUSE_BUTTON_RIGHT:
			return "R"
		MOUSE_BUTTON_MIDDLE:
			return "M"
	return str(index)


static func _key(label: String) -> Dictionary:
	return {"kind": "key", "label": label, "color": KEY_COLOR, "text_color": Color.WHITE, "dir": ""}


static func _stick(label: String) -> Dictionary:
	return {"kind": "stick", "label": label, "color": NEUTRAL_COLOR, "text_color": Color.WHITE, "dir": ""}


static func _pad_button(index: int) -> Dictionary:
	match index:
		JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y:
			var l: String = ["A", "B", "X", "Y"][index]
			var tc: Color = Color(0.1, 0.1, 0.1) if l == "Y" else Color.WHITE
			return {"kind": "face", "label": l, "color": FACE_COLORS[l], "text_color": tc, "dir": ""}
		JOY_BUTTON_LEFT_SHOULDER:
			return {"kind": "shoulder", "label": "LB", "color": NEUTRAL_COLOR, "text_color": Color.WHITE, "dir": ""}
		JOY_BUTTON_RIGHT_SHOULDER:
			return {"kind": "shoulder", "label": "RB", "color": NEUTRAL_COLOR, "text_color": Color.WHITE, "dir": ""}
		JOY_BUTTON_LEFT_STICK:
			return _stick("L3")
		JOY_BUTTON_RIGHT_STICK:
			return _stick("R3")
		JOY_BUTTON_BACK:
			return {"kind": "menu", "label": "View", "color": NEUTRAL_COLOR, "text_color": Color.WHITE, "dir": ""}
		JOY_BUTTON_START:
			return {"kind": "menu", "label": "Menu", "color": NEUTRAL_COLOR, "text_color": Color.WHITE, "dir": ""}
		JOY_BUTTON_DPAD_UP:
			return {"kind": "dpad", "label": "", "color": NEUTRAL_COLOR, "text_color": Color.WHITE, "dir": "up"}
		JOY_BUTTON_DPAD_DOWN:
			return {"kind": "dpad", "label": "", "color": NEUTRAL_COLOR, "text_color": Color.WHITE, "dir": "down"}
		JOY_BUTTON_DPAD_LEFT:
			return {"kind": "dpad", "label": "", "color": NEUTRAL_COLOR, "text_color": Color.WHITE, "dir": "left"}
		JOY_BUTTON_DPAD_RIGHT:
			return {"kind": "dpad", "label": "", "color": NEUTRAL_COLOR, "text_color": Color.WHITE, "dir": "right"}
	return {"kind": "shoulder", "label": "#%d" % index, "color": NEUTRAL_COLOR, "text_color": Color.WHITE, "dir": ""}


static func _pad_axis(axis: int, value: float) -> Dictionary:
	match axis:
		JOY_AXIS_TRIGGER_LEFT:
			return {"kind": "trigger", "label": "LT", "color": NEUTRAL_COLOR, "text_color": Color.WHITE, "dir": ""}
		JOY_AXIS_TRIGGER_RIGHT:
			return {"kind": "trigger", "label": "RT", "color": NEUTRAL_COLOR, "text_color": Color.WHITE, "dir": ""}
		JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y:
			return _stick("LS")
	return _stick("RS")


static func _dpad_arrow(dir: String) -> String:
	match dir:
		"up":
			return "↑"
		"down":
			return "↓"
		"left":
			return "←"
		"right":
			return "→"
	return ""
