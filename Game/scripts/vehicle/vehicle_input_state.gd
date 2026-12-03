class_name VehicleInputState
extends RefCounted
## 車両制御へ渡す正規化済み入力状態
## プレイヤー操作（InputMap）と自動テスト / 将来の交通 AI からの入力注入を共通化する。

## アクセル (0.0 〜 1.0)
var throttle: float = 0.0
## ブレーキ / 後退 (0.0 〜 1.0)
var brake_reverse: float = 0.0
## ステアリング (-1.0 = 右, +1.0 = 左; Godot VehicleBody3D 準拠)
var steer: float = 0.0
## パーキングブレーキ
var handbrake: bool = false


func reset() -> void:
	throttle = 0.0
	brake_reverse = 0.0
	steer = 0.0
	handbrake = false
