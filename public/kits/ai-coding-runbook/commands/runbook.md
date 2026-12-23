---
description: Runbook 自動流程：啟用、關閉、查看狀態，或補齊目前變更尚未通過的檢查
argument-hint: "[on | off | status | 留空表示補齊目前的檢查]"
---

輸入：$ARGUMENTS

所有判斷都以 `sh .claude/hooks/runbook.sh status` 的輸出為準，不依賴你的記憶。

## on：啟用

1. 執行 `sh .claude/hooks/runbook.sh on`。
2. 回報「無法啟用」（`docs/ai-runbook/checks.conf` 缺少 `commit=` 或 `push=`）時，改執行 `/runbook-setup` 的流程建立它，再重試。
3. 輸出含 `NEEDS_MERGE` 時：把 `sh .claude/hooks/runbook.sh settings` 的內容併入既有的 `.claude/settings.json`，保留所有既有設定與其他 hook。以 diff 提出，取得同意後才寫入。
4. 輸出提到既有的 git hook 或 `core.hooksPath` 時：把它指示的那一行加入對應的 hook 檔，同樣以 diff 提出並取得同意。
5. 最後執行 `status`，把啟用狀態、三個接點與三層檢查指令回報給使用者，並提醒 Claude hooks 可能要重新開啟工作階段才生效。

## off：關閉

只有使用者在這次對話中明確要求時才執行 `sh .claude/hooks/runbook.sh off`。不可為了讓 commit 或 push 通過而自行關閉。關閉後回報 `status`。

## status：狀態

執行 `sh .claude/hooks/runbook.sh status` 並原樣回報，再用一兩句話說明哪些項目會擋下下一次 commit 或 push。

## 留空：補齊目前的檢查

依序處理，每完成一項就重新執行 `status`（修改檔案會讓先前的 PASS 失效）：

1. **commit 層為 TODO** → `sh .claude/hooks/runbook.sh run commit`。失敗就修正程式後重跑。
2. **push 層為 TODO** → `sh .claude/hooks/runbook.sh run push`。
3. **review-go／review-react 為 TODO** → 依 `.claude/commands/runbook-review-go.md`（或 `-react.md`）審查列出的檔案。本次變更造成、修法明確的問題就修正；涉及契約、資料模型或產品行為的列為「需要人決定」。審查確實完成後才執行 `sh .claude/hooks/runbook.sh mark review-go`（或 `review-react`）。
4. **deep 層為 TODO** → `sh .claude/hooks/runbook.sh run deep`。回報 BLOCKED（缺少資料庫等環境）時照實回報，不要當成通過，也不要為了通過而改寫檢查。

找 bug 與一般程式品質的審查不在這裡做；需要時使用 `/code-review`。

## 不可以做的事

- 使用 `--no-verify`、覆寫 `core.hooksPath`、刪除 git hook，或以其他方式繞過關卡。
- 為了通過而刪測試、加 skip、放寬 lint，或修改 `docs/ai-runbook/checks.conf` 讓檢查變弱。調整檢查指令是使用者的決定。
- 沒有實際完成審查就執行 `mark`。
- 檢查在未修改的程式碼上原本就失敗時順手修綠：對照 `docs/ai-runbook/baseline.md`，回報並請使用者決定。
- push、開 PR、合併或部署，除非使用者要求。

## 回報

```markdown
| 項目 | 開始時 | 結束時 | 做了什麼 |
| --- | --- | --- | --- |
| commit 層 | | | |
| push 層 | | | |
| review-go | | | |
| review-react | | | |
| deep 層 | | | |

- 需要人決定：
- BLOCKED／NOT RUN 與原因：
```

同一項連續兩輪無法完成時停止，整理最小重現與目前假設後回報。
