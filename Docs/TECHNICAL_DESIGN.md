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
  - **表示レイヤー分離**: 車体・内装・車輪は `Layer 1`（共通描画）。ガラスは「所有者の視点で隠す」印を付けて `Layer 1` に作り、プレイヤーの車だけがガラスを `Layer 2` へ移して運転席カメラから隠す（Phase 9-E 最終補修。用途の一覧は末尾「描画レイヤー」）。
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

---

## 6. v0.0.9 全体アーキテクチャ・状態遷移・セーブスキーマ設計（Phase 9-A）

> **位置づけ**: 本節は v0.0.9（Player, Damage & Mobility Update）の全体構造・責務分離・セーブスキーマ v2・互換性方針を定義する。各個別システムの詳細は [PLAYER_SYSTEM.md](PLAYER_SYSTEM.md)・[DAMAGE_SYSTEM.md](DAMAGE_SYSTEM.md)・[RECOVERY_SYSTEM.md](RECOVERY_SYSTEM.md) を参照。

### 6.1 全体アーキテクチャとモジュール責務分離

```text
WorldManager (PROCESS_MODE_ALWAYS — 全体統括・モード遷移・セーブ/ロード調停)
 ├── InputModeManager / PlayMode (DRIVING / ON_FOOT / MODAL_UI / PAUSED / INCAPACITATED)
 ├── WorldLocatorService (POI 登録・距離/方位取得の共通基盤)
 ├── PlayerHealthSystem (HP 0..100・負傷段階・GameClock連動自然回復・運転制限判定)
 ├── EconomySystem (通常支出:非負 / 救済支出:負残高許容 / tx_id 重複決済防止)
 ├── SaveManager (schema_version=2 / v1->v2 自動移行 / 原子保存 .tmp + .bak)
 ├── RecoveryManager (HP0緊急搬送・病院治療・簡易休息・車両修理・レッカー・pending_tx 原子実行)
 ├── GameClock (PROCESS_MODE_PAUSABLE — 4倍速・時間スキップ)
 ├── DayNightController (PROCESS_MODE_PAUSABLE — 昼夜・照明)
 ├── TestWorldGeometry / TestWorldBuilder (PROCESS_MODE_PAUSABLE — 道路/建物/給油所/仮設病院/仮設整備工場)
 ├── PlayerVehicle -> PlayableVehicle (PROCESS_MODE_PAUSABLE)
 │    ├── IntegratedVehiclePhysics + VehicleDamageModifiers
 │    ├── VehicleDamageState (個体別 8 部位健全度・パンク・灯火故障)
 │    └── AccidentDetector (contact_monitor=true / _integrate_forces 衝突検知・誤検知/重複防止)
 ├── PlayerCharacter -> PlayerController (CharacterBody3D / PROCESS_MODE_PAUSABLE)
 │    ├── PlayerVisuals (簡易人型・本人のみ頭部を Layer 3 へ)
 │    ├── FirstPersonCamera / SpringArm3D + ThirdPersonCamera
 │    └── InteractionScanner (共通 InteractableTarget 検知)
 ├── FollowCamera (PROCESS_MODE_PAUSABLE — 乗車時 Chase / Driver 管理)
 └── DrivingHud (PROCESS_MODE_ALWAYS — 乗車HUD / 徒歩HUD / 診断・修理 / 病院・休息 / ポーズ・設定)
```

#### 責務境界ルール（疎結合の維持）
1. **車両（`PlayableVehicle` / `VehicleController`）**: 物理・パワートレイン・燃料・灯火・損傷状態の保持と走行性能反映に専念。HP 管理や病院/経済決済ロジックを持たない。
2. **プレイヤー（`PlayerController`）**: 徒歩物理・落下検出・人型表示・一人称/三人称カメラ・周辺インタラクション検知に専念。`PlayerHealthSystem` の現在ステータスを参照して速度/ジャンプ制限を受ける。
3. **事故検知（`AccidentDetector`）**: 車両/プレイヤーの衝突・落下から `AccidentEvent` を生成・重複フィルタリングし、共通シグナル（`accident_occurred(event: AccidentEvent)`）として配信する。
4. **健康・損傷・復旧（`PlayerHealthSystem` / `VehicleDamageState` / `RecoveryManager`）**: `AccidentEvent` を購読して HP・車両健全度を更新し、HP0 や施設インタラクションに応じた回復・修理・搬送・経済決済・時間経過を原子的に実行する。
5. **HUD（`DrivingHud`）**: 状態を表示・UI 入力を受けるのみ。位置案内は `WorldLocatorService`、修理見積は `RecoveryManager` / `VehicleDamageState` の計算結果を表示し、数値ロジックを UI スクリプト内へ直書きしない。

### 6.2 状態遷移と処理順序（60 Hz 物理維持）
- **物理ティック**: `Engine.physics_ticks_per_second = 60` を不変維持。
- **モード遷移**:
  - 初期起動（新規ゲーム）: `DRIVING`（`P` レンジ・エンジン OFF・HP 100・車両健全度 100%・`PlayerCharacter` は非表示・非衝突・`PROCESS_MODE_DISABLED` で待機）。
  - 乗車中 `G / B`（条件成立）: `BoardingService.try_exit_vehicle()` → PB 自動 ON → 車両入力遮断 → プレイヤー安全位置配置 → `PlayMode = ON_FOOT` → 徒歩カメラ・徒歩 HUD（`SpeedPanel` 非表示・`HelpPanel` 徒歩説明切替）へ切替。
  - 徒歩中 `G / B`（車両近接 2.0 m 以内＆遮蔽なし＆`can_drive()`）: `BoardingService.try_board_vehicle()` → プレイヤー非表示/無効化 → 車両入力解放（PB 維持・乗車直後入力持ち越しガード付き）→ `PlayMode = DRIVING` → `FollowCamera`・運転 HUD へ切替（Phase 9-C 暫定: v1 セーブで徒歩保存時は車両・経済・時計を保存し、ロード時は安全に乗車済み `DRIVING` 状態へ復帰、Phase 9-G で v2 徒歩位置復元に拡張）。
  - HP 0 発生: 即時 `PlayMode = INCAPACITATED` → 入力停止 → 搬送・課金・時間経過・HP100 回復・オートセーブ → 結果画面（`MODAL_UI`）→ 確認後 `ON_FOOT`（病院前）。
  - ポーズ（`Esc / Menu`）: `get_tree().paused = true` により `PlayerVehicle`・`PlayerCharacter`・`GameClock`・`FuelStation`・`DayNightController` がすべて停止し、`GameClock` 連動の自然回復も停止する。

### 6.3 セーブスキーマ v2・旧版互換性方針（Phase 9-G）

#### スキーマバージョンとトップレベル構成
- `SAVE_SCHEMA_VERSION = 2`（v0.0.6〜v0.0.8 は `1`）、`GAME_VERSION = "0.0.9"`。
- 保存先（`user://saves/save_slot_0.json`）、一時ファイル検証 `.tmp` → `.bak` バックアップ → 原子リネームの既存機構をそのまま継承する。

```json
{
  "schema_version": 2,
  "game_version": "0.0.9",
  "saved_at_unix": 1733550000,
  "is_autosave": false,
  "economy": {
    "balance_yen": -2500,
    "allow_negative_migrated": true,
    "transaction_history": [],
    "recorded_tx_ids": [],
    "next_tx_seq": 12
  },
  "clock": { "year": 1, "month": 7, "day": 1, "hour": 8, "minute": 0, "second": 0, "time_of_day_sec": 28800.0, "total_elapsed_game_seconds": 0.0, "time_scale": 4.0 },
  "player": {
    "is_on_foot": true,
    "mounted_vehicle_id": "",
    "owned_vehicle_id": "owned_compact_01",
    "position": { "x": 1.8, "y": 0.02, "z": 0.0 },
    "yaw_rad": 0.0,
    "pitch_rad": 0.0,
    "camera_mode": "ThirdPerson",
    "hp": 78,
    "injury_stage": "LIGHT",
    "regen_accumulator_game_sec": 320.0,
    "last_synced_game_sec": 1240.0
  },
  "vehicle": {
    "owned_vehicle_id": "owned_compact_01",
    "vehicle_id": "compact_gasoline_01",
    "position": { "x": 0.0, "y": 0.015, "z": 0.0 },
    "rotation_euler": { "x": 0.0, "y": 0.0, "z": 0.0 },
    "fuel_state": {},
    "odometer_m": 0.0,
    "trip_m": 0.0,
    "handbrake_active": true,
    "headlights_on": false,
    "damage_state": {
      "body": 100.0,
      "engine": 100.0,
      "drivetrain": 100.0,
      "steering": 100.0,
      "suspension": 100.0,
      "brakes": 100.0,
      "steering_pull_bias": 0.0,
      "tires": [100.0, 100.0, 100.0, 100.0],
      "tire_punctured": [false, false, false, false],
      "lights": {
        "headlight_l": 100.0, "headlight_r": 100.0,
        "tail_l": 100.0, "tail_r": 100.0,
        "brake_l": 100.0, "brake_r": 100.0,
        "high_mount": 100.0,
        "blinker_fl": 100.0, "blinker_fr": 100.0,
        "blinker_rl": 100.0, "blinker_rr": 100.0,
        "reverse": 100.0
      }
    }
  },
  "recovery": {
    "pending_tx": null
  },
  "home": {
    "home_id": "home_kaze_01",
    "player_spawn": { "x": -22.0, "y": 0.02, "z": -30.0, "yaw_rad": 0.0 },
    "vehicle_park": { "x": -24.0, "y": 0.015, "z": -30.0, "yaw_rad": 0.0 }
  },
  "delivery": {
    "active_job": null,
    "completed_job_ids": []
  },
  "extensions": {}
}
```

#### 手動セーブ条件の拡張（徒歩中セーブ対応）
- 従来の `SaveManager.can_manual_save()` は「車両が存在し停止中」のみを許可していた。
- v0.0.9 では **徒歩中のセーブも許可** する：
  - `MODAL_UI`・給油中・決済中・`INCAPACITATED`・`pending_tx != null` は拒否。
  - `DRIVING` 時: 車両停止中（`< 0.3 m/s`）のみ許可（従来維持）。
  - `ON_FOOT` 時: プレイヤーが接地（`is_on_floor()`）かつ移動停止（速度 `< 0.5 m/s`）かつ所有車両も静止または安全保持中（あるいは車両は独立して現在座標を保存）であれば許可。ロード時は **プレイヤー位置と車両位置を独立して復元** する（徒歩中に保存したら徒歩状態のまま復元）。
  - 乗車中ロード時の **P レンジ・エンジン OFF 原則は維持**。徒歩中ロード時も車両は安全のため **エンジン OFF・P レンジ・PB 状態は保存値（既定 true）** で復元する。通常の休息・治療による時間スキップ時も所有車両のエンジン停止を条件とし、緊急搬送時は自動停止とする。

#### 旧版（v0.0.6〜v0.0.8 / `schema_version = 1`）移行と非前方互換
- **v1 → v2 自動移行（`SaveManager.validate_save_data()` 内マイグレータ）**:
  - `schema_version == 1` を検知した場合、エラーにせずメモリ上で v2 構造へ変換し、`migrated_from_version: 1` フラグを付与して返却（既存 v1 ファイル自体は次回保存まで上書きしない）：
    - `player`: `is_on_foot = false`, `mounted_vehicle_id = vehicle.owned_vehicle_id`（`"owned_compact_01"`）, `owned_vehicle_id = "owned_compact_01"`, `camera_mode = "ThirdPerson"`, `hp = 100`, `injury_stage = "HEALTHY"`, `regen_accumulator_game_sec = 0.0`。
    - `vehicle.damage_state`: 全部位 `100.0`、`tire_punctured = [false, false, false, false]`、全灯火 `100.0`。
    - `economy`: 既存の `balance_yen`・履歴・`recorded_tx_ids` を完全維持。
    - `clock` / `fuel_state` / `odometer_m` / `trip_m` / `headlights_on` / `handbrake_active`: 完全維持。
    - `recovery`: `pending_tx = null`。
- **v2 セーブを旧版（v0.0.8 以前）で読み込む場合**:
  - 無条件の後方互換は保証しない。旧版 `SaveManager.validate_save_data()`（`ver_int != SAVE_SCHEMA_VERSION`）が `UNSUPPORTED_SCHEMA_VERSION`（`LOAD_ERR_UNSUPPORTED_VERSION`）を返して安全に拒否し、セーブファイルを保護する。

### 6.4 HUD・UI 構成と多言語維持（Phase 9-D / 9-E / 9-F）
- 1280×720 基準レイアウトで既存パネル（左上 `TopInfoPanel`・中央上 `NoticePanel`・左下 `HelpPanel`・右下 `SpeedPanel`）の非重複原則を維持：
  - **共通表示（`TopInfoPanel` 拡張）**: 日時、所持金（マイナス時は赤系色で `-¥2,500` 表示）、**HP バー/数値＋負傷段階バッジ**、乗車時はライト/ウインカー表示。
  - **乗車中**: 既存の `SpeedPanel`（速度・RPM・ギア・燃料・PB）＋ **車両損傷警告アイコン/サマリー**（損傷がある部位やパンク時のみ表示）＋ 重傷安全停止警告。
  - **徒歩中**: `SpeedPanel` を非表示化し、代わりに画面上部中央（`VehicleCompassBar`）に **所有車両の方角・距離** を表示、画面中央下付近に **乗降・インタラクション案内（`InteractionPromptPanel`）** を表示、`HelpPanel` を徒歩操作説明へ切替。
  - **新規モーダル UI（`MODAL_UI`）**:
    - 整備工場診断・修理パネル（部位別健全度バー・パンク/灯火故障表示・チェックボックス選択修理/全修理・見積費用/所要時間/修理後残高・実行確認ダイアログ・レッカー呼出ボタン）
    - 病院・休息パネル（現在 HP・治療費/時間・緊急給油救済/休息選択肢）
    - 搬送結果モーダル（HP0 復帰時サマリー）
  - **日英多言語対応**: `Game/assets/i18n/translations.csv`（現在 176 キー）へ新規キーを追加し、`ja` / `en` 両方の翻訳とフォーマットプレースホルダ一致を維持する。

---

## Phase 9-E 実装メモ（2026-12-10）
- 追加モジュール: `scripts/accident/`（事故判定）、`scripts/damage/`（人体・車両損傷）、`scripts/traffic/`（車線網・交差点・一般車両・歩行者・駐車車両）、`scripts/world/damage_traffic_coordinator.gd`（統合）、`scripts/ui/damage_hud.gd`。
- 事故判定の時間（抑止・クールダウン）は物理フレームで数える（固定 FPS の早送りでも同じ結果になる）。
- 交通 AI・歩行者は判断を距離で間引き、移動は毎物理フレーム行う。設計は [TRAFFIC_SYSTEM.md](TRAFFIC_SYSTEM.md)、損傷は [DAMAGE_SYSTEM.md](DAMAGE_SYSTEM.md)。

## Phase 9-E 実機フィードバック補修メモ（2026-12-10）
- 追加: `scripts/ui/input_prompt/`（`InputDeviceTracker` 入力デバイス判定、`InputPromptDb` InputMap → キー / ボタン形状、`InputGlyph` 自作ベクター描画、`InputPromptRow` 共通の操作案内部品）、`scripts/damage/vehicle_condition_summary.gd`（車両総合状態の導出）。
- 既存シーン（`driving_hud.tscn`・`settings_panel.tscn`）は変更せず、コードで部品を追加・ラベルを横並びコンテナへ移す方式。
- 仕様は [PLAYER_SYSTEM.md](PLAYER_SYSTEM.md) §6、ゲージは [DAMAGE_SYSTEM.md](DAMAGE_SYSTEM.md) §6。

## Phase 9-E 最終補修メモ（2026-12-10）: 描画レイヤー
描画レイヤー（`VisualInstance3D.layers` / `Camera3D.cull_mask`）の用途は `Game/scripts/render/render_layers.gd`（`RenderLayers`）で一元管理する。

| レイヤー（値） | 定数 | 用途 | 描画するカメラ |
| :--- | :--- | :--- | :--- |
| 1（1） | `COMMON` | 世界・他車（車体とガラス）・歩行者 NPC（頭部を含む）・自車の車体と内装・プレイヤーの胴体と手足 | すべて |
| 2（2） | `OWN_CABIN_HIDDEN` | プレイヤーの車のガラス（前方視界の確保） | 追従・徒歩一人称・三人称（運転席は描画しない） |
| 3（4） | `OWN_HEAD_HIDDEN` | プレイヤー本人の頭部（首・頭・髪・顔） | 追従・運転席・三人称（徒歩一人称は描画しない） |
| 4〜20 | — | 未使用。追加するときはこの表と `RenderLayers` を更新する | — |

- **「自分を隠す」仕組みと他個体の描画を分ける。** モデル（`PlayerVisuals` / `VehicleVisuals`、将来の Blender 製モデル）は、隠したい部品に `RenderLayers.mark_self_hidden()`（メタデータ `render_self_hidden = true`）で印を付けるだけで、既定ではすべてを `COMMON` に置く。所有者（`PlayerController` / 新旧 `VehicleController`）だけが `set_self_view_hidden(true)` / `set_owner_view_hidden(true)` を呼び、自分の部品を 2 / 3 へ移す。同じモデルを使う歩行者 NPC・AI 車両は印があっても移さないので、どのカメラでも描画される。
- カメラの描画マスクは `RenderLayers.configure_driver_camera()` / `configure_walk_first_person_camera()` / `configure_full_camera()` だけで設定する（`FollowCamera` と `PlayerController`）。
- 旧仕様（〜`6605779`）では、`PlayerVisuals` の頭部と全車両のガラスを常にレイヤー 2 に置いていた。そのため運転席カメラで NPC の頭部と他車のガラスが消えていた。
- コリジョンレイヤー（物理）は別物で、変更していない。道路復帰の交通安全検査は、物理レイヤー 2（車両）・5（歩行者）を見る（R は運転中だけなので徒歩プレイヤーは対象外）（RECOVERY_SYSTEM.md 末尾）。


## Phase 9-F 追加モジュールと責務分離（2026-12-11）
- `LifeCoordinator`（`scripts/life/`）が生活・持ち物・積載・配送・施設サービス・室内・地図 UI を束ね、`WorldManager` は `setup()` と少数のフック（入退館・インタラクション・モーダル判定・セーブ）だけを持つ。決済・時間経過・状態変更は `FacilityServices`、見積りは `ServiceQuotes`（純粋計算）、画面の中身は `LifeViewModels`。
- モーダル UI は `InputModeManager` の MODAL_UI に登録（買い物・持ち物・地図・デバッグ）。操作案内は `InputPromptRow`、通知は「操作したときだけ」の原則を踏襲。
- データ駆動: 商品・料金・消費量・案件・積載・地図倍率は `resources/life/life_balance.json`。
- デバッグ機能は `scripts/debug/` と各システムの `register_debug()` に限定し、`DebugConsole.is_enabled()` で一括無効化できる。
- 描画レイヤー: 室内は世界の外に置いた別空間（`RenderLayers` の既存レイヤーを使用、追加なし）。
