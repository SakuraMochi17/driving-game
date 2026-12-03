# ENVIRONMENT.md — 開発サーバー環境・運用記録

最終確認日: 2026-12-03

> **環境固有情報の扱い**: ホスト名・内部 IP・使用ポート・既存サービス一覧・ローカル絶対パス・端末名などの環境固有情報は、ローカル専用ファイル `Docs/ENVIRONMENT.local.md`（`.gitignore` の `*.local.md` で Git 追跡対象外）に分離している。GitHub リポジトリには汎用的な構成・運用方針のみを記録する。

## 1. サーバー基本構成（概要）

| 項目 | 構成概要 |
| :--- | :--- |
| 役割 | 開発の主拠点（仕様管理・コード実装・AI 支援開発・ヘッドレス自動テスト） |
| OS | Ubuntu 26.04.1 LTS (Resolute Raccoon) |
| アーキテクチャ | x86_64（4コア / 4スレッド、RAM 約 14GiB、空き容量十分） |
| 3D 描画・プレイテスト | Windows PC 側で実施（本サーバーにはデスクトップ環境を導入せず、ヘッドレス検証のみを行う） |

## 2. 開発ツールの導入状況

### 2.1 基本開発ツール（すべて導入済み・動作確認済み）

| ツール | バージョン | 備考 |
| :--- | :--- | :--- |
| Git | `2.53.0` | `/usr/bin/git` |
| Git LFS | `3.7.1` | `/usr/bin/git-lfs`（ローカル有効化済み） |
| GitHub CLI (`gh`) | `2.106.0` | `/usr/bin/gh`（認証済み・HTTPS 利用） |
| Godot Engine (Standard) | `4.7.2.stable.official.ed1daf0bf` | `$HOME/.local/opt/godot/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64`（シンボリックリンク: `$HOME/.local/opt/godot/godot`）。非 .NET 版・ユーザー領域配置・システム PATH 未変更 |
| curl / wget | `8.18.0` / `1.25.0` | 導入済み |
| ca-certificates | `20261130ubuntu0.26.04.1` | 導入済み |
| build-essential | `gcc 15.2.0` / `g++ 15.2.0` / `make 4.4.1` | 導入済み |
| unzip / zip | `6.00` / `3.0` | 導入済み |
| rsync / jq / tmux / htop / tree | 導入済み | 動作確認済み |
| Python 3 + venv | `Python 3.14.4` / `python3-venv` | `python3 -m venv` 動作確認済み（`python3-pip` は未導入） |
| Node.js (LTS) + npm | `v22.14.0` / `npm 10.9.2` | `$HOME/.local/node/bin` に配置（後述の PATH 運用方針を参照） |
| Codex CLI | `codex-cli 0.173.0` | `$HOME/.local/node/bin/codex`（実行確認済み） |
| Tailscale | `1.106.3` | 稼働中（新規外部ポート開放なしでリモート接続可能） |

### 2.2 Godot Engine 導入詳細（Phase 3 試験採用）

- **バージョン**: `4.7.2-stable`（`4.7.2.stable.official.ed1daf0bf`、Standard / 非 .NET 版、Linux x86_64）
- **公式配布元**: `https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip`
- **チェックサム検証**: 公式 `SHA512-SUMS.txt` による `sha512sum -c` 検証 **OK**
- **配置先**: `$HOME/.local/opt/godot/4.7.2-stable/`（`$HOME/.local/opt/godot/godot` から参照。プロジェクトディレクトリ内にはエンジン本体を含めない）
- **Ubuntu 26.04 互換性**: 追加のシステムパッケージ導入や `sudo` 操作なしで、バージョン確認・ヘッドレス起動・リソースインポート・GDScript 解析・シーン起動・自動物理シミュレーションすべて正常動作を確認済み。

### 2.3 PATH の運用方針

- 現時点では既存のホームディレクトリ設定（`~/.profile` 等）やシステム全体の `PATH` を変更しない。
- Node.js / Codex CLI は必要な非対話シェルやプロジェクト内スクリプトでのみ以下を明示する。

```bash
export PATH="$HOME/.local/node/bin:$PATH"
```

- Godot は `$HOME/.local/opt/godot/godot`（または環境変数 `GODOT_BIN`）をテストスクリプト（`Tools/run-headless-tests.sh`）から直接参照する。

### 2.4 未導入ツール（現段階では対象外）

- **.NET SDK**: 未導入（Godot Standard 版 + GDScript を使用しているため不要）。
- **Unity**: 未導入。
- **Syncthing**: 未導入（現時点では Git + Git LFS のみで連携）。

## 3. 既存サービス・ネットワークへの配慮

- 本サーバー上の既存サービスの停止・再起動、OS アップグレード、デスクトップ環境導入、SSH / Tailscale / ファイアウォール設定の変更、新規ポート開放は一切行っていない。
- 固有のサービス一覧・ポート・ネットワーク情報はローカル専用の `Docs/ENVIRONMENT.local.md` で管理する。

## 4. Git / GitHub リポジトリ設定状況

- **デフォルトブランチ**: `main`（技術検証用ブランチ: `prototype/godot`）
- **ローカル Git 設定（`git config --local`）**: リポジトリローカルのみに `user.name` および GitHub noreply メールアドレスを設定。グローバル設定は未変更。
- **リモートリポジトリ**: GitHub プライベートリポジトリ `SakuraMochi17/driving-game`（`origin`、HTTPS 経由）
- **Git LFS**: `git lfs install --local` 有効化済み
- **Godot キャッシュと UID 管理**: `.gitignore` により `Game/.godot/` 等の自動生成キャッシュは除外しつつ、リソース参照維持に必要な `*.gd.uid` ファイルは Git で追跡する。

## 5. フェーズ別 構築・検証記録

### 5.1 Phase 1.5〜2（2026-12-03 完了）

- 基本開発ツール検証、Git LFS ローカル有効化、`.gitignore` / `.gitattributes` 検証
- 環境固有情報の `Docs/ENVIRONMENT.local.md` 分離と機密スキャン
- 初回コミット作成・GitHub Private リポジトリ `SakuraMochi17/driving-game` 作成・`main` push 完了

### 5.2 Phase 3（2026-12-03 実施）

- Godot `4.7.2-stable`（Standard / Linux x86_64）をユーザー領域へ導入し、SHA512 検証・ヘッドレス動作確認を完了
- `prototype/godot` ブランチ上で最小 3D ドライブプロトタイプ v0.0.1（`Game/`）を実装
- ヘッドレス自動テストスクリプト `Tools/run-headless-tests.sh` および `Game/tests/headless_smoke_test.gd` を作成し、全 4 ステップ（14 アサーション）PASS を確認（詳細は `Docs/PROTOTYPE_TEST.md`）
- `Docs/WINDOWS_SETUP.md`, `Docs/TECHNICAL_DESIGN.md`, `Docs/DEVELOPMENT_ROADMAP.md`, `Docs/PROTOTYPE_TEST.md`, `README.md` を更新

### 5.3 未実施・次フェーズ以降の事項

- `prototype/godot` ブランチの GitHub push（ユーザー承認後に実施）
- Windows PC 実機での Godot `4.7.2-stable` 導入・clone・プレイテスト（描画品質・操作感・実機 FPS 検証）
- プレイテスト結果を踏まえた Godot 正式採用判断と `main` マージ判断
- 外出先ネットワークからの実 SSH + Tailscale 接続テスト
