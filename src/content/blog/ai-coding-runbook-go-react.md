---
title: "別只叫 AI 寫好一點：Go × React 的可驗收開發 Runbook"
description: "從 Lauren Tan 的 All Code Is Slop (Except Mine) 延伸，以 Go、React 與 PostgreSQL 的訂單功能示範：定義驗收、建立架構限制、執行測試、操作產品，再用證據交付。"
pubDate: 2026-12-23
tags: ["ai", "agent", "workflow", "go", "react", "testing"]
---

![漫畫：AI 把程式交給由型別、測試與實際操作組成的品質關卡，工程師依據驗證證據驗收，而不是只相信完成報告。](/sutra-sutra/images/ai-coding-runbook/cover.webp)

*封面使用 OpenAI 生成，呈現從程式產出、品質檢查到證據驗收的過程。*

AI 寫程式的速度越快，團隊越需要回答一個問題：

**我們靠什麼確定，它正在快速完成工作，而不是快速累積問題？**

Lauren Tan 的演講 [All Code Is Slop (Except Mine)](https://www.youtube.com/watch?v=O_zcc6Xl12g) 提供了一個方向：投資 AI 工作的環境，用架構與 API 設計限制錯誤，用 lint、型別與測試提供確定性的回饋，並讓代理真正操作產品。

如果每次 AI 犯錯，你都只在 `AGENTS.md` 加一句「以後不要這樣做」，品質仍然依賴它是否讀到、理解並遵守。文字規則有用，但不該承擔本來能由程式保證的責任。

> 提醒一次，修正一次；反覆發生，就考慮把它變成機器能執行的限制。

**來源界線：**上述方向整理自影片；以下 Go＋React 專案結構、指令、驗收案例與停止條件，是本文的實務延伸，不是講者的原始範本。本文是一份可套用的操作指南，不是已完成驗證的示範程式庫。

## 一、示範任務：建立訂單，重試也不重複建立

假設專案使用 Go HTTP API、PostgreSQL、React＋TypeScript，以及 Playwright。這次的目標是：使用者送出購買需求後建立訂單；網路逾時後重試，不因同一次操作產生重複訂單。**範圍不含實際付款與庫存預扣。**

「按鈕顯示成功」不足以證明完成，還必須確認資料、併發行為與失敗恢復。

```text
定義驗收 → 確認基線 → 建立限制 → 最小端到端實作
    → 自動檢查 → 實際操作 → 證據審查 → 發布觀察
```

角色可以由同一人兼任，但責任不能消失：需求負責人定義目的與取捨，Agent 實作並提交證據，Reviewer 核對需求與高風險分支，CI／發布系統執行必要檢查並保留紀錄。

## 二、Step 1：先寫可驗收需求，再讓 AI 動工

建立 `docs/specs/create-order.md`：

```markdown
# 建立訂單

## 目標
同一次提交的重試不得產生重複訂單。

## 非目標
- 不串接金流、不新增庫存預扣。
- 不重構其他訂單功能。

## API 契約
POST /api/orders
Header: Idempotency-Key

- 首次成功：201，回傳訂單。
- 同一使用者、相同 key、相同內容：回傳原訂單。
- 同一使用者、相同 key、不同內容：409。
- 無效輸入：400；未登入：401。
- 金額由伺服器依商品資料計算，不採信客戶端價格。

## 驗收條件
A1：正常提交後，畫面與資料庫指向同一張訂單。
A2：相同 key 的併發請求，最終只有一張訂單。
A3：相同 key、不同內容，不覆寫原訂單。
A4：回應遺失後，以原 key 重試可取得原訂單。
A5：無效輸入不寫入訂單。
A6：使用者不能讀取其他人的訂單。
```

實作前再明確定義：key 的有效期限、請求正規化方式、重播回應的狀態碼、尚未完成的操作如何查詢，以及期限過後的重試語意。不要讓代理自行發明會影響業務的契約。

**通過條件：每一條都能回答「用什麼操作，觀察哪個結果，才能知道它成立？」**只有「體驗順暢」或「符合最佳實務」，還不能開始驗收。

## 三、Step 2：先量現況，避免把舊問題當新成果

修改前，Agent 先查看 Git 狀態與遠端更新，找到同類功能、API 與資料模型，執行既有檢查，記錄原本就失敗的項目。

Go 可從以下指令開始：

```bash
go vet ./...
go test ./...
```

React 執行既有的 typecheck、lint、test、build scripts。留下：

```text
基線 commit：
執行環境與指令：
通過項目：
既有失敗：
目前無法執行的檢查：
```

原本就有失敗，可以記錄並判斷是否阻擋；不能因此關掉整個檢查。基線無法確認，就不能把「完成修改」說成「沒有造成回歸」。

## 四、Step 3：把重要規則做成程式限制

### Go：交易與一致性留在服務邊界

```text
backend/
  cmd/api/
  internal/
    order/
      service.go
      service_test.go
      repository.go
    transport/http/
    storage/postgres/
  migrations/
```

HTTP handler 解析輸入、取得身分與轉換回應；Order service 處理業務規則與交易協調；PostgreSQL adapter 負責儲存、唯一性與交易實作。

針對此功能：

- 以資料庫唯一約束保證 `(user_id, idempotency_key)` 不重複。
- 冪等紀錄與訂單建立在同一交易內完成。
- 發生競爭時，依資料庫交易語意讀取並核對既有結果；不可忽略交易已失敗或尚未提交的情況。
- 比對相同 key 的正規化請求內容，不覆寫既有訂單。
- 不只依賴單一程序內的 mutex。

**「先查沒有，再新增」本身不是併發保證。**

### React：集中資料存取，讓 UI 狀態明確

```text
frontend/src/features/orders/
  api.ts
  schemas.ts
  useCreateOrder.ts
  CreateOrderForm.tsx
  CreateOrderForm.test.tsx
```

把資料存取集中於 API 層，在外部資料邊界做 runtime validation，再以 ESLint 限制模組依賴。已有資料存取工具就沿用，不為小功能另造一套框架。

狀態不要只剩 `loading: boolean`：

```ts
type SubmitState =
  | { status: "idle" }
  | { status: "submitting"; key: string }
  | { status: "succeeded"; orderId: string }
  | { status: "rejected"; message: string }
  | { status: "unknown"; key: string };
```

`unknown` 很重要：**網路逾時只表示前端沒拿到答案，不代表後端沒有建立訂單。**此時應保留原 key，查詢或安全重試，不能直接換新 key。若流程需跨重新整理恢復，也要明確設計 key 與待確認操作的保存方式。

TypeScript 不會自動驗證網路 JSON；型別檢查與執行期驗證是兩層保障。按鈕 disabled 是體驗改善，也不是後端冪等性的替代品。

影片中的特定團隊限制，例如限制 `useEffect`，不必全部照搬。較通用的原則是：**先建立可用替代路徑，再限制容易出錯的用法。**

## 五、Step 4：先做最小端到端流程，再補失敗分支

一次打通：React 表單 → Go API → PostgreSQL → 回應 → React 顯示訂單。不要先生成所有頁面和 API，最後才整合。

建議順序：正常建立、相同 key 重試、併發請求、輸入錯誤與內容衝突、回應遺失與恢復、存取權限。

### Go 的測試重點

單元測試涵蓋輸入規則、伺服器端金額計算與業務狀態轉換。**真實 PostgreSQL 整合測試**則驗證：

- 同一 key 的多個併發請求最終只有一筆訂單。
- 不同內容不覆寫原資料。
- 寫入中途失敗時交易完整回滾。
- 不同使用者的資料隔離。

Mock repository 無法證明資料庫交易與唯一約束真的正確。

### React 的測試重點

驗證提交中、成功、400／409、網路錯誤與恢復狀態；確認顯示的訂單編號來自回應，且重試沿用原本的 key。元件測試可以模擬回應，但不能把 mock 通過當成真實整合已驗證。

## 六、Step 5：建立人與 CI 都會跑的檢查入口

以下是示範指令，**不是任何 repo 都內建的能力**。需先建立相應 scripts、測試標籤、服務與 fixture。

Go 快速層：

```bash
go vet ./...
go test ./...
```

Go 深度層：

```bash
go test -race ./...
go test -tags=integration ./...
```

`-race` 找的是 Go 資料競爭，不會替你證明資料庫沒有併發錯誤。`-tags=integration` 也不會憑空產生整合測試，必須真的有對應測試、連上測試資料庫並確認案例執行。

React 若使用 npm、Vite、Vitest，可提供：

```json
{
  "scripts": {
    "typecheck": "tsc --noEmit",
    "lint": "eslint . --max-warnings=0",
    "test:ci": "vitest run",
    "build": "vite build",
    "test:e2e": "playwright test"
  }
}
```

TypeScript project references 的專案應依既有設定選用 `tsc -b` 等正確入口，不要直接覆蓋現有工具鏈。

```bash
npm ci
npm run typecheck
npm run lint
npm run test:ci
npm run build
npm run test:e2e
```

每次局部修改後，跑型別、lint 與受影響測試；交付前和 CI 跑完整必要測試、資料庫整合、build 與關鍵 E2E。

可以封裝成 `make check`、`make integration`、`make e2e`、`make dev`。入口必須清楚列出執行內容、失敗回傳非零 exit code；缺服務、缺 fixture、零測試或案例被跳過，不得偽裝成全數通過。

## 七、Step 6：讓 AI 真正操作應用

先建立 feature map，讓代理不用猜入口：

```yaml
features:
  create-order:
    route: /orders/new
    fixture: seeded-customer-with-product
    actions:
      - 選擇商品與數量
      - 送出訂單
    expected:
      - 顯示訂單編號
      - 訂單列表可找到同一筆訂單
    failure_cases:
      - 無效數量
      - 回應遺失
      - 重試同一筆操作
```

這是描述格式，仍須由 Playwright 或專案工具實際執行。

### 至少驗證三條路徑

1. **正常完成：**操作表單、送出、看到訂單，再到列表確認同一筆。
2. **明確拒絕：**送出無效資料、看到錯誤，確認沒有建立訂單。
3. **結果未確認：**請求確實到達後端並完成寫入後，阻斷回應；前端顯示未確認，再用同一 key 重試並取得原訂單。

第三種情境不能只在送出前攔掉請求，那無法證明「後端已成功、前端不知道」時的恢復能力。可在隔離測試環境以代理層或 Playwright route 先取得後端回應，再模擬瀏覽器收不到回應；同時用資料查詢證明已提交。

保留 Playwright report、失敗 trace、版本與環境、API／資料庫對照，以及有助判讀的畫面。**截圖不是資料一致性的證據，兩者要互相對得上。**

## 八、Step 7：交付證據，不只交付「已完成」

每個 PR 附上：

```markdown
## 變更
- 解決的問題：
- 不包含的範圍：

## 驗證版本
- Commit：
- 環境與執行指令：
- 原始報告位置：

## 驗收對照
- A1：PASS / FAIL / BLOCKED / NOT RUN
  證據：
- A2：PASS / FAIL / BLOCKED / NOT RUN
  證據：
（逐一列完所有驗收條件）

## 證據限制
- 哪些使用 mock？哪些連到真實測試服務？
- 哪些尚未驗證？是否涉及正式環境？

## 風險與回復
- 已知限制：
- 發布觀察項目：
- 回復方式：
```

Reviewer 優先確認需求是否正確、高代價分支是否被覆蓋、證據是否對應本次版本，以及檢查是否被削弱。交易、migration、授權與新架構仍值得深入讀碼。

若由另一個 Agent 審查，讓它讀規格、diff 與原始證據，獨立執行關鍵檢查，不只評論實作代理的摘要。**轉向證據審查，不等於不需要讀程式碼。**

## 九、Step 8：檢查失敗時，用固定方式處理

- **型別／lint 失敗：**修正實作；必要例外限定範圍並說明原因，不直接關閉整條規則。
- **測試失敗：**分類成本次修改、既有問題、環境問題或測試錯誤；不要先改預期值只為變綠。
- **E2E 偶發失敗：**保留 trace，檢查競態、資料隔離與等待條件；不只增加固定 sleep 或重跑到成功。
- **同類問題連續兩輪修不好：**暫停擴大修改，整理最小重現、已排除原因與目前假設，再決定下一步。

最後一條是本文建議的起始門檻，不是影片的固定規則。重新通過也不會抹去前一次失敗，仍須知道為什麼。

## 十、Step 9：發布後，驗證還有最後一段

發布前定義觀察期間、比較基線、告警門檻與負責人。上線後觀察建立訂單 API 的錯誤率與延遲、重複 key／內容衝突次數、交易失敗與一致性指標，以及前端結果未確認狀態的比例。

schema 變更先確認新舊程式相容性。**回退程式版本，不等於資料會自動回到原狀。**測試環境通過，也不等於正式環境已驗證。

把新發現回饋成下一次的保障：

```text
重複出錯 → 補回歸測試
         → 能用 lint 檢查就加入 lint
         → 能靠 API 設計消除就調整 API
         → 只有需要判斷的部分才寫進文字規則
```

## 可直接貼給 AI 的工作指令

```text
請在此 Go＋React 專案完成以下功能：

目標：＿＿
非目標：＿＿
驗收條件：＿＿

請依序執行：
1. 確認 Git 狀態、專案結構、既有實作與測試基線。
2. 找出需求歧義；一般實作細節自行處理，
   影響業務語意、資料安全或不可逆後果的問題才提出確認。
3. 沿用既有 API、架構與工具，不為小功能大規模重構。
4. 將可機械檢查的要求落到型別、lint、測試或資料庫約束。
5. 先完成一條端到端流程，再補失敗、重試與權限案例。
6. 執行相關 Go 與 React 檢查。
7. 涉及 UI 時使用 Playwright 實際操作。
8. 涉及交易或併發時，用真實測試資料庫驗證。
9. 不得為通過檢查而刪除測試、降低標準或隱藏失敗。
10. 交付「驗收條件 → 原始證據」對照，
    附上 commit、環境、指令與重現方式。

同類失敗連續兩輪，先整理最小重現與假設，不持續擴大修改。
狀態區分 PASS、FAIL、BLOCKED、NOT RUN。
測試環境通過，不得寫成正式環境已驗證。
部署與合併依專案既有授權流程執行。
```

## 導入時，先選一個功能就好

不必第一天就建立完整自動化工廠。先挑一個小功能，做到三件事：**驗收條件寫得出來，關鍵檢查能重複執行，完成報告能連到實際證據。**

每碰到一次重複問題，再增加一道有效檢查。

讓 AI 更可靠，不是每次提醒它小心，而是讓錯誤更難發生、更容易被看見。

### 來源與延伸閱讀

- [Lauren Tan — All Code Is Slop (Except Mine)](https://www.youtube.com/watch?v=O_zcc6Xl12g)
- [當人人都能當 AI 的老闆，誰來判斷工作有沒有做好？](/sutra-sutra/posts/everyone-is-an-ai-boss-show-proof/)


## 系列深入閱讀

- [Go 深入篇：交易、併發與冪等恢復](/sutra-sutra/posts/ai-coding-runbook-go-deep-dive/)
- [React 深入篇：未知結果、操作恢復與端對端驗證](/sutra-sutra/posts/ai-coding-runbook-react-deep-dive/)


延伸閱讀：[系列第四篇：PR 洪水的三層煞車](/sutra-sutra/posts/ai-coding-runbook-pr-review/)——用自動檢查、AI Review 與風險導向的人類審查，接住大量程式產出。

套用到現有專案：[套用篇：把 commit 與 push 前的檢查變成自動關卡](/sutra-sutra/posts/ai-coding-runbook-apply/)——把系列中能由機器強制的部分裝進專案。
