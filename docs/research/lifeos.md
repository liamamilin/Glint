# 外部认知项目深度调研：danielmiessler / LifeOS

- **项目地址**：<https://github.com/danielmiessler/LifeOS>
- **调研日期**：2026-12-07（源码级精读：`README.md`、`LifeOS/SKILL.md`、`LifeOS/GETTING-STARTED.md`、`Releases/v8.761.0/README.md` 及 `LifeOS/install/` 结构）
- **项目定位**：Daniel Miessler 在 PAI（Personal AI Infrastructure）基础上演进而来的 **AI 驱动个人生活与工作操作系统（General Purpose AI Harness）**，以 TypeScript/Bun + Markdown + Hooks + 97 个公开 Skills 构成，运行在 Claude Code / Cursor / Codex 等高阶 Agent 底座之上。

---

## 1. 核心哲学：The One Loop（Current State → Ideal State）

LifeOS 与 Fabric 的边界由作者本人明确划清：
- **Fabric** 解决 *“问 AI 什么（what to ask AI）”*（具体任务的 Prompt Pattern）；
- **LifeOS** 解决 *“你的数字分身（DA）如何围绕你的人生目标持续运作（how your DA operates）”*（长期记忆、上下文、技能路由、验收与自我进化）。

在 v8.761.0（*The One Loop*）中，全系统收敛为一条贯穿所有层级的单闭环：
`单次输出（Output） → 任务理想状态契约（ISA） → 项目（Project） → 个人终极目标（TELOS）`

每一层都遵循同一条律：**先用白话写清“理想状态（Ideal State）”，再执行，最后必须有证据（Proof）验证是否真的到达。**

---

## 2. 核心子系统与架构拆解

### 2.1 TELOS：长期意图与个人上下文锚点
- 存放在 `USER/TELOS/TELOS.md` 与 `USER/PRINCIPAL/PRINCIPAL_IDENTITY.md`（个人配置存于 `LIFEOS_CONFIG.toml`）。
- 承载长期使命、核心目标、价值观、反复出现的问题、策略与指标，通过入职访谈（`Interview`）初始化，避免每次与 AI 对话都“从零开始”。
- **升级安全隔离**：`USER/` 目录被严格保护，升级与重装只合并系统配置、绝不覆盖用户自建数据。

### 2.2 The Algorithm + ISA（Intent State Artifacts）
用于治理复杂任务，解决“AI 声称完成但实际偏题/没写文件/没过验收”的顽疾：
- **三层理想状态阶梯**：每个 ISA 开头都有 `L3（一句话）`、`L2（短摘要）`、`L1（完整阐述）`，先确认方向再动手，并在过程中做漂移检查。
- **验收标准绑定最廉价校验层**：每条 Criterion 必须带 Test Strategy，按成本从低到高编译为：`代码断言（code assert） → 判断题 → 模型评委 → 人类`；无验收手段的 Criterion 禁止标记完成。
- **同错两次换新大脑**：同一个错误修两次仍未解决，立刻派一个**没看过之前尝试的全新 Agent**独立诊断。
- **不阻塞推进**：需求歧义转为写进 ISA 的“带推荐选项的提问”（单次最多 3 问），同时按可逆默认方案继续推进，未获确认的默认项绝不记为用户同意。

### 2.3 Proof 三件套：Assay / Errata / HillClimb
1. **Assay（统一评测与回执层）**
   - 分层验收输出，并将回执通过 **SHA256 绑定到被检精确字节**。
   - **铁律**：没跑过的检查永远显示 `UNMEASURED / NOT RUN`，绝不伪装成 `PASS`。
   - **Shadow 晋升机制**：新评委检查先以 Shadow 模式运行（仅标出不阻塞），只有与**用户本人的正误标注**达成一致才升级为阻塞（**模型之间互相一致不算数**）。
2. **Errata（用户不满账本）**
   - 一行记录一次用户不满意的瞬间（保留用户原话 + 当时系统行为），聚类后转为正式改进项并追踪改进效果。
3. **HillClimb（留出集爬山实验）**
   - 从 Errata / Assay / ISA 锁定真实失误，跨多厂商模型征集改动方案，**仅当在留出集（held-out）上的实测增益超过噪声底线时才保留**，胜出改动自动固化为常驻检查。
   - **Fabric 重写实证案例**：LifeOS 将 Fabric 最常用的 Pattern 重写为“理想状态意图”+ Assay 检查，在留出输入上与原版正面 PK——**51 个胜出并替换原版，7 个未胜出的继续跑上游原版**。

### 2.4 97 个公开 Skills 与 4 个代表性思维技能
除工程、研究、发布、生活技能外，v8.761.0 新增 4 个高密度思维 Skill：
- **Superior**：如果是远更聪明的头脑，会如何构建这个东西？
- **Unify**：检查一组系统或规则是否真正和谐一致、无内耗。
- **Simplify**：在不破坏调用方的前提下砍掉所有死代码/冗余结构。
- **Pareto**：在任何主题中定位决定结果的“关键少数”。

### 2.5 运行态与低打扰工程（Pulse / Vigil / STATVS / Doctor）
- **STATVS**：单一追加式事实账本，任务表、人际记录（People）与告警均为可从 STATVS 重建的视图。
- **Vigil（防打扰告警路由）**：统一事件流按严重度分级（critical/high 即时推送、medium 进摘要、低级留面板），配**每日打扰预算 + 共享免打扰时段 + 72 小时去重规则**。
- **Pulse**：本地仪表盘（今日议程、阻塞项、唯一推荐下一步、睡眠/情绪等），坚持**“缺失即显示缺失（横杠/引导空态），绝不伪造绿灯”**。
- **Doctor + 诚实降级**：区分 `broken`（首次用到时给修复命令 + 冷却防啰嗦）与 `declined`（用户拒绝的能力永久静默，不算故障）；缺少独立第二厂商审计等能力时，输出显式标注降级状态（如 `"same-vendor audit only"`）。
- **安全边界回归底层**：砍掉了 18 个高误报的逐调用 Hook 守卫，转由宿主权限规则 + Git pre-commit/pre-push Hook + macOS Seatbelt 内核沙箱 + Keychain/age 加密 `.env` 承担。

---

## 3. 优势与局限性

### 优势（Pros）
- **闭环进化体系极其完整**：`Errata（记录摩擦） → HillClimb（留出集实验） → Assay（防回归固化）` 是个人 AI 系统自我进化的高水准范式。
- **对“诚实性”与“反伪造”的工程执念**：`NOT RUN ≠ PASS`、Shadow 评委必须对齐人类标注、缺失数据不画绿灯、降级显式标注，极大提升系统可信度。
- **克制的打扰治理（Vigil）**：每日预算 + 免打扰 + 72h 去重，非常适合常驻个人陪伴类系统。
- **跨厂商独立评审**：高影响任务由非编写者的另一厂商模型审计，打破单一模型盲区。

### 局限性（Cons）
- **系统极重、维护复杂度高**：5,000+ 文件、97 个 Skills、Cloudflare Worker、Bun/Rust 状态栏、外部 CLI 工具链，高度绑定原作者个人工作流（文档直言“本质是一个人的个人 AI harness，安全与维护责任自负”）。
- **强依赖重型编程 Agent 宿主**：主要围绕 Claude Code 终端会话展开，面向非终端的跨 App 日常输入场景并非轻量即时路由。
- **前期配置与认知门槛高**：需要维护 TELOS、ISA、各类外部账号/密钥与仪表盘，不适合“装完即用、无感隐形”的轻量工具定位。

---

## 4. 与 Glint 的对比

| 维度 | LifeOS | Glint |
| :--- | :--- | :--- |
| **定位与体量** | 全栈个人 AI 操作系统（重型、97 Skills + 多服务） | 轻量 macOS 系统级认知路由器 + 被动破盲 HUD |
| **运行场景** | 以终端/Agent 会话与后台定时流为主 | 任意 macOS App 输入框内原位无感呼出（~484ms）+ 桌面角落陪伴 |
| **用户数据隔离** | `USER/` 与系统目录物理隔离，升级永不覆盖 | `meta-vault/` 私库物理隔离（`.gitignore`），公开基线与私有资产分层 |
| **反馈与进化** | `Errata` 不满账本 + `HillClimb` 留出集 PK + `Assay` 固化 | `usage.db` 脱敏反馈 + `Golden Eval`（34+108题）+ 单卡本地打磨 |
| **低打扰机制** | `Vigil`（分级 + 每日预算 + 免打扰 + 72h 去重） | Ambient HUD（非激活磨砂窗 + 反回音室衰减 + 一键屏蔽/7天不看） |

---

## 5. 待后续评估的 Glint 优化启发（备忘）

- [ ] **“留出集正面 PK”门控机制（HillClimb / Fabric 重写范式）**：Glint 目前支持单卡本地体检打磨与 YAML 原地更新/升级归档；未来可引入“新旧卡在留出集（Golden Eval + 模糊压测集）上正面 PK，只有 `Hit@1` / `Forbidden Rate` 严格胜出才晋升 L4，否则回退原卡”的自动化纪律。
- [ ] **显式“摩擦账本（Errata）”闭环**：Glint 现有 `user-friction` 卡片来源与 `usage.db`，可进一步轻量化记录“呼出但未采纳 / 选了第 4 项自定义意图 / 手动跳过”的真实摩擦现场（脱敏后），定期聚类提示“哪些口语意图值得新做一张卡或补绑口语”。
- [ ] **Assay 诚实性原则用于评测与健康检查**：确保管理台与评测脚本严格区分 `NOT RUN / UNMEASURED` 与 `PASS`（例如 Ollama 未启动、私有 `meta-vault` 未挂载时明确标示状态而非静默跳过或画绿灯）。
- [ ] **Vigil 式的注意力量化预算（用于 Ambient HUD）**：在现有反回音室衰减之外，评估是否引入更明确的“免打扰时段 / 高专注 App 静默规则”（例如全屏会议、特定演示软件下自动隐藏或降低切换频率）。
- [ ] **吸收 4 个高杠杆思维算子**：`Superior`（更高维视角重构）、`Unify`（规则/系统一致性审计）、`Simplify`（零破坏删繁就简）可与 Glint 现有 CLE / 二阶元认知库做查重，补齐缺失的高频元操作。
- [ ] **借鉴“同错两次换新视角”到多步工作流**：当用户在某 App 连续两次呼出仍未解决问题时，Glint 路由可主动降低已展示元操作的权重，强制切换正交的新视角破局。
