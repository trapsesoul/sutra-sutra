---
description: 盤點專案現況，對照 AI Coding Runbook 產生差距報告（只讀，不改程式）
argument-hint: "[可選：只盤點的子目錄]"
---

你要盤點這個專案距離「可驗收的 AI 開發環境」還差什麼。範圍：$ARGUMENTS（空白表示整個 repo）。

**本指令只新增 `docs/ai-runbook/audit.md` 與 `docs/ai-runbook/baseline.md` 兩個檔案。不修改程式、設定、CI，也不安裝依賴。**

## 1. 辨識專案

從檔案判斷，不要假設：

- Go：`go.mod` 的位置（可能不只一個）、Go 版本、資料庫 driver、migration 工具與目錄。
- 前端：`package.json` 的位置、套件管理器（看 lockfile）、建置工具、測試框架、是否有 Playwright、資料存取工具（TanStack Query 等）、runtime validation（Zod 等）。
- 既有入口：`Makefile`、`Taskfile`、`justfile`、`package.json` scripts、CI workflow 實際執行的指令。
- 既有規則文件：`AGENTS.md`、`CLAUDE.md`、PR 樣板、`docs/specs/`。

專案不是 Go＋React 時，照實寫出實際技術，並只套用仍適用的項目；不要硬套。

## 2. 量測基線

依 `docs/ai-runbook/templates/baseline.md` 的格式寫出 `docs/ai-runbook/baseline.md`。

- 先記錄 `git status` 與目前 commit。
- 只執行專案**已經存在**的檢查指令（例如 `go vet ./...`、`go test ./...`、既有的 typecheck／lint／test／build scripts）。不存在的指令記為「無此入口」，不要自己發明後當成基線。
- 每個指令記錄：完整指令、exit code、通過／失敗／無法執行，以及失敗摘要。
- 需要資料庫、瀏覽器或外部服務而目前跑不起來的，記為 BLOCKED 並寫明缺什麼。
- 測試數為零不是通過：`go test` 顯示 `no test files`、測試框架回報 0 個測試，都要另外標示。

## 3. 對照檢查表

逐項判定「已具備／部分／缺少／不適用」，每一項附檔案路徑或指令輸出作為依據：

**檢查入口**
- [ ] 一個指令可跑完快速檢查（vet、型別、lint、單元測試、build），失敗回傳非零。
- [ ] 深度層有獨立入口：`-race`、真實資料庫整合測試、E2E。
- [ ] CI 執行的指令與本機入口相同，不是另一套。
- [ ] 缺服務、缺 fixture、零測試、被 skip 的案例不會顯示成通過。

**程式限制**
- [ ] Go：lint 設定存在且在 CI 執行；交易由單一層擁有；關鍵唯一性由資料庫約束保證。
- [ ] 前端：`tsc` strict；ESLint `--max-warnings=0` 或等價設定；外部資料邊界有 runtime validation；資料存取集中在 API 層並有模組依賴限制。

**測試分層**
- [ ] 整合測試連到真實資料庫並套用真正的 migration（不是只有 mock repository）。
- [ ] E2E 能在隔離環境啟動前後端與資料庫，並以 readiness check 等待，而非固定 sleep。
- [ ] 失敗時保留 trace／report。
- [ ] 依賴語意重要的地方（交易、唯一約束、queue、cache）沒有全部被 mock 或以其他資料庫代替。
- [ ] 前後端或多服務獨立發布時，有契約檢查。
- [ ] Schema 變更有以既有資料驗證的 migration 測試。
- [ ] Flaky test 有 owner 與處理方式，不是靠重跑變綠。
- [ ] 深度檢查（fuzz、mutation、負載）有明確的執行時機，或已註明不適用。
- [ ] 產品含模型或 Agent 時：有與確定性測試分開的 eval，且不可逆操作由應用層限制。

**流程樣板**
- [ ] 需求規格有固定位置與「驗收條件」格式。
- [ ] PR 樣板要求「驗收條件 → 證據」對照、PASS／FAIL／BLOCKED／NOT RUN，以及可逆性與爆炸半徑（Merge Danger）。
- [ ] 合併前有獨立於實作者的審查，且審查結論對應到被合併的 commit。
- [ ] 有 feature map 或等價文件，讓代理知道入口路由、fixture 與預期結果。
- [ ] 代理規則文件（AGENTS.md／CLAUDE.md）寫的是需要判斷的事，而不是本來能由 lint／型別／測試保證的事。

## 4. 寫出報告

寫入 `docs/ai-runbook/audit.md`：

```markdown
# Runbook 差距報告

- 盤點 commit：
- 盤點範圍：
- 技術組成：

## 檢查表結果
| 項目 | 狀態 | 依據 |

## 建議補齊順序
1. （每項寫：要新增或修改哪些檔案、預期的驗證方式、風險）

## 不建議現在做的事
## 需要人決定的事
```

排序原則：先讓既有檢查有單一入口並接上 CI，再補缺少的檢查，最後才是樣板文件。會改變既有工具鏈、CI 必要檢查或資料庫 schema 的項目，一律放進「需要人決定的事」。

## 5. 回報

在對話中用五行以內摘要：基線狀態、最大的三個缺口、下一步建議執行 `/runbook-setup`。不要把「報告已產生」說成「專案已符合」。
