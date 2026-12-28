# AI Relay 與 Antigravity 桌面原串

[English setup guide](../README.en.md#antigravity-setup)

在 AI Relay 選擇「接管既有對話」→ Antigravity → 對話，勾選「桌面原串續工」。選擇本次要用的模型，填入指令並預覽。若選擇「額度恢復後續工」且已有可用額度，按確認後會立即送出。請讓 Antigravity 和 AI Relay 保持開啟。

「預約接管」只在原工作因額度停止時接手。若原工作已正常結束、有新指令或還在等待操作，不會直接覆寫它。

## 運作與停用

Antigravity 在 Automations 中管理「AI Relay · 桌面原串續工」。關閉它可停止接收新的桌面指令，已經送出的工作請在原對話停止。AI Relay 也可取消尚在監看或等待中的任務。

這個背景程式監看本機使用者的 Application Support/AIRelay/jobs.json。它只會處理已由 AI Relay 標記為「原串送出中」的 Antigravity 桌面任務，並在送出前核對對話 ID、版本及閒置狀態。每次傳送會以唯一編號建立收件紀錄。若顯示「需要確認」，先打開原串查看，避免重複送出。背景程式由 Antigravity 啟動，以本機使用者權限執行。請勿讓其他程式改寫排程檔。

## 重新建置

在 AI-Relay-for-MAC 專案根目錄執行 `bash Sidecar/build.sh` 及 `python3 Sidecar/install.py`。重新建置後若舊背景程式仍在執行，可在 Automations 中關閉再啟用它。安裝程式只設定 ai-relay-desktop，沒有配置預先授權的工作區或工具。

[Google Sidecars 文件](https://antigravity.google/docs/sidecars/)

1.8.3 起，若背景程式在啟動 agentapi 前遇到暫時性資料庫錯誤，會回報尚未傳送。主程式收到此回報後會等 30 秒，重新查詢額度並核對原串。若已啟動傳送或結果不明，只核對收件狀態。此功能需要同步更新主程式和背景程式。
