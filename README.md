# AI Relay 1.11.0

**English** · [繁體中文](README.zh-TW.md)

AI Relay is a macOS app for scheduling work in existing Codex and Antigravity conversations. You can give each chat its own resume instruction, choose when to run it, and track progress in one window. Tasks that share a project folder run in sequence.

Under Language in the sidebar, choose Light, Dark, or System (default). The neon skyline adapts immediately. AI Relay remembers your choice across launches.

## Build and launch

Install the Swift compiler and macOS SDK using Xcode or the Xcode Command Line Tools. From the repository root, run the following commands.

```sh
bash build.sh
open "AI Relay.app"
```

Select **English** in the sidebar. AI Relay remembers your preference. Switching languages leaves chat history, instructions and scheduled jobs unchanged.

Set up the services you plan to use. Sign in to the corresponding desktop app and CLI. This version expects the following paths.

| Service | Desktop app | CLI |
| --- | --- | --- |
| Codex | `/Applications/ChatGPT.app` | `/opt/homebrew/bin/codex` |
| Antigravity | `/Applications/Antigravity.app` | `~/.local/bin/agy` |

For Antigravity, complete the [sidecar setup](#antigravity-setup) before scheduling a desktop chat.

## Schedule a conversation

1. Click **Use existing chat**, choose the service and select a conversation. Check the project folder and recent messages.
2. Enable **Resume in desktop chat** to keep working in the original conversation. Codex keeps the original model. For Antigravity, select a model.
3. Enter a custom instruction or leave it blank for the default. Use **Preview instruction** to review what will be sent.
4. Choose a mode and confirm. Keep AI Relay and the desktop client running. Closing the AI Relay window keeps schedules active. Quitting the app stops scheduling.

| Mode | When the instruction is sent |
| --- | --- |
| **After reset** | As soon as quota is available. **Send when available** can send immediately if you already have quota. |
| **At a time** | At the selected time, after a quota check. If quota is exhausted, AI Relay waits for it to recover. |
| **Monitor** | Only if the running turn stops because it reaches a quota limit. A normal finish ends monitoring. A new instruction invalidates the reservation. |

## Antigravity setup

Open and configure Antigravity first. The installer reads its existing `~/.gemini/config/config.json`. From the repository root, build and enable the sidecar.

```sh
bash Sidecar/build.sh
python3 Sidecar/install.py
```

In Antigravity, check **Automations** for **AI Relay · 桌面原串續工**. After rebuilding, toggle the automation off and on if the old process is still running. Update the app and sidecar together.

The sidecar runs with your local user permissions. It watches `~/Library/Application Support/AIRelay/jobs.json`, checks the conversation ID, revision, project and idle state, and records a unique receipt for each delivery. The installer does not preauthorize workspaces or tools. Keep the schedule file private and prevent other programs from editing it.

Disable the automation to stop accepting new deliveries. Stop work already in progress from the original chat. See [Google’s sidecar documentation](https://antigravity.google/docs/sidecars/) for more details.

## Waiting to wake

When Codex has a matching queued message or Antigravity has accepted a request that has yet to start, AI Relay shows the elapsed time, attempt count and latest result. Every 30 seconds it tries to open the conversation without resending the instruction. This can switch the visible desktop window.

- **Codex** opens a ChatGPT conversation link using the original thread ID.
- **Antigravity** needs macOS Accessibility access to select the conversation. Use **Check wake access** and follow the prompt under **System Settings → Privacy & Security**. Keep the conversation list expanded. If multiple chats have the same title, AI Relay skips selection and explains why.

**Running on desktop** means AI Relay detected an active turn in the original chat. **Pause wake attempts** stops further attempts to open the chat. A queued instruction can still run.

## Database recovery

**Waiting for database** means a local SQLite database is temporarily unavailable, busy or locked, or an I/O error occurred. AI Relay retries every 30 seconds while the Mac is awake. Checks resume after sleep.

- Before sending, AI Relay checks quota, conversation revision and project path. Codex also checks the message queue.
- If the Antigravity sidecar confirms a database failure before it launched the delivery command, AI Relay waits 30 seconds and repeats the checks.
- Once delivery has started or its outcome is uncertain, AI Relay checks for receipt and progress without automatically resending. If you see **Needs attention**, inspect the original chat before retrying.

The Codex queue command starts in a local temporary directory and targets the original conversation by ID. If the command runs for more than 60 seconds, AI Relay requests termination and checks whether the chat received the message.

## Tests and local data

Run these checks from the repository root. The scheduler tests use temporary databases and simulated CLIs. They do not send messages to real conversations.

```sh
bash TestSchedule.sh
swiftc -module-cache-path /tmp/relay-swift-cache Engine.swift History.swift Quota.swift HistoryTests.swift -o /tmp/relayhistorytest
/tmp/relayhistorytest
```

Personal schedules and saved instructions live in `~/Library/Application Support/AIRelay/`, outside this repository. The source code is distributed under the [Apache License 2.0](LICENSE).
