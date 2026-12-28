# AI Relay 1.10.0

macOS 的 Codex 和 Antigravity 桌面對話排程工具。排程期間請保持 AI Relay 開啟。桌面原串續工也需要對應的桌面 App。[Antigravity 連接程式設定](Sidecar/README.md)

在左側欄選擇「繁體中文」或「English」。切換會立即生效並記住偏好，既有排程、對話內容與送出的指令保持原樣。

## English

Choose **English** in the sidebar. The interface updates immediately and remembers your preference. Switching languages does not translate or modify prompts, chat history or scheduled jobs.

Select **Use existing chat**, choose a conversation, review your instruction and choose when to resume. Keep AI Relay and the desktop client open. Wake attempts open the queued chat without sending another message. Antigravity requires macOS Accessibility permission for automatic selection.

## 等待喚醒

Codex 確認佇列編號與原串一致，或 Antigravity 已受理但尚未開始時，AI Relay 會顯示等待時間與最近結果。從送出起每 30 秒嘗試開啟原串，可能切換桌面視窗。喚醒不會再次傳送指令。若要停止，請按「暫停喚醒」，已排隊的訊息仍可能執行。

Codex 使用 ChatGPT 的原串連結。Antigravity 需要在 macOS「隱私權與安全性 → 輔助使用」允許 AI Relay，並展開對話列表。若名稱重複或無法定位，程式會顯示原因。開啟視窗不代表任務已開始，仍須確認原串出現新回合。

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
