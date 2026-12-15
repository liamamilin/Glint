# 外部认知项目深度调研：aeron100 / prompt-patterns

- **项目地址**：<https://github.com/aeron100/prompt-patterns>
- **调研日期**：2026-12-07（源码级精读：`README.md`、`docs/DESIGN.md`、`skills/prompt-architect/SKILL.md`、`skills/reasoning-patterns/SKILL.md` 及 `references/patterns.md`）
- **项目定位**：将 **200 个原子级 AI 提示词模式** 打包为 **11 个可安装 Agent Skills**（1 个总路由元技能 + 10 个家族技能），兼作 Claude Code 自托管插件市场与人类可查的 Markdown 提示词字典。

---

## 1. 仓库架构与分发设计

```text
prompt-patterns/
├── .claude-plugin/
│   ├── plugin.json             # Claude Code 插件清单
│   └── marketplace.json        # 自托管插件市场清单（两行命令安装）
├── skills/
│   ├── prompt-architect/       # 元路由 Skill（主公式、选型指南、组合配方、9项QC清单）
│   └── <10 个家族 Skill>/       # 每族 20 条，共 200 条
│       ├── SKILL.md            # 轻量路由索引表（~40行，仅含 Pattern 名 + Use when + 锚点）
│       └── references/
│           └── patterns.md     # 完整 5 字段条目（按需加载）
├── docs/
│   ├── DESIGN.md               # 架构权衡决策记录
│   ├── PATTERN_INDEX.md        # 脚本自动生成的 200 条总索引
│   └── source-reference.md     # 原始参考文稿（去机构专有名词后归档）
└── scripts/validate.py         # 零第三方依赖的结构校验 + 索引生成脚本（CI 强制门禁）
```

### 1.1 关键架构权衡（`docs/DESIGN.md`）
- **三层渐进披露（Progressive Disclosure）**：拒绝了“200 个独立 Skill 污染 Agent 列表”与“1 个巨型 Skill 撑爆上下文”，采用 **`prompt-architect`（元路由） → 10 个家族 `SKILL.md`（轻量索引） → `references/patterns.md`（按锚点懒加载正文）**。
- **单仓双态分发**：既支持 `/plugin marketplace add aeron100/prompt-patterns` 一键安装到 Claude Code / Agent Skills 生态，也允许普通人直接翻 Markdown 复制模板。
- **通用化脱敏原则**：将原作者机构专有名词抽离泛化后发布，原始文稿保留在 `docs/source-reference.md`。

---

## 2. 10 大模式家族与单条 Schema

### 2.1 10 个家族（每族固定 20 条，共 200 条）
1. `framing-patterns`：角色、受众、格式、语气、上下文、范围、成功标准
2. `reasoning-patterns`：分步拆解、假设列举、不确定性声明、反例、边界条件、根因、权衡、二阶效应
3. `evidence-patterns`：引用约束、来源对比、事实核查、防幻觉、审计追踪
4. `writing-patterns`：改写转换、摘要、语气控制、备忘录、邮件、平实语言
5. `critique-patterns`：评分量表、红队、合规审查、逻辑/连贯性/完整性检查
6. `planning-patterns`：排优、路线图、逻辑模型、情景推演、决策备忘录
7. `teaching-patterns`：苏格拉底提问、脚手架、示范例题、测验、反馈
8. `data-patterns`：抽取、分类、JSON/CSV Schema、代码生成、调试
9. `agentic-patterns`：Prompt 链、多 Agent 分工、RAG、人机协同（HITL）、治理
10. `conceptual-patterns`：分类法、框架、理论构建、成熟度模型、生态图谱

### 2.2 单条 Pattern 的 5 字段 Schema
每条 Pattern 极短（约 15–20 行），本质是**可自由拼接的原子指令积木**：
- **Description**：一句话定义
- **Use When**：适用场景
- **AI Instruction**：对 AI 行为机制的简短说明
- **Prompt Template**：1–2 句带 `[slot]` 占位符的短模板（如 `"List your assumptions, then provide the recommendation."`）
- **Example Prompt**：1 句填好内容的真实示例

### 2.3 元路由拼装范式（`prompt-architect`）
主张 **“强 Prompt 不是单个模板，而是多条原子模式的组合”**，通过 **Master Prompt Formula**（8 槽位：`role / task / context / audience / tone / rules / format / quality criteria`）把选中的 1–3 个家族里的原子积木拼装起来，最后过 **9 项 Quality Control Checklist**（明确任务、受众、上下文、格式、约束、证据要求、语气、质量标准、校验步骤）。

---

## 3. 优势与局限性

### 优势（Pros）
- **极佳的分类颗粒度权衡**：1 元路由 + 10 家族索引 + 锚点懒加载，兼顾覆盖面（200 条）与低上下文开销。
- **跨家族边界消歧写在 Description 中**：例如 `reasoning-patterns` 的 frontmatter 显式注明 *`(for turning analysis into a recommendation or plan deliverable, see planning-patterns)`*，主动防止相邻家族误触发。
- **原子级积木易于组合**：单条模板只有 1–2 句话，非常适合与已有 Prompt 叠加（尤其是 `evidence-patterns` 的防幻觉/引用约束与 `reasoning-patterns` 的不确定性声明）。
- **轻量工程治理**：自带 stdlib-only `validate.py` 强制校验 5 字段完整性并自动生成 `PATTERN_INDEX.md`。

### 局限性（Cons）
- **单条内容偏浅（偏“提示词短语”而非深度方法论）**：多数 Template 仅为一句通用指令（如 `"What changes if [condition]?"`），缺乏步骤（Procedure）、结构化交付物规格（Output Format）、反触发条件（Avoid When）与常见误区（Pitfalls）。
- **强行对称凑数导致近义重叠**：10 个家族严格每族 20 条，部分相邻条目边界较糊（如 `Stepwise Decomposition`、`Chain-of-Thought Request`、`Reasoning Summary`），缺乏像 `thinking-toolkit` 那样锋利的近邻辨析规则。
- **无实证路由评测**：只有静态格式校验，没有针对 200 条模式的检索/路由准确率和防串台评测。
- **无被动发现与系统级交互**：同样寄生于支持 Agent Skills 的工具内或需人工翻文档复制。

---

## 4. 与已调研项目及 Glint 的横向定位

把目前调研的 3 个外部项目与 Glint 放在同一张“颗粒度 × 交互层”坐标系下看，差异非常清晰：

| 项目 | 资产颗粒度 | 资产规模 | 核心强项 |
| :--- | :--- | :--- | :--- |
| **Fabric** | 成品长 System Prompt + 管道执行 | 240+ Patterns | `Strategy × Context × Pattern` 正交分层 + YouTube/网页采集管道 |
| **thinking-toolkit** | 深度结构化思维手册（~100行/卡） | 31 模型 + `/logic` | 10段强 Schema（含 `Avoid When`）、双轴选型、Artifact 接力配方、对照组准入 |
| **prompt-patterns** | 原子级 1–2 句提示词积木 | 200 条（10家族×20） | 1+10 家族渐进披露、Master Formula 拼装、相邻家族边界消歧 |
| **Glint** | 五层供应链认知透镜 + 本地路由 | 480+ 张（L3/L4 分层） | macOS 任意 App 无感原位召回 + Ambient HUD 破盲 + 实证 Golden Eval |

---

## 5. 待后续评估的 Glint 优化启发（备忘）

- [ ] **原子级“修饰/护栏积木”与主透镜叠加**：`prompt-patterns` 中的 `evidence-patterns`（如无依据不编造、引用约束、未知项声明）与 `framing-patterns`（受众/格式/验收标准）很适合作为 Glint 的轻量可叠加约束片（类似之前记录的 `Strategy / Context` 叠加层），而不用每组合一次就新建一张完整卡片。
- [ ] **相邻专题包/元操作的显式负向边界（Negative Boundary）**：借鉴其在 Skill description 里写明“若目标是 X 请转向 Y 家族”的做法，可在 Glint 卡片打磨或专题包定义中显式记录“近邻分界线”，减少跨域串台。
- [ ] **9 项 Prompt 质检清单（QC Checklist）**：可参考其 `task / audience / context / format / constraints / evidence / tone / quality criteria / verification` 清单，用于 Glint 管理台的「制作新卡片 / 本地体检打磨」辅助检查项。
- [ ] **反面警示——避免为凑数量引入浅层近义卡**：对比 `thinking-toolkit`（31 张深卡 + 对照组准入）与 `prompt-patterns`（200 条浅积木），Glint 在维护 480+ 卡片库时更应坚持 L3 休眠 / L4 精选上架机制，防止浅层近义卡稀释路由信噪比。
