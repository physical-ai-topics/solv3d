# X (Twitter) Launch Thread Draft for `solv3d`

## 日本語版（4連投スレッド案）

### 1/4（動画添付：`docs/media/solv3d_launch_reel.mp4`）
AIエージェント用の3Dモデリングエンジン「solv3d」をゼロから作りました。

・たった 926 KB・外部依存ゼロの Apple Silicon + Metal ネイティブ単一バイナリ
・180部品超のジェットタービン断面・6台ロボットの巨大工場・70棟超の夜景メガシティまでコードから数百msでGPU生成
・同マシン Apple M4 実測で Blender 5.3.1 比 7.6倍速（6面診断シート比較で 18.9倍速）
・さらに MuJoCo / URDF 物理訓練アセット32種を1.28秒で量産 → 本家 MuJoCo 4.2 落下テスト 100% 自立着地

動画に全部まとめました👇

### 2/4
なぜ作ったか？

既存のAI向け3Dエンジンは「1回のCPU実行時間」は速くても、実際に時間を溶かしているのは：
① LLMの座標計算ミスによる修正往復
② 1視点レンダリングの裏側・内部バグ見落とし
③ 物理シミュレータに入れると吹っ飛ぶ不良メッシュ

solv3dはこれを構造から潰しました：
・座標を書かない拘束DSL（`rest_on`, `attach`）
・`solve()` で体積・高さ・自立を自動計算
・Rattle流の `ensures {}` 契約で不良品を自動排除

### 3/4
AIエージェント専用の「目」として、1回のGPUパス（24〜63ms）で6面診断コンタクトシートを出力します。

斜視・正面・側面・上面(重心クロスヘア)・中央断面図・45°オーバーハングヒートマップが1枚に。
開発中も「マグカップの蓋が閉じていたバグ」を断面図26ms＋肉厚契約で1ターン秒殺できました。

### 4/4
さらにフィジカルAI向け機能 `solv3d dataset` を搭載。

1つのテンプレートからサイズ・肉厚・重心を振って、GLB + 水密STL + MuJoCo MJCF + URDF を秒間37個ペースで自動量産。
契約ゲートで不良品を弾くため、本家 MuJoCo 4.2.0 落下テストで 32/32 = 100% 転倒ゼロ（最大傾き 0.064°）。

GitHub（MITライセンス・CLI / MCP / ライブビューア込み）：
https://github.com/physical-ai-topics/solv3d

---

## English Version (for global X / Hacker News)

### 1/3 (Attach `docs/media/solv3d_launch_reel.mp4`)
Meet **solv3d** — a 926 KB, zero-dependency, GPU-native 3D modeling & physics-verified dataset engine built from scratch for AI agents and Physical AI.

Same-machine benchmarks on Apple M4:
- **7.6x faster** than Blender 5.3.1 at end-to-end modeling + GLB export (93.6ms vs 710.5ms)
- **18.9x faster** visual verification via 6-View GPU Diagnostic Sheets (108.8ms vs 2,058ms)
- **32 MuJoCo / URDF grasp assets generated in 1.28s** -> **32/32 (100%) upright drop-test pass in MuJoCo 4.2.0**

### 2/3
Fast single-run CPU execution isn't enough when LLM round-trips cost 10 seconds each.

solv3d shifts the architecture:
- Constraint-first placement (`rest_on`, `center_on`, `attach`) -> eliminates coordinate-drift turns
- Built-in `solve()` optimizer -> LLM declares intent, solver tunes dimensions
- Rattle-inspired `ensures {}` contracts -> auto-rejects non-watertight, thin-walled, or tipping parts before export
- 24-63ms 6-View GPU Diagnostic Sheet (Beauty + 3 Ortho + CoM + Cross-Section + 45° Overhang)

### 3/3
Open-source (MIT) with CLI, zero-dependency MCP server, `SKILL.md`, and live Metal studio viewer.
Repo: https://github.com/physical-ai-topics/solv3d
