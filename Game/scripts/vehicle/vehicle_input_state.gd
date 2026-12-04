class_name VehicleInputState
extends RefCounted
## 車両制御へ渡す正規化済み入力状態（v0.0.5: キーボード＋ゲームパッドのアナログ値対応）
## S キーの自動後退仕様を廃止し、フットブレーキ専用（foot_brake）へ分離した。

## アクセル (0.0 〜 1.0)
var throttle: float = 0.0
## フットブレーキ (0.0 〜 1.0)
var foot_brake: float = 0.0
## ステアリング (-1.0 = 右, +1.0 = 左; Godot VehicleBody3D 準拠)
var steer: float = 0.0
## パーキングブレーキ（Space / ゲームパッド X、P レンジのパーキングロックとは独立）
var handbrake: bool = false
## 直近に使用された入力デバイス名 ("Keyboard" / "Gamepad")
var input_device: String = "Keyboard"


func reset() -> void:
	throttle = 0.0
	foot_brake = 0.0
	steer = 0.0
	handbrake = false
