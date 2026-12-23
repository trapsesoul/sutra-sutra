---
description: 審查一條 React 提交流程的未知結果、操作生命週期、恢復與端對端驗證
argument-hint: "<元件、hook 或路由，例如 CreateOrderForm 或 /orders/new>"
---

審查對象：$ARGUMENTS

核心原則：**不要讓「前端沒有拿到答案」被寫成「事情沒有發生」。**

預設只審查並回報，不修改程式。使用者明確要求修正時，才依發現逐項修改並補測試。每一項判定為「成立／不成立／無法判定／不適用」，並附檔案與行號或測試輸出。

## 1. 先讀契約與產品承諾

- 後端對這個操作的冪等契約：key 的 header、同 key 重播的狀態碼、哪些錯誤碼保證「未寫入」、key 的有效期限。
- 產品承諾的恢復範圍：同一分頁重新整理？關閉分頁後？跨裝置？沒有寫明的列為「需要人決定」。

## 2. 狀態模型

- [ ] 提交狀態是可辨別聯集，至少區分 idle、submitting、succeeded、rejected、unknown；不是只有 `loading`／`error` 布林。
- [ ] 連線中斷、逾時、無法解讀的成功回應、沒有「保證未寫入」語意的 5xx，都進入 unknown，而不是「失敗，請再試一次」。
- [ ] 只有契約保證未寫入的特定錯誤碼才進入 rejected。
- [ ] 401 進入登入恢復流程，不清掉待確認操作。
- [ ] 同 key 不同內容的 409 不引導使用者換 key。
- [ ] 沒有任意的 `reset()` 可以把 unknown 直接變回 idle。

## 3. 操作生命週期

- [ ] key 在「一次使用者意圖」建立一次，不在 API 函式或每次 fetch 產生。
- [ ] key 與送出的 body 綁成不可變的 envelope；重試使用原 body，不從目前表單重建。
- [ ] 重試路徑不接受新的草稿參數。
- [ ] 承諾重載恢復時：先成功保存 envelope 再發送請求；重載讀到未完成的 envelope 恢復為 unknown。
- [ ] 保存的內容不含 token、完整個資或支付資料。
- [ ] 恢復時做 runtime validation，核對 schema 版本、登入身分與有效期；換帳號不會送出上一個帳號的操作。
- [ ] 前端保存期限不超過後端的冪等期限；過期後停止自動重送，改查詢或支援流程。

## 4. 請求擁有權與競態

- [ ] 提交在 event handler 觸發，不是把「想送出」放進 state 再由 Effect 推動。
- [ ] 副作用發出前有同步的 ownership 檢查；同一 tick 連續呼叫兩次只發一次請求（不只靠 disabled 按鈕）。
- [ ] 每次傳送有 attempt 識別；舊 attempt 或其他 key 的回應不能改寫目前狀態。
- [ ] 卸載時 abort 等待並放棄更新資格，但**不刪除**已保存的 envelope。
- [ ] abort 沒有被當成伺服器回滾的證明。
- [ ] 使用 TanStack Query 等工具時：envelope 作為 mutation variables；mutation function 內不產生 key；`isError` 沒有被直接翻譯成「未建立」；寫入操作沒有無條件的自動重試。

## 5. 網路邊界

- [ ] 回應經 runtime schema validation（如 Zod `safeParse`），沒有 `as Order` 這類斷言直接信任。
- [ ] 狀態碼成功但內容不合 schema 時進入 unknown 並保留 envelope，不換 key 重送。
- [ ] 傳輸、逾時、解碼錯誤分開記錄；log 不含原始 payload 或敏感資料。
- [ ] 大整數 ID 以字串處理。

## 6. 無障礙與文案

- [ ] 使用真正的 `form`、`label`、`button`；欄位錯誤以 `aria-describedby` 關聯並標記 `aria-invalid`。
- [ ] 進度用穩定存在的 `role="status"`；需立即處理的錯誤用 `role="alert"`。
- [ ] unknown 的文案明確說「尚未確認，請勿重新建立」，重試按鈕名稱指出是重試**原操作**。
- [ ] 恢復後顯示原操作的內容摘要，不默默套用目前草稿。
- [ ] 錯誤後焦點移到錯誤摘要或第一個無效欄位；成功後有可聚焦的結果。

## 7. 測試證據

逐項確認存在並實際執行。每個測試要能指出它驗證的是哪個邊界：

**元件／hook 層（可使用 MSW 等 mock）**
- 網路錯誤後重試，兩次請求的 key 與 body 完全相同。
- 成功狀態碼但 schema 錯誤 → unknown，保留 envelope。
- 未 settle 時同步提交兩次 → 只發一次請求。
- reducer 收到舊 attempt 或其他 key 的結果 → 狀態不變。
- 卸載後重新掛載 → 顯示 unknown。
- 保存失敗 → 不發送；成功後保存失敗 → 不改口說失敗。
- 換帳號或操作過期 → 不自動重試。
- 鍵盤提交、錯誤焦點、狀態宣告。

**E2E 層（真實 API 與資料庫，不啟用 MSW）**
- 「後端已提交但回應遺失」：以 `route.fetch()` 先取得真實上游回應並用獨立資料庫連線確認已提交，再 `route.abort()`；頁面顯示未確認 → reload 後仍為未確認 → 重試原操作 → 顯示同一筆結果。
- 斷言四件事互相一致：第一次真實回應的 id、資料庫紀錄、兩次請求的 key／body、最終 UI 顯示的 id；並確認該使用者的資料總數只加一。
- 只用 `route.abort()` 在請求抵達後端前攔截的測試，**不算**這項的證據。

對照表：

| 承諾 | 主要證據 | 不能取代它的東西 |
| --- | --- | --- |
| 舊回應不覆寫目前畫面 | reducer／hook 競態測試 | 單次成功截圖 |
| 原 key 與原內容可恢復 | 元件測試＋真實 reload E2E | 只檢查 request header |
| 已提交但回應遺失不重複建立 | 真實 API／DB＋`route.fetch` 後 abort | MSW 網路錯誤 |
| 併發只能建立一筆 | 後端真實資料庫整合測試 | 前端 disabled |
| 鍵盤與狀態訊息可理解 | 語意查詢、焦點測試、實際操作 | 只有視覺快照 |

執行專案的 typecheck、lint、單元測試、build 與相關 E2E，並記錄指令與結果。測試數為零、fixture 未建立、服務未啟動或案例被 skip，標為 BLOCKED／NOT RUN。

## 8. 回報

```markdown
# React 提交流程審查：<對象>

- 審查 commit：
- 產品承諾的恢復範圍：

## 結論
（一段話：結果未知時，畫面是否仍說真話）

## 發現（依嚴重度）
| 項目 | 判定 | 依據（檔案:行 或測試輸出） | 建議 |

## 測試證據
| 承諾 | 狀態 PASS/FAIL/BLOCKED/NOT RUN | mock 或真實服務 | 位置 |

## 需要人決定
## 未涵蓋的範圍（例如讀屏實測、跨分頁、Service Worker）
```

## 9. 記錄完成

審查確實完成（每一項都有判定與依據）後執行：

```bash
sh .claude/hooks/runbook.sh mark review-react
```

這會把審查結果綁定到目前的檔案內容，push 關卡才會放行；相關檔案再被修改時紀錄自動失效，需要重新審查。腳本不存在時略過這一步。
