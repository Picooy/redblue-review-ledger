---
name: redblue-review-ledger
description: >-
  基于独立 Git 账本的红蓝代码审查。用于创建账本、送审业务仓库的单个提交、连续区间或离散提交、逐轮修复与复审，以及按获批 SHA 结案归档。
---

# 红蓝对抗代码审查与交接规范

红蓝两个独立会话通过同一个本地账本轮流交接。业务仓库保存待审提交和逐轮修复；账本仓库用独立分支 `open/<review_id>` 记录进行中的审查，每次交接提交一份 Markdown 记录，结案或废弃后以不可变分支 `closed/<review_id>` / `abandoned/<review_id>` 归档保存。

---

## 0. 初始化新账本仓库（当用户要求创建账本时执行）

用户未指定目录名时，默认在 `<业务仓库父目录>/<业务仓库名>-ledger` 创建。目标路径 `<LEDGER_DIR>` 严禁为符号链接、普通文件或非空目录。

1. **优先调用初始化脚本**（`<SKILL_DIR>` 为当前所读 `SKILL.md` 所在目录）：
   - Windows：
     ```powershell
     powershell -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>/scripts/init-ledger.ps1" "<LEDGER_DIR>"
     ```
   - macOS / Linux / Git Bash：
     ```bash
     bash "<SKILL_DIR>/scripts/init-ledger.sh" "<LEDGER_DIR>"
     ```
2. **无初始化脚本时的手动等价步骤**（如 `<SKILL_DIR>` 本身已是账本目录）：在空目录 `<LEDGER_DIR>` 初始化独立 Git 仓库（`main` 分支）并写入 12 位小写十六进制随机串 `git -C "<LEDGER_DIR>" config --local review.ledgerId "<id>"`；仅复制协议必需文件（`.gitattributes`、`SKILL.md`、`scripts/commit-handoff.*`、`templates/*`，并将 `templates/ledger-readme.md` 复制为 `README.md`），用 `git add -f` 强制暂存后完成首次提交。
3. **嵌套仓库检查**：若 `<LEDGER_DIR>` 位于业务 Git 仓库内部，运行 `git check-ignore -q "<LEDGER_DIR>"`；若未被忽略，提醒用户或按指示将其加入 `.gitignore` / `.git/info/exclude`。
4. **完成后就绪**：汇报 `<LEDGER_DIR>` 完整路径，并在当前会话记住该路径。

---

## 1. 核心约束与角色边界

1. **定位账本路径（`<LEDGER_DIR>`）**：以用户告知的路径或当前所读账本内 `SKILL.md` 所在目录为准；上下文未指明时先向用户确认，不要盲猜。
2. **角色单场固定、跨场可换**：
   - **蓝方（提交方）**：发起送审（`request.md`）、逐轮修复或提异议（`rounds/NN-closure.md`）、获批后结案归档（`result.md` → `closed/<review_id>`）并询问后续处置。
   - **红方（审查方）**：无编码历史包袱的独立对抗审查者，核对版本、独立验证、编号记录缺陷并在后续轮次复审与裁定异议（`rounds/NN-review.md`）。
   - 同一个 `<review_id>` 归档前严禁互换身份；不同审查任务间可自由互换。
3. **红方只读铁律**：
   - 红方在业务仓库中**严禁修改并提交业务代码**。
   - 临时复现脚本或测试数据优先放在业务仓库外部的系统临时目录；若确需在仓内临时新建或修改文件，验证结束后**仅按精确路径删除或 `git checkout -- <file>` 还原**，**严禁执行 `git clean -fd` 或 `git checkout -- .`**，最后确认 `git status --porcelain --untracked-files=all` 为空。

---

## 2. 每次行动前：只读定位与原子交接

**始终直接从 `<LEDGER_DIR>` 的已提交引用读取状态，严禁切换账本工作区 `HEAD`，严禁读取账本磁盘未提交草稿。**

1. **枚举活跃的开放审查**：
   ```bash
   git -C "<LEDGER_DIR>" for-each-ref --format='%(refname)' 'refs/heads/open/' 'refs/heads/closed/' 'refs/heads/abandoned/' 'refs/ledger/open/'
   ```
   - 去掉前缀即 `<review_id>`（兼容嵌套名称）。已存在 `closed/<id>` 或 `abandoned/<id>` 的视为已终结；未终结的 `refs/heads/open/<id>` 即活跃审查。
   - **旧版账本升级约束**：从旧版 `refs/ledger/open/` 协议升级时，须先更新账本 `main` 的 `SKILL.md`、`templates/ledger-readme.md` 与 `scripts/commit-handoff.*` 并确保红蓝双方使用同一版本后再发起或继续审查（`commit-handoff.*` 检测到账本 `main` 仍为旧协议入口时会自动中止）。若发现活跃 `refs/ledger/open/<id>`，先按旧协议结案/废弃，或经用户确认后一次性原子迁移到 `refs/heads/open/<id>`（确认 `open/<id>` 未被检出，仅存在旧引用时执行 `verify closed/abandoned` + `create refs/heads/open/<id> <new_sha>` + `delete refs/ledger/open/<id> <new_sha>`；若因混用旧版导致同 ID 同时存在旧尖端 `refs/heads/open/<id>`（`<old_sha>`）与更新的 `refs/ledger/open/<id>`（`<new_sha>`），先确认 `<old_sha>` 是 `<new_sha>` 的祖先，再将 `create` 换为 `update refs/heads/open/<id> <new_sha> <old_sha>` 合并收口），严禁同 ID 重复新建。
   - 存在多条活跃审查且用户未指定 `review_id` 时先询问；无活跃审查且为发起送审时转 3.1。
2. **锁定尖端并读取已提交快照**：
   ```bash
   git -C "<LEDGER_DIR>" rev-parse --verify "refs/heads/open/<review_id>^{commit}"      # 记作 <expected_tip_sha>
   git -C "<LEDGER_DIR>" diff-tree --no-commit-id --name-only -r "<expected_tip_sha>"   # 确认最新交接路径（勿按文件名猜测）
   git -C "<LEDGER_DIR>" show "<expected_tip_sha>:request.md"
   git -C "<LEDGER_DIR>" show "<expected_tip_sha>:<latest_handoff_path>"
   ```
3. **对照状态机确认下一步**：

   | 当前状态 | 应执行角色与动作 |
   | --- | --- |
   | 无活跃开放审查（发起送审） | **蓝方**：基于 `refs/heads/main` 创建 `open/<review_id>` 并提交 `request.md` |
   | `stage: request` | **红方**：第 1 轮审查，提交 `rounds/01-review.md` |
   | `stage: review` 且 `verdict: changes_requested` | **蓝方**：修复问题或提出异议，提交同轮 `rounds/NN-closure.md` |
   | `stage: closure` | **红方**：复审闭环与增量改动，提交下一轮 `rounds/(NN+1)-review.md` |
   | `stage: review` 且 `verdict: approved` | **蓝方**：核对范围、锁定保活引用、提交 `result.md` 并单事务归档到 `closed/<review_id>` |
   | `stage: result`（归档中断恢复） | **蓝方**：补完保活引用核对、单事务归档与临时 worktree 清理 |

   - 若本角色当前步骤已提交则直接汇报最新状态（幂等）；若当前应由另一方执行则停下说明。
4. **原子写入交接文件（统一调用交接脚本）**：
   通过 `git -C "<LEDGER_DIR>" show "<parent_tip_sha>:templates/<模板名>"` 读取模板，在账本目录外部的临时文件 `<TMP_FILE>` 写好内容后，**优先调用与当前所读 `SKILL.md` 同目录的 `<SKILL_DIR>/scripts/commit-handoff.*`**（避免升级全局 Skill 后误调旧账本内不兼容的旧版脚本；零安装直读账本内 `SKILL.md` 时 `<SKILL_DIR>` 即 `<LEDGER_DIR>`）：
   - Windows：
     ```powershell
     powershell -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>/scripts/commit-handoff.ps1" `
       -LedgerDir "<LEDGER_DIR>" -Mode "<create|update>" -ReviewId "<review_id>" `
       -ParentSha "<parent_tip_sha>" -HandoffPath "<handoff_path>" -InputFile "<TMP_FILE>" -Message "<commit_msg>"
     ```
   - macOS / Linux / Git Bash：
     ```bash
     bash "<SKILL_DIR>/scripts/commit-handoff.sh" \
       --ledger "<LEDGER_DIR>" --mode "<create|update>" --review-id "<review_id>" \
       --parent-sha "<parent_tip_sha>" --path "<handoff_path>" --file "<TMP_FILE>" --message "<commit_msg>"
     ```
   - **模式选择**：`create`（新建 `open/<review_id>`，`<parent_tip_sha>` 取 `refs/heads/main^{commit}`）；`update`（推进 `open/<review_id>`）。
   - 脚本写入前会自动校验 `open/<review_id>` 未被任何账本 worktree 检出（若人工切到该分支查看，切回 `main` 后重试），成功后自动删除 `<TMP_FILE>`；若因并发变更失败，保留 `<TMP_FILE>` 并回到本节第 1 步重查状态。

---

## 3. 各阶段标准操作流程（SOP）

YAML 中所有 SHA 均填业务仓库的完整提交 SHA（`git rev-parse --verify "<rev>^{commit}"` 输出，兼容 SHA-1 与 SHA-256）。

**审查级别与严重度标准**（在 `request.md` 的 `review_level` 声明并锁定整场审查，缺省默认 `standard`；中途不得变更级别，确需调整时请废弃当前审查并重新送审）：

| 级别（`review_level`） | 适用场景 | 阻塞门槛（命中才打回） |
| --- | --- | --- |
| `demo` | 原型、实验、小工具 | 仅 **P0** |
| `standard`（默认） | 日常功能开发 | **P0–P1** |
| `strict` | 核心库、安全、数据迁移、基础协议 | **P0–P2** |

- **严重度边界**：
  - **P0**：数据丢失、状态不可恢复损坏、安全漏洞，或核心主流程在典型正常输入下完全无法跑通 / 静默产出错误结果；
  - **P1**：典型正常输入可走通，但在声明场景内的常见输入变体或常规操作（如路径含空格、常见参数组合）下明确报错失败，且不损毁数据、可安全重试或规避；
  - **P2**：极端边界条件、特定并发时序或非常规环境才触发的问题；
  - **P3**：风格、命名或可选优化。
- **场景优先级与次轮收敛**：只有能在 `request.md` 声明的使用场景内触发、且不依赖已排除前提的缺陷才能作为阻塞项；凡超出声明场景或依赖已排除前提的发现，**不论级别（含 `strict`）一律标 `[非阻塞建议]` 且最高定为 P2**，不得打回（红方如认为遗漏重大风险，可在结论中提示用户确认是否废弃重提以调整范围或级别）。第 2 轮起，新阻塞项仅限本轮增量改动、修复引入的回归，或既有代码里新发现的 **P0**；旧代码新挖出的非 P0 一律标 `[非阻塞建议]`。

### 3.1 蓝方发起送审（`request.md`）

1. **准备工作区**：检查业务仓 `git status --porcelain --untracked-files=all`。当前干净且尖端恰好是待审版本（或在用户自建的干净 worktree 中）时直接复用；若主仓库正并行处理其他任务或审历史提交，在同级目录执行 `git worktree add -b <临时审查分支> <同级临时目录> <起点>` 隔离，并在 `request.md` 注明是复用还是新建临时 worktree / 分支。
2. **锁定固定 `base_sha` 与首次 `head_sha`**（基线排除在审查范围外，全程固定）：

   | 用户选择 | 基线与首次送审版本 |
   | --- | --- |
   | 单个普通提交 C | `base_sha` 取 C 的父提交，`head_sha` 取 C。 |
   | 连续提交 F 到 L（含两端） | `base_sha` 取 F 的父提交，`head_sha` 取 L；若给出 `B..H` 直接取 B、H，并用 `git rev-list <base_sha>..<head_sha>` 核对范围。 |
   | 离散提交 | 从约定基线（通常为首个所选提交的父提交）新建审查分支，按依赖顺序逐个 cherry-pick，以重放后尖端为 `head_sha`，正文逐项列出原 SHA → 重放 SHA；遇冲突或缺失依赖先明确处理方式。 |

   仅给分支名时以 merge-base 定起点；直接取两端会夹带旁支提交时改按离散重放；单审合并提交按选定父提交核对净变更（可用 `git cherry-pick -m <父序号>`）；从根提交起审可在独立 worktree 用空提交基线重放。校验 `base_sha != head_sha` 且 `git merge-base --is-ancestor <base_sha> <head_sha>`，并在 `head_sha` 运行构建与相关测试。
3. **确定唯一 `<review_id>`**：核查账本所有 `refs/heads/{open,closed,abandoned}/`、`refs/ledger/open/` 及业务仓 `refs/reviews/<ledger_id>/`，避免重名或路径前缀冲突；未指定时按 `001`、`002`（或 `<简短主题>-001`）递增。
4. **原子提交 `request.md`**：基于 `refs/heads/main:templates/request.md` 填妥内容（明确 `review_level` 及“使用场景与不考虑的情况”，用户未指定级别时默认 `standard`），按 2.4 以 `create` 模式提交（路径 `request.md`，消息 `"request(<review_id>): submit for review"`）。

### 3.2 红方对抗审查与复审（`rounds/NN-review.md`）

1. **核对版本与隔离验证**：
   - 从 `<expected_tip_sha>:request.md`（及前序轮次）读取业务仓库、原始选择和固定 `base_sha`。第 1 轮审请求的 `head_sha`，后续轮次审最新闭环的 `head_sha`。
   - 检查工作区干净度：已在用户干净 worktree 或本场前序轮次自建的红方临时 worktree 中时直接 `git switch --detach <head_sha>`；当前工作区干净且 `HEAD == <head_sha>` 可原地验证；否则在同级目录 `git worktree add --detach <同级临时目录> <head_sha>` 隔离验证并在 `review.md` 记录该路径。若当前克隆缺少对象，先从请求指定的业务仓库获取。
   - **硬校验**：以 `request.md` 的 `base_sha` 与 `review_level`（缺省 `standard`）为准，确认 `base_sha` 为 `<head_sha>` 严格祖先；首轮对照原始选择与实际区间（重放提交逐项核对）；复审核对最新闭环的 `base_sha` 与请求一致、`responds_to` 与 `previous_head_sha` 指向上一轮红方审查及其 `reviewed_sha`（且该上一轮红方审查的 `review_level` 与请求一致，闭环不要求填写 `review_level`），并确认 `previous_head_sha` 为 `<head_sha>` 祖先。范围或交接不符按 P0 阻塞项要求蓝方更正。
2. **对抗审查与独立验证**：
   - **第 1 轮**：结合 `request.md` 的 `review_level` 与使用场景，审查 `git log <base_sha>..<head_sha>`、`git diff <base_sha>..<head_sha>` 及完整源文件的上下游调用链。
   - **第 N 轮（`N >= 2`）**：逐条核验上一轮未结 `R-xxx` 的修复与异议，审查本轮增量 `git diff <previous_head_sha>..<head_sha>`，并复核全量 `git diff <base_sha> <head_sha>`（遵守第 3 节次轮收敛规则）。
   - **攻击维度**：逻辑错误、边界条件与空值/异常处理、状态一致性与并发竞态、接口兼容性与回归、安全漏洞、关键路径测试缺失（按声明场景与级别聚焦，不为超出前提的极端假设强行打回）。
   - **独立验证**：在 `<head_sha>` 工作区亲自运行测试、构建或最小复现（遵守 1.3 红方只读铁律）。
3. **编号、定级与准出（`verdict`）**：
   - 缺陷按跨轮次固定递增编号 `R-001`、`R-002`……不重用旧号；每条新发现须标明级别（`P0`–`P3`）并写明**文件与行号、触发条件/输入、实际影响**，拒绝臆测。
   - 复审旧条目时在编号后标注 `[已解决]`、`[接受异议]` 或 `[未解决]`（附原因）；同一异议连续两轮僵持时，在结论中提示交由人类用户裁决。
   - 低于本场 `review_level` 阻塞门槛的发现一律标注 `[非阻塞建议]`，不影响 `verdict`。存在命中当前门槛的未解决阻塞项或必要验证缺失时填 `changes_requested`；范围已验证且命中门槛的阻塞项全部闭环时填 `approved`。
4. **原子提交 `rounds/NN-review.md`**：基于模板填写 `review_level`、`reviewed_sha`（实际审查的完整 SHA）及审查正文，按 2.4 以 `update` 模式提交（路径 `rounds/NN-review.md`，消息 `"review(<review_id>): round NN (<verdict>)"`）。

### 3.3 蓝方闭环回应（`rounds/NN-closure.md`）

1. 在请求或最近闭环指定的修复分支/worktree 从上一轮 `reviewed_sha` 追加修复提交（中断恢复时核对并复用已有提交；若分支已夹带无关提交或改写历史，从上一轮 `reviewed_sha` 另开修复分支并在正文注明）。保留逐轮提交，amend / squash / rebase 留待结案后处理。
2. 逐条回应最新 `rounds/NN-review.md` 中所有未结的 `R-xxx`：
   - **`[已修复]`**：修改代码、补充测试并验证通过后提交，记录修复提交的完整 SHA 与改动说明（修复力度匹配 `review_level`，如 `demo` 下 P0 优先最小修复或文档声明限制，避免过度防御）。
   - **`[有异议]`**：认为问题不成立、定级过高或超出声明场景时，给出具体代码证据、设计约束或测试结果；本轮全为异议且无代码改动时 `head_sha` 保持与 `previous_head_sha` 相同。
   - **`[按级别不修]`**：仅用于回应 `[非阻塞建议]`（红方不得以此打回）。
3. YAML 头部：`previous_head_sha` 填本轮所回应 `review.md` 的 `reviewed_sha`，`head_sha` 填最新完整 SHA，`base_sha` 始终沿用请求基线。
4. 按 2.4 以 `update` 模式提交 `rounds/NN-closure.md`（消息 `"closure(<review_id>): round NN"`）。

### 3.4 蓝方结案与归档（`result.md` → `closed/<review_id>`）

1. **终态核查与获批范围核对**：
   - 若 `refs/heads/abandoned/<review_id>` 已存在，立即停下报告终态冲突；若 `refs/heads/closed/<review_id>` 已存在且 `result.md` 有效，视为归档已完成，核对保活引用后直接进入第 4 步。
   - 核对批准记录 `verdict: approved`、`base_sha` 与 `review_level`（缺省 `standard`）均与请求一致、`reviewed_sha` 等于送审该轮的 `head_sha`，且业务仓中 `base_sha` → `initial_head_sha` → `reviewed_sha` 存在并满足祖先顺序。始终按记录中的获批 SHA 结案。
2. **在业务仓库锁定保活引用**：
   - 读取账本 `review.ledgerId`（旧账本缺失时生成 12 位小写十六进制随机串持久化到本地配置），保活引用记为 `<archive_ref> = refs/reviews/<ledger_id>/<review_id>`。
   - 若 `<archive_ref>` 尚不存在，用 `git -C "<REPO_DIR>" update-ref --stdin` 执行仅创建事务 `create <archive_ref> <reviewed_sha>`（输入为无 BOM UTF-8 LF，兼容 SHA-1 / SHA-256）；若已存在且指向 `<reviewed_sha>` 视为幂等重试通过；若指向不同 SHA，**严禁覆盖**，停下报告冲突。
3. **提交 `result.md` 并单事务归档到 `closed/<review_id>`**：
   - 若尚未提交 `result.md`，填妥模板（若 `initial_head_sha` 与 `reviewed_sha` 无差异注明“无修复差异”）并按 2.4 以 `update` 模式提交到 `open/<review_id>`（路径 `result.md`，消息 `"result(<review_id>): record approved revision"`），记新提交为 `<result_commit_sha>`。
   - 归档前运行 `git -C "<LEDGER_DIR>" worktree list --porcelain` 确认 `refs/heads/open/<review_id>` 未被任何账本 worktree 检出（若正检出，先切回 `main` 或提示用户处理），随后在单次 `git -C "<LEDGER_DIR>" update-ref --stdin` 事务中互斥校验并归档：
     ```text
     verify refs/heads/abandoned/<review_id>
     create refs/heads/closed/<review_id> <result_commit_sha>
     delete refs/heads/open/<review_id> <result_commit_sha>
     ```
4. **临时 worktree 与临时分支清理原则**：
   - **严禁触碰用户原有仓库目录与用户自建 worktree**；本场创建的业务 `<临时审查分支>` 默认保留，由用户在处置完获批结果后自行清理。
   - 仅在确认是本场新建的临时 worktree、执行 `git -C "<临时目录>" status --porcelain --untracked-files=all --ignored` 输出完全为空（同时排除未提交改动、未跟踪文件与 `.env` 等被忽略文件），且其 `HEAD` 提交已被 `<archive_ref>` 或其他持久引用覆盖时，才执行不带 `--force` 的 `git -C "<REPO_DIR>" worktree remove "<临时目录>"`；凡输出非空或拿不准的情况一律保留并提示用户处理。

### 3.5 归档后的处置

向用户汇报获批 SHA、保活引用 `<archive_ref>` 以及保留的临时审查分支或未自动清理的临时 worktree（如有），询问要保留现状、导出补丁、整理提交（amend / squash），还是应用到指定分支（merge / cherry-pick / apply），等用户确认后再执行。

| 用户要的内容 | 业务仓库差异命令（导出补丁时追加 `--binary --output=<路径>`） |
| --- | --- |
| 仅审查产生的修复 | `git diff <initial_head_sha> <reviewed_sha>` |
| 原始改动与全部修复 | `git diff <base_sha> <reviewed_sha>` |

获批提交已由 `<archive_ref>` 保活，整理历史或清理临时分支后仍可随时按记录查看与导出差异。合入目标分支前用 `git rev-list <目标分支>..<reviewed_sha>` 核对将带入的提交；若需解决冲突或改变内容，向用户说明并重新验证，原批准仅对应当时的 SHA。

---

## 4. 中止与废弃审查

若用户明确要求放弃当前仍开放的审查：

1. **终态核查与单事务废弃归档**：
   - 若 `refs/heads/closed/<review_id>` 已存在，报告终态冲突并停止；若 `refs/heads/abandoned/<review_id>` 已存在，直接进入第 2 步。
   - 按第 2 节锁定当前活跃尖端 `<expected_tip_sha>`，运行 `git -C "<LEDGER_DIR>" worktree list --porcelain` 确认 `refs/heads/open/<review_id>` 未被任何账本 worktree 检出（若正检出，先切回 `main` 或提示用户处理），随后在单次 `git -C "<LEDGER_DIR>" update-ref --stdin` 事务中归档：
     ```text
     verify refs/heads/closed/<review_id>
     create refs/heads/abandoned/<review_id> <expected_tip_sha>
     delete refs/heads/open/<review_id> <expected_tip_sha>
     ```
2. **临时资源清理**：严格沿用 **3.4 第 4 步**原则——保留业务仓临时审查分支与用户原有目录；本场新建的临时 worktree 仅在 `git -C "<临时目录>" status --porcelain --untracked-files=all --ignored` 输出完全为空且无未保存独有提交时，才用不带 `--force` 的 `git worktree remove` 移除，否则保留并提示用户手动处理。
