---
stage: review
round: 1
base_sha: "<已审范围基线的完整 SHA>"
reviewed_sha: "<实际审查的完整 SHA>"
verdict: changes_requested
---

# 红方审查

## 审查结论

<概括本轮结论。有待修复或澄清的阻塞问题时填 changes_requested。约定范围已验证、所有阻塞项均已闭环时填 approved，批准对象为上面的 base_sha 与 reviewed_sha。>

## 发现与复审裁定

- **R-001** <新发现写明：文件与行号、触发条件、实际影响。复审旧条目时在编号后标注 [已解决] / [接受异议] / [未解决] 并说明核验依据。非阻塞建议请单独标注 [非阻塞建议]。>

## 验证结果

<记录在 reviewed_sha 上核对的改动范围、验证目录（若本场由红方新建了临时 worktree 请注明路径及写入 <wt_gitdir>/review-instance-id 的实例 ID；若初始化了可重建依赖/缓存且需归档自动清理，附显式标注 hash_mode: no-filters 的逐文件相对路径与 git hash-object --no-filters 原始字节哈希快照清单）、亲自执行的测试/复现命令及结果。>
