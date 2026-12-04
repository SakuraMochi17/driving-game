# TECHNICAL_DESIGN.md — 技術設計・アーキテクチャ方針

> **位置づけ**: 本書は現時点の技術方針・正式採用したエンジン構成・アーキテクチャおよび未決定事項を整理したドキュメントです。Windows 実機での `v0.0.1` プレイテスト成功を受け、**Godot Engine `4.7.2-stable`（Standard 版）+ GDScript を正式採用**しました。

## 1. 確定している開発体制・前提

- **ソース・仕様の本拠地**: Linux 開発サーバー（Ubuntu 26.04.1 LTS）
- **実行・3D 描画・プレイテスト環境**: Windows PC（Linux サーバー上でのリアルタイム 3D 描画は行わない）
- **バージョン管理**: Git（`main` + 機能ブランチ、`SakuraMochi17/driving-game` Private）+ Git LFS
- **開発手法**: AI 支援（バイブコーディング）を中心に、仕様書ファースト・小単位・モジュール分割で進める
- **ファイル同期**: 現時点では Git（GitHub プライベートリポジトリ + Git LFS）のみを使用（Syncthing は未導入）
- **空間スケール**: **1 Godot Unit = 1m** を基本とする

## 2. 正式採用したゲームエンジン・開発体制

### 2.1 採用構成（正式決定）

| 項目 | 構成 |
| :--- | :--- |
| エンジン | **Godot Engine `4.7.2-stable`**（Standard 版・非 .NET 版） |
| 開発言語 | **GDScript** |
| 開発・自動テスト拠点 | Linux 開発サーバー（AI 開発 + ヘッドレス自動テスト） |
| 同期・バージョン管理 | GitHub Private リポジトリ（`SakuraMochi17/driving-game`）+ Git LFS |
| 実行・プレイテスト | Windows PC 実機 |
| レンダラー | **Compatibility Renderer (`gl_compatibility`)**（初期プロトタイプ〜v0.0.5 継続。将来必要に応じて `Forward+` を検討） |
| 基準マイルストーン | `v0.0.1` タグ・`main` マージ完了、`v0.0.4` Windows 実機確認済み。現在 `feature/fuel-and-refueling` ブランチで `v0.0.5` 実装・自動テスト通過済み |

### 2.2 Godot 正式採用の理由

1. **Linux ヘッドレス開発・自動テストとの親和性**: 単一バイナリ（約 78MB）をユーザー領域（`$HOME/.local/opt/godot/`）へ `sudo` なしで配置でき、GUI / デスクトップ環境なしでリソースインポート・構文チェック・物理シミュレーションテストが完結する。
2. **Git / AI バイブコーディングとの相性**: シーン（`.tscn`）・リソース（`.tres`）・スクリプト（`.gd`）がすべて可読なテキスト形式であり、差分レビューや AI による編集が容易。
3. **Windows 実機検証での良好な結果**: `v0.0.1` の Windows プレイテストで正常起動・描画・基本操作・後方追従カメラの良好な動作を確認できた。
4. **軽量・ライセンスリスクなし**: MIT ライセンスであり、ランタイム課金やアカウント強制がない。

### 2.3 Unity 等への変更可能性を残す設計

- ゲーム構想・仕様書（`Docs/*.md`）はエンジン非依存のまま維持する。
- 車両諸元・入力・物理制御・表示・カメラ・HUD・ワールド管理を責務ごとに分離し、仮に他エンジンへ移行する場合でもデータモデルと設計指針を再利用できる構造とする。

## 3. アーキテクチャ設計の基本方針

### 3.1 モジュール分離（v0.0.2〜v0.0.5 実装済み構造）

- **車両諸元（`Game/scripts/vehicle/vehicle_specs.gd`, `Game/resources/vehicles/*.tres`）**:
  - 物理計算に使用する項目（重量、最大出力、最大トルク、駆動方式、最大操舵角、速度感応ステア減衰、アンチロール剛性・減衰、転がり・空力抵抗係数、駆動力スケールなど）と、動力源・エネルギー項目（パワートレイン種別 `GASOLINE / HEV / PHEV / BEV`、燃料タンク容量、基準燃費、バッテリー容量、基準電費、サウンドプロファイル ID）を明確に分離して保持する。将来的に車種ごとの加速性能・燃費差もリソース差し替えで表現できる。
- **入力処理（`Game/scripts/vehicle/vehicle_input_state.gd`, `vehicle_input_handler.gd`）**:
  - Godot の `InputMap` を一元管理しつつ、外部入力注入インターフェースを備えることで、ヘッドレス自動テストおよび将来の交通 AI 制御と共通化できるようにする。
  - `v0.0.5` で Xbox 系ゲームパッド基準のアナログ入力（アクセル `0..1`・ブレーキ `0..1`・操舵 `-1..+1`）、デッドゾーン＋再スケーリング（トリガー `0.06` / 左スティック `0.12`）、キーボード⇔ゲームパッド自動切替（`get_active_input_device()`）、および `Input.joy_connection_changed` による切断時入力即時ゼロリセットを実装。`VehicleController.get_input_debug_state()` 経由でデバッグ HUD にリアルタイム出力できる。ステアリングコントローラー（ハンコン）の本格対応は将来拡張とする。
- **車両物理制御（`Game/scripts/vehicle/vehicle_controller.gd`）**:
  - Godot 標準の `VehicleBody3D` / `VehicleWheel3D` に加え、接地輪割合に応じたスタビライザー相当のアンチロール復元トルクおよびロール角速度ダンピングを実装（回転軸の強制固定は行わず自然なロールと衝突横転の可能性を維持）。
  - カメラ・HUD・ワールド管理・施設に対しては `get_speed_kmh()` / `get_display_speed_kmh()` / `get_shift_state()` / `get_trip_km()` / `get_fuel_system()` / `set_refueling_locked()` / `get_input_debug_state()` / `get_driver_view_transform()` 等の公開メソッド経由でのみ接続し、**将来的に独自のレイキャスト車両物理へ置き換えやすい構造**にしている。
- **表示処理（`Game/scripts/vehicle/vehicle_visuals.gd`）**:
  - 車体・車輪・ライト・簡易インテリア（ダッシュボード・メーターフード・操舵連動ステアリングホイール）の描画を物理制御から分離。
  - **表示レイヤー分離**: `Layer 1`（共通描画：ボディ、ボンネット、屋根、ピラー、簡易内装、車輪）と `Layer 2`（後方追従カメラ専用の半透明ガラス等）に分離し、運転席視点の視界遮蔽を防止している。
- **カメラ（`Game/scripts/player/follow_camera.gd`, `compact_car.tscn` 内 `DriverSeatMarker/DriverCameraRig/DriverCamera`）**:
  - 後方追従カメラ（`Chase`）は車両と独立配置して滑らかに追従する。
  - 運転席カメラ（`Driver`）は車両ローカルの専用アンカー（`DriverSeatMarker/DriverCameraRig/DriverCamera`）に固定配置し、視点切替時にアクティブカメラを切り替えることで遅延追従・物理/描画フレーム差による振動を排除。将来の首振り・ミラー確認・頭部揺れは `DriverCameraRig` のローカルオフセットで拡張可能。
- **パワートレイン・変速機・燃料・サウンドのモジュール分離（v0.0.4〜v0.0.5）**:
  - `Game/scripts/vehicle/powertrain/`: `PowertrainBase` / `GasolineEngine`、`TransmissionBase` / `AutomaticTransmission` に加え、`v0.0.5` で `FuelSystem`（`fuel_system.gd`、`FuelType { GASOLINE, DIESEL, HYBRID_GASOLINE, ELECTRIC }`）を独立モジュールとして追加。将来のディーゼル / HEV / シリーズ式ハイブリッド / PHEV / BEV および CVT / MT / 電動車減速機構へ差し替え可能な構造を維持。
  - `AutomaticTransmission` はギア別車速・回転数マップ、アクセル開度平滑化、全開保持キックダウン判定、平坦巡航バイアス、停止時即 D1 復帰を備え、キーボード（0%/100%）とアナログペダル双方で自然に動作する。
  - `Game/scripts/vehicle/audio/vehicle_audio_controller.gd`: 現段階は `AudioStreamGenerator` による完全プロシージャル合成（外部音源不要・ライセンス問題なし）を維持しつつ、将来の実車録音音源・車種固有音源への差し替えに対応できる `VehicleSpecs.sound_profile_id` 設計を維持している。
- **速度表示・灯火類の分離（v0.0.3〜v0.0.4）**:
  - 物理速度（`get_speed_kmh()`）と HUD 表示補正速度（`get_display_speed_kmh()`：水平速度ベースのヒステリシス停止判定）を分離し、停車時のサスペンション微振動による `0↔1 km/h` ちらつきとトリップ誤加算を防止。
  - 物理制動力と灯火類制御を分離し、フットブレーキ・パーキングブレーキ単独・併用・後退を区別するとともに、将来の EV 回生ブレーキ / ACC 減速からの点灯要求フック（`set_assist_brake_light_request()`）を用意している。
- **ワールド構造・施設・経済/時間連携・ポーズ制御（v0.0.5）**:
  - 道路・坂道・建物・障害物・簡易ガソリンスタンド（`TestWorldBuilder`）を再利用可能な生成関数で構成し、将来のチャンク分割読み込みを意識した `WorldChunk_0_0` 配下に配置する。
  - `Game/scripts/world/fuel_station.gd`（`FuelStation`）は、給油エリア判定・給油 5 条件・シミュレーション時間ベース給油セッション・車両ロック制御を担うとともに、将来の所持金・時間システムを疎結合に接続するためのシグナル（`refuel_started`, `refuel_progress_updated`, `refuel_completed`, `refuel_cancelled`）およびオプションコールバックフック（`payment_validator`, `economy_settlement_hook`, `time_advance_hook`）を提供する。
  - **ポーズ境界の明示**: `WorldManager` と `DrivingHud` のみ `PROCESS_MODE_ALWAYS` を維持し、`PlayerVehicle`・`TestWorldGeometry`（配下の `FuelStation` 含む）・`FollowCamera` へ `PROCESS_MODE_PAUSABLE` を明示設定することで、ポーズ中の物理演算・燃料消費・給油進行の完全停止を保証する。
- **HUD・給油 UI・デバッグ表示（`Game/scripts/ui/driving_hud.gd`, `driving_hud.tscn`）**:
  - 速度・RPM・シフト・ギア・エンジン状態に加え、`v0.0.5` で燃料計・瞬間燃費（停車時 `L/h`・燃料カット時 `FUEL CUT`）・平均燃費・推定航続距離・残量警告・給油エリア案内バナー・給油 UI パネル・デバッグ入力状態（開度 %・操舵・デバイス名）・開発用消費倍率表示を統合。1280×720 解像度でパネル同士が重ならないレイアウトへ調整済み。

## 4. 既知の制約と将来の技術課題

### 4.1 Godot 標準 `VehicleBody3D` の制約
- `VehicleBody3D` は簡易なレイキャスト式サスペンション・簡易摩擦モデルであり、高速域のスリップ特性・縁石乗り上げ・ドリフト挙動・細かなサスペンションチューニングには限界がある。
- 対策: 運転フィールの要求水準が高まった段階で、`RigidBody3D` + 自前 4 輪レイキャスト（または専用プラグイン）へ `VehicleController` の内部実装を差し替える。

### 4.2 広大なオープンワールドにおける浮動小数点精度（広域座標問題）
- 標準ビルドの Godot（単精度 32-bit `float`）では、原点から数 km（目安として 4〜8 km 以上）離れると座標精度の低下により、メッシュのジッター（揺れ）・物理演算の不安定化・シャドウのちらつきが発生する。
- 対策候補（福島県モデル広域マップ実装前に選定）:
  1. **Floating Origin（原点シフト）**: プレイヤー車両が一定距離（例: 1〜2 km）移動するたびにワールド全体を原点付近へ再配置する。
  2. **ダブル精度（64-bit `float`）ビルドの検討**: Godot の `precision=double` カスタムビルド（配布・互換性コストとの比較が必要）。

### 4.3 マップ分割読み込み（チャンクストリーミング）
- 広域マップを単一シーンに載せるとメモリ・描画負荷が増大する。
- 対策: 500m〜1km 四方のチャンク単位で `ResourceLoader.load_threaded_request()` による非同期ロード/アンロードと LOD（遠景簡易メッシュ）を組み合わせる設計を想定する。

### 4.4 レンダラーの将来選択
- 初期プロトタイプは Windows PC 環境の互換性を優先し `Compatibility Renderer` を採用している。Windows 実機での性能・描画確認後、必要に応じて `Forward+` への移行を検討する。

## 5. 未決定事項（今後検討・合意が必要）

- **広域座標対策の方式**（Floating Origin vs ダブル精度ビルド）
- **物理エンジンの選択**（Godot デフォルト vs Jolt Physics 等の検証）
- **車両物理モデルの最終方針**（`VehicleBody3D` 継続チューニング vs 独自レイキャスト車両物理）
- **地形・道路アセット制作パイプライン**（ハイトマップ・スプライン道路生成・Blender 連携）
- **セーブデータのフォーマット**（JSON / SQLite / Godot ConfigFile・Resource）
- **ステアリングコントローラー（ハンコン）の本格対応方針**（FFB・900° 舵角・ペダル軸校正・対応機種範囲）
- **車両サウンドの本格音源方式**（録音サンプル・クロスフェード合成・車種別プロファイルの制作パイプライン）
