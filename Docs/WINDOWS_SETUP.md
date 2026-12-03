# WINDOWS_SETUP.md — Windows PC 側セットアップ・プレイテスト手順

本ドキュメントは、Windows PC に Linux 開発サーバーと完全に同じバージョンの Godot Engine を導入し、GitHub プライベートリポジトリから `driving-game` を取得してプレイテストするための手順書です。

> **基本運用方針**:
> - **実装・仕様管理・AI コード生成・ヘッドレステスト**: Linux 開発サーバーで行う
> - **ゲームの実行・3D 描画・プレイテスト**: Windows PC で行う
> - **同期方式**: 現時点では **Git（GitHub プライベートリポジトリ + Git LFS）のみ** を使用する（Syncthing は未導入）

---

## 1. 必要なソフトウェア

Windows PC に以下を導入してください。

| ソフトウェア | 用途 | 導入方法（例） |
| :--- | :--- | :--- |
| **Git for Windows** | リポジトリの clone / pull / push | `winget install --id Git.Git -e` または公式サイト |
| **Git LFS** | 大容量アセット管理（Git for Windows 同梱可） | `winget install --id GitHub.GitLFS -e` または公式サイト |
| **GitHub CLI (`gh`)** | GitHub 認証・リポジトリ操作（推奨） | `winget install --id GitHub.cli -e` または公式サイト |
| **Godot Engine `4.7.2-stable` (Standard 版)** | ゲームの実行・3D 描画・プレイテスト | 次節の公式リリースから手動取得（**Linux 側と完全一致のバージョンを使用**） |

---

## 2. Linux 側と完全に同じ Godot バージョンの入手方法

Linux 開発サーバーには **Godot Engine `4.7.2-stable`（Standard 版・非 .NET 版）** を導入しています。シーンやプロジェクト設定の互換性を保つため、Windows 側も必ず同一バージョンを使用してください。

1. 公式 GitHub リリースページを開く:
   - `https://github.com/godotengine/godot/releases/tag/4.7.2-stable`
2. 以下の **Standard 版（非 .NET 版）** をダウンロードする:
   - ファイル名: `Godot_v4.7.2-stable_win64.exe.zip`
   - ※ `mono` と付く .NET 版ではない方を選んでください。
3. （推奨）PowerShell で SHA512 チェックサムを検証する:
   ```powershell
   Get-FileHash .\Godot_v4.7.2-stable_win64.exe.zip -Algorithm SHA512
   ```
   先頭・末尾が公式 `SHA512-SUMS.txt` の値と一致することを確認します:
   `83decd58fdf67b9d657958a1ae6bf1929c20785315a81effe245874cdc57acb709bf868e00778a96984338c1b29dafdb453c6847747694621c6ecf5da2259993`
4. ZIP を展開し、任意のツール用フォルダ（例: `C:\Tools\Godot\4.7.2-stable\`）に配置します。
   - **重要**: 展開した実行ファイルを `driving-game` リポジトリ内には置かないでください。
   - 同梱の `Godot_v4.7.2-stable_win64_console.exe` を使うと、エラーログをコンソールで確認しやすくなります。

---

## 3. GitHub 認証と Git LFS の設定

### 3.1 GitHub 認証（初回のみ）

本リポジトリは Private リポジトリのため認証が必要です。

```powershell
gh auth login
```

対話プロンプトでは `GitHub.com` → `HTTPS` → `Yes`（Authenticate Git）→ `Login with a web browser` を選択し、`SakuraMochi17` でログインします。

```powershell
gh auth status
```

### 3.2 Git LFS の有効化（clone 前に初回のみ）

```powershell
git lfs install
git lfs version
```

---

## 4. GitHub からの clone と Git LFS アセット取得

日本語やスペースを含まない短いパス（例: `C:\dev\`）への clone を推奨します。

```powershell
mkdir C:\dev
cd C:\dev

# Private リポジトリを clone
gh repo clone SakuraMochi17/driving-game
# または: git clone https://github.com/SakuraMochi17/driving-game.git

cd C:\dev\driving-game

# リポジトリローカルの Git ユーザー設定（グローバル設定を変更しない場合）
git config --local user.name "SakuraMochi17"
git config --local user.email "127027577+SakuraMochi17@users.noreply.github.com"

# Windows 側の標準追跡ブランチ（develop）へ切り替え
git fetch origin --tags
git checkout -b develop origin/develop

# Git LFS 管理対象アセットを取得・確認
git lfs pull
git lfs status
```

---

## 5. `Game/project.godot` のインポートとエディタからの実行

1. `Godot_v4.7.2-stable_win64.exe`（またはログ確認用 `Godot_v4.7.2-stable_win64_console.exe`）を起動します。
2. プロジェクトマネージャー画面で **「インポート (Import)」** をクリックします。
3. `C:\dev\driving-game\Game\project.godot` を選択し、**「インポートして編集 (Import & Edit)」** をクリックします。
4. 初回読み込み時に `Game/.godot/` キャッシュが自動生成されます（`.gitignore` により Git 追跡対象外です）。
5. エディタが開いたら、右上の **再生ボタン（▶）** または **`F5` キー** を押してメインシーン（`res://scenes/world/main_test_world.tscn`）を実行します。

---

## 6. 操作方法（プロトタイプ v0.0.1）

| キー | 動作 |
| :--- | :--- |
| `W`（または `↑`） | アクセル（前進） |
| `S`（または `↓`） | 走行中はブレーキ ／ 停止状態からは後退（バック） |
| `A` / `D`（または `←` / `→`） | ステアリング（左 / 右） |
| `Space` | パーキングブレーキ |
| `C` | カメラ視点切り替え（後方追従 `Chase` ↔ 運転席 `Driver`） |
| `R` | 車両を初期位置へリセット |
| `Esc` | ポーズ / 再開 |

---

## 7. プレイテスト項目（v0.0.3）

Linux サーバーのヘッドレステストでは確認できない **描画品質・運転席視界・操作感・実機 FPS** を中心に確認してください（チェックリストの詳細は `Docs/PROTOTYPE_TEST.md` も参照）。

1. **バージョン表示と基本動作**: HUD 左上が `v0.0.3 (Godot 4.7.2)` になっており、v0.0.2 で良好だった加速・低速操作感・急旋回安定性・坂道走行・後方追従カメラが維持されているか。
2. **停車時の速度表示・トリップ（重点項目）**:
   - パーキングブレーキ（`Space`）や無入力で停車した際、速度計が `0 km/h` で安定し `1 km/h` へちらつかないか。
   - 停車中にトリップメーターが増えないか。低速で少し動かしたときは速度が適切に表示されるか。
3. **ブレーキランプとパーキングブレーキ警告灯（重点項目）**:
   - 後方視点で `Space` 単独（パーキングブレーキのみ）を押したとき、ブレーキランプが消灯し、HUD に赤い `(!) PARKING BRAKE` が表示されるか。
   - `S`（フットブレーキ）または `Space + S` 同時押しのとき、ブレーキランプが点灯するか。停止からの `S`（後退）でバックランプのみ点灯するか。
4. **運転席カメラの固定とステアリング配置（重点項目）**:
   - `C` で運転席視点にし、フル加速・急ブレーキ・急旋回・坂道走行しても視点が後方へ取り残されず車内にしっかり固定されているか。
   - ステアリングホイール全体がダッシュボードに埋まらず自然に見え、操舵に連動して回転するか。
5. **Godot エディタ保存時の差分**: `Game/project.godot` を開いて実行・終了しても不要な `git status` 差分が発生しないか。

---

## 8. エラーログの取得方法

問題やエラーが発生した場合は、以下のいずれかでログを取得して Linux 側での修正に共有してください。

1. **Godot エディタ内のパネル**:
   - エディタ下部の **「出力 (Output)」** タブおよび **「デバッガ (Debugger) → エラー (Errors)」** タブの内容をコピーする。
2. **コンソール付き実行ファイルで起動**:
   - `Godot_v4.7.2-stable_win64_console.exe` から起動すると、黒いコンソールウィンドウに標準出力・エラーがリアルタイム表示される。
3. **ログファイルから直接取得**:
   - Godot の既定ログ出力先:
     `%APPDATA%\Godot\app_userdata\driving-game (Prototype v0.0.1)\logs\godot.log`

---

## 9. Linux 側からの変更を反映する方法（`develop` 運用・バッチファイル対応）

本プロジェクトのブランチ運用は以下のとおりです。

- **`main`**: 動作確認済みの安定版
- **`develop`**: Windows PC でプレイテストする最新開発版（**Windows 側の標準追跡ブランチ**）
- **`feature/*`**: 個別機能の実装・検証用ブランチ
- **`v*` タグ**: バージョンごとの記録（例: `v0.0.1`）

### 方法 A: バッチファイルでワンクリック更新（推奨）

1. Godot エディタを閉じる。
2. エクスプローラーで `C:\dev\driving-game\Tools\update-windows.bat` をダブルクリックする（未コミット変更がある場合は自動停止するため安全です）。
3. `Update complete!` と最新コミットが表示されたら、Godot を開いて `F5` でプレイテストする。

### 方法 B: PowerShell で手動更新する場合

初回のみ（`prototype/godot` 等から `develop` へ切り替える場合）:

```powershell
cd C:\dev\driving-game
git fetch origin --tags
git checkout -b develop origin/develop
git lfs pull
```

2 回目以降（すでに `develop` ブランチにいる場合）:

```powershell
cd C:\dev\driving-game
git status
git pull --ff-only origin develop
git lfs pull
```

※ Windows 側で変更を行いたい場合や、安定版を確認したい場合（`git checkout main`）も、必ず `git status` で作業ツリーがクリーンであることを確認してください。

---

## 10. Windows 側での変更反映と競合防止ルール

- **基本運用**: 原則として **Linux サーバー（実装）→ GitHub → Windows PC（pull・プレイテスト）** の片方向ワークフローとし、両環境での同時編集を行わない。
- **Windows 側で修正した場合**: `git status` / `git diff` で機密情報や不要ファイルがないことを確認 → `git add` → `git commit` → `git push origin prototype/godot` 後、Linux 側で `git pull --ff-only` を実行する。
- **Godot / Unity キャッシュを Git 管理しない理由**: `Game/.godot/`（Godot）や `Library/`・`Temp/`（Unity）は、元アセットから自動再生成される大容量かつ OS/GPU 環境依存の派生データであり、Git 管理するとリポジトリ肥大化・頻繁なバイナリ競合・他環境での破損原因になるため `.gitignore` で除外している。一方、リソース参照維持に必要な `*.gd.uid` 等は Git で管理する。
