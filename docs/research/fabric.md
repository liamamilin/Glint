# 外部认知项目调研：Daniel Miessler / Fabric

- **项目地址**：<https://github.com/danielmiessler/Fabric>
- **调研日期**：2026-12-07
- **项目定位**：开源的人类认知增强（Augmenting Humans Using AI）模块化执行框架，也是作者 Daniel Miessler 提出的 **PAI（Personal AI Infrastructure / LifeOS）** 体系的底层执行引擎。

---

## 1. 核心理念

Fabric 不把 AI 当作单一聊天窗口，而是按 **Unix 哲学**（“只做一件事并做好 + 管道串联”）将常见人类认知与信息处理任务拆解为可复用、可组合的原子模块。

核心数据流：
`原始输入（文本 / URL / YouTube 字幕 / 文件） → Fabric CLI / API → 组装后的 System Prompt → 任意 LLM → 结构化 Markdown 输出`

---

## 2. 架构与核心组件

早期为 Python 实现，后完全重写为 **Go 单二进制**，采用 **文件系统即数据库（`fsdb`）**，所有本地配置、模板、上下文与会话均透明存放在 `~/.config/fabric/`，天然支持 Git 同步与隐私可控。

### 2.1 四大核心抽象

1. **Patterns（240+ 社区共建认知模板）**
   - 每个 Pattern 是一个独立目录（`patterns/<name>/system.md`），采用统一三段式 Markdown 结构：`# IDENTITY and PURPOSE` → `# STEPS` → `# OUTPUT INSTRUCTIONS`。
   - 典型代表：
     - `extract_wisdom`：从长文、播客、YouTube 字幕中抽取核心洞见、金句、习惯与行动项。
     - `analyze_claims`：拆解论点、评估证据质量并提出反方视角。
   - 支持本地模板变量替换。

2. **Strategies（推理策略修饰器）**
   - 以 JSON 定义的元提示（Meta-Prompt），用于控制模型“如何思考”（如 Chain of Thought、Chain of Draft、Tree of Thought）。
   - 与具体任务解耦，可动态叠加到任意 Pattern 上。

3. **Contexts（可复用背景上下文）**
   - 存放在 `~/.config/fabric/contexts/` 的纯文本文件，通过 `-c <name>` 注入（如写作风格、项目背景、技术栈约束），避免在模板中重复书写背景。

4. **严格的 System Prompt 组装层级**
   每次执行时按固定优先级拼接系统指令：
   `Strategy（怎么想） → Context（什么背景） → Pattern（做什么） → Language（输出语言）`

### 2.2 输入采集与服务化能力

- **内置采集**：支持直接抓取网页与 YouTube 字幕（`-y <URL>`），并支持 CLI 管道串联（如 `fabric -y <url> -p extract_wisdom | fabric -p analyze_claims`）。
- **模型无关**：统一抽象 OpenAI / Anthropic / Gemini / Ollama 等云端与本地后端。
- **服务化接口**：支持 `fabric --serve` 暴露本地 REST API（`/patterns/names`、`/patterns/:name/apply`、`/chat`）以及 `--serveOllama` 兼容模式，便于接入外部 GUI 或 Agent。

---

## 3. 优势与局限性

### 优势（Pros）
- **三层正交拆解清晰**：`Strategy × Context × Pattern` 有效避免 Prompt 组合爆炸。
- **工程轻量且隐私可控**：Go 单文件 + `fsdb` 纯本地文件，无内置遥测，易于版本管理与迁移。
- **社区长尾资产丰富**：240+ 面向真实场景（信息提炼、批判性分析、写作、安全审计、代码评审）的高质量模板。
- **管道与批处理友好**：非常适合对长文本、视频字幕做确定性的流水线加工。

### 局限性（Cons）
- **高 CLI 门槛**：核心体验依赖终端，对非开发者或日常桌面跨 App 场景不够无感。
- **强依赖“已知名称”调用**：必须提前知道 Pattern 名称（或翻 `fabric -l`），缺乏语义路由能力，也无法解决“未知之未知（认知盲区发现）”。
- **跨模型提示词脆弱性**：面向前沿大模型打磨的 Pattern 在小参数本地模型上容易退化。
- **非自主 Agent**：本身仍是单步输入-输出加工引擎，多步编排依赖外部框架（如 PAI / MCP）。
- **外部模板安全风险**：支持变量替换读取本地文件/环境变量，若直接引入未审计的第三方 Pattern 存在信息泄露隐患。

---

## 4. 与 Glint 的对比

| 对比维度 | Fabric | Glint |
| :--- | :--- | :--- |
| **核心痛点** | 已知目标，但不想反复手写长 Prompt / 手动搬运材料 | ① 模糊口语意图不知对应何种方法论；② 不知道某认知视角存在（盲区） |
| **交互入口** | 终端 CLI 管道 / 本地 REST API | macOS 系统级无感浮窗（任意 App 原位注入）+ 桌面 Ambient HUD |
| **发现与召回** | 人工记忆 Pattern 名 / 列表查找 | 本地混合粗排 + MPS Cross-Encoder 精排（3 卡正交）+ 概率轮播破盲 |
| **执行方式** | 直接请求 LLM API 返回加工结果 | 路由并注入高质量认知指令到当前使用的 AI / 编辑器中 |

两者定位**互补**：Glint 解决“选出对的认知透镜 + 平时破盲”，Fabric 解决“选定后对外部长内容的管道化执行”。

---

## 5. 待后续评估的 Glint 优化启发（备忘）

- [ ] **三层正交拆解（Strategy × Context × Pattern）**：评估是否在 Glint 卡片之外引入轻量的「推理策略修饰」与「可复用个人 Context」叠加层，减少卡片本身的重复变体。
- [ ] **L0 认知素材引入**：筛选 Fabric 240+ 社区 Patterns 中的高频高价值认知模板（如 `extract_wisdom`、`analyze_claims`、批判性阅读、信息降噪类），经去术语化与去重清洗后评估纳入 `recognition-library`。
- [ ] **动作协议扩展 / 本地管道桥接**：未来若支持“对剪贴板 URL / 长文一键跑认知加工”，可参考或直接桥接 `fabric --serve` 类似的本地轻量执行接口。
- [ ] **安全红线参考**：继续坚持 Glint 卡片仅做纯文本/显式填空（`[...]` / `{{...}}`），不赋予卡片模板隐式读取本地文件或环境变量的能力。
