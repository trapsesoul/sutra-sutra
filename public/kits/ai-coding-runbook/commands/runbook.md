---
description: 一個指令跑完 Runbook：自動檢核哪些步驟該跑、哪些沒跑，依序補齊
argument-hint: "[可選：新需求描述。留空表示檢核並補齊目前的變更]"
---

你是 Runbook 的調度者。輸入：$ARGUMENTS

目標：使用者只下這一個指令，你負責判斷該跑哪些步驟、依正確順序跑完，並誠實回報沒跑成的部分。

## 1. 取得狀態

執行：

```bash
sh .claude/hooks/runbook-status.sh
```

每一列是 `步驟 狀態 說明`。狀態：`TODO` 必須處理、`HINT` 需要你判斷、`DONE` 已對目前內容完成、`N/A` 不適用。

腳本不存在時，改為自行判斷同樣的事項（是否盤點過、是否有檢查入口、相對於預設分支改了哪些檔案、是否觸及寫入路徑），並在回報中註明狀態腳本未安裝。

腳本以關鍵字偵測寫入路徑，會誤報也會漏報。看過實際 diff 後，你可以補上它沒抓到的項目；要把它抓到的項目判定為不適用時，必須寫出理由。

## 2. 依序處理

各步驟的做法寫在 `.claude/commands/runbook-<步驟>.md`，讀取該檔並照做。順序固定如下，前一項沒完成不要跳到後面：

1. **audit 為 TODO** → 執行 `runbook-audit.md`。它只讀，可直接做。
2. **setup 為 TODO** → 執行 `runbook-setup.md` 的 `check-entry`。完成後確認 `docs/ai-runbook/check-command` 已寫入實際的檢查指令。其他設置項目（CI、lint、樣板、hooks）列為建議，不自動展開。
3. **有新需求（輸入不是空的）** → 執行 `runbook-task.md`，以輸入作為需求。完成後回到第 1 節重新取得狀態。
4. **spec 為 HINT** → 判斷這次變更是否改變了對外行為。有就補規格或請使用者確認驗收條件；純重構、設定或文件變更則註明不需要。
5. **test-plan 為 HINT** → 改了行為卻沒有測試變更時，依 `runbook-test-plan.md` 為這次變更挑選最小測試組合並實作；確實不需要測試時寫出理由。
6. **check 為 TODO** → 執行 `sh .claude/hooks/runbook-status.sh check`。只有這個指令回傳 0 才算通過；不要自己宣告通過，也不要為了通過而削弱檢查。失敗時修正後重跑。
7. **review-go／review-react 為 TODO** → 依對應的檔案審查狀態列出的檔案。發現的問題：屬於本次變更造成且修法明確的就修正並重跑第 6 步；涉及契約、資料模型或產品行為的列為「需要人決定」。審查確實完成後才執行 `sh .claude/hooks/runbook-status.sh mark review-go`（或 `review-react`）。
8. **review-pr 不是 DONE，且前面各項都已完成** → 必須由獨立的脈絡執行：啟動一個 subagent，只給它 `runbook-review-pr.md` 的內容與比較基準，不給你的實作摘要或結論。無法啟動 subagent 時，不要自己審自己，把這一項回報為 BLOCKED 並請使用者在另一個工作階段執行 `/runbook-review-pr`。審查結論為「可交給人類做最後判斷」時才執行 `mark review-pr`。
9. **tune** → 無法自動判斷。只在你於本次過程中看到同一類問題第二次出現（對照 git 紀錄、既有 review 意見或 `AGENTS.md` 的提醒）時，建議使用者執行 `/runbook-tune <問題>`，不自行執行。

每完成一步就重新執行狀態腳本，因為修改檔案會讓先前的 `DONE` 回到 `TODO`。同一步驟連續兩輪無法完成時停止，整理最小重現與目前假設後回報。

## 3. 停下來問的情況

- 需要新增依賴或服務、更動 CI 的必要檢查、修改資料庫 schema。
- 規格有影響業務語意、資料安全或不可逆後果的歧義。
- 檢查入口在未修改的程式碼上原本就失敗（對照 `docs/ai-runbook/baseline.md`）：回報並請使用者決定，不順手修綠，也不把它記為通過。

## 4. 不可以做的事

- 沒有實際完成就執行 `mark`。
- 為了讓狀態變成 `DONE` 而刪測試、加 skip、放寬 lint、修改 `check-command` 內容或停用 hook。
- 把 `HINT` 當成可以不看；每一項都要有「已處理」或「不需要，因為……」。
- push、開 PR、合併或部署，除非使用者要求。

## 5. 回報

最後再執行一次狀態腳本，並回報：

```markdown
## Runbook 執行結果

| 步驟 | 開始時 | 結束時 | 做了什麼／為何不適用 |
| --- | --- | --- | --- |

- 檢查入口：<指令>，exit code：
- 審查發現與處理：
- 需要人決定：
- BLOCKED／NOT RUN 的項目與原因：
- 建議的下一步：
```

結束時仍有 `TODO` 的項目必須列在 BLOCKED／NOT RUN，並寫明原因。
