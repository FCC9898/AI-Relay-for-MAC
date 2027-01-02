# AI Relay 1.14.0

**English** · [繁體中文](README.zh-TW.md) · [1.13.0 resource benchmark report (Traditional Chinese)](RESOURCE-1.13.0.md)

## Automatic follow-ups

In **Use existing chat**, select a Codex or Antigravity conversation, enable **Resume in desktop chat**, then **Automatic follow-ups**. Existing schedules keep their original behavior. Each new series has its own settings. The default is five sends including the first, with 30 seconds between a confirmed reply and the next quota check. Choose 1–999 runs or Unlimited and 1–86,400 seconds. Unlimited can consume future quota until a stop condition applies. Pause to prevent further runs. Messages already queued can still execute.

- **Only unfinished work** requires a final line of `RELAY_MORE`. Missing markers stop for review.
- **After each reply** also continues on an unmarked reply. A reported `RELAY_FAILED` counts toward the consecutive failure limit (1–10). An uncertain delivery never triggers an automatic resend.
- **Only after quota reset** waits for the same service following a confirmed quota failure. Other modes can also enable quota recovery. A quota failure counts as a run if the instruction was sent. The next quota check waits at least five minutes or the configured interval, whichever is longer.

Each instruction includes a unique ID and a request for a final status. `RELAY_DONE` and `RELAY_BLOCKED` stop the series. These markers depend on model responses. The optional repeated-reply check compares consecutive trimmed replies. A changed chat or project prevents another automatic send. The 30-second wake check navigates to an already queued message and never increments the run counter.

AI Relay is a macOS app for scheduling work in existing Codex and Antigravity conversations. You can give each chat its own resume instruction, choose when to run it, and track progress in one window. Tasks that share a project folder run in sequence.

Under Language in the sidebar, choose Light, Dark, or System (default). The neon skyline adapts immediately. AI Relay remembers your choice across launches.

## Build and launch

Install **AI Relay.app** and **AI Relay Wake.app** together in the same Applications folder. Grant Accessibility access to **AI Relay Wake** once and use **Check wake access** in AI Relay. The helper checks the pending job and delivery receipt before navigation. It never sends a chat message.

For normal updates, replace only AI Relay.app. `bash build.sh` creates the helper if missing and otherwise preserves it. After changes to the helper, run `bash BuildWake.sh` explicitly and install the new helper. macOS may request permission again if the helper changes. To sign builds with a configured code signing identity, set `RELAY_SIGN_IDENTITY` before building.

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

## Power mode and scheduling

Choose **Performance**, **Balanced** or **Saver** below Appearance. Performance requests zero timer tolerance. Balanced lets macOS coalesce timer events. Saver also permits sleep while waiting for quota, scheduled time, database recovery, a project or a thread lock. Checks resume after wake. A sleeping Mac cannot run the 30-second checks. Upgrades keep the old sleep preference by choosing Saver if sleep was enabled, otherwise Balanced.

A shared timer groups due jobs. Background monitoring reuses SQLite connections within one batch. Pausing or editing a job invalidates pending reads. Wake results arrive on helper exit with a 25-second timeout. Sidebar scans skip content groups to the right and can fall back to a full scan. The 30-second wake interval and delivery checks remain in place.

## Waiting to wake

### Antigravity sidebar recovery in 1.13.0

This update requires **AI Relay Wake 1.1.0**. If you already have an older helper, run `bash BuildWake.sh` before `bash build.sh`, install both apps together, and select **Check wake access**. Keep Antigravity open in one window with the Mac unlocked.

The helper can reopen the sidebar, expand the matching project, and select the original conversation. If the sidebar button has no effect, the helper checks that the sidebar is still closed before trying ⌘B. Each retry reuses the existing delivery ID.

On a Mac with both the sidebar and project collapsed, an isolated schedule using a simulated acceptance receipt reopened both and selected the target row. Two wake attempts 30 seconds apart added zero messages. The test covered desktop navigation and duplicate prevention. It did not test model execution after a live quota reset.

### Wake status and diagnostics

Open **Show local records** → `wake.log` to inspect Antigravity wake attempts. Each attempt records scan timing, sidebar matches, permission and window checks, shortcut dispatch and selection results. No prompts, titles or chat IDs are logged. The log resets after 512 KiB.

On a locked Mac, macOS can return the application itself in place of its window. In `wake.log`, `roles=AXApplication` with `repeats=1` and no buttons can indicate this condition. Unlock the Mac and leave Antigravity open. The next scheduled attempt scans again. A posted shortcut alone does not confirm selection or execution.

When Codex has a matching queued message or Antigravity has accepted a request that has yet to start, AI Relay shows the elapsed time, attempt count and latest result. Every 30 seconds it tries to open the conversation without resending the instruction. This can switch the visible desktop window.

- **Codex** opens a ChatGPT conversation link using the original thread ID.
- **Antigravity** needs macOS Accessibility access to select the conversation. Use **Check wake access** and follow the prompt under **System Settings → Privacy & Security**. AI Relay checks which controls actually occupy each row’s position before opening the sidebar or selecting a chat. If two complete scans of a single Antigravity window cannot confirm an open list, it can send ⌘B directly to Antigravity and check for the unique chat again. Keep the default shortcut enabled. Wake attempts never submit a message. If multiple chats have the same title, AI Relay skips selection and explains why.

AI Relay Wake 1.1.0 checks the sidebar control and aligned rows. When Accessibility returns a separate text element, the helper checks that the row stays in place across two scans. Expanding a project or selecting a conversation can bring Antigravity forward and briefly move the pointer. Moving the pointer away cancels that click. In `wake.log`, `pointer=posted` records a click attempt. Only conversation history confirms execution.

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

Run the following optional tests in an unlocked macOS desktop session. They open temporary test windows and simulate the shortcut without contacting Antigravity.

```sh
bash TestSidebar.sh
bash TestColumn.sh
```

Personal schedules and saved instructions live in `~/Library/Application Support/AIRelay/`, outside this repository. The source code is distributed under the [Apache License 2.0](LICENSE).
