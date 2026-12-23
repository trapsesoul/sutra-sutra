#!/bin/sh
# AI Coding Runbook kit 安裝器（Go x React）
# 在「現有專案的 Git 根目錄」執行。只新增檔案；已存在的檔案一律跳過，除非加 --force。
#
#   curl -fsSL https://trapsesoul.github.io/sutra-sutra/kits/ai-coding-runbook/install.sh | sh
#   curl -fsSL https://trapsesoul.github.io/sutra-sutra/kits/ai-coding-runbook/install.sh | sh -s -- --dry-run
#
# 選項：
#   --dry-run    只列出將寫入的檔案，不做任何變更
#   --force      覆寫已存在的同名檔案
#   --hooks      另外註冊 Stop hook：代理每次結束回應時自動檢核漏跑的步驟
#                （只在 .claude/settings.json 不存在時建立；已存在則不修改並說明做法）
#   --uninstall  移除本工具安裝的指令檔（docs/ai-runbook/ 保留不動）
set -eu

BASE_URL="${RUNBOOK_KIT_URL:-https://trapsesoul.github.io/sutra-sutra/kits/ai-coding-runbook}"
DRY_RUN=0
FORCE=0
UNINSTALL=0
HOOKS=0

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --force) FORCE=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --hooks) HOOKS=1 ;;
    *) echo "未知選項：$arg（可用：--dry-run --force --hooks --uninstall）" >&2; exit 64 ;;
  esac
done

if ! root="$(git rev-parse --show-toplevel 2>/dev/null)"; then
  echo "請在 Git 專案內執行（找不到 Git 根目錄）。" >&2
  exit 1
fi
cd "$root"

# 來源路徑:安裝路徑
FILES="
commands/runbook.md:.claude/commands/runbook.md
hooks/runbook-status.sh:.claude/hooks/runbook-status.sh
commands/runbook-audit.md:.claude/commands/runbook-audit.md
commands/runbook-setup.md:.claude/commands/runbook-setup.md
commands/runbook-task.md:.claude/commands/runbook-task.md
commands/runbook-tune.md:.claude/commands/runbook-tune.md
commands/runbook-test-plan.md:.claude/commands/runbook-test-plan.md
commands/runbook-review-go.md:.claude/commands/runbook-review-go.md
commands/runbook-review-react.md:.claude/commands/runbook-review-react.md
commands/runbook-review-pr.md:.claude/commands/runbook-review-pr.md
templates/spec.md:docs/ai-runbook/templates/spec.md
templates/baseline.md:docs/ai-runbook/templates/baseline.md
templates/pr-evidence.md:docs/ai-runbook/templates/pr-evidence.md
templates/feature-map.yaml:docs/ai-runbook/templates/feature-map.yaml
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
  # 只移除內容與套件完全相同的指令檔；你改過的或原本就有的同名檔案一律保留。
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
  if [ -f .claude/settings.json ] && grep -q "runbook-status.sh" .claude/settings.json; then
    echo "注意：.claude/settings.json 仍註冊了 runbook 的 Stop hook，請手動移除該段設定。"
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
  [ "$HOOKS" -eq 1 ] && echo "將註冊  Stop hook（僅在 .claude/settings.json 不存在時建立）"
  echo "dry-run：$written 個檔案將寫入，$skipped 個跳過。未做任何變更。"
  exit 0
fi

echo "完成：寫入 $written 個，跳過 $skipped 個。"

if [ "$HOOKS" -eq 1 ]; then
  if [ ! -e .claude/settings.json ]; then
    curl -fsSL "$BASE_URL/hooks/settings.json" -o .claude/settings.json \
      && echo "已建立 .claude/settings.json 並註冊 Stop hook。"
  elif grep -q "runbook-status.sh" .claude/settings.json; then
    echo "Stop hook 已註冊，未變更 .claude/settings.json。"
  else
    echo ".claude/settings.json 已存在，未修改。請在 Claude Code 執行 /runbook-setup hooks，"
    echo "由代理把 Stop hook 併入既有設定；或自行參考 $BASE_URL/hooks/settings.json"
  fi
fi
cat <<'NEXT'

下一步（在 Claude Code 內，於專案根目錄）：
  /runbook [新需求]              一個指令：自動檢核該跑哪些步驟並依序補齊

個別步驟：
  /runbook-audit                 盤點現況，產生差距報告（不改程式）
  /runbook-setup                 依報告逐項補齊檢查入口與樣板
  /runbook-task <需求>           用 runbook 流程做一個功能
  /runbook-test-plan <承諾或模組> 依風險挑選測試組合並檢查辨識力
  /runbook-review-go <寫入路徑>  審查 Go 交易、冪等與併發
  /runbook-review-react <流程>   審查 React 提交狀態與恢復
  /runbook-review-pr [PR 或分支] 獨立審查 PR：證據、可逆性與爆炸半徑
  /runbook-tune <重複出現的問題> 把提醒變成機器檢查

其他代理：請它「依 .claude/commands/runbook-audit.md 的內容執行」。
NEXT
