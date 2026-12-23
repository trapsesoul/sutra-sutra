---
title: "React 深入篇：別把網路失敗當訂單失敗，讓 AI 寫出可恢復的提交流程"
description: "延續 Go × React AI Coding Runbook，從未知結果、冪等操作生命週期、request ownership 到 RTL、MSW 與真實後端 Playwright 測試，建立能驗收的 React 訂單流程。"
pubDate: 2026-12-23
tags: ["ai", "react", "typescript", "testing", "playwright", "workflow"]
---

![漫畫：網路回應中斷時，畫面保留未知狀態並安全找回原訂單。](/sutra-sutra/images/ai-coding-runbook/react-cover.webp)

*封面使用 OpenAI 生成，呈現網路回應中斷時，畫面保留未知狀態並安全找回原訂單。*

使用者按下「建立訂單」，轉圈幾秒，畫面顯示「失敗，請再試一次」。

後端真的失敗了嗎？

也許 PostgreSQL 已經提交交易，只是回應在回到瀏覽器前遺失。使用者照著指示重試，前端產生新 key，最後建立兩張訂單。每一個畫面都像正常運作，單元測試也可能全綠。

這是 [Go × React 開發 Runbook](/sutra-sutra/posts/ai-coding-runbook-go-react/) 的 React 深入篇。沿用 **React＋TypeScript、Go API、PostgreSQL 的建立訂單功能，不包含付款或庫存預扣**。後端交易與唯一性保障見 [Go 深入篇](/sutra-sutra/posts/ai-coding-runbook-go-deep-dive/)；這篇處理前端最容易被一句「加 loading 和 error」略過的部分。

**來源界線：**React、TanStack Query、Testing Library、MSW、Playwright 與 Zod 文件提供工具行為；TkDodo 的公開教學提供 mutation 設計經驗。下文的訂單狀態機、持久化範圍、測試分層與交付門檻，是本文針對共同情境的設計建議，不是這些來源已實作的訂單案例。所有程式碼皆為示意片段，不是可直接執行的完整應用，也不代表本文已跑過示範系統。

## 一、先定義「不知道」，才能正確顯示失敗

`isLoading`、`isError`、`isSuccess` 描述的是請求工具的觀察結果，不一定是業務事實。

前端需要區分：

| 狀態 | 已知事實 | 允許的下一步 |
| --- | --- | --- |
| idle | 尚未提交這次意圖 | 編輯、送出 |
| submitting | 已開始傳送，尚未取得可信結果 | 等待，禁止另一筆新提交 |
| succeeded | 得到有效且符合契約的訂單結果 | 顯示訂單，明確開始下一筆 |
| rejected | 契約明確保證這次操作未建立訂單 | 修改內容後建立新操作 |
| unknown | 無法確認是否已建立訂單 | 保留操作，查詢或同 key 重試 |

`unknown` 包含連線中斷、逾時、無法解讀的成功回應，以及沒有「保證未寫入」語意的伺服器錯誤。不能看到 500 就推論資料庫沒有提交。

400 也不是天然安全：必須由 API 契約保證該驗證錯誤出現在寫入之前。401 需要登入恢復與身分核對，不應順手清掉待確認操作。409 若代表「同 key 不同內容」，更不能直接引導換 key；原 key 可能已有訂單，應保留原操作並對帳。

本文建議把這些規則寫在 API 契約及測試名稱裡，而不是留給畫面文案猜測。

## 二、key 的生命週期，是「一次意圖」而不是「一次 fetch」

一個常見錯誤是把 `crypto.randomUUID()` 放在 API 函式內。每次重試都會得到新 key，冪等機制就失效了。

另一個較隱蔽的錯誤是保留 key，卻重新讀取目前表單。第一次買兩件，等待時改成三件，重試送出的是同 key、不同 payload。

正確的操作單位應是不可變的 envelope：

```ts
// 示意：草稿驗證與正規化完成後，第一次送出前才建立。
type Operation = Readonly<{
  key: string;
  actorId: string;
  body: string;       // 固定的 JSON 字串，不再從可變表單重建
  createdAt: number;
  schemaVersion: 1;
}>;

function createOperation(
  actorId: string,
  input: { productId: number; quantity: number }
): Operation {
  return Object.freeze({
    key: crypto.randomUUID(),
    actorId,
    body: JSON.stringify({
      product_id: input.productId,
      quantity: input.quantity,
    }),
    createdAt: Date.now(),
    schemaVersion: 1,
  });
}
```

金額仍由 Go 後端計算，不把客戶端價格當交易事實。`Object.freeze` 不是深度凍結；這裡選用字串，是為了讓送出的 body 自然固定。若使用巢狀物件，僅標示 `Readonly` 不足以阻止其他參照修改內容。

### 重新整理之後，承諾還有效嗎？

只放在 `useRef`，頁面重載就消失。只記 key、不記 payload，恢復時也無法安全重送。

本文建議先明確選一個產品範圍：**同一分頁、同一登入身分，重新整理後可以恢復；不承諾關閉分頁後或跨裝置恢復。**可用 `sessionStorage` 保存最小 envelope，但這是恢復媒介，不是安全儲存庫。不要放 token、完整個資或支付資料；本例只包含商品、數量與操作識別資料。

具體順序是：

1. 驗證草稿，建立 envelope。
2. **先成功保存，再發送請求。**儲存失敗且產品承諾重載恢復時，停在尚未提交，顯示可理解的錯誤。
3. 回應成功時保存已確認結果，再更新畫面；若保存失敗，仍可顯示已取得的成功結果，但不能宣稱重載恢復已持久化。
4. 重載讀到未完成 envelope，一律恢復為 `unknown`，而不是 `idle`。
5. 只有明確成功或確認未寫入後，才能結束這次操作；建立下一筆必須是明確的新意圖。

恢復讀取也要做 runtime schema validation，核對 schema 版本、登入身分與操作有效期。不同帳號不得送出上一個帳號的 envelope；登出與換帳號時隱藏其資料並阻止自動重試。若要支援稍後切回恢復，需另外定義隔離與保留策略。

前端的保存期限不能超過後端保證的冪等期限。過期不是「可以換 key 再試」的證據，而是停止自動重送，改查詢訂單或交由支援流程確認。關閉分頁、清除儲存空間、跨分頁協作，若也在產品承諾內，就需要伺服器端操作紀錄等更完整的設計。

## 三、reducer 管合法轉移，hook 管誰有權提交結果

不要把 `setLoading(false)`、`setError(null)`、`setOrder(...)` 分散到多個 callback。這很容易形成「畫面顯示成功，另一個舊請求又把它改成失敗」。

以下示意 reducer 的核心：每次傳送有自己的 `attempt`，但重試仍沿用同一個 operation。

```ts
type Order = { id: string; status: "created" };
type Outcome =
  | { kind: "success"; order: Order }
  | { kind: "rejected"; message: string }
  | { kind: "unknown"; message: string };

type State =
  | { tag: "idle" }
  | { tag: "submitting"; op: Operation; attempt: number }
  | { tag: "unknown"; op: Operation; message: string }
  | { tag: "rejected"; op: Operation; message: string }
  | { tag: "succeeded"; op: Operation; order: Order };

type Action =
  | { type: "start"; op: Operation; attempt: number }
  | { type: "settle"; key: string; attempt: number; result: Outcome };

function reducer(state: State, action: Action): State {
  if (action.type === "start") {
    const fresh = state.tag === "idle";
    const retry =
      state.tag === "unknown" &&
      state.op.key === action.op.key &&
      state.op.actorId === action.op.actorId &&
      state.op.body === action.op.body;

    return fresh || retry
      ? { tag: "submitting", op: action.op, attempt: action.attempt }
      : state;
  }

  if (
    state.tag !== "submitting" ||
    state.op.key !== action.key ||
    state.attempt !== action.attempt
  ) return state; // 舊回應沒有改寫目前狀態的資格

  const { op } = state;
  const result = action.result;
  if (result.kind === "success")
    return { tag: "succeeded", op, order: result.order };
  if (result.kind === "rejected")
    return { tag: "rejected", op, message: result.message };
  return { tag: "unknown", op, message: result.message };
}
```

這不是完整狀態機：恢復、確認結束、開始下一筆與身分切換 action 仍須補上，不能偷用任意 `reset()` 跳過業務條件。

更重要的是，**reducer 拒絕 start，不會撤銷已經發出的 fetch。**hook 必須在副作用之前做同步 ownership 檢查，而不能等待下一次 render 的 disabled 按鈕。

```ts
// hook 內部示意片段：省略初始化、恢復及 UI API。
const owner = useRef<{
  op: Operation;
  phase: "ready" | "running" | "unknown" | "done";
  attempt: number;
  controller?: AbortController;
} | null>(null);

async function sendOwned() {
  const current = owner.current;
  if (!current ||
      (current.phase !== "ready" && current.phase !== "unknown")) return;

  current.phase = "running"; // await 之前鎖住；同一 tick 第二次呼叫會被擋
  const attempt = ++current.attempt;
  const controller = new AbortController();
  current.controller = controller;
  dispatch({ type: "start", op: current.op, attempt });

  const result = await postOrder(current.op, controller.signal);
  if (owner.current !== current || current.attempt !== attempt) return;

  current.phase = result.kind === "unknown" ? "unknown" : "done";
  dispatch({
    type: "settle", key: current.op.key, attempt, result,
  });
}
```

第一次提交建立並保存 envelope 後才設定 owner；重試只呼叫 `sendOwned()`，不接受新的草稿參數。本文的 `postOrder` 契約是把傳輸與解碼失敗轉成 `Outcome`，不讓它拋出未處理的 Promise rejection。正式版本還要加入逾時、持久化結果與恢復鎖，並測試儲存失敗分支。

元件卸載時，可以在 Effect cleanup 將 `owner.current` 清空，再 abort 該 controller，讓舊請求失去更新這個元件的資格；**不要因此刪掉持久化 envelope**。回到頁面時，恢復層仍需把它當待確認操作。需要跨路由持續提交時，則將 owner 放到更長生命週期的 provider 或操作管理器，而非讓頁面元件擁有它。

[React 的 useEffect 文件](https://react.dev/reference/react/useEffect#fetching-data-with-effects) 用 cleanup 的 `ignore` 旗標示範如何避免回應順序造成競態。這支持「舊回應不可覆寫目前畫面」的原則；上面的 operation／attempt 設計則是本文針對寫入流程的延伸。abort 只能結束前端等待，不能當成伺服器回滾證明。

## 四、提交放 event handler；Effect 用來同步與清理

[React 官方〈You Might Not Need an Effect〉](https://react.dev/learn/you-might-not-need-an-effect) 明確用購買 POST 舉例：由特定使用者互動引起的行為，通常應放在對應 event handler。

因此表單的 `onSubmit` 可以驗證草稿、建立操作並呼叫提交。不要寫成：

```ts
// 不建議：把「想送出」塞進 state，再用 Effect 推動交易。
useEffect(() => {
  if (shouldSubmit) createOrder(form);
}, [shouldSubmit, form]);
```

表單物件變動、重新掛載、依賴變動都會增加推理負擔。Strict Mode 的開發檢查也不是可以關掉就消失的設計問題。

Effect 仍有合理用途：訂閱連線狀態、清理等待中的請求，或在登入身分確認後載入恢復資料。但「載入恢復資料」不等於「每次掛載自動 POST」。本文選擇先顯示待確認狀態，由使用者查詢或重試；若產品要自動恢復，需把它設計成同一操作的受控重試。

### TanStack Query 能替我們做多少？

TkDodo 的公開教學 [Mastering Mutations in React Query](https://tkdodo.eu/blog/mastering-mutations-in-react-query) 對比 declarative query 與 imperative mutation：建立資料不該像讀取資料一樣，隨視窗重新聚焦就再做一次。這是公開工程教學，不是本文訂單系統的生產案例或成效報告。

[TanStack Query mutation 文件](https://tanstack.com/query/latest/docs/framework/react/guides/mutations) 說明 mutation 預設不自動重試，也提醒傳給 `mutate` 的額外 callbacks 可能在元件卸載後不執行。已有這套工具的專案應沿用它，不必另造請求框架；但不可直接把 `isError` 翻譯成「訂單沒有成立」。

若用 `useMutation`，把完整 immutable envelope 作為 variables，讓 mutation function 使用裡面的 key 與 body；不要在 function 中產生 key。對本文流程可先設 `retry: false`，明確管理恢復；未來加入重試策略時，仍要維持 envelope、不超過有效期、區分確定拒絕與未知結果。快取失效或 optimistic update 都不能替代這份業務契約。

## 五、TypeScript 不會驗證網路；壞掉的 201 也可能已經寫入

`await response.json() as Order` 只是在告訴編譯器「相信我」。API 若回傳 HTML、缺少 id，或 schema 已經改版，型別不會在執行期救你。

[Zod 的基礎文件](https://zod.dev/basics) 說明 `safeParse` 會回傳可辨別的成功／失敗結果。本文用它將外部資料留在邊界：

```ts
import { z } from "zod";

const OrderSchema = z.object({
  id: z.string().min(1),
  status: z.literal("created"),
});
const RejectionSchema = z.object({
  code: z.literal("INVALID_ORDER"),
  message: z.string(),
});

async function postOrder(
  op: Operation,
  signal: AbortSignal
): Promise<Outcome> {
  try {
    const response = await fetch("/api/orders", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "Idempotency-Key": op.key,
      },
      body: op.body,
      signal,
    });
    const json: unknown = await response.json();

    // 本文契約：首次建立與同操作重播皆為 201，與 Go 篇一致。
    if (response.status === 201) {
      const parsed = OrderSchema.safeParse(json);
      if (parsed.success) return { kind: "success", order: parsed.data };
    }
    if (response.status === 400) {
      const parsed = RejectionSchema.safeParse(json);
      // 僅接受契約保證「未寫入」的特定錯誤碼。
      if (parsed.success)
        return { kind: "rejected", message: parsed.data.message };
    }
    return { kind: "unknown", message: "結果未確認，請查詢或重試原操作。" };
  } catch {
    return { kind: "unknown", message: "尚未取得可靠結果，訂單可能已建立。" };
  }
}
```

正式版本應為登入過期、key 衝突與格式不符提供不同恢復指引及診斷碼；這裡保守歸入 unknown，沒有宣稱它們的業務結果相同。也要把逾時、網路錯誤、解碼錯誤分開記錄，不把原始 payload 或敏感資料直接印進 log。

關鍵是：**即使 201 的 JSON 不合 schema，也不能改用新 key 再送一次。**驗證失敗是客戶端無法信任回應，不是交易未成立。

## 六、無障礙不是加一個 spinner

對看不見畫面或只用鍵盤的人，「正在轉圈」幾乎沒有資訊。

本文建議使用真正的 `form`、`label` 與 `button`；欄位錯誤以 `aria-describedby` 關聯，無效欄位標記 `aria-invalid`。提交進度可用穩定存在的 `role="status"` 區域宣告，急需處理的錯誤使用 `role="alert"`，避免所有訊息都反覆打斷讀屏。

unknown 的文案應是：

> 尚未確認訂單結果，請勿重新建立。你可以重試原操作，我們會使用相同的操作編號。

重試按鈕叫「重試原操作」，不是含糊的「再試一次」。恢復後顯示原商品與數量摘要，而不是默默套用目前草稿。未知結果期間可鎖住該操作的編輯，或將新草稿與待確認操作分區，不能讓使用者誤認為修改會套用到原重試。

錯誤後將焦點移到錯誤摘要或第一個無效欄位；成功後提供可聚焦的訂單摘要／連結。不要因為按鈕 disabled 就把使用者留在無法理解的位置。自動化檢查能驗證角色、名稱與焦點，仍需要鍵盤和讀屏的實際檢查。

## 七、RTL＋MSW：測「前端守住承諾」，不是假裝資料庫已驗證

[Testing Library 的事件指南](https://testing-library.com/docs/guide-events/) 指出單一 `fireEvent.click` 不等同真實互動序列，可考慮 user-event 或真實環境測試。[MSW 的請求攔截文件](https://mswjs.io/docs/http/intercepting-requests/) 則提供 handler 層的攔截方式。

以下 RTL＋MSW 示意測試，驗證網路錯誤後重試保留同一份 envelope：

```tsx
// 示意：需自行配置 Vitest、RTL、user-event、MSW server 與測試隔離。
// /api/orders 的相對 URL 需與測試環境 base URL 一致。
it("網路錯誤後重試原 key 與原 body", async () => {
  const seen: Array<{ key: string | null; body: string }> = [];
  server.use(
    http.post("/api/orders", async ({ request }) => {
      seen.push({
        key: request.headers.get("Idempotency-Key"),
        body: await request.text(),
      });
      if (seen.length === 1) return HttpResponse.error();
      return HttpResponse.json(
        { id: "order-42", status: "created" }, { status: 201 }
      );
    })
  );

  const user = userEvent.setup();
  render(<CreateOrderForm actorId="customer-test" />);
  await user.selectOptions(screen.getByLabelText("商品"), "1");
  await user.clear(screen.getByLabelText("數量"));
  await user.type(screen.getByLabelText("數量"), "2");
  await user.click(screen.getByRole("button", { name: "建立訂單" }));

  expect(await screen.findByRole("alert")).toHaveTextContent("尚未");
  await user.click(screen.getByRole("button", { name: "重試原操作" }));
  expect(await screen.findByText(/order-42/)).toBeVisible();
  expect(seen).toHaveLength(2);
  expect(seen[0].key).toBeTruthy();
  expect(seen[1]).toEqual(seen[0]);
});
```

這個案例**沒有**證明第一個請求到過 Go，更沒有證明 PostgreSQL 只寫了一筆。MSW 的錯誤回應只是在製造前端可觀察的傳輸失敗。

還應補上幾個不同風險，而不是只增加成功案例：

- 回傳 201 但 schema 錯誤：進入 unknown，保留 envelope。
- 尚未 settle 時同步呼叫提交兩次：owner 只發一次請求；這是 hook 邊界測試，不只靠點已 disabled 的按鈕。
- reducer 收到舊 attempt 或另一個 key 的結果：目前狀態不變。
- 卸載後重新掛載：讀取保存操作，顯示 unknown；這仍不是瀏覽器 reload 的完整證明。
- 保存失敗：第一次提交不得發送；已確認成功後保存失敗，不得改口說訂單失敗。
- 切換帳號或操作過期：不能自動重試。
- 鍵盤提交、錯誤焦點與狀態宣告：可操作且訊息有可存取名稱。

每個案例都應指出它驗證的是哪一個邊界。

## 八、Playwright：先讓真後端提交，再把回應丟掉

只有 `route.abort()` 不夠；那可能是在請求抵達後端前就阻擋，完全沒測到最危險的時間窗。

[Playwright Route API](https://playwright.dev/docs/api/class-route#route-fetch) 說明 `route.fetch()` 會取得上游結果，但不直接 fulfill 給頁面。因此可以先取得真實 Go API 回應，再 abort 瀏覽器原本的請求。

以下示意測試依賴隔離的真實 PostgreSQL、已登入的獨立測試使用者，以及只存在測試程式中的 DB fixture。不是要把查資料庫的管理端點公開在正式服務。

```ts
// 示意：test 為專案擴充 fixture，提供 db、actor 與登入好的 page。
// Playwright config 設定 serviceWorkers: "block"，此組 E2E 不啟用 MSW。
test("已提交但回應遺失，reload 後重試仍為同一訂單",
  async ({ page, db, actor }) => {
    let lost = false;
    let originalId = "";
    const sent: Array<{ key: string; body: string }> = [];

    // actor 是本案例獨有的 fixture；baseline 用於檢出換 key 重複建立。
    const before = await db.countOrdersForUser(actor.id);
    await page.route("**/api/orders", async route => {
      const req = route.request();
      if (req.method() !== "POST") return route.continue();

      const key = req.headers()["idempotency-key"];
      expect(key).toBeTruthy();
      sent.push({ key, body: req.postData() ?? "" });

      if (lost) return route.continue();
      lost = true;
      const upstream = await route.fetch({
        maxRetries: 0, maxRedirects: 0,
      });
      expect(upstream.status()).toBe(201);
      const order = OrderSchema.parse(await upstream.json());
      originalId = order.id;

      // fixture 用另一條 DB 連線，確認已提交，不只相信 HTTP 狀態。
      expect(await db.orderIdsForOperation(actor.id, key))
        .toEqual([originalId]);
      await route.abort("connectionreset");
    });

    await page.goto("/orders/new");
    await page.getByLabel("商品").selectOption("1");
    await page.getByLabel("數量").fill("2");
    await page.getByRole("button", { name: "建立訂單" }).click();
    await expect(page.getByRole("alert")).toContainText("尚未");

    await page.reload();
    await expect(page.getByRole("alert")).toContainText("尚未");
    await page.getByRole("button", { name: "重試原操作" }).click();
    await expect(page.getByRole("status")).toContainText(originalId);

    expect(sent).toHaveLength(2);
    expect(sent[1]).toEqual(sent[0]);
    expect(await db.orderIdsForOperation(actor.id, sent[0].key))
      .toEqual([originalId]);
    expect(await db.countOrdersForUser(actor.id)).toBe(before + 1);
  });
```

fixture 的 `orderIdsForOperation` 應依實際 schema，以參數化 SQL 查詢同一使用者與 key 所關聯的訂單；它不能只是回傳測試預先寫好的陣列。隔離使用者可避免其他測試的訂單污染總數；每個 worker 也要有自己的資料清理責任。

這裡有四份互相核對的事實：第一次真實回應的 id、已提交的 DB 紀錄、重試的 key／body、最後 UI 顯示的 id。加上總數檢查，才不會漏掉「保留原訂單，但重試偷偷用新 key 多建一張」的錯誤。

此測試控制的是「上游已完成、頁面收不到回應」的等價情境，不宣稱重現所有 TCP 故障。它也不驗證高併發唯一約束；那是 Go＋真實 PostgreSQL 整合測試的工作。跨來源 API、Service Worker、代理重試與登入 cookie 若和正式環境不同，都應列為測試限制。

## 九、把 AI 的交付格式改成證據索引

讓代理寫出上述結構，只完成一半。Runbook 還要要求它用對的測試證明對的承諾。

| 承諾 | 主要證據 | 不能取代它的東西 |
| --- | --- | --- |
| 舊回應不覆寫目前畫面 | reducer／hook 競態測試 | 單次成功截圖 |
| 原 key 與原 payload 可恢復 | RTL 測試＋真實 reload E2E | 只檢查 request header |
| 已提交但回應遺失不重複建立 | 真實 API／DB＋route.fetch 後 abort | MSW 網路錯誤 |
| 併發只能建立一筆 | PostgreSQL 整合測試 | 前端 disabled |
| 鍵盤與狀態訊息可理解 | 語意查詢、焦點測試、實際操作 | 只有視覺快照 |

CI 快速層執行 typecheck、lint、reducer／RTL 測試與 build；整合層啟動 Go 和隔離 PostgreSQL、套 migration 與 seed，再跑沒有 MSW 的關鍵 Playwright 案例。以 readiness check 等服務就緒，不以固定 sleep 賭時間。

測試數為零、fixture 未建立、服務未啟動或案例被 skip，應是 BLOCKED／NOT RUN，而非 PASS。保留 commit、鎖定依賴版本、環境設定、原始測試報告、失敗 trace，以及去識別化的操作／訂單對照。trace 可能包含請求與畫面資料，要設定存取權限和保留期限。

可以直接給 AI 這段驗收要求：

> 請先寫出 operation 的生命週期與五個 UI 狀態，再實作。不得在每次請求時產生新 key；不得把 unknown 自動重設為 idle。交付時逐條標示哪些證據使用 mock、哪些連到真實 Go／PostgreSQL。必須覆蓋後端已提交但回應遺失、頁面重新整理、同 envelope 重試及訂單總數不增加。未執行的案例明確標為 NOT RUN，不得用程式碼存在推論測試已通過。

React 的品質不只在元件是否乾淨，也在不確定性發生時，畫面是否還說真話。

**不要讓「前端沒有拿到答案」被寫成「事情沒有發生」。**當狀態、操作生命週期與證據邊界都明確，AI 才有一套能被檢查的規則，而不是另一句「錯誤處理請寫完整」。

---

系列導覽：[總篇：Go × React 可驗收開發 Runbook](/sutra-sutra/posts/ai-coding-runbook-go-react/) · [Go 深入篇](/sutra-sutra/posts/ai-coding-runbook-go-deep-dive/)


延伸閱讀：[系列第四篇：PR 洪水的三層煞車](/sutra-sutra/posts/ai-coding-runbook-pr-review/)——用自動檢查、AI Review 與風險導向的人類審查，接住大量程式產出。

套用到現有專案：[套用篇：把 commit 與 push 前的檢查變成自動關卡](/sutra-sutra/posts/ai-coding-runbook-apply/)——把系列中能由機器強制的部分裝進專案。
