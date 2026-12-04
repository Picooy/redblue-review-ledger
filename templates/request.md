---
stage: request
review_id: "<审查ID，如 001 或 auth-001>"
base_sha: "<不包含在送审范围内的基线提交完整 SHA>"
head_sha: "<首次送审的完整 SHA，整个审查期间固定>"
---

# 审查请求

## 送审范围

<记录业务仓库、用户选择的原始提交或区间，以及在哪个分支或 worktree 追加修复（注明是复用用户已有目录/worktree，还是本场新建的临时 worktree 路径、写入 <wt_gitdir>/review-instance-id 的实例 ID 与临时分支名；若在临时 worktree 初始化了可重建依赖/缓存且需归档自动清理，附显式标注 hash_mode: no-filters 的逐文件相对路径与 git hash-object --no-filters 原始字节哈希快照清单）。若经过重放，按顺序列出每个原始 SHA 与对应的新 SHA，说明基线选择、合并提交选用的父提交及冲突处理（如有）。>

## 改动与意图

<说明本次改动的背景、核心变更点以及预期行为。>

## 验证结果

<记录已执行的测试、构建或手动验证及结果。>
