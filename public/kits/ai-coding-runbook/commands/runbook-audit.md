---
description: 盤點專案現有的檢查指令與基線，為設定 commit／push 關卡做準備（只讀，不改程式）
argument-hint: "[可選：只盤點的子目錄]"
---

盤點這個專案「有哪些檢查、現在跑不跑得過、各要多久」。範圍：$ARGUMENTS（空白表示整個 repo）。

**本指令只新增 `docs/ai-runbook/baseline.md` 與 `docs/ai-runbook/audit.md`。不修改程式、設定、CI、git hooks，也不安裝依賴。**

## 1. 找出既有的檢查

從檔案判斷，不要假設：

- 技術組成：`go.mod`、`package.json` 的位置，套件管理器（看 lockfile），測試框架，資料庫與 migration 工具。
- 檢查入口：`Makefile`、`Taskfile`、`justfile`、`package.json` scripts。
- CI 實際執行的指令（workflow 檔）。
- 既有的 git hooks：`core.hooksPath`、`.husky/`、`lefthook.yml`、`.pre-commit-config.yaml`、`.git/hooks/` 下的自訂檔。
- 既有的 `.claude/settings.json` 是否已有 hooks。

專案不是 Go＋React 時照實記錄，後續只套用仍適用的部分。

## 2. 量測基線

依 `docs/ai-runbook/templates/baseline.md` 寫出 `docs/ai-runbook/baseline.md`。

- 先記錄 `git status` 與目前 commit。
- 只執行專案**已經存在**的檢查指令。不存在的記為「無此入口」。
- 每個指令記錄：完整指令、exit code、**耗時**、通過／失敗／無法執行，以及失敗摘要。
- 需要資料庫、瀏覽器或外部服務而跑不起來的，記為 BLOCKED 並寫明缺什麼。
- 測試數為零不是通過：`no test files`、0 個測試都要另外標示。

## 3. 把檢查分成三層

依耗時與所需環境，把找到的檢查歸類。這是 `/runbook-setup` 設定關卡的依據：

| 層 | 放什麼 | 目標 |
| --- | --- | --- |
| commit | 不需啟動服務的靜態檢查：格式、`go vet`、型別檢查、lint | 30 秒內；每次 commit 都跑 |
| push | commit 層＋單元測試＋build | 數分鐘內；每次 push 都跑 |
| deep | 需要真實資料庫或瀏覽器的檢查：`-race`、整合測試、E2E | 觸及寫入路徑或 migration 時才跑 |

每一層列出：現有可用的指令、量到的耗時、缺少的部分。某一層超過目標時間時指出最慢的項目，不要自行拿掉它。

## 4. 確認寫入路徑

找出專案中「不能重複執行」的寫入操作（建立訂單、付款、送出表單等）所在的套件與元件，列出路徑。這決定 `/runbook-review-go` 與 `/runbook-review-react` 是否用得上；沒有就註明不適用。

## 5. 寫出報告

寫入 `docs/ai-runbook/audit.md`：

```markdown
# Runbook 盤點

- 盤點 commit：
- 技術組成：

## 三層檢查
| 層 | 建議指令 | 耗時 | 基線狀態 | 缺少 |

## 既有的 hooks 與 CI
（哪些會與 Runbook 關卡並存，需要怎麼接）

## 寫入路徑
## CI 與本機的差異
## 需要人決定的事
```

基線中原本就失敗的檢查列在「需要人決定的事」：它會讓關卡一啟用就擋下所有 commit 或 push。

## 6. 回報

五行以內：三層各自的建議指令與耗時、基線是否乾淨、下一步執行 `/runbook-setup`。
