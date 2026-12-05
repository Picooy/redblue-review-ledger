# 红蓝对抗代码审查账本模板

这是一套用独立 Git 账本交接红蓝代码审查的模板。可以送审单个历史提交、一段连续提交或几个离散提交。红方验证指定版本，蓝方逐轮追加修复。审查通过即可归档，之后由你决定如何使用获批结果。

- **职责分离**：本 `README.md` 是给**人**看的操作指南；[`SKILL.md`](SKILL.md) 是给 **Agent** 读的执行规范。
- **丰俭由人（支持多种组合）**：
  - **执行主体**：既可以用**两个异构 Agent**（如 Codex + Gemini，消除同源模型盲区，效果最佳），也可以在**同一个工具里开两个独立对话**（一个写、一个审，零额外工具成本）。
  - **仓库形态**：既可以对着**单个业务仓库目录**轮流操作（审当前分支或刚提交的几个 commit，开箱即用），也可以拆分为**多个 `git worktree`**（物理隔离，适合并行开发或长耗时测试）。
- **角色轮换**：单场审查内，**提交代码方为蓝方，挑刺审查方为红方**（中途不互换）；开启下一场审查任务时，双方可自由互换角色。

---

## 推荐目录布局

建议将账本仓库放在业务项目的**同级目录**（或外部独立路径），不污染业务项目的 Git 历史：

**基础模式（单业务仓库 + 两个独立对话 / Agent）：**

```text
workspace/
├── my-app/             # 业务项目仓库（红蓝按回合轮流操作）
└── my-app-ledger/      # 从本模板初始化出的独立审查账本仓库
```

**进阶模式（多 Worktree 物理隔离 + 异构双 Agent）：**

```text
workspace/
├── my-app-codex/       # 业务项目 worktree A（按模型或槽位命名，勿命名为 blue/red）
├── my-app-gemini/      # 业务项目 worktree B
└── my-app-ledger/      # 双方共用的独立审查账本仓库
```

> 若将账本目录放在业务项目目录内部，请务必将其加入业务仓库的 `.gitignore`（或本地 `.git/info/exclude`），避免形成嵌套 Git 仓库。

---

## 快速开始

### 前置准备：安装全局 Skill（推荐）

直接对你要用到的智能体（如 Codex、Gemini CLI、Antigravity 等）说一句，让它自己把本仓库装进对应的全局 Skill 目录，装一次后所有项目都能直接唤醒：

> `帮我把 <本模板仓库路径或 Git 地址> 安装为你的全局 Skill`

<details>
<summary>附：各工具全局 Skill 目录参考（手动放置可选）</summary>

- **Codex**：`~/.codex/skills/redblue-review-ledger`
- **Gemini CLI**：`~/.gemini/skills/redblue-review-ledger`
- **Antigravity**：`~/.gemini/config/skills/redblue-review-ledger`

</details>

*(如果不装入全局，仅克隆到本地任意路径也可以，下面发指令时顺带提一下路径即可。)*

### 第一步：打开一个 Agent，让它创建账本仓库（推荐）

直接对一个 Agent 会话说出目标目录，让它为你初始化干净的账本仓库（Agent 会自动剥离模板自身的 `.git` 历史，新建干净的 `main` 分支并完成首次提交）：

- **已安装为全局 Skill 时**：
  > `在 D:\workspace\my-app-ledger 创建一个红蓝审查账本仓库`（或直接说：`在当前项目的同级目录创建一个红蓝审查账本仓库`）
- **未安装全局 Skill（仅克隆在本地）时**：
  > `阅读 <本模板路径>\SKILL.md，在 D:\workspace\my-app-ledger 创建一个审查账本仓库`

<details>
<summary>附：手动用终端命令初始化（可选）</summary>

PowerShell：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\init-ledger.ps1 D:\workspace\my-app-ledger
```

Bash（macOS / Linux / Git Bash）：

```bash
bash scripts/init-ledger.sh /path/to/my-app-ledger
```

</details>

### 第二步：开启两个独立会话进入红蓝对抗

准备两个独立对话窗口（跨 Agent 或同一工具双开均可）：

- **刚刚创建账本的会话**：已经知道账本路径，可以直接作为蓝方（或红方）开始工作。
- **另一个新开的会话**：
  - **已装全局 Skill**：首句口令带上账本路径即可，例如：
    > `审查账本在 D:\workspace\my-app-ledger ，这次你是红方，去审待审提交`
  - **未装全局 Skill（零安装直读）**：新建的账本目录里已自带 `SKILL.md`，让它读一下即可：
    > `审查账本在 D:\workspace\my-app-ledger ，先阅读其中的 SKILL.md，这次你是红方，去审待审提交`

---

## 日常口令速查

在一场审查中按以下顺序在两个会话之间传话即可（多轮拉锯时重复 **3 ↔ 4**）：

| 阶段 | 对哪个会话说 | 你可以直接说的话 | 会话自动完成的事 |
| --- | --- | --- | --- |
| **1. 发起送审** | 写代码的会话（蓝方） | `把最近 2 个提交送审`、`按 demo 级别送审`，或 `只审 A 和 C，跳过 B` | 锁定基线、首次送审 SHA 与审查级别（`demo` / `standard` / `strict`），离散提交按顺序重放并提交 `request.md` |
| **2. 红方初审** | 另一个干净会话（红方） | `这次你是红方，去审待审提交` | 对齐待审 SHA 只读审查与验证，提交 `rounds/01-review.md` |
| **3. 蓝方响应** | 蓝方会话 | `红方审完了，去处理审查结果` | 需要修改时，追加修复提交或提出异议，写入同轮闭环。获批时，提交 `result.md`、归档到 `closed/<ID>`，再询问如何处理结果 |
| **4. 红方复审** | 红方会话 | `蓝方完成闭环了，去复审` | 核验上一轮修复与异议，审查增量及完整范围，提交 `rounds/02-review.md` |

> **审查级别**：发起送审时可指定 `demo`（仅 P0 阻塞，适合原型与小工具）、`standard`（默认，P0–P1 阻塞，适合日常功能）或 `strict`（P0–P2 阻塞，适合核心库、安全与数据迁移）；未指定默认按 `standard` 执行。开启下一场新审查且打算**互换红蓝角色**时，建议新开干净会话（或在口令开头明确声明“新任务，这次你是红方/蓝方”），避免上一场的上下文和角色记忆造成干扰。

结案后可在账本运行 `git show closed/<ID>:result.md` 查看提交 ID。用其中的 SHA 在**业务仓库**运行以下命令即可查看差异。首次送审就获批时，纯修复差异为空。

| 想查看的内容 | 命令 |
| --- | --- |
| 仅审查期间的修复 | `git diff <initial_head_sha> <reviewed_sha>` |
| 原始送审内容和全部修复 | `git diff <base_sha> <reviewed_sha>` |

账本只保存记录。你可以保留现状，也可以让蓝方导出补丁、整理提交（amend / squash），或把选定的改动应用到指定分支。

---

## 异常处理与人工介入

- **双方异议僵持**：蓝方可以对问题提出有据异议而不改代码；若红方连续两轮复审仍维持原判，会在审查结论中提示你介入拍板——你可直接指示红方放行，或指示蓝方按要求修改。
- **中途放弃审查**：对任一会话说 `放弃当前这场审查`，它会将进行中的审查原子归档为 `abandoned/<ID>` 分支，保留记录同时腾出开放审查槽位。
- **查阅历史记录**：账本的 `main` 分支始终保持初始干净状态，所有历史审查均保存在 `closed/<ID>`（已通过）和 `abandoned/<ID>`（已废弃）分支中：
  ```powershell
  git -C D:\workspace\my-app-ledger branch --list 'closed/*' 'abandoned/*'
  ```

---

## 仓库目录说明

```text
.
├── README.md               # 面向人类的模板说明与操作指南（本文件）
├── SKILL.md                # 面向 Agent 的红蓝对抗审查与交接完整规范
├── templates/              # 账本初始化与每轮交接复制使用的 Markdown 模板
│   ├── ledger-readme.md    # 新建账本仓库的实例说明模板（初始化时复制为账本 README.md）
│   ├── request.md          # 蓝方送审请求模板
│   ├── review.md           # 红方审查与复审模板
│   ├── closure.md          # 蓝方逐条闭环回应模板
│   └── result.md           # 获批范围与验证结果的结案模板
└── scripts/                # 账本初始化与原子交接辅助脚本
    ├── init-ledger.ps1     # Windows PowerShell 初始化脚本
    ├── init-ledger.sh      # macOS / Linux / Git Bash 初始化脚本
    ├── commit-handoff.ps1  # Windows PowerShell 原子交接提交脚本（随账本复制）
    └── commit-handoff.sh   # macOS / Linux / Git Bash 原子交接提交脚本（随账本复制）
```
