# TECHNICAL_DESIGN.md — 技術設計・アーキテクチャ方針

> **位置づけ**: 本書は現時点の技術方針・正式採用したエンジン構成・アーキテクチャおよび未決定事項を整理したドキュメントです。Windows 実機での `v0.0.1` プレイテスト成功を受け、**Godot Engine `4.7.2-stable`（Standard 版）+ GDScript を正式採用**しました。

## 1. 確定している開発体制・前提

- **ソース・仕様の本拠地**: Linux 開発環境（Ubuntu LTS 等）
- **実行・3D 描画・プレイテスト環境**: Windows PC（Linux 側でのリアルタイム 3D 描画は行わない）
- **バージョン管理**: Git（`main` / `develop` / `feature/*` / `fix/*`、`SakuraMochi17/driving-game`）+ Git LFS
- **開発手法**: AI 支援（バイブコーディング）を中心に、仕様書ファースト・小単位・モジュール分割で進める
- **ファイル同期**: 現時点では Git（GitHub リポジトリ + Git LFS）のみを使用（Syncthing は未導入）
- **空間スケール**: **1 Godot Unit = 1m** を基本とする

## 2. 正式採用したゲームエンジン・開発体制

### 2.1 採用構成（正式決定）

| 項目 | 構成 |
| :--- | :--- |
| エンジン | **Godot Engine `4.7.2-stable`**（Standard 版・非 .NET 版） |
| 開発言語 | **GDScript** |
| 開発・自動テスト拠点 | Linux 開発環境（AI 開発 + ヘッドレス自動テスト） |
| 同期・バージョン管理 | GitHub リポジトリ（`SakuraMochi17/driving-game`）+ Git LFS |
| 実行・プレイテスト | Windows PC 実機 |
| レンダラー | **Compatibility Renderer (`gl_compatibility`)**（初期プロトタイプ〜v0.0.7 継続。将来必要に応じて `Forward+` を検討） |
| 基準マイルストーン | 安定版 `main`: `v0.0.4`（`v0.0.1` / `v0.0.3` / `v0.0.4` タグ・Releases 公開済み）、最新開発版 `develop` / `feature/vehicle-controls-and-lighting`: `v0.0.7`（自動テスト 111/111 PASS・Windows 実機確認待ち） |

### 2.2 Godot 正式採用の理由

1. **Linux ヘッドレス開発・自動テストとの親和性**: 単一バイナリ（約 78MB）をユーザー領域（`$HOME/.local/opt/godot/`）へ `sudo` なしで配置でき、GUI / デスクトップ環境なしでリソースインポート・構文チェック・物理シミュレーションテストが完結する。
2. **Git / AI バイブコーディングとの相性**: シーン（`.tscn`）・リソース（`.tres`）・スクリプト（`.gd`）がすべて可読なテキスト形式であり、差分レビューや AI による編集が容易。
3. **Windows 実機検証での良好な結果**: `v0.0.1` の Windows プレイテストで正常起動・描画・基本操作・後方追従カメラの良好な動作を確認できた。
4. **軽量・ライセンスリスクなし**: MIT ライセンスであり、ランタイム課金やアカウント強制がない。

### 2.3 Unity 等への変更可能性を残す設計

- ゲーム構想・仕様書（`Docs/*.md`）はエンジン非依存のまま維持する。
- 車両諸元・入力・物理制御・表示・カメラ・HUD・ワールド管理を責務ごとに分離し、仮に他エンジンへ移行する場合でもデータモデルと設計指針を再利用できる構造とする。

## 3. アーキテクチャ設計の基本方針

### 3.1 モジュール分離（v0.0.2〜v0.0.7 実装済み構造）

- **車両諸元（`Game/scripts/vehicle/vehicle_specs.gd`, `Game/resources/vehicles/*.tres`）**:
  - 物理計算に使用する項目（重量、最大出力、最大トルク、駆動方式、最大操舵角、速度感応ステア減衰、アンチロール剛性・減衰、転がり・空力抵抗係数、駆動力スケール、エンジンブレーキ係数など）と、動力源・エネルギー項目（パワートレイン種別 `GASOLINE / HEV / PHEV / BEV`、燃料タンク容量、基準燃費、バッテリー容量、基準電費、サウンドプロファイル ID）を明確に分離して保持する。将来的に車種ごとの加速性能・燃費差もリソース差し替えで表現できる。
- **入力処理（`Game/scripts/vehicle/vehicle_input_state.gd`, `vehicle_input_handler.gd`）**:
  - Godot の `InputMap` を一元管理しつつ、外部入力注入インターフェースを備えることで、ヘッドレス自動テストおよび将来の交通 AI 制御と共通化できるようにする。
  - `v0.0.5` で Xbox 系ゲームパッド基準のアナログ入力（アクセル `0..1`・ブレーキ `0..1`・操舵 `-1..+1`）、デッドゾーン＋再スケーリング（トリガー `0.06` / 左スティック `0.12`）、キーボード⇔ゲームパッド自動切替（`get_active_input_device()`）、および `Input.joy_connection_changed` による切断時入力即時ゼロリセットを実装。`v0.0.6` では `VehicleController.set_input_blocked()` によりメニュー/ポーズ/設定画面開放中の運転入力を完全遮断する。ステアリングコントローラー（ハンコン）の本格対応は将来拡張とする。
- **車両物理制御（`Game/scripts/vehicle/vehicle_controller.gd`）**:
  - Godot 標準の `VehicleBody3D` / `VehicleWheel3D` に加え、接地輪割合に応じたスタビライザー相当のアンチロール復元トルクおよびロール角速度ダンピングを実装（回転軸の強制固定は行わず自然なロールと衝突横転の可能性を維持）。`v0.0.6` でエンジンブレーキ係数を `0.34 -> 0.17` へ微調整し、ヘッドライト/テールランプ制御・オドメーター管理・翻訳対応フィードバックキー（`get_shift_feedback_key()`）・安全なセーブ/ロード復元（`export_save_state()` / `apply_save_state()`）を追加。
  - カメラ・HUD・ワールド管理・施設に対しては公開メソッド経由でのみ接続し、**将来的に独自のレイキャスト車両物理へ置き換えやすい構造**を維持している。
- **表示処理（`Game/scripts/vehicle/vehicle_visuals.gd`）**:
  - 車体・車輪・ライト・簡易インテリア（ダッシュボード・メーターフード・操舵連動ステアリングホイール）の描画を物理制御から分離。`v0.0.6` で左右 2 灯の夜間照射用 `SpotLight3D`（`HeadlightSpotL/R`、Compatibility 対応）および独立制御テールランプ（`TailLightL/R`）を追加。
  - **表示レイヤー分離**: `Layer 1`（共通描画：ボディ、ボンネット、屋根、ピラー、簡易内装、車輪）と `Layer 2`（後方追従カメラ専用の半透明ガラス等）に分離し、運転席視点の視界遮蔽を防止している。
- **カメラ（`Game/scripts/player/follow_camera.gd`, `compact_car.tscn` 内 `DriverSeatMarker/DriverCameraRig/DriverCamera`）**:
  - 後方追従カメラ（`Chase`）は車両と独立配置して滑らかに追従する。
  - 運転席カメラ（`Driver`）は車両ローカルの専用アンカー（`DriverSeatMarker/DriverCameraRig/DriverCamera`）に固定配置し、視点切替時にアクティブカメラを切り替えることで遅延追従・物理/描画フレーム差による振動を排除。将来の首振り・ミラー確認・頭部揺れは `DriverCameraRig` のローカルオフセットで拡張可能。
- **パワートレイン・変速機・燃料・サウンドのモジュール分離（v0.0.4〜v0.0.6）**:
  - `Game/scripts/vehicle/powertrain/`: `PowertrainBase` / `GasolineEngine`、`TransmissionBase` / `AutomaticTransmission`、`FuelSystem`（`FuelType { GASOLINE, DIESEL, HYBRID_GASOLINE, ELECTRIC }`、セーブ状態入出力対応）を独立モジュールとして保持。将来のディーゼル / HEV / シリーズ式ハイブリッド / PHEV / BEV および CVT / MT / 電動車減速機構へ差し替え可能な構造を維持。
  - `Game/scripts/vehicle/audio/vehicle_audio_controller.gd`: `AudioStreamGenerator` による完全プロシージャル合成を維持しつつ、`v0.0.6` で `apply_volume_settings()` による各チャンネル `0〜100%` 即時反映（`0%` でゲイン `0.0` 完全無音）を追加。将来の実車録音音源・車種固有音源への差し替えに対応できる `VehicleSpecs.sound_profile_id` 設計を維持している。
- **灯火類・道路判定・操作制御の分離（v0.0.7）**:
  - `Game/scripts/vehicle/lighting/`: `VehicleLightProfile`（車種別 Resource、`Game/resources/vehicles/kaze_compact_light_profile.tres`）と `VehicleLightController` を新設。テール・ブレーキ・ハイマウントストップランプ（車種別有無切替可）・前後ウインカー（将来用ミラーウインカー配列対応）・ハザード・バックランプを独立管理し、`VehicleVisuals.apply_light_state()` へ渡す。動的ライトは既存ヘッドライト `SpotLight3D` 2 灯のみ維持し、追加灯火はすべて `StandardMaterial3D.emission` として 60 FPS 負荷を抑えている。
  - `VehicleInputHandler`: キーボード `W`/`↑` 専用の滑らかなアクセル開度補正（立ち上がり `0.45 s`・戻し `0.20 s`・通常 `0.56〜0.68`・最大 `0.84`）を追加（ゲームパッド `RT`・外部注入アナログ値は非上書き）。
  - `VehicleController` / `TestWorldBuilder`: パーキングブレーキトグル化（`allow_echo = false`）、エンジン始動/停止インターロック（`try_start_engine()` / `try_stop_engine()`）、および追加コリジョンなしの道路幾何クエリ（`is_on_road()` / `query_road_surface()`）による道路復帰リセット（5 点下向きレイキャスト安全 Y・水平化・進行方向整合・P＆PB ON）を統合。
  - `Game/assets/i18n/translations.csv`: 全 **166 キー**（v0.0.6 の 153 キー＋v0.0.7 新規 13 キー、JA/EN 非空・フォーマット一致）。`DrivingHud` にパーキングブレーキ ON/OFF 表示およびウインカー/ハザード点滅連動表示を追加（1280×720 全パネル非重複）。
- **ゲーム内時計・架空カレンダー・昼夜サイクル（`Game/scripts/systems/game_clock.gd`, `Game/scripts/world/day_night_controller.gd` / v0.0.6）**:
  - `GameClock`（`PROCESS_MODE_PAUSABLE`）: 現実日付 API に依存しない独自整数＋当日秒計算。通常時間倍率 `time_scale = 4.0`（**`Engine.time_scale` は絶対に変更しない**）、1 分=60 秒 / 1 時間=60 分 / 1 日=24 時間 / 1 週=7 日 / 1 か月=7 日 / 1 年=12 か月（84 日）/ 1 季節=3 か月（21 日）/ うるう年なし。季節（暫定）: 春 3〜5 月 / 夏 6〜8 月 / 秋 9〜11 月 / 冬 12〜2 月、初期日時: 1 年 7 月 1 日（月曜）08:00。車両物理・燃料消費と完全分離し、時間スキップ API（`skip_game_minutes` / `skip_game_hours` / `skip_to_time_of_day`）でも物理・燃料を進めない。
  - `DayNightController`（`PROCESS_MODE_PAUSABLE`）: Compatibility Renderer を維持したまま、日の出 `06:00`・日の入り `18:00` 基準（暫定）で太陽軌道（`-68°〜+68°`）・太陽光色/強度・`ProceduralSkyMaterial`・環境光・補助月光（`MoonLight`）・月＆星（140 星 `MultiMeshInstance3D` 1 ドローコール）を 24h smoothstep 補間で連続更新。`TestWorldBuilder` に追加したガソリンスタンド夜間照明（キャノピー下 `OmniLight3D` 2 灯・看板ライト 1 灯・発光パネル/看板、計 7 ノード）を `17:15..18:00` フェードイン〜`06:00..06:45` フェードアウトで自動制御する。
- **経済システム・給油決済・ポーズ制御（`Game/scripts/systems/economy_system.gd`, `Game/scripts/world/fuel_station.gd`, `world_manager.gd` / v0.0.5〜v0.0.6）**:
  - `EconomySystem`: 初期所持金 `30,000 円`（整数円管理）、収入/支出記録（取引履歴上限 500 件）、負残高禁止、同一 `tx_id` 重複決済拒否、開発用残高変更の履歴非汚染。
  - `FuelStation`: `bind_economy(economy, clock)` で決済連携。端数処理 `calculate_cost_yen()` 統一、残高上限 `get_max_affordable_liters()` クランプ、完了/途中キャンセル時の実給油量 1 回決済、`enable_external_time_advance = false`（既定）による時間重複加算防止、給油決済時のオートセーブ連携を実装。
  - **ポーズ境界の明示**: `WorldManager` と `DrivingHud` のみ `PROCESS_MODE_ALWAYS` とし、`PlayerVehicle`・`TestWorldGeometry`（`FuelStation` 含む）・`FollowCamera`・`GameClock`・`DayNightController` へ `PROCESS_MODE_PAUSABLE` を明示設定し、ポーズ中の物理・燃料・給油・時計・昼夜をすべて停止する。
- **セーブ/ロード・設定永続化（`Game/scripts/systems/save_manager.gd`, `settings_manager.gd` / v0.0.6）**:
  - **進行セーブ（`SaveManager`）**: 保存先 `user://saves/save_slot_0.json`（`SAVE_SCHEMA_VERSION = 1`, `GAME_VERSION = "0.0.6"`、JSON 形式）。一時ファイル（`.tmp`）へ書き出し＆再パース検証 → 既存本体を `.bak` へバックアップ → 原子リネームで中断破損を防止。テスト用 `set_save_dir_override()` で実 `user://` 非汚染。手動セーブは停車中かつ非給油・非決済中のみ許可、給油完了/キャンセル決済時はオートセーブを実行。破損 JSON・必須キー欠落・未知の `schema_version` は既存ファイルを絶対に上書きせずエラー返却する。
  - **設定ファイル（`SettingsManager`）**: 保存先 `user://settings.cfg`（`ConfigFile` 形式、進行セーブと分離）。言語（`ja` / `en`、既定 `ja`）およびマスター/エンジン/ロード/風切り音量（`0..100`、既定 `80`）を保持・即時反映。
- **多言語対応・日本語フォント・画面遷移・HUD（v0.0.6）**:
  - **同梱日本語フォント**: **BIZ UDGothic Regular**（`Game/assets/fonts/BIZUDGothic-Regular.ttf`、`4,667,376 bytes` 約 `4.45 MiB`、**SIL Open Font License 1.1**、`Game/assets/fonts/OFL.txt` 同梱、出典: Google Fonts 公式リポジトリ `https://github.com/google/fonts/tree/main/ofl/bizudgothic` / Morisawa Inc.）。`.gitattributes` の `*.ttf` ルールで Git LFS 管理対象とし、`project.godot` の `[gui] theme/custom_font` で OS 非依存に日本語表示を実現。
  - **多言語テーブル**: `Game/assets/i18n/translations.csv`（全 153 キー、JA/EN、初期・フォールバック言語 `ja`）。`.gitignore` の `*.translation` により生成バイナリは Git 非追跡とし、Godot インポート時に `translations.csv` から自動生成する運用。
  - **画面構成・HUD 分離**: メインシーンを `title_screen.tscn`（はじめから / つづきから / 設定 / 終了）へ更新し、タイトル画面・ポーズ画面の双方から `settings_panel.tscn` を利用可能とした。`driving_hud.tscn` では通常走行 HUD（日時・曜日・季節・所持金・ヘッドライト・速度/燃料/給油案内）と開発用詳細 HUD（`F3` で切替）を構造分離し、1280×720 で全パネル非重複を検証済み。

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

### 4.5 車両音声の終了処理（Phase 8-E3）

新旧車両の共通コントローラはツリー離脱時にプレイヤーを停止し、stream と playback の参照を外す。再入場時に同じプレイヤーで生成ストリームを再開する。音の合成式は共通のまま。

Linux の Dummy ドライバーで通常ワールドを終了すると playback が参照数1で残ることがある。固定FPSの短時間終了でも再現。離脱・再追加後に車両を破棄する検査では、短いシミュレーション時間だけ進めて終了すると2個残った。同じ操作後、実時間約1.2秒にわたってフレームを進めると旧 playback の弱参照は無効になり、終了時警告は0件。スクリプト側の参照解放と音声側の後処理には時間差がある。エンジン内部の参照保持元は未特定。通常走行中に持続的にメモリが増える証拠は得ていない。Windows ではタイトル往復と終了で再確認する。

### 4.6 Git LFS・公開リポジトリ運用とセキュリティ管理（最新 GitHub 公式仕様）
- **公開リポジトリ運用**: `main`（安定版・`v*` タグ・Releases）、`develop`（最新開発版）、`feature/*` / `fix/*` ブランチおよび GitHub Issues で管理する。`main` / `develop` / `v*` タグの保護（Rulesets）と、GitHub の **Secret scanning / Push protection** により誤操作・機密混入を防止する。
- **ライセンス分離**: 本体コード・独自アセットはルート `LICENSE`（All Rights Reserved / `Copyright (c) 2026 SakuraMochi17`）、外部素材（BIZ UDGothic Regular 等）は `THIRD_PARTY_LICENSES.md` で原ライセンスを分離管理する。
- **Git LFS 運用と容量管理**: GitHub の Git LFS は従量課金制（Metered Billing）であり、**GitHub Free / Pro の月間無料枠はストレージ 10 GB / 月・帯域幅 10 GB / 月、1 ファイル上限 2 GB** である。予算設定を `$0` に維持することで超過課金を防げる（超過時は月末まで LFS push / pull がブロックされ、翌月 1 日にリセットされる）。現時点の LFS 対象は `Game/assets/fonts/BIZUDGothic-Regular.ttf`（約 4.45 MiB）の 1 ファイルのみ。今後 3D モデル・録音音源・テクスチャ等を追加する際は、無料枠とファイルサイズを事前に確認し、必要に応じて GitHub Releases 配布も検討する。
- **開発ブログ連携**: バージョン完了ごとに別途管理するホームページ開発ブログを更新し、実装済み・検証済み・実機確認待ち・開発予定を明確に記録する。

### 4.7 記録中の未解決事項（今後の改善課題・次期物理エンジン改良引継ぎ含む）
以下は現時点で未解決・将来改善対象として維持している項目（詳細は `Docs/DEVELOPMENT_ROADMAP.md`・`Docs/VEHICLE_SYSTEM.md` も参照）：
1. 実ゲームパッドによる操作検証（Windows 実機未検証）
2. エンジン音の品質改善（録音・車種固有音源への差し替え検討）
3. 操舵・旋回時の減速（次期物理エンジン改良へ引継ぎ）
4. コーナリング時のサスペンション沈み込み（次期物理エンジン改良へ引継ぎ）
5. 車体の重量感（次期物理エンジン改良へ引継ぎ）
6. 実車準拠の回転数・ギア・車速関係（次期物理エンジン改良へ引継ぎ）
7. ステアリングコントローラー（ハンコン）対応
8. ヘッドレス終了時の ObjectDB リーク警告（`AudioStreamGeneratorPlayback`）

## 5. 未決定事項（今後検討・合意が必要）

- **広域座標対策の方式**（Floating Origin vs ダブル精度ビルド）
- **物理エンジンの選択**（Godot デフォルト vs Jolt Physics 等の検証）
- **車両物理の次期調整**は Windows 実機評価後に判断する。候補版は通常起動に独自レイキャスト車両を採用した。
- **地形・道路アセット制作パイプライン**（ハイトマップ・スプライン道路生成・Blender 連携）
- **セーブデータの将来拡張方針**（プロトタイプ v0.0.6 では単一スロット JSON `save_slot_0.json` + 設定 `settings.cfg` を採用。複数スロット・クラウド同期・SQLite 移行要否は今後検討）
- **暦・季節・日の出/日の入り時刻の最終調整**（v0.0.6 の 1 か月 7 日・春 3〜5 月・06:00/18:00 は暫定既定値。季節別の日照時間差や独自イベントは今後検討）
- **ステアリングコントローラー（ハンコン）の本格対応方針**（FFB・900° 舵角・ペダル軸校正・対応機種範囲）
- **車両サウンドの本格音源方式**（録音サンプル・クロスフェード合成・車種別プロファイルの制作パイプライン）


## v0.0.8 候補の通常プレイ経路

WorldManager は起動引数から新旧いずれか1台を生成する。HUD・カメラ・給油・保存は PlayableVehicle を通す。新車両の力計算は物理ティック60 Hzの _integrate_forces に集約し、旧AT表示用アダプターが車体に二重に力を加える経路はない。メニュー状態の変更は車両とカメラの入力遮断へ通知する。道路復帰・ロードではタイヤ保持、サス、舵角、速度、AT状態、診断用巡航目標と距離計の前回座標を初期化する。

車種別のシャーシ・タイヤ・駆動系は Resource に分かれ、動力計算には PowertrainUnitBase がある。現行コントローラにはガソリン4AT専用の同期処理が残る。別動力の接続と、高速車での不連続移動判定（1ティック1 m超）は追加車種での検証事項。
