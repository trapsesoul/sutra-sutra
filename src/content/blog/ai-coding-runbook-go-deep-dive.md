---
title: "AI Coding Runbook・Go 深入篇：訂單冪等、交易邊界與 Commit 之後的未知"
description: "把「重試不重複下單」拆成可驗證的 Go 與 PostgreSQL 契約：交易擁有權、Read Committed 競爭、請求正規化、Commit 結果不明、期限與真實資料庫測試。"
pubDate: 2026-12-23
tags: ["ai", "go", "postgresql", "testing", "architecture", "runbook"]
---

![漫畫：多次重試通過冪等關卡，資料庫只保留一張訂單。](/sutra-sutra/images/ai-coding-runbook/go-cover.webp)

*封面使用 OpenAI 生成，呈現多次重試通過冪等關卡，資料庫只保留一張訂單。*

[總篇](/sutra-sutra/posts/ai-coding-runbook-go-react/)提出一條開發流程：先定義驗收，再讓 AI 實作，用測試與操作證據交付。[React 深入篇](/sutra-sutra/posts/ai-coding-runbook-react-deep-dive/)處理使用者看見的提交狀態；這篇追進後端最容易被一句「已加 transaction」帶過的部分。

情境不變：React 呼叫 Go API，在 PostgreSQL 建立訂單；**不包含付款與庫存預扣**。網路可能斷線、請求可能重送、服務可能有多個副本。

我們要保證的不是「每個 HTTP request 只執行一次」，而是：

> 在明確的 key 與保留政策下，同一使用者的同一次建立意圖，至多留下同一張訂單；不知道結果時，仍有安全的確認路徑。

**來源與示範界線：**本文引用 Go、PostgreSQL 官方文件與 Stripe 的公開 API 設計。下列資料表、HTTP 契約、重試預算與發布方式，是本文的設計建議，不是來源公司的內部實作。程式是供審查的核心範例，未在本文配套應用中執行，也不是可直接部署的完整服務。

## 一、先定義「同一次」，才有資格談冪等

我們選定以下契約：

| 情況 | API 行為 |
| --- | --- |
| 首次完成 | 201，回傳建立時的訂單摘要 |
| 同一使用者、同 key、同內容 | 201，重播相同摘要，可附重播標頭 |
| 同一使用者、同 key、不同內容 | 409，錯誤碼 `idempotency_mismatch` |
| 尚無法判定結果 | 可回應時用 503 與 `outcome_unknown`；客戶端保留原 key |
| 重播期限已過，仍有 key 紀錄 | 409，錯誤碼 `idempotency_expired`，進入查單流程 |
| 未登入或輸入不合法 | 401／400，不建立訂單 |

這裡的「同內容」不是原始 HTTP body 逐 byte 相等。JSON 欄位順序、空白不同，不應被當成不同購買意圖。

為了聚焦交易，本文把訂單縮成「一種商品、一個數量」。先拒絕未知欄位、多份 JSON、過大 body、非正整數與越界數量，再把已驗證的 `product_id`、`quantity` 放進固定版本的 struct：

```go
// 示意型別；userID 必須來自已驗證的登入身分，不接受 body 指定。
type CreateInput struct {
    ProductID int64
    Quantity  int64
}

type canonicalV1 struct {
    Version   int   `json:"version"`
    ProductID int64 `json:"product_id"`
    Quantity  int64 `json:"quantity"`
}

// 前置條件：ProductID > 0，Quantity 在 1..1000。
// 不含客戶端價格；金額由資料庫商品資料決定。
func canonical(in CreateInput) ([]byte, error) {
    return json.Marshal(canonicalV1{1, in.ProductID, in.Quantity})
}
```

這不是通用 JSON canonicalization 演算法，而是這個 API 的**固定、版本化序列化規則**。若日後支援多品項，必須決定重複商品如何合併、排序是否有意義、合併數量是否溢位；不能讓 AI 默默用排序「修好」其實有業務意義的差異。

金額不能加入客戶端意圖比較：同 key 重試時，商品售價可能已改變，但我們仍應重播原訂單。反過來，不同 key 即使內容完全一樣，也可能代表使用者真的想再買一次。

[Stripe 的公開冪等文件](https://docs.stripe.com/api/idempotent_requests)提供了一個具體參照：其 API v1 比較重試參數，並保存開始執行後的回應，包含部分失敗回應。**本文只借鏡「key 綁定參數與結果」；不照抄 Stripe 的所有錯誤快取政策，也不把它推論成付款實作指南。**

## 二、交易只能有一個擁有者

[Go 官方交易指南](https://go.dev/doc/database/execute-transactions)強調，`sql.Tx` 的操作使用同一條連線；交易進行時混用 `sql.DB` 的查詢，會在交易外執行，可能得到不一致狀態，甚至造成 deadlock。

因此，這個功能由 application service 擁有交易：

- service 呼叫 `BeginTx`、決定 `Commit`，並安排 `Rollback`。
- PostgreSQL repository 接收明確的 `*sql.Tx`；不偷偷另開交易。
- handler 解析 HTTP 與映射錯誤，不決定哪一筆資料先提交。
- 交易內不呼叫外部 API、不寄信，也不等待 React 回應。

若採用 Unit of Work 抽象，也必須有相同的單一擁有者。僅定義一個讓 `*sql.DB` 與 `*sql.Tx` 都能符合的介面，並不能防止傳錯物件；關鍵寫入可以使用 transaction-bound repository，讓錯誤更難發生。

本例只承諾 PostgreSQL 內的原子性。未來若要發事件，應另設同交易寫入的 outbox 與消費端去重，而不是把訊息送出視為 SQL rollback 能撤銷的事情。

## 三、把競爭交給唯一約束，不交給程序內的鎖

以下 SQL 是核心模型。假設既有 `orders(id)` 為 bigint 主鍵；正式 schema 還需要使用者、商品等外鍵與金額約束。

```sql
CREATE TABLE order_requests (
    user_id           bigint NOT NULL,
    key               text NOT NULL CHECK (octet_length(key) BETWEEN 1 AND 128),
    canonical_payload bytea NOT NULL,
    order_id          bigint REFERENCES orders(id),
    response_body     bytea,
    replay_until      timestamptz,
    PRIMARY KEY (user_id, key),
    CHECK (
      (order_id IS NULL AND response_body IS NULL AND replay_until IS NULL)
      OR
      (order_id IS NOT NULL AND response_body IS NOT NULL AND replay_until IS NOT NULL)
    )
);
```

這張表只服務建立訂單。若跨 endpoint 共用，唯一範圍還需加入 operation；若系統是多租戶，身分範圍也要納入 tenant。

`canonical_payload` 保存正規化後的 bytes，直接比較，不依賴只存摘要。範例沒有姓名或地址；若擴充敏感欄位，保留期間與存取權限必須一起重設。

交易先插入尚未完成的紀錄，再建立訂單，最後補上回應。這個中間狀態不會被其他交易讀到，但**CHECK 並未禁止開發者誤把未完成紀錄提交**。service 的單一提交出口、整合測試與異常監控都是必要條件；要求資料庫也強制此不變量時，可另設 deferred constraint trigger，但這不在範例內。

唯一約束保護的是跨程序、跨服務副本的競爭。Go mutex 只能保護同一個程序；「先 SELECT，沒有才 INSERT」則可能讓兩個 request 都看到沒有。

## 四、Read Committed：衝突後必須是另一個 SELECT

這個設計明確使用 PostgreSQL Read Committed。

先嘗試：

```sql
INSERT INTO order_requests (user_id, key, canonical_payload)
VALUES ($1, $2, $3)
ON CONFLICT (user_id, key) DO NOTHING
RETURNING key;
```

兩個相同 key 的交易 A、B 同時進來：

1. A 插入紀錄，繼續建立訂單。
2. B 的 INSERT 等待 A 的結果；等待有可能逾時，不保證立即得到答案。
3. A 提交，B 的 INSERT 不插入，也沒有 RETURNING row。
4. B **另外送出一個 SELECT statement**，取得 A 已提交的內容與回應。
5. 若 A 回滾，B 則可能成功插入，成為真正執行者。

為什麼強調「另外」？[PostgreSQL 17 官方隔離層級文件](https://www.postgresql.org/docs/17/transaction-iso.html#XACT-READ-COMMITTED)說明：`ON CONFLICT DO NOTHING` 可能因另一交易而不插入，即使該資料在這個 INSERT 的 snapshot 中不可見；Read Committed 的下一個 command 才會取得新的 snapshot。

因此不要把 INSERT 與查詢既有資料硬塞進同一個 CTE，再假設永遠能取回一列。也不要捕捉一般 unique violation 後，直接在已中止的 PostgreSQL 交易中 SELECT；若沒用 savepoint 恢復，交易不能繼續。本文用明確 conflict target 的 `DO NOTHING` 避開這條路。

這個推理也不能原封不動移植到 Repeatable Read。換 isolation level，就是改了演算法前提，需要重新驗證與設計整筆交易重試。

## 五、Go 核心路徑：一眼看得出誰能 Commit

以下省略 import、HTTP 層與錯誤型別宣告；`Reply` 含 `Status int`、`Body []byte`。錯誤名稱是待實作的 domain errors，不是 Go 內建值。

```go
func CreateOrder(
    ctx context.Context, db *sql.DB,
    userID int64, key string, in CreateInput,
) (Reply, error) {
    payload, err := canonical(in) // 呼叫前已完成身分、key、輸入驗證
    if err != nil { return Reply{}, err }

    tx, err := db.BeginTx(ctx, &sql.TxOptions{
        Isolation: sql.LevelReadCommitted,
    })
    if err != nil { return Reply{}, err }
    defer tx.Rollback() // Commit 成功後會是 ErrTxDone，不會撤銷已提交資料

    var claimed string
    err = tx.QueryRowContext(ctx, `
        INSERT INTO order_requests (user_id, key, canonical_payload)
        VALUES ($1, $2, $3)
        ON CONFLICT (user_id, key) DO NOTHING
        RETURNING key`, userID, key, payload).Scan(&claimed)

    if errors.Is(err, sql.ErrNoRows) {
        var stored, body []byte
        var orderID sql.NullInt64
        var expired sql.NullBool

        // 獨立 statement：在 Read Committed 取得新的 snapshot。
        err = tx.QueryRowContext(ctx, `
            SELECT canonical_payload, response_body, order_id,
                   replay_until <= clock_timestamp()
            FROM order_requests
            WHERE user_id = $1 AND key = $2`,
            userID, key).Scan(&stored, &body, &orderID, &expired)
        if err != nil { return Reply{}, err }
        if !bytes.Equal(stored, payload) {
            return Reply{}, ErrIdempotencyMismatch
        }
        if !orderID.Valid || !expired.Valid || len(body) == 0 {
            return Reply{}, ErrIncompleteRecord
        }
        if expired.Bool { return Reply{}, ErrIdempotencyExpired }
        // 本分支沒有修改資料；defer rollback 釋放交易即可。
        return Reply{Status: 201, Body: body}, nil
    }
    if err != nil { return Reply{}, err }

    // 必須只用這個 tx：讀伺服器售價、寫訂單與固定金額。
    // 不含付款或庫存扣減。商品不存在時回傳 domain error。
    order, err := insertOrderAtServerPrice(ctx, tx, userID, in)
    if err != nil { return Reply{}, err }

    // 回應是建立當下的 immutable snapshot，不讀目前可能已變更的訂單狀態。
    body, err := json.Marshal(order)
    if err != nil { return Reply{}, err }

    result, err := tx.ExecContext(ctx, `
        UPDATE order_requests
        SET order_id = $3, response_body = $4,
            replay_until = clock_timestamp() + interval '24 hours'
        WHERE user_id = $1 AND key = $2 AND order_id IS NULL`,
        userID, key, order.ID, body)
    if err != nil { return Reply{}, err }
    n, err := result.RowsAffected()
    if err != nil { return Reply{}, err }
    if n != 1 { return Reply{}, ErrIncompleteRecord }

    if err := tx.Commit(); err != nil {
        // 保留 cause 供內部分類；不可把已算出的 order 當成成功回應。
        return Reply{}, fmt.Errorf("%w: %w", ErrOutcomeUnknown, err)
    }
    return Reply{Status: 201, Body: body}, nil
}
```

`insertOrderAtServerPrice` 是刻意留下的實作邊界，不是藏起「已經完成」的程式。例如單品訂單可以用以下 SQL 取得當次 statement 看見的伺服器售價，同時寫入訂單：

```sql
-- 假設 orders 有以下欄位；金額使用最小貨幣單位整數。
INSERT INTO orders (user_id, product_id, quantity, unit_price_minor, total_minor)
SELECT $1, p.id, $3::bigint, p.price_minor,
       p.price_minor * $3::bigint
FROM products p
WHERE p.id = $2 AND p.active = true
RETURNING id, total_minor;
```

helper 要處理無商品、掃描錯誤與金額溢位；商品價格與數量要有合理上限。實際折扣、稅額、多幣別與價格有效期不在此模型內。回傳 DTO 的欄位與 JSON tag 也必須固定，不能直接序列化含內部欄位的資料庫 entity。本系列統一使用 `{ "id": "42", "status": "created" }` 作為核心回應形狀：bigint 訂單 ID 轉成字串，避免 JavaScript 整數精度問題；可另附固定的金額摘要。HTTP 請求欄位使用 `product_id` 與 `quantity`，前端商品選項的字串值應先驗證並轉成安全整數。400 的確定未寫入驗證錯誤碼統一為 `INVALID_ORDER`，與 React 篇一致。

重播分支成立的另一個前提是：紀錄不可被其他 writer 改寫或並行刪除。若 SELECT 意外找不到，不應直接宣告「可以重新下單」；那代表資料保留政策或寫入路徑違反假設，應記錄並查明。

## 六、Commit 回傳錯誤，不等於「資料庫什麼都沒做」

最危險的失敗發生在這裡：

```text
PostgreSQL 寫入並提交 → 回覆在網路中遺失 → Go 收到錯誤
```

[Go 官方指南](https://go.dev/doc/database/execute-transactions)指出 Commit 失敗時不能採信交易中的查詢結果。這不代表所有錯誤都一樣：某些 SQLSTATE 能表明交易已中止；但連線中斷等情況，應保留「結果未知」這個分類。

上面的精簡程式保守地把所有 Commit error 包成 unknown。正式版可依使用的 driver 與錯誤來源再細分，不能靠字串包含「timeout」就認定已回滾。

恢復方式是重新建立連線，以**相同使用者、相同 key、相同 payload**確認。查到既有紀錄就核對與重播；單次查不到也不能證明原操作失敗，因為原交易可能仍在完成中。需要重試建立時，仍走相同唯一約束流程，讓資料庫裁決，而不是先換 key。

讀取應走可提供所需一致性的 primary；讀 replica 的延遲可能把「尚未同步」偽裝成「沒有訂單」。

也不要在呼叫 Commit 失敗後，再靠 deferred Rollback 的結果推論是否曾提交。Rollback 是資源管理，不是時間倒流。

## 七、取消、重試與期限，必須一起設計

[`database/sql.BeginTx` 的契約](https://pkg.go.dev/database/sql#DB.BeginTx)說明 context 用到交易提交或回滾；context 被取消時，套件會回滾交易，Commit 也會回報錯誤。但 HTTP 中斷、driver 取消支援、伺服器實際提交與本機收到取消的時間點，不能視為同一件事。

本文建議請求使用有上限的 context，資料庫另設合理的 lock／statement timeout。不要為了「一定完成」把所有操作換成沒有期限的 `context.Background()`。若產品真的需要離線完成，應明確改成持久化工作流程，而不是偷偷讓 HTTP request 長生不死。

重試政策可以先從以下**示例預算**開始，再以延遲資料調整：

- 最多三次嘗試，且包含退避等待在內的總時間不超過兩秒。
- 已確認回滾的 serialization failure（40001）、deadlock（40P01），重新開始整筆交易，不只重跑最後一句 SQL。
- 使用帶隨機抖動的退避；父 context 取消就停止本輪。
- 400、401、參數不符的 409 不自動重試。
- Commit unknown 走相同 key 的確認／重試流程，不混成普通可重試錯誤。
- 由一層負責自動重試，避免前端、代理與服務各重試三次，變成流量倍增。

重試耗盡不等於業務失敗。前端應停在可恢復的 unknown，保留原 key 與操作內容；如何呈現，見 [React 深入篇](/sutra-sutra/posts/ai-coding-runbook-react-deep-dive/)。

再來是 TTL。Stripe API v1 的[公開文件](https://docs.stripe.com/api/idempotent_requests)明確說明 key 至少保留 24 小時，移除後同 key 會視為新請求。這是它的契約，不是所有系統都適用的安全常數。

**本文選擇不同政策：24 小時是回應重播期限，不是刪除 key 的時間。**到期後保留 key、payload 與 order 的映射，回傳 expired，透過經身分驗證的查單流程處理。這使晚到的重試不會因清理工作而建立第二張訂單。

此範例因此有持續增加的儲存成本，沒有實作清理器。若要刪回應 bytes，先修改 CHECK 與狀態模型，保留能拒絕舊 key 的 tombstone；若連 tombstone 都刪掉，就必須承認永久去重保證不再成立。需要硬性期限時，可另設伺服器簽發、可拒絕過期的操作識別協定，不能只寫一句「TTL 到了清掉」。

canonical version 也有保留期問題：滾動發布的新舊服務必須能理解仍有效的舊版本。不能升級序列化規則後，讓昨天的合法重試突然變成不同 payload。

## 八、測試要控制時序，不只發很多 goroutine

Mock 適合驗證分支與錯誤映射，無法證明 PostgreSQL 的等待、snapshot 與提交行為。整合測試應使用與正式環境相同主要版本的 PostgreSQL、真正 migration，以及至少兩條獨立連線。

不要只靠 `time.Sleep` 猜 A 已插入。測試可在 A 插入後用 barrier 暫停，啟動 B；利用測試鉤子與資料庫等待狀態確認 B 進入競爭，再讓 A 提交或回滾。所有等待都要有 deadline。

| 測試情境 | 必須觀察的資料庫與 API 結果 |
| --- | --- |
| A 提交，B 同 key 同內容 | B 重播同 body；訂單與完成紀錄各一筆 |
| A 提交，B 同 key 不同內容 | B 得到 mismatch；原金額與訂單未被改寫 |
| A 在寫訂單後失敗 | A 的訂單與 claim 一起消失；B 可成為建立者 |
| 同內容、不同 key | 可以建立兩張訂單，沒有過度去重 |
| 不同使用者、同 key | 彼此不衝突；查單不能跨使用者 |
| A 成功但 HTTP 回應遺失 | 原 key 重送取得原訂單，數量仍是一 |
| B 等鎖時 context 取消 | B 停止等待；A 的成功不受影響；B 之後可安全重試 |
| 售價改變後重播 | 回傳原摘要，不重新計價 |
| 重播期限到期 | expired；紀錄仍在；沒有第二張訂單 |
| 部署前後的 canonical version | 支援期間內的重試不因版本切換失效 |

測 Commit unknown 需要更細的故障注入：分別驗證「提交前斷線」與「資料庫提交成功，但 driver 沒收到成功回覆」。可使用資料庫協定代理，或測試用 driver wrapper 在真實 Commit 成功後故意回傳連線錯誤。後者驗證的是應用程式的錯誤分類與恢復，不能證明真實網路所有時序都涵蓋；測試報告要說清楚。

另外保留 Go 檢查：

```bash
go vet ./...
go test ./...
go test -race ./...
# 專案確實建立 integration build tag 與 DB fixture 後才適用：
go test -tags=integration -count=1 ./internal/order/...
```

[Go race detector 官方文件](https://go.dev/doc/articles/race_detector.html)明確指出，它只能找到執行期間碰到的資料競爭。更重要的是，**Go 記憶體沒有 data race，不代表兩個程序沒有 SQL 邏輯競爭**。race detector 不能取代上述整合測試；測試未執行的分支也不會憑空獲得保證。

## 九、讓 AI 交付證據，而不是一句「已處理併發」

這份工作可以交給 Agent，但驗收不能只看函式有沒有 `defer tx.Rollback()`。

可以直接給它這樣的任務邊界：

> 只實作建立訂單。先列出交易擁有者、canonical 規則與有效期限；所有資料寫入必須在同一個 sql.Tx。說明相同 key 競爭時的 statement 順序，提交真實 PostgreSQL 測試結果。Commit 結果不明時保留原 key。不得引入付款、庫存預扣或把未執行測試標成通過。

交付證據至少包含：

- commit、Go／driver／PostgreSQL 版本、migration 版本與可重跑指令。
- 每個併發案例的時序控制方式、原始測試結果與失敗輸出。
- 經去識別的 request／trace ID、回應與資料庫查詢，能對應到同一張訂單。
- 未實作的 helper、未執行的故障注入，以及對保留政策的假設。

發布也不是「測試綠了就全部切換」。先部署 schema 與相容程式，再小流量啟用；所有建立訂單入口必須遵守同一套協定。舊版若完全忽略 key，混合部署就沒有整體去重保證，需用路由或功能開關讓此功能只進入相容版本。

觀察重播比例、mismatch、unknown、鎖等待、交易延遲、連線池等待與未完成紀錄。metric label 不放原始 key 或 user ID，避免敏感資料與高基數問題；需要追查時使用受控日誌關聯。

若 unknown 或等待時間明顯上升，暫停新流量並調查。回退版本也不能關掉唯一約束或抹除 key 紀錄；回退後仍要保留既有操作的查詢與安全重試能力。

## 結語：可靠不是從不失敗，而是不把未知說成失敗

這個功能真正困難的地方，不是寫出 INSERT，而是回答：

**兩個請求撞在一起時誰能建立？回覆不見了怎麼查？期限到了還承諾什麼？**

把這些答案放進 schema、交易邊界、錯誤契約與可控制時序的測試，AI 才有可遵守、可驗證的工作環境。

總篇的 Runbook 在這裡變得具體：不是要求 AI「注意一致性」，而是要求它拿出足以讓別人重現一致性的證據。


延伸閱讀：[系列第四篇：PR 洪水的三層煞車](/sutra-sutra/posts/ai-coding-runbook-pr-review/)——用自動檢查、AI Review 與風險導向的人類審查，接住大量程式產出。

套用到現有專案：[套用篇：把 commit 與 push 前的檢查變成自動關卡](/sutra-sutra/posts/ai-coding-runbook-apply/)——把系列中能由機器強制的部分裝進專案。
