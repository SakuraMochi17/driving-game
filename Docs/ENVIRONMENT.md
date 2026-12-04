# ENVIRONMENT.md — 開発環境・運用方針

最終確認日: 2026-12-04

> **環境固有情報の扱い**: ホスト名・内部 IP・使用ポート・既存サービス一覧・ローカル絶対パス・端末名などの環境固有情報は、ローカル専用ファイル `Docs/ENVIRONMENT.local.md`（`.gitignore` の `*.local.md` で Git 追跡対象外）に分離しています。本リポジトリには汎用的な構成・運用方針のみを記録します。

## 1. 開発体制の基本構成

| 項目 | 構成概要 |
| :--- | :--- |
| 主開発拠点（Linux） | 仕様管理・コード実装・AI 支援開発・ヘッドレス自動テスト（デスクトップ環境なし） |
| 検証拠点（Windows PC） | ゲーム実行・3D 描画・サウンド聴感・入力デバイス確認・プレイテスト |
| 基準 OS（Linux 側） | Ubuntu LTS（x86_64） |
| 同期・バージョン管理 | GitHub リポジトリ（`SakuraMochi17/driving-game`）+ Git LFS |

## 2. 採用エンジン・必須ツール

### 2.1 必須ツール

| ツール | 構成・備考 |
| :--- | :--- |
| **Godot Engine (Standard 版・非 .NET 版)** | **`4.7.2-stable`**（`4.7.2.stable.official.ed1daf0bf`）。Linux 側・Windows 側とも同一バージョンを使用する |
| **Git** | バージョン管理 |
| **Git LFS** | 大容量アセット管理（`.gitattributes` に基づきフォント・音声・3D モデル等を追跡） |
| **GitHub CLI (`gh`)** | 任意（認証・リポジトリ操作補助） |

### 2.2 Linux 側 Godot Engine の導入方針

- **バージョン**: `4.7.2-stable`（Standard / 非 .NET 版、Linux x86_64）
- **公式配布元**: `https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip`
- **チェックサム検証**: 公式 `SHA512-SUMS.txt` による `sha512sum -c` 検証を実施
- **配置先（例）**: `$HOME/.local/opt/godot/4.7.2-stable/`（シンボリックリンク `$HOME/.local/opt/godot/godot`、または環境変数 `GODOT_BIN` で指定。プロジェクトディレクトリ内にはエンジン本体を含めない）
- **ヘッドレス運用**: 追加のデスクトップ環境やシステム全体への変更なしで、リソースインポート・GDScript 構文解析・シーン起動・物理シミュレーション自動テスト（`./Tools/run-headless-tests.sh`）を実行可能。

### 2.3 対象外ツール（現段階）

- **.NET SDK**: 不要（Godot Standard 版 + GDScript を採用）。
- **Unity**: 未導入。
- **Syncthing**: 未導入（Git + Git LFS のみで同期）。

## 3. Git / Git LFS 運用方針

- **ブランチ運用**:
  - `main`: 動作確認済みの安定版（`v0.0.1`, `v0.0.3`, `v0.0.4` タグ作成済み）
  - `develop`: Windows PC でプレイテストする最新開発版（`v0.0.6` まで反映済み）
  - `feature/*` / `fix/*`: 個別機能・不具合修正用ブランチ
- **Godot キャッシュと派生ファイル**:
  - `.gitignore` により `Game/.godot/` や `*.translation` 等の自動生成キャッシュは除外する。
  - リソース参照維持に必要な `*.gd.uid` や翻訳原典 `Game/assets/i18n/translations.csv` は Git で追跡する（`.translation` は Godot の初回インポート時に自動生成される）。
- **Git LFS 運用と容量管理（GitHub 公式従量課金仕様）**:
  - GitHub Free / Pro の月間無料枠は **ストレージ 10 GB / 月・帯域幅 10 GB / 月**、1 ファイル上限 **2 GB**。
  - 予算設定を `$0` に保つことで超過課金を防げる（無料枠を超過した場合は月末まで LFS の push / pull がブロックされ、翌月 1 日にリセットされる）。
  - 現時点（`develop` / `v0.0.6`）の LFS 管理対象は `Game/assets/fonts/BIZUDGothic-Regular.ttf`（約 4.45 MiB）の 1 ファイルのみ。今後 3D モデルや録音音源を増やす際は容量と無料枠を事前確認する。

## 4. 読み取り専用環境チェック

Linux 側での基本ツール・リポジトリ・Godot 導入状況の確認には以下を利用できます（ホスト名・IP・接続情報などの環境固有情報は出力しません）。

```bash
./Tools/check-environment.sh
```
