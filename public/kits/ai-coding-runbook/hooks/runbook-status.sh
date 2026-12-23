#!/bin/sh
# Runbook 狀態檢核：判斷哪些步驟該跑、哪些已經跑過。
#
#   runbook-status.sh            列出每個步驟的狀態
#   runbook-status.sh check      執行 docs/ai-runbook/check-command 記錄的檢查入口，通過才記為完成
#   runbook-status.sh mark STEP  把 review-go / review-react / review-pr 記為已對目前內容完成
#   runbook-status.sh hook       給 Claude Code 的 Stop hook 使用
#
# 「已完成」綁定檔案內容：相關檔案再被修改，該步驟會自動回到 TODO。
# 完成紀錄存在 .git 底下，不進版控、不跨機器。
# 寫入路徑的偵測是關鍵字比對，可能誤報或漏報；它是提醒，不是審查本身。
# 環境變數 RUNBOOK_HOOK=off 可暫時停用 hook。
set -u

root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "不在 Git 專案內。" >&2; exit 1; }
cd "$root" || exit 1

state_dir="$(git rev-parse --git-path runbook)"
check_cmd_file="docs/ai-runbook/check-command"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# --- 比較基準：與預設分支的分歧點；找不到就只看未提交的變更 ---
base=""
for ref in "$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" origin/main origin/master main master; do
  [ -n "$ref" ] || continue
  if git rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then
    base="$(git merge-base HEAD "$ref" 2>/dev/null)" && [ -n "$base" ] && break
  fi
done
[ -n "$base" ] || base="$(git rev-parse -q --verify HEAD 2>/dev/null || true)"

# --- 變更檔案（相對於基準，含未提交與未追蹤），只留仍存在的檔案 ---
{
  [ -n "$base" ] && git diff --name-only --diff-filter=ACMR "$base" 2>/dev/null
  git ls-files --others --exclude-standard 2>/dev/null
} | sort -u | while IFS= read -r f; do [ -f "$f" ] && printf '%s\n' "$f"; done > "$tmp/all"

TEST_RE='(_test\.go|\.(test|spec)\.[jt]sx?)$|(^|/)(e2e|tests?|__tests__)/'
grep -E '\.(go|sql|ts|tsx|js|jsx|mjs|cjs)$|(^|/)(go\.mod|go\.sum|package\.json)$' "$tmp/all" > "$tmp/code" || true
grep -E "$TEST_RE" "$tmp/code" > "$tmp/tests" || true
grep -vE "$TEST_RE" "$tmp/code" > "$tmp/src" || true
grep -E '^docs/specs/' "$tmp/all" > "$tmp/specs" || true

matching() { # $1=副檔名 regex  $2=內容 regex
  grep -E "$1" "$tmp/src" | while IFS= read -r f; do
    grep -qE "$2" -- "$f" 2>/dev/null && printf '%s\n' "$f"
  done
}
matching '\.(go|sql)$' 'BeginTx|\.Begin\(|sql\.Tx|pgx\.Tx|INSERT INTO|UPDATE [A-Za-z_."]+ SET|DELETE FROM|[Ii]dempoten' > "$tmp/go_write"
matching '\.(ts|tsx|js|jsx)$' "useMutation|onSubmit|[Ii]dempoten|method:[[:space:]]*[\"'](POST|PUT|PATCH|DELETE)" > "$tmp/web_write"

fingerprint() { # $1=檔案清單
  if [ ! -s "$1" ]; then echo none; return; fi
  { cat "$1"; git hash-object --stdin-paths < "$1"; } | git hash-object --stdin
}
is_done() { # $1=步驟 $2=指紋
  [ -f "$state_dir/$1" ] && [ "$(cat "$state_dir/$1")" = "$2" ]
}
record() { mkdir -p "$state_dir" && printf '%s\n' "$2" > "$state_dir/$1"; }

fp_code="$(fingerprint "$tmp/code")"
fp_go="$(fingerprint "$tmp/go_write")"
fp_web="$(fingerprint "$tmp/web_write")"

check_cmd=""
[ -f "$check_cmd_file" ] && check_cmd="$(grep -vE '^[[:space:]]*(#|$)' "$check_cmd_file" | head -n 1)"

# --- 各步驟狀態：TODO 必須處理；HINT 建議；DONE；N/A 不適用 ---
: > "$tmp/report"
row() { printf '%-13s %-5s %s\n' "$1" "$2" "$3" >> "$tmp/report"; }

if [ -f docs/ai-runbook/audit.md ]; then row audit DONE "docs/ai-runbook/audit.md"
else row audit TODO "尚未盤點：/runbook-audit"; fi

if [ -n "$check_cmd" ]; then row setup DONE "檢查入口：$check_cmd"
else row setup TODO "尚未記錄檢查入口：/runbook-setup check-entry（會寫入 $check_cmd_file）"; fi

if [ ! -s "$tmp/code" ]; then
  row check N/A "相對於基準沒有程式變更"
  row spec N/A "-"; row test-plan N/A "-"; row review-go N/A "-"; row review-react N/A "-"; row review-pr N/A "-"
else
  if [ -z "$check_cmd" ]; then row check HINT "有程式變更，但沒有可執行的檢查入口"
  elif is_done check "$fp_code"; then row check DONE "檢查入口已在目前內容上通過"
  else row check TODO "程式有變更且尚未通過檢查：sh .claude/hooks/runbook-status.sh check"; fi

  if [ -s "$tmp/specs" ]; then row spec DONE "$(head -n 1 "$tmp/specs")"
  else row spec HINT "有程式變更但 docs/specs/ 沒有對應變更；確認是否需要規格"; fi

  if [ ! -s "$tmp/src" ]; then row test-plan N/A "只改了測試"
  elif [ -s "$tmp/tests" ]; then row test-plan DONE "本次變更含測試檔"
  else row test-plan HINT "改了程式但沒有任何測試檔變更：/runbook-test-plan"; fi

  if [ ! -s "$tmp/go_write" ]; then row review-go N/A "沒有偵測到 Go／SQL 寫入路徑變更"
  elif is_done review-go "$fp_go"; then row review-go DONE "已審查目前內容"
  else row review-go TODO "寫入路徑有變更：/runbook-review-go $(tr '\n' ' ' < "$tmp/go_write")"; fi

  if [ ! -s "$tmp/web_write" ]; then row review-react N/A "沒有偵測到前端提交流程變更"
  elif is_done review-react "$fp_web"; then row review-react DONE "已審查目前內容"
  else row review-react TODO "提交流程有變更：/runbook-review-react $(tr '\n' ' ' < "$tmp/web_write")"; fi

  if is_done review-pr "$fp_code"; then row review-pr DONE "已獨立審查目前內容"
  else row review-pr HINT "交付前需由獨立的工作階段或 subagent 審查：/runbook-review-pr"; fi
fi
row tune HINT "無法自動判斷；同一個錯誤或 review 意見出現第二次時執行 /runbook-tune"

case "${1:-status}" in
  status)
    cat "$tmp/report"
    ;;

  check)
    [ -n "$check_cmd" ] || { echo "BLOCKED: $check_cmd_file 不存在或是空的，請先執行 /runbook-setup check-entry" >&2; exit 2; }
    echo "執行：$check_cmd"
    sh -c "$check_cmd"; rc=$?
    if [ "$rc" -ne 0 ]; then echo "檢查未通過（exit $rc），未記為完成。" >&2; exit "$rc"; fi
    # 檢查可能改動檔案（formatter 等），以執行後的內容為準。
    exec sh "$0" _record_check
    ;;

  _record_check)
    record check "$fp_code"
    echo "檢查通過，已記錄。"
    ;;

  mark)
    case "${2:-}" in
      review-go) record review-go "$fp_go" ;;
      review-react) record review-react "$fp_web" ;;
      review-pr) record review-pr "$fp_code" ;;
      *) echo "用法：runbook-status.sh mark review-go|review-react|review-pr" >&2; exit 64 ;;
    esac
    echo "已記錄 $2（綁定目前檔案內容）。"
    ;;

  hook)
    [ "${RUNBOOK_HOOK:-on}" = "off" ] && exit 0
    input="$(cat 2>/dev/null || true)"
    # 已經因為本 hook 而繼續過一次，就放行，避免迴圈。
    printf '%s' "$input" | grep -Eq '"stop_hook_active"[[:space:]]*:[[:space:]]*true' && exit 0
    grep -Eq '^(check|review-go|review-react)[[:space:]]+TODO' "$tmp/report" || exit 0
    msg="$(grep -E '[[:space:]](TODO|HINT)[[:space:]]' "$tmp/report" | grep -v '^tune' \
      | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\t' ' ' | awk '{printf "%s\\n", $0}')"
    printf '{"decision":"block","reason":"Runbook 尚有未完成的步驟。請依 .claude/commands/runbook.md 處理 TODO 項目後再結束；無法完成的項目請明確回報為 BLOCKED 並說明原因，不要略過。\\n\\n%s"}\n' "$msg"
    ;;

  *)
    echo "用法：runbook-status.sh [status|check|mark STEP|hook]" >&2
    exit 64
    ;;
esac
