# TECHNICAL_DESIGN.md — 技術設計・アーキテクチャ方針

> **位置づけ**: 本書は現時点の技術方針・試験採用中のエンジン構成・未決定事項を整理したドキュメントです。現在 **Godot 4（GDScript）を試験採用中** であり、Windows PC でのプレイテスト結果をもとに正式採用または Unity 等への変更を判断します。

## 1. 確定している開発体制・前提

- **ソース・仕様の本拠地**: Linux 開発サーバー（Ubuntu 26.04.1 LTS）
- **実行・3D 描画・プレイテスト環境**: Windows PC（Linux サーバー上でのリアルタイム 3D 描画は行わない）
- **バージョン管理**: Git（`main` + 機能ブランチ、`SakuraMochi17/driving-game` Private）+ Git LFS
- **開発手法**: AI 支援（バイブコーディング）を中心に、仕様書ファースト・小単位・モジュール分割で進める
- **ファイル同期**: 現時点では Git（GitHub プライベートリポジトリ + Git LFS）のみを使用（Syncthing は未導入）
- **空間スケール**: **1 Godot Unit = 1m** を基本とする

## 2. 試験採用中のゲームエンジン（Phase 3 技術検証）

### 2.1 採用構成

| 項目 | 構成 |
| :--- | :--- |
| エンジン | **Godot Engine `4.7.2-stable`**（Standard 版・非 .NET 版） |
| 開発言語 | **GDScript** |
| レンダラー | **Compatibility Renderer (`gl_compatibility`)**（Windows PC の GPU 性能未確認のため安全側を選定） |
| 検証ブランチ | `prototype/godot`（Windows プレイテスト完了後に正式採用および `main` マージを判断） |

### 2.2 Godot 試験採用の理由

1. **Linux ヘッドレス開発・自動テストとの親和性**: 単一バイナリ（約 78MB）をユーザー領域（`$HOME/.local/opt/godot/`）へ `sudo` なしで配置でき、GUI / デスクトップ環境なしでリソースインポート・構文チェック・物理シミュレーションテストが完結する。
2. **Git / AI バイブコーディングとの相性**: シーン（`.tscn`）・リソース（`.tres`）・スクリプト（`.gd`）がすべて可読なテキスト形式であり、差分レビューや AI による編集が容易。
3. **軽量・ライセンスリスクなし**: MIT ライセンスであり、ランタイム課金やアカウント強制がない。

### 2.3 Unity 等への変更可能性を残す設計

- ゲーム構想・仕様書（`Docs/*.md`）はエンジン非依存のまま維持する。
- 車両諸元・入力・物理制御・表示・カメラ・HUD・ワールド管理を責務ごとに分離し、仮に他エンジンへ移行する場合でもデータモデルと設計指針を再利用できる構造とする。

## 3. アーキテクチャ設計の基本方針

### 3.1 モジュール分離（v0.0.1 実装済み構造）

- **車両諸元（`Game/scripts/vehicle/vehicle_specs.gd`, `Game/resources/vehicles/*.tres`）**:
  - 物理計算に使用する項目（重量、最大出力、最大トルク、駆動方式、最大操舵角など）と、将来用データ項目（パワートレイン種別 `GASOLINE / HEV / PHEV / BEV`、燃料タンク容量、基準燃費、バッテリー容量、基準電費）を明確に分離して保持する。
- **入力処理（`Game/scripts/vehicle/vehicle_input_state.gd`, `vehicle_input_handler.gd`）**:
  - Godot の `InputMap` を一元管理しつつ、外部入力注入インターフェースを備えることで、ヘッドレス自動テストおよび将来の交通 AI 制御と共通化できるようにする。
- **車両物理制御（`Game/scripts/vehicle/vehicle_controller.gd`）**:
  - v0.0.1 では Godot 標準の `VehicleBody3D` / `VehicleWheel3D` を使用。
  - カメラ・HUD・ワールド管理に対しては `get_speed_kmh()` / `get_shift_state()` / `get_trip_km()` / `get_driver_view_transform()` 等の公開メソッド経由でのみ接続し、**将来的に独自のレイキャスト車両物理やカスタムタイヤモデルへ置き換えやすい構造**にしている。
- **表示処理（`Game/scripts/vehicle/vehicle_visuals.gd`）**:
  - 車体・車輪・ライトの描画を物理制御から分離し、将来の 3D モデル差し替えを容易にする。
- **カメラ（`Game/scripts/player/follow_camera.gd`）**:
  - 車両の子ノードにせず独立配置し、視点切替（後方追従 / 運転席）と滑らかな補間を行う。
- **ワールド構造（`Game/scripts/world/test_world_builder.gd`, `world_manager.gd`）**:
  - 道路・坂道・建物・障害物を再利用可能な生成関数で構成し、将来のチャンク分割読み込みを意識した `WorldChunk_0_0` 配下に配置する。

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

- **ゲームエンジンの正式決定**（Windows プレイテスト完了後に Godot 正式採用または Unity 比較へ進むか判断）
- **広域座標対策の方式**（Floating Origin vs ダブル精度ビルド）
- **物理エンジンの選択**（Godot デフォルト vs Jolt Physics 等の検証）
- **車両物理モデルの最終方針**（`VehicleBody3D` 継続チューニング vs 独自レイキャスト車両物理）
- **地形・道路アセット制作パイプライン**（ハイトマップ・スプライン道路生成・Blender 連携）
- **セーブデータのフォーマット**（JSON / SQLite / Godot ConfigFile・Resource）
