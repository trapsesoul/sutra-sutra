#!/bin/sh
# Runbook 自動化工作流程：commit 與 push 前的必要檢查。
#
#   runbook.sh status            目前狀態：是否啟用、關卡接在哪裡、各項檢查結果
#   runbook.sh on                啟用（需先在 docs/ai-runbook/checks.conf 設定 commit 與 push）
#   runbook.sh off               關閉並移除本工具安裝的 git hooks
#   runbook.sh run TIER          執行某一層檢查並記錄結果；TIER = commit | push | deep
#   runbook.sh mark STEP         記錄審查完成；STEP = review-go | review-react
#   runbook.sh gate commit|push  關卡本體（由 git hooks 呼叫，也可手動執行）
#   runbook.sh ready             交付檢核：全部通過、已提交、已推送才回傳 0（不受開關影響）
#   runbook.sh hook EVENT        Claude Code hooks 入口；EVENT = session | pretool | stop
#   runbook.sh settings          印出要併入 .claude/settings.json 的設定
#
# 檢查結果綁定檔案內容：通過之後再修改相關檔案，結果自動失效。
# 紀錄與開關存在 .git 底下，只在本機有效；CI 仍是最後一道關卡。
set -u

root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "不在 Git 專案內。" >&2; exit 1; }
cd "$root" || exit 1

SELF=".claude/hooks/runbook.sh"
CONF="docs/ai-runbook/checks.conf"
MARK="runbook-gate"
state_dir="$(git rev-parse --git-path runbook)"
hooks_dir="$(git rev-parse --git-path hooks)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

enabled() { [ -f "$state_dir/enabled" ]; }
conf() { [ -f "$CONF" ] && sed -n "s/^$1=//p" "$CONF" | head -n 1; }
say() { printf '%s\n' "$*" >&2; }

# ---------- 變更範圍 ----------
base=""
for ref in "$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" origin/main origin/master main master; do
  [ -n "$ref" ] || continue
  if git rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then
    base="$(git merge-base HEAD "$ref" 2>/dev/null)" && [ -n "$base" ] && break
  fi
done
[ -n "$base" ] || base="$(git rev-parse -q --verify HEAD 2>/dev/null || true)"

CODE_RE='\.(go|sql|ts|tsx|js|jsx|mjs|cjs)$|(^|/)(go\.mod|go\.sum|package\.json)$'
TEST_RE='(_test\.go|\.(test|spec)\.[jt]sx?)$|(^|/)(e2e|tests?|__tests__)/'

{
  [ -n "$base" ] && git diff --name-only --diff-filter=ACMR "$base" 2>/dev/null
  git ls-files --others --exclude-standard 2>/dev/null
} | sort -u | while IFS= read -r f; do [ -f "$f" ] && printf '%s\n' "$f"; done > "$tmp/all"
grep -E "$CODE_RE" "$tmp/all" > "$tmp/code" || true
grep -vE "$TEST_RE" "$tmp/code" > "$tmp/src" || true

matching() { # $1=副檔名 regex  $2=內容 regex
  grep -E "$1" "$tmp/src" | while IFS= read -r f; do
    grep -qE "$2" -- "$f" 2>/dev/null && printf '%s\n' "$f"
  done
}
# 寫入路徑以關鍵字偵測，會誤報也會漏報。
matching '\.(go|sql)$' 'BeginTx|\.Begin\(|sql\.Tx|pgx\.Tx|INSERT INTO|UPDATE [A-Za-z_."]+ SET|DELETE FROM|[Ii]dempoten' > "$tmp/go_write"
matching '\.(ts|tsx|js|jsx)$' "useMutation|onSubmit|[Ii]dempoten|method:[[:space:]]*[\"'](POST|PUT|PATCH|DELETE)" > "$tmp/web_write"
cat "$tmp/go_write" "$tmp/web_write" > "$tmp/write"
grep -E '\.sql$|(^|/)migrations?/' "$tmp/all" >> "$tmp/write" || true

fingerprint() {
  if [ ! -s "$1" ]; then echo none; return; fi
  { cat "$1"; git hash-object --stdin-paths < "$1"; } | git hash-object --stdin
}
fp_code="$(fingerprint "$tmp/code")"
fp_go="$(fingerprint "$tmp/go_write")"
fp_web="$(fingerprint "$tmp/web_write")"
is_done() { [ -f "$state_dir/$1" ] && [ "$(cat "$state_dir/$1")" = "$2" ]; }
record() { mkdir -p "$state_dir" && printf '%s\n' "$2" > "$state_dir/$1"; }

# ---------- 執行一層檢查 ----------
# 回傳：0 通過；2 BLOCKED（缺環境）；3 未設定；其他 失敗
run_tier() {
  tier="$1"
  cmd="$(conf "$tier")"
  [ -n "$cmd" ] || return 3
  if is_done "$tier" "$fp_code"; then say "  $tier：已在目前內容上通過（略過重跑）"; return 0; fi
  # push 層是 commit 層的超集合；push 通過即視為 commit 通過。
  if [ "$tier" = commit ] && is_done push "$fp_code"; then say "  commit：push 層已通過（略過）"; return 0; fi
  say "  $tier：執行 $cmd"
  sh -c "$cmd" >&2; rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  # 檢查可能改動檔案（formatter 等），以執行後的內容為準。
  sh "$SELF" _record "$tier"
  return 0
}

# ---------- 暫存區衛生檢查（commit 前） ----------
staged_hygiene() {
  bad=0
  git diff --cached --name-only --diff-filter=ACMR > "$tmp/staged"
  # 排除本腳本自身（它含有下列樣式字串）。
  git diff --cached -U0 --diff-filter=ACMR -- . ":(exclude)$SELF" | grep -E '^\+' | grep -vE '^\+\+\+ ' > "$tmp/added" || true

  hits="$(grep -E '(^|/)\.env(\.[^/]*)?$|\.(pem|p12|pfx|key)$|(^|/)id_(rsa|ed25519|ecdsa)$' "$tmp/staged" | grep -vE '\.env\.(example|sample|template)$' || true)"
  if [ -n "$hits" ]; then say "✗ 可能含秘密的檔案被加入暫存區："; say "$hits"; bad=1; fi

  if grep -qE -e '-----BEGIN [A-Z ]*PRIVATE KEY-----' -e 'AKIA[0-9A-Z]{16}' -e 'gh[pousr]_[A-Za-z0-9]{36}' -e 'sk-ant-[A-Za-z0-9_-]{20}' -e 'xox[baprs]-[A-Za-z0-9-]{10}' "$tmp/added"; then
    say "✗ 新增的內容中有疑似金鑰或 token 的字串。"; bad=1
  fi
  if grep -qE '^\+(<<<<<<<|>>>>>>>) ' "$tmp/added"; then say "✗ 新增的內容中有未解決的合併衝突標記。"; bad=1; fi
  if grep -qE '(describe|it|test)\.only\(|(^|[^A-Za-z_])f(describe|it)\(' "$tmp/added"; then
    say "✗ 新增了 .only／fdescribe／fit：其他測試會被無聲跳過。"; bad=1
  fi
  weak="$(grep -cE 't\.Skip\(|\.skip\(|eslint-disable|@ts-ignore|@ts-nocheck|//[[:space:]]*nolint' "$tmp/added" || true)"
  if [ "${weak:-0}" -gt 0 ]; then
    say "! 注意：新增了 $weak 處跳過測試或停用規則（skip／eslint-disable／@ts-ignore／nolint）。請在 commit 訊息或 PR 說明理由。"
  fi
  return "$bad"
}

git_shim() { # $1=hook 名稱  $2=gate 參數
  cat <<EOF
#!/bin/sh
# $MARK：由 $SELF 管理，請用「sh $SELF off」移除。
root="\$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
[ -f "\$root/$SELF" ] || exit 0
exec sh "\$root/$SELF" gate $2
EOF
}

settings_json() {
  cat <<'EOF'
{
  "hooks": {
    "SessionStart": [
      { "hooks": [ { "type": "command", "command": "sh \"$CLAUDE_PROJECT_DIR\"/.claude/hooks/runbook.sh hook session", "timeout": 10 } ] }
    ],
    "PreToolUse": [
      { "matcher": "Bash", "hooks": [ { "type": "command", "command": "sh \"$CLAUDE_PROJECT_DIR\"/.claude/hooks/runbook.sh hook pretool", "timeout": 10 } ] }
    ],
    "Stop": [
      { "hooks": [ { "type": "command", "command": "sh \"$CLAUDE_PROJECT_DIR\"/.claude/hooks/runbook.sh hook stop", "timeout": 30 } ] }
    ]
  }
}
EOF
}

wired() { [ -f "$hooks_dir/$1" ] && grep -q "$MARK" "$hooks_dir/$1"; }
claude_wired() { [ -f .claude/settings.json ] && grep -q "runbook.sh hook" .claude/settings.json; }

tier_state() { # $1=層
  if [ -z "$(conf "$1")" ]; then echo "未設定"
  elif [ ! -s "$tmp/code" ]; then echo "不適用（沒有程式變更）"
  elif is_done "$1" "$fp_code" || { [ "$1" = commit ] && is_done push "$fp_code"; }; then echo "PASS（目前內容）"
  else echo "TODO"; fi
}
review_state() { # $1=步驟 $2=清單 $3=指紋
  if [ ! -s "$2" ]; then echo "不適用"
  elif is_done "$1" "$3"; then echo "DONE（目前內容）"
  else echo "TODO：$(tr '\n' ' ' < "$2")"; fi
}

case "${1:-status}" in
  status)
    if enabled; then echo "自動流程：啟用"; else echo "自動流程：關閉（sh $SELF on 啟用）"; fi
    printf '  git pre-commit：%s\n' "$(wired pre-commit && echo 已接上 || echo 未接上)"
    printf '  git pre-push  ：%s\n' "$(wired pre-push && echo 已接上 || echo 未接上)"
    printf '  Claude hooks  ：%s\n' "$(claude_wired && echo 已註冊 || echo 未註冊)"
    echo "檢查設定（$CONF）："
    for t in commit push deep; do printf '  %-6s = %s\n' "$t" "$(c="$(conf "$t")"; echo "${c:-（未設定）}")"; done
    echo "目前變更（相對於預設分支）："
    printf '  commit 層     ：%s\n' "$(tier_state commit)"
    printf '  push 層       ：%s\n' "$(tier_state push)"
    printf '  deep 層       ：%s\n' "$( [ -s "$tmp/write" ] && tier_state deep || echo '不適用（未觸及寫入路徑或 migration）')"
    printf '  review-go     ：%s\n' "$(review_state review-go "$tmp/go_write" "$fp_go")"
    printf '  review-react  ：%s\n' "$(review_state review-react "$tmp/web_write" "$fp_web")"
    ;;

  on)
    if [ -z "$(conf commit)" ] || [ -z "$(conf push)" ]; then
      say "無法啟用：$CONF 需要先設定 commit= 與 push= 兩個檢查指令。"
      say "請執行 /runbook-setup，或手動建立，例如："
      say "  commit=make lint-fast"
      say "  push=make check"
      say "  deep=make integration"
      exit 2
    fi
    mkdir -p "$state_dir" && : > "$state_dir/enabled"
    if [ -n "$(git config --get core.hooksPath 2>/dev/null)" ]; then
      echo "偵測到 core.hooksPath（例如 husky），不修改你的 hooks。請在既有的 hook 中加入："
      echo "  pre-commit：sh $SELF gate commit"
      echo "  pre-push  ：sh $SELF gate push"
    else
      mkdir -p "$hooks_dir"
      for pair in pre-commit:commit pre-push:push; do
        h="${pair%%:*}"; g="${pair#*:}"
        if [ -f "$hooks_dir/$h" ] && ! wired "$h"; then
          echo "已存在自訂的 $h hook，未覆寫。請在其中加入：sh $SELF gate $g"
        else
          git_shim "$h" "$g" > "$hooks_dir/$h" && chmod +x "$hooks_dir/$h" && echo "已接上 git $h"
        fi
      done
    fi
    if claude_wired; then echo "Claude hooks 已註冊。"
    elif [ ! -e .claude/settings.json ]; then
      mkdir -p .claude && settings_json > .claude/settings.json && echo "已建立 .claude/settings.json 並註冊 Claude hooks。"
    else
      echo "NEEDS_MERGE：.claude/settings.json 已存在，未修改。請把「sh $SELF settings」的輸出併入其中（保留既有設定）。"
    fi
    echo "已啟用。"
    ;;

  off)
    rm -f "$state_dir/enabled"
    for h in pre-commit pre-push; do
      if wired "$h" && [ -z "$(git config --get core.hooksPath 2>/dev/null)" ]; then rm -f "$hooks_dir/$h" && echo "已移除 git $h"; fi
    done
    echo "已關閉。Claude hooks 的註冊保留在 .claude/settings.json，但關閉期間不會有任何動作。"
    ;;

  settings) settings_json ;;

  run)
    t="${2:-}"
    case "$t" in commit|push|deep) ;; *) say "用法：runbook.sh run commit|push|deep"; exit 64 ;; esac
    run_tier "$t"; rc=$?
    case "$rc" in
      0) echo "$t：PASS" ;;
      2) echo "$t：BLOCKED（缺少必要環境，未記為通過）"; exit 2 ;;
      3) echo "$t：NOT RUN（$CONF 未設定 $t=）"; exit 3 ;;
      *) echo "$t：FAIL（exit $rc）"; exit "$rc" ;;
    esac
    ;;

  _record) record "$2" "$fp_code" ;;

  mark)
    case "${2:-}" in
      review-go) record review-go "$fp_go" ;;
      review-react) record review-react "$fp_web" ;;
      *) say "用法：runbook.sh mark review-go|review-react"; exit 64 ;;
    esac
    echo "已記錄 $2（綁定目前檔案內容）。"
    ;;

  gate)
    enabled || exit 0
    case "${2:-}" in
      commit)
        say "Runbook commit 關卡"
        staged_hygiene || { say "✗ commit 已擋下：請先處理上述問題。"; exit 1; }
        if ! grep -qE "$CODE_RE" "$tmp/staged"; then say "✓ 沒有程式檔案變更，略過檢查。"; exit 0; fi
        if [ -n "$(git diff --name-only | grep -E "$CODE_RE" || true)" ]; then
          say "! 注意：有未加入暫存區的程式變更；檢查對象是工作目錄，可能與本次 commit 內容不同。"
        fi
        run_tier commit; rc=$?
        if [ "$rc" -ne 0 ]; then say "✗ commit 已擋下：commit 層檢查未通過（exit $rc）。"; exit 1; fi
        say "✓ commit 層通過。"
        ;;
      push)
        say "Runbook push 關卡"
        if [ ! -s "$tmp/code" ]; then say "✓ 相對於預設分支沒有程式變更。"; exit 0; fi
        fail=0
        dirty="$(git status --porcelain --untracked-files=no | cut -c4- | grep -E "$CODE_RE" || true)"
        if [ -n "$dirty" ]; then
          say "✗ 有未提交的程式變更，推送的內容會與被檢查的不同："; say "$dirty"; fail=1
        fi
        run_tier push; rc=$?
        if [ "$rc" -ne 0 ]; then say "✗ push 層檢查未通過（exit $rc）。"; fail=1; else say "✓ push 層通過。"; fi
        if [ -s "$tmp/go_write" ] && ! is_done review-go "$fp_go"; then
          say "✗ Go／SQL 寫入路徑有變更但尚未審查：/runbook-review-go $(tr '\n' ' ' < "$tmp/go_write")"; fail=1
        fi
        if [ -s "$tmp/web_write" ] && ! is_done review-react "$fp_web"; then
          say "✗ 前端提交流程有變更但尚未審查：/runbook-review-react $(tr '\n' ' ' < "$tmp/web_write")"; fail=1
        fi
        if [ -s "$tmp/write" ]; then
          run_tier deep; rc=$?
          case "$rc" in
            0) say "✓ deep 層通過。" ;;
            2) say "! deep 層 BLOCKED：本機缺少必要環境，未驗證。請確認 CI 會執行，並在 PR 標為 BLOCKED。" ;;
            3) say "! deep 層 NOT RUN：觸及寫入路徑或 migration，但 $CONF 未設定 deep=。" ;;
            *) say "✗ deep 層檢查未通過（exit $rc）。"; fail=1 ;;
          esac
        fi
        if [ "$fail" -ne 0 ]; then say "✗ push 已擋下。"; exit 1; fi
        say "✓ 可以推送。"
        ;;
      *) say "用法：runbook.sh gate commit|push"; exit 64 ;;
    esac
    ;;

  ready)
    # 比 push 關卡更嚴：deep 層 BLOCKED 或未設定也不算就緒，且內容必須已推送。
    fail=0
    ok() { echo "✓ $*"; }
    no() { echo "✗ $*"; fail=1; }
    if [ ! -s "$tmp/code" ]; then no "相對於預設分支沒有程式變更，沒有可交付的內容"
    else
      if [ -n "$(git status --porcelain | cut -c4- | grep -E "$CODE_RE" || true)" ]; then no "有未提交或未追蹤的程式變更"; else ok "程式變更皆已提交"; fi
      for t in commit push; do
        if is_done "$t" "$fp_code" || { [ "$t" = commit ] && is_done push "$fp_code"; }; then ok "$t 層 PASS（目前內容）"; else no "$t 層尚未在目前內容上通過：sh $SELF run $t"; fi
      done
      if [ ! -s "$tmp/go_write" ]; then ok "review-go 不適用"; elif is_done review-go "$fp_go"; then ok "review-go 已完成"; else no "review-go 未完成"; fi
      if [ ! -s "$tmp/web_write" ]; then ok "review-react 不適用"; elif is_done review-react "$fp_web"; then ok "review-react 已完成"; else no "review-react 未完成"; fi
      if [ ! -s "$tmp/write" ]; then ok "deep 層不適用"
      elif is_done deep "$fp_code"; then ok "deep 層 PASS（目前內容）"
      elif [ -z "$(conf deep)" ]; then no "deep 層 NOT RUN：觸及寫入路徑或 migration，但未設定 deep="
      else no "deep 層尚未通過（BLOCKED 不算通過）：sh $SELF run deep"; fi
      up="$(git rev-parse -q --verify '@{upstream}' 2>/dev/null || true)"
      if [ -z "$up" ]; then no "目前分支沒有上游，尚未推送"
      elif [ "$up" != "$(git rev-parse HEAD)" ]; then no "HEAD 與上游不同，尚未推送最新的 commit"
      else ok "已推送：$(git rev-parse --short HEAD)"; fi
    fi
    if [ "$fail" -ne 0 ]; then echo "NOT READY"; exit 1; fi
    echo "READY commit=$(git rev-parse HEAD)"
    ;;

  hook)
    enabled || exit 0
    input="$(cat 2>/dev/null || true)"
    case "${2:-}" in
      session)
        # SessionStart 的標準輸出會加入代理的脈絡。
        echo "此專案啟用了 Runbook 自動流程。commit 前會檢查：秘密與衝突標記、.only、commit 層（$(conf commit)）。"
        echo "push 前會檢查：工作目錄乾淨、push 層（$(conf push)）、寫入路徑審查、deep 層（$(c="$(conf deep)"; echo "${c:-未設定}")）。"
        echo "不要使用 --no-verify，也不要自行關閉流程或修改 $CONF 來通過檢查。狀態：sh $SELF status"
        ;;
      pretool)
        if printf '%s' "$input" | grep -Eq 'git[^|;&]*(commit|push)[^|;&]*--no-verify|core\.hooksPath='; then
          say "Runbook：流程啟用期間不可用 --no-verify 或覆寫 core.hooksPath 略過關卡。請修正檢查指出的問題；確實需要略過時，請使用者自行執行 sh $SELF off。"
          exit 2
        fi
        ;;
      stop)
        printf '%s' "$input" | grep -Eq '"stop_hook_active"[[:space:]]*:[[:space:]]*true' && exit 0
        [ -s "$tmp/code" ] || exit 0
        if is_done commit "$fp_code" || is_done push "$fp_code"; then exit 0; fi
        printf '{"decision":"block","reason":"Runbook：程式有變更，但 commit 層檢查尚未在目前內容上通過。請執行 sh %s run commit 並修正失敗；無法完成時明確回報為 BLOCKED 並說明原因。不要為了通過而刪測試、加 skip 或修改檢查設定。"}\n' "$SELF"
        ;;
      *) exit 0 ;;
    esac
    ;;

  *)
    say "用法：runbook.sh [status|on|off|run TIER|mark STEP|gate commit|push|ready|hook EVENT|settings]"
    exit 64
    ;;
esac
