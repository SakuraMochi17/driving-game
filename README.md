# driving-game（仮称）

日本に似た架空世界（福島県をモデルにした架空県）を舞台とした、3Dオープンワールド型のドライブ・ロードトリップゲームの開発リポジトリです。

> **ステータス**: `v0.0.6` 実装・自動テスト通過済み（`feature/world-time-economy-save`）— **Godot Engine `4.7.2-stable`（Standard / GDScript）正式採用**。ゲーム内時計・架空カレンダー・昼夜サイクル・経済（所持金＆給油決済）・セーブ/ロード・設定永続化・日英多言語＆日本語フォント（BIZ UDGothic）・タイトル/ポーズ/設定画面・ヘッドライト/テールランプ・エンジンブレーキ微調整を実装し、Linux ヘッドレス自動テスト全 101 アサーション通過済み（承認後に `develop` 統合・push 予定）

## プロジェクト方針

- **開発拠点**: Linux 開発サーバーをプロジェクトの本体・仕様管理・AI コード生成・ヘッドレス自動テストの拠点とする
- **実行・プレイテスト**: Windows PC 上のゲームエンジンで実行・確認する（サーバー上でのリアルタイム 3D 描画は想定しない）
- **開発スタイル**: AI 支援（バイブコーディング）を中心に、仕様書をベースにモジュール単位で段階的に実装する

## ディレクトリ構成

```text
driving-game/
├── Game/                       # Godot 4 プロジェクト（プロトタイプ v0.0.6）
│   ├── project.godot           # Godot プロジェクト設定・InputMap・多言語/フォント設定
│   ├── scenes/                 # タイトル・設定・ワールド・車両・UI シーン
│   ├── scripts/                # 車両・システム（時計/経済/セーブ/設定）・ワールド・カメラ・UI
│   ├── resources/              # 車両諸元データ（.tres）
│   ├── assets/                 # 日本語フォント（BIZ UDGothic）・翻訳テーブル（JA/EN）等
│   └── tests/                  # ヘッドレス自動テストスクリプト
├── Docs/
│   ├── GAME_DESIGN.md          # ゲーム全体の構想・コア体験
│   ├── WORLD_DESIGN.md         # 舞台・地域構成・時間/天候/暦の構想
│   ├── VEHICLE_SYSTEM.md       # 車両・駆動方式・燃料/充電・物理/交通の構想
│   ├── TECHNICAL_DESIGN.md     # 技術選定・アーキテクチャ方針（試験採用情報・課題含む）
│   ├── DEVELOPMENT_ROADMAP.md  # 開発フェーズ案
│   ├── ENVIRONMENT.md          # サーバー環境・ツール・同期方針の記録
│   ├── WINDOWS_SETUP.md        # Windows PC 側の環境構築・プレイテスト手順
│   └── PROTOTYPE_TEST.md       # プロトタイプ v0.0.1〜v0.0.6 検証結果・チェックリスト
├── Tools/                      # 環境チェック・ヘッドレステスト実行スクリプト
├── Tests/                      # リポジトリ全体の検証用ディレクトリ
├── AGENTS.md                   # AI エージェント向け開発ルール
├── README.md                   # 本ファイル
├── .gitignore                  # Godot / Unity キャッシュ・秘密情報・*.local.md 除外設定
└── .gitattributes              # 改行コード統一および Git LFS 管理対象
```

## ブランチ運用方針

- `main`: 動作確認済みの安定版
- `develop`: Windows PC でプレイテストする最新開発版（Windows 側は `Tools\update-windows.bat` から `develop` を取得）
- `feature/*`: 個別機能の実装・検証用ブランチ
- `v*` タグ: バージョンごとの記録（例: `v0.0.1`）

## ヘッドレス自動テストの実行（Linux サーバー）

```bash
./Tools/run-headless-tests.sh
```

## ドキュメントの読み方

各仕様書では、**「現時点の構想」**と**「未決定事項（検討中）」**を明確に区別して記載しています。
未決定事項を独断で確定せず、開発フェーズに応じて合意のうえで仕様化します。

AI エージェントは作業開始前に必ず `AGENTS.md` と関連する `Docs/*.md` を確認してください。
