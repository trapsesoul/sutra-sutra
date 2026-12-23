---
description: 依盤點結果建立三層檢查入口與 checks.conf，並啟用 commit／push 關卡
argument-hint: "[可選：只處理的項目 check-entry、ci、pr-template、enable]"
---

依 `docs/ai-runbook/audit.md` 設定這個專案的檢查關卡。本次範圍：$ARGUMENTS（空白表示依序全部處理）。

找不到 `docs/ai-runbook/audit.md`，或其盤點 commit 與目前差距很大時，先執行 `/runbook-audit` 的流程。

## 原則

- **沿用，不取代。**已有 Makefile、scripts、husky、lefthook、CI 時，在原處擴充。
- **一項一個 commit**，各自驗證後再進行下一項。
- **不降低既有標準。**不關規則、不刪測試、不把失敗的檢查移出 CI。
- 基線中原本就失敗的檢查不順手修綠。回報並請使用者決定：先修好、暫時不放進關卡（並寫明原因與期限），或限定範圍。
- 要新增依賴或服務、更動 CI 的必要檢查、修改既有的 hooks 或 `.claude/settings.json` 時，以 diff 提出並取得同意。

## check-entry：三層檢查入口

1. 以 `docs/ai-runbook/templates/check.mk` 為參考，依實際目錄與套件管理器調整後併入既有的 Makefile 或 task runner。已有等價指令就直接沿用，不重複建立。
2. 建立 `docs/ai-runbook/checks.conf`，每層一行、填入實際指令：

```text
# Runbook 關卡使用的檢查指令。修改這個檔案等同修改關卡，請走 code review。
commit=make lint-fast
push=make check
deep=make integration
```

   - `commit`：不需啟動服務的靜態檢查，目標 30 秒內。
   - `push`：commit 層＋單元測試＋build。
   - `deep`：需要真實資料庫或瀏覽器的檢查。缺少環境時必須以 exit code 2 結束並印出 `BLOCKED: <缺什麼>`；專案沒有這類檢查就不寫這一行。
3. 每個指令都必須是會失敗的真實檢查。零測試防護：`deep` 在沒有任何整合測試被執行時要失敗，而不是顯示通過。

驗證（把輸出貼進回報）：

- 三層各執行一次：`sh .claude/hooks/runbook.sh run commit`、`run push`、`run deep`。
- 故意引入一個型別或 lint 錯誤，確認 commit 層回傳非零；還原。
- 故意讓一個單元測試失敗，確認 push 層回傳非零；還原。
- 拿掉資料庫設定，確認 deep 層回報 BLOCKED 而非 PASS。

## ci：CI 與本機一致

讓 CI 呼叫 `checks.conf` 裡相同的指令，`deep` 層在 CI 提供真實資料庫並套用 migration。本機關卡的紀錄不進版控，CI 才是不能被略過的那一層。沒有 CI 時提出 workflow 草稿，取得同意後加入。

## pr-template：PR 樣板

把 `docs/ai-runbook/templates/pr-evidence.md` 的四個段落（Summary、Evidence、Review、Merge Danger）併入既有的 PR 樣板；沒有才新增 `.github/pull_request_template.md`。

## enable：啟用自動流程

1. 執行 `sh .claude/hooks/runbook.sh on`，並依 `.claude/commands/runbook.md` 的「on」一節處理 `NEEDS_MERGE`、既有 git hook 與 `core.hooksPath` 的情況。
2. 驗證關卡真的會擋（在暫時的分支上進行，結束後刪除）：
   - 加入一個 `.env` 檔並嘗試 commit → 應被擋下。
   - 引入 lint 錯誤並嘗試 commit → 應被擋下。
   - 修正後 commit 成功。
3. 執行 `sh .claude/hooks/runbook.sh status` 並回報。
4. 告知使用者：
   - 關閉用 `sh .claude/hooks/runbook.sh off`（或 `/runbook off`），重新啟用用 `on`。
   - 開關與通過紀錄只存在本機的 `.git` 底下；其他成員各自 clone 後要自己執行一次 `on`。
   - Claude hooks 的設定變更可能需要重新開啟工作階段才生效。

## 完成時回報

- 每個項目：已完成／略過（原因）／等待決定。
- `checks.conf` 的三行內容與各自量到的耗時。
- 驗證步驟的實際輸出。
- 尚未驗證的部分標為 NOT RUN 或 BLOCKED。

不要 push、開 PR 或合併，除非使用者要求。
