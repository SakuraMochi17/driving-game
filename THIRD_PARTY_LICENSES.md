# Third-Party Licenses / サードパーティ素材ライセンス一覧

> **リポジトリ本体のライセンスとの分離について**:
> 本リポジトリ本体のソースコード・独自シーン・独自アセット・独自ドキュメントはルート [`LICENSE`](LICENSE)（**All Rights Reserved** / `Copyright (c) 2026 SakuraMochi17`）により保護されています。
> サードパーティ素材は本体ライセンスの対象外であり、それぞれの原ライセンスに従います。本ファイルでは、本リポジトリに同梱しているサードパーティ素材の出典・ライセンス・配布時の義務を分離して記録します。

---

## 1. 同梱サードパーティ素材一覧（`develop` / `v0.0.6` 時点）

### BIZ UDGothic Regular（日本語対応フォント）

| 項目 | 内容 |
| :--- | :--- |
| ファイルパス | `Game/assets/fonts/BIZUDGothic-Regular.ttf`（約 4.45 MiB、Git LFS 管理） |
| バージョン | Ver. 1.05 |
| 著作権表示 | Copyright 2022 The BIZ UDGothic Project Authors (Morisawa Inc.) |
| 出典 | Google Fonts 公式リポジトリ（`https://github.com/google/fonts/tree/main/ofl/bizudgothic`） |
| ライセンス | **SIL Open Font License 1.1**（Reserved Font Name なし） |
| ライセンス全文 | [`Game/assets/fonts/OFL.txt`](Game/assets/fonts/OFL.txt)（由来メモ: [`Game/assets/fonts/README.txt`](Game/assets/fonts/README.txt)） |

#### 配布・利用時の義務および分離方針（SIL OFL 1.1）

- **ビルド配布物への同梱義務（条件 2）**: 本ゲームを無料・商用を問わずビルド配布する際は、配布物にも `OFL.txt` 全文および著作権表示を必ず同梱すること。
- **フォント単体販売の禁止（条件 1）**: フォント単体での販売は不可（ゲームへの同梱配布・商用ゲームへの組込みは可）。
- **本体ライセンスとの分離（条件 5）**: 将来リポジトリ本体に独自のライセンスを適用した場合でも、本フォント自体には引き続き SIL Open Font License 1.1 が適用される。

---

## 2. その他のアセット（現時点）

- **車両サウンド**: `AudioStreamGenerator` による自作リアルタイムプロシージャル合成のみ（外部音源ファイル不使用）。
- **3D モデル・テクスチャ**: Godot 標準プリミティブ形状およびマテリアルのみ（外部 3D モデル・画像アセット不使用）。
- **外部アドオン / プラグイン**: 未使用。

---

## 3. 外部素材を追加する際の管理ルール

今後、外部のフォント・音源・3D モデル・テクスチャ・プラグイン等を追加する場合は、必ず以下を実施する。

1. 配布元・著作権者・ライセンス種別・商用利用/再配布条件・帰属表示義務を事前に確認する。
2. ライセンス全文ファイル（`OFL.txt`, `LICENSE.txt` 等）および出典メモを素材と同じディレクトリへ同梱する。
3. `.gitattributes` の Git LFS 管理対象およびファイルサイズ（GitHub LFS 上限 2 GB / ファイル、月間無料枠 10 GB ストレージ・10 GB 帯域幅）を事前に確認する。
4. 本ファイル（`THIRD_PARTY_LICENSES.md`）へ素材名・パス・出典・ライセンス・義務を追記する。
