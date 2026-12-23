#!/bin/sh
# AI Coding Runbook kit 安裝器
# 在「現有專案的 Git 根目錄」執行。只新增檔案；已存在的檔案一律跳過，除非加 --force。
# 安裝不會啟用任何關卡；啟用請在設定完成後執行 sh .claude/hooks/runbook.sh on。
#
#   curl -fsSL https://trapsesoul.github.io/sutra-sutra/kits/ai-coding-runbook/install.sh | sh
#   curl -fsSL https://trapsesoul.github.io/sutra-sutra/kits/ai-coding-runbook/install.sh | sh -s -- --dry-run
#
# 選項：
#   --dry-run    只列出將寫入的檔案，不做任何變更
#   --force      覆寫已存在的同名檔案
#   --uninstall  關閉流程並移除本工具安裝的指令與腳本（docs/ai-runbook/ 保留不動）
set -eu

BASE_URL="${RUNBOOK_KIT_URL:-https://trapsesoul.github.io/sutra-sutra/kits/ai-coding-runbook}"
DRY_RUN=0
FORCE=0
UNINSTALL=0

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --force) FORCE=1 ;;
    --uninstall) UNINSTALL=1 ;;
    *) echo "未知選項：$arg（可用：--dry-run --force --uninstall）" >&2; exit 64 ;;
  esac
done

if ! root="$(git rev-parse --show-toplevel 2>/dev/null)"; then
  echo "請在 Git 專案內執行（找不到 Git 根目錄）。" >&2
  exit 1
fi
cd "$root"

# 來源路徑:安裝路徑
FILES="
hooks/runbook.sh:.claude/hooks/runbook.sh
commands/runbook.md:.claude/commands/runbook.md
commands/runbook-audit.md:.claude/commands/runbook-audit.md
commands/runbook-setup.md:.claude/commands/runbook-setup.md
commands/runbook-loop.md:.claude/commands/runbook-loop.md
commands/runbook-review-go.md:.claude/commands/runbook-review-go.md
commands/runbook-review-react.md:.claude/commands/runbook-review-react.md
templates/baseline.md:docs/ai-runbook/templates/baseline.md
templates/pr-evidence.md:docs/ai-runbook/templates/pr-evidence.md
templates/check.mk:docs/ai-runbook/templates/check.mk
"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# 全部下載成功才開始變更，避免做到一半。
for pair in $FILES; do
  src="${pair%%:*}"
  mkdir -p "$tmp/$(dirname "$src")"
  if ! curl -fsSL "$BASE_URL/$src" -o "$tmp/$src"; then
    echo "下載失敗：$BASE_URL/$src（未變更任何檔案）" >&2
    exit 1
  fi
done

if [ "$UNINSTALL" -eq 1 ]; then
  # 先關閉流程並移除 git hooks，再刪檔。
  if [ -f .claude/hooks/runbook.sh ]; then
    if [ "$DRY_RUN" -eq 1 ]; then echo "將關閉  自動流程並移除本工具的 git hooks"
    else sh .claude/hooks/runbook.sh off || true; fi
  fi
  # 只移除內容與套件完全相同的檔案；你改過的或原本就有的同名檔案一律保留。
  for pair in $FILES; do
    src="${pair%%:*}"
    dest="${pair#*:}"
    case "$dest" in
      .claude/commands/*|.claude/hooks/*)
        [ -f "$dest" ] || continue
        if ! cmp -s "$tmp/$src" "$dest"; then
          echo "保留    $dest（內容與套件不同）"
        elif [ "$DRY_RUN" -eq 1 ]; then
          echo "將移除  $dest"
        else
          rm -f "$dest"
          echo "已移除  $dest"
        fi
        ;;
    esac
  done
  echo "docs/ai-runbook/ 保留不動；確認不需要後請自行刪除。"
  if [ -f .claude/settings.json ] && grep -q "runbook.sh hook" .claude/settings.json; then
    echo "注意：.claude/settings.json 仍註冊了 runbook 的三個 hook，請手動移除該段設定。"
  fi
  exit 0
fi

written=0
skipped=0
for pair in $FILES; do
  src="${pair%%:*}"
  dest="${pair#*:}"
  if [ -e "$dest" ] && [ "$FORCE" -eq 0 ]; then
    echo "跳過    $dest（已存在）"
    skipped=$((skipped + 1))
    continue
  fi
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "將寫入  $dest"
  else
    mkdir -p "$(dirname "$dest")"
    cp "$tmp/$src" "$dest"
    echo "已寫入  $dest"
  fi
  written=$((written + 1))
done

echo
if [ "$DRY_RUN" -eq 1 ]; then
  echo "dry-run：$written 個檔案將寫入，$skipped 個跳過。未做任何變更。"
  exit 0
fi

echo "完成：寫入 $written 個，跳過 $skipped 個。關卡尚未啟用。"
cat <<'NEXT'

下一步（在 Claude Code 內，於專案根目錄）：
  /runbook-audit     盤點現有檢查與基線（只讀）
  /runbook-setup     建立三層檢查與 checks.conf，並啟用 commit／push 關卡

之後：
  /runbook           補齊目前變更尚未通過的檢查
  /runbook on|off    啟用或關閉自動流程（等同 sh .claude/hooks/runbook.sh on|off）
  /runbook status    查看狀態

從票務開始的全自動模式：
  /runbook-loop <票號>           實作並驗證到通過，把證據留言回票上，再轉成待測

有不能重複執行的寫入路徑時：
  /runbook-review-go <路徑>      審查 Go 交易、冪等與併發
  /runbook-review-react <流程>   審查 React 提交狀態與恢復
NEXT
