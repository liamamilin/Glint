# 外部认知项目深度调研：ponomr / thinking-toolkit

- **项目地址**：<https://github.com/ponomr/thinking-toolkit>
- **调研日期**：2026-12-07（源码级精读：`SKILL.md`、`references/catalog.md`、模型卡样本、`logic/`、`MAINTAINING.md`、`scripts/validate_skill.py`）
- **项目定位**：将 **31 个结构化思维模型**与**独立 `/logic` 论证审计子系统**打包为单一、零依赖、可离线移植的 Agent Skill（`SKILL.md`），适配 Claude Code、Codex CLI、OpenClaw 等运行时。

---

## 1. 仓库架构与分发设计

```text
thinking-toolkit/
├── SKILL.md                    # 147 行总控契约（核心原则、双模式路由、5步工作流、组合约束、/logic入口）
├── agents/openai.yaml          # Codex/Agent 元数据（display_name / short_description / default_prompt）
├── references/
│   ├── catalog.md              # 173 行唯一路由总表（31模型索引、8条近义辨析规则、9套组合配方、6条护栏）
│   └── <31 个模型卡>.md        # 每张卡严格 ≤100 行（超出须配 TOC），统一 10 段 Schema
├── logic/                      # 独立论证审计子系统（按需加载）
│   ├── overview.md             # 核心契约、3种模式、4步流水线、Verdict 输出格式
│   ├── fallacies.md            # 按破坏对象分类的谬误词表（英+拉丁名+现代案例）
│   ├── formal-validity.md      # 三段论规则、命题/真值表测试
│   └── induction.md            # 归纳概括、穆勒五法、类比、假说强度
├── scripts/
│   ├── validate_skill.py       # 零第三方依赖的静态一致性与边界校验器（399行）
│   └── build_release.py        # 确定性打包 + SHA256SUMS 校验（剔除 scripts/tests/docs）
├── tests/                      # 校验器与发布工具单元测试
├── MAINTAINING.md              # 信任边界、发布铁律与“新卡准入三原则”
└── install.sh / update.py      # 显式安装与备份更新脚本（禁止 symlink 与会话内自动更新）
```

### 1.1 懒加载与防漂移约束
- `SKILL.md` **禁止直接链接单个模型卡**（`validate_skill.py` 强制报错），所有路由必须经过 `references/catalog.md`，再按需只读命中的 1–3 张卡。
- Skill payload 内**禁止任何外部 URL 链接**（仅 README/MAINTAINING 等仓库文档允许外链），确保 100% 离线自包含。
- 将 Prompt/Markdown 视为 **“指令代码（instruction code）”**：发布不可变版本包 + SHA256，禁止从 `main` 软链或由 Agent 在会话中静默更新。

---

## 2. 核心契约与自适应工作流（`SKILL.md`）

### 2.1 六条核心契约（Core Contract）
1. 用用户语言回复，但保留标准模型名可辨识。
2. **保护用户主体性（User Agency）**：模型产出只是决策支持，不是自动权威。
3. **显式分层**：严格区分观察事实（observed facts）、用户主张（claims）、假设（assumptions）、假说（hypotheses）、估算（estimates）、偏好（preferences）与建议（recommendations）。
4. **绝不编造缺失证据**：标出未知项，且**只为“可能改变结论的未知项”提出验证方法**。
5. 只输出精炼的选型理由与交付物，不输出内部思考日记。
6. 深度匹配风险（stakes）、可逆性（reversibility）、不确定性（uncertainty）与用户意图。

### 2.2 双模式路由 + 三档深度控制
- **显式模式（Explicit-model）**：用户点名模型或无歧义别名（如“跑一次 premortem”→ `Inversion`）→ 仅加载该卡；除非用户许可且存在实质缺口，否则不强加第二张卡。
- **自动选型模式（Automatic-selection）**：仅在用户明确要求工具箱选型时触发（**不主动对普通请求强套框架**）。通过双轴定位：
  - **Job（10 类认知工作）**：`decide / prioritize / diagnose / reframe / generate / map a system / resolve conflict / give feedback / communicate / learn from a completed attempt`
  - **Dominant Uncertainty（7 类主导不确定性）**：`missing evidence / unclear values / multiple criteria / causal ambiguity / dynamics / time pressure / audience`
- **三档工作深度**：
  - **Quick pass**：低风险、可逆、赶时间。
  - **Standard pass**：常规规划、分析与沟通。
  - **Deep pass**：高后果、难逆转、有争议或系统性问题 → 强制加入**敏感性检查（sensitivity checks）**、**反证检视（disconfirming evidence）**与**退出/复盘触发条件（exit/review condition）**。

### 2.3 五步自适应工作流
`1. Frame the situation（缺关键信息最多问3个聚焦问题，否则标注合理假设继续）` → `2. Set working depth` → `3. Apply the model faithfully（禁止把模型简化成标签或泛泛建议）` → `4. Test the result（检查无依据因果、隐藏假设、遗漏干系人、重复计分、虚假精确、缺失备选）` → `5. Close with action（明确未决不确定性与复盘触发信号）`

---

## 3. 完整 31 模型清单与单卡 Schema

### 3.1 四大分类（共 31 张卡）
- **Decision making（12）**：Six Thinking Hats、Eisenhower Matrix、Second-Order Thinking、Decision Matrix、Impact-Effort Matrix、Ladder of Inference、Hard Choice Model、OODA Loop、Cynefin Framework、Confidence Determines Speed vs. Quality、Pareto Analysis、Backcasting
- **Problem solving（12）**：Ishikawa Diagram、Five Whys、Fermi Estimation、Red Teaming、Abstraction Laddering、Conflict Resolution Diagram（Evaporating Cloud）、Zwicky Box、Productive Thinking Model、Inversion、Issue Trees、After Action Review（AAR）、First Principles
- **Systems thinking（5）**：Iceberg Model、Connection Circles、Concept Map、Balancing Feedback Loop、Reinforcing Feedback Loop
- **Communication（2）**：Situation-Behavior-Impact（SBI）、Minto Pyramid

### 3.2 单张模型卡的 10 段强制 Schema（`validate_skill.py` 校验）
每张卡必须包含以下 10 个固定二级标题（且正文精炼控制在 ~90–100 行）：
1. `Purpose`（定位与核心目的）
2. `Use When`（正向触发条件）
3. `Avoid When`（**反触发 / 明确禁用条件**，如 `Inversion` 标明“团队已被恐惧瘫痪或急需正向发散时禁用”）
4. `Inputs`（所需输入要素）
5. `Procedure`（有序可操作步骤）
6. `Guiding Questions`（6–8 个锋利的引导提问）
7. `Output Format`（明确的结构化表格/交付物规格 + 结尾必填项）
8. `Worked Example`（一段高度浓缩的真实端到端示范）
9. `Common Pitfalls`（常见误用陷阱，如“把可能性当概率”“把临时分类当客观事实”）
10. `Useful Combinations`（与哪些相邻模型或 `/logic` 搭配及各自职责）

---

## 4. 近义辨析规则、组合配方与护栏（`references/catalog.md`）

### 4.1 8 条近义模型辨析规则（Selection Rules）
不是靠字面关键词，而是按**“用户想要的输出 + 最窄适用模型”**做切分：
- **排优 4 选 1**：紧迫 vs 重要（Eisenhower）、投入产出比（Impact-Effort）、可量化贡献度（Pareto）、多准则加权对比（Decision Matrix）。
- **因果 6 选 1**：单事件追根至流程修复（Five Whys）、枚举多因（Ishikawa）、穷尽拆解问题空间（Issue Trees）、事件→模式→结构→心智模型（Iceberg）、双向因果反馈环（Connection Circles）、单次已完成事件复盘（AAR）。
- **关系图 2 选 1**：概念语义命题（Concept Map）vs 变量定向因果（Connection Circles）。
- **不确定性 4 选 1**：快速迭代试错（OODA）、因果结构本身不明（Cynefin）、按影响与可比性校准决策投入（Hard Choice）、缺具体数量级（Fermi）。
- **压测与前瞻 4 选 1**：团队内部逆向找死因（Inversion）、独立对抗挑战（Red Teaming）、向前推演二阶后果（Second-Order）、从理想终点倒推（Backcasting）。
- **沟通铁律**：只有在底层分析充分后，才使用沟通模型（SBI / Minto Pyramid）。

### 4.2 9 套经典组合配方（Combination Recipes，≤3~4 步）
- **Consequential choice**：Hard Choice → Decision Matrix → Second-Order / Inversion / Red Teaming
- **Ambiguous or novel problem**：Cynefin → Abstraction Laddering → First Principles / Productive Thinking
- **Root-cause investigation**：Pareto → Iceberg → Ishikawa/Issue Trees + Five Whys → OODA
- **Innovation portfolio**：First Principles → Zwicky Box → Impact-Effort / Decision Matrix
- **Dynamic system**：Connection Circles → Reinforcing/Balancing Loops → Iceberg
- **Difficult feedback**：Ladder of Inference → SBI → Minto Pyramid
- **Priority overload**：Eisenhower → Pareto → Impact-Effort →（按需 OODA）
- **Long-horizon goal**：Backcasting → Fermi → Issue Trees → Inversion / Red Teaming
- **Estimate under missing data**：Fermi → Second-Order → Decision Matrix（要求把区间而非虚假点值带入对比）

### 4.3 6 条组合护栏（Combination Guardrails）
1. 选项与准则未稳定前，不要打分。
2. 不要仅凭语义联想画因果环。
3. 不要把头脑风暴图当根因证据。
4. 不要用快速迭代环绕过不可逆风险分析。
5. 不要让沟通框架掩盖不确定性或薄弱证据。
6. **模型间必须传递显式产物（Artifact）**：如 frame、criteria set、hypothesis list、causal map、selected option、draft message。

---

## 5. 独立 `/logic` 论证审计子系统

核心哲学：**“交付纪律，而非教科书（ships discipline, not a textbook）”**。明确划分边界：思维模型卡负责 **“帮我想”**，`/logic` 负责 **“审计已经写出来的推理”**。

- **3 种模式**：
  - `review`（默认）：只诊断与裁决，不改写原文。
  - `fix`：先诊断，再**最小干预修复**——保留原作者语气，倾向削弱过度断言（如 `all` → `some`）而非直接删除论点，并附 changelog。
  - `solve`：处理形式逻辑题（三段论校验、真值表、穆勒五法、补全省略三段论 enthymeme）。
- **核心纪律**：
  - **形式有效性（formal validity）与实质真假（material truth）严格分离**（混为一谈的裁决本身即错误）。
  - **钢铁人原则（Steelman）**：针对论证的最强解读做审计。
  - **谬误标签是诊断，不是反驳**：指出 `ad hominem` 只说明该支撑失败，不自动证明相反结论为真。
  - **不凑错误数**：好论证直接给出 clean verdict；错误严格分 `Critical`（破坏结论）与 `Contestable`（可合理争议）。
- **4 步固定流水线**：
  `Step 1 重构骨架（论点 / 明示前提 / 隐含前提 enthymeme / 推理形式）` → `Step 2 检查思维四律（同一律 / 矛盾律 / 排中律 / 充足理由律）` → `Step 3 按演绎或归纳跑专项测试 + 标注英/拉丁谬误名` → `Step 4 输出标准 Verdict 表格`

---

## 6. 治理哲学：新卡准入三原则（`MAINTAINING.md`）

> *"The number of cards is not a cap, **but every card adds a routing decision**."*

新增一张模型卡必须同时满足 3 条硬门槛：
1. **交付物不可替代 + 显式近邻边界**：必须产出已有卡片无法产出的新 Artifact，且与每个近邻模型的区别必须写成 Selection Rule 写入 `catalog.md`。
2. **零别名冲突**：别名不能与现有模型名或别名碰撞。
3. **带对照组的路由实测（Control Request Gate）**：在真实请求集（含至少 1 条**不应命中该卡的对照组请求**）上，加卡后必须精准命中预期、避开对照组，且产出更优或更精炼的交付物。

---

## 7. 与 Glint 的深度对比与可落地启发（待后续评估）

| 维度 | thinking-toolkit | Glint |
| :--- | :--- | :--- |
| **定位与形态** | Agent Skill（寄生于 Claude Code / Codex 等） | macOS 系统级常驻认知路由器 + 被动破盲 HUD |
| **路由机制** | LLM 读 `catalog.md` 做 `Job × Uncertainty` 判断 | 本地 `BM25 + bge-m3` 粗排 + MPS `bge-reranker-v2-m3` 精排 |
| **卡片治理** | 31 张高纯度卡，强 Schema + 强近邻辨析 + 对照组准入 | 480+ 张五层供应链卡 + L3 休眠/L4 上架 + Golden Eval |
| **多卡协同** | 9 套显式阶段配方（Artifact 接力）+ 6 条护栏 | 3 张正交卡并行展示 + App 级 `→ 下一步` 记忆 |
| **破盲与演进** | 无（仅显式触发） | Ambient HUD 概率轮播 + 反回音室衰减 + `usage.db` 进化 |

### 对 Glint 最具实操价值的 6 个优化方向（备忘）

- [ ] **单卡增补 `Avoid When`（反触发条件）与 `Common Pitfalls`**：Glint 卡片目前侧重适用场景与口语触发；引入“明确禁用条件”既能帮助用户在浮窗/详情页秒判是否误用，也可作为打磨 Prompt 与防串台（Forbidden Rate）的显式负样本依据。
- [ ] **引入「主导不确定性（Dominant Uncertainty）」标签**：在 Glint 7 大元操作（Job 轴）基础上，评估为卡片增加“解决何种不确定性”的辅助维度（证据缺失 / 价值冲突 / 因果不清 / 多准则权衡 / 动态演化），重点攻坚模糊高歧义集（当前 `Hit@1` 72.2%）。
- [ ] **借鉴「新卡准入三原则」强化五层供应链体检**：`every card adds a routing decision` 与 Glint 的 L3→L4 上架治理高度契合——单卡本地体检打磨时，可参考其“产出独特 Artifact + 与近邻卡显式辨析 + 至少 1 条对照组防串台验证”的门槛。
- [ ] **为 M6 认知卡片图谱注入「Combination Recipes（Artifact 接力配方）」与「护栏」**：在 `→ 下一步` 推荐中，不仅关联相似/下游卡，还可明确“上一张卡的哪个产出物（Artifact）作为下一张卡的输入”，并附带防误用护栏（如“未稳固准则前不打分”）。
- [ ] **区分「思考生成卡」与「论证审计（`review` / `fix`）」动作契约**：借鉴 `/logic` 的“形式有效性 vs 实质真假分离 + 钢铁人原则 + `review` 不改写 / `fix` 最小干预保原声”，优化 Glint 审校/批判类卡片的指令质量。
- [ ] **Quick / Standard / Deep 三档深度修饰（远期）**：结合之前调研的 Fabric `Strategy` 层，思考能否给高风险决策卡提供轻量切换（如 Deep 模式自动追加“反证检视 + 敏感性检查 + 复盘触发条件”）。
