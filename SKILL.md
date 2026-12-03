---
name: red-blue-review
description: >-
  基于独立 Git 账本的红蓝代码审查。用于创建账本、送审业务仓库的单个提交、连续区间或离散提交、逐轮修复与复审，以及按获批 SHA 结案归档。
---

# 红蓝对抗代码审查与交接规范

红蓝两个独立会话通过同一个本地账本轮流交接。业务仓库保存待审提交和逐轮修复。每场审查占用一条账本分支，每次交接新增一份 Markdown 记录和一个账本提交。结案记录中的业务提交 SHA 可用于日后查看或导出差异。

---

## 0. 初始化新账本仓库（当用户要求创建账本时执行）

当用户要求在某个路径（或“业务仓库同级目录”等位置；若未指定文件夹名，默认取 `<业务仓库父目录>/<业务仓库名>-ledger`）创建新的审查账本仓库时：

1. **安全检查**：目标路径 `<LEDGER_DIR>` 必须尚不存在或为空目录；严禁覆盖任何已有非空目录。
2. **创建干净账本（剥离模板自身 Git 历史）**：
   设 `<SKILL_DIR>` 为当前所读取 `SKILL.md` 所在的目录：
   - **优先调用初始化脚本**（若 `<SKILL_DIR>/scripts/` 存在）：
     - Windows：
       ```powershell
       powershell -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>/scripts/init-ledger.ps1" "<LEDGER_DIR>"
       ```
     - macOS / Linux / Git Bash：
       ```bash
       bash "<SKILL_DIR>/scripts/init-ledger.sh" "<LEDGER_DIR>"
       ```
   - **无脚本时的等价手动流程**（例如 `<SKILL_DIR>` 本身已是另一个账本目录）：
     1. 创建空目录 `<LEDGER_DIR>`，仅复制 `.gitattributes`（如有）、`SKILL.md` 和 `templates/`，并将 `templates/ledger-readme.md`（如有）复制为新账本的 `README.md`。
     2. 在 `<LEDGER_DIR>` 执行 `git init -b main`（若全局未配置 Git `user.name` / `user.email`，在该账本仓本地配置兜底值）；
     3. 执行 `git -C "<LEDGER_DIR>" add .` 与 `git -C "<LEDGER_DIR>" commit -m "Initialize review ledger"`，确保 `main` 分支具备初始提交。
3. **嵌套仓库防护**：若 `<LEDGER_DIR>` 位于当前业务 Git 仓库工作区内部，检查其是否已被忽略（`git check-ignore -q "<LEDGER_DIR>"`）；若未被忽略，提醒用户或按用户指示将其加入业务仓库的 `.gitignore` / `.git/info/exclude`。
4. **完成后就绪**：向用户汇报新建账本的完整路径 `<LEDGER_DIR>`，并在当前会话直接记住该路径供后续步骤使用。

---

## 1. 核心约束与角色边界

1. **定位账本路径（`<LEDGER_DIR>`）**：
   - 若用户已在对话中告知账本路径，或直接让你读取了某个已初始化账本目录下的 `SKILL.md`，以该目录作为 `<LEDGER_DIR>`。
   - 若通过全局/项目技能自动激活且上下文未指明 `<LEDGER_DIR>`，先向用户确认账本仓库路径，不要盲猜。
2. **单次固定、跨场可换**：
   - **蓝方（提交方）**负责发起送审（`request.md`）、修复或提出有据异议（`rounds/NN-closure.md`），获批后提交 `result.md` 并归档到 `closed/<review_id>`，再询问用户如何处理获批结果。
   - **红方（审查方）**：无编码历史包袱的独立对抗审查者。负责核对待审版本、质疑与验证改动、编号记录缺陷（`rounds/NN-review.md`），并在后续轮次复审修复效果与裁定异议。
   - 在同一个 `<review_id>` 归档前，红蓝身份严禁互换；不同审查任务之间可按用户指令互换角色。
3. **红方只读铁律**：
   - 红方在业务项目仓库中**严禁修改并提交业务代码**。
   - 红方编写临时复现脚本或测试数据时，**优先放在业务仓库外部的系统临时目录**；若因测试框架限制确需在业务仓库内临时新建或修改文件，必须记录精确文件路径，验证结束后**仅按具体路径精确删除新建文件、按具体路径还原被改动的已跟踪文件**（`git checkout -- <file>`），**严禁执行 `git clean -fd` 或 `git checkout -- .` 等全仓无差别清理命令**（防止误删未列入 `.gitignore` 的本地文件），最后确认 `git status --porcelain` 恢复为空。

---

## 2. 每次行动前：定位状态与幂等检查

收到指令后，**必须先在 `<LEDGER_DIR>` 查明当前分支与最新提交**，切勿直接盲读目录残留文件：

1. **查看开放中的审查分支**：
   ```bash
   git -C "<LEDGER_DIR>" for-each-ref --format='%(refname:short)' 'refs/heads/open/*'
   ```
   - 若查出多条且用户未指定 `review_id`，先询问用户。若没有开放分支，发起送审时转到 3.1。重试结案时读取对应 `closed/<review_id>` 的已有记录。
2. **切换到该开放分支**（防止账本当前停在 `main` 或其他分支）：
   ```bash
   git -C "<LEDGER_DIR>" switch "open/<review_id>"
   ```
3. **获取分支 tip 提交写入的最新交接文件**：
   ```bash
   git -C "<LEDGER_DIR>" show --name-only --pretty="" HEAD
   ```
   > **注意**：严禁按 `rounds/` 目录下的文件名字典序判断最新文件（`01-closure.md` 的字母序排在 `01-review.md` 之前，直接列目录取末尾会误判）。
4. **对照状态机确认下一步**：
   先读分支根目录的 `request.md`，再读 tip 最新交接文件的 YAML 头部：

   | 当前状态 | 应执行角色与动作 |
   | --- | --- |
   | 无 `open/*` 分支（且指令为发起送审） | **蓝方**：创建 `open/<review_id>`，填写并提交 `request.md` |
   | `stage: request` | **红方**：执行第 1 轮审查，提交 `rounds/01-review.md` |
   | `stage: review` 且 `verdict: changes_requested` | **蓝方**：修复问题或提出异议，提交同轮 `rounds/NN-closure.md` |
   | `stage: closure` | **红方**：复审闭环与新增改动，提交下一轮 `rounds/(NN+1)-review.md` |
   | `stage: review` 且 `verdict: approved` | **蓝方**：核对获批范围，提交 `result.md` 并完成分支归档，向用户询问后续处置 |
   | `stage: result`（归档中断恢复） | **蓝方**：补完分支重命名归档，向用户询问后续处置 |

   - **幂等保护**：若检查发现本角色当前步骤已经提交完成，直接向用户汇报最新状态，不要重复提交。
   - **角色校验**：若当前账本状态应由另一方执行（例如停留在 `stage: request` 却收到“蓝方闭环”指令），停下并向用户说明当前所处阶段。
   - 旧版审查沿用创建该审查时账本分支中的规范和模板，历史 `merged.md` 仍可查阅。

---

## 3. 各阶段标准操作流程（SOP）

所有 YAML 中的 SHA 字段均填写**业务仓库的完整提交 SHA**（`git rev-parse --verify "<rev>^{commit}"` 的输出）。

### 3.1 蓝方发起送审（`request.md`）

1. 在业务仓库将用户选择的提交解析成完整 SHA。用干净的业务分支承载本场修复：当前工作区空闲、干净且分支尖端恰好是待审版本时可原地审查；若当前已在用户自建的干净 worktree 中，直接在其中切换分支复用（归档时保留该目录）；若主仓库正在并行开展其他工作或审历史提交，在业务仓库同级目录执行 `git worktree add -b <临时审查分支> <同级临时目录> <起点>`，在新建目录操作以保持主仓库不受影响，并在 `request.md` 记录该临时 worktree 路径与临时分支名（供归档时自动清除）。
2. 按下表确定固定的 `base_sha` 和首次送审的 `head_sha`。基线本身排除在审查范围外。

   | 用户选择 | 基线与首次送审版本 |
   | --- | --- |
   | 单个普通提交 C | 取 C 的父提交为基线，C 为首次送审版本。 |
   | 连续提交，从 F 到 L（两端都包含） | 取 F 的父提交为基线，L 为首次送审版本。若用户给的是 Git 区间 `B..H`，直接使用 B、H。用 `git rev-list <base_sha>..<head_sha>` 核对范围。 |
   | 离散提交 | 从约定基线（通常是首个所选提交的父提交）新建审查分支，按依赖顺序逐个 cherry-pick 所选提交，以重放后的尖端为首次送审版本。请求正文逐项记录原 SHA → 重放 SHA。遇到冲突或缺少依赖，先明确处理方式再送审。 |

   只给出分支名时，用约定的比较分支与该分支的 merge-base 确定起点。直接取两端会夹带其他提交（包括合并带入的旁支）时，按离散方式准备。单独审合并提交时按选定父提交核对净变更，可用 `git cherry-pick -m <父序号> <提交>` 重放。选择从根提交开始时，可在独立 worktree 新建孤立审查分支，以空提交为基线，再重放所选改动。

   确认 `base_sha != head_sha` 且 `git merge-base --is-ancestor <base_sha> <head_sha>` 成功，在首次送审版本运行构建与相关测试（新建 worktree 若缺少未跟踪的本地依赖或虚拟环境，先复用已有环境或完成依赖初始化后再验证）。把业务仓库、原始选择及修复分支/worktree 位置写入请求，整个审查期间保留这两个初始 SHA。
3. 在 `<LEDGER_DIR>` 生成唯一的 `<review_id>`：
   - 同时检查开放与归档分支，避免归档时重名冲突：
     ```bash
     git -C "<LEDGER_DIR>" for-each-ref --format='%(refname:short)' 'refs/heads/open/*' 'refs/heads/closed/*' 'refs/heads/abandoned/*'
     ```
   - 若用户未指定 ID，按 `001`、`002`（或 `<简短主题>-001`）递增命名。
4. 从账本仓库的 `main` 创建开放分支，复制 [templates/request.md](./templates/request.md) 到账本根目录的 `request.md`，填妥后提交：
   ```bash
   git -C "<LEDGER_DIR>" switch -c "open/<review_id>" main
   # 复制 templates/request.md -> request.md 并填写完整内容
   git -C "<LEDGER_DIR>" add request.md
   git -C "<LEDGER_DIR>" commit -m "request(<review_id>): submit for review"
   ```

### 3.2 红方对抗审查与复审（`rounds/NN-review.md`）

1. **在业务项目仓库核对版本与基线范围（必做硬校验）**：
   - 从 `request.md` 读取业务仓库、原始选择和固定基线。第 1 轮审请求的 `head_sha`，后续轮次审最新闭环的 `head_sha`。
   - 检查 `git status --porcelain`：若当前已在用户自建的干净 worktree 或本场前序轮次已建好的红方临时 worktree 中，直接 `git switch --detach <head_sha>` 检出复用；若当前工作区干净且 `HEAD` 恰好等于待审 SHA，可直接原地验证；否则在业务仓库同级目录执行 `git worktree add --detach <同级临时目录> <head_sha>` 隔离验证（新建 worktree 若缺少未跟踪的运行依赖，先复用已有环境或初始化依赖再跑验证；在 `review.md` 记录该新建临时目录路径，同场后续轮次继续复用，待归档时统一清除）。如果当前克隆缺少对象，从请求指定的业务仓库获取后再核对。
   - 核对请求基线与本轮 `base_sha` 一致，且为待审版本的严格祖先。首次审查对照原始选择与实际提交区间，重放过的提交逐项核对改动。复审时核对闭环的 `responds_to`、`previous_head_sha` 指向上一轮审查及其 `reviewed_sha`，并验证 `git merge-base --is-ancestor <previous_head_sha> <head_sha>` 成功。范围或交接不符，记录阻塞项并要求蓝方更正。
2. **执行对抗式审查与验证**：
   - **第 1 轮**：完整审查 `git log <base_sha>..<head_sha>` 与 `git diff <base_sha>..<head_sha>`，并结合对应版本的完整源文件核查上下游调用链。
   - **第 N 轮（`N >= 2`）**：
     1. 对照上一轮 `review` 与 `closure`，逐条核验每个未结 `R-xxx` 的修复是否真正闭环、有无引入回归，或评估蓝方的异议依据是否成立；
     2. 审查本轮增量改动 `git diff <previous_head_sha>..<head_sha>`；
     3. 复核完整待审范围 `git diff <base_sha> <head_sha>`。
   - **重点攻击维度**：逻辑错误、边界条件与异常/空值处理、状态一致性与并发竞态、接口兼容性与回归风险、安全漏洞、关键路径测试缺失。
   - **独立验证**：在 `<head_sha>` 对应工作区亲自运行相关测试、构建或最小复现验证（临时文件优先放在外部临时目录；若在仓内产生临时文件或改动，仅按具体路径精确清理还原，严禁执行全仓 `git clean`）。
3. **编号规则与准出标准（`verdict`）**：
   - 每条阻塞或需回应的问题使用跨轮次固定的递增编号：`R-001`、`R-002`……后续轮次新发现继续顺延编号，不重用旧号。
   - 每条新发现必须包含：**具体文件与行号、触发条件/输入、实际影响**，拒绝无代码依据的臆测。
   - 复审历史条目时，在编号后明确标注裁定：`[已解决]`、`[接受异议]` 或 `[未解决]`（附上未通过原因）。若同一异议连续两轮僵持不下，在结论中提示交由人类用户裁决。
   - **准出判定**：
     - 存在任何未解决的功能缺陷、安全/稳定性隐患、契约破坏或必要验证缺失时，`verdict` 填 `changes_requested`。
     - 约定范围已验证且所有阻塞问题均已闭环时，`verdict` 填 `approved`。批准对应本轮的 `base_sha` 和 `reviewed_sha`。纯主观风格偏好或可选优化请单独标注 `[非阻塞建议]`。
4. 在 `<LEDGER_DIR>` 的 `open/<review_id>` 分支下，从 [templates/review.md](./templates/review.md) 复制创建 `rounds/NN-review.md`（两位轮次号如 `01`、`02`），将 `reviewed_sha` 填为实际审查的完整 `head_sha` 并提交：
   ```bash
   git -C "<LEDGER_DIR>" add "rounds/NN-review.md"
   git -C "<LEDGER_DIR>" commit -m "review(<review_id>): round NN (<verdict>)"
   ```

### 3.3 蓝方闭环回应（`rounds/NN-closure.md`）

1. 在请求或最近闭环指定的修复分支或 worktree 从上一轮 `reviewed_sha` 追加修复提交。中断后若已有修复提交，核对增量并复用。若分支已夹带无关提交或改写了历史，从上一轮已审 SHA 另开修复分支，在闭环正文记录位置。保留固定基线与各轮提交，amend、squash 或 rebase 留待结案后处理。
2. 逐条回应最新 `rounds/NN-review.md` 中所有未结的 `R-xxx`：
   - **`[已修复]`**：修改代码、补充测试并验证通过后提交到业务仓库，记录修复提交的完整 SHA 与改动说明。
   - **`[有异议]`**：若认为原逻辑正确或问题不成立，给出具体代码证据、设计约束或测试结果。若本轮全部为异议且无任何代码改动，`head_sha` 保持与 `previous_head_sha` 相同。
3. 填写 YAML 头部 SHA：
   - `previous_head_sha`：填入本轮所回应那份 `review.md` 的 `reviewed_sha`。
   - `head_sha`：本轮修复后的完整 SHA，或仅有异议时沿用 `previous_head_sha`。
   - `base_sha`：始终沿用 `request.md` 的基线。
4. 在 `<LEDGER_DIR>` 的 `open/<review_id>` 分支下，从 [templates/closure.md](./templates/closure.md) 复制创建同轮编号的 `rounds/NN-closure.md` 并提交：
   ```bash
   git -C "<LEDGER_DIR>" add "rounds/NN-closure.md"
   git -C "<LEDGER_DIR>" commit -m "closure(<review_id>): round NN"
   ```

### 3.4 蓝方结案与归档（`result.md` → `closed/<review_id>`）

1. 读取最新红方交接，确认 `verdict: approved`。核对其 `base_sha` 与请求一致，`reviewed_sha` 等于送给该轮红方的 `head_sha`（首轮来自请求，复审来自对应闭环）。在业务仓库确认请求的基线、初始提交、获批提交均存在，且按此顺序满足祖先关系。初始与获批 SHA 可以相等。以记录中的 SHA 结案，即使业务分支随后向前推进，也只归档获批版本。
2. 复制 [templates/result.md](./templates/result.md) 到开放分支根目录。填写批准记录路径、固定的 `base_sha`、请求的 `head_sha`（记作 `initial_head_sha`）及红方的 `reviewed_sha`。若 `git diff --quiet <initial_head_sha> <reviewed_sha>` 返回 0，注明“无修复差异”。账本仅存记录，归档过程无需生成补丁文件。
3. 锁定获批提交引用、完成账本分支归档，并清除本场审查生成的临时 worktree：
   - 在主业务仓库写入隐藏引用 `git -C "<REPO_DIR>" update-ref "refs/reviews/<review_id>" "<reviewed_sha>"`（永久保住基线、初始与获批提交对象不被 `git gc` 回收，且不污染 `git branch` 列表）。
   - 提交 `result.md`，切回账本 `main` 并将开放分支重命名为 `closed/<review_id>`：
     ```bash
     git -C "<LEDGER_DIR>" add result.md
     git -C "<LEDGER_DIR>" commit -m "result(<review_id>): record approved revision"
     git -C "<LEDGER_DIR>" switch main
     git -C "<LEDGER_DIR>" branch -m "open/<review_id>" "closed/<review_id>"
     ```
   - 对照本场交接记录，将**审查期间由蓝方或红方自动新建的临时 worktree**（及临时审查分支）清理干净：先确认临时目录 `git status --porcelain` 为空（防止误丢未提交代码），再执行 `git -C "<REPO_DIR>" worktree remove --force "<临时目录>"`（兼容清理目录内已忽略的构建缓存或依赖目录）及 `git -C "<REPO_DIR>" branch -D "<临时审查分支>"`。**用户原有的仓库目录及用户自建的 worktree 严禁清除。**
   - 若在结果提交后中断，核对已有记录，只补做剩余的归档与临时资源清理步骤。

### 3.5 归档后的处置

告知用户获批 SHA，并询问要保留现状、导出补丁、整理提交（amend / squash），还是应用到指定分支（merge / cherry-pick / apply）。等用户选定方式、范围和必要的目标后执行。首轮直接获批也按此流程处理。

| 用户要的内容 | 在业务仓库查看差异 |
| --- | --- |
| 仅含审查产生的修复 | `git diff <initial_head_sha> <reviewed_sha>` |
| 含原始送审改动与修复 | `git diff <base_sha> <reviewed_sha>` |

需要导出时，在相应命令中加上 `--binary --output=<用户选定的路径>`。获批提交已由归档阶段写入的 `refs/reviews/<review_id>` 隐藏引用保存在业务仓库中，即便临时审查分支已清除或原分支整理了历史（amend / squash），仍可随时按记录读取与导出差异。

合入指定分支前，用 `git rev-list <目标分支>..<reviewed_sha>` 核对将带入的提交。若包含选定范围之外的提交，改用用户同意的方式应用所选差异。若需解决冲突或改变内容，向用户说明差异并验证新结果，原批准记录仅对应当时的 SHA。

---

## 4. 中止与废弃审查

若用户明确要求放弃当前仍开放的审查，在 `<LEDGER_DIR>` 切回 `main` 后将开放分支重命名为 `abandoned/<review_id>`，保留已发生的交接记录；同时对照本场记录清除**审查期间自动生成的临时 worktree 与临时审查分支**（确认 `git status --porcelain` 为空后执行 `git -C "<REPO_DIR>" worktree remove --force "<临时目录>"`），保留用户自建的目录与 worktree 不动：

```bash
git -C "<LEDGER_DIR>" switch main
git -C "<LEDGER_DIR>" branch -m "open/<review_id>" "abandoned/<review_id>"
```
