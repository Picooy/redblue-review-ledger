# 红蓝审查记录仓库

项目代码在各自的 worktree 中维护。Codex 和 Gemini 共用这个独立仓库来交接审查。每场审查有一条分支，每次交接新增一份 Markdown 和一个 Git 提交。

## 开始使用

从模板创建记录仓库时，将整个目录复制到一个新路径。两个 agent 都配置为使用创建后的同一个本地路径。

```powershell
Copy-Item -LiteralPath '<模板路径>' -Destination '<记录仓库路径>' -Recurse -Force
```

在各自的项目 worktree 中告诉两个 agent 一次记录仓库的绝对路径和同一个项目名，例如 `handing-things`，并让它们按这份 README 执行。角色由当次指令指定。每个项目同时保留一个 `open/<项目名>/<审查ID>` 分支，审查 ID 在项目内唯一。

## 交接流程

| 你说的话 | 角色 | 要做的事 |
| --- | --- | --- |
| 这个提交需要审查 | 蓝方 | 从记录仓库的 `main` 创建 `open/<项目名>/<审查ID>`，填写 `request.md` 并提交。范围包含多个提交时，写清起点和待审 HEAD。 |
| 有待审查的提交了 | 红方 | 找到该项目的 `open/` 分支，读取请求和最新交接，按项目中的 `base_sha..head_sha` 审查代码。填写 `rounds/01-review.md` 并提交。 |
| 红方审查完成 | 蓝方 | 最新结论是 `changes_requested` 时，逐条回应问题。修复提交到项目仓库，随后在记录分支提交 `rounds/01-closure.md`。最新结论是 `approved` 时，核对 SHA 后合入并归档。 |
| 蓝方完成闭环 | 红方 | 核对上一轮问题的处理，审查此次新增的改动，确认完整待审范围。填写下一轮 `rounds/02-review.md` 并提交。 |

从 [`templates`](templates/) 复制对应文件。每条发现使用固定编号，例如 `R-001`，后续闭环和复审沿用它。蓝方可以给出异议并保留原提交 SHA，红方在下一轮记录裁定。

交接文件的 YAML 头部供双方定位状态，使用项目仓库的完整提交 SHA。`base_sha` 是审查范围的起点，`head_sha` 是提交审查的版本。`previous_head_sha` 记录上一轮实际审过的版本，便于查看修复 diff。若审查期间发生 rebase，蓝方在闭环中写入新起点和新 HEAD，红方按更新后的范围复审。

## 找到下一步

在记录仓库执行以下命令，把示例项目名换成实际名称。

```powershell
git for-each-ref --format='%(refname:short)' 'refs/heads/open/handing-things/*'
```

选中该项目唯一的开放分支，读分支根目录的 `request.md`，再看分支 tip 的最新交接文件。当前轮的审查与闭环使用同一个编号。每次只提交这一步的交接文件。

| 最新记录 | 下一步 |
| --- | --- |
| `stage: request` | 红方进行第 1 轮审查 |
| `stage: review`、`verdict: changes_requested` | 蓝方闭环当前轮 |
| `stage: closure` | 红方进行下一轮审查 |
| `stage: review`、`verdict: approved` | 蓝方核对批准的 SHA 后合入 |
| `stage: merged` | 审查已合入，可完成分支归档 |

查到多个开放分支时，先确定审查 ID。重复收到同一个交接信号时，先检查最新记录是否已经完成该步。

## 合入与归档

红方的 `approved` 针对 `reviewed_sha`。蓝方核对待合入 SHA 后，按项目的合入方式将这个明确的版本合入 `request.md` 指定的目标分支。若待合入版本有变化，在记录仓库写入当前轮的闭环，说明新 SHA 并交红方复审。若为解决合入冲突需要修改代码，提交修改后的版本再交红方复审。

合入成功后，在当前审查分支提交 `merged.md`，记下批准文件、批准的 SHA 和合入后目标分支的 SHA。最后回到记录仓库的 `main`，将开放分支重命名。例如：

```powershell
git switch main
git branch -m open/handing-things/demo4-001 closed/handing-things/demo4-001
```

`closed/` 分支保留完整的审查提交历史。若中断发生在合入之后、归档之前，先确认项目仓库的合入结果，再补记 `merged.md` 或完成重命名。
