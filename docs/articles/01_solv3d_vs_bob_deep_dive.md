# Bob（Rattle）の次を作る：AIエージェント用 GPU ネイティブ 3D モデリングエンジン `solv3d` をゼロから作った話【徹底比較・実測ベンチマーク・動画付き】

> 外部依存ゼロ・**834 KB** の単一 Apple Silicon ネイティブバイナリ。
> 拘束ファースト DSL ＋ 自動最適化 `solve` ＋ Rattle 流 `ensures` 契約 ＋ Apple M4 Metal GPU 6面診断シート（24〜88ms）＆ 360°動画生成。

---

## 1. きっかけ：`Bndrwe/bob` が切り開いた世界と、残された「本当のボトルネック」

AIエージェント向け3Dモデリングエンジン **[Bndrwe/bob](https://github.com/Bndrwe/bob)** は画期的です。
Anthropic の形式検証言語 **Rattle** で書かれた 1.08 MB の単一バイナリで、Blender 比で最大 407 倍速（平均 3.20 ms）のモデリングと、エージェントが読める幾何チェック（`watertight`, `genus`, `near-miss` 警告）を実現しました。

しかし、実際に AI エージェントに3Dモデルを作らせてみると、**「1回の実行が 3ms か 0.3ms か」は人間から見た体感速度のボトルネックではありません**。
実際に時間の 99% を溶かしているのは次の4つです：

1. **LLM の座標手計算ミスによる往復ターン（1ターン 5〜20 秒）**
   - `move(0.41, 0, 0.5)` と書いて「取っ手が 0.5mm 浮いています（warning）」と言われ、もう1ターン LLM に直させる。
2. **寸法・体積・重心の当てずっぽう試行錯誤**
   - 「容量を合わせたい」「自立させたい」を LLM が勘で数値を変えながら何度も再実行する。
3. **CPU パストレーサーのレンダリング待ち（数秒〜数分）＆ 1視点の盲点**
   - 1枚確認するのに時間がかかり、しかも斜視1枚だけでは「裏側の貫通」「内部の肉厚不足」「45度超のオーバーハング」を見落とす。
4. **macOS（Apple Silicon）での Docker + QEMU オーバーヘッド**
   - Rattle は x86-64 Linux 専用ターゲットのため、Mac 上ではネイティブ実行できず、しかも Apple Silicon の Rosetta では不具合が出るため QEMU エミュレーションが必須になる。

**「ならば、この4つのボトルネックをアーキテクチャレベルで全部ひっくり返す“第2世代”をゼロから作ろう」**——そうして外部依存ゼロ・フルスクラッチで作ったのが **`solv3d`** です。

![Architecture Shift: Gen-1 vs solv3d](../images/architecture_compare.png)

---

## 2. 徹底比較：Blender vs Bob vs `solv3d`

※ Bob および Blender の数値は `Bndrwe/bob` 公式 README（31パーツ幾何平均・Linux 4-core CPU）記載の公開値、**`solv3d` は Apple M4（macOS ARM64 ネイティブ・Metal GPU）上の実測中央値**です。計測環境と表現手法（メッシュCSG vs GPU SDFハイブリッド）が異なるため、アーキテクチャのトレードオフとして比較しています。

| 比較軸 | Blender 4.0 (`bpy`) | Bob 0.1.7 (Rattle) | **`solv3d` (Swift 6 + Metal)** |
|---|---|---|---|
| **実行ファイルサイズ** | 149 MB ＋ ライブラリ 467 MB | 1.08 MB（単一静的バイナリ） | **834 KB**（単一ネイティブバイナリ・依存ゼロ） |
| **macOS Apple Silicon** | ネイティブ（起動 413ms） | 非対応（Docker ＋ QEMU 必須） | **100% ネイティブ ARM64 ＋ Metal GPU** |
| **言語仕様サイズ** | 膨大（`bpy` 補助コード含め平均719トークン/スクリプト） | `bob spec` 約 1,300 トークン | `solv3d spec` **約 950 トークン**（1画面完結） |
| **パーツ配置方式** | 絶対座標 | 絶対座標 ＋ near-miss 警告で再修正 | **拘束ファースト**（`rest_on`, `center_on`, `attach`, `align`） |
| **寸法の自動最適化** | なし | なし | **内蔵 `solve(...)` ソルバ**（体積・高さ・安定性を自動収束） |
| **正しさの検証** | なし | 幾何レポート＋警告 | **Rattle 流 `ensures { ... }` 契約ゲート**（水密・自立・肉厚・オーバーハング・非干渉） |
| **ジオメトリ表現** | メッシュ BMesh / CSG | メッシュ Exact Boolean / BSP | **GPU SDF（符号付き距離場）**（`smooth_add` 破綻ゼロ・100%水密保証） |
| **レンダリング速度 (1280×720)** | 数秒〜数分 | CPU パストレーサー（数秒〜数分） | **188〜680 ms**（Apple M4 Metal GPU・4xMSAA PBR＋反射） |
| **視覚フィードバック** | 1視点 | 1視点（`--preview` 400px） | **24〜88 ms で6面診断コンタクトシート**（斜視/3面図+重心/中央断面/45°オーバーハング） |
| **並列デザイン探索** | 1案ずつ | 1案ずつ | **`variants` で4案を 134 ms 一括GPU描画** |
| **360° 回転動画出力** | 時間がかかる | CPUフレーム連番 | **GPU 直接パイプ → MP4 & 高画質GIF（数秒）** |
| **メッシュ出力** | GLB / STL / OBJ | GLB / STL / OBJ（3.2ms/小パーツ） | **GPU 3Dグリッド ＋ Surface Nets** → 水密 GLB 2.0 (PBR) / STL / OBJ（28〜135ms） |
| **AIエージェント接続** | 外部アドオン | CLI / MCP / `SKILL.md` | CLI / ゼロ依存 MCP / `SKILL.md` / ライブWebビューア |

---

## 3. `solv3d` を特徴づける 5 つのブレイクスルー

### ① 座標計算を LLM から奪う「拘束ファースト DSL」
Bob では「取っ手と本体が 0.0055 離れている」と警告が出てから LLM が座標を直します。
`solv3d` では**そもそも絶対座標を書きません**：

```text
table = box(360mm, 280mm, 18mm, round=3mm) | z0(-18mm) | mat("walnut")
_body = cyl(r=cup_r, h=cup_h, round=4mm) | rest_on(table.top)
_handle = torus(R=26mm, r=6.5mm)
        | rot(90, 0, 0)
        | attach(_body.side("+X"), overlap=10mm, offset=(0, 0, 2mm))
mug = _body | smooth_add(_handle, k=6mm) | mat("ceramic")
```
テーブル厚みやカップ半径を変えても、マグはテーブル上面にピタリと接地し、取っ手は常に `+X` 側面に 10mm 確実に接合されます。

### ② 「意図は LLM、数値調整はソルバ」— `solve(...)` ブロック
```text
param cup_r = 42mm in [34mm, 58mm]
param cup_h = 98mm in [72mm, 130mm]

solve(cup_r, cup_h) {
  volume(mug) == 175ml
  height(mug) == 104mm
  stands_upright(mug)
}
```
LLM が電卓代わりに推論ターンを消費する代わりに、エンジン内蔵の有界 Nelder-Mead ソルバが体積・高さ・自立条件を自動収束させます。

### ③ Rattle に着想を得た 3D 幾何・物理契約 `ensures { ... }`
Bob の実装言語である Anthropic Rattle の真髄は「コードに `ensures { ... }` 契約を埋め込み、仕様違反を絶対に通さない」思想です。
`solv3d` はこれを **3D モデリングの物理・製造制約** に持ち込みました：

```text
ensures {
  watertight(bracket)
  stands_upright(bracket)
  components(bracket) == 1
  overhang(bracket) <= 0.35
  min_wall(bracket) >= 3.5mm
}
```
- 底面支持多角形（2D凸包）と重心投影の距離 `support_margin_mm` を厳密計算して **「置いた瞬間に倒れないか」** を判定。
- 法線から **3Dプリントの45°オーバーハング比率** と、内向きレイマーチによる **最小肉厚（mm）** を算出。

### ④ シェーダー再コンパイル 0ms の Metal GPU SDF ＋ 6面診断シート
シーン AST を 64 バイト固定長のフラット命令列（`GPUOp`）へコンパイルし、プリコンパイル済み Metal コンピュートシェーダーに `MTLBuffer` 経由で渡します。
- モデルを書き換えても **シェーダー再コンパイル時間は 0 ms**。
- 1回のGPU実行（**24〜88 ms**）で、AIエージェント専用の **6面診断コンタクトシート（1200×600）** を生成：
  1. `PERSPECTIVE`（スタジオ PBR 斜視）
  2. `FRONT -Y`（正面直交＋グリッド）
  3. `RIGHT +X`（側面直交＋グリッド）
  4. `TOP +Z COM`（上面直交＋**重心赤クロスヘア**）
  5. `SECTION Y=C`（**中央断面図＋SDF距離等高線**）
  6. `OVERHANG 45`（**3Dプリント45°オーバーハング・ヒートマップ**）

### ⑤ 100% 水密 GPU Surface Nets ＆ 並列デザイン探索
SDF 3D グリッド評価を Metal GPU のコンピュートシェーダーで並列実行し、Surface Nets ＋ SDF 勾配ニュートン射影でクリーンな共有頂点メッシュを抽出。**100% 閉じた水密ソリッド**として GLB 2.0（Y-up・PBRマテリアル付き）・バイナリ STL・OBJ を数十ミリ秒で書き出します。

---

## 4. 実録ケーススタディ：6面診断シートと契約が「26ms でバグを秒殺した瞬間」

開発中のテストで、`examples/mug.s3d` の初回実行時に非常に象徴的な出来事が起きました。

- 最初、内側をくり抜く円柱 `_inner` をうっかり中心基準 `at(0, 0, _outer.min.z + wall + 2mm)` で配置してしまった。
- 斜視の Beauty レンダリングだけ見ると、一見ただの白い円柱マグカップに見える。
- ところが **`solv3d` は即座に2つの証拠を突きつけた**：
  1. `ensures` 契約が **`[FAIL] min_wall(mug) >= 3.5mm (actual=2.43mm)`** で停止。
  2. **26 ms** で生成された 6面診断シートの **`SECTION Y=C`（中央断面図）** が、**「マグの上面に蓋が閉じていて底面側が抜けてしまっている」** ことを一発で可視化！
- そこで `_inner` を底面基準 `| z0(_outer.min.z + wall + 2mm)` に1行直して再実行した結果がこちらです：

![Ceramic Mug 6-View Diagnostic Sheet (Fixed & All Contracts PASS)](../images/mug_sheet.png)

断面図が完全に中空マグになり、最小肉厚 `6.04 mm`、重心マージン `29.8 mm`、テーブル接触 `gap=0.0 mm` で **全契約 PASS**。
**「視覚（断面・重心・オーバーハング）× 数値契約（ensures）」の同時フィードバックが、AIエージェントの自己修正ループを劇的に短縮する** ことが実証されました。

---

## 5. 実測ベンチマーク（Apple M4 / macOS 26.2 / Native ARM64 + Metal）

### 5-1. 同一マシン（Apple M4）直接対決：`solv3d` vs Blender 5.3.1 vs Python `manifold3d`

まったく同じ **L字パイプブラケット（25mmパイプ穴＋4点M6ボルト穴）** を用い、プロセス起動（Cold Start）からディスク書き出し完了までの End-to-End 時間を Apple M4 上で各 3 回計測した中央値です（再現スクリプト：`bench/head_to_head.py`）。

![Same-Machine Head-to-Head Benchmark on Apple M4](../images/head_to_head_chart.png)

| エンジン（同マシン Apple M4 実測） | 起動→GLB出力 | 起動→1280×720描画 | 6面診断シート | スクリプト量<br>(語+記号) | 拘束 / `ensures` 契約 | 備考 |
|---|---:|---:|---:|---:|:---:|---|
| **`solv3d` (834 KB・Metalネイティブ)** | **93.6 ms** | **391.6 ms** *(4xMSAA)* | **108.8 ms** | **409** | **両方あり** | 物理診断・滑らかリブフィレット・契約ゲート込み |
| **Python (`manifold3d 4.0` + `trimesh`)** | 82.9 ms | なし | なし | 515 | なし | 内蔵レンダラなし・角丸フィレットなし・契約なし |
| **Blender 5.3.1 (ARM64 ネイティブ)** | 710.5 ms *(7.6倍遅)* | 2,058.5 ms *(5.3倍遅)* | なし | 1,185 *(2.9倍)* | なし | Cycles 16spp・単一視点のみ・角丸フィレットなし |
| *(参考)* Bob 0.1.7 (Rattle) | *(Macネイティブ不可)* | *(CPU数秒〜数分)* | なし | — | 警告のみ | x86-64 Linux 専用（macOSではDocker+QEMU必須） |

> **ポイント**：`solv3d` は **物理診断＋`ensures`契約検証＋滑らかフィレットを全部込み** で Python `manifold3d` とほぼ同等の 93.6ms、Blender 5.3.1 比で **モデリング 7.6 倍速・レンダリング 5.3 倍速（6面診断シート比較では 18.9 倍速）** を同マシン実測で叩き出しました。

### 5-1b. 「1個ずつ組む vs 空間ルール」16→1,024パーツ スケーリング ＆ Blender 本気GPU対決

「Blender を CPU Cycles ではなく最速の GPU モード（EEVEE / Cycles Metal GPU）にしたらどうなるか？」「部品数が 1,000 個を超えたらどうなるか？」まで、完全に手加減なしで同マシン Apple M4 上で実測しました（再現：`bench/run_fair_and_scaling.py`）。

![Fair Benchmark and 16 to 1024 Parts Scaling](../images/fair_benchmark_and_scaling.png)

1. **16 → 100 → 400 → 1,024 パーツ スケーリング対決**：
   - **`solv3d`（800×600 PBR 描画込み）**：`123ms` → `81ms` → `80ms` → **`80.2 ms`（1,024個でも完全にフラットな $O(1)$！）**
   - **Blender 5.3.1（描画なし・構築＋GLB出力のみ）**：`710ms` → `645ms` → `1,551ms` → **`8,119 ms`（1,024個で `solv3d` の 101.2倍遅い！）**
2. **180部品ジェットタービン（1280×720）Blender 本気GPU対決**：
   - `solv3d` 6面診断シート：**`1.38 s`** / 1280×720 PBR (2xMSAA)：**`1.83 s`** / (4xMSAA)：**`2.65 s`**
   - Blender 5.3.1 **EEVEE GPU（Blender最速モード）**：**`4.02 s`**（`solv3d` の **2.2〜2.9倍遅い**）
   - Blender 5.3.1 **Cycles CPU (32spp + OIDN)**：**`10.74 s`**（**5.9〜7.8倍遅い**）
   - Blender 5.3.1 **Cycles Metal GPU（クリーン起動）**：**`243.3 s`（約4分）** — `--factory-startup` のようなクリーンなエージェント環境では Metal カーネル再コンパイルが走って数分停止します（`solv3d` は固定バイトコード GPU SDF のため常に `22 ms` で初期化完了）。

### 5-2. 全5モデル・工程別ベンチマーク（Apple M4）

全 5 モデルについて、リリースビルド（**834 KB**）で各 3 回計測した中央値です。

![solv3d Benchmarks on Apple M4](../images/benchmark_chart.png)

### モデル別・全工程ミリ秒計測テーブル

| モデル | パーツ数 | パース＋拘束 | 物理＋契約診断 | 6面診断シート<br>(1200×600 GPU) | Beauty PBR<br>(1280×720 4xMSAA) | 水密 GLB 出力<br>(GPU Surface Nets) | GLB 三角形数 | 契約結果 |
|---|---:|---:|---:|---:|---:|---:|---:|:---:|
| **3D-Print L-Bracket** | 1 | **9.93 ms** | **5.09 ms** | **45.26 ms** | 312.63 ms | **27.82 ms** | 33,000 | **PASS** |
| **Brass & Marble Lamp** | 8 | **4.44 ms** | 28.68 ms | **38.92 ms** | 300.26 ms | 135.11 ms | 184,568 | **PASS** |
| **Robot 2-Finger Gripper** | 7 | 18.95 ms | 31.36 ms | **63.42 ms** | 504.36 ms | 87.03 ms | 128,424 | **PASS** |
| **LiDAR + Stereo Mount** | 8 | 17.36 ms | 38.81 ms | **88.61 ms** | 679.76 ms | 83.45 ms | 131,744 | **PASS** |
| **Ceramic Mug (`solve`付)** | 2 | 1,761 ms *(60反復最適化)* | **8.22 ms** | **24.46 ms** | **188.02 ms** | **31.43 ms** | 46,828 | **PASS** |

- **Metal パイプライン初期化**：約 **22 ms**（常駐サーバーモード `solv3d serve` では起動時 1 回のみ）
- **4案並列デザイン比較（`solv3d variants`）**：**133.87 ms**（840×640・4案一括描画）
- **360° ターンテーブル動画生成（`solv3d orbit`、48フレーム 800×600 2xMSAA → MP4 + GIF）**：
  - **Ceramic Mug**：GPU 描画 **2.01 秒（23.9 FPS）** / 総所要 4.14 秒 *(solve最適化+エンコード含む)* / MP4 325 KB
  - **3D-Print L-Bracket**：GPU 描画 **3.40 秒（14.1 FPS）** / 総所要 3.81 秒 / MP4 366 KB
  - **Robot 2-Finger Gripper**：GPU 描画 **5.88 秒（8.2 FPS）** / 総所要 6.33 秒 / MP4 362 KB
  - **LiDAR + Stereo Mount**：GPU 描画 **7.63 秒（6.3 FPS）** / 総所要 8.07 秒 / MP4 384 KB

---

## 6. 生成モデル ＆ 360° 回転動画ギャラリー

### 4案並列バリエーション探索（133.9 ms）
![Ceramic Mug Parallel Variants](../images/mug_variants.png)

### 360° GPU ターンテーブル動画（GIF プレビュー / 高画質 MP4 は `docs/media/`）

| Robot 2-Finger Gripper | LiDAR + Stereo Mount | 3D-Print L-Bracket | Ceramic Mug |
|---|---|---|---|
| ![Gripper Orbit](../media/robot_gripper_orbit.gif) | ![Sensor Mount Orbit](../media/sensor_mount_orbit.gif) | ![Bracket Orbit](../media/bracket_orbit.gif) | ![Mug Orbit](../media/mug_orbit.gif) |

### 1280×720 PBR スタジオ静止画

| | |
|---|---|
| ![Mug](../images/mug.png) | ![Robot Gripper](../images/robot_gripper.png) |
| ![Sensor Mount](../images/sensor_mount.png) | ![Desk Lamp](../images/desk_lamp.png) |

---

## 7. 誠実な現在地（トレードオフと今後のロードマップ）

`solv3d` にも明確なトレードオフがあります：
- **現時点の GPU バックエンドは Apple Silicon Metal 専用**：Linux / Windows で同じ爆速を出すには WebGPU (`wgpu`) または Vulkan / CUDA バックエンドの追加が必要です。
- **極めてシャープな大面積CAD面や STEP 出力**：SDF → Surface Nets は滑らかなフィレットや水密性に圧倒的に強い一方、CAD 製造図面で必要な厳密 B-Rep（STEP）出力には向きません（将来的に B-Rep カーネルとのハイブリッド出力を想定）。
- **今後の拡張計画**：
  1. **URDF / MJCF 自動出力**（フィジカルAI・ロボットシミュレータ直結）
  2. **画像シルエットからの逆モデリング**（`solve { match_silhouette("ref.png") }`）
  3. **クロスプラットフォーム WebGPU バックエンド**（Linux クラウドエージェント＆ブラウザ完全ネイティブ化）

---

## 8. 業界特化ユースケース記事（あわせて読む）

- **[業界特化①：フィジカルAI・ロボティクス開発での活用](./02_industry_physical_ai_robotics.md)**（センサマウント・グリッパー・治具試作）
- **[業界特化②：製造・3Dプリント試作 ＆ EC/プロダクト企画での活用](./03_industry_manufacturing_3dprint_ec.md)**（印刷一発OK契約・商品バリエーション並列生成）
