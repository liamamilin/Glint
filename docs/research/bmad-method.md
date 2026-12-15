# 外部认知项目深度调研：bmad-code-org / BMAD-METHOD (v7)

- **项目地址**：<https://github.com/bmad-code-org/BMAD-METHOD>
- **调研日期**：2026-12-07（源码级精读：`README.md`、`docs/start/how-bmad-works.md`、`tools/skill-authoring.md` 及 `skills/` 五大模块结构）
- **项目定位**：**敏捷 AI 驱动开发与多角色引导框架（BMad Method v7）**——围绕“不放弃人类思考的前提下把想法变成可运行软件/交付物”，以 1 个总控参谋长（`bmad`）+ 专家角色 Agent + 引导引擎（Facilitation Engine）+ 5 大官方模块构建开放的 Agent Skills 生态。

---

## 1. 架构全景：核心无关层 + 领域模块生态

BMad v7 完成了从“单一软件流程”向“模块化认知与协作生态”的演进，严格划清 **Core-vs-Module 边界**：

```text
BMAD-METHOD/
├── skills/
│   ├── core-tools/             # 100% 领域无关的通用认知与路由原语（所有模块底座）
│   │   ├── bmad/               # Chief of Staff 单一前门总控（"What's next?"）
│   │   ├── bmad-facilitate/    # BMad Facilitation Engine（自适应引导引擎）
│   │   ├── bmad-advanced-elicitation/  # 深度启发/挑战草稿
│   │   ├── bmad-party-mode/    # 多专家角色同台碰撞讨论
│   │   ├── bmad-brainstorming/ # 发散头脑风暴
│   │   ├── bmad-forge-idea/    # 想法锻造
│   │   ├── bmad-deep-recon/    # 深度侦察/调研
│   │   ├── bmad-customize/     # 零 Fork 定制层（_bmad/custom/）
│   │   └── bmad-ingest / bmad-review / bmad-shard-pro
│   ├── method/                 # 软件交付模块（6 位专家 Agent + build/review/qa/retro）
│   ├── toolsmith/              # 元构建与评测模块（bmad-toolsmith + bmad-eval）
│   ├── founder/                # 创业顾问模块（Nadia：验证、定价、融资、Pitch Deck）
│   └── creative/               # 创意总监模块（Clio：演讲、文章、剧本、故事、视觉）
├── evals/                      # 按模块分组的评测套件（core-tools / method / founder / creative / toolsmith）
├── tools/                      # 静态质量门禁（validate_skills.py / validate_file_refs.py / prepass.py / quality.py）
└── _bmad/custom/               # 用户/项目级零 Fork 覆写目录（跨版本升级保留）
```

---

## 2. 核心设计理念与交互机制

### 2.1 右尺度严谨性（Right-Sized Rigor）与四活动非串行模型
不强迫所有任务走重仪式：
- **Fast Lane**：小而清晰的改动直接进 `bmad-build` 一步到位（低风险改字甚至无需 BMad）。
- **Full Depth**：复杂项目按需启用 4 个非强制串行的活动——**Clarify（为什么做）**、**Plan（做什么/怎么做）**、**Build & Verify（做出来并验证）**、**Learn & Adjust（复盘与动态重排）**，从当前输入所处的位置切入即可。

### 2.2 The Ticket Is the Spec（持久化决策树）
解决聊天窗口“一换会话就丢失隐含假设”的问题：
- 按 `Program（可选） → Initiative → Epic → Story` 构成仓库内本地文件树（`_bmad-output/`）。
- 采用 **Just-in-time（Epic Inception）** 原则：即将开工的 Epic 展开细化 Story 与验收标准，远期 Epic 保持精瘦，避免过早过度设计。
- 支持 `hitl`（人工线下动作节点）与 `after`（依赖箭头）标记。

### 2.3 引导引擎与特色认知交互
- **自适应对话引导（Facilitation Engine）**：不扔给用户一堆静态表单或几十个难记命令；打开专家 Agent 直接说白话，它会在对话中自然推荐合适的能力并抛出 1 个起步问题。
- **Advanced Elicitation**：在接受任何草稿/方案前，用深度追问主动挑刺、逼出隐含假设。
- **Party Mode（多角色圆桌）**：让不同立场的专家角色（如 PM、架构师、UX、分析师）就同一决策互相交锋，避免单一视角盲区。

### 2.4 Prompt 工程的“六透镜质检”与“信任模型”原则（`tools/skill-authoring.md`）
BMad v7 在 Prompt/Skill 撰写上提炼出非常成熟的反冗余规范（由 `prepass.py` + `validate_skills.py` 自动化门禁）：
1. **Trust the model — do not over-explain**：1–2 句话说清目标与受众，让强模型自己适配表达；**只为不可推断的契约写长文**（精确脚本命令、文件 Schema、硬顺序门控、实测会踩的坑）。
2. **写给无状态读者（Stateless Reader）**：绝不在 Prompt/文档里写“替代旧版 X / 不再 Y”等历史补丁话术，直接原地修正过时内容。
3. **Leanness（精炼透镜）**：一段一主题、先给一句核心结论、**解释 *Why* 而不是用全大写 `MUST`/`NEVER` 吼模型**、只要一行格式定义能锁住形状就删掉多余示例。
4. **Progressive Disclosure（渐进披露）**：分支与后期步骤拆到扁平 `references/`（最多一层深），且每份文件需独立可读。
5. **Determinism（确定性分工）**：解析、计数、路径检查、结构校验全归 Python 脚本；自然语言只留给判断力与语义。
6. **Triggers（触发器去重）**：`description` 采用两段式（简短第三人称摘要 + `Use when ...`，≤1024 字符），**正文中禁止重复写“何时使用”**。

---

## 3. 优势与局限性

### 优势（Pros）
- **Core 与 Domain 解耦极其干净**：把 `advanced-elicitation`、`party-mode`、`brainstorming`、`forge-idea` 抽成 100% 领域无关的 `core-tools`，上层挂软件、创业、创意、工具制作 4 套垂直模块。
- **极高的 Prompt 工程化水准**：六透镜审查 + `prepass.py` 自动扫 `long_paragraphs` / `repeated_passages` + 分模块 `evals/`，避免 Prompt 随迭代腐烂。
- **零 Fork 定制机制（`_bmad/custom/`）**：团队与个人可在不破坏上游升级路径的前提下覆写规则与模板。
- **人性化的渐进复杂度**：小事快车道、大事深规划，既有单人周末原型体验，也支持多人团队协作。

### 局限性（Cons）
- **仍以项目仓库内的编程 Agent 会话为主场**：面向多轮项目协作（写 PRD / 架构 / Ticket / 代码），对日常碎片化、跨 App（飞书/邮件/浏览器）的瞬时认知呼出场景过重。
- **学习概念较多**：需要理解 Initiative / Epic / Story、6 位专家角色、以及 `core-tools` + 选装模块的组合，虽然有 `bmad` 总控降低门槛，整体心智负担仍显著高于轻量工具。
- **无被动破盲与日常内化机制**：需要用户主动进入会话发起协作。

---

## 4. 与 Glint 的对比

| 维度 | BMAD-METHOD v7 | Glint |
| :--- | :--- | :--- |
| **核心场景** | 多轮项目级协作（软件研发 / 创业 / 创意项目持久化推进） | 任意 App 瞬时认知路由（~484ms 原位注入）+ 桌面日常破盲 |
| **交互范式** | Chief of Staff + 多角色专家对话引导 + 本地 Ticket 树 | 非激活浮窗 3 张正交卡一键注入 + Ambient HUD 慢切轮播 |
| **个性化定制** | `_bmad/custom/` + `customize.toml` 零 Fork 覆写 | `meta-vault/` 私库物理隔离覆写（`overrides.yaml`）+ 本地打磨 |
| **质量门禁** | `prepass.py`（长段/重复检测）+ 六透镜审查 + 分模块 `evals/` | Golden Eval（34+108 题）+ 单元测试 + 离线精排 A/B 脚本 |

---

## 5. 待后续评估的 Glint 优化启发（备忘）

- [ ] **借鉴「解释 Why 而非全大写吼模型」+「无状态读者原则」打磨 Glint 卡片**：在 Glint 管理台的本地打磨 Prompt 中，加入 BMad 的 **Leanness（精炼透镜）** 检查——去历史补丁话术、去重复段落、能用一行输出格式锁死形状就精简冗余示例、用简短 *Why* 替代生硬的 `必须/绝对不要`。
- [ ] **引入「静态 Prompt 异味检测（`prepass` 思路）」到五层供应链**：在 `recognition-library` 校验脚本中，评估加入类似 `prepass.py` 的轻量规则（如检测超长未分段正文、正文与触发口语大段重复、失效交叉引用等），提升 480+ 卡片库的长期卫生度。
- [ ] **吸收「Advanced Elicitation（深度挑刺）」与「Party Mode（多角色圆桌碰撞）」范式**：Glint 每次召回 3 张正交卡本身就具备“多视角”基因；可评估在卡片库中强化“提交前深度追问（Elicitation）”与“多立场圆桌交锋（Party Mode）”两类高杠杆认知卡，并明确与普通头脑风暴的边界。
- [ ] **坚持「右尺度严谨性（Right-Sized Rigor）」**：呼应 Glint 对轻/重意图的区分——低摩擦短句给精炼直击的轻卡片，高风险/复杂决策再展开完整多步框架或触发 `→ 下一步` 组合流。
