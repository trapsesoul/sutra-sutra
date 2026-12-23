# 三層檢查入口的參考片段。請依實際目錄、套件管理器與既有 scripts 調整後，
# 併入專案既有的 Makefile；不要原封不動覆蓋。
#
#   make lint-fast    commit 層：靜態檢查，不啟動服務，目標 30 秒內
#   make check        push 層：lint-fast＋單元測試＋build
#   make integration  deep 層：race detector 與真實資料庫整合測試
#   make e2e          deep 層：Playwright 端對端
#
# 對應 docs/ai-runbook/checks.conf：
#   commit=make lint-fast
#   push=make check
#   deep=make integration
#
# 任何一步失敗都回傳非零。缺少必要環境時回傳 2 並印出 BLOCKED，不可顯示為通過。

BACKEND_DIR ?= backend
FRONTEND_DIR ?= frontend
NPM ?= npm
INTEGRATION_PKGS ?= ./...

.PHONY: lint-fast check integration e2e

lint-fast:
	@test -z "$$(cd $(BACKEND_DIR) && gofmt -l .)" || { echo "gofmt 未通過："; cd $(BACKEND_DIR) && gofmt -l .; exit 1; }
	cd $(BACKEND_DIR) && go vet ./...
	cd $(FRONTEND_DIR) && $(NPM) run typecheck
	cd $(FRONTEND_DIR) && $(NPM) run lint

check: lint-fast
	cd $(BACKEND_DIR) && go test ./...
	cd $(FRONTEND_DIR) && $(NPM) run test:ci
	cd $(FRONTEND_DIR) && $(NPM) run build

integration:
	@test -n "$$TEST_DATABASE_URL" || { echo "BLOCKED: 未設定 TEST_DATABASE_URL（需要隔離的測試資料庫）"; exit 2; }
	cd $(BACKEND_DIR) && go test -race ./...
	@# 零測試防護：整合測試檔須以 //go:build integration 標記，且測試名稱以 TestIntegration 開頭。
	@cd $(BACKEND_DIR) && go test -tags=integration -list '^TestIntegration' $(INTEGRATION_PKGS) | grep -q '^TestIntegration' \
		|| { echo "BLOCKED: 找不到任何整合測試（TestIntegration*）"; exit 2; }
	cd $(BACKEND_DIR) && go test -tags=integration -count=1 -run '^TestIntegration' $(INTEGRATION_PKGS)

e2e:
	@test -n "$$E2E_BASE_URL" || { echo "BLOCKED: 未設定 E2E_BASE_URL（需要已啟動的前後端與測試資料庫）"; exit 2; }
	cd $(FRONTEND_DIR) && $(NPM) run test:e2e
