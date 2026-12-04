---
name: red-blue-review
description: >-
  基于独立 Git 账本的红蓝代码审查。用于创建账本、送审业务仓库的单个提交、连续区间或离散提交、逐轮修复与复审，以及按获批 SHA 结案归档。
---

# 红蓝对抗代码审查与交接规范

红蓝两个独立会话通过同一个本地账本轮流交接。业务仓库保存待审提交和逐轮修复。每场进行中的审查占用一条独立的账本专用引用 `refs/ledger/open/<review_id>`，每次交接新增一份 Markdown 记录和一个账本提交，结案或废弃后以不可变分支 `closed/<review_id>` / `abandoned/<review_id>` 归档保存。结案记录中的业务提交 SHA 可用于日后查看或导出差异。

---

## 0. 初始化新账本仓库（当用户要求创建账本时执行）

当用户要求在某个路径（或“业务仓库同级目录”等位置；若未指定文件夹名，默认取 `<业务仓库父目录>/<业务仓库名>-ledger`）创建新的审查账本仓库时：

1. **安全与源协议预检**：
   - 预检模板源目录中协议固定的必需源文件全部存在（缺一即中止）：`.gitattributes`、`SKILL.md`、`templates/closure.md`、`templates/ledger-readme.md`、`templates/request.md`、`templates/result.md`、`templates/review.md`。
   - 目标路径 `<LEDGER_DIR>` 严禁为符号链接（或重解析点）或普通文件。
   - 若 `<LEDGER_DIR>` 已存在，必须显式枚举目录内容并确认枚举命令本身执行成功且结果为空（**严禁吞掉列目录权限错误将枚举失败误判为空目录**）；严禁覆盖任何已有非空目录。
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
     1. 清理当前进程中可能残留的 `GIT_DIR`、`GIT_WORK_TREE`、`GIT_INDEX_FILE`、`GIT_COMMON_DIR` 等环境变量后，确保空目录 `<LEDGER_DIR>` 就绪，**先初始化独立 Git 仓库并校验顶层边界，再复制协议文件**：
        - 执行 `git -C "<LEDGER_DIR>" init -b main`；若旧版 Git 不支持 `-b`，依次执行 `git -C "<LEDGER_DIR>" init` 与 `git -C "<LEDGER_DIR>" symbolic-ref HEAD refs/heads/main`。**任一步返回非 0 必须立即中止**，严禁继续执行后续写操作。
        - 硬校验 `<LEDGER_DIR>/.git/HEAD` 常规文件存在、`git -C "<LEDGER_DIR>" rev-parse --git-dir` 输出为 `.git`，且 `git -C "<LEDGER_DIR>" rev-parse --show-toplevel` 解析出的规范绝对路径与 `<LEDGER_DIR>` 完全一致（防止 `git init` 失败时穿透污染外层业务仓库）。
     2. 若未配置 Git 身份，在该账本仓本地配置兜底 `user.name` / `user.email`；同时生成 12 位小写十六进制随机串写入账本本地配置：
        ```bash
        git -C "<LEDGER_DIR>" config --local review.ledgerId "<12位小写十六进制随机串>"
        ```
     3. 新建 `<LEDGER_DIR>/templates`，**仅逐个复制协议规定的固定文件**（严禁整目录盲目复制 `templates/`，避免夹带源目录中的本地备份或编辑草稿）：复制 `.gitattributes`、`SKILL.md` 及 `templates/` 下的 `closure.md`、`ledger-readme.md`、`request.md`、`result.md`、`review.md`，并将 `templates/ledger-readme.md` 复制为 `<LEDGER_DIR>/README.md`。
     4. 按协议独立定义的**固定 8 项路径**执行 `git add -f --` 强制暂存（绕过全局 `core.excludesFile` 忽略规则）并提交，随后用 `ls-tree` 校验初始提交文件集合与该固定 8 项协议清单完全一致：
        ```bash
        git -C "<LEDGER_DIR>" add -f -- .gitattributes README.md SKILL.md templates/closure.md templates/ledger-readme.md templates/request.md templates/result.md templates/review.md
        git -C "<LEDGER_DIR>" commit -m "Initialize review ledger"
        git -C "<LEDGER_DIR>" ls-tree -r --name-only HEAD
        ```
        若 `ls-tree` 输出缺少任一必需协议文件或混入额外文件，立即视为初始化失败。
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
   - 红方编写临时复现脚本或测试数据时，**优先放在业务仓库外部的系统临时目录**；若因测试框架限制确需在业务仓库内临时新建或修改文件，必须记录精确文件路径，验证结束后**仅按具体路径精确删除新建文件、按具体路径还原被改动的已跟踪文件**（`git checkout -- <file>`），**严禁执行 `git clean -fd` 或 `git checkout -- .` 等全仓无差别清理命令**（防止误删未列入 `.gitignore` 的本地文件），最后确认 `git status --porcelain --untracked-files=all` 恢复为空。

---

## 2. 每次行动前：只读快照定位与原子事务交接

收到指令后，**必须直接从 `<LEDGER_DIR>` 的已提交引用读取状态，严禁切换任何账本工作区的 `HEAD`，也严禁直接读取账本磁盘工作区中的未提交草稿文件**。

> **为什么进行中的审查使用专用命名空间 `refs/ledger/open/<review_id>`**：
> Git 仅允许对 `refs/heads/*` 建立符号 `HEAD` 检出或 `bisect`/`rebase` 分支绑定；对非 `refs/heads/` 的引用执行 `git worktree add` 或 `git checkout` 会自动进入 `detached HEAD`，`git switch` 会直接拒绝将其作为检出分支。因此在 `files` 与 `reftable` 两种后端下，推进或归档删除 `refs/ledger/open/<review_id>` 都绝不会破坏任何已有或并发新建 worktree 的索引、`HEAD` 或 `git bisect reset`；结案后的 `refs/heads/closed/<review_id>` 与 `refs/heads/abandoned/<review_id>` 均为只创不改的不可变分支。

1. **枚举活跃的开放审查（兼容新专用引用与旧版 `refs/heads/open/` 嵌套分支）**：
   ```bash
   # 1. 列出新规范进行中的审查引用（去掉 refs/ledger/open/ 前缀即 <review_id>）
   git -C "<LEDGER_DIR>" for-each-ref --format='%(refname)' 'refs/ledger/open/'
   # 2. 兼容列出旧版开放分支（含 open/<项目名>/<审查ID> 嵌套名称）与已终结分支
   git -C "<LEDGER_DIR>" for-each-ref --format='%(refname)' 'refs/heads/open/' 'refs/heads/closed/' 'refs/heads/abandoned/'
   ```
   - 传入不带 `*` 的字面前缀，确保覆盖所有嵌套 `<review_id>`。
   - **活跃开放审查定义（按 `<review_id>` 去重与优先级）**：
     - 首先排除已存在 `refs/heads/closed/<review_id>` 或 `refs/heads/abandoned/<review_id>` 的全部 `<review_id>`；
     - 若 `refs/ledger/open/<review_id>` 存在，它就是该 `<review_id>` 的**唯一权威活动引用**（`<open_ref> = refs/ledger/open/<review_id>`；即使同 ID 仍保留历史只读的旧版 `refs/heads/open/<review_id>`，也忽略旧分支，绝不重复列出或再读旧分支）；
     - 仅当 `refs/ledger/open/<review_id>` 与终态分支均不存在时，才将旧版 `refs/heads/open/<review_id>` 识别为待承接的活动审查（`<open_ref> = refs/heads/open/<review_id>`）。
   - 若查出多条活跃审查且用户未指定 `review_id`，先询问用户。若没有活跃开放审查，发起送审时转到 3.1；重试结案或中止时转到 3.4 / 第 4 节核查对应 `refs/heads/closed/<review_id>` 或 `refs/heads/abandoned/<review_id>` 终态引用。
2. **锁定 `<expected_tip_sha>` 并从提交对象读取记录**：
   ```bash
   # 1. 解析目标开放引用已提交的尖端 SHA（记作 <expected_tip_sha>）
   git -C "<LEDGER_DIR>" rev-parse --verify "<open_ref>^{commit}"
   # 2. 从该提交获取最新交接文件路径（严禁按 rounds/ 目录文件名字典序猜测）
   git -C "<LEDGER_DIR>" diff-tree --no-commit-id --name-only -r "<expected_tip_sha>"
   # 3. 统一通过 git show <expected_tip_sha>:<path> 读取已提交快照
   git -C "<LEDGER_DIR>" show "<expected_tip_sha>:request.md"
   git -C "<LEDGER_DIR>" show "<expected_tip_sha>:<latest_handoff_path>"
   ```
   > **注意**：严禁执行 `git switch` 抢占账本工作区 `HEAD`，严禁直接读取 `<LEDGER_DIR>/<path>` 工作区磁盘文件判定 `stage` 或 `verdict`。
3. **对照状态机确认下一步**：
   对照从 `<expected_tip_sha>` 读取的 `request.md` 与最新交接文件的 YAML 头部：

   | 当前状态 | 应执行角色与动作 |
   | --- | --- |
   | 无活跃开放审查（且指令为发起送审） | **蓝方**：基于 `refs/heads/main` 原子创建 `refs/ledger/open/<review_id>` 并提交 `request.md` |
   | `stage: request` | **红方**：执行第 1 轮审查，原子追加 `rounds/01-review.md` |
   | `stage: review` 且 `verdict: changes_requested` | **蓝方**：修复问题或提出异议，原子追加同轮 `rounds/NN-closure.md` |
   | `stage: closure` | **红方**：复审闭环与新增改动，原子追加下一轮 `rounds/(NN+1)-review.md` |
   | `stage: review` 且 `verdict: approved` | **蓝方**：核对获批范围，锁定业务仓保活引用，原子追加 `result.md` 并单事务归档到 `closed/<review_id>`，询问后续处置 |
   | `stage: result`（归档中断恢复） | **蓝方**：核对保活引用，补完单事务归档与临时 worktree 安全清理，询问后续处置 |

   - **幂等保护**：若检查发现本角色当前步骤已经提交完成，直接向用户汇报最新状态，不要重复提交。
   - **角色校验**：若当前账本状态应由另一方执行（例如停留在 `stage: request` 却收到“蓝方闭环”指令），停下并向用户说明当前所处阶段。
   - **旧版分支只读承接与无痛晋升**：若发现的是旧版 `refs/heads/open/<review_id>`（尚未存在 `refs/ledger/open/<review_id>`），可通过 `git -C "<LEDGER_DIR>" show "<expected_tip_sha>:SKILL.md"`（或 `:README.md`）查阅创建该审查时的历史说明；但按本规范推进任何后续交接时，**严禁执行 `update` 或 `delete` 改动或删除 `refs/heads/open/<review_id>`**（避免并发 `git worktree add`、`reftable` `git switch` 或 `bisect` 检出旧分支的工作区出现 `D ...` 暂存删除或 `HEAD` 悬空），而是通过单次引用事务校验 `refs/heads/open/<review_id>` 仍停留在 `<expected_tip_sha>` 并原子创建 `refs/ledger/open/<review_id>` 承接新提交，原旧版 `refs/heads/open/<review_id>` 保持只读不动供已有工作区继续使用；若当前旧分支已被其他会话抢先改动导致 `verify` 失败，则暂停交接并重新核查。历史 `merged.md` 仍可查阅。
4. **账本交接原子事务写入规程（所有阶段写账本统一遵循）**：
   每次向账本提交单份交接文件 `<handoff_path>` 时，必须严格满足以下四项硬约束：
   - **目标引用恒为 `refs/ledger/open/<review_id>`（绝不改动 `refs/heads/open/*`）**：新建审查、追加交接以及首次承接旧版 `refs/heads/open/<review_id>` 的后续交接，**写入目标一律为 `refs/ledger/open/<review_id>`**；全流程永远不对 `refs/heads/open/<review_id>` 执行 `update` 或 `delete`（仅在新建时断言其不存在，或在首次承接旧版审查时以 `verify` 确认其尖端未变）。
   - **调用者 `GIT_INDEX_FILE` 原样恢复**：切换临时索引前先读取进程原有的 `GIT_INDEX_FILE` 值及其存在状态，在成功和失败两条路径的清理块中精确恢复原值（原先未设置时清除变量，原先已设置时恢复原路径）。
   - **失败即停、单路径强绑定与成功发布前保草稿**：在账本外部临时目录生成 `<TMP_FILE>`（模板通过 `git -C "<LEDGER_DIR>" show "<parent_tip_sha>:templates/<模板名>"` 读取，不触碰账本工作区文件）。每步显式判错（Bash 使用 `( set -euo pipefail; ... )`，PowerShell 逐步校验 `$LASTEXITCODE`），`diff-tree` 断言新树相对 `<parent_tip_sha>` **有且仅有 `<handoff_path>` 一项变更**后才执行 `commit-tree`；**仅在 `git update-ref --stdin` 返回 0 成功发布后才删除 `<TMP_FILE>`**，任何失败均保留草稿。
   - **哈希算法与后端无关的 `update-ref --stdin` 单事务提交**：严禁硬编码 40 位全零字符串，统一用 `verify`（无旧值断言不存在）与 `create`/`update` 在同一事务中完成校验与写入（同时兼容 SHA-1 / SHA-256 与 `files` / `reftable`）：
     - Bash（macOS / Linux / Git Bash）：
       ```bash
       (
         set -euo pipefail
         LEDGER_DIR="<LEDGER_DIR>"
         REVIEW_ID="<review_id>"
         PARENT_SHA="<parent_tip_sha>"
         HANDOFF_PATH="<handoff_path>"
         TMP_FILE="<TMP_FILE>"
         TMP_INDEX="<TMP_INDEX>"
         COMMIT_MSG="<commit_msg>"
         trap 'rm -f -- "$TMP_INDEX"' EXIT

         BLOB_SHA="$(git -C "$LEDGER_DIR" hash-object -w --path="$HANDOFF_PATH" -- "$TMP_FILE")"
         GIT_INDEX_FILE="$TMP_INDEX" git -C "$LEDGER_DIR" read-tree "$PARENT_SHA"
         GIT_INDEX_FILE="$TMP_INDEX" git -C "$LEDGER_DIR" update-index --add --cacheinfo "100644,${BLOB_SHA},${HANDOFF_PATH}"
         TREE_SHA="$(GIT_INDEX_FILE="$TMP_INDEX" git -C "$LEDGER_DIR" write-tree)"
         rm -f -- "$TMP_INDEX"

         CHANGED_PATHS="$(git -C "$LEDGER_DIR" diff-tree --name-only -r "$PARENT_SHA" "$TREE_SHA")"
         if [ "$CHANGED_PATHS" != "$HANDOFF_PATH" ]; then
           echo "错误: 账本提交路径校验不符（实际: $CHANGED_PATHS），已保留草稿并中止" >&2
           exit 1
         fi
         NEW_COMMIT="$(git -C "$LEDGER_DIR" commit-tree "$TREE_SHA" -p "$PARENT_SHA" -m "$COMMIT_MSG")"

         # 1) 新建审查执行（创建 refs/ledger/open/$REVIEW_ID）:
         printf 'verify refs/heads/open/%s\nverify refs/heads/closed/%s\nverify refs/heads/abandoned/%s\ncreate refs/ledger/open/%s %s\n' \
           "$REVIEW_ID" "$REVIEW_ID" "$REVIEW_ID" "$REVIEW_ID" "$NEW_COMMIT" | git -C "$LEDGER_DIR" update-ref --stdin
         # 2) 首次承接旧版 refs/heads/open/$REVIEW_ID 执行（保留旧分支只读不动，原子创建 refs/ledger/open/$REVIEW_ID）:
         # printf 'verify refs/heads/closed/%s\nverify refs/heads/abandoned/%s\nverify refs/heads/open/%s %s\ncreate refs/ledger/open/%s %s\n' \
         #   "$REVIEW_ID" "$REVIEW_ID" "$REVIEW_ID" "$PARENT_SHA" "$REVIEW_ID" "$NEW_COMMIT" | git -C "$LEDGER_DIR" update-ref --stdin
         # 3) 在 refs/ledger/open/$REVIEW_ID 上追加交接执行:
         # printf 'verify refs/heads/closed/%s\nverify refs/heads/abandoned/%s\nupdate refs/ledger/open/%s %s %s\n' \
         #   "$REVIEW_ID" "$REVIEW_ID" "$REVIEW_ID" "$NEW_COMMIT" "$PARENT_SHA" | git -C "$LEDGER_DIR" update-ref --stdin

         rm -f -- "$TMP_FILE"
       )
       ```
     - PowerShell（Windows）：
       ```powershell
       $LedgerDir   = "<LEDGER_DIR>"
       $ReviewId    = "<review_id>"
       $ParentSha   = "<parent_tip_sha>"
       $HandoffPath = "<handoff_path>"
       $TmpFile     = "<TMP_FILE>"
       $TmpIndex    = "<TMP_INDEX>"
       $TmpTx       = "<TMP_TX>"
       $CommitMsg   = "<commit_msg>"

       $SavedCallerIndex = [Environment]::GetEnvironmentVariable('GIT_INDEX_FILE', 'Process')
       try {
           $BlobOut = git -C $LedgerDir hash-object -w --path=$HandoffPath -- $TmpFile
           if (($LASTEXITCODE -ne 0) -or [string]::IsNullOrWhiteSpace("$BlobOut")) { throw "写入 Git blob 失败" }
           $BlobSha = "$BlobOut".Trim()

           [Environment]::SetEnvironmentVariable('GIT_INDEX_FILE', $TmpIndex, 'Process')
           try {
               git -C $LedgerDir read-tree $ParentSha
               if ($LASTEXITCODE -ne 0) { throw "读取父提交树失败" }
               git -C $LedgerDir update-index --add --cacheinfo "100644,$BlobSha,$HandoffPath"
               if ($LASTEXITCODE -ne 0) { throw "更新临时索引失败" }
               $TreeOut = git -C $LedgerDir write-tree
               if (($LASTEXITCODE -ne 0) -or [string]::IsNullOrWhiteSpace("$TreeOut")) { throw "生成提交树失败" }
               $TreeSha = "$TreeOut".Trim()
           } finally {
               [Environment]::SetEnvironmentVariable('GIT_INDEX_FILE', $SavedCallerIndex, 'Process')
               Remove-Item -LiteralPath $TmpIndex -Force -ErrorAction SilentlyContinue
           }

           $Changed = @(git -C $LedgerDir diff-tree --name-only -r $ParentSha $TreeSha)
           if (($LASTEXITCODE -ne 0) -or ($Changed.Count -ne 1) -or ($Changed[0] -cne $HandoffPath)) {
               throw "账本提交路径校验不符（实际: $($Changed -join ', ')），已保留草稿并中止"
           }

           $CommitOut = git -C $LedgerDir commit-tree $TreeSha -p $ParentSha -m $CommitMsg
           if (($LASTEXITCODE -ne 0) -or [string]::IsNullOrWhiteSpace("$CommitOut")) { throw "创建账本提交对象失败" }
           $NewCommit = "$CommitOut".Trim()

           # 1) 新建审查用: $RefActionLines = "verify refs/heads/open/$ReviewId`ncreate refs/ledger/open/$ReviewId $NewCommit"
           # 2) 首次承接旧版 refs/heads/open/$ReviewId（保留旧分支只读不动，晋升到专用引用）:
           #    $RefActionLines = "verify refs/heads/open/$ReviewId $ParentSha`ncreate refs/ledger/open/$ReviewId $NewCommit"
           # 3) 在 refs/ledger/open/$ReviewId 上追加交接用:
           #    $RefActionLines = "update refs/ledger/open/$ReviewId $NewCommit $ParentSha"
           $RefActionLines = "<ref_action_lines>"
           $TxText = "verify refs/heads/closed/$ReviewId`nverify refs/heads/abandoned/$ReviewId`n$RefActionLines`n"
           [System.IO.File]::WriteAllText($TmpTx, $TxText, [System.Text.UTF8Encoding]::new($false))
           $Proc = Start-Process -FilePath "git" -WorkingDirectory $LedgerDir -ArgumentList "update-ref --stdin" -RedirectStandardInput $TmpTx -NoNewWindow -Wait -PassThru
           if ($Proc.ExitCode -ne 0) {
               throw "账本引用事务提交失败（ExitCode=$($Proc.ExitCode)），已保留草稿并中止"
           }
       } finally {
           [Environment]::SetEnvironmentVariable('GIT_INDEX_FILE', $SavedCallerIndex, 'Process')
           Remove-Item -LiteralPath $TmpIndex, $TmpTx -Force -ErrorAction SilentlyContinue
       }
       Remove-Item -LiteralPath $TmpFile -Force -ErrorAction SilentlyContinue
       ```
     若事务失败，严禁强行覆盖或删除 `<TMP_FILE>`，应保留草稿并重新从本节第 1 步核查最新状态。

---

## 3. 各阶段标准操作流程（SOP）

所有 YAML 中的 SHA 字段均填写**业务仓库的完整提交 SHA**（`git rev-parse --verify "<rev>^{commit}"` 的输出，40 位 SHA-1 或 64 位 SHA-256 均按仓库实际长度原样填写）。

### 3.1 蓝方发起送审（`request.md`）

1. 在业务仓库将用户选择的提交解析成完整 SHA。先用 `git status --porcelain --untracked-files=all` 检查业务工作区干净度，用干净的业务分支承载本场修复：当前工作区空闲、干净且分支尖端恰好是待审版本时可原地审查；若当前已在用户自建的干净 worktree 中，直接在其中切换分支复用（归档时保留该目录）；若主仓库正在并行开展其他工作或审历史提交，在业务仓库同级目录执行 `git worktree add -b <临时审查分支> <同级临时目录> <起点>`，随后**立即写入临时 worktree 实例归属标记**（防止归档重试时误删后来复用同路径的用户 worktree）：
   - 解析该 worktree 的管理目录 `<wt_gitdir> = git -C "<同级临时目录>" rev-parse --path-format=absolute --git-dir`，生成 12 位小写十六进制随机串 `<wt_instance_id>` 写入 `<wt_gitdir>/review-instance-id` 文件；
   - 在 `request.md` 中一并记录 `<同级临时目录>`、`<wt_instance_id>` 与 `<临时审查分支>`（若在临时 worktree 中初始化了可重建依赖/构建缓存目录并希望归档时自动清除，须在依赖初始化完成当下对 `git -C "<同级临时目录>" ls-files --others --ignored --exclude-standard` 列出的每个文件执行 **`git -C "<同级临时目录>" hash-object --no-filters -- "<相对路径>"`** 记录不经 Git 内容过滤的原始字节哈希，并在清单中显式标明 `hash_mode: no-filters`；未附 `hash_mode: no-filters` 逐文件快照的被忽略目录在归档时将保留 worktree）。
2. 按下表确定固定的 `base_sha` 和首次送审的 `head_sha`。基线本身排除在审查范围外。

   | 用户选择 | 基线与首次送审版本 |
   | --- | --- |
   | 单个普通提交 C | 取 C 的父提交为基线，C 为首次送审版本。 |
   | 连续提交，从 F 到 L（两端都包含） | 取 F 的父提交为基线，L 为首次送审版本。若用户给的是 Git 区间 `B..H`，直接使用 B、H。用 `git rev-list <base_sha>..<head_sha>` 核对范围。 |
   | 离散提交 | 从约定基线（通常是首个所选提交的父提交）新建审查分支，按依赖顺序逐个 cherry-pick 所选提交，以重放后的尖端为首次送审版本。请求正文逐项记录原 SHA → 重放 SHA。遇到冲突或缺少依赖，先明确处理方式再送审。 |

   只给出分支名时，用约定的比较分支与该分支的 merge-base 确定起点。直接取两端会夹带其他提交（包括合并带入的旁支）时，按离散方式准备。单独审合并提交时按选定父提交核对净变更，可用 `git cherry-pick -m <父序号> <提交>` 重放。选择从根提交开始时，可在独立 worktree 新建孤立审查分支，以空提交为基线，再重放所选改动。

   确认 `base_sha != head_sha` 且 `git merge-base --is-ancestor <base_sha> <head_sha>` 成功，在首次送审版本运行构建与相关测试。把业务仓库、原始选择及修复分支/worktree 位置写入请求，整个审查期间保留这两个初始 SHA。
3. 在 `<LEDGER_DIR>` 生成唯一的 `<review_id>`：
   - 同时检查账本所有进行中专用引用、旧版开放分支、归档与废弃分支（含嵌套名称）以及业务仓库中当前账本命名空间下的已有保活引用，避免重名或路径前缀（D/F）冲突：
     ```bash
     git -C "<LEDGER_DIR>" for-each-ref --format='%(refname)' 'refs/ledger/open/' 'refs/heads/open/' 'refs/heads/closed/' 'refs/heads/abandoned/'
     # 若 <LEDGER_DIR> 已配置 review.ledgerId（记作 <ledger_id>），同步检查业务仓库：
     git -C "<REPO_DIR>" for-each-ref --format='%(refname)' "refs/reviews/<ledger_id>/"
     ```
   - 若用户未指定 ID，按 `001`、`002`（或 `<简短主题>-001`）递增命名。
4. 通过 `git -C "<LEDGER_DIR>" show "refs/heads/main:templates/request.md"` 读取模板，在外部临时文件填妥 `request.md` 内容后，按 **2.4 账本交接原子事务写入规程**（`<parent_tip_sha>` 取 `refs/heads/main^{commit}`，提交消息 `"request(<review_id>): submit for review"`，同时校验 `refs/heads/open/<review_id>`、`closed/<review_id>`、`abandoned/<review_id>` 均不存在并 `create refs/ledger/open/<review_id> <new_commit_sha>`）原子创建进行中的审查引用。

### 3.2 红方对抗审查与复审（`rounds/NN-review.md`）

1. **在业务项目仓库核对版本与基线范围（必做硬校验）**：
   - 通过 `git -C "<LEDGER_DIR>" show "<expected_tip_sha>:request.md"`（及前序轮次文件）读取业务仓库、原始选择和固定基线。第 1 轮审请求的 `head_sha`，后续轮次审最新闭环的 `head_sha`。
   - 检查 `git status --porcelain --untracked-files=all`：若当前已在用户自建的干净 worktree 或本场前序轮次已建好的红方临时 worktree（核对 `<wt_gitdir>/review-instance-id` 与前序轮次记录一致）中，直接 `git switch --detach <head_sha>` 检出复用；若当前工作区干净且 `HEAD` 恰好等于待审 SHA，可直接原地验证；否则在业务仓库同级目录执行 `git worktree add --detach <同级临时目录> <head_sha>` 隔离验证，立即生成 12 位小写十六进制随机串 `<wt_instance_id>` 写入该 worktree 的 `<wt_gitdir>/review-instance-id`，并在 `review.md` 记录该新建临时目录路径及 `<wt_instance_id>`（若初始化了可重建运行依赖/缓存目录且需归档自动清理，同步以 `git hash-object --no-filters` 保存 `ls-files --others --ignored --exclude-standard` 逐文件哈希快照并显式标明 `hash_mode: no-filters`，否则归档时将保留该 worktree）。如果当前克隆缺少对象，从请求指定的业务仓库获取后再核对。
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
4. 通过 `git -C "<LEDGER_DIR>" show "<expected_tip_sha>:templates/review.md"` 读取模板，将 `reviewed_sha` 填为实际审查的完整 `head_sha`，按 **2.4 账本交接原子事务写入规程**（路径 `"rounds/NN-review.md"`，两位轮次号如 `01`、`02`，提交消息 `"review(<review_id>): round NN (<verdict>)"`；若当前在 `refs/ledger/open/<review_id>` 则 `update`，若首次承接旧版 `refs/heads/open/<review_id>` 则保持旧分支不变并 `verify` 后 `create refs/ledger/open/<review_id>`）原子写入 `refs/ledger/open/<review_id>`。

### 3.3 蓝方闭环回应（`rounds/NN-closure.md`）

1. 在请求或最近闭环指定的修复分支或 worktree 从上一轮 `reviewed_sha` 追加修复提交。中断后若已有修复提交，核对增量并复用。若分支已夹带无关提交或改写了历史，从上一轮已审 SHA 另开修复分支，在闭环正文记录位置。保留固定基线与各轮提交，amend、squash 或 rebase 留待结案后处理。
2. 逐条回应从 `<expected_tip_sha>` 读取的最新 `rounds/NN-review.md` 中所有未结的 `R-xxx`：
   - **`[已修复]`**：修改代码、补充测试并验证通过后提交到业务仓库，记录修复提交的完整 SHA 与改动说明。
   - **`[有异议]`**：若认为原逻辑正确或问题不成立，给出具体代码证据、设计约束或测试结果。若本轮全部为异议且无任何代码改动，`head_sha` 保持与 `previous_head_sha` 相同。
3. 填写 YAML 头部 SHA：
   - `previous_head_sha`：填入本轮所回应那份 `review.md` 的 `reviewed_sha`。
   - `head_sha`：本轮修复后的完整 SHA，或仅有异议时沿用 `previous_head_sha`。
   - `base_sha`：始终沿用 `request.md` 的基线。
4. 通过 `git -C "<LEDGER_DIR>" show "<expected_tip_sha>:templates/closure.md"` 读取模板，按 **2.4 账本交接原子事务写入规程**（路径 `"rounds/NN-closure.md"`，提交消息 `"closure(<review_id>): round NN"`；若当前在 `refs/ledger/open/<review_id>` 则 `update`，若首次承接旧版 `refs/heads/open/<review_id>` 则保持旧分支不变并 `verify` 后 `create refs/ledger/open/<review_id>`）原子写入 `refs/ledger/open/<review_id>`。

### 3.4 蓝方结案与归档（`result.md` → `closed/<review_id>`）

1. **终态幂等识别与获批范围核对**：
   - 先核查账本中 `refs/ledger/open/<review_id>`、`refs/heads/open/<review_id>`、`refs/heads/closed/<review_id>` 与 `refs/heads/abandoned/<review_id>` 的存在情况：
     - 若 `refs/heads/abandoned/<review_id>` 已存在：说明该审查已中止废弃，立即停下向用户汇报终态冲突，严禁再创建 `closed/<review_id>`。
     - 若 `refs/heads/closed/<review_id>` 已存在（无论旧版 `refs/heads/open/<review_id>` 是否保留）：读取 `refs/heads/closed/<review_id>:result.md` 确认其 `stage: result` 完整有效后，视为账本归档已完成，核对第 2 步保活引用后直接进入第 4 步补做幂等资源清理。
   - 若审查仍处于活跃开放状态（记其引用为 `<open_ref>`，即 `refs/ledger/open/<review_id>` 或旧版 `refs/heads/open/<review_id>`）：通过 `git show "<expected_tip_sha>:..."` 读取请求及最新红方交接（若当前已是 `stage: result` 恢复，读取其引用的批准记录），确认 `verdict: approved`、`base_sha` 与请求一致、`reviewed_sha` 等于送给该轮红方的 `head_sha`，并在业务仓库确认基线、初始提交、获批提交均存在且满足祖先顺序。以记录中的 SHA 结案，即使业务分支随后向前推进，也只归档获批版本。
2. **在业务仓库按账本命名空间原子锁定保活引用**（兼容 SHA-1 与 SHA-256 仓库，防多账本覆盖）：
   - 读取账本唯一标识 `<ledger_id>`：`git -C "<LEDGER_DIR>" config --local --get review.ledgerId`；若旧账本尚未设置该项，生成 12 位小写十六进制随机串并通过 `git -C "<LEDGER_DIR>" config --local review.ledgerId "<ledger_id>"` 持久化。
   - 设保活引用路径为 `<archive_ref> = refs/reviews/<ledger_id>/<review_id>`，先查询业务仓库现有引用：`git -C "<REPO_DIR>" rev-parse --verify --quiet "<archive_ref>^{commit}"`：
     - **尚不存在**：通过 `git update-ref --stdin` 执行格式无关的仅创建事务（勿传硬编码 40 位全零旧值）：
       - Bash：`printf 'create %s %s\n' "<archive_ref>" "<reviewed_sha>" | git -C "<REPO_DIR>" update-ref --stdin`
       - PowerShell：将 `"create <archive_ref> <reviewed_sha>`n"` 以无 BOM UTF-8 写入临时文件 `<TMP_TX>`，执行 `Start-Process -FilePath "git" -WorkingDirectory "<REPO_DIR>" -ArgumentList "update-ref --stdin" -RedirectStandardInput "<TMP_TX>" -NoNewWindow -Wait -PassThru` 并校验 `ExitCode -eq 0`（若并发写入导致返回非 0，重查现有引用：等于 `<reviewed_sha>` 则幂等放行，不等则保留原引用并中止报错）。
     - **已存在且等于 `<reviewed_sha>`**：视为中断恢复重试，直接通过。
     - **已存在但指向不同 SHA**：**严禁覆盖原引用**！保留原引用不动，立即停下并向用户报告保活引用冲突。
3. **原子提交 `result.md` 并通过单次引用事务归档到 `closed/<review_id>`**：
   - 若 `<open_ref>` 尚未提交 `result.md`：通过 `git -C "<LEDGER_DIR>" show "<expected_tip_sha>:templates/result.md"` 读取模板，填写批准记录路径、固定的 `base_sha`、`initial_head_sha`、`reviewed_sha` 及 `<archive_ref>`（若 `git diff --quiet <initial_head_sha> <reviewed_sha>` 返回 0，注明“无修复差异”），按 **2.4 账本交接原子事务写入规程**（路径 `"result.md"`，提交消息 `"result(<review_id>): record approved revision"`；首次承接旧版 `refs/heads/open/<review_id>` 时保持旧分支只读不动并原子创建 `refs/ledger/open/<review_id>`）写入 `refs/ledger/open/<review_id>`，记新提交为 `<result_commit_sha>` 且此时活动引用必为 `refs/ledger/open/<review_id>`；若已是 `stage: result` 恢复，则 `<result_commit_sha>` 即 `<expected_tip_sha>`。
   - 在**同一个 `git update-ref --stdin` 事务**中原子完成对立终态互斥校验与 `closed/<review_id>` 创建：
     - 若活动引用为 `refs/ledger/open/<review_id>`（含刚刚从旧版晋升的审查；无法被任何 worktree 绑定符号 `HEAD` 或 `bisect`/`rebase`，在 `files` 与 `reftable` 后端均可安全删除，且若存在旧版 `refs/heads/open/<review_id>` 则保持其原样不动）：
       ```text
       verify refs/heads/abandoned/<review_id>
       create refs/heads/closed/<review_id> <result_commit_sha>
       delete refs/ledger/open/<review_id> <result_commit_sha>
       ```
     - 若处于旧版 `stage: result` 恢复（`result.md` 已提交在旧版 `refs/heads/open/<review_id>` 上且 `refs/ledger/open/<review_id>` 尚不存在）：在同一事务内原子核对 `refs/ledger/open/<review_id>` 仍不存在、旧分支尖端未变，并创建 `closed/<review_id>`，**保留旧版 `refs/heads/open/<review_id>` 源分支不删**（若事务因 `refs/ledger/open/<review_id>` 已被并发晋升创建而返回非 0，说明已有更新的权威提交，立即停止并重新按第 2 节读取 `refs/ledger/open/<review_id>` 后再处理）：
       ```text
       verify refs/heads/abandoned/<review_id>
       verify refs/ledger/open/<review_id>
       verify refs/heads/open/<review_id> <result_commit_sha>
       create refs/heads/closed/<review_id> <result_commit_sha>
       ```
     （Bash 使用 `printf ... | git -C "<LEDGER_DIR>" update-ref --stdin`；PowerShell 写入无 BOM 纯 LF 临时文件后通过 `Start-Process -FilePath "git" -WorkingDirectory "<LEDGER_DIR>" -ArgumentList "update-ref --stdin" -RedirectStandardInput "<TMP_TX>" -NoNewWindow -Wait -PassThru` 执行并校验 `ExitCode -eq 0`。）
4. **安全清理本场自动新建的临时 worktree（并保留业务临时审查分支供用户后续处置）**：
   - **用户原有的仓库目录及用户自建的 worktree 严禁清除。**
   - **临时审查分支默认保留不自动删除**：为彻底避免并发新建 worktree、`reftable` 检出、`git bisect`、分支继续前移或归档中断后重试误删同名用户分支，自动归档阶段**严禁删除业务仓 `<临时审查分支>`**，仅将其保留并在 3.5 向用户汇报（用户确认处置完获批结果且无任何 worktree 占用后，可自行用 `git -C "<REPO_DIR>" branch -d "<临时审查分支>"` 清理）。
   - **临时 worktree 清理（实例归属绑定 + 引用后端识别 + `files` 后端双锁独占 + 原始字节核验）**：对本场记录中由蓝方或红方新建的每个 `<临时目录>`（若目录已不存在则视为已清理）：
     1. **实例归属硬校验（防重试误删用户复用路径的新 worktree）**：解析 `<wt_gitdir> = git -C "<临时目录>" rev-parse --path-format=absolute --git-dir` 与 `<biz_common_dir> = git -C "<REPO_DIR>" rev-parse --path-format=absolute --git-common-dir`；确认 `<wt_gitdir>` 位于 `<biz_common_dir>/worktrees/` 下，读取 `<wt_gitdir>/review-instance-id` 并核对其存在且与本场交接记录中登记的 `<wt_instance_id>` **完全一致**。若文件不存在、值不匹配或本场记录未登记 `<wt_instance_id>`，说明原实例早已清理或归属不明，**立即跳过且严禁触碰该目录**。
     2. **识别业务仓引用后端（`reftable` 或未知后端保留 worktree）**：运行 `git -C "<REPO_DIR>" rev-parse --show-ref-format`（若旧版 Git 不支持该参数，改验 `<biz_common_dir>/reftable` 目录不存在且 `<wt_gitdir>/HEAD` 不含 `refs/heads/.invalid`）。**仅当确认引用后端为 `files` 时才允许自动清理**；若为 `reftable` 或无法确认（`HEAD.lock` 无法阻断 `reftable` 后端下的 `git reset --soft` 或提交），**直接跳过删除、保留 `<临时目录>`** 并在汇报中请用户确认闲置后手动移除（获批 SHA 的归档照常完成）。
     3. **在 `files` 后端下排他持有 `<wt_gitdir>/HEAD.lock` 与 `<wt_gitdir>/index.lock` 直至移除完成**：以排他创建方式依次生成 `<wt_gitdir>/HEAD.lock` 与 `<wt_gitdir>/index.lock` 并立即关闭文件句柄（在 `files` 后端下阻断任何并发 `git commit` / `reset` / `checkout` / `switch` / `add` / `update-index`，同时不占用系统句柄以便 `git worktree remove` 连同 `<wt_gitdir>` 一并移除；若任一锁文件已存在无法独占创建，或 `<wt_gitdir>` 下存在 `BISECT_START`、`rebase-merge`、`rebase-apply`，立即释放本次自建锁文件并保留目录不删；后续任一核验未通过时在 `finally`/`trap` 中仅删除自己创建的锁文件并保留目录）。
     4. **持锁核验隐藏索引标志、实际文件内容与不经过滤的逐文件忽略清单**：在 `<wt_gitdir>/HEAD.lock` 与 `<wt_gitdir>/index.lock` 持续存在期间依次核验：
        - **索引特殊标志检查**：执行 `git --no-optional-locks -C "<临时目录>" ls-files -v`，若存在任何不以 `'H '` 开头的条目（如 `h ` 表示 `assume-unchanged`、`S `/`s ` 表示 `skip-worktree` 等），立即释放自持锁并**保留 `<临时目录>` 不删**；
        - **独立临时索引全量字节比对**：确认 `git --no-optional-locks -C "<临时目录>" diff-index --cached --quiet HEAD --` 返回 0，同时使用全新临时索引文件 `<TMP_WT_INDEX>`（保存并恢复调用者原 `GIT_INDEX_FILE`）执行 `read-tree HEAD` 与 `status --porcelain --untracked-files=all`，确认输出完全为空（真实哈希比对磁盘全部跟踪文件并列出所有未跟踪文件 `??`，完全不受原索引标志或 `status.showUntrackedFiles=no` 影响）；若非空，释放自持锁并**保留 `<临时目录>`**；
        - **逐文件原始字节忽略核验（`--no-filters`）**：执行 `git --no-optional-locks -C "<临时目录>" ls-files --others --ignored --exclude-standard`；若输出非空，仅当本场快照明确标注 `hash_mode: no-filters`、且当前枚举出的**每一个文件**的路径与实时 **`git -C "<临时目录>" hash-object --no-filters -- "<相对路径>"`**（绕过 `ident`、`clean`、`crlf` 等一切 `.gitattributes` 内容过滤器）均与快照逐项完全一致时，才逐文件删除并仅用空目录删除命令清理变空目录；凡缺少 `hash_mode: no-filters` 标注（含无法确认格式的旧快照）、`hash-object --no-filters` 执行失败或任一文件不匹配，立即释放自持锁并**保留 `<临时目录>`**。
     5. **持锁核验实际 `HEAD` 提交由不可变业务保活引用覆盖并执行移除**：仍在持有 `<wt_gitdir>/HEAD.lock` 与 `<wt_gitdir>/index.lock` 期间读取 `<wt_head> = git -C "<临时目录>" rev-parse --verify "HEAD^{commit}"`。**严禁仅凭可变的普通分支（如其他 `refs/heads/*` 分支）判定 `<wt_head>` 可达**（另一工作区可在检查通过后移动或回退该可变分支，导致移除 worktree 删掉提交的最后入口）。必须校验本场已锁定的不可变保活引用 `<archive_ref>`（`refs/reviews/<ledger_id>/<review_id>`）指向 `<reviewed_sha>`，且 `git -C "<REPO_DIR>" merge-base --is-ancestor "<wt_head>" "<archive_ref>"` 返回 0（或确认 `<wt_head>` 已被既有的不可变 `refs/reviews/` 保活引用覆盖，即 `git -C "<REPO_DIR>" for-each-ref --format='%(refname)' --contains="<wt_head>" refs/reviews` 非空）。若不满足（无法确认 `<wt_head>` 由按规程永久保留的不可变 `refs/reviews/` 引用锚定），释放自持锁并**保留 `<临时目录>`**；若满足，**不要提前解锁**，直接执行不带 `--force` 的 `git -C "<REPO_DIR>" worktree remove "<临时目录>"`（成功移除时 `<wt_gitdir>` 及其内 `HEAD.lock`、`index.lock`、`review-instance-id` 一并消除；若移除返回非 0，清理自持锁并保留目录）。

### 3.5 归档后的处置

告知用户获批 SHA、业务仓保活引用 `<archive_ref>`（`refs/reviews/<ledger_id>/<review_id>`）以及本场保留的临时审查分支或未自动清理的临时 worktree（如有），并询问要保留现状、导出补丁、整理提交（amend / squash），还是应用到指定分支（merge / cherry-pick / apply）。等用户选定方式、范围和必要的目标后执行。首轮直接获批也按此流程处理。

| 用户要的内容 | 在业务仓库查看差异 |
| --- | --- |
| 仅含审查产生的修复 | `git diff <initial_head_sha> <reviewed_sha>` |
| 含原始送审改动与修复 | `git diff <base_sha> <reviewed_sha>` |

需要导出时，在相应命令中加上 `--binary --output=<用户选定的路径>`。获批提交已由归档阶段写入的 `refs/reviews/<ledger_id>/<review_id>` 隐藏引用保存在业务仓库中，即便后续用户自行清理了临时审查分支或原分支整理了历史（amend / squash），仍可随时按记录读取与导出差异。若用户确认本场临时审查分支（或保留下来的旧版账本 `open/<review_id>` 分支）已无任何 worktree 或 `bisect` 占用，可由用户按需运行 `git branch -d <分支名>` 手动清理。

合入指定分支前，用 `git rev-list <目标分支>..<reviewed_sha>` 核对将带入的提交。若包含选定范围之外的提交，改用用户同意的方式应用所选差异。若需解决冲突或改变内容，向用户说明差异并验证新结果，原批准记录仅对应当时的 SHA。

---

## 4. 中止与废弃审查

若用户明确要求放弃当前仍开放的审查：

1. **终态幂等识别与单事务废弃归档**：
   - 先核查 `refs/ledger/open/<review_id>`、`refs/heads/open/<review_id>`、`refs/heads/closed/<review_id>` 与 `refs/heads/abandoned/<review_id>`：
     - 若 `refs/heads/closed/<review_id>` 已存在：说明该审查已结案归档，立即停下向用户说明终态冲突，严禁再创建 `abandoned/<review_id>`。
     - 若 `refs/heads/abandoned/<review_id>` 已存在：视为废弃归档已完成，直接进入第 2 步补做幂等临时 worktree 清理。
   - 若审查仍处于活跃开放状态（记活动引用 `<open_ref>`）：按第 2 节锁定当前尖端 `<expected_tip_sha>`，在**同一个 `git update-ref --stdin` 事务**中原子完成对立终态互斥校验与 `abandoned/<review_id>` 创建（执行方式同 3.4 第 3 步）：
     - `<open_ref>` 为新规范专用引用 `refs/ledger/open/<review_id>`：
       ```text
       verify refs/heads/closed/<review_id>
       create refs/heads/abandoned/<review_id> <expected_tip_sha>
       delete refs/ledger/open/<review_id> <expected_tip_sha>
       ```
     - `<open_ref>` 为旧版 `refs/heads/open/<review_id>`（在同一事务内原子核对 `refs/ledger/open/<review_id>` 仍不存在并保留旧版源分支不自动删除；若事务因 `refs/ledger/open/<review_id>` 已被并发交接创建而返回非 0，说明已有更新的权威提交，严禁归档过期记录，重新按第 2 节读取权威引用 `refs/ledger/open/<review_id>` 后再执行中止）：
       ```text
       verify refs/heads/closed/<review_id>
       verify refs/ledger/open/<review_id>
       verify refs/heads/open/<review_id> <expected_tip_sha>
       create refs/heads/abandoned/<review_id> <expected_tip_sha>
       ```
2. **安全清理临时资源**：对照本场已提交记录处理审查期间自动新建的临时资源时，**完整复用 3.4 第 4 步的全部规则**——业务仓 `<临时审查分支>` 一律保留不自动删除（避免并发检出、`bisect`、独有提交或重试误删，由用户在确认后自行处置）；对本场新建的临时 worktree，依次完成 `<wt_gitdir>/review-instance-id` 实例归属校验、`git rev-parse --show-ref-format == files` 引用后端校验（`reftable` 或未知后端保留不删）、排他持有 `<wt_gitdir>/HEAD.lock` 与 `<wt_gitdir>/index.lock`、`ls-files -v` 隐藏标志拦截、独立临时索引全量比对、`hash_mode: no-filters` 逐文件原始字节忽略核验以及**不可变 `refs/reviews/` 保活引用覆盖核验**（因废弃流程不写入新的 `<archive_ref>`，仅当 `git -C "<REPO_DIR>" for-each-ref --format='%(refname)' --contains="<wt_head>" refs/reviews` 非空时才自动移除，严禁凭可变 `refs/heads/*` 分支移除；无法保证提交持久可达时一律保留该 worktree 交由用户确认后手动清理）。用户原有目录与用户自建 worktree 严禁触碰。
