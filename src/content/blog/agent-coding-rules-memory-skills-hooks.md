---
title: "別再把所有東西塞進 CLAUDE.md：Claude Code 與 Codex 的規則、記憶、Skills、Commands、Hooks 實戰指南"
description: "用比較表、訂閱功能實例與流程圖，釐清 AGENTS.md、CLAUDE.md、CONTEXT.md、MEMORY.md、SKILL.md、Command 和 Hook 的分工，建立可共用、可驗證、可交接的 Agent Coding 工作流。"
pubDate: 2026-12-20
tags: ["ai", "agent", "claude-code", "codex", "developer-tools", "workflow"]
---

用 AI Agent 寫程式一陣子後，專案裡往往開始出現一批 Markdown：`CLAUDE.md`、`AGENTS.md`、`CONTEXT.md`、`MEMORY.md`、`SKILL.md`。接著又加上斜線指令、Hooks、任務計畫與交接文件。

問題不是檔案不夠多，而是**不知道哪種資訊應該放哪裡、什麼時候會被讀取，以及誰負責讓它真正生效。**

這篇以 Claude Code 與 Codex 為主，用一個 Go API＋React 的訂閱功能案例，整理一套可落地的管理方式。

> 文件核對日期：2026-12-20。本文區分「官方支援機制」與「建議的專案慣例」；範例是教學配置，不代表已在你的專案安裝或完成端到端測試。CLI、IDE、雲端執行環境與版本不同，支援範圍也可能不同。

## 一、先建立心智模型：不是所有東西都叫記憶

最容易記的分法是：

- **Rule：** 平常應該怎麼工作。
- **Context：** 做這件事前，需要知道什麼。
- **Memory：** 過去學到了哪些值得保留的經驗。
- **Plan／Progress：** 接下來做什麼、目前做到哪裡。
- **Skill：** 這一類任務的可重用操作流程。
- **Command：** 使用者啟動流程的入口。
- **Hook：** 事件發生時，由執行環境觸發處理。
- **CI：** 對提交的程式碼進行可重複驗證。

**Command 是入口，Skill 是流程，Hook 是觸發器；Markdown 則可能承載規則、背景、記憶或狀態。**

![Agent Coding 工作流：手動入口與規則背景進入 Agent，執行技能與工具，由 Hooks 和 CI 驗證，最後更新進度與記憶。](/sutra-sutra/images/agent-coding/workflow.svg)

圖中的 Hook 位於工具執行前後；CI 在提交後獨立驗證。它們不是 Agent「記得去做」的同義詞。

## 二、一張總表：每種文件與機制該負責什麼？

| 類型 | 常見載體 | 核心問題 | 適合放的內容 | 不適合放的內容 |
| --- | --- | --- | --- | --- |
| 規則 | `CLAUDE.md`、`AGENTS.md` | 應該怎麼工作？ | 驗證指令、修改限制、目錄約定 | 每天的操作紀錄 |
| 局部規則 | `.claude/rules/*.md`、巢狀規則檔 | 這個範圍有什麼額外要求？ | React 無障礙、Go API 慣例 | 與該範圍無關的所有規範 |
| 背景 | `CONTEXT.md` | 為什麼做？有哪些限制？ | 現況、目標、系統關係、非目標 | 逐步操作流程 |
| 長期記憶 | `MEMORY.md`、主題筆記 | 哪些經驗值得下次沿用？ | 已驗證的坑、穩定偏好、來源 | 未驗證推測、完整聊天紀錄 |
| 任務計畫 | `PLAN.md`、`TASKS.md` | 怎麼完成與驗收？ | 步驟、依賴、驗收條件 | 長期團隊規範 |
| 任務進度 | `PROGRESS.md` | 做到哪？如何接手？ | 完成項目、阻塞、驗證結果、下一步 | 整份規格的複本 |
| 技能 | `<skill>/SKILL.md` | 這類任務怎麼做？ | 觸發條件、流程、腳本與參考資料 | 所有任務都要遵守的基本規則 |
| 指令 | Slash Command、舊式 prompt 檔 | 現在要啟動什麼？ | 任務入口、參數、提示詞模板 | 假設每個指令都會固定執行 Shell |
| 事件自動化 | Hook 設定＋處理程式 | 事件發生時做什麼？ | 格式化、檢查、背景載入、通知 | 沒有程式或模型處理就自行產生記憶 |
| 交付驗證 | CI workflow＋檢查腳本 | 交付是否符合要求？ | 測試、建置、型別與契約檢查 | 取代所有產品判斷與人工 review |

這是一套**責任分工**，不是規定每個專案都要建立十種檔案。小任務可以只用規則檔與一份任務筆記；拆分應該由閱讀需求與維護成本決定。

### 另一個容易漏掉的分類：產品與架構知識

`PRODUCT.md` 回答產品為誰解決什麼問題；`DESIGN.md` 保存設計系統與互動原則；`docs/adr/` 保存架構決策與理由；`CONTRIBUTING.md` 說明團隊開發流程。

它們是參考資料，不因檔名就成為兩個工具都會自動載入的規則。

例如「訂閱歸屬組織，不歸屬個人」可以是背景；「為什麼選組織層級計費」適合 ADR；「修改計費 API 必須更新 OpenAPI」才是工作規則。

## 三、Claude Code 與 Codex：相似概念，不同載入機制

| 項目 | Claude Code | Codex |
| --- | --- | --- |
| 個人全域規則 | `~/.claude/CLAUDE.md` | `~/.codex/AGENTS.md`，基準受 `CODEX_HOME` 影響 |
| 專案規則 | `CLAUDE.md`；新版亦支援有條件載入 `AGENTS.md` | `AGENTS.md` |
| 局部規則 | 子目錄規則、`.claude/rules/` 的路徑條件 | 沿專案根目錄到工作目錄探索規則鏈；另明確指示讀取相關局部規則 |
| 覆蓋與本機檔 | `CLAUDE.local.md`；自行加入 Git 忽略 | 同層優先選 `AGENTS.override.md`；不會自動 Git 忽略 |
| 額外文件引用 | 支援 `@path` import | 由規則要求讀取；不要假設具備相同的 `@path` 展開語法 |
| 任意 `CONTEXT.md` | 不因檔名自動載入 | 不因檔名自動載入 |
| 記憶 | 有專案 auto memory 機制 | 不應把任意根目錄 `MEMORY.md` 當成自動載入保證 |
| 專案 Skills | `.claude/skills/<name>/SKILL.md` | `.agents/skills/<name>/SKILL.md` |
| 個人 Skills | `~/.claude/skills/` | `~/.agents/skills/` |
| 明確呼叫 Skill | `/skill-name` | `$skill-name`，或使用 `/skills` 選擇 |
| 舊式自訂入口 | `.claude/commands/*.md` 仍支援，已整合進 Skills | `~/.codex/prompts/*.md`，官方已標為 deprecated |
| 本機專案 Hooks | `.claude/settings.json` 的 `hooks` | 受信任專案的 `.codex/hooks.json`，或 `config.toml` 的 `[hooks]` |

### 重要更新一：不能再一概說 Claude 不會讀 AGENTS.md

目前官方文件指出，**Claude Code v2.1.277 起支援直接讀取 `AGENTS.md`**，但預設載入有條件：

- 工作目錄及上層沒有專案的 `CLAUDE.md`、`.claude/CLAUDE.md` 或 `CLAUDE.local.md` 時，可改讀 `AGENTS.md`。
- 若上述 Claude 專案規則存在，預設優先走 Claude 規則。
- 個人全域 `~/.claude/CLAUDE.md` 與 managed instructions 不算在這個排除條件內。
- 可以調整 Project instructions 設定，讓兩種檔案一起載入。
- 較舊版本、相關內建 plugin 被停用或某些升級情況，仍需使用 import。
- Claude 的這項支援**不等於**採用 Codex 的 `AGENTS.override.md` 規則。

混合版本團隊仍可保留簡單的 `CLAUDE.md`：

```md
@AGENTS.md
```

這是實際 import；與「請自行讀取 AGENTS.md」這種需要模型再採取行動的自然語言要求不同。也不要把這行包在檔案內的程式碼區塊中，否則只是文字範例。

### 重要更新二：Codex 也有原生 Hooks

不能把 Codex 描述成「只有完成通知，沒有 Hooks」。目前官方文件已列出 `PreToolUse`、`PostToolUse`、`SessionStart`、`Stop`、`PreCompact` 等事件。

但**事件名稱相似，不代表設定、工具名稱、輸入輸出與失敗行為完全相同**。本機 Codex 的非 managed Hooks 需要 review 與 trust；CLI 可透過 `/hooks` 檢視。雲端協調的執行環境另有支援限制，不能直接假設本機腳本會跟著生效。

### Codex 的巢狀規則，還要注意工作目錄

官方描述的啟動探索，是從專案根目錄走到目前工作目錄，每層最多選一份：`AGENTS.override.md`、`AGENTS.md`，再到設定的 fallback 檔名。

因此，**從 repository 根目錄啟動，不等於預先讀完整棵目錄樹的 AGENTS.md**。要處理子模組，可在目標目錄啟動，或由根規則明確要求修改前閱讀該模組的規則。不要把不同工具的探索時機當成同一件事。

## 四、實際案例：替 Go＋React 產品加入組織訂閱

需求是：

> 讓組織管理員把免費組織升級為月繳方案；付款尚未確認前，不得提前開通付費權益。

以下用同一個需求示範各種文件的分工。

### 1. AGENTS.md：穩定、短、可驗證的規則

```md
# 專案
- backend/：Go API
- frontend/：React UI

# 修改前
- 修改某個模組前，閱讀其 AGENTS.md（若存在）。
- 訂閱相關任務先讀 docs/tasks/subscription/CONTEXT.md。
- 接續既有任務時，再讀同目錄的 PLAN.md 與 PROGRESS.md。

# 驗證
- 後端改動：在 backend/ 執行 go test ./...。
- 前端改動：在 frontend/ 執行 pnpm lint 與 pnpm test。
- 修改使用者互動時，驗證成功、失敗與載入狀態。
- 修改公開 API 時，同步更新 OpenAPI。

# 交付
- 回報實際執行的檢查與結果；未執行的項目說明原因。
- 更新任務 PROGRESS.md，不把工作日誌追加到本檔。
```

範例假設 repository 已定義這些指令。若前端沒有 `test` script，就應先建立或指定真實可用的驗證方式，不要把不存在的指令當成規範。

Claude 專用的路徑規則則可以放在 `.claude/rules/frontend.md`：

```md
---
paths:
  - "frontend/**/*.tsx"
---

- 沿用既有表單與錯誤提示元件。
- 提交期間避免重複送出。
- 表單錯誤需可被鍵盤與輔助技術使用者理解。
```

若這些要求也適用 Codex，應把共用內容放進 `frontend/AGENTS.md`，或由兩邊入口指向同一份規範，避免獨立維護兩份內容。

### 2. CONTEXT.md：事實、限制與待確認事項

```md
# 組織訂閱背景
更新日期：2026-12-20

## 目標
讓組織管理員購買月繳方案。

## 已知現況
- 已有使用者登入與組織角色。
- 尚未串接付款服務。
- 訂閱權益歸屬組織，不歸屬個人。

## 第一版限制
- 僅支援月繳，不處理年繳與按比例退款。
- 未確認付款前，保持原方案。
- 本次不修改既有免費用戶的權益。

## 待確認
- 降級何時生效？尚未決策，不得自行當成既定需求。

## 來源
- 需求單與會議紀錄：填入實際連結。
- 計費決策：連結已存在的 ADR。
```

重點不是文件看起來完整，而是**把已知事實、假設與尚未決策的問題分開**。

### 3. PLAN.md 與 PROGRESS.md：分開未來與現在

`PLAN.md`：

```md
# 實作計畫
1. 建立組織訂閱資料模型。
2. 實作建立付款流程與付款結果處理。
3. 實作管理員訂閱頁。
4. 驗證付款前後權益與重複事件處理。

# 驗收條件
- 非管理員不能變更組織方案。
- 付款失敗不開通權益。
- 同一付款事件重送，不會重複開通。
- UI 可顯示等待付款確認的狀態。
```

`PROGRESS.md` 的示範交接：

```md
# 目前進度
更新日期：2026-12-20
狀態：進行中

## 已完成
- 資料模型與 API 第一版。

## 驗證
- 後端單元測試通過；實際交接時附指令與對應 commit。
- 付款 sandbox 的端到端流程尚未驗證。

## 阻塞
- 降級生效時間尚待產品決策。

## 下一步
- 串接 React 訂閱頁。
- 補上重複付款事件與權限測試。
```

換 Agent 或壓縮上下文後，最有價值的是「現在的狀態與證據」，不是幾百行工具呼叫紀錄。

### 4. MEMORY.md：把一次性進度轉成可重用經驗

以下是假設實作後已查證的記憶：

```md
# 訂閱整合經驗

## 付款事件可能重送
- 已驗證：付款 sandbox 會重新送出同一事件。
- 做法：依事件 ID 記錄處理狀態，確保冪等。
- 證據：補上實際測試路徑與案例名稱。
- 適用範圍：目前使用的付款整合版本。
- 重新確認時機：更換供應商或事件處理架構時。
```

「今天串完 API」屬於進度；「這個供應商的事件可能重送，已驗證的處理方式是什麼」才可能是長期記憶。

Claude auto memory 通常放在 `~/.claude/projects/<project>/memory/`；目前文件說明啟動時載入 `MEMORY.md` 的前 200 行或 25KB，以先到達的限制為準，其他主題檔按需讀取。它不等於 repository 根目錄的任意同名檔。

跨工具共用時，可以自己管理 `docs/agent-memory.md`，並在規則中要求相關任務開始前閱讀；這是**自行建立的記憶流程**，不是通用檔名魔法。

## 五、Skill 與 Command：操作流程和啟動入口

假設我們要建立「訂閱變更審查」流程：

```md
---
name: review-subscription
description: 審查訂閱、付款與權益相關的程式變更；不適用純文案修改。
---

1. 確認使用者指定的 diff 範圍；未指定時先說明採用的範圍。
2. 閱讀訂閱背景與驗收條件。
3. 檢查組織權限、付款狀態、冪等與錯誤處理。
4. 對照現有測試，指出尚未覆蓋的風險。
5. 按嚴重度列出問題，附檔案位置、影響與修正建議。
6. 未受指示時，不直接修改程式碼。
```

同一份流程可以部署在：

```text
Claude：.claude/skills/review-subscription/SKILL.md
Codex： .agents/skills/review-subscription/SKILL.md
```

呼叫方式不同：

```text
Claude Code：
/review-subscription 檢查目前工作目錄的變更

Codex：
$review-subscription 檢查目前工作目錄的變更
```

共用時可以用生成腳本或受支援的 symlink 維護單一來源；**共用流程不代表每個工具的 metadata 都能直接通用。**

### 只允許使用者主動呼叫，怎麼設定？

Claude 可在 Skill frontmatter 增加：

```yaml
disable-model-invocation: true
```

Codex 則可在 Skill 目錄的 `agents/openai.yaml` 設定：

```yaml
policy:
  allow_implicit_invocation: false
```

這些設定限制的是「隱式選用 Skill」，不是一般工具權限，也不是部署動作的安全邊界。

### 傳統 Command 還有用嗎？

Claude 的 `.claude/commands/review-subscription.md` 仍可用，但目前自訂 Commands 已整合進 Skills。新流程若需要腳本、參考文件或範例，直接使用 Skill 較容易整理。

舊式 Claude Command 可以寫：

```md
---
description: 審查訂閱變更
disable-model-invocation: true
---

審查訂閱相關變更，優先檢查：
1. 組織權限。
2. 付款狀態與權益一致性。
3. 重複事件處理。

額外重點：$ARGUMENTS
只回報，不修改。
```

注意這裡是半形 `$ARGUMENTS`；全形 `＄ARGUMENTS` 不等價。也不要把 Claude 的參數展開語法，直接當成所有 `SKILL.md` 的跨工具標準。

Codex 舊式 `~/.codex/prompts/*.md` 可以透過 `/prompts:<名稱>` 呼叫，但官方已標記 deprecated，新的共用工作流應優先採用 Skills。

此外，`/help` 這類內建指令可能直接執行固定邏輯；自訂 prompt 型 Command 則通常是把指示交給模型。**兩者都叫 Command，執行方式卻未必一樣。**

## 六、Hook：讓事件真的觸發動作

「修改後請檢查格式」是規則；「成功修改檔案後，自動執行檢查程式」才是 Hook。

但不是所有 Hooks 都是固定腳本：Claude 也有 prompt／agent 等處理類型。確定性主要來自固定檢查程式，不是「掛了 Hook」三個字。

| 時機 | 常見用途 | 要留意的事 |
| --- | --- | --- |
| `SessionStart` | 載入簡短專案提示 | 不要把已載入的規則再印一次 |
| `PreToolUse` | 檢查操作、在支援時拒絕工具呼叫 | 確認覆蓋哪些工具與拒絕協定 |
| `PostToolUse` | 格式化、快速檢查、回報問題 | 操作已發生，不能當成事前攔截 |
| `PreCompact`／`PostCompact` | 交接或恢復相關處理 | Hook 不會自動知道哪些經驗值得保存 |
| `Stop` | 檢查回應是否缺少交付資訊 | 回合停止不等於整個專案完成；避免無限循環 |

### 最小範例：啟動時提醒閱讀訂閱背景

先建立共用腳本 `scripts/agent-session-note.py`：

```python
import json

print(json.dumps({
    "hookSpecificOutput": {
        "hookEventName": "SessionStart",
        "additionalContext": (
            "若本次任務涉及訂閱，先閱讀 "
            "docs/tasks/subscription/CONTEXT.md；"
            "接續任務時再讀 PROGRESS.md。"
        )
    }
}, ensure_ascii=False))
```

Claude 的 `.claude/settings.json`：

```json
{
  "hooks": {
    "SessionStart": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "python3 \"$CLAUDE_PROJECT_DIR/scripts/agent-session-note.py\""
          }
        ]
      }
    ]
  }
}
```

本機 Codex 的 `.codex/hooks.json`：

```json
{
  "hooks": {
    "SessionStart": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "python3 \"$(git rev-parse --show-toplevel)/scripts/agent-session-note.py\""
          }
        ]
      }
    ]
  }
}
```

這個範例假設 macOS／Linux、可使用 POSIX Shell、Python 3、Git，而且在 Git repository 內執行。Codex 還需依 `/hooks` 完成相關 trust；它不是放進目錄就無條件執行。

此處選用兩邊都支援的 `SessionStart` additional context 形式示範共用腳本；**不表示其他事件也能共用完整協定**。這個腳本只提供提醒，沒有讀取背景檔，更沒有保存記憶。

如果同樣的提醒已寫進會載入的規則，就不需要再加這個 Hook。它是機制示範，不是建議每個專案多裝一層。

### 真正重要的檢查，讓 Hook 與 CI 共用

例如建立 `scripts/verify.sh`：

```bash
#!/usr/bin/env bash
set -euo pipefail

repo_root="$(git rev-parse --show-toplevel)"

(
  cd "$repo_root/backend"
  go test ./...
)

(
  cd "$repo_root/frontend"
  pnpm lint
  pnpm test
)
```

這個範例同樣假設前端 `test` 指令在 CI 中會跑完退出，而不是停在 watch mode。

Skill 可以指示 Agent 執行它；CI 可以直接執行它；Hook 則通常適合呼叫更輕量、範圍更小的檢查，而不是每次改一個字就跑完整測試。

**腳本非零退出是否能阻擋 Agent，要看 Hook 事件與工具協定；CI 是否阻擋合併，則要看 required checks 與分支保護設定。** 不要把「有檢查」等同於「已強制執行」。

## 七、一個功能從開始到交付，這些東西如何合作？

![訂閱功能工作流程：讀規則背景、確認決策、建立計畫、執行技能實作、Hooks 快速回饋、CI 驗收，最後更新進度並提煉記憶。](/sutra-sutra/images/agent-coding/lifecycle.svg)

可以按這個順序操作：

1. **讀規則與背景。** 先確認驗證方法、組織權限和付款前不得開通等限制。
2. **處理缺少的決策。** 降級時間沒有答案，就保留待確認，不要偷偷把猜測寫成事實。
3. **建立計畫與驗收條件。** 把需求轉成能驗證的行為。
4. **執行實作或審查 Skill。** 由人明確呼叫，或在設定允許時由模型選用。
5. **取得事件級回饋。** Hooks 處理適合的快速檢查，不取代整體驗收。
6. **用 CI 與必要的人工 review 檢查交付。** 失敗就修正，不把「Agent 說完成」當成完成。
7. **保存交接狀態。** 更新 PROGRESS；只有可重用且已驗證的經驗才進 Memory。

這裡刻意分開兩個閉環：**程式碼經由驗證改善；知識經由實作與查證更新。** 如果所有失敗與猜測都原封不動進 Memory，下次反而可能更容易犯錯。

## 八、Claude＋Codex 共用的專案結構

```text
repo/
├── AGENTS.md                       # 共用規則
├── CLAUDE.md                       # 需要時 import AGENTS.md
├── backend/
│   └── AGENTS.md                   # Go/API 局部規則
├── frontend/
│   └── AGENTS.md                   # React 局部規則
├── .claude/
│   ├── settings.json              # Claude Hook 註冊
│   └── skills/
│       └── review-subscription/
│           └── SKILL.md
├── .agents/
│   └── skills/
│       └── review-subscription/
│           ├── SKILL.md
│           └── agents/openai.yaml # Codex 專用設定（可選）
├── .codex/
│   └── hooks.json                 # 本機 Codex Hook 註冊
├── scripts/
│   ├── agent-session-note.py
│   └── verify.sh
└── docs/
    ├── PRODUCT.md
    ├── DESIGN.md
    ├── agent-memory.md
    ├── adr/
    └── tasks/
        └── subscription/
            ├── CONTEXT.md
            ├── PLAN.md
            └── PROGRESS.md
```

這是完整示意，不是最低門檻。兩個 Skill 入口的共用內容應從同一來源產生或連結，工具專屬設定保留在各自位置。

| 團隊階段 | 建議先建立 | 暫時不必急著做 |
| --- | --- | --- |
| 剛開始用 Agent | 一份規則、可用的驗證指令 | 十幾個分類檔與大量 Hooks |
| 開始有跨日任務 | 任務 Context 與 Progress，必要時加 Plan | 自動保存所有聊天 |
| 重複同一套流程 | Skill＋明確呼叫入口 | 每次複製長提示詞 |
| 同類錯誤反覆發生 | 快速檢查腳本、適當 Hook、CI 關卡 | 再加一句「請務必注意」 |
| 多工具、多成員 | 共用來源、工具適配、定期清理 | 假設所有工具會讀相同檔案 |

## 九、最常見的六個反模式

### 1. 把 CLAUDE.md 寫成百科全書

內容越多，不代表遵守越穩。讓全域規則保持精簡，局部規則與流程按需讀取。用 import 拆成十份檔案，如果每次仍全部載入，並沒有省下上下文。

### 2. 以為有檔名就有記憶

`CONTEXT.md`、`PLAN.md`、`PROGRESS.md` 通常是團隊慣例。必須指定誰讀、何時讀、誰更新。文件存在不等於已進入模型上下文。

### 3. 同一事實維護三份

若「訂閱歸屬組織」在 Context、Skill 和 Memory 各有一份獨立定義，改需求時很容易漏改。其他文件應連結權威來源，而不是複製整段內容。

### 4. 把 Command 當成固定執行程式

提示詞型 Command 仍需要模型理解與選擇工具。需要確定性的部分應寫成腳本，再由 Skill、Hook 或 CI 呼叫。

### 5. 把 Hook 當成完整安全邊界

只攔某一種編輯工具，不代表所有寫檔方式都被涵蓋。事件覆蓋、錯誤與 timeout 行為都必須驗證；權限與隔離要靠相應執行環境控制。

### 6. 把未驗證推測升級為長期記憶

Memory 應包含適用條件、證據與重新確認時機。專案已經換了付款供應商，舊整合經驗就不能繼續當成現況。

## 結語：你要設計的不是檔案清單，而是資訊的生命週期

一個可靠的 Agent Coding 工作流，不是把更多文字塞進模型，而是讓正確的資訊在正確時機出現：

> **規則保持短，背景保留來源，進度可以交接，經驗必須查證；流程做成 Skill，入口用 Command，事件交給 Hook，交付用 CI 驗證。**

如果今天只做三件事，我會選：

1. 建立一份短而可執行的共用規則。
2. 為跨日任務留下 Context 與 Progress。
3. 把最常重複的工作變成一個 Skill，並連到真實可用的驗證腳本。

剩下的複雜度，等它真的解決問題時再加。

## 官方參考資料

以下來源用於本文的產品行為與路徑核對；文件分工、訂閱案例與導入順序是本文的工程建議。

- [Claude Code：Memory、CLAUDE.md、AGENTS.md 與 Auto Memory](https://code.claude.com/docs/en/memory)
- [Claude Code：Skills 與自訂 Commands](https://code.claude.com/docs/en/skills)
- [Claude Code：Hooks reference](https://code.claude.com/docs/en/hooks)
- [Codex：AGENTS.md 規則探索](https://developers.openai.com/codex/guides/agents-md)
- [Codex：Skills、安裝位置與呼叫策略](https://developers.openai.com/codex/skills)
- [Codex：Hooks](https://developers.openai.com/codex/hooks)
- [Codex：Custom Prompts（deprecated）](https://developers.openai.com/codex/custom-prompts)
- [Agent Skills 開放規格](https://agentskills.io/specification)
