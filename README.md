# AI Relay 1.8.2

macOS 的 Codex 和 Antigravity 桌面對話排程工具。排程期間請保持 AI Relay 開啟。桌面原串續工也需要對應的桌面 App。[Antigravity 連接程式設定](Sidecar/README.md)

## 資料庫恢復

當桌面對話的 SQLite 資料庫暫時無法開啟、忙碌、鎖定或發生 I/O 錯誤時，主畫面顯示「等待資料庫恢復」。每 30 秒重試，Mac 睡眠時會延至喚醒後。按「暫停」可停止等待。

- 指令送出前會重新確認額度、原串版本與專案路徑。Codex 桌面原串還會檢查待送佇列。
- 已送出的指令只查核收件與進度，避免重複送出。
- 原串已變更、找不到對話或資料庫結構不相容時，請先確認原對話再決定如何處理。

Codex 原串傳送程序使用本機暫存目錄啟動，透過對話 ID 指定原專案。若傳送程序超過 60 秒會要求它結束，再核對原串收件狀態。

## 本機建置與驗證

在 AIRelay 目錄執行以下指令。排程測試使用暫存資料庫與模擬 CLI，不會傳送真實指令。

```sh
bash build.sh
bash TestSchedule.sh
swiftc -module-cache-path /tmp/relay-swift-cache Engine.swift History.swift Quota.swift HistoryTests.swift -o /tmp/relayhistorytest
/tmp/relayhistorytest
```

Git 只追蹤原始碼、圖示、測試與安裝腳本等專案檔。個人排程與自訂指令保存在使用者的 Library/Application Support/AIRelay 目錄。
