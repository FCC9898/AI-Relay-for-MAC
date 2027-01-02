#!/bin/bash
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
# Replace paths only in the isolated test build. Never start a real CLI.
sed 's|^let storage = .*|let storage = URL(fileURLWithPath:CommandLine.arguments[1])|; /@main struct RelayApp/,$d' App.swift > "$work/App.swift"
sed 's/var root = home/var root = storage.path/' History.swift > "$work/History.swift"
sed 's|^let binaries = .*|let binaries = [storage.path+"/a",storage.path+"/b"]|' Engine.swift > "$work/Engine.swift"
sed 's/@main struct RelaySidecar/struct RelaySidecar/;s/^    static let base = .*/    static let base = storage/;s|^                task.executableURL = .*|                task.executableURL = storage.appendingPathComponent("b")|' Sidecar/Relay.swift > "$work/Relay.swift"
grep -q 'language_server' "$work/Relay.swift" && exit 1
cat > "$work/a" <<'EOF'
#!/bin/sh
if [ "$1" = queue ]; then
  [ "$2" = --thread ] && [ "$3" = "$(cat "${0%/*}/thread")" ] && [ "$4" = --message ] || exit 10
  case "$5" in desktop-custom*) ;; *) exit 10;; esac
  [ "$PWD" != "${0%/*}" ] || exit 11
  echo 1 >> "${0%/*}/delivered"
  echo "Queued message $3 for thread $3."
  echo "Warning: could not resume" >&2
  exit 0
fi
if [ "$1" = app-server ]; then
  read -r hello
  read -r ready
  read -r limits
  if [ -e "${0%/*}/available" ]; then percent=30; else percent=100; fi
  echo '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":10,"windowDurationMins":300},"secondary":{"usedPercent":'"$percent"',"windowDurationMins":10080,"resetsAt":2100000000}}}}'
  exit
fi
if [ -e "${0%/*}/available" ]; then
  if [ -e "${0%/*}/writer" ]; then echo 'Error: already has an active writer' >&2;exit 1;fi
  if [ -e "${0%/*}/slow" ]; then sleep 1;fi
  while [ "$1" != -o ]; do shift; done
  if [ "$3" != "" ] && [ "$3" = "$(cat "${0%/*}/thread" 2>/dev/null)" ]; then
    case "$4" in *reserved-command*) touch "${0%/*}/received";; *) exit 9;; esac
  fi
  echo RELAY_DONE > "$2"; exit
fi
echo 'usage limit reached' >&2
exit 1
EOF
cat > "$work/b" <<'EOF'
#!/bin/sh
if [ "$1" = usage ]; then
  echo '{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini","buckets":[{"window":"weekly","remaining_fraction":1}]}]}}}'
  exit
fi
if [ "$1" = agentapi ]; then
  [ "$2" = send-message ] && [ "$3" = --as-user ] && [ "$4" = --model=gemini-4-carbon-high ] && [ "$6" = "$(cat "${0%/*}/thread")" ] || exit 12
  case "$7" in 繼續工作*) ;; *) exit 12;; esac
  echo 1 >> "${0%/*}/agy-delivered"
fi
echo '{"status":"SUCCESS","response":"RELAY_DONE"}'
EOF
chmod +x "$work/a" "$work/b"
cat > "$work/Schedule.swift" <<'EOF'
import SwiftUI
import SQLite3
@main struct Schedule {
 @MainActor static func main() {
    defer {try? fm.removeItem(at:storage)}
    do {
        var legacy = Job(folder:storage.path,goal:"restore",status:"需要確認",last:"already has an active writer")
        legacy.codexID = UUID().uuidString
        try! JSONEncoder().encode(legacy).write(to:state)
        let migrated = Board()
        precondition(migrated.current?.j.status == "等待原串解鎖")
        migrated.current?.pause()
        migrated.remove(migrated.current!)
    }
    let board = Board(); let c = board.current!
    let previousLanguage = UserDefaults.standard.object(forKey:"englishUI")
    let snapshot = try! Data(contentsOf:queueFile)
    board.english = true
    precondition(RelayAppearance.allCases.map(\.title) == ["Light","Dark","System"])
    precondition(tr("等待喚醒") == "Waiting to wake" && tr("接管既有對話") == "Use existing chat")
    precondition(displayMessage("每週 剩餘 75%") == "Weekly remaining 75%")
    board.english = false
    precondition(RelayAppearance.allCases.map(\.title) == ["淺色","深色","跟隨系統"])
    precondition(tr("等待喚醒") == "等待喚醒")
    UserDefaults.standard.set(previousLanguage,forKey:"englishUI")
    let afterLanguage = try! Data(contentsOf:queueFile)
    precondition(snapshot == afterLanguage)
    print("PASS: bilingual UI leaves scheduled jobs untouched")
    precondition(c.owns && c.j.status == "待命")
    c.j.folder = storage.path
    c.j.goal = "mock"
    c.j.until = [Date().addingTimeInterval(0.8),Date().addingTimeInterval(1)]
    c.start()
    precondition(c.j.status == "等待額度")
    RunLoop.main.run(until:Date().addingTimeInterval(0.35))
    precondition(c.j.rounds == 0)
    c.pause()
    RunLoop.main.run(until:Date().addingTimeInterval(0.8))
    precondition(c.j.rounds == 0)
    c.j.until = [Date().addingTimeInterval(0.5),Date().addingTimeInterval(0.6)]
    c.start()
    RunLoop.main.run(until:Date().addingTimeInterval(2.5))
    precondition(c.j.status == "已完成" && c.j.rounds == 2 && c.activity == nil)
    c.j = Job(folder:storage.path,goal:"scheduled")
    c.j.plan = .timed
    c.j.scheduledDate = Date().addingTimeInterval(0.7)
    c.start()
    RunLoop.main.run(until:Date().addingTimeInterval(0.3))
    precondition(c.j.status == "等待排程" && c.j.rounds == 0)
    let beforeTheme = try! Data(contentsOf:queueFile)
    let previousTheme = UserDefaults.standard.object(forKey:RelayAppearance.key)
    let scheduled = c.j.scheduledDate
    for mode in RelayAppearance.allCases {
        board.appearance = mode
        precondition(RelayAppearance.saved == mode && c.j.scheduledDate == scheduled && c.j.status == "等待排程")
        precondition((try! Data(contentsOf:queueFile)) == beforeTheme)
    }
    UserDefaults.standard.set(previousTheme,forKey:RelayAppearance.key)
    RunLoop.main.run(until:Date().addingTimeInterval(1.0))
    precondition(c.j.status == "等待額度" && c.j.current == 0 && c.j.until[0].timeIntervalSince1970 == 2100000005)
    c.pause()
    fm.createFile(atPath:storage.appendingPathComponent("available").path,contents:nil)
    c.j.until[0] = Date()
    c.start()
    RunLoop.main.run(until:Date().addingTimeInterval(1.2))
    precondition(c.j.rounds == 1 && c.j.status == "已完成" && c.j.current == 0)
    c.j = Job(folder:storage.path,goal:"auto")
    c.j.plan = .automatic
    c.j.finish(Reply(body:"usage limit",ok:false,limited:true))
    precondition(c.j.current == 0)
    c.start()
    RunLoop.main.run(until:Date().addingTimeInterval(1))
    precondition(c.j.status == "已完成" && c.j.current == 0)
    func sql(_ file:String,_ command:String){
        var db:OpaquePointer?
        precondition(sqlite3_open(storage.appendingPathComponent(file).path,&db) == SQLITE_OK)
        defer {sqlite3_close(db)}
        precondition(sqlite3_exec(db,command,nil,nil,nil) == SQLITE_OK)
    }
    let id = UUID().uuidString
    let turns = ".codex/thread_history_1.sqlite"
    try! fm.createDirectory(at:storage.appendingPathComponent(".codex"),withIntermediateDirectories:true)
    sql(".codex/state_5.sqlite","CREATE TABLE threads(id,name,title,cwd,updated_at,archived,source); INSERT INTO threads VALUES ('\(id)','test','test','\(storage.path)',0,0,'vscode')")
    sql(turns,"CREATE TABLE thread_turns(thread_id,turn_id,status,error_json,rollout_ordinal); INSERT INTO thread_turns VALUES ('\(id)','a','inProgress','',1)")
    var j = Job(folder:storage.path,goal:"watch")
    j.plan = .reserved; j.watching = true; j.codexID = id
    j.origin = try! DesktopHistory().list(0).first!
    j.instruction = "reserved-command"
    try! id.write(to:storage.appendingPathComponent("thread"),atomically:true,encoding:.utf8)
    j.schedule(Date())
    c.j = try! JSONDecoder().decode(Job.self,from:JSONEncoder().encode(j))
    let secondID = UUID().uuidString
    sql(".codex/state_5.sqlite","INSERT INTO threads VALUES ('\(secondID)','other','other','\(storage.path)',0,0,'vscode')")
    sql(turns,"INSERT INTO thread_turns VALUES ('\(secondID)','b','inProgress','',1)")
    var parallel = j
    parallel.id = UUID().uuidString
    parallel.origin = try! DesktopHistory().list(0,id:secondID).first!
    parallel.codexID = secondID
    parallel.until[0] = .distantPast
    let otherMonitor = Controller(board,parallel)
    board.items.append(otherMonitor)
    c.j.until[0] = .distantPast
    c.arm()
    RunLoop.main.run(until:Date().addingTimeInterval(1))
    precondition(otherMonitor.j.until[0] > Date() && c.j.until[0] > Date())
    otherMonitor.pause()
    board.remove(otherMonitor)
    sql(".codex/state_5.sqlite","DELETE FROM threads WHERE id='\(secondID)'")
    sql(turns,"DELETE FROM thread_turns WHERE thread_id='\(secondID)'")
    print("PASS: simultaneous background checks share a scheduler")
    c.tick()
    precondition(c.j.status == "預約監看" && c.j.rounds == 0)
    sql(turns,"UPDATE thread_turns SET status='completed'")
    c.watch()
    precondition(c.j.status == "預約結束" && !c.j.active)
    c.j = j
    sql(turns,"UPDATE thread_turns SET turn_id='other',status='inProgress'")
    c.watch()
    precondition(c.j.status == "預約失效")
    c.j = j
    sql(turns,"UPDATE thread_turns SET turn_id='a',status='failed',error_json='usageLimitExceeded'")
    c.watch()
    RunLoop.main.run(until:Date().addingTimeInterval(1.5))
    precondition(c.j.status == "已完成" && c.j.rounds == 1 && c.j.current == 0)
    precondition(fm.fileExists(atPath:storage.appendingPathComponent("received").path))
    let writer = storage.appendingPathComponent("writer")
    fm.createFile(atPath:writer.path,contents:nil)
    c.start()
    RunLoop.main.run(until:Date().addingTimeInterval(1))
    precondition(c.j.status == "等待原串解鎖" && c.j.current == 0 && c.j.active && c.j.codexID == id)
    try! fm.removeItem(at:writer)
    c.j.until[0] = Date();c.tick()
    RunLoop.main.run(until:Date().addingTimeInterval(1))
    precondition(c.j.status == "已完成" && c.j.codexID == id)
    fm.createFile(atPath:storage.appendingPathComponent("slow").path,contents:nil)
    for dir in ["left","right","left/child"] {
        let path = storage.appendingPathComponent(dir)
        try! fm.createDirectory(at:path,withIntermediateDirectories:true)
        var job = Job(folder:path.path,goal:dir)
        job.instruction = dir;job.codexModel = "model-"+dir
        try! board.add(job)
        board.current!.tick()
    }
    precondition(board.items.count == 4 && board.items.filter{$0.runner != nil}.count == 2)
    let child = board.current!
    precondition(child.j.status == "等待專案")
    child.pause()
    RunLoop.main.run(until:Date().addingTimeInterval(1.6))
    precondition(board.items.filter{$0.j.status == "已完成"}.count == 3 && child.j.status == "已暫停")
    let saved = try! JSONDecoder().decode([Job].self,from:Data(contentsOf:queueFile))
    precondition(saved.count == 4 && saved[0].instruction == "left/child" && saved[1].codexModel == "model-right")
    sql(".codex/queue_1.sqlite","CREATE TABLE queued_items(thread_id,id)")
    sql(turns,"CREATE TABLE thread_items(thread_id,item_type,item_json,rollout_ordinal)")
    var original = c.j
    original.desktopMode = true
    original.instruction = "desktop-custom"
    original.status = "待命"
    original.last = ""
    original.plan = .automatic
    original.until[0] = Date()
    precondition(original.prompt == "desktop-custom")
    let queue = storage.appendingPathComponent(".codex/queue_1.sqlite")
    let offline = storage.appendingPathComponent("offline")
    try! fm.moveItem(at:queue,to:offline)
    c.j = original
    c.start()
    RunLoop.main.run(until:Date().addingTimeInterval(1.2))
    precondition(c.j.status == "等待資料庫恢復" && c.j.active && c.j.desktopSent == nil)
    precondition((28...30).contains(c.j.until[0].timeIntervalSinceNow))
    precondition(!fm.fileExists(atPath:storage.appendingPathComponent("delivered").path))
    try! fm.moveItem(at:offline,to:queue)
    c.j.until[0] = Date();c.tick()
    RunLoop.main.run(until:Date().addingTimeInterval(1.2))
    precondition(c.j.status == "已排入原串")
    try! fm.moveItem(at:queue,to:offline)
    c.inspectDesktop()
    precondition(c.j.status == "等待資料庫恢復" && c.j.desktopSent != nil)
    try! fm.moveItem(at:offline,to:queue)
    c.j.until[0] = Date();c.tick()
    precondition(c.j.status == "已排入原串")
    print("PASS: 30-second database retry before and after delivery")
    sql(".codex/queue_1.sqlite","INSERT INTO queued_items VALUES ('\(id)','\(id)')")
    c.inspectDesktop()
    precondition(DesktopWake.revealRank("Show Sidebar",expanded:nil,project:"Demo") == 0)
    precondition(DesktopWake.revealRank("Toggle Sidebar",expanded:nil,project:"Demo") == nil)
    precondition(DesktopWake.revealRank("展開對話列表",expanded:true,project:"Demo") == nil)
    precondition(DesktopWake.revealRank("Demo",expanded:false,project:"Demo") == 2)
    precondition(DesktopWake.revealRank("Demo",expanded:nil,project:"Demo") == nil)
    var graph = DesktopWake.Walk<Int>(limit:104)
    precondition(graph.enqueue(0,depth:0,row:nil))
    var order = [Int]()
    while let (node,depth,_) = graph.next() {
        order.append(node)
        if node < 100 {precondition(graph.enqueue(node+1,depth:depth+1,row:nil))}
        if node == 0 {precondition(graph.enqueue(101,depth:1,row:nil))}
        precondition(graph.enqueue(0,depth:depth+1,row:nil))
    }
    precondition(order.prefix(3).elementsEqual([0,1,101]) && order.count == 102 && graph.repeats == 102 && graph.maxDepth == 100)
    precondition(graph.enqueue(102,depth:1,row:nil) && graph.enqueue(103,depth:1,row:nil) && !graph.enqueue(104,depth:1,row:nil))
    print("PASS: cyclic AX graph, 100 levels, sidebar sibling visited first, bounded queue")
    let frame = CGRect(x:28,y:267,width:311,height:31)
    let viewport = CGRect(x:0,y:0,width:1000,height:700)
    func visibility(_ hits:[Bool?])->DesktopWake.Exposure {
        var samples = hits
        return DesktopWake.exposure(frame:frame,window:viewport,hidden:false){_ in samples.removeFirst()}
    }
    precondition(visibility([false,false]) == .hidden && visibility([false,true]) == .shown)
    precondition(visibility([nil,false]) == .unknown && visibility([true]) == .shown)
    precondition(DesktopWake.exposure(frame:frame,window:viewport,hidden:true){_ in fatalError()} == .hidden)
    precondition(DesktopWake.exposure(frame:frame.offsetBy(dx:-500,dy:0),window:viewport,hidden:false){_ in fatalError()} == .hidden)
    print("PASS: hidden, occluded, clipped, visible and uncertain sidebar hit tests")
    let observed = Dictionary(uniqueKeysWithValues:[267,374,407,440].map{(String($0),CGRect(x:28,y:$0,width:311,height:31))})
    precondition(DesktopWake.column(observed,window:viewport,header:true).count == 4)
    precondition(DesktopWake.column(observed,window:viewport,header:false).isEmpty)
    precondition(DesktopWake.column(observed.mapValues{_ in frame},window:viewport,header:true).isEmpty)
    precondition(DesktopWake.column(observed.mapValues{$0.offsetBy(dx:500,dy:0)},window:viewport,header:true).isEmpty)
    print("PASS: Electron container hits, collapsed marker, overlapping and content rows")
    let windowOrigin = CGPoint(x:-1500,y:42)
    func row(_ x:Int,_ y:Int,_ w:Int = 240)->Bool {
        DesktopWake.sidebarRow(window:windowOrigin,position:CGPoint(x:x-1500,y:y+42),size:CGSize(width:w,height:30))
    }
    precondition(row(12,180) && !row(15,11) && !row(320,190) && !row(5,90,24))
    print("PASS: distinguish chat row from active tab, header and compact icon on secondary screen")
    for flags in 0..<128 {
        let permitted = DesktopWake.canToggle(complete:flags & 1 == 0, windows:flags & 2 == 0 ? 1 : 2,
            hasChrome:flags & 4 == 0,blocked:flags & 8 != 0,visible:flags & 16 != 0,
            misses:flags & 32 == 0 ? 2 : 1,attempted:flags & 64 != 0)
        precondition(permitted == (flags == 0))
    }
    for n in 0...2 {precondition(!DesktopWake.listIsVisible(rows:n,uncertain:11-n,marker:true,hidden:0))}
    precondition(DesktopWake.listIsVisible(rows:11,uncertain:0,marker:true,hidden:0))
    print("PASS: uncertain 11-row snapshots do not imply expanded sidebar")
    // Replay the two observed 1.11.5 sequences. Never select based on
    // ambiguity alone. Require a new positive match after the toggle.
    for hits in [[0,0],[1,0],[2,1]] {
        var pass = 0, actions = [String]()
        let result = DesktopWake.recover(scan:{()->DesktopWake.Candidate<String> in
            pass += 1
            if pass > hits.count {return .chat("unique verified row")}
            let n = hits[pass-1]
            let shown = DesktopWake.listIsVisible(rows:n,uncertain:11-n,marker:true,hidden:0)
            return DesktopWake.canToggle(complete:true,windows:1,hasChrome:true,blocked:false,
                visible:shown,misses:pass,attempted:!actions.isEmpty) ? .reveal("cmd-b") : .missing
        },valid:{true},press:{actions.append($0);return true},wait:{_ in})
        precondition(actions == ["cmd-b","unique verified row"] && result.hasPrefix("已展開"))
    }
    print("PASS: replayed stale marker and 9–11 unknown rows, one toggle then verified selection")
    var sidebarSteps:[DesktopWake.Candidate<String>] = [.missing,.reveal("cmd-b"),.missing,.missing,.missing,.missing,.missing,.missing]
    var shortcuts = 0
    let noRow = DesktopWake.recover(scan:{sidebarSteps.removeFirst()},valid:{true},press:{item in
        precondition(item=="cmd-b");shortcuts+=1;return true
    },wait:{_ in})
    precondition(shortcuts == 1 && noRow.contains("30") && !noRow.contains("已展開"))
    print("PASS: 128 sidebar guard combinations and shortcut without visible chat never reports success")
    var scans:[DesktopWake.Candidate<String>] = [.missing,.reveal("sidebar"),.reveal("project"),.chat("old"),.chat("target")]
    var actions=[String]()
    let recovered = DesktopWake.recover(scan:{scans.removeFirst()},valid:{true},press:{item in
        actions.append(item);return item != "old"
    },wait:{_ in})
    precondition(actions == ["sidebar","project","old","target"] && recovered.hasPrefix("已展開"))
    var allowed = true
    _ = DesktopWake.recover(scan:{allowed=false;return .chat("busy")},valid:{allowed},press:{_ in fatalError()},wait:{_ in})
    _ = DesktopWake.recover(scan:{DesktopWake.Candidate<String>.ambiguous},valid:{true},press:{_ in fatalError()},wait:{_ in})
    var attempts = 0
    let reason = DesktopWake.recover(scan:{attempts+=1;return DesktopWake.Candidate<String>.missing},valid:{true},press:{_ in fatalError()},wait:{_ in})
    precondition(attempts == 8 && reason.contains("30"))
    print("PASS: collapsed sidebar and workspace, delayed list, stale element, busy and ambiguous guards, bounded retry")
    var opened=[Int]()
    c.wakeRequest = { t,_,done in
        precondition(t.id == id)
        opened.append(t.provider)
        done("mock wake")
    }
    func checkWake(_ provider:Int) {
        let n = opened.count
        precondition(c.j.status == "等待喚醒" && c.j.active && c.j.lastWake == nil)
        if ProcessInfo.processInfo.environment["REAL_TIMER"] == "1" {
            RunLoop.main.run(until:Date().addingTimeInterval(31))
        } else {
            c.j.desktopSent = Date().addingTimeInterval(-31)
            c.inspectDesktop()
        }
        precondition(opened.count == n+1 && opened.last == provider)
        c.j = try! JSONDecoder().decode(Job.self,from:JSONEncoder().encode(c.j))
        c.inspectDesktop()
        precondition(opened.count == n+1)
        c.j.lastWake = Date().addingTimeInterval(-31)
        c.inspectDesktop()
        precondition(opened.count == n+2 && c.j.wakeCount == 2)
    }
    checkWake(0)
    sql(".codex/queue_1.sqlite","DELETE FROM queued_items")
    sql(turns,"INSERT INTO thread_turns VALUES ('\(id)','desktop-turn','inProgress','',2)")
    sql(turns,#"INSERT INTO thread_items VALUES ('\#(id)','userMessage','{"content":[{"text":"desktop-custom"}]}',1)"#)
    c.inspectDesktop()
    precondition(c.j.status == "桌面執行中")
    c.j = try! JSONDecoder().decode(Job.self,from:JSONEncoder().encode(c.j))
    c.j.until[0] = Date()
    c.tick()
    sql(turns,"UPDATE thread_turns SET status='completed' WHERE turn_id='desktop-turn'")
    c.inspectDesktop()
    let count = try! String(contentsOf:storage.appendingPathComponent("delivered"),encoding:.utf8)
    precondition(c.j.status == "桌面回合結束" && count == "1\n")
    let ag = ".gemini/antigravity/conversation_summaries.db"
    let summary = storage.appendingPathComponent(ag)
    try! fm.createDirectory(at:summary.deletingLastPathComponent(),withIntermediateDirectories:true)
    try! fm.createDirectory(at:RelaySidecar.dir,withIntermediateDirectories:true)
    RelaySidecar.write(String(getpid()),"ready")
    sql(ag,"CREATE TABLE conversation_summaries(conversation_id,title,workspace_uris,last_modified_time,status,not_fully_idle,step_count,nesting_depth,last_user_input_step_index); INSERT INTO conversation_summaries VALUES ('\(id)','test','[\"\(storage.absoluteString)\"]','2026-12-26 15:06:45.738601+00:00','CASCADE_RUN_STATUS_IDLE',0,1866,0,1808)")
    var agJob = Job(folder:storage.path,goal:"test",first:1,current:1)
    agJob.origin = try! DesktopHistory().list(1).first!
    agJob.desktopMode = true
    agJob.plan = .automatic
    agJob.instruction = "繼續工作"
    agJob.model = "gemini-4-carbon-high"
    c.j = agJob
    c.start()
    RunLoop.main.run(until:Date().addingTimeInterval(1))
    precondition(c.j.status == "原串送出中")
    let token = c.j.deliveryID!
    try! fm.moveItem(at:summary,to:offline)
    RelaySidecar.scan()
    c.inspectDesktop()
    precondition(c.j.status == "等待資料庫恢復" && c.j.desktopSent == nil && c.j.rounds == 0)
    precondition((29...30).contains(c.j.until[1].timeIntervalSinceNow))
    let delivered = storage.appendingPathComponent("agy-delivered")
    precondition(!fm.fileExists(atPath:delivered.path))
    try! fm.moveItem(at:offline,to:summary)
    c.j.until[1] = Date();c.tick()
    RunLoop.main.run(until:Date().addingTimeInterval(1))
    precondition(c.j.deliveryID != token && c.j.rounds == 1)
    RelaySidecar.scan();RelaySidecar.scan()
    c.inspectDesktop()
    checkWake(1)
    RelaySidecar.scan()
    let sends = try! String(contentsOf:delivered,encoding:.utf8)
    precondition(sends == "1\n" && c.j.status == "等待喚醒")
    sql(turns,"ALTER TABLE thread_items ADD COLUMN turn_id TEXT")
    sql(ag,"CREATE TABLE conversations_fts(conversation_id,user_body,user_step_byte_offsets,agent_body,agent_step_byte_offsets,chunk_index)")
    let steps = ".gemini/antigravity/conversations/"+id+".db"
    try! fm.createDirectory(at:storage.appendingPathComponent(steps).deletingLastPathComponent(),withIntermediateDirectories:true)
    sql(steps,"CREATE TABLE steps(idx,step_type,step_payload)")
    for provider in 0...1 {
        var task = provider == 0 ? original : agJob
        task.origin = try! DesktopHistory().list(provider,id:id).first!
        task.rounds = 0
        task.until[provider] = Date()
        task.series = Series(limit:2,interval:2,base:task.desktopPrompt)
        c.j = task
        c.start()
        var messages = Set<String>()
        for n in 1...2 {
            RunLoop.main.run(until:Date().addingTimeInterval(n == 1 ? 1.1 : 3.0))
            precondition(c.j.rounds == n && c.j.desktopSent != nil, "missing run: "+c.j.status)
            let message = c.j.desktopPrompt
            precondition(messages.insert(message).inserted)
            if provider == 0 {
                let data = try! JSONSerialization.data(withJSONObject:["content":[["text":message]]])
                let body = String(decoding:data,as:UTF8.self)
                sql(turns,"INSERT INTO thread_turns VALUES ('\(id)','r\(n)','completed','',\(10+n))")
                sql(turns,"INSERT INTO thread_items VALUES ('\(id)','userMessage','\(body)',\(10+n*2),'r\(n)')")
                sql(turns,"INSERT INTO thread_items VALUES ('\(id)','agentMessage','{\"text\":\"step \(n)\\nRELAY_MORE\"}',\(11+n*2),'r\(n)')")
            } else {
                RelaySidecar.scan();RelaySidecar.scan()
                let k = 2000+n*2
                sql(ag,"UPDATE conversation_summaries SET last_user_input_step_index=\(k),step_count=\(k+2)")
                sql(ag,"INSERT INTO conversations_fts VALUES ('\(id)','\(message)','[[\(k),0]]','step \(n)\nRELAY_MORE','[[\(k+1),0]]',\(n))")
                sql(steps,"INSERT INTO steps VALUES (\(k+1),1,'')")
            }
            c.j = try! JSONDecoder().decode(Job.self,from:JSONEncoder().encode(c.j))
            c.inspectDesktop(sample:MonitorSample(c.j,DesktopHistory()))
            precondition(c.j.desktopSent == nil && c.j.status == (n == 1 ? "等待續工":"桌面回合結束"),c.j.status+" "+(c.j.reason ?? ""))
            c.inspectDesktop()
        }
        let file = provider == 0 ? storage.appendingPathComponent("delivered") : delivered
        let total = try! String(contentsOf:file,encoding:.utf8)
        precondition(total == "1\n1\n1\n")
        print("PASS: two distinct timed desktop deliveries, resume after decode, no duplicate",provider)
    }
    var cycle = c.j
    cycle.series = Series(unlimited:true)
    cycle.rounds = 24
    func respond(_ text:String,quota:Bool = false){
        cycle.desktopSent = Date()
        let t = cycle.origin!
        cycle.advance(t,reply:text,quota:quota,now:Date())
    }
    respond("progress\nRELAY_MORE")
    precondition(cycle.status == "等待續工")
    respond("progress\nRELAY_MORE")
    precondition(cycle.status == "需要確認")
    respond("no marker")
    precondition(cycle.status == "需要確認")
    cycle.series?.trigger = .each
    respond("next")
    precondition(cycle.status == "等待續工")
    respond("RELAY_DONE")
    precondition(cycle.status == "桌面回合結束")
    respond("RELAY_BLOCKED")
    precondition(cycle.status == "需要確認")
    cycle.series?.stopRepeat = false
    for _ in 1...3 {respond("RELAY_FAILED")}
    precondition(cycle.status == "需要確認")
    cycle.series?.trigger = .quota
    respond("",quota:true)
    precondition(cycle.status == "等待額度")
    respond("RELAY_MORE")
    precondition(cycle.status == "桌面回合結束")
    var changed = agJob
    changed.series = Series()
    changed.desktopSent = Date()
    changed.instruction = "different user input"
    changed.status = "已排入原串"
    c.j = changed
    c.inspectDesktop()
    precondition(c.j.status == "需要確認" && !c.j.active)
    print("PASS: changed user turn stops series")
    print("PASS: unlimited, quota, missing marker, repeat, done, blocked, failures")
    print("PASS: two wakes per provider, persistent 30s cooldown, no duplicate delivery")
    print("PASS: Antigravity sidecar preflight database retry, same UUID target, model, instruction and one delivery")
    print("PASS: custom desktop message, queue, original turn, restart, completion, no duplicate")
    print("PASS: legacy migration, writer lock and recovery, parallel projects, nested folder queue, separate settings and pause")
    print("PASS: active watch, restored reservation, completed turn, new turn, quota failure to same-thread recovery")
    print("PASS: timed wait, weekly quota, same-provider recovery, auto start")
    print("PASS: timer, cancellation, deferred retry, automatic switch, completion")
 }
}
EOF
swiftc -module-cache-path /tmp/relay-swift-cache "$work/App.swift" "$work/Engine.swift" Language.swift Appearance.swift Picker.swift Wake.swift WakeHelper.swift "$work/History.swift" Quota.swift "$work/Relay.swift" "$work/Schedule.swift" -o "$work/check"
"$work/check" "$work"
