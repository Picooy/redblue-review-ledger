#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "用法: $0 <新账本目录路径>" >&2
  exit 1
fi

DEST="$1"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATE_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

if [ -e "$DEST" ]; then
  if [ ! -d "$DEST" ] || [ -n "$(ls -A "$DEST" 2>/dev/null)" ]; then
    echo "错误: 目标路径已存在且非空，为防止误覆盖已中止: $DEST" >&2
    exit 1
  fi
else
  mkdir -p "$DEST"
fi

DEST_ABS="$(cd "$DEST" && pwd)"

cp "$TEMPLATE_ROOT/.gitattributes" "$DEST_ABS/.gitattributes"
cp "$TEMPLATE_ROOT/SKILL.md" "$DEST_ABS/SKILL.md"
cp -R "$TEMPLATE_ROOT/templates" "$DEST_ABS/templates"
cp "$TEMPLATE_ROOT/templates/ledger-readme.md" "$DEST_ABS/README.md"

if ! git -C "$DEST_ABS" init -b main >/dev/null 2>&1; then
  git -C "$DEST_ABS" init >/dev/null
  git -C "$DEST_ABS" symbolic-ref HEAD refs/heads/main
fi

if [ -z "$(git -C "$DEST_ABS" config user.name || true)" ]; then
  git -C "$DEST_ABS" config user.name "Review Ledger"
fi
if [ -z "$(git -C "$DEST_ABS" config user.email || true)" ]; then
  git -C "$DEST_ABS" config user.email "review-ledger@example.invalid"
fi

git -C "$DEST_ABS" add .
git -C "$DEST_ABS" commit -m "Initialize review ledger" >/dev/null

echo "已创建干净的审查账本仓库: $DEST_ABS"
echo ""
echo "在红蓝两个独立会话（不同 Agent 或同一工具的两个新对话）中发送以下提示即可接入："
echo "  审查账本路径是 $DEST_ABS ，请先阅读其中的 SKILL.md，后续红蓝对抗审查按该规范执行。"
