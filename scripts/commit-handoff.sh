#!/usr/bin/env bash
set -euo pipefail
unset CDPATH

usage() {
  cat >&2 <<'EOF'
用法:
  commit-handoff.sh \
    --ledger <LEDGER_DIR> \
    --mode <create|update> \
    --review-id <REVIEW_ID> \
    --parent-sha <PARENT_SHA> \
    --path <HANDOFF_REL_PATH> \
    --file <TMP_FILE> \
    --message <COMMIT_MSG> \
    [--keep-file]
EOF
  exit 1
}

LEDGER_DIR=""
MODE=""
REVIEW_ID=""
PARENT_SHA=""
HANDOFF_PATH=""
INPUT_FILE=""
COMMIT_MSG=""
KEEP_FILE=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --ledger)     [ "$#" -ge 2 ] || usage; LEDGER_DIR="$2"; shift 2 ;;
    --mode)       [ "$#" -ge 2 ] || usage; MODE="$2"; shift 2 ;;
    --review-id)  [ "$#" -ge 2 ] || usage; REVIEW_ID="$2"; shift 2 ;;
    --parent-sha) [ "$#" -ge 2 ] || usage; PARENT_SHA="$2"; shift 2 ;;
    --path)       [ "$#" -ge 2 ] || usage; HANDOFF_PATH="$2"; shift 2 ;;
    --file)       [ "$#" -ge 2 ] || usage; INPUT_FILE="$2"; shift 2 ;;
    --message)    [ "$#" -ge 2 ] || usage; COMMIT_MSG="$2"; shift 2 ;;
    --keep-file)  KEEP_FILE=1; shift ;;
    *)            usage ;;
  esac
done

if [ -z "$LEDGER_DIR" ] || [ -z "$MODE" ] || [ -z "$REVIEW_ID" ] || [ -z "$PARENT_SHA" ] || [ -z "$HANDOFF_PATH" ] || [ -z "$INPUT_FILE" ] || [ -z "$COMMIT_MSG" ]; then
  usage
fi

case "$MODE" in
  create|update) ;;
  *)
    echo "错误: 无效的 --mode 参数（仅允许 create|update）: $MODE" >&2
    exit 1
    ;;
esac

if [ ! -d "$LEDGER_DIR" ]; then
  echo "错误: 账本目录不存在: $LEDGER_DIR" >&2
  exit 1
fi
if [ ! -f "$INPUT_FILE" ]; then
  echo "错误: 交接草稿文件不存在: $INPUT_FILE" >&2
  exit 1
fi

INPUT_DIR="$(CDPATH='' cd -- "$(dirname -- "$INPUT_FILE")" >/dev/null && pwd -P)"
INPUT_BASE="$(basename -- "$INPUT_FILE")"
INPUT_ABS="${INPUT_DIR%/}/${INPUT_BASE}"
LEDGER_ABS="$(CDPATH='' cd -- "$LEDGER_DIR" >/dev/null && pwd -P)"

if [ ! -e "$LEDGER_ABS/.git" ]; then
  echo "错误: 指定路径不是独立的 Git 账本仓库根目录（缺少 .git），已保留草稿并中止: $LEDGER_ABS" >&2
  exit 1
fi

case "/$HANDOFF_PATH/" in
  *"/../"*|*"/./"*|*"//"*)
    echo "错误: 非法的账本交接相对路径: $HANDOFF_PATH" >&2
    exit 1
    ;;
esac
case "$HANDOFF_PATH" in
  /*|*\\*)
    echo "错误: 非法的账本交接相对路径: $HANDOFF_PATH" >&2
    exit 1
    ;;
esac
if ! printf '%s' "$PARENT_SHA" | grep -Eq '^[0-9a-f]{40}([0-9a-f]{24})?$'; then
  echo "错误: --parent-sha 必须为 40 位或 64 位小写完整提交 SHA: $PARENT_SHA" >&2
  exit 1
fi

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES

TOPLEVEL_RAW="$(git -C "$LEDGER_ABS" rev-parse --show-toplevel)"
TOPLEVEL_ABS="$(CDPATH='' cd -- "$TOPLEVEL_RAW" >/dev/null && pwd -P)"
if [ "$TOPLEVEL_ABS" != "$LEDGER_ABS" ]; then
  echo "错误: 账本路径与 Git 实际顶层目录不匹配（期望: $LEDGER_ABS，实际: $TOPLEVEL_ABS），已保留草稿并中止" >&2
  exit 1
fi

TARGET_REF="refs/heads/open/$REVIEW_ID"
if ! git -C "$LEDGER_ABS" check-ref-format "$TARGET_REF"; then
  echo "错误: 非法的审查 ID（无法构成有效 Git 分支名）: $REVIEW_ID" >&2
  exit 1
fi

if (git -C "$LEDGER_ABS" show refs/heads/main:SKILL.md 2>/dev/null | grep -E '(create|update) refs/ledger/open/|refs/ledger/open/<review[_]id>' >/dev/null) \
  || (git -C "$LEDGER_ABS" show refs/heads/main:scripts/commit-handoff.ps1 2>/dev/null | grep -E '(create|update) refs/ledger/open/' >/dev/null) \
  || (git -C "$LEDGER_ABS" show refs/heads/main:scripts/commit-handoff.sh 2>/dev/null | grep -E '(create|update) refs/ledger/open/' >/dev/null); then
  echo "错误: 账本主分支 main 仍为旧版 refs/ledger/open/ 协议入口，为防止红蓝双方协议错配，请先更新账本 main 的 SKILL.md、templates/ledger-readme.md 与 scripts/commit-handoff.*（并确保红蓝双方均已升级）后再继续，已保留草稿并中止" >&2
  exit 1
fi

RESOLVED_PARENT="$(git -C "$LEDGER_ABS" rev-parse --verify "${PARENT_SHA}^{commit}")"
if [ "$RESOLVED_PARENT" != "$PARENT_SHA" ]; then
  echo "错误: --parent-sha 必须为完整规范提交 SHA（期望: $RESOLVED_PARENT，传入: $PARENT_SHA）" >&2
  exit 1
fi

TMP_WORK=""
cleanup() {
  if [ -n "$TMP_WORK" ]; then
    rm -rf -- "$TMP_WORK"
  fi
}
trap cleanup EXIT

TMP_DIR="${TMPDIR:-/tmp}"
TMP_WORK="$(mktemp -d "${TMP_DIR%/}/ledger-handoff.XXXXXXXXXX")"
TMP_INDEX="${TMP_WORK}/index"

BLOB_SHA="$(git -C "$LEDGER_ABS" hash-object -w --path="$HANDOFF_PATH" -- "$INPUT_ABS")"
GIT_INDEX_FILE="$TMP_INDEX" git -C "$LEDGER_ABS" read-tree "$RESOLVED_PARENT"
GIT_INDEX_FILE="$TMP_INDEX" git -C "$LEDGER_ABS" update-index --add --cacheinfo "100644,${BLOB_SHA},${HANDOFF_PATH}"
TREE_SHA="$(GIT_INDEX_FILE="$TMP_INDEX" git -C "$LEDGER_ABS" write-tree)"
rm -f -- "$TMP_INDEX"

CHANGED_PATHS="$(git -C "$LEDGER_ABS" -c core.quotepath=false diff-tree --name-only -r "$RESOLVED_PARENT" "$TREE_SHA")"
if [ "$CHANGED_PATHS" != "$HANDOFF_PATH" ]; then
  echo "错误: 账本提交路径校验不符（期望仅包含 $HANDOFF_PATH，实际: $CHANGED_PATHS），已保留草稿并中止" >&2
  exit 1
fi

NEW_COMMIT="$(git -C "$LEDGER_ABS" commit-tree "$TREE_SHA" -p "$RESOLVED_PARENT" -m "$COMMIT_MSG")"

WT_LIST="$(git -C "$LEDGER_ABS" -c core.quotepath=false worktree list --porcelain)"
CURRENT_WT=""
while IFS= read -r line; do
  line="${line%$'\r'}"
  case "$line" in
    "worktree "*)
      CURRENT_WT="${line#worktree }"
      ;;
    "")
      CURRENT_WT=""
      ;;
    "branch $TARGET_REF")
      echo "错误: 账本分支 open/$REVIEW_ID 当前正在 worktree [${CURRENT_WT}] 中检出，请先切回 main 或分离头指针后重试，已保留草稿并中止" >&2
      exit 1
      ;;
  esac
done <<< "$WT_LIST"

case "$MODE" in
  create)
    printf 'verify refs/heads/closed/%s\nverify refs/heads/abandoned/%s\nverify refs/ledger/open/%s\ncreate %s %s\n' \
      "$REVIEW_ID" "$REVIEW_ID" "$REVIEW_ID" "$TARGET_REF" "$NEW_COMMIT" | git -C "$LEDGER_ABS" update-ref --stdin
    ;;
  update)
    printf 'verify refs/heads/closed/%s\nverify refs/heads/abandoned/%s\nverify refs/ledger/open/%s\nupdate %s %s %s\n' \
      "$REVIEW_ID" "$REVIEW_ID" "$REVIEW_ID" "$TARGET_REF" "$NEW_COMMIT" "$RESOLVED_PARENT" | git -C "$LEDGER_ABS" update-ref --stdin
    ;;
esac

if [ "$KEEP_FILE" -eq 0 ]; then
  rm -f -- "$INPUT_ABS"
fi

printf '%s\n' "$NEW_COMMIT"
