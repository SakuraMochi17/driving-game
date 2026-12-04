# WINDOWS_SETUP.md — Windows PC 側セットアップ・プレイテスト手順

本ドキュメントは、Windows PC に開発環境と完全に同じバージョンの Godot Engine を導入し、GitHub リポジトリ（`SakuraMochi17/driving-game`）からソースと Git LFS アセットを取得してプレイテストするための手順書です。

> **基本運用方針**:
> - **実装・仕様管理・AI コード生成・ヘッドレステスト**: Linux 開発環境で行う
> - **ゲームの実行・3D 描画・プレイテスト**: Windows PC で行う
> - **同期方式**: 現時点では **Git（GitHub リポジトリ + Git LFS）のみ** を使用する（Syncthing は未導入）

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

## 3. GitHub 認証（必要時）と Git LFS の設定

### 3.1 GitHub 認証（アクセス制限時または push を行う場合のみ）

リポジトリが非公開の場合や、push / PR を行う場合は GitHub CLI で認証します（公開リポジトリの閲覧・clone のみなら不要です）。

```powershell
gh auth login
```

対話プロンプトでは `GitHub.com` → `HTTPS` → `Yes`（Authenticate Git）→ `Login with a web browser` を選択し、ご自身の GitHub アカウントでログインします。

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

# リポジトリを clone
git clone https://github.com/SakuraMochi17/driving-game.git
# または GitHub CLI: gh repo clone SakuraMochi17/driving-game

cd C:\dev\driving-game

# （コミットを行う場合のみ）リポジトリローカルの Git ユーザー設定
git config --local user.name "<your-github-username>"
git config --local user.email "<your-email>"

# 安定版（main / v0.0.4）を確認する場合はそのまま、最新開発版（develop）を試す場合は以下を実行
git fetch origin --tags
# git checkout -b develop origin/develop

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

## 6. 操作方法（v0.0.4）

初期状態は **`P` レンジ・エンジン停止（`OFF`）** です。走り出すには **`I` でエンジン始動 → `S`（フットブレーキ）を押しながら `E` を 3 回押して `D` レンジへ** 切り替えてください。

| キー | 動作 |
| :--- | :--- |
| `I` | エンジン始動 / 停止 |
| `Q` / `E` | シフト操作（`Q`: P 方向、`E`: D 方向 — `P <-> R <-> N <-> D`） |
| `W`（または `↑`） | アクセル（P/N レンジでは空ぶかし、R レンジでは後退、D レンジでは前進） |
| `S`（または `↓`） | フットブレーキ（P レンジ解除時は押し続けながら `E`） |
| `A` / `D`（または `←` / `→`） | ステアリング（左 / 右） |
| `Space` | パーキングブレーキ（P レンジのパーキングロックとは独立） |
| `C` | カメラ視点切り替え（後方追従 `Chase` ↔ 運転席 `Driver`） |
| `R` | 車両を初期位置へリセット |
| `Esc` | ポーズ / 再開 |

---

## 7. プレイテスト項目（v0.0.4）

Linux サーバーのヘッドレステストでは確認できない **音質・音量・運転感覚・変速フィール** を中心に確認してください。

1. **起動直後とエンジン始動・停止**:
   - HUD が `v0.0.4 (Godot 4.7.2)`、`[P] R N D | GEAR: P`、`ENGINE: OFF`、`RPM: 0` になっているか。
   - `I` キーでクランキング始動音が鳴り、`ENGINE: ON`・約 `750 rpm` のアイドリングに移行するか。
   - P / N レンジで `W` を踏むと空ぶかしでき、`6800 rpm` 付近でレブリミットがかかるか。再度 `I` で停止音が鳴って止まるか。
2. **シフト安全制御と各レンジの動作**:
   - ブレーキ（`S`）を踏まずに `E` を押すと P 解除が拒否され、HUD に案内メッセージが出るか。
   - `S + E` で `P -> R -> N -> D` へ切り替えられ、走行中に `P` や逆方向レンジへ切り替えようとすると拒否されるか。
   - `D` レンジでペダルを離すとクリープ現象でゆっくり前進するか。`R` レンジでバックランプが点灯し `W` で後退するか。
   - `N` レンジでアクセルを踏んでも進まず、`Space`（パーキングブレーキ）が P レンジとは独立して機能するか。
3. **AT 自動変速・キックダウン・エンジンブレーキ**:
   - `D` レンジで加速すると `D1 -> D2 -> D3 -> D4` と自動変速し、回転数とエンジン音が変化するか。
   - 走行中に `W` を離すとエンジンブレーキで緩やかに減速し、全開踏込時にキックダウンが機能するか。
4. **車両サウンドの品質**:
   - 始動音・アイドリング・高回転走行音・停止音・ロードノイズ・風切り音に不自然な音飛び・音割れ（クリッピング）・急激な音量変化がないか。
5. **既存機能の回帰と Godot 終了後の Git 差分**:
   - 横転対策、運転席カメラ固定、ステアリング配置、ブレーキ/バックランプ、HUD 警告灯に問題がないか。
   - Godot 終了後に `git status` で `Game/project.godot` に不要な差分が出ていないか。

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
- **Windows 側で修正した場合**: `git status` / `git diff` で機密情報や不要ファイルがないことを確認 → `git add` → `git commit` → `git push origin <作業ブランチ名>` 後、Linux 側で `git pull --ff-only` を実行する。
- **Godot / Unity キャッシュを Git 管理しない理由**: `Game/.godot/`（Godot）や `Library/`・`Temp/`（Unity）は、元アセットから自動再生成される大容量かつ OS/GPU 環境依存の派生データであり、Git 管理するとリポジトリ肥大化・頻繁なバイナリ競合・他環境での破損原因になるため `.gitignore` で除外している。一方、リソース参照維持に必要な `*.gd.uid` 等は Git で管理する。
