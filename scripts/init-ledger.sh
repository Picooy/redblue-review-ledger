#!/usr/bin/env bash
set -euo pipefail
unset CDPATH

if [ "$#" -ne 1 ]; then
  echo "用法: $0 <新账本目录路径>" >&2
  exit 1
fi

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES

DEST="$1"
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null && pwd -P)"
TEMPLATE_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/.." >/dev/null && pwd -P)"

PROTOCOL_TEMPLATE_FILES=(
  "closure.md"
  "ledger-readme.md"
  "request.md"
  "result.md"
  "review.md"
)

PROTOCOL_SCRIPT_FILES=(
  "commit-handoff.ps1"
  "commit-handoff.sh"
)

EXPECTED_FILES=(
  ".gitattributes"
  "README.md"
  "SKILL.md"
  "scripts/commit-handoff.ps1"
  "scripts/commit-handoff.sh"
  "templates/closure.md"
  "templates/ledger-readme.md"
  "templates/request.md"
  "templates/result.md"
  "templates/review.md"
)

for req_src in "$TEMPLATE_ROOT/.gitattributes" "$TEMPLATE_ROOT/SKILL.md"; do
  if [ ! -f "$req_src" ]; then
    echo "错误: 模板源目录缺少必需的协议文件，已中止初始化: $req_src" >&2
    exit 1
  fi
done
for tpl_name in "${PROTOCOL_TEMPLATE_FILES[@]}"; do
  if [ ! -f "$TEMPLATE_ROOT/templates/$tpl_name" ]; then
    echo "错误: 模板源目录缺少必需的协议文件，已中止初始化: $TEMPLATE_ROOT/templates/$tpl_name" >&2
    exit 1
  fi
done
for script_name in "${PROTOCOL_SCRIPT_FILES[@]}"; do
  if [ ! -f "$TEMPLATE_ROOT/scripts/$script_name" ]; then
    echo "错误: 模板源目录缺少必需的协议文件，已中止初始化: $TEMPLATE_ROOT/scripts/$script_name" >&2
    exit 1
  fi
done

if [ -L "$DEST" ]; then
  echo "错误: 目标路径是符号链接，为防止误覆盖已中止: $DEST" >&2
  exit 1
fi

CREATED_DIR=0
if [ -e "$DEST" ]; then
  if [ ! -d "$DEST" ]; then
    echo "错误: 目标路径已存在且不是目录，为防止误覆盖已中止: $DEST" >&2
    exit 1
  fi
  if ! DIR_ENTRIES="$(ls -A -- "$DEST")"; then
    echo "错误: 无法枚举目标目录内容，为防止误覆盖已中止: $DEST" >&2
    exit 1
  fi
  if [ -n "$DIR_ENTRIES" ]; then
    echo "错误: 目标路径已存在且非空，为防止误覆盖已中止: $DEST" >&2
    exit 1
  fi
else
  mkdir -p -- "$DEST"
  CREATED_DIR=1
fi

DEST_ABS="$(CDPATH='' cd -- "$DEST" >/dev/null && pwd -P)"

if ! git -C "$DEST_ABS" init -q -b main 2>/dev/null; then
  if ! git -C "$DEST_ABS" init -q; then
    if [ "$CREATED_DIR" -eq 1 ]; then
      rmdir -- "$DEST_ABS" 2>/dev/null || true
    fi
    echo "错误: Git 仓库初始化失败，已中止以保护外层仓库: $DEST_ABS" >&2
    exit 1
  fi
  git -C "$DEST_ABS" symbolic-ref HEAD refs/heads/main
fi

GIT_DIR_REL="$(git -C "$DEST_ABS" rev-parse --git-dir)"
TOPLEVEL_RAW="$(git -C "$DEST_ABS" rev-parse --show-toplevel)"
TOPLEVEL_ABS="$(CDPATH='' cd -- "$TOPLEVEL_RAW" >/dev/null && pwd -P)"
if [ ! -f "$DEST_ABS/.git/HEAD" ] || [ "$GIT_DIR_REL" != ".git" ] || [ "$TOPLEVEL_ABS" != "$DEST_ABS" ]; then
  echo "错误: Git 独立仓库边界校验失败，已中止以保护外层仓库: $DEST_ABS" >&2
  exit 1
fi

mkdir -p -- "$DEST_ABS/templates" "$DEST_ABS/scripts"
cp -- "$TEMPLATE_ROOT/.gitattributes" "$DEST_ABS/.gitattributes"
cp -- "$TEMPLATE_ROOT/SKILL.md" "$DEST_ABS/SKILL.md"
for tpl_name in "${PROTOCOL_TEMPLATE_FILES[@]}"; do
  cp -- "$TEMPLATE_ROOT/templates/$tpl_name" "$DEST_ABS/templates/$tpl_name"
done
for script_name in "${PROTOCOL_SCRIPT_FILES[@]}"; do
  cp -- "$TEMPLATE_ROOT/scripts/$script_name" "$DEST_ABS/scripts/$script_name"
done
cp -- "$TEMPLATE_ROOT/templates/ledger-readme.md" "$DEST_ABS/README.md"

if [ -z "$(git -C "$DEST_ABS" config user.name || true)" ]; then
  git -C "$DEST_ABS" config --local user.name "Review Ledger"
fi
if [ -z "$(git -C "$DEST_ABS" config user.email || true)" ]; then
  git -C "$DEST_ABS" config --local user.email "review-ledger@example.invalid"
fi

if [ -r /dev/urandom ]; then
  LEDGER_ID="$(LC_ALL=C od -An -N6 -tx1 /dev/urandom | tr -d ' \t\r\n')"
else
  LEDGER_ID="$(printf '%s-%s-%s' "$DEST_ABS" "$$" "$(date +%s)" | git hash-object --stdin | cut -c1-12)"
fi
git -C "$DEST_ABS" config --local review.ledgerId "$LEDGER_ID"

git -C "$DEST_ABS" add -f -- "${EXPECTED_FILES[@]}"
git -C "$DEST_ABS" commit -q -m "Initialize review ledger"

EXPECTED_LIST="$(printf '%s\n' "${EXPECTED_FILES[@]}" | LC_ALL=C sort)"
COMMITTED_LIST="$(git -C "$DEST_ABS" ls-tree -r --name-only HEAD | LC_ALL=C sort)"
if [ "$COMMITTED_LIST" != "$EXPECTED_LIST" ]; then
  echo "错误: 初始提交文件清单校验失败: $DEST_ABS" >&2
  exit 1
fi

echo "已创建干净的审查账本仓库: $DEST_ABS"
echo ""
echo "在红蓝两个独立会话（不同 Agent 或同一工具的两个新对话）中发送以下提示即可接入："
echo "  审查账本路径是 $DEST_ABS ，请先阅读其中的 SKILL.md，后续红蓝对抗审查按该规范执行。"
