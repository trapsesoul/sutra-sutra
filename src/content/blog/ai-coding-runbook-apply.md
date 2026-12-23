---
title: "AI Coding Runbook・套用篇：一行指令裝進現有專案"
description: "把 AI Coding Runbook 系列與自動化測試指南整理成可安裝的指令套件：盤點現況、補齊檢查入口、依風險挑選測試、審查交易與提交流程、獨立審查 PR，再把重複的提醒變成機器檢查。"
pubDate: 2026-12-23
tags: ["ai", "agent", "workflow", "go", "react", "runbook"]
---

[總篇](/sutra-sutra/posts/ai-coding-runbook-go-react/)、[Go 深入篇](/sutra-sutra/posts/ai-coding-runbook-go-deep-dive/)、[React 深入篇](/sutra-sutra/posts/ai-coding-runbook-react-deep-dive/)、[PR 審查篇](/sutra-sutra/posts/ai-coding-runbook-pr-review/)與[自動化測試指南](/sutra-sutra/posts/ai-era-automated-testing-guide/)講的是做法。這篇把它們變成可以裝進**現有專案**的東西：一個總指令、八個步驟指令、一支狀態檢核腳本與五份樣板。

先說清楚它是什麼：

- 它**不是**會自動改好專案的腳本。每個專案的目錄、工具鏈與 CI 都不同，直接覆蓋只會製造第二套平行設定。
- 安裝指令只做一件事：把指令檔與樣板放進專案。真正的設置與調校，由你的 AI 代理依指令檔讀懂專案後逐項進行，每一步都有驗證與停止條件。

**驗證界線：**安裝器已在測試用的 Git 專案實際跑過安裝、重複安裝、dry-run、下載失敗與移除；`check.mk` 的 BLOCKED 與零測試防護也實際執行過。狀態檢核腳本與 Stop hook 模式也在測試用專案實際跑過：攔截、放行、內容變更後失效、檢查失敗不記錄。九個指令檔的內容整理自上述五篇，尚未在真實的 Go＋React 專案上完整演練；第一次使用請從只讀的盤點開始。

## 安裝

在專案的 Git 根目錄執行。先看它會寫入什麼：

```bash
curl -fsSL https://trapsesoul.github.io/sutra-sutra/kits/ai-coding-runbook/install.sh | sh -s -- --dry-run
```

確認後安裝：

```bash
curl -fsSL https://trapsesoul.github.io/sutra-sutra/kits/ai-coding-runbook/install.sh | sh
```

不想把網路腳本直接接進 shell，可以先[下載 install.sh](/sutra-sutra/kits/ai-coding-runbook/install.sh) 讀過再執行。它的行為：

- 只新增檔案。同名檔案已存在就跳過，除非加 `--force`。
- 全部下載成功才開始寫入，不會裝到一半。
- 不安裝依賴、不改 Makefile、`package.json`、CI 或任何程式碼。
- `--uninstall` 只移除內容與套件完全相同的指令檔；你改過的檔案與 `docs/ai-runbook/` 會保留。

安裝後多出這些檔案：

```text
.claude/commands/
  runbook.md                總指令：自動檢核並依序補齊
  runbook-audit.md          盤點現況（只讀）
  runbook-setup.md          補齊檢查入口與樣板
  runbook-task.md           用 runbook 流程做一個功能
  runbook-test-plan.md      依風險挑選測試組合
  runbook-review-go.md      審查 Go 交易、冪等與併發
  runbook-review-react.md   審查 React 提交狀態與恢復
  runbook-review-pr.md      獨立審查 PR
  runbook-tune.md           把重複的提醒變成機器檢查
.claude/hooks/
  runbook-status.sh         狀態檢核（總指令與 hook 共用）
docs/ai-runbook/templates/
  spec.md  baseline.md  pr-evidence.md  feature-map.yaml  check.mk
```

在 Claude Code 中，它們就是 `/runbook-audit` 等斜線指令。使用其他代理時，指令檔只是一般的 Markdown，請它「依 `.claude/commands/runbook-audit.md` 的內容執行」即可。

## 只記一個指令：`/runbook`

不想記順序，也不想漏跑，就只用這一個：

```text
/runbook
/runbook 使用者可以取消尚未出貨的訂單
```

不帶參數時，它檢核目前的變更並補齊漏掉的步驟；帶需求時，先做功能再檢核。

判斷「該跑什麼」的不是代理的記憶，而是一支腳本 `.claude/hooks/runbook-status.sh`。它比對目前分支相對於預設分支的變更，列出每個步驟的狀態：

```text
audit         DONE  docs/ai-runbook/audit.md
setup         DONE  檢查入口：make check
check         TODO  程式有變更且尚未通過檢查
spec          HINT  有程式變更但 docs/specs/ 沒有對應變更
test-plan     DONE  本次變更含測試檔
review-go     TODO  寫入路徑有變更：internal/order/service.go
review-react  N/A   沒有偵測到前端提交流程變更
review-pr     HINT  交付前需由獨立的工作階段或 subagent 審查
```

幾個設計上的選擇：

- **「已完成」綁定檔案內容。**通過檢查或完成審查後再改動相關檔案，該步驟會自動回到 TODO，不會沿用修改前的綠燈。
- **檢查由腳本執行並記錄。**`runbook-status.sh check` 執行 `docs/ai-runbook/check-command` 裡的指令，回傳 0 才記為通過；代理不能自己宣告通過。
- **PR 審查交給獨立的 subagent。**總指令不會讓實作者審自己；無法啟動 subagent 時回報 BLOCKED，請你在另一個工作階段執行。
- **`/runbook-tune` 不自動執行。**「同一個錯誤出現第二次」無法由腳本判斷，它只會提出建議。

限制也要說清楚：寫入路徑是用關鍵字偵測的（`BeginTx`、`INSERT INTO`、`useMutation`、`method: "POST"` 等），會誤報也會漏報；審查步驟的完成紀錄由代理標記，腳本無法驗證審查品質。完成紀錄存在 `.git` 底下，不進版控、不跨機器，所以它是本機的防漏網，不能取代 CI。

### 讓它自動跑：Stop hook

安裝時加上 `--hooks`：

```bash
curl -fsSL https://trapsesoul.github.io/sutra-sutra/kits/ai-coding-runbook/install.sh | sh -s -- --hooks
```

之後 Claude Code 每次要結束回應時，都會先執行狀態檢核。`check`、`review-go` 或 `review-react` 有 TODO 時，代理會被要求先處理完再結束。

- 每次停止最多攔一次，不會形成迴圈；代理處理不了的項目必須回報為 BLOCKED。
- 只有 HINT 時不攔截。盤點與設置沒做也不攔，避免每次對話都被打斷。
- hook 本身不跑測試，只做檔案比對，所以很快；真正執行檢查的是被要求繼續的代理。
- `RUNBOOK_HOOK=off` 可暫時停用。
- 專案已有 `.claude/settings.json` 時，安裝器不會修改它；改在 Claude Code 執行 `/runbook-setup hooks`，由代理把設定併入並讓你確認。

Hook 會讓每次修改程式後的收尾變長。建議先手動用幾次 `/runbook`，確認檢查入口夠快、誤報可接受，再開啟。

## 設置：三步

### 1. 盤點（不改任何程式）

```text
/runbook-audit
```

代理會辨識專案實際使用的技術、只執行**已經存在**的檢查指令，並產生兩份文件：

- `docs/ai-runbook/baseline.md`：目前 commit 上，哪些檢查通過、哪些原本就失敗、哪些跑不起來。
- `docs/ai-runbook/audit.md`：對照檢查表的差距報告、建議補齊順序，以及「需要人決定的事」。

對應總篇的 Step 2：先量現況，避免把舊問題當成新成果。這一步值得人親自讀過報告再往下走。

### 2. 補齊

```text
/runbook-setup
```

也可以一次只做一項：

```text
/runbook-setup check-entry
```

| 項目 | 做什麼 | 對應總篇 |
| --- | --- | --- |
| `check-entry` | 建立 `make check`、`make integration`、`make e2e` 或等價入口 | Step 5 |
| `ci` | 讓 CI 呼叫同一組入口，失敗時保留 report 與 trace | Step 5 |
| `lint` | 加入缺少的 lint 與模組依賴限制 | Step 3 |
| `templates` | 規格樣板、PR 樣板（Summary／Evidence／Review／Merge Danger）、feature map | Step 1、6、7 與 PR 審查篇 |
| `hooks` | 把 Stop hook 併入既有的 `.claude/settings.json` | — |
| `agent-rules` | 在 `AGENTS.md`／`CLAUDE.md` 提出新增段落 | — |

指令檔為代理定下幾條約束：沿用既有工具而不取代；一項一個 commit；不為了變綠而關規則或刪測試；新檢查在現有程式碼上失敗時回報清單、交給人決定。要新增依賴、更動 CI 必要檢查或改 schema 時，會先停下來問。

`check.mk` 示範了兩件容易被忽略的事：缺少測試資料庫設定時以 `BLOCKED` 與非零 exit code 結束；整合測試入口在**一個整合測試都沒有**時失敗，而不是印出 `no test files` 後回傳成功。

### 3. 用一個功能試跑

```text
/runbook-task 使用者可以取消尚未出貨的訂單
```

這是總篇結尾那段「可直接貼給 AI 的工作指令」的指令版：先寫可驗收的規格，確認基線，打通最小端到端流程，再補失敗分支，最後交付「驗收條件 → 證據」對照，狀態只用 PASS、FAIL、BLOCKED、NOT RUN。

總篇的建議不變：**先選一個小功能就好。**

## 調校：五個指令

設置完成後，Runbook 靠調校持續變得有用。

### 依風險挑選測試

```text
/runbook-test-plan internal/order
```

對應[自動化測試指南](/sutra-sutra/posts/ai-era-automated-testing-guide/)。給它一個業務承諾、功能或既有模組，它會先產出計畫，不直接大量生成測試：

- 從規格與領域規則列出承諾，每個預期值都要有**獨立來源**；只能從實作推導的部分標為「推測」，交給人確認。
- 為每個風險挑選最小、但仍保留真實失敗機制的層級，並寫明該層級**不能證明什麼**。
- 指出既有測試的問題：重要依賴被 mock 掉、只鎖住實作形狀、名稱與實際範圍不符。
- 要求證明辨識力：先重現失敗，或暫時植入代表性缺陷確認測試會變紅。
- 把每項測試排進 PR、發布前、排程或部署後四個時機。

產品本身包含模型或 Agent 時，會多一節 eval 的規劃；否則註明不適用並略過。

### 審查既有的寫入路徑

```text
/runbook-review-go POST /api/orders
/runbook-review-react CreateOrderForm
```

兩個指令把深入篇濃縮成檢查表，預設只審查、不修改：

- **Go**：交易是否只有一個擁有者、去重是否由資料庫唯一約束保證、Read Committed 下衝突後是否以另一個 statement 讀取、`Commit` 回傳錯誤是否被當成結果未知、重試與期限是否一起設計，以及真實資料庫測試是否涵蓋關鍵時序。
- **React**：是否有 `unknown` 狀態、key 是否屬於一次意圖而非一次 fetch、重試是否使用原 body、重新整理後能否恢復、舊回應能否覆寫目前畫面，以及是否有「後端已提交但回應遺失」的真實 E2E。

每一項都要附檔案行號或測試輸出；讀不到證據就寫「無法判定」，不推測成立。契約沒有定義的行為會列為「需要人決定」，而不是從實作反推。

這兩份檢查表以訂單建立為原型，但適用於任何「不能重複執行」的寫入操作。專案沒有這類操作時，不必使用。

### 獨立審查 PR

```text
/runbook-review-pr 128
```

對應 [PR 審查篇](/sutra-sutra/posts/ai-coding-runbook-pr-review/)三層煞車中的第二層。請在**另一個**代理工作階段執行，不要讓寫程式的那個工作階段審自己。它會：

- 固定審查的 commit，自己重跑檢查入口，並找出被刪除、跳過或放寬的測試與規則。
- 分辨測試守住的是對外承諾，還是只把實作再寫一遍。
- 逐項核對聲稱與證據是否對得上、是否對應同一個版本。
- 以可逆性、爆炸半徑、可觀察性與恢復路徑評估風險，而不是看 diff 行數。

它的結論只有三種：可交給人類做最後判斷、需要修改後重審、資訊不足。它不 approve、不合併；API 契約、資料模型、產品行為與風險承擔的決定，會列為「必須由人決定的事」。

### 把重複的提醒變成檢查

```text
/runbook-tune 元件直接呼叫 fetch，沒有經過 API 層
```

對應總篇最後的回饋迴路，也是 PR 審查篇說的「同一句 Review 意見，不要永遠靠人再說一次」。代理會先確認問題真的重複發生，再依序考慮：能否用 API 或型別設計消除、能否用 lint 擋下、能否用回歸測試偵測，最後才是文字規則。

它要求**先看到新檢查在問題實例上失敗**，才能宣稱有效；保障生效後，回頭縮短 `AGENTS.md` 裡對應的提醒。

不帶參數執行時，它會檢視規則文件與近期的修正紀錄，列出被提醒過不只一次的事項讓你挑選。

## 指令的使用順序

使用 `/runbook` 時不必記這個順序，它會照下面的規則調度。分開使用時：只有前兩個是硬性順序，其餘按情況取用。

```text
audit → setup ─┬→ task → review-pr ─┐
               │    ↑                │
               │    └── 下一個功能 ──┘
               │
               ├ test-plan       （功能前，或測試品質有疑慮時）
               ├ review-go/react （有高風險寫入路徑時）
               └ tune            （同一問題第二次出現時）
```

| 指令 | 何時執行 | 順序 |
| --- | --- | --- |
| `/runbook-audit` | 一開始，以及專案有大幅變動之後 | 必須最先 |
| `/runbook-setup` | 盤點之後；它依差距報告補齊，找不到報告時會先回頭盤點 | 必須在 audit 之後 |
| `/runbook-task` | 每個功能 | 每輪循環的開頭 |
| `/runbook-review-pr` | 功能完成、開 PR 之後，在另一個工作階段 | 接在 task 之後 |
| `/runbook-test-plan` | 做功能前先規劃測試，或檢討既有模組 | 選用 |
| `/runbook-review-go`、`/runbook-review-react` | 有不能重複執行的寫入路徑時 | 選用 |
| `/runbook-tune` | 同一個錯誤或 review 意見出現第二次 | 由事件觸發 |

`/runbook-task` 的流程已內含測試規劃的原則，並把兩份寫入路徑檢查表當作自我檢查；小功能不必另外執行那三個指令。

跳過設置直接使用 `/runbook-task` 也可以，只是專案沒有單一檢查入口時，交付的證據會比較零散。

## 建議的導入節奏

1. **第一天：**安裝、`/runbook-audit`，讀報告。
2. **第一週：**`/runbook-setup check-entry` 與 `ci`。只要人與 CI 開始使用同一個入口，就已經有收穫。
3. **下一個功能：**用 `/runbook-task` 做，在 PR 使用樣板，再由另一個工作階段執行 `/runbook-review-pr`。
4. **測試很多卻仍常漏錯時：**對最核心的模組執行 `/runbook-test-plan`。
5. **有高代價寫入路徑時：**跑一次 `/runbook-review-go` 與 `/runbook-review-react`。
6. **之後：**同一個錯誤出現第二次，就執行 `/runbook-tune`。

指令檔是放在你專案裡的純文字，應該隨專案修改：刪掉不適用的檢查項、補上團隊自己的限制，並把它們一起送進 code review。

## 套件內容

- [install.sh](/sutra-sutra/kits/ai-coding-runbook/install.sh)
- 總指令與檢核：[runbook](/sutra-sutra/kits/ai-coding-runbook/commands/runbook.md) · [runbook-status.sh](/sutra-sutra/kits/ai-coding-runbook/hooks/runbook-status.sh) · [hook 設定](/sutra-sutra/kits/ai-coding-runbook/hooks/settings.json)
- 步驟指令：[runbook-audit](/sutra-sutra/kits/ai-coding-runbook/commands/runbook-audit.md) · [runbook-setup](/sutra-sutra/kits/ai-coding-runbook/commands/runbook-setup.md) · [runbook-task](/sutra-sutra/kits/ai-coding-runbook/commands/runbook-task.md) · [runbook-test-plan](/sutra-sutra/kits/ai-coding-runbook/commands/runbook-test-plan.md) · [runbook-review-go](/sutra-sutra/kits/ai-coding-runbook/commands/runbook-review-go.md) · [runbook-review-react](/sutra-sutra/kits/ai-coding-runbook/commands/runbook-review-react.md) · [runbook-review-pr](/sutra-sutra/kits/ai-coding-runbook/commands/runbook-review-pr.md) · [runbook-tune](/sutra-sutra/kits/ai-coding-runbook/commands/runbook-tune.md)
- 樣板：[spec.md](/sutra-sutra/kits/ai-coding-runbook/templates/spec.md) · [baseline.md](/sutra-sutra/kits/ai-coding-runbook/templates/baseline.md) · [pr-evidence.md](/sutra-sutra/kits/ai-coding-runbook/templates/pr-evidence.md) · [feature-map.yaml](/sutra-sutra/kits/ai-coding-runbook/templates/feature-map.yaml) · [check.mk](/sutra-sutra/kits/ai-coding-runbook/templates/check.mk)

---

系列導覽：[總篇](/sutra-sutra/posts/ai-coding-runbook-go-react/) · [Go 深入篇](/sutra-sutra/posts/ai-coding-runbook-go-deep-dive/) · [React 深入篇](/sutra-sutra/posts/ai-coding-runbook-react-deep-dive/) · [PR 審查篇](/sutra-sutra/posts/ai-coding-runbook-pr-review/) · [自動化測試指南](/sutra-sutra/posts/ai-era-automated-testing-guide/)
