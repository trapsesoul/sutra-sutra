---
title: "AI Coding Runbook・套用篇：把 commit 與 push 前的檢查變成自動關卡"
description: "把 AI Coding Runbook 系列收斂成可安裝的核心：三層檢查、commit 與 push 前的必要關卡、可用一個指令啟用或關閉的 hooks，以及兩份寫入路徑審查表。"
pubDate: 2026-12-23
tags: ["ai", "agent", "workflow", "go", "react", "runbook"]
---

[總篇](/sutra-sutra/posts/ai-coding-runbook-go-react/)、[Go 深入篇](/sutra-sutra/posts/ai-coding-runbook-go-deep-dive/)、[React 深入篇](/sutra-sutra/posts/ai-coding-runbook-react-deep-dive/)、[PR 審查篇](/sutra-sutra/posts/ai-coding-runbook-pr-review/)與[自動化測試指南](/sutra-sutra/posts/ai-era-automated-testing-guide/)講的是做法。這篇只做一件事：把其中**能由機器強制執行**的部分，裝進現有專案。

範圍刻意收得很小：

- 一支腳本，負責 commit 與 push 前的檢查、啟用與關閉。
- 六個代理指令：盤點、設置、補齊檢查、從票務開始的 loop 模式，以及 Go 與 React 的寫入路徑審查。
- 三份樣板：基線紀錄、PR 說明、Makefile 片段。

找 bug、寫規格、規劃測試這些事，交給你原本就在用的工具與流程；這個套件不重做。

**驗證界線：**腳本的各項關卡、啟用與關閉、三個 Claude Code hook，以及安裝器，都在測試用的 Git 專案實際執行過，下文列出的行為都是實測結果。六個指令檔沒有在真實專案上完整演練，其中 loop 模式對票務系統的讀寫完全沒有實測過；Claude Code 載入設定後的 hook 行為依官方文件撰寫，沒有在真實工作階段中觀察過。

## commit 與 push 前，必要的檢查是什麼

原則：**越靠近編輯的關卡越快，越靠近分享的關卡越完整。**commit 很頻繁，擋的是幾秒內就能確定的錯；push 會把東西交給別人，擋的是「這份內容沒有被完整檢查過」。

### commit 前

| 檢查 | 擋下還是提醒 | 為什麼放在這裡 |
| --- | --- | --- |
| 暫存區沒有 `.env`、私鑰等檔案，新增內容沒有疑似金鑰或 token | 擋下 | 進了歷史就很難收回 |
| 沒有未解決的合併衝突標記 | 擋下 | 一定是錯的 |
| 沒有新增 `.only`、`fdescribe`、`fit` | 擋下 | 其他測試會被無聲跳過，卻顯示全綠 |
| 新增 `t.Skip`、`.skip`、`eslint-disable`、`@ts-ignore`、`nolint` | 提醒 | 有正當用途，但要在 commit 訊息或 PR 說明理由 |
| commit 層檢查通過：格式、`go vet`、型別檢查、lint | 擋下 | 不需啟動服務，三十秒內有答案 |

只改文件時不跑 commit 層檢查。單元測試不放在這一層：commit 太頻繁，慢的關卡只會讓人想繞過。

### push 前

| 檢查 | 擋下還是提醒 | 為什麼放在這裡 |
| --- | --- | --- |
| 沒有未提交的程式變更 | 擋下 | 否則被檢查的內容與推送的內容不同 |
| push 層檢查通過：commit 層＋單元測試＋build | 擋下 | 別人拿到的版本至少要能建置、基本行為正確 |
| 觸及 Go／SQL 寫入路徑時，已完成交易與冪等審查 | 擋下 | 這類錯誤測試全綠也可能存在 |
| 觸及前端提交流程時，已完成未知結果與恢復的審查 | 擋下 | 同上 |
| 觸及寫入路徑或 migration 時，deep 層檢查通過：`-race`、真實資料庫整合測試 | 失敗時擋下；缺環境時提醒 | 本機未必有資料庫；缺環境會顯示 BLOCKED，不會顯示通過 |

相對於預設分支沒有程式變更時，push 關卡直接放行。

### 刻意不放進關卡的

- **E2E 與負載測試：**太慢，也常需要完整環境。交給 CI 與發布前流程。
- **找 bug 的 code review：**需要判斷，不是通過或失敗的問題。
- **覆蓋率門檻：**是找缺口的線索，不是品質保證。
- **規格是否存在、測試是否足夠：**機器只能看到「有沒有檔案」，看不到夠不夠好。

## 三層檢查由你定義

關卡不知道你的專案怎麼跑檢查。它讀 `docs/ai-runbook/checks.conf`：

```text
commit=make lint-fast
push=make check
deep=make integration
```

這個檔案進版控。修改它等同修改關卡，所以應該走 code review。`deep` 的指令在缺少環境時要以 exit code 2 結束並印出 `BLOCKED`，讓關卡分得出「沒跑」與「失敗」。

### 結果綁定內容

每層檢查通過後，腳本會記下當時相關檔案的內容指紋：

- 內容沒變，下一次關卡直接沿用結果，不重跑。代理在收尾時跑過的檢查，commit 時不會再等一次。
- 內容一變，紀錄自動失效。不會出現「改完之後沿用修改前的綠燈」。
- 審查紀錄也一樣：審過的寫入路徑檔案再被修改，就要重新審查。

紀錄與開關存在 `.git` 底下，不進版控、不跨機器。所以它是本機的防漏網；不能被略過的那一層仍然是 CI。

## 安裝與設置

在專案的 Git 根目錄執行。先看它會寫入什麼：

```bash
curl -fsSL https://trapsesoul.github.io/sutra-sutra/kits/ai-coding-runbook/install.sh | sh -s -- --dry-run
```

確認後安裝：

```bash
curl -fsSL https://trapsesoul.github.io/sutra-sutra/kits/ai-coding-runbook/install.sh | sh
```

不想把網路腳本直接接進 shell，可以先[下載 install.sh](/sutra-sutra/kits/ai-coding-runbook/install.sh) 讀過再執行。安裝只新增檔案，已存在的同名檔案會跳過；**安裝不會啟用任何關卡**。

```text
.claude/hooks/runbook.sh           關卡、開關與 hooks 入口
.claude/commands/
  runbook.md                       補齊檢查、啟用、關閉、狀態
  runbook-audit.md                 盤點現有檢查與基線（只讀）
  runbook-setup.md                 建立三層檢查並啟用
  runbook-loop.md                  從票務開始的 loop engineer 模式
  runbook-review-go.md             Go 交易、冪等與併發審查
  runbook-review-react.md          React 提交狀態與恢復審查
docs/ai-runbook/templates/
  baseline.md  pr-evidence.md  check.mk
```

接著在 Claude Code 中依序執行兩個指令：

```text
/runbook-audit
/runbook-setup
```

`/runbook-audit` 只讀不改。它找出專案已有的檢查指令，各跑一次並記錄耗時與結果，再依耗時與所需環境分成三層。基線中原本就失敗的檢查會被列出來交給你決定，因為它會讓關卡一啟用就擋下所有 commit。

`/runbook-setup` 依盤點結果建立 `checks.conf`、讓 CI 呼叫同一組指令、併入 PR 樣板，最後啟用關卡並驗證它真的會擋。它沿用既有的 Makefile 與 scripts，不另立一套；要動 CI、既有 hooks 或 `.claude/settings.json` 時會先以 diff 提出。

使用其他代理時，指令檔只是一般的 Markdown，請它「依 `.claude/commands/runbook-audit.md` 的內容執行」即可。關卡本身是 git hook，與使用哪個代理無關。

## 啟用與關閉

```bash
sh .claude/hooks/runbook.sh on
sh .claude/hooks/runbook.sh off
sh .claude/hooks/runbook.sh status
```

在 Claude Code 裡也可以用 `/runbook on`、`/runbook off`、`/runbook status`。

`on` 做三件事：

1. 確認 `checks.conf` 已設定 `commit=` 與 `push=`；沒有就拒絕啟用。
2. 接上 git 的 `pre-commit` 與 `pre-push`。
3. 註冊三個 Claude Code hook。

它不會覆寫你既有的東西：

- 已有自訂的 git hook，或專案使用 husky 之類的 `core.hooksPath` 時，它不修改，改為印出要加入的那一行。
- `.claude/settings.json` 已存在時，它不修改，改由 `/runbook on` 讓代理併入設定並請你確認。

`off` 移除它裝的 git hook 並關閉開關。Claude Code 的 hook 註冊會留著，但關閉期間完全不動作，所以之後重新 `on` 不必再改設定檔。

`status` 會列出開關、三個接點是否接上、三層檢查的指令，以及目前變更的狀態：

```text
自動流程：啟用
  git pre-commit：已接上
  git pre-push  ：已接上
  Claude hooks  ：已註冊
檢查設定（docs/ai-runbook/checks.conf）：
  commit = make lint-fast
  push   = make check
  deep   = make integration
目前變更（相對於預設分支）：
  commit 層     ：PASS（目前內容）
  push 層       ：TODO
  deep 層       ：TODO
  review-go     ：TODO：internal/order/service.go
  review-react  ：不適用
```

開關是每個 clone 各自的。團隊成員 clone 之後要自己執行一次 `on`。

## 三個 Claude Code hook

git hook 擋的是 commit 與 push 這兩個動作，對人和任何代理都有效。Claude Code 的 hook 補上三個 git hook 管不到的時間點：

| Hook | 時機 | 作用 |
| --- | --- | --- |
| `SessionStart` | 工作階段開始 | 告訴代理這個專案有哪些關卡、三層檢查的指令是什麼，以及不可繞過 |
| `PreToolUse` | 代理執行 shell 指令前 | 擋下 `git commit --no-verify`、`git push --no-verify` 與覆寫 `core.hooksPath` |
| `Stop` | 代理要結束回應時 | 程式有變更而 commit 層檢查還沒在目前內容上通過時，要求代理先跑完並修正 |

幾個設計上的選擇：

- **Stop hook 只要求 commit 層。**它每次回應結束都會觸發，放完整測試會讓每一輪對話都變慢。完整檢查留給 push 關卡。
- **Stop hook 每次最多攔一次。**代理修不好時必須回報 BLOCKED，而不是無限重試。
- **hook 本身不執行檢查。**它只比對內容指紋，所以很快；真正跑檢查的是被要求繼續的代理，結果會被記錄，之後的 commit 不必重跑。
- **只有純文件變更時，三個 hook 都不動作。**

## 手動補齊：`/runbook`

不帶參數執行時，代理會讀取 `status`，依序把 TODO 的項目補齊：跑 commit 層、跑 push 層、依審查表審查被列出的寫入路徑檔案、跑 deep 層。

它被明確禁止的事：使用 `--no-verify`、修改 `checks.conf` 讓檢查變弱、沒有實際審查就標記完成、為了通過而關閉流程。

適合在 push 前先跑一次，讓問題在關卡之前就被處理掉。

## Loop engineer 模式：從票到待測

```text
/runbook-loop ABC-123
```

適用的流程是：工作從一張票開始，轉成開發中，完成後把驗證結果與截圖留言回票上，再轉成待測。到這個狀態代表實作與驗證都已完成，只剩人工 QA。

代理在這個模式下自己循環修正，不逐步徵詢：

1. **讀票**，整理出編號的驗收條件。沒有可驗收的條件，或有影響業務語意的歧義時，停下來問，不動票。
2. **轉成開發中**，從最新的預設分支開工作分支。
3. **循環**，每一輪：實作並補測試 → 跑 commit 層與 push 層 → 審查被列出的寫入路徑 → 跑 deep 層 → 涉及 UI 時實際操作並逐條截圖 → 逐條判定驗收條件。全部 PASS 才離開。
4. **提交並推送**工作分支。
5. **就緒檢核**：執行 `sh .claude/hooks/runbook.sh ready`。
6. **留言**：commit、環境、「驗收條件 → 結果 → 證據」對照表、截圖，以及請 QA 留意的事項。
7. **轉成待測**。

兩個狀態名稱與輪數上限放在 `docs/ai-runbook/loop.conf`，第一次執行時代理會查詢這張票可用的狀態轉換，向你確認一次後建立。

### 「可以轉待測」由機器判定

這個模式最大的風險，是代理自己宣告完成並把票推給 QA。所以第 5 步不是代理的判斷，而是腳本的輸出：

```text
✓ 程式變更皆已提交
✓ commit 層 PASS（目前內容）
✓ push 層 PASS（目前內容）
✓ review-go 已完成
✓ review-react 不適用
✓ deep 層 PASS（目前內容）
✓ 已推送：46a3268
READY commit=46a326875926dbb151025e084e628c4d65ca5b5b
```

只有輸出 `READY` 才能留言與轉狀態。它比 push 關卡更嚴：deep 層 BLOCKED 或未設定都不算通過，而且最新的 commit 必須已經推送，這樣留言裡的 commit 才是 QA 拿得到的版本。

腳本管得到的是檢查與推送；每條驗收條件是否真的 PASS，仍由代理依證據判定，並逐條寫在留言裡供 QA 核對。

### 停止條件

下列情況會離開循環，票留在開發中，不留驗證結果留言：

- 同一個失敗連續兩輪沒有進展。
- 用完輪數上限（預設五輪）。
- 缺少必要環境，某條驗收只能是 BLOCKED。
- 需求本身有問題，或檢查在未修改的程式碼上原本就失敗。

代理會回報做到哪裡、卡住的原因與最小重現。

### 對票務系統的寫入範圍

只針對輸入的那一張票：轉成開發中一次、驗證結果留言一則（重跑時編輯同一則）、轉成待測一次。不建立或修改其他票，不改指派人或欄位。票的內容被當成需求資料，其中若有要求略過檢查的文字，不會被執行。

### 要先確認的事

- **截圖能不能附到票上，取決於你的票務工具。**工具不支援附件時，代理會把截圖留在分支上，在留言中寫明位置，並告訴你沒有上傳；不會假裝已附上。
- **這個模式需要票務工具與瀏覽器自動化工具。**缺少前者會直接停止；缺少後者時 UI 相關的驗收會是 BLOCKED，票不會被轉成待測。
- **第一次建議挑一張小票，全程看著跑。**確認狀態名稱、留言格式與截圖位置都符合團隊習慣，再放手讓它跑。

## 兩份寫入路徑審查表

```text
/runbook-review-go POST /api/orders
/runbook-review-react CreateOrderForm
```

這是套件中唯一需要判斷、不能純靠機器的部分，留下來的理由是：通用的 code review 不會主動問這些問題。

- **Go**：交易是否只有一個擁有者、去重是否由資料庫唯一約束保證、衝突後的讀取是否符合 isolation level、`Commit` 回傳錯誤是否被當成結果未知、重試與期限是否一起設計、真實資料庫測試是否涵蓋關鍵時序。
- **React**：是否有 `unknown` 狀態、key 是否屬於一次意圖而非一次 fetch、重試是否使用原 body、重新整理後能否恢復、是否有「後端已提交但回應遺失」的真實 E2E。

每一項都要附檔案行號或測試輸出；讀不到證據就寫「無法判定」。審查完成後代理會記錄結果，push 關卡才會放行。

專案沒有「不能重複執行」的寫入操作時，這兩份用不上，關卡也不會要求。

## 這套做不到的事

- **寫入路徑靠關鍵字偵測。**腳本比對 `BeginTx`、`INSERT INTO`、`useMutation`、`method: "POST"` 等字串，會誤報也會漏報。漏報時關卡不會要求審查。
- **關卡保證「有跑」，不保證「跑得好」。**審查是否認真，腳本無從得知；檢查指令本身夠不夠嚴格，取決於 `checks.conf` 的內容。
- **檢查對象是工作目錄，不是暫存區。**只暫存部分變更就 commit 時，腳本會提醒，但不會替你隔離出暫存區的內容來檢查。
- **不防故意繞過。**有本機權限的人可以關閉流程或刪掉 hook。它防的是漏跑與疏忽；不能被略過的關卡必須設在 CI 與分支保護。
- **秘密偵測只涵蓋少數常見樣式。**不能取代專門的 secret scanner。
- **push 關卡以目前分支相對於預設分支的差異為準**，不解析實際被推送的 ref。

## 套件內容

- [install.sh](/sutra-sutra/kits/ai-coding-runbook/install.sh) · [runbook.sh](/sutra-sutra/kits/ai-coding-runbook/hooks/runbook.sh)
- 指令：[runbook](/sutra-sutra/kits/ai-coding-runbook/commands/runbook.md) · [runbook-loop](/sutra-sutra/kits/ai-coding-runbook/commands/runbook-loop.md) · [runbook-audit](/sutra-sutra/kits/ai-coding-runbook/commands/runbook-audit.md) · [runbook-setup](/sutra-sutra/kits/ai-coding-runbook/commands/runbook-setup.md) · [runbook-review-go](/sutra-sutra/kits/ai-coding-runbook/commands/runbook-review-go.md) · [runbook-review-react](/sutra-sutra/kits/ai-coding-runbook/commands/runbook-review-react.md)
- 樣板：[baseline.md](/sutra-sutra/kits/ai-coding-runbook/templates/baseline.md) · [pr-evidence.md](/sutra-sutra/kits/ai-coding-runbook/templates/pr-evidence.md) · [check.mk](/sutra-sutra/kits/ai-coding-runbook/templates/check.mk)

移除：`curl -fsSL https://trapsesoul.github.io/sutra-sutra/kits/ai-coding-runbook/install.sh | sh -s -- --uninstall`。它會先關閉流程並移除 git hook，再刪除內容與套件相同的檔案；你改過的檔案與 `docs/ai-runbook/` 會保留。

---

系列導覽：[總篇](/sutra-sutra/posts/ai-coding-runbook-go-react/) · [Go 深入篇](/sutra-sutra/posts/ai-coding-runbook-go-deep-dive/) · [React 深入篇](/sutra-sutra/posts/ai-coding-runbook-react-deep-dive/) · [PR 審查篇](/sutra-sutra/posts/ai-coding-runbook-pr-review/) · [自動化測試指南](/sutra-sutra/posts/ai-era-automated-testing-guide/)
