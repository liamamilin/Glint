# 外部认知项目深度调研：obra / superpowers

- **项目地址**：<https://github.com/obra/superpowers>
- **调研日期**：2026-12-07（源码级精读：`skills/` 全量清单、`using-superpowers/SKILL.md`、`writing-skills/SKILL.md`、`verification-before-completion/SKILL.md` 及多平台插件适配结构）
- **项目定位**：面向 AI 编程 Agent 的 **软件工程纪律与行为工程框架（15 个扁平命名空间 Skills）**，通过强约束流程（先头脑风暴→隔离 worktree→拆计划→TDD→系统排障→验证后宣称完成）纠偏 AI 的急躁、跳步与编造完成态，原生适配 Claude Code、Cursor、Codex、Antigravity、Gemini CLI、OpenCode、Hermes 等 10+ 宿主。

---

## 1. 仓库架构与 15 个核心 Skills

采用 **扁平命名空间（Flat Namespace）**，所有 Skill 均位于 `skills/<name>/SKILL.md`，辅以多宿主插件清单（`.claude-plugin/`、`.cursor-plugin/`、`.codex-plugin/`、`.antigravity-plugin/` 等）与完备的自动化测试（`tests/` 含 shell 校验、skill 大小检查、压力测试场景）。

### 15 个 Skills 全景（按工程生命周期）
- **元引导与元制作（3）**：`using-superpowers`（会话启动强路由契约）、`writing-skills`（对 Skill 做 TDD 的元方法论）、`diagnosing-superpowers`
- **设计、隔离与规划（3）**：`brainstorming`（先对齐需求与设计再写码）、`using-git-worktrees`（隔离分支与干净基线）、`writing-plans`（拆成 2–5 分钟细粒度可执行任务）
- **执行与多 Agent 编排（3）**：`executing-plans`、`subagent-driven-development`、`dispatching-parallel-agents`
- **质量纪律与排障（3）**：`test-driven-development`、`systematic-debugging`、`verification-before-completion`
- **评审与收尾（3）**：`requesting-code-review`、`receiving-code-review`、`finishing-a-development-branch`

---

## 2. 最具含金量的 5 个行为工程设计

与前几个项目偏“知识库/模型库”不同，Superpowers 最大的特色是 **把认知心理学与反合理化机制写进指令设计**：

### 2.1 `description` 绝不剧透工作流，只写触发症状
来自 `writing-skills/SKILL.md` 的关键实战教训：
> *"A skill's `description` says only when to use it: triggering conditions and symptoms, starting with 'Use when...'. **It never summarizes the skill's workflow, because an agent that reads a workflow summary follows it instead of reading the skill.**"*

严格将 **“什么时候触发（症状/语境）”** 与 **“具体怎么做（正文步骤）”** 解耦。

### 2.2 反合理化表（Red Flags & Rationalization Prevention）
几乎所有纪律类 Skill 都内嵌 **`| Thought / Excuse | Reality |`** 对照表，专门狙击人类与 AI 在时间压力、疲劳、沉没成本下的偷懒借口：
- 在 `using-superpowers` 中拦截：`"This is just a simple question"` → 提问也是任务；`"I need more context first"` → 查 Skill 应在探索之前；`"I know what that means"` → 懂概念 ≠ 按规范执行。
- 在 `verification-before-completion` 中拦截：`"Should work now"` / `"I'm confident"` / `"Linter passed"` / `"Agent said success"`，并封杀 `"should / probably / seems to"` 等未经验证的成功暗示词。

### 2.3 铁律 + 门控函数（The Iron Law + Gate Function）
核心规范提炼为不可商量的单句铁律（如 `NO COMPLETION CLAIMS WITHOUT FRESH VERIFICATION EVIDENCE`、`NO SKILL WITHOUT A FAILING TEST FIRST`），配 5 步不可跳过的门控函数（如 `IDENTIFY → RUN → READ → VERIFY → ONLY THEN CLAIM`），消除执行歧义。

### 2.4 过程技能优先于实现技能（Process Skills First）
`using-superpowers` 明确优先级：当多个 Skill 同时命中时，**过程/思维类技能（如 `brainstorming`、`systematic-debugging`）必须先于实现/领域类技能执行**（先定方向/找根因，再写代码）。

### 2.5 对提示词/文档做 TDD（Pressure Scenarios 压力测试）
`writing-skills` 把软件 TDD 的 `RED → GREEN → REFACTOR` 完整迁移到 Skill 编写：
1. **RED（基线失败）**：不给 Skill，给子 Agent 施加复合压力（时间紧 + 沉没成本 + 疲劳），观察其如何违规，**逐字记录它找的借口（exact rationalizations）**；
2. **GREEN（最小规则）**：写出精准反制这些借口的 Skill，验证通过；
3. **REFACTOR（堵漏洞）**：继续施加新压力挖新借口，补进反合理化表，循环复测。
- 同时提出清晰边界：**能用正则/脚本机械校验的规则就写代码自动化，文档只留给需要判断力的规则**。

---

## 3. 优势与局限性

### 优势（Pros）
- **极强的执行力与防漂移效果**：反合理化表 + 铁律 + 门控函数能显著压制 LLM 的“拍脑袋、跳步骤、口头宣称完成”。
- **高度克制的资产规模与体积控制**：仅 15 个高杠杆流程 Skill，且在 `tests/skill-size/` 中用测试约束体积；重参考资料才拆独立文件（100+ 行），原则与短模式尽量内联。
- **跨宿主工程化成熟度极高**：一套 `skills/` 通过薄适配层覆盖 10+ 主流 Agent 平台。

### 局限性（Cons）
- **强绑定软件工程场景**：聚焦编码、Git、测试与 Debug，不覆盖通用人生决策、沟通、批判性阅读等广泛认知领域。
- **强约束风格在轻任务上有摩擦感**：`"1% chance → MUST invoke"` 的铁腕策略在追求极致稳健的工程场景很有效，但在日常探索/创意发散中可能显得偏重。
- **仍依赖 Agent 宿主自身按 description 路由**：无本地独立语义检索与桌面级跨 App 交互，也无被动破盲机制。

---

## 4. 与 Glint 的对比

| 维度 | superpowers | Glint |
| :--- | :--- | :--- |
| **核心领域** | 软件工程行为纪律（15 个流程 Skill） | 通用认知路由 + 跨 App 思维破盲（480+ 张认知透镜） |
| **核心解决的问题** | AI 写代码时偷懒、跳步、编造完成态 | 人类与 AI 协作时不知如何准确表达高阶意图 + 认知盲区 |
| **触发设计** | `description` 仅写症状不剧透流程 + 1% 强触发规则 | 本地混合召回 + MPS 精排（用户口语与卡片本体分离） |
| **质量验证** | 子 Agent 复合压力场景 TDD（收集真实借口→反制） | Golden Eval（34+108 题）+ 单元测试 + 单卡本地体检打磨 |

---

## 5. 待后续评估的 Glint 优化启发（备忘）

- [ ] **召回侧“只写症状，不剧透方法论”**：Glint 卡片的口语触发词与场景描述应继续聚焦**用户的真实卡点症状与情绪口语**，与卡片正文的方法论步骤严格分离，既提升口语召回命中率，也避免用户在浮窗里“只看摘要以为懂了就不展开执行”。
- [ ] **为高频纪律/审校类卡片引入「反合理化表（Red Flags / 借口→现实）」**：在 Glint 的验收、排障、决策防偏见类卡片（如核验假设、红队压测、完成前检查）正文中，加入 3–5 条精炼的“常见偷懒借口 vs 现实”对照，可大幅提升注入外部 LLM 后的指令遵循度。
- [ ] **「过程类元操作优先」的排序/展示直觉**：当用户输入含糊（如“帮我做一个 X / 修一下这个 bug”）同时召回“先界定问题/拆解（Process）”与“具体执行模板（Implementation）”时，可评估在 3 张正交卡中保证首卡或固定槽位优先提供“定方向/排障前置”的过程透镜。
- [ ] **压力测试式打磨（Pressure-Testing Cards）**：对 Tier S 常青底座卡片，未来可借鉴其 TDD 思路——先用真实模糊/偷懒 prompt 测外部 LLM 会在哪里糊弄，把 LLM 的典型糊弄话术直接写成卡片里的防绕过条款。
