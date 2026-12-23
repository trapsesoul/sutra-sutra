---
description: 依差距報告，逐項為現有專案補齊檢查入口、限制與樣板
argument-hint: "[可選：只處理的項目，例如 check-entry、ci、templates、lint、hooks]"
---

依 `docs/ai-runbook/audit.md` 為這個專案補齊 Runbook 所需的環境。本次範圍：$ARGUMENTS（空白表示依報告的建議順序全部處理）。

找不到 `docs/ai-runbook/audit.md` 或 `baseline.md`，或其盤點 commit 與目前差距很大時，先執行 `/runbook-audit` 的流程，再繼續。

## 原則

- **沿用，不取代。**已有 Makefile、Taskfile、scripts、lint 設定、PR 樣板時，在原處擴充；不另立一套平行工具。
- **一項一個 commit。**每完成一項就執行對應驗證，通過後獨立 commit，方便單獨回退。
- **不降低既有標準。**不關規則、不刪測試、不把失敗的檢查移出 CI。基線中原本就失敗的項目照實保留並記錄，不順手「修綠」。
- **新檢查先求真實。**新增的檢查若在現有程式碼上失敗，回報失敗清單並請人決定：修正、以明確範圍的例外處理，或先以非阻擋方式導入。不可自行放寬到剛好通過。
- 以下情況先停下來問：要新增依賴或服務、要更動 CI 的必要檢查、要改資料庫 schema、要改動 `AGENTS.md`／`CLAUDE.md` 既有內容。

## 項目

### check-entry：單一檢查入口

目標：人與 CI 用同一個指令。

1. 以 `docs/ai-runbook/templates/check.mk` 為參考，依實際目錄與套件管理器調整後併入既有 Makefile（或專案慣用的 task runner）。沒有 task runner 才新增 Makefile。
2. 前端缺少的 scripts 補進 `package.json`：`typecheck`、`lint`、`test:ci`、`build`、`test:e2e`。已有等價 script 就讓入口呼叫它，不重複命名。使用 TypeScript project references 的專案用 `tsc -b` 等既有正確入口。
3. 深度層分開：`integration`（`-race`、真實資料庫）、`e2e`。缺少必要環境變數或服務時，以非零 exit code 結束並印出 `BLOCKED: <缺什麼>`。
4. 零測試防護：整合測試入口必須在沒有任何整合測試被執行時失敗。
5. 把快速檢查入口的實際指令寫成一行，存入 `docs/ai-runbook/check-command`（例如 `make check`）。`/runbook` 與 Stop hook 以這個檔案判斷檢查是否通過；它必須是會回傳非零的真實檢查，不可寫成一定成功的指令。

驗證：實際執行每個入口，確認 (a) 正常時回傳 0；(b) 故意讓一個測試失敗時回傳非零；(c) 拿掉資料庫設定時顯示 BLOCKED 而非通過。把三種輸出貼進 commit 說明或報告。

### ci：CI 與本機一致

讓既有 CI workflow 改為呼叫上一步的入口。沒有 CI 時提出 workflow 草稿並請人確認後再加入。整合與 E2E job 需要的資料庫服務、migration、seed 要明確寫出；失敗時上傳 Playwright report 與 trace。

### lint：把規則變成限制

只加入報告中列為缺少、且有明確理由的規則，例如：

- Go：`go vet` 之外的 linter 設定（專案已用 golangci-lint 就擴充其設定）。
- 前端：ESLint 模組依賴限制（UI 元件不得直接呼叫 fetch，須經 API 層）、`--max-warnings=0`。

每條新規則都要有可用的替代路徑；先確認替代路徑存在，再限制舊用法。

### templates：流程樣板

- `docs/specs/`：複製 `docs/ai-runbook/templates/spec.md` 為 `docs/specs/_template.md`。
- PR 樣板：把 `docs/ai-runbook/templates/pr-evidence.md` 的四個段落（Summary、Evidence、Review、Merge Danger）併入既有 `.github/pull_request_template.md`；沒有才新增。
- Feature map：依 `docs/ai-runbook/templates/feature-map.yaml` 建立 `docs/ai-runbook/feature-map.yaml`，只填入你從路由與測試中**確認存在**的功能，其餘留空待補。

### hooks：自動檢核（選用，需使用者同意）

讓代理每次結束回應時自動檢核漏跑的步驟。

1. 確認 `.claude/hooks/runbook-status.sh` 存在，且 `docs/ai-runbook/check-command` 已建立。
2. 把下列 Stop hook 併入 `.claude/settings.json`，保留既有的所有設定與其他 hook；以 diff 提出並取得同意後才寫入：

```json
{
  "hooks": {
    "Stop": [
      { "hooks": [ { "type": "command", "command": "sh \"$CLAUDE_PROJECT_DIR\"/.claude/hooks/runbook-status.sh hook", "timeout": 30 } ] }
    ]
  }
}
```

3. 驗證：`echo '{}' | sh .claude/hooks/runbook-status.sh hook`。沒有待辦時應無輸出；有 `check`／`review-go`／`review-react` 的 TODO 時應輸出 `{"decision":"block",...}`。
4. 告知使用者：hook 只在這三項有 TODO 時要求代理繼續，每次停止最多攔一次；`RUNBOOK_HOOK=off` 可暫時停用；設定檔變更可能需要重新開啟工作階段才生效。

### agent-rules：代理規則文件

在 `AGENTS.md`（或專案使用的 `CLAUDE.md`）提出一段新增內容，列出：檢查入口指令、規格與 PR 樣板位置、四種驗收狀態、安全／資料隔離／交易邊界／相容性等實作者也必須知道的限制、「同類失敗連續兩輪先停下來整理最小重現」。以 diff 形式提出，取得同意後才寫入。不要把已由 lint／型別／測試保證的事重寫成文字規則。

## 完成時回報

更新 `docs/ai-runbook/audit.md` 的檢查表狀態，並回報：

- 每個項目：已完成／略過（原因）／等待決定。
- 每個新入口的實際執行結果（指令、exit code）。
- 新檢查在現有程式碼上發現的問題清單。
- 尚未驗證的部分，標為 NOT RUN 或 BLOCKED。

不要 push、開 PR 或合併，除非使用者要求。
