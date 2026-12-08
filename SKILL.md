---
name: redblue-review-ledger
description: >-
  Run a red/blue code review through a separate Git ledger. Use this skill to
  initialize a ledger, submit a commit, range, or set of selected commits,
  handle review and fix rounds, or archive an approved revision.
---

# Red/Blue Code Review Ledger

Two independent sessions take turns through a shared local Git ledger. The repository under review (`<REPO_DIR>`) holds the submitted code and fixes. The ledger (`<LEDGER_DIR>`) records each handoff as a Markdown commit on `open/<review_id>`. Preserve completed and abandoned reviews on immutable `closed/<review_id>` and `abandoned/<review_id>` branches.

## 0. Initialize a ledger when requested

If the user gives no destination, use `<repo-parent>/<repo-name>-ledger`. The destination must be a new path or an empty directory. Reject symlinks, files, and non-empty directories.

1. **Use the initializer when available.** `<SKILL_DIR>` is the directory containing the `SKILL.md` you are reading.
   - Windows
     ```powershell
     powershell -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>/scripts/init-ledger.ps1" "<LEDGER_DIR>"
     ```
   - macOS, Linux, or Git Bash
     ```bash
     bash "<SKILL_DIR>/scripts/init-ledger.sh" "<LEDGER_DIR>"
     ```
2. **Initialize manually if the script is unavailable.** A ledger copy of this skill may lack the initializer. Initialize a separate Git repository on `main` in the empty destination. Generate 12 random lowercase hex digits and store them with `git -C "<LEDGER_DIR>" config --local review.ledgerId "<id>"`. Copy `.gitattributes`, `SKILL.md`, `scripts/commit-handoff.*`, and `templates/*`. Use `templates/ledger-readme.md` as the ledger's `README.md`. Stage the files with `git add -f` and create the first commit.
3. **Check for a nested repository.** If the ledger is inside the repository under review, run `git check-ignore -q "<LEDGER_DIR>"` from that repository. If the directory is visible to Git, tell the user or add it to `.gitignore` or `.git/info/exclude` as directed.
4. **Report the full ledger path** and keep it in the current session context.

## 1. Identify the ledger and your role

1. **Locate the ledger.** Use the path the user gives or the directory of the ledger's own `SKILL.md`. Ask if the ledger path is unclear.
2. **Keep the same role until the review is archived.** The sessions can take different roles for a new review.
   - **Blue (submitter)** files `request.md`, fixes or disputes findings in `rounds/NN-closure.md`, then files `result.md`, archives the approved review, and asks how to use the result.
   - **Red (independent reviewer)** checks the submitted revision, verifies it independently, records numbered findings in `rounds/NN-review.md`, and reviews fixes and objections in later rounds.
3. **Keep Red's checkout read-only.** Red must leave the reviewed code and commits intact. Put temporary reproduction scripts and test data outside the repository when possible. If verification requires temporary files or edits inside it, clean up only the exact paths you touched and restore edits with `git checkout -- <file>`. Broad cleanup commands such as `git clean -fd` and `git checkout -- .` are prohibited. Finish by confirming that `git status --porcelain --untracked-files=all` returns no output.

## 2. Read ledger state and write handoffs

Read state directly from committed refs in `<LEDGER_DIR>`. Keep the ledger worktree's `HEAD` in place and ignore uncommitted drafts.

1. **Find active reviews.**

   ```bash
   git -C "<LEDGER_DIR>" for-each-ref --format='%(refname)' 'refs/heads/open/' 'refs/heads/closed/' 'refs/heads/abandoned/' 'refs/ledger/open/'
   ```

   - Strip the ref prefix to get `<review_id>`, including any nested path components. A matching `closed/<id>` or `abandoned/<id>` is terminal. An `open/<id>` without either terminal ref is active.
   - **Legacy ledgers.** Before starting or resuming a review after upgrading from `refs/ledger/open/`, update `SKILL.md`, `templates/ledger-readme.md`, and `scripts/commit-handoff.*` on ledger `main` and align both sessions on the same version. The handoff scripts stop if `main` still uses the old protocol.
   - **Active legacy refs.** Close or abandon an active `refs/ledger/open/<id>` under the old protocol, or get the user's confirmation for a one-time atomic migration. Check that `open/<id>` is not checked out. In one ref transaction, verify that the closed and abandoned refs are absent, `create refs/heads/open/<id> <new_sha>`, and `delete refs/ledger/open/<id> <new_sha>`. If mixed versions left both refs for that ID, verify that the branch tip `<old_sha>` is an ancestor of the legacy tip `<new_sha>`. Replace the `create` command with `update refs/heads/open/<id> <new_sha> <old_sha>` in the same transaction. Keep one review per ID.
   - If several reviews are active and the user gives no `review_id`, ask which one to use. For a new submission with no active review, go to section 3.1.
2. **Pin the tip and read its committed files.** Use the path reported by `diff-tree` for the latest handoff.

   ```bash
   git -C "<LEDGER_DIR>" rev-parse --verify "refs/heads/open/<review_id>^{commit}"      # Record as <expected_tip_sha>
   git -C "<LEDGER_DIR>" diff-tree --no-commit-id --name-only -r "<expected_tip_sha>"
   git -C "<LEDGER_DIR>" show "<expected_tip_sha>:request.md"
   git -C "<LEDGER_DIR>" show "<expected_tip_sha>:<latest_handoff_path>"
   ```
3. **Choose the next action from the committed state.**

   | State | Next action |
   | --- | --- |
   | New submission with no active review | **Blue** creates `open/<review_id>` from `refs/heads/main` and commits `request.md`. |
   | `stage: request` | **Red** reviews the submission and commits `rounds/01-review.md`. |
   | `stage: review` with `verdict: changes_requested` | **Blue** fixes or disputes findings and commits `rounds/NN-closure.md` for the same round. |
   | `stage: closure` | **Red** reviews the responses and incremental changes, then commits `rounds/(NN+1)-review.md`. |
   | `stage: review` with `verdict: approved` | **Blue** checks the approved scope, pins the approved SHA with a ref, commits `result.md`, and archives to `closed/<review_id>` in one ref transaction. |
   | `stage: result` after an interrupted archive | **Blue** verifies the archive ref, completes the archive transaction, and checks whether the temporary worktree can be removed. |

   If your step is already committed, report the current state. If the other role must act next, stop and report whose turn it is.
4. **Commit the handoff atomically.** Read the template with `git -C "<LEDGER_DIR>" show "<parent_tip_sha>:templates/<template-name>"` and write the handoff to `<TMP_FILE>` outside the ledger. Prefer the handoff script beside the `SKILL.md` you are reading. This pairs a globally installed skill with its own script version. When reading the ledger's copy directly, `<SKILL_DIR>` is `<LEDGER_DIR>`.
   - Windows
     ```powershell
     powershell -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>/scripts/commit-handoff.ps1" `
       -LedgerDir "<LEDGER_DIR>" -Mode "<create|update>" -ReviewId "<review_id>" `
       -ParentSha "<parent_tip_sha>" -HandoffPath "<handoff_path>" -InputFile "<TMP_FILE>" -Message "<commit_msg>"
     ```
   - macOS, Linux, or Git Bash
     ```bash
     bash "<SKILL_DIR>/scripts/commit-handoff.sh" \
       --ledger "<LEDGER_DIR>" --mode "<create|update>" --review-id "<review_id>" \
       --parent-sha "<parent_tip_sha>" --path "<handoff_path>" --file "<TMP_FILE>" --message "<commit_msg>"
     ```

   Use `create` to start `open/<review_id>` from `refs/heads/main^{commit}`. Use `update` to advance the open branch from its pinned tip. The script checks that no ledger worktree has that branch checked out. If it is checked out, retry after the worktree is back on `main`. The script removes `<TMP_FILE>` on success. If a concurrent change prevents the handoff, keep the draft and return to step 1.

## 3. Run the review

Use full commit SHAs from the repository under review in YAML. Resolve them with `git rev-parse --verify "<rev>^{commit}"`. Both SHA-1 and SHA-256 are supported.

Set `review_level` in `request.md` for the entire review. Use `standard` when the field is absent. To change the level, abandon the review and submit it again.

| `review_level` | Typical use | Blocking severity |
| --- | --- | --- |
| `demo` | Prototypes, experiments, or small tools | P0 only |
| `standard` (default) | Day-to-day feature development | P0–P1 |
| `strict` | Core libraries, security, data migrations, or foundational protocols | P0–P2 |

- **P0** covers data loss, irreversible state corruption, security vulnerabilities, or a core workflow that fails completely or silently returns incorrect results on typical valid input.
- **P1** covers a clear failure on a common input variation or routine operation within the declared scenarios, such as a path with spaces or a common combination of parameters. The typical case works, the failure leaves data intact, and a safe retry or workaround is possible.
- **P2** covers failures that require an extreme edge case, specific concurrency timing, or an unusual environment.
- **P3** covers style, naming, or optional improvements.

**Apply the declared scope first.** A blocker must be reproducible in a scenario declared in `request.md` without relying on an excluded assumption. Cap out-of-scope findings or findings that require excluded assumptions at P2 and mark them `[非阻塞建议]` (non-blocking suggestion) at every level, including `strict`. If Red identifies a significant risk outside the scope, the review conclusion can ask whether to abandon and resubmit with a revised scope or level.

**Limit new blockers from round 2 onward.** A new blocker must come from the current round's changes, be a regression introduced by a fix, or be a newly discovered P0 in existing code. Mark newly discovered pre-existing findings below P0 as `[非阻塞建议]`.

### 3.1 Blue submits a review in `request.md`

1. **Prepare the worktree.** Run `git status --porcelain --untracked-files=all` in the repository under review. Reuse the current checkout if it is clean and already at the submitted revision, or work in a clean user-created worktree. If the main checkout is busy or the review targets a historical commit, isolate it in a sibling directory with `git worktree add -b <temporary-review-branch> <sibling-temp-dir> <start>`. In `request.md`, record which checkout you reused or the path and branch you created.
2. **Pin `base_sha` and the initial `head_sha`.** The baseline stays fixed and is excluded from the review scope.

   | User's selection | Baseline and initial head |
   | --- | --- |
   | One non-merge commit `C` | Use its parent as `base_sha` and `C` as `head_sha`. |
   | Contiguous commits `F` through `L`, inclusive | Use the parent of `F` as `base_sha` and `L` as `head_sha`. For `B..H`, use `B` and `H` directly, and check the range with `git rev-list <base_sha>..<head_sha>`. |
   | Selected non-contiguous commits | Create a review branch from the agreed baseline, usually the parent of the first selected commit. Cherry-pick in dependency order and use the resulting tip as `head_sha`. List every original SHA and its replayed SHA in order. Resolve how to handle conflicts or missing dependencies before proceeding. |

   For a branch name alone, identify the baseline with the merge base. Replay selected commits if an endpoint range would include unrelated side-branch commits. For a single merge commit, review the net change against the selected parent. Use `git cherry-pick -m <parent-number>` if replaying it. To include a root commit, you can replay it from an empty baseline commit in an isolated worktree. Verify `base_sha != head_sha` and `git merge-base --is-ancestor <base_sha> <head_sha>`, then run the build and relevant tests at `head_sha`.
3. **Choose a unique `<review_id>`.** Check `refs/heads/{open,closed,abandoned}/` and `refs/ledger/open/` in the ledger, and `refs/reviews/<ledger_id>/` in the repository under review. Avoid both duplicate IDs and ref path-prefix conflicts. If the user supplies no ID, increment `001`, `002`, and so on, or use `<topic>-001`.
4. **Commit `request.md` atomically.** Fill in `refs/heads/main:templates/request.md`, including `review_level` and the usage scenarios and exclusions (`使用场景与不考虑的情况`). Apply section 2, step 4 in `create` mode with path `request.md` and message `request(<review_id>): submit for review`.

### 3.2 Red reviews the revision in `rounds/NN-review.md`

1. **Verify the revision and prepare an isolated checkout when needed.**
   - Read the repository, original selection, and fixed `base_sha` from `<expected_tip_sha>:request.md` and any preceding rounds. Review the request's `head_sha` for round 1 and the latest closure's `head_sha` for later rounds.
   - In a clean user-created worktree or a temporary Red worktree created for this review, use `git switch --detach <head_sha>`. You may verify in place if the current checkout is clean and `HEAD == <head_sha>`. Otherwise, use `git worktree add --detach <sibling-temp-dir> <head_sha>` and record the path in the review. Fetch any missing objects from the repository named in the request.
   - Use `base_sha` and `review_level` from the request, with `standard` as the default. Require `base_sha` to be a strict ancestor of `head_sha`. In round 1, check the actual range against the user's selection and verify any replayed commits one by one.
   - For later rounds, verify that the latest closure's `base_sha` matches the request, `responds_to` names the preceding Red review, and `previous_head_sha` equals that review's `reviewed_sha`. Check that the preceding review's `review_level` matches the request. The closure can omit `review_level`. Require `previous_head_sha` to be an ancestor of `head_sha` or equal to it. Report any scope or handoff mismatch to Blue as a P0 blocker.
2. **Review and verify independently.**
   - In round 1, inspect `git log <base_sha>..<head_sha>`, `git diff <base_sha>..<head_sha>`, and the relevant callers and dependencies in the full source files. Apply the request's level and usage scenarios.
   - From round 2 onward, verify the fix or objection for each open `R-xxx`. Review the incremental `git diff <previous_head_sha>..<head_sha>` and recheck the full `git diff <base_sha> <head_sha>`. Apply section 3's rules for new blockers.
   - Check logic, boundary conditions, null and error handling, state consistency, concurrency, compatibility, regressions, security, and missing tests for critical paths within scope.
   - Run the relevant tests, build, or minimal reproduction yourself at `head_sha`. Follow the read-only rules in section 1, step 3.
3. **Number findings and set the verdict.**
   - Assign new findings the next unused ID, `R-001`, `R-002`, and so on across rounds. Give each new finding a severity (P0–P3), file and line, trigger or input, and observed impact. Base findings on evidence.
   - When revisiting a finding, append `[已解决]` (resolved), `[接受异议]` (objection accepted), or `[未解决]` (unresolved) to its ID and explain the basis. Ask the user to decide if an objection remains disputed for two consecutive rounds.
   - Mark findings below the blocking threshold `[非阻塞建议]`. Exclude all `[非阻塞建议]` from the verdict. Set `verdict: changes_requested` when an unresolved finding meets the blocking criteria or required verification is missing. Set `verdict: approved` once the scope is verified and every blocker is closed.
4. **Commit the round atomically.** Fill in the review template with `review_level`, the full `reviewed_sha` you verified, and the review body. Apply section 2, step 4 in `update` mode with path `rounds/NN-review.md` and message `review(<review_id>): round NN (<verdict>)`.

### 3.3 Blue responds in `rounds/NN-closure.md`

1. **Append fixes from the preceding `reviewed_sha`** in the fix branch or worktree named in the request or latest closure. When resuming, verify and reuse fix commits already made. If the branch contains unrelated commits or has rewritten history, create a fix branch at that `reviewed_sha` and document it. Defer amend, squash, and rebase until after archival.
2. **Respond to each open `R-xxx`** in the latest `rounds/NN-review.md`.
   - `[已修复]` (fixed). Make and test the change, add relevant tests, and commit it. Record the full fix SHA and what changed. Match the fix to `review_level`. For a P0 in a `demo` review, prefer a minimal fix or document the limitation.
   - `[有异议]` (disputed). Give concrete code evidence, a design constraint, or test results when disputing the finding, severity, or scope. If the round contains only objections and no code changes, keep `head_sha` equal to `previous_head_sha`.
   - `[按级别不修]` (deferred at this level). Use only for `[非阻塞建议]`. Red cannot block on this response.
3. **Fill in the YAML fields.** Keep `base_sha` from the request. Set `previous_head_sha` to the `reviewed_sha` in the review you are responding to and `head_sha` to the full SHA of the latest submission.
4. **Commit the response atomically.** Apply section 2, step 4 in `update` mode with path `rounds/NN-closure.md` and message `closure(<review_id>): round NN`.

### 3.4 Blue records approval and archives to `closed/<review_id>`

1. **Check terminal state and verify the approved scope.**
   - If `refs/heads/abandoned/<review_id>` exists, stop and report the conflict. If `refs/heads/closed/<review_id>` exists with a valid `result.md`, archival is complete. Verify the archive ref and go to step 4.
   - Verify that the approval record has `verdict: approved`, that its `base_sha` and `review_level` (default `standard`) match the request, and that its `reviewed_sha` equals the submitted `head_sha` for the approved round. In the repository under review, verify that `base_sha`, `initial_head_sha`, and `reviewed_sha` exist and follow that ancestry order. Archive exactly the approved SHA.
2. **Preserve the approved SHA with an archive ref.**
   - Read `review.ledgerId` from the ledger. If an older ledger has none, generate 12 random lowercase hex digits and store them in its local config. Set `<archive_ref>` to `refs/reviews/<ledger_id>/<review_id>`.
   - If the ref is absent from the repository under review, use `git -C "<REPO_DIR>" update-ref --stdin` with `create <archive_ref> <reviewed_sha>` in a create-only transaction. Use UTF-8 without a BOM and LF line endings. The transaction supports SHA-1 and SHA-256. If the ref already points to `<reviewed_sha>`, reuse it and continue. If it points elsewhere, stop and report the conflict without overwriting it.
3. **Commit `result.md`, then archive in one ref transaction.**
   - If `result.md` is missing, fill in the template. If the initial and approved trees are identical, record `无修复差异` (no fix diff). Apply section 2, step 4 in `update` mode with path `result.md` and message `result(<review_id>): record approved revision`. Record the resulting commit as `<result_commit_sha>`.
   - Run `git -C "<LEDGER_DIR>" worktree list --porcelain` and confirm that no ledger worktree has `refs/heads/open/<review_id>` checked out. If the branch is checked out, return that worktree to `main` first or ask the user to do so. Then send the following commands to one `git -C "<LEDGER_DIR>" update-ref --stdin` transaction.

     ```text
     verify refs/heads/abandoned/<review_id>
     create refs/heads/closed/<review_id> <result_commit_sha>
     delete refs/heads/open/<review_id> <result_commit_sha>
     ```
4. **Clean up only eligible temporary worktrees.**
   - Leave the user's existing checkout and worktrees intact. Keep the temporary review branch by default so the user can clean it up after using the approved result.
   - For a worktree created for this review, require `git -C "<temp-dir>" status --porcelain --untracked-files=all --ignored` to produce no output, including for ignored files such as `.env`. Verify that `<archive_ref>` or another durable ref preserves its `HEAD`. If both checks pass, use `git -C "<REPO_DIR>" worktree remove "<temp-dir>"` without `--force`. Otherwise, leave the worktree in place and tell the user.

### 3.5 Ask how to use the approved result

Report the approved SHA, `<archive_ref>`, and any remaining temporary review branch or worktree. Ask whether to keep the result as is, export a patch, amend or squash commits, or apply the changes to a target branch with merge, cherry-pick, or apply. Wait for the user's choice before acting.

| Requested diff | Command in the repository under review |
| --- | --- |
| Review fixes only | `git diff <initial_head_sha> <reviewed_sha>` |
| Original submission plus all fixes | `git diff <base_sha> <reviewed_sha>` |

Add `--binary --output=<path>` when exporting a patch. `<archive_ref>` preserves the approved SHA so you can retrieve the diff after history is rewritten or temporary branches are removed. Before integrating, run `git rev-list <target-branch>..<reviewed_sha>` to check which commits would be brought in. If integration requires conflict resolution or changes the content, tell the user and verify the result again. Approval covers the recorded SHA.

## 4. Abandon a review when explicitly requested

1. **Check terminal state and archive in one ref transaction.**
   - If `refs/heads/closed/<review_id>` exists, stop and report the conflict. If `refs/heads/abandoned/<review_id>` already exists, go to step 2.
   - Pin the active `<expected_tip_sha>` as described in section 2. Run `git -C "<LEDGER_DIR>" worktree list --porcelain` and confirm that no ledger worktree has `refs/heads/open/<review_id>` checked out. In one `git -C "<LEDGER_DIR>" update-ref --stdin` transaction, send the following commands.

     ```text
     verify refs/heads/closed/<review_id>
     create refs/heads/abandoned/<review_id> <expected_tip_sha>
     delete refs/heads/open/<review_id> <expected_tip_sha>
     ```
2. **Apply the cleanup rules from section 3.4, step 4.** Keep the user's existing checkouts and the temporary review branch. Remove a worktree created for this review only if `git -C "<temp-dir>" status --porcelain --untracked-files=all --ignored` returns no output and the worktree has no unsaved unique commits. Use `worktree remove` without `--force`. If either check fails or is uncertain, leave the worktree in place and tell the user.
