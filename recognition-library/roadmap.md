# Glint（微光）开发计划与演进路线图 (v2.5)

> **文档定位**：基于 [design.md](design.md) 架构总纲、实机运行数据与红队深度复盘，固化 **五层认知供应链（`L0 → L1 → L2 草稿 → L3 库存 → L4 上架`）**、**三维立体组织（`Tier S/A/B × 二级领域树 × 自定义专题包 × 声明式 L4 货架`）**、**高精路由（Hybrid Recall + `bge-reranker-v2-m3` + L3 破冰门控）** 与 **双飞轮（主动语言召回 + 被动认知种子 Ambient HUD）** 的分阶段落地方案。

---

## 一、核心架构演进（红队深度复盘结论）

在跑通首批 387 张透镜与 `macos-app` 实机联调后，我们通过真实 Bad Case（如 `"我想要调研一下区块链"`）识别出 4 个结构性升级点，已全部纳入 v2.2 规划：

1. **五层供应链与双货架隔离（根治垂直卡串台）**
   - 将原 L3 拆分为 **L3 生产透镜库存（Inventory，合格可用但不一定上架）** 与 **L4 生产上架透镜（On-Shelf = `dist/current`，真正参与线上路由）**。
   - L4 货架分为两类：
     - **常青通用货架（`scope: universal`，精选 40–60 张）**：跨领域高频认知底座，**永不下架**，哪怕阶段性少用也稳稳兜底基础体验。
     - **动态垂直货架（`scope: domain_specific`）**：按领域/热度/使用频率**动态上下架**——长期不用或高曝光零点击自动下架回 L3 库存（不删数据），进入新领域或触发相关摩擦时一键/自动重新上架。
   - **战略收益**：L3 库存可以持续扩充（包括从 `ATLAS-METHODS` 精选可用技能），**完全不影响 L4 线上路由的信噪比与延迟**。
2. **极速精排替代重型 2B 生成（延迟从 850ms 压回 < 250ms）**
   - 本地已下载 **`hans-tech/bge-reranker-v2-m3:260522`**（1.2 GB），配合 **BM25 + `bge-m3` 混合粗排** 做两阶段检索，解决双塔向量对短中文动作词不敏感、以及 2B 生成 JSON 精排耗时过高（750–850ms）的双重瓶颈。
3. **`L2 → L3` 注入语境人称清洗（消除模板拼接味）**
   - 自动将 `Prompt-taxonomy` 等模板中的第三人称表述（如“请把用户提供的问题作为调研对象”）清洗为自然的对话衔接（如“请基于我上面提到的内容…”），并控制注入正文精炼度。
4. **7 天真实自用验证门禁（防过度设计）**
   - 在投入 M3 本地 MLX LoRA 微调与 M4 生态引擎前，必须先靠 M1 的双层货架 + 极速精排把体感打穿，通过本人 **连续 7 天真实自用（`usage.db` 真实 CTR 与日均呼出）** 验证核心假设。

---

## 二、当前基线盘点（v2.5 · 双飞轮 + 重点聚焦轮播 + 闪电导入/血缘归档 + 保真提速）

> 详细架构规范与策略定义见唯一权威来源 [design.md](design.md)；文档导航见 [docs/INDEX.md](../docs/INDEX.md)。

- **五层库存与三维组织（`20261201_154831_2defe2d4`）**：
  - **公开库基线（Git 追踪）**：L2 **481 张**（含 `prompt-taxonomy: 221`、`discovery-taxonomy: 106`、`cle-v0.7: 82`、`super-individual-toolbox: 36`、`atlas-methods: 16`、`manual-custom: 10`、`glint-core: 9`、`user-friction: 1`）。
  - **本机完整运行态（含 `.gitignore` 隔离的私有 `meta-vault/` 6 张二阶卡）**：L3 总库存 **487 张**、L4 线上货架 **416 张**（**90 张 Tier S 常青** + **326 张 `on_shelf` 动态上架卡**）、L3 休眠待命 **71 张**（55 张 CLE 扩展接口 + 16 张 `atlas-methods`）、隔离区 **3 张**。
- **双飞轮实机运行**：
  - **飞轮 A（主动语言召回）**：`brain-server`（`v2_hybrid_rerank`，`18765` 常驻）+ 10s 单调时钟热重载节流 + NEON 向量化召回（`2.4–7.9ms`）+ `/feedback` 后台线程落盘 + 保留全部口语按相关性前置 + `2-bucket` 分桶精排（`candidate_pool_size = 14`）+ 统一标度 Stage-2 评分与 L3 破冰门控 + 显式续接/语义工作流门控 + 前端 `ContextReader` 10ms 精细轮询、`⌥⇧↑` 精准选段、即时加载态浮窗与 `PerfLog` 明文性能打点（`/tmp/glint-app-perf.log`）；
  - **飞轮 B（被动认知种子）**：macOS 原生半透明 Ambient HUD（每 5 分钟概率抽样、背景/文字分离余光可读、零延迟内联中文提示、4.5s 防竞态撤销条、增强阅读卡就地填空与直达 ChatGPT/Claude/Gemini）+ 重点聚焦轮播（`pinned_ids`、`pinned_only`、`30%` 智能配额、自适应冷却、单卡/专题包一键 `📌` 钉入）+ 菜单栏 **5 种模式**自由切换。
- **统一管理台与测试**：`http://127.0.0.1:18765/admin/`，由 `/Applications/Glint.app` 菜单栏 `Glint 管理…` 与 `⚡ 从剪贴板导入认知卡…` 一键直达；支持 `🕒 最新添加` 排序、单卡级专题包多选与重命名、本地打磨 Prompt（含 L4/L3 相似老卡与 `usage_logs` 30 天统计）、YAML 粘贴回填（原地更新 / 升级归档全链路持久化）与 `🔒 私库` 物理隔离；全量单测 **31/31** 通过（`brain-server` 17/17 + `recognition-library` 14/14）。
- **实机评测成绩（最近一次双集完整实测，`pool=14` + `2-bucket`）**：
  - **Golden Eval（34 题）**：`Hit@1 = 97.1%`、**`Hit@3 = 100.0%`**、`Forbidden = 0.0%`、`Orthogonality = 100.0%`；
  - **`meta-vault` 二阶专项集（40 题）**：`Hit@1 = 92.5%`、**`Hit@3 = 100.0%`**、`Forbidden = 0.0%`、`Orthogonality = 100.0%`。
- **本地模型分工与实机延迟（Apple M4 Pro）**：`bge-m3:latest`（Ollama 粗排，~25–42ms）+ `BAAI/bge-reranker-v2-m3`（`torch` MPS FP16 单线程 `2-bucket` 精排、`pool=14`，74 题离线 P50 **`378.6ms`** / P95 **`464.4ms`**，实机稳态服务端 ~431ms、端到端 ~484ms）；`qwen3.5:2b` 保留为 Stage 2B 降级兜底与 Phase 2 生成类微技能主力。

---

## 三、分阶段开发路线图（M1 → M4）

```mermaid
flowchart LR
    M1["M1: 五层库存/货架 + Hybrid & Reranker\n+ Golden Eval (1周 · 最高优先级)"]
    G7["7天真实自用验证门禁\n(usage.db 真实 CTR)"]
    M2["M2: macOS 多动作交互 + 工作流\n+ 管理台上下架 (1-2周)"]
    M3["M3: 自动上下架算法 + 内环体检\n+ 外环 MLX LoRA 微调 (2-3周)"]
    M4["M4: Glint Forge 冷启动\n+ ATLAS 精选入库 + Phase 2"]
    M1 --> G7 --> M2 --> M3 --> M4
```

---

### Milestone 1：五层货架落地、极速精排与黄金评测门禁（✅ 已完成并超额达标）

> **核心目标**：建立评测尺子，上线 L3 库存 / L4 上架双货架机制与 `BAAI/bge-reranker-v2-m3`（MPS）极速精排。

* **任务 1.1（已完成）**：构建 [golden_cases.yaml](eval/golden_cases.yaml) 与 [run_eval.py](eval/run_eval.py)。
* **任务 1.2（已完成）**：落地 `shelf_policy.yaml` 双货架（45 张常青 `evergreen` + 326 张 `on_shelf` + 16 张 `off_shelf`）、`L2 → L3` 第三人称语境清洗，以及管理台货架筛选与一键切换。
* **任务 1.3（已完成）**：上线 **BM25 + `bge-m3` RRF 混合粗排 + 风格修饰语剥离 + MPS `BAAI/bge-reranker-v2-m3` raw logit 精排**（实机达成 `Hit@1 91.7%`、`Hit@3 100%`、`P95 352 ms`、`0` 误召回）。

---

### Milestone 2：多动作交互闭环与管理台货架运营（✅ 已完成）

> **核心目标**：补齐 `macos-app` 多动作交互断点，接通多步工作流衔接，并在管理台支持一键上下架 L3/L4 货架。

* **任务 2.1（已完成）**：`macos-app` 实现多动作协议分流——`inject_prompt` 保持极速追加/包裹注入；`show_checklist`（106 张破盲卡）与 `open_resource`（36 件兵器）点击后切换为 **`LensReaderView` 轻阅读浮窗**（不覆盖输入框，支持 `↵` 一键复制、`⇧↵` 按需注入、`Esc` 关闭）。
* **任务 2.2（已完成）**：在 `l2_to_l3.py` 确定性挂载 `Prompt-taxonomy` 全部 19 条多步工作流（89 张透镜写入 `execution.workflow`）；`brain-server` 新增按 App 隔离的 10 分钟 TTL 会话态，命中后在 Slot 1 自动置顶并展示 **`→ 下一步`** 蓝色角标。
* **任务 2.3（已完成）**：管理台（已统一挂载于 `brain-server` `18765/admin/`，另保留 `18770` 独立调试启动端口）已支持 `evergreen` / `on_shelf` / `off_shelf` 三态筛选、Overlay 隔离调校与一键发布。

---

### Milestone 3：动态上下架自进化算法与本地微调飞轮（✅ 工程已就绪，MLX 微调按约定暂缓执行）

> **核心目标**：让真实使用数据驱动垂直货架自动吐故纳新，并在日志充足后按需导出数据微调本地路由模型。

* **任务 3.1（已完成）**：落地 [evolution.py](pipeline/evolution.py) 并接入管理台「进化飞轮」模块：
  * 实时消费 `brain-server/data/usage.db` 计算 CTR、`Esc` 逃逸率、P50/P95 延迟、App 分布与 Top 卡片榜；
  * **动态垂直货架体检**：严格豁免 `Tier S / evergreen` 卡，对高曝光低点击的垂直卡提出「下架回 L3」提案，对命中 `Esc` / `custom_intent` 的 L3 库存卡提出「上架 L4」提案，支持一键采纳；
  * **摩擦转草稿**：针对 `custom_intent` 痛点一键调用 OpenCode Go 生成新卡草稿入 L2/L3。
* **任务 3.2（数据导出已就绪，暂不微调）**：管理台支持一键导出脱敏后的 **SFT JSONL 微调数据集**；按计划待 7 天真实自用攒满 ≥ 300 条正负反馈后，再按需在 48GB Mac 上启动 Apple MLX LoRA 微调。

---

### Milestone 4：`Glint Forge` 冷启动与 `ATLAS-METHODS` 精选供给（✅ 供给工坊已落地）

* **任务 4.1（已完成）**：落地 [forge.py](pipeline/forge.py) 与管理台「L0-L2 供给工坊」模块：
  * **`ATLAS-METHODS` 按主题检索精选**：支持按关键词检索本地 `records.jsonl`，勾选目标条目经 Gate 1–3 洗净存入 **L3 库存（默认 `off_shelf` 不污染 L4）**；
  * **L0 原始文本直接投喂**：粘贴文章/笔记直接走 `L0 → L1 → L2` 异步编译；
  * **零原料 `Glint Forge` Starter Pack**：输入目标领域与痛点，一键逆向合成覆盖 7 大认知原语的领域起手包，并自动装配为可一键开关的自定义专题包（Collection）；
  * **手工新建卡片**：支持在管理台直接表单新建卡片入库。
* **任务 4.2（Phase 2 预留）**：按需点亮 `instant_summary`（划词秒速摘要/日志排障）与 `local_lookup`（本地笔记/命令/系统钥匙串模糊唤醒）。

---

### Milestone 5：双飞轮收口——「认知种子」Ambient HUD 与 CLE v0.7 底座（✅ 已完成并上线）

* **任务 5.1（已完成）**：完成 CLE v0.7 全量 **82 张**认知接口手工精炼入库（无内部术语），并将 CLE 结构核心（27 项）与 `glint-core` 通用思考底座（9 项）纳入 `shelf_policy.yaml` 的 `evergreen_ids`，同时将私有二阶元认知资产体系（`meta-vault/`）接入独立私有仓库与本地隔离构建管线。
* **任务 5.2（已完成）**：上线 **L3 破冰门控**、管理台全库召回诊断 / `+绑口语` 实时校准 / 认知缺口持久化，并将精排触发口语窗口扩展至 6 条。
* **任务 5.3（已完成）**：落地 **认知种子（Glint Seed）** 双端闭环——macOS 原生非激活半透明 Ambient HUD（5 分钟自动切换、背景/文字分离余光可读、零延迟内联中文提示、4.5s 撤销条、增强阅读卡就地填空 + 一键直达 ChatGPT/Claude/Gemini）+ 服务端概率调度引擎（`seed_store.py`）+ 管理台第 7 模块「认知种子」控制面板。

---

### Milestone 5.5：二阶闭环完善、重点聚焦轮播与零损体验提速（✅ 已完成并上线）

* **任务 5.5.1（已完成）**：补齐 `meta-vault/` 6 张二阶元认知卡片（全部升级为保留「有效原因 / 适用条件 / 例外边界」），并落地私有专题包读写隔离与 40 题评测集。
* **任务 5.5.2（已完成）**：上线 **认知种子重点聚焦轮播**（`pinned_ids`、`pinned_only`、`30%` 配额、自适应冷却、菜单栏 5 模式切换）与管理台单卡/专题包 `📌` 钉入。
* **任务 5.5.3（已完成）**：上线 **闪电粘贴 YAML 导入**（含菜单栏 `⚡ 从剪贴板导入认知卡…`）、**双向演进血缘归档**（`supersedes` / `superseded_by` / `evolution_note` + Overlay `deprecated`）、`🕒 最新添加` 排序与单卡级专题包管理。
* **任务 5.5.4（已完成）**：定位快捷键延迟瓶颈（`bge-reranker-v2-m3` 占后端 95.4% + 浏览器无选区剪贴板回退），在不牺牲任何质量的前提下移除 7 条口语硬截断、优化 `ContextReader` 10ms 轮询（Chrome 抓取 `250ms → 150ms`）并上线即时加载态浮窗。
* **任务 5.5.5（已完成）**：完成全项目「主动证伪」系统加固——修正 `ContextReader` / `TextInjector` 选段键位（`⌘⇧↑` → `⌥⇧↑` 防 `wrap` 误覆盖上文）、补齐 `l2_to_l3` 原地更新 5 字段持久化、修复管理台 `_lens_usage_30d` 查表名/ISO 时间与删卡残留专题包引用、加装 `RLock` 并发写锁与 L2 缓存失效、修复 `SeedController` 撤销竞态、取消工作流 ≤6 字无条件劫持，并让 `install_launchd.sh` 动态写入本机路径。
* **任务 5.5.6（已完成）**：完成端到端「保真优化」性能专项（Golden 34 `97.1% / 100.0% / 0.0%` + Meta 40 `92.5% / 100.0% / 0.0%` 零退化）：
  * **已采纳的零损收益**：`reload_if_changed` 10s 单调时钟节流 + 写操作主动刷新（日常闲置 `reload` `28–335ms → 0ms`）；`reranker.py` `2-bucket` 长度排序分桶（`Max|Δ|=0.000`）；NEON 向量化召回替换 Accelerate BLAS `matmul`（`recall` `30–44ms → 2.4–7.9ms`，消除 `RuntimeWarning`）；`POST /feedback` 移入 `asyncio.to_thread` 且仅初始化设 `WAL`（消除外置卷 SQLite 阻塞 `/route`）；`candidate_pool_size` 经 74 题双集扫描由 `18 → 14`（零掉点最优，精排 P50 `531.3ms → 378.6ms` / -28.7%，P95 `634.2ms → 464.4ms` / -26.8%，实机稳态端到端 ~484ms）；新增 macOS 客户端 `PerfLog` 明文打点（`/tmp/glint-app-perf.log`）。
  * **已实测证伪并淘汰的路径**：ONNX CoreML EP 动态 shape 缓存导致内存飙至 38GB；PyTorch MPS BF16 变慢（0.99x）且漂移 `0.164`；Apple MLX FP16（P50 仅快 7ms 且 P95 抖动至 807ms）与 INT8（478ms 反降速）证实 24 层 `bge-reranker-v2-m3` 在 M4 Pro 已达 FP16 算力上限；12 层 278M 模型 `bge-reranker-base`（Golden H1 -5.9%、Meta Forb 2.5%）与 `jina-v2-multilingual`（Golden H1 -8.9%、H3 94.1%）均不达质量底线；`pool ≤ 12` 出现 Meta H3 退化或禁区误触发。

---

### Milestone 6：认知卡片图谱与多分支接力（Cognitive Card Graph · 🟡 规划中 / v2.6）

> **核心目标**：将当前孤立卡片与 `prompt-taxonomy` 1→1 线性工作流升级为**可分叉、可演进的有向认知操作图谱**，完整架构规范见 [design.md](design.md) 第九节。

* **任务 6.1（Phase 1 · 最小闭环，待启动）**：
  * 定义独立双仓边表（`recognition-library/data/graph/edges.yaml` + `meta-vault/graph/edges.yaml`）与 `config/graph_policy.yaml`，由 `builder.py` 合并过滤并打包为 `dist/current/graph.json`；
  * 迁移现有 19 条 `prompt-taxonomy` 线性工作流与 `cle-v0.7` M1→M2→M3 状态骨架边，手工补齐 Tier S 核心高频连招边（20–30 条）；
  * 升级 `LensRouterSkill._workflow_sessions` 为记录 `last_selected_id` 并基于 `graph.json` 做语义感知的多分支精排接力；在管理台单卡详情页增加「`前置 ← [当前卡] → 下一步 / 互补`」局部邻域视图。
* **任务 6.2（Phase 2 · 半自动离线编织与种子微连招，待启动）**：
  * 新增离线编织脚本，仅面向 Tier S 常青底座、`meta-vault` 二阶卡与活跃专题包，结合 7 大原语流转矩阵生成 `candidate` 候选边及 `condition`，在管理台提供一键「采纳 / 驳回」；
  * 在桌面 `SeedReaderPanel` 阅读卡底部挂载 `下一步 →` / `互补视角 ⇄` 跳转胶囊，支持由图谱沉淀有序 Playbook 路径与按 Tier S / 单专题包过滤渲染子图。
* **任务 6.3（Phase 3 · 真实行为自生长，依赖 7 天自用数据门禁）**：
  * 在 [evolution.py](pipeline/evolution.py) 新增 `usage_logs` 同 App 时间窗口（15–30 分钟）连续选卡序列挖掘（转移概率 + PMI 过滤偶然共现），自动提议将个人高频思考路径沉淀为 `usage_mined` 图谱边。

---

## 四、当前 TODO 备忘与下一步（进入真实自用与后续演进）

M1–M5.5 的双飞轮核心闭环、统一管理台、保真性能调优与开机自启（`Glint.app` + `com.glint.brain`）已全部就绪，后续 TODO 记录如下：

- [ ] **7 天真实自用验证**：日常工作使用快捷键主动召回 + 桌面「认知种子」被动破盲，在 `usage.db` 与 `seed_state.json` 积累真实行为数据（CTR、`Esc` 逃逸、`custom_intent`、屏蔽/跳过/展开），一周后在管理台「使用回顾 / 进化飞轮」复盘调参。
- [ ] **Milestone 6 · 认知卡片图谱（Phase 1 最小闭环）**：落地独立双仓 `edges.yaml` → `dist/current/graph.json`、迁移现有 19 条 workflow 与 CLE 骨架、升级 `lens_router.py` 多分支语义接力，并在管理台单卡详情页展示上下游邻域（详见 [design.md](design.md) 第九节）。
- [ ] **新一代轻量多语言精排模型观望（可选，冲刺 `< 250ms`）**：M4 Pro 上同权重换引擎（MLX / ONNX / BF16）已证伪；若后续升级 `transformers >= 5.18`，可原生离线评测 `Alibaba-NLP/gte-multilingual-reranker-base`（306M / Apache 2.0），仅在 Golden 34 + Meta 40 零退化时考虑替换 `bge-reranker-v2-m3`。
- [ ] **Apple MLX LoRA 本地微调（数据门禁）**：待 `usage.db` 攒满 ≥ 300 条真实正负反馈后，再决定是否通过管理台导出 SFT JSONL 手动启动本地 MLX 微调（不自动触发）。
- [ ] **Phase 2+ OS 级微技能扩展（长期预留）**：按需点亮 `brain-server` 预留的 `instant_summary`（划词秒速摘要/报错日志排障）与 `local_lookup`（本地笔记/命令模糊唤醒）技能插槽。
