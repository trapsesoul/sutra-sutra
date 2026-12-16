---
title: "Impeccable：替 AI Coding Agent 補上設計判斷與品質檢查"
description: "不只是把畫面變漂亮：認識 Impeccable 如何用設計指令、PRODUCT.md、DESIGN.md 與自動檢查，讓 AI 產出的介面更符合產品任務。"
pubDate: 2026-12-16
tags: ["ai", "agent", "design", "frontend", "developer-tools"]
---

AI Coding Agent 已經很會生出能運作的頁面，但「可以跑」與「值得交付」之間，仍隔著一段距離：視覺層級混亂、按鈕彼此搶注意力、每個區塊都套卡片，以及遇到長文字或錯誤狀態就失控。

[Impeccable](https://impeccable.style/) 想補的就是這一段。它把設計工作拆成 Agent 能執行的技能與檢查流程，讓「幫我改善這個介面」不再完全依賴模型猜測。

**我的理解是：它是一套給 Coding Agent 的設計工作方法與工具，不是新的 UI 元件庫，也不是換上一個主題就完成的模板。**

本文依官方網站、文件與 GitHub 原始技能內容整理；查閱的 Codex 技能檔標示版本為 **4.13.16**。以下使用流程是建議範例，並非本文已安裝、執行或完成成效實驗的紀錄。

## 一、它解決什麼問題？從「更好看」變成具體操作

對 Agent 說「更有質感」「再專業一點」，通常缺乏可驗收的方向。Impeccable 提供一組設計語彙，讓人能指定問題與範圍。

| 需求 | 指令 | 主要用途 |
| --- | --- | --- |
| 不知道介面哪裡不對 | `critique` | 檢視設計與可用性，說明問題並排序 |
| 檢查實作品質 | `audit` | 檢視無障礙、效能、主題與響應式等問題 |
| 上線前收尾 | `polish` | 改善既有頁面的細節與完成度 |
| 元素太多、重點不明 | `distill` | 去除不必要的複雜度 |
| 文字難讀 | `typeset` | 調整字體、層級、尺寸與閱讀節奏 |
| 區塊關係混亂 | `layout` | 改善配置、間距與群組關係 |
| 文案不清楚 | `clarify` | 改善標籤、說明與錯誤訊息 |
| 真實資料容易弄壞畫面 | `harden` | 處理錯誤、國際化、溢位與邊界情況 |

例如，在支援斜線指令的工具中，可以輸入：

```text
/impeccable critique the checkout page
```

再補上「使用者付款前必須先看清總金額」，比單純要求「讓結帳頁更漂亮」更容易得到有意義的結果。

**`critique` 是診斷，不是直接修改。** 官方文件明確說明它會保留目前設計，產出問題與建議；之後再指定要修哪些項目。`audit` 偏實作品質，`polish` 才是實際改善與收尾，三者不應混成一件事。

## 二、產品情境與視覺規則，要分開記住

Impeccable 的重要設計，是把長期情境寫成專案文件：

- **`PRODUCT.md`：** 誰在使用、要完成什麼工作、有哪些限制。由 `init` 讀取程式碼並補問無法推斷的資訊後建立。
- **`DESIGN.md`：** 既有的視覺系統與設計決策。可用 `document` 從目前專案整理，供後續工作沿用。

兩者回答不同問題：前者說明「為什麼這樣設計」，後者保存「目前用什麼規則實現」。

假設一個營運後台每天要處理上百筆例外訂單，核心需求可能是快速掃描、辨認異常、減少誤操作。這時候，增加大面積留白與戲劇性動態，不一定是改善。

官方技能也區分四種介面任務：

| 模式 | 主要任務 | 常見場景 |
| --- | --- | --- |
| Persuade | 幫助訪客決策與採取行動 | 行銷頁、方案頁 |
| Operate | 幫助使用者完成工作 | 後台、工具、產品介面 |
| Read | 幫助讀者理解資訊 | 文章、文件 |
| Experience | 讓訪客體驗作品本身 | 展覽、作品集 |

這比「所有頁面都要驚艷」合理得多。同一個產品的首頁與管理後台，也可能需要不同模式。

另一個值得保留的原則是：**改善既有介面應保留其身份與功能；重新設計才是替換視覺方向。** 缺少 `DESIGN.md`，並不代表 Agent 可以把成熟產品當成空白畫布。

## 三、它不只有提示詞，也有確定性的偵測器

官方目前列出 **63 條 deterministic rules（確定性規則）**，用來偵測常見的 AI 介面套路與部分品質問題，例如過度重複的視覺模式、過窄的內距、跳級標題等。

偵測器本身不需要 LLM 或 API key；但 Agent 進行設計、解讀結果與修改程式碼，仍依賴原本的模型與工具。兩者的成本與能力不能混為一談。

它可以透過 hook 在 Agent 修改 UI 後回傳問題，也可以獨立執行：

```bash
# 掃描原始碼
npx impeccable detect src/

# 掃描實際渲染的頁面
npx impeccable detect http://localhost:5173

# 提供機器可讀結果
npx impeccable detect --json src/
```

**掃原始碼與掃網頁不是同一種檢查。** 官方指出，JSX／TSX 來源掃描主要執行模式規則；需要渲染結果的項目，例如低對比與過小文字，要掃描 URL 才能檢查。URL 掃描使用已安裝的 Chrome 或 Edge。

因此，把它接進 CI 很有價值，但不能只掃一次 `src/` 就宣稱視覺品質通過。

官方也提供 GitHub Actions annotations 與 SARIF 輸出。偵測器的退出碼有明確語意：`2` 表示有 findings，`1` 表示目標無法被掃描。整合時應區分「發現問題」和「檢查根本沒有完成」。

## 四、如何開始：先拿一個小元件試用

官方安裝方式是在專案根目錄執行：

```bash
npx impeccable install
```

安裝器會依 Coding Tool 提供相應設定，並讓你選擇專案或全域範圍。官方列出的支援工具包含 Claude Code、Codex CLI、GitHub Copilot、Gemini CLI、OpenCode 等；不同工具的 hooks 與整合能力不完全相同。

重新載入 Coding Tool 後，先建立情境：

```text
/impeccable init
/impeccable document
```

**Codex 的技能呼叫語法不同：** 官方 README 建議開啟 `/skills`，或使用 `$impeccable`，例如：

```text
$impeccable init
$impeccable critique the pricing cards
```

若要啟用自動檢查，可依官方文件使用 `hooks on`。但「已安裝」不等於「hook 已生效」：例如 Codex 還需要在 Settings → Hooks 或 CLI 的 `/hooks` 檢視並信任相應 hook。

更新則使用：

```bash
npx impeccable update
```

我的建議是先從方案卡片、表單或設定區塊開始。**範圍越清楚，越容易判斷改善是否有效，也越容易發現 Agent 有沒有越界。**

## 五、給 React 團隊的一條實用流程

以下是本文建議的導入方式，不是官方已驗證的效益數據：

**建立情境 → 小範圍診斷 → 選擇修正 → 真實狀態檢查 → 瀏覽器驗證 → 保存規則。**

### 1. 先寫清楚任務與不可改動的部分

例如：「客服需要快速找到待處理案件。保留現有配色、路由與 API，不改查詢條件；只改善列表的層級與空狀態。」

這些條件比「要現代化」更有價值。

### 2. 先 critique，再挑問題修

```text
/impeccable critique the support ticket list
```

閱讀優先問題後，再要求保留原有行為，只處理指定項目。不要因為模型產出一大份建議，就一次把全部版面改掉。

### 3. 根據問題選指令

資訊太密可用 `distill`，文字難讀可用 `typeset`，需要保留現有方向做細節修正時用 `polish`。

相比「全部重新設計」，這種方式更適合已經有使用者的產品。

### 4. 把真實世界帶進來

使用 `harden` 檢查長標題、空資料、錯誤、載入狀態與多語系，再用 `audit` 檢視實作品質。這些命令能提供協助，不代表一定完整覆蓋所有邊界。

最後仍要用 Playwright 或 Cypress 驗證主要操作，以及手機／桌面尺寸的實際呈現。設計檢查不能取代功能測試。

### 5. 把有效規則留下來

如果改動形成新的共用模式，可用 `extract` 整理元件與樣式，再更新設計文件。真正值得累積的是可重複使用的規則，不只是這次變漂亮的截圖。

## 六、Live Mode：直接對著開發中的畫面迭代

Impeccable 也提供 `live`：在執行中的本地開發網站上加入操作介面，選取元素、比較變體，接受後寫回原始碼。官方列出 Vite、Next、SvelteKit、Astro、Nuxt 與純 HTML 等支援場景。

這讓「這一塊太擠」「這個按鈕太搶眼」更容易指向具體目標。

但它的使用邊界是**本地 checkout 與開發環境**，不是往正式網站注入工具後直接改線上產品。本文沒有實際執行 Live Mode，因此不對其在特定專案的相容性作保證。

## 七、它不能替你決定什麼？

### 沒有 findings，不代表設計優秀

偵測器可以辨認已編碼的問題，卻不能證明使用者找得到功能、流程符合業務需求，或畫面真的有品牌辨識度。

「零警告」只是某一組規則的結果，不是 UX 成效。

### 反 AI 套路，不應變成另一種教條

某種字體、漸層或圓角很常見，不代表在你的產品裡就是錯的。官方提供忽略特定規則或值的機制，技能本身也強調明確 brief 與品牌條件優先。

判斷標準應是任務、情境與一致性，而不是為了不像 AI，刻意讓介面難以辨識。

### 模擬使用者，不等於使用者研究

`critique` 可提供不同角度的模擬 walkthrough，但官方也將其定位為「值得拿去向真實使用者調查的線索」。模型給出的分數，不是實測轉換率，也不是無障礙認證。

### 原生 App 支援，與 Web 工具能力要分開看

官方目前也提供 iOS、Android 與 adaptive 平台的設計指引，並有讀取 SwiftUI、Compose、React Native、Flutter 原始碼的原生 audit 路徑。

但 detector、Live Mode／`generate` 與 edit hook 仍是 Web-only。不能因為設計命令支援原生平台，就推論整套瀏覽器檢查也能用在原生 App。

## 結語：最值得學的是可持續的設計流程

Impeccable 最吸引我的地方，不是承諾一次生成完美介面，而是把設計拆成可描述、可執行、可檢查、可保存的工作。

對單人開發者，它提供更具體的設計對話方式；對技術團隊，它有機會成為 PR 與 Agent 工作流中的輔助品質層。

**值得先試，但從一個真實元件開始。看它是否讓使用者更容易完成任務，而不只是讓前後對照圖更有戲劇性。**

---

## 參考來源

本文查閱日期：2026-12-16。工具持續更新，指令與支援範圍請以官方最新文件為準。

- [Impeccable 官方網站](https://impeccable.style/)
- [官方 GitHub 與 README](https://github.com/pbakaus/impeccable)
- [Codex 版本 SKILL.md](https://github.com/pbakaus/impeccable/blob/main/.agents/skills/impeccable/SKILL.md)
- [指令總覽](https://impeccable.style/docs/)
- [Critique 說明](https://impeccable.style/docs/critique/)
- [自動檢查 Hooks](https://impeccable.style/docs/hooks)
- [Detector 說明](https://impeccable.style/docs/detector)
