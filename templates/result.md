---
stage: result
approved_review: "<批准本次结果的 rounds/NN-review.md>"
base_sha: "<来自 request.md 的固定基线>"
initial_head_sha: "<来自 request.md 的首次送审 head_sha>"
reviewed_sha: "<来自 approved_review 的最终获批 SHA>"
archive_ref: "<业务仓库锁定的 refs/reviews/<ledger_id>/<review_id>>"
---

# 审查结案

<概括获批改动与关键验证。若首次送审和获批提交的 tree 相同，注明“无修复差异”。>

| 可按需导出的补丁 | 起点 | 终点 |
| --- | --- | --- |
| 纯修复补丁 | `initial_head_sha` | `reviewed_sha` |
| 完整变更补丁 | `base_sha` | `reviewed_sha` |
