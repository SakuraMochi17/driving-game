class_name VehicleInputState
extends RefCounted
## 車両制御へ渡す正規化済み入力状態（v0.0.7: キーボードアクセル補正・トグル式パーキングブレーキ対応）
## S キーの自動後退仕様を廃止し、フットブレーキ専用（foot_brake）へ分離済み。

## アクセル (0.0 〜 1.0; キーボード時は補正済み開度、ゲームパッド/外部入力時はアナログ値そのまま)
var throttle: float = 0.0
## フットブレーキ (0.0 〜 1.0)
var foot_brake: float = 0.0
## ステアリング (-1.0 = 右, +1.0 = 左; Godot VehicleBody3D 準拠)
var steer: float = 0.0
## パーキングブレーキ（Space / ゲームパッド X のトグル状態を反映、P レンジのパーキングロックとは独立）
var handbrake: bool = false
## 直近に使用された入力デバイス名 ("Keyboard" / "Gamepad")
var input_device: String = "Keyboard"
## キーボードデジタルアクセル補正が適用中かどうか（デバッグ・テスト検証用）
var keyboard_throttle_active: bool = false


func reset() -> void:
	throttle = 0.0
	foot_brake = 0.0
	steer = 0.0
	handbrake = false
	keyboard_throttle_active = false
