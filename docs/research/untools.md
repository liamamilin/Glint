# 外部认知项目调研：Untools（untools.co）

- **项目地址**：<https://untools.co/>
- **调研日期**：2026-12-07
- **项目定位**：由产品设计师 **Adam Amran** 创建的精选**思维工具与框架网站（Tools for better thinking）**，主打“反学术、去术语、拿来即用”的极简卡片体验与配套实操模板库（Untools Vault）。
- **谱系关联**：此前调研的 [`ponomr/thinking-toolkit`](thinking-toolkit.md) 在 4 大分类与核心 30 个模型选型上（如 `Hard Choice Model`、`Confidence Determines Speed vs. Quality`、`Abstraction Laddering`、`Productive Thinking Model`、`Connection Circles`）与 Untools 高度同源，相当于 Untools 的 Agent Skill 工程化衍生版。

---

## 1. 核心理念与产品设计特色

### 1.1 反“心智模型大百科”，只留“可操作工具”
市面上很多思维模型站点（如 Farnam Street）偏向概念科普与阅读收藏；Untools 刻意过滤掉偏抽象/描述性的心智模型，**只收录带明确操作步骤的 Thinking Tools**。

### 1.2 四大核心分类（~25–30 个精选工具）
- **Systems Thinking（系统思考）**：Iceberg Model、Connection Circles、Concept Map、Balancing / Reinforcing Feedback Loops
- **Decision Making（决策）**：Eisenhower Matrix、Decision Matrix、Second-Order Thinking、Hard Choice Model、OODA Loop、Cynefin Framework、Impact-Effort Matrix、Ladder of Inference、Six Thinking Hats、Confidence Determines Speed vs. Quality
- **Problem Solving（问题解决）**：First Principles、Issue Trees、Abstraction Laddering、Ishikawa Diagram、Inversion、Zwicky Box、Productive Thinking Model、Conflict Resolution Diagram
- **Communication（沟通）**：Minto Pyramid Principle、Situation-Behavior-Impact（SBI）

### 1.3 单张工具卡的极简体验结构
1. **极简几何视觉图示**：每张卡配一张一眼看懂的图形隐喻（矩阵、阶梯、冰山、环路），2 秒建立空间心智模型。
2. **去术语定义（Core Definition）**：用日常语言讲清它是干什么的。
3. **编号实操步骤（How to Use It）**：一步步照着做。
4. **真实案例（Real-World Examples）**：桥接理论与落地。
5. **问题导向选型向导（Selection Guide）**：用一组提问帮用户根据当下卡点反选工具。
6. **实操画布闭环（Untools Vault）**：提供 Notion / Miro / PDF 可直接填空的模板，打通“看懂 → 动手用”的最后一公里。

---

## 2. 优势与局限性

### 优势（Pros）
- **极低认知负荷与高可读性**：产品设计师主导的视觉层级、去术语化表达与几何图示，让用户极易记忆和辨识工具。
- **高信噪比精选**：只留 25–30 个高频实操工具，不堆砌冷门概念。
- **从“阅读”到“填空使用”的闭环意识**：配套模板（Vault）直接降低动手门槛。

### 局限性（Cons）
- **纯静态 Web 浏览形态**：需要用户自己意识到卡点、主动打开网站翻找或看 Guide，脱离真实工作软件与 AI 对话流。
- **非 AI 原生 / 无自动路由**：没有语义检索，也没有把工具直接转化为高质量 LLM 可执行指令或工作流衔接。
- **无被动破盲与个性化进化**：固定静态内容，不会根据个人使用习惯衰减或演化。

---

## 3. 与 Glint 的对比及可借鉴启发（备忘）

| 维度 | Untools | Glint |
| :--- | :--- | :--- |
| **定位与形态** | 静态精选思维工具网站 + Notion/Miro/PDF 模板 | macOS 系统级常驻认知路由器 + 桌面 Ambient HUD |
| **选型方式** | 人工按 4 分类浏览或看静态 Selection Guide | 任意 App 快捷键呼出 → 本地混合粗排 + MPS 精排（~484ms） |
| **落地方式** | 人自己对照步骤或在 Notion/Miro 模板里手填 | 一键注入 AI 输入框 / 增强阅读卡就地填空直达 ChatGPT/Claude/Gemini |
| **视觉与认知负荷** | 极简几何图示 + 高度克制的卡片排版（标杆级） | 磨砂浮窗 3 卡 + 详情页 + 桌面种子小窗 |

### 待后续评估的 Glint 优化启发
- [ ] **“一眼识别”的极简视觉符号体系**：Glint 目前 480+ 张卡按 7 大元操作和专题包组织；可借鉴 Untools 用极简几何图标/微型视觉隐喻（如矩阵、阶梯、环路、倒推、天平）强化卡片在浮窗与 Ambient HUD 中的**2 秒视觉辨识度**。
- [ ] **坚守“工具化、去术语化”标准**：进一步印证 Glint 在 CLE v0.7 底座所做的“去术语化、零门槛可执行”方向是完全正确的，后续打磨新卡时应继续剔除纯描述性概念，只保留带明确操作步骤的工具卡。
- [ ] **强化“从看到用”的零摩擦填空体验**：Glint 增强阅读卡已支持 `[...]` / `{{...}}` 就地填空并直达 AI，这正是 Untools Vault 的 AI 原生升级版；后续可优化常用决策/排优/复盘卡的填空槽位设计，使其更像轻量交互表单而非长段提示词。
