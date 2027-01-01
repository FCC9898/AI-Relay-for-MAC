# AI Relay 1.12.0

**繁體中文** · [English](README.md)

macOS 的 Codex 和 Antigravity 桌面對話排程工具。排程期間請保持 AI Relay 開啟。桌面原串續工也需要對應的桌面 App。[Antigravity 連接程式設定](Sidecar/README.md)

在左側欄「語言」下方的「外觀設定」選擇淺色、深色或跟隨系統（預設）。霓虹城市背景會立即切換，重新開啟後也會保留偏好。

在左側欄選擇「繁體中文」或「English」。切換會立即生效並記住偏好，既有排程、對話內容與送出的指令保持原樣。

## 等待喚醒

### 1.12.0 版的 Antigravity 側欄復原

這次修正需要 **AI Relay Wake 1.0.4**。如果已安裝舊版輔助程式，請先執行 `bash BuildWake.sh`，再執行 `bash build.sh`。將兩個 App 安裝到同一個資料夾，然後按「檢查喚醒權限」。請保持 Mac 解鎖，並只開啟一個 Antigravity 視窗。

輔助程式會依序展開側欄、展開對應的專案分組，再選取原對話。如果側欄按鈕沒有反應，程式會再次確認側欄仍收合，才使用 ⌘B。每次重試都沿用同一筆指令的送出編號。

實機測試使用隔離排程，模擬指令已受理。側欄與專案分組同時收合時，程式能自動展開兩者並選取指定對話列。兩次喚醒相隔 30 秒，新增訊息為零。這項測試涵蓋桌面導覽與防重送，未驗證真實額度恢復後的模型執行。

### 喚醒狀態與診斷

從「顯示本機紀錄」開啟 `wake.log`。每輪 Antigravity 喚醒會記錄權限、視窗與掃描狀態、側欄比對數量、快捷鍵和選取結果。不記錄提示詞、對話名稱或對話 ID。紀錄超過 512 KiB 後會在下次寫入時重建。

Mac 鎖定時，系統可能以 App 本身代替視窗。若 `wake.log` 顯示 `roles=AXApplication`、`repeats=1` 且按鈕數量為零，請先確認螢幕已解鎖並保持 Antigravity 開啟。下一次喚醒會重新掃描。送出快捷鍵後，程式仍須確認找到並選取原串，再由對話紀錄確認是否已開始執行。

Codex 確認佇列編號與原串一致，或 Antigravity 已受理但尚未開始時，AI Relay 會顯示等待時間與最近結果。從送出起每 30 秒嘗試開啟原串，可能切換桌面視窗。喚醒不會再次傳送指令。若要停止，請按「暫停喚醒」，已排隊的訊息仍可能執行。

Codex 使用 ChatGPT 的原串連結。Antigravity 需要在 macOS「隱私權與安全性 → 裝置控制和資料取用」（部分版本顯示「輔助使用」）允許 AI Relay Wake。程式會檢查對話列所在位置實際對應的控制項，選取前再核對一次，避免點選隱藏的對話。若只有一個 Antigravity 視窗，連續兩次完整掃描都無法確認列表已展開，可直接對 Antigravity 送出 ⌘B，再核對唯一原串。請保留預設快捷鍵。喚醒不會重送指令。若名稱重複或無法定位，程式會顯示原因。開啟視窗不代表任務已開始，仍須確認原串出現新回合。

AI Relay Wake 1.0.4 會比對側欄開關與多列對齊位置。若輔助使用只辨識到文字，程式會在兩次掃描確認對話列位置穩定後再選取。展開專案或選取原串時可能將 Antigravity 切到前景並短暫移動滑鼠。若你移動游標，程式會略過該次滑鼠點選。紀錄中的 `pointer=posted` 代表已送出點選事件，是否開始執行仍以原串紀錄為準。

## 資料庫恢復

當桌面對話的 SQLite 資料庫暫時無法開啟、忙碌、鎖定或發生 I/O 錯誤時，主畫面顯示「等待資料庫恢復」。每 30 秒重試，Mac 睡眠時會延至喚醒後。按「暫停」可停止等待。

- 指令送出前會重新確認額度、原串版本與專案路徑。Codex 桌面原串還會檢查待送佇列。
- 已送出的指令只查核收件與進度，避免重複送出。
- 原串已變更、找不到對話或資料庫結構不相容時，請先確認原對話再決定如何處理。

Codex 原串傳送程序使用本機暫存目錄啟動，透過對話 ID 指定原專案。若傳送程序超過 60 秒會要求它結束，再核對原串收件狀態。

## 本機建置與驗證

請將 **AI Relay.app** 與 **AI Relay Wake.app** 放在同一個「應用程式」資料夾。首次使用請授權 **AI Relay Wake** 輔助使用權限，再從 AI Relay 按「檢查喚醒權限」。輔助程式會先核對等待中的任務與收件紀錄，只負責導覽，不傳送對話訊息。

一般更新只替換 AI Relay.app。執行 `bash build.sh` 時，已有的輔助程式會保留。修改喚醒程式後需另執行 `bash BuildWake.sh` 並安裝新版輔助程式，此時 macOS 可能要求重新授權。如已有程式簽署憑證，可在建置前設定 `RELAY_SIGN_IDENTITY`。

在 AI-Relay-for-MAC 專案根目錄執行以下指令。排程測試使用暫存資料庫與模擬 CLI，不會傳送真實指令。

```sh
bash build.sh
bash TestSchedule.sh
swiftc -module-cache-path /tmp/relay-swift-cache Engine.swift History.swift Quota.swift HistoryTests.swift -o /tmp/relayhistorytest
/tmp/relayhistorytest
```

以下選用測試需在已解鎖的 macOS 桌面執行。測試會開啟暫時視窗並模擬快捷鍵，不會操作 Antigravity。

```sh
bash TestSidebar.sh
bash TestColumn.sh
```

Git 只追蹤原始碼、圖示、測試與安裝腳本等專案檔。個人排程與自訂指令保存在使用者的 Library/Application Support/AIRelay 目錄。
