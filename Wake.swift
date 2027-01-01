import AppKit
import ApplicationServices

// Navigation only. Never type content, submit a message or use the clipboard.
enum DesktopWake {
    static func request(_ t:DesktopThread,done:@escaping(String)->Void) {
        guard UUID(uuidString:t.id) != nil else {done("對話 ID 無效");return}
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        if t.provider == 0 {
            let app = URL(fileURLWithPath:"/Applications/ChatGPT.app")
            guard Bundle(url:app)?.bundleIdentifier == "com.openai.codex",
                  let link = URL(string:"codex://threads/"+t.id) else {done("找不到 ChatGPT 桌面版");return}
            NSWorkspace.shared.open([link],withApplicationAt:app,configuration:config) { _,err in
                done(err?.localizedDescription ?? "已請求開啟 Codex 原串，尚未確認執行")
            }
            return
        }
        let app = URL(fileURLWithPath:"/Applications/Antigravity.app")
        guard Bundle(url:app)?.bundleIdentifier == "com.google.antigravity" else {done("找不到 Antigravity");return}
        NSWorkspace.shared.openApplication(at:app,configuration:config) { running,err in
            guard let pid = running?.processIdentifier else {done(err?.localizedDescription ?? "無法開啟 Antigravity");return}
            recoveryQueue.async {
                let trace = WakeTrace()

                guard AXIsProcessTrusted() else {trace.add("permission=denied");trace.flush();done("請允許 AI Relay Wake 使用輔助使用功能");return}
                trace.add("permission=allowed")
                let result = select(pid,t,trace)
                trace.add("finished selected=\(result.contains("並選取") || result.hasPrefix("已選取"))")
                trace.flush();done(result)
            }
        }
    }
    private static let recoveryQueue = DispatchQueue(label:"relay.antigravity.wake",qos:.utility)
    enum Candidate<T> {
        case chat(T), reveal(T), missing, ambiguous
    }
    static func revealRank(_ label:String, expanded:Bool?, project:String) -> Int? {
        let name = label.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard expanded != true else {return nil}
        if ["show sidebar","open sidebar","expand sidebar","show side bar","顯示側邊欄","展開側邊欄","顯示側欄","展開側欄"].contains(name) {return 0}
        if ["show conversations","expand conversations","show chat history","show chats","expand chats","展開對話列表","顯示對話列表","顯示對話記錄"].contains(name) {return 1}
        guard expanded == false else {return nil}
        if ["sidebar","toggle sidebar","toggle side bar","側邊欄","切換側邊欄"].contains(name) {return 0}
        if ["chats","conversations","history","對話","對話記錄"].contains(name) {return 1}
        return !project.isEmpty && name == project.lowercased() ? 2 : nil
    }
    static func recover<T>(scan:()->Candidate<T>, valid:() throws -> Bool,
                           press:(T)->Bool, wait:(Double)->Void) -> String {
        var expanded = false
        for pass in 0..<8 {
            if pass > 0 {wait(pass == 1 ? 0.4 : 0.8)}
            do {
                guard try valid() else {return "原串忙碌、已變更或同名，略過選取"}
                let result = scan()
                switch result {
                case .ambiguous: return "找到多個相符項目，略過選取"
                case .missing: continue
                case .chat(let item), .reveal(let item):
                    guard try valid() else {return "原串忙碌、已變更或同名，略過選取"}
                    if case .chat = result {
                        if press(item) {return expanded ? "已展開列表並選取 Antigravity 原串，尚未確認執行" : "已選取 Antigravity 原串，尚未確認執行"}
                    } else if pass < 7 && press(item) {expanded = true}
                }
            } catch {return error.localizedDescription}
        }
        return "暫時無法定位原串，30 秒後重試，不重送指令"
    }
    // Antigravity has a toggle, not a one-way "show" shortcut. Never toggle on
    // an incomplete snapshot or when a different conversation row is visible.
    static func canToggle(complete:Bool, windows:Int, hasChrome:Bool, blocked:Bool,
                          visible:Bool, misses:Int, attempted:Bool)->Bool {
        complete && windows == 1 && hasChrome && !blocked && !visible && misses >= 2 && !attempted
    }

    static func listIsVisible(rows:Int, uncertain:Int, marker:Bool, hidden:Int)->Bool {
        // One incidental hit among many stale rows cannot establish visibility.
        if uncertain > 0 {return rows >= 3 || rows > uncertain}
        return rows > 0 || (marker && hidden == 0)
    }

    private static func openSidebar(_ pid:pid_t)->Bool {
        guard let running = NSRunningApplication(processIdentifier:pid),
              running.bundleIdentifier == "com.google.antigravity", !running.isTerminated,
              let down = CGEvent(keyboardEventSource:nil,virtualKey:11,keyDown:true),
              let up = CGEvent(keyboardEventSource:nil,virtualKey:11,keyDown:false) else {return false}
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }

    // Accessibility children form a graph. Keep the first (shortest) path
    // to each element and bound both the visited set and the pending queue.
    struct Walk<Node:Hashable> {
        private var seen = Set<Node>()
        private var queue = [(Node,Int,Node?)]()
        private var cursor = 0
        private(set) var repeats = 0, maxDepth = 0
        let limit:Int
        init(limit:Int = 4500) {self.limit = limit}
        mutating func enqueue(_ node:Node, depth:Int, row:Node?) -> Bool {
            if seen.contains(node) {repeats += 1;return true}
            guard queue.count < limit else {return false}
            seen.insert(node)
            queue.append((node,depth,row))
            maxDepth = max(depth,maxDepth)
            return true
        }
        mutating func next()->(Node,Int,Node?)? {
            guard cursor < queue.count else {return nil}
            defer {cursor += 1}
            return queue[cursor]
        }
    }

    // A title in the tab strip or a header is not evidence of an open sidebar.
    static func sidebarRow(window:CGPoint, position:CGPoint, size:CGSize)->Bool {
        let x = position.x-window.x, y = position.y-window.y
        return x >= 0 && x < 112 && y >= 56 && size.width >= 60 && size.width <= 540 &&
               size.height >= 12 && size.height <= 120
    }

    // Electron may retain a collapsed panel's entire accessibility subtree.
    // Test against this app's own window, even when another app is in front.
    enum Exposure { case shown, hidden, unknown }
    static func exposure(frame:CGRect, window:CGRect, hidden:Bool,
                         hit:(CGPoint)->Bool?) -> Exposure {
        guard !hidden, frame.width > 0, frame.height > 0,
              window.contains(CGPoint(x:frame.midX,y:frame.midY)) else {return .hidden}
        var misses = 0
        for fraction in [0.5,0.25] {
            let point = CGPoint(x:frame.minX+frame.width*fraction,y:frame.midY)
            guard window.contains(point),let inside = hit(point) else {continue}
            if inside {return .shown}
            misses += 1
        }
        return misses == 2 ? .hidden : .unknown
    }

    private static func hit(_ app:AXUIElement,_ target:AXUIElement,_ point:CGPoint)->Bool? {
        var hit:AXUIElement?
        guard AXUIElementCopyElementAtPosition(app,Float(point.x),Float(point.y),&hit) == .success,
              var node = hit else {return nil}
        for _ in 0..<64 {
            if CFEqual(node,target) {return true}
            var parent:CFTypeRef?
            guard AXUIElementCopyAttributeValue(node,kAXParentAttribute as CFString,&parent) == .success,
                  let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else {return nil}
            if CFEqual(parent,app) {return false}
            node = parent as! AXUIElement
        }
        return nil
    }

    // AX hit tests can resolve to Electron's container instead of its row.
    // Corroborate a whole column using distinct labels, spacing and the
    // independently hittable sidebar control. Never use raw title count alone.
    static func column(_ frames:[String:CGRect], window:CGRect, header:Bool) -> Set<String> {
        guard header, !window.isEmpty else {return []}
        let valid = frames.filter { _,r in
            window.contains(r) && sidebarRow(window:window.origin,position:r.origin,size:r.size)
        }
        var result = Set<String>()
        for (_,r) in valid {
            let aligned = valid.filter {_,other in
                abs(other.minX-r.minX) <= 4 && abs(other.width-r.width) <= 10 &&
                abs(other.height-r.height) <= 6
            }
            guard aligned.count >= 3 else {continue}
            let sorted = aligned.values.sorted{$0.minY < $1.minY}
            if zip(sorted,sorted.dropFirst()).allSatisfy({$0.maxY <= $1.minY+1}) {
                result.formUnion(aligned.keys)
            }
        }
        return result
    }

    // Electron may acknowledge AXPress on a group without changing its
    // disclosure state. Only target the verified project header, never content.
    private static func navigate(_ pid:pid_t,_ app:AXUIElement,_ node:AXUIElement,
                                 _ rect:CGRect,_ window:CGRect, project:Bool, title:String, trace:WakeTrace)->Bool {
        guard let process = NSRunningApplication(processIdentifier:pid),
              process.bundleIdentifier == "com.google.antigravity",
              sidebarRow(window:window.origin,position:rect.origin,size:rect.size),
              window.contains(rect), rect.height <= 60 else {return false}
        if !process.isActive {
            DispatchQueue.main.sync { _ = process.activate(options:[]) }
            for _ in 0..<15 where !process.isActive {Thread.sleep(forTimeInterval:0.05)}
            Thread.sleep(forTimeInterval:0.2)
        }
        let point = CGPoint(x:rect.minX+min(64,rect.width*0.45).rounded(),y:rect.midY.rounded())
        func ready()->Bool {
            var value:CFTypeRef?, owner:pid_t = 0, element:AXUIElement?
            var origin = CGPoint.zero, size = CGSize.zero
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  !CGEventSource.buttonState(.combinedSessionState,button:.left),
                  AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&element) == .success,
                  let element,AXUIElementGetPid(element,&owner) == .success,owner == pid,
                  AXUIElementCopyAttributeValue(node,"AXPosition" as CFString,&value) == .success,
                  let position = value,CFGetTypeID(position) == AXValueGetTypeID(),
                  AXValueGetValue(position as! AXValue,.cgPoint,&origin),origin == rect.origin,
                  AXUIElementCopyAttributeValue(node,"AXSize" as CFString,&value) == .success,
                  let dimensions = value,CFGetTypeID(dimensions) == AXValueGetTypeID(),
                  AXValueGetValue(dimensions as! AXValue,.cgSize,&size),size == rect.size else {return false}
            if project {
                return AXUIElementCopyAttributeValue(node,"AXExpanded" as CFString,&value) == .success &&
                    value as? Bool == false && hit(app,node,point) == true
            }
            if hit(app,node,point) == true {return true}
            guard AXUIElementCopyAttributeValue(element,"AXRole" as CFString,&value) == .success,
                  let role = value as? String else {return false}
            // Chromium exposes a separate text or button peer at the same
            // coordinates. Verify its label without logging conversation text.
            let exact = ["AXTitle","AXDescription","AXValue"].contains { key in
                AXUIElementCopyAttributeValue(element,key as CFString,&value) == .success &&
                    (value as? String)?.contains(title) == true
            }
            trace.add("pointerPeer=\(role) titleMatch=\(exact)")
            if ["AXGroup","AXWebArea","AXScrollArea"].contains(role) {return true}
            return exact && ["AXButton","AXRow","AXLink","AXStaticText","AXRadioButton"].contains(role)
        }
        guard ready(),let previous = CGEvent(source:nil)?.location,
              let move = CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:point,mouseButton:.left),
              let down = CGEvent(mouseEventSource:nil,mouseType:.leftMouseDown,mouseCursorPosition:point,mouseButton:.left),
              let up = CGEvent(mouseEventSource:nil,mouseType:.leftMouseUp,mouseCursorPosition:point,mouseButton:.left)
        else {trace.add("pointer=blocked");return false}
        move.post(tap:.cghidEventTap)
        Thread.sleep(forTimeInterval:0.16)
        defer {
            if CGEvent(source:nil)?.location == point {CGWarpMouseCursorPosition(previous)}
        }
        guard ready(), CGEvent(source:nil)?.location == point else {trace.add("pointer=changed");return false}
        for event in [down,up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState,value:1)
            event.post(tap:.cghidEventTap)
            Thread.sleep(forTimeInterval:0.065)
        }
        trace.add("pointer=posted project=\(project)")
        return true
    }

    private static func select(_ pid:pid_t,_ t:DesktopThread,_ trace:WakeTrace)->String {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.4)
        let project = (t.path as NSString).lastPathComponent
        let deadline = ProcessInfo.processInfo.systemUptime + 14
        var revealed = Set<Int>()
        var pending:Int?
        var titles = Set<String>()
        var misses = 0, attempted = false, verified = false
        var beforeToggle = 0, restored = false, afterToggle = 0
        var scrolled = false
        var projectAttempt:Int?, sidebarAttempt:Int?
        var priorLayout = [String:CGRect]()
        var selectionDispatched = false
        var layoutTarget:AXUIElement?
        var pass = 0
        var fullScan = false
        var actionable = [AXUIElement:(CGRect,CGRect)]()
        var lastFailure = "暫時無法定位原串，30 秒後重試，不重送指令"
        func scan()->Candidate<AXUIElement> {
            if selectionDispatched {return .missing}
            pending = nil
            layoutTarget = nil
            var layout = [String:CGRect](), candidates = Set<AXUIElement>()
            var forbidden = Set<AXUIElement>()
            var confirmed = 0, skipped = 0
            pass += 1
            let start = ProcessInfo.processInfo.systemUptime
            var raw = Set<String>(), rows = Set<String>(), positions = [String]()
            var windowOrigin:CGPoint?
            var bounds = CGRect.zero
            var hidden = 0, hiddenRows = 0, uncertain = 0
            var checked = [AXUIElement:Exposure]()
            actionable.removeAll()
            var failure = "none", panels = 0, menus = 0, windows = 0
            var sidebarMarker = false
            var geometry = [AXUIElement:(CGPoint,CGSize)]()
            func shown(_ node:AXUIElement)->Bool {
                if let value = checked[node] {return value == .shown}
                guard let (pt,sz) = geometry[node], !bounds.isEmpty else {uncertain += 1;return false}
                let frame = CGRect(origin:pt,size:sz)
                var flag:CFTypeRef?
                _ = AXUIElementCopyAttributeValue(node,"AXHidden" as CFString,&flag)
                if flag as? Bool == true {forbidden.insert(node)}
                let result = exposure(frame:frame,window:bounds,hidden:forbidden.contains(node)) {hit(app,node,$0)}
                checked[node] = result
                switch result {
                case .shown: actionable[node] = (frame,bounds);return true
                case .hidden: hidden += 1
                case .unknown: uncertain += 1
                }
                return false
            }
            var unresolved = [AXUIElement]()
            var matches=[AXUIElement](), controls=[Int:[AXUIElement]]()
            var count = 0, incomplete = false
            var walk = Walk<AXUIElement>()
            var roles = [String]()
            var visible = false, blocked = false, web = false, buttons = 0
            defer {
                let elapsed = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
                trace.add("scan=\(pass) ms=\(elapsed) windows=\(windows) nodes=\(count) skipped=\(skipped) repeats=\(walk.repeats) depth=\(walk.maxDepth) roles=\(roles.joined(separator:",")) failure=\(failure) blocked=\(blocked) panels=\(panels) menus=\(menus) web=\(web) buttons=\(buttons) titleHits=\(raw.count) sidebarRows=\(rows.count) hidden=\(hidden) hiddenRows=\(hiddenRows) uncertain=\(uncertain) confirmedColumn=\(confirmed) exact=\(candidates.count) marker=\(sidebarMarker) matches=\(matches.count) controls=\(controls.keys.sorted()) misses=\(misses) attempted=\(attempted) action=\(pending.map(String.init) ?? "none") offsets=\(positions)")
            }
            let limit = min(deadline,ProcessInfo.processInfo.systemUptime+3)
            let keys = ["AXRole","AXTitle","AXDescription","AXValue","AXHelp","AXExpanded","AXChildren","AXPosition","AXSize","AXModal"] as CFArray
            func visit(_ node:AXUIElement,_ depth:Int,_ row:AXUIElement?) {
                if incomplete {return}
                count += 1
                guard ProcessInfo.processInfo.systemUptime < limit else {failure = "timeout";incomplete=true;return}
                var values:CFArray?
                let code = AXUIElementCopyMultipleAttributeValues(node,keys,[],&values)
                guard code == .success,
                      let v = values as? [Any],v.count == 10,let role = v[0] as? String else {failure="ax-\(code.rawValue)";incomplete=true;return}
                if roles.count < 8 {roles.append(role)}
                if role == "AXWindow" && depth > 0 {return}
                if role == "AXMenu" {menus += 1;blocked = true;return}
                if role == "AXSheet" || role == "AXDialog" {panels += 1;blocked = true;return}
                if v[9] as? Bool == true {blocked = true}
                if role == "AXWindow" {windowOrigin = nil}
                if ["AXWindow","AXButton","AXLink","AXRow","AXRadioButton","AXDisclosureTriangle"].contains(role),
                   CFGetTypeID(v[7] as CFTypeRef) == AXValueGetTypeID(), CFGetTypeID(v[8] as CFTypeRef) == AXValueGetTypeID() {
                    var pt = CGPoint.zero, sz = CGSize.zero
                    if AXValueGetValue(v[7] as! AXValue,.cgPoint,&pt), AXValueGetValue(v[8] as! AXValue,.cgSize,&sz) {
                        if role == "AXWindow" {windowOrigin = pt;bounds = CGRect(origin:pt,size:sz)}
                        geometry[node] = (pt,sz)
                    }
                }
                // Ignore only fully right-hand content containers. Never
                // prune a window, toolbar, dialog, sidebar row or unknown frame.
                if !fullScan,web,windows == 1,row == nil,!bounds.isEmpty,
                   ["AXGroup","AXScrollArea","AXList"].contains(role),
                   CFGetTypeID(v[7] as CFTypeRef) == AXValueGetTypeID(),
                   CFGetTypeID(v[8] as CFTypeRef) == AXValueGetTypeID() {
                    var pt = CGPoint.zero,sz = CGSize.zero
                    if AXValueGetValue(v[7] as! AXValue,.cgPoint,&pt),
                       AXValueGetValue(v[8] as! AXValue,.cgSize,&sz),
                       pt.x >= bounds.minX+112,sz.width > 0,sz.height > 0,
                       bounds.contains(CGRect(origin:pt,size:sz)) {
                        skipped += 1
                        return
                    }
                }
                if role == "AXWebArea" {web = true}
                if role == "AXButton" {buttons += 1}
                if ["AXMenuBar","AXTextField","AXTextArea","AXDialog","AXSheet"].contains(role){return}
                let target = ["AXButton","AXRow","AXLink","AXRadioButton","AXDisclosureTriangle"].contains(role) ? node : row
                if let target {
                    let labels = v[1...3].compactMap{$0 as? String}
                    if let label = labels.first(where:titles.contains) {
                        raw.insert(label)
                        if let origin = windowOrigin,let (pt,sz) = geometry[target] {
                            if positions.count < 4 && [pt.x-origin.x,pt.y-origin.y,sz.width,sz.height].allSatisfy({abs($0)<1e7}) {positions.append("\(Int(pt.x-origin.x)),\(Int(pt.y-origin.y)),\(Int(sz.width)),\(Int(sz.height))")}
                            if sidebarRow(window:origin,position:pt,size:sz) {
                                if shown(target) {
                                    rows.insert(label)
                                    if label == t.title && !matches.contains(where:{CFEqual($0,target)}) {matches.append(target)}
                                } else if checked[target] == .hidden {hiddenRows += 1}
                                else if label == t.title && !unresolved.contains(where:{CFEqual($0,target)}) {unresolved.append(target)}
                                if !forbidden.contains(target) {
                                    layout[label] = CGRect(origin:pt,size:sz)
                                    if label == t.title {candidates.insert(target)}
                                }
                            }
                        } else {failure = "rowGeometry";incomplete = true}
                    }
                    if CFEqual(target,node) {
                        for label in labels + [v[4] as? String ?? ""] {
                            let name = label.lowercased()
                            if ["hide sidebar","collapse sidebar","隱藏側邊欄","收合側邊欄"].contains(name) ||
                               (name.contains("sidebar") && v[5] as? Bool == true) {sidebarMarker = sidebarMarker || shown(node)}
                            if let rank = revealRank(label,expanded:v[5] as? Bool,project:project),
                               (!revealed.contains(rank) || rank == 2 || rank == 0), shown(node), !(controls[rank] ?? []).contains(where:{CFEqual($0,node)}) {
                                controls[rank,default:[]].append(node)
                            }
                        }
                    }
                }
                for child in v[6] as? [AXUIElement] ?? [] {
                    guard walk.enqueue(child,depth:depth+1,row:target) else {failure="nodeLimit";incomplete=true;return}
                }
            }
            var windowList:CFTypeRef?
            guard AXUIElementCopyAttributeValue(app,kAXWindowsAttribute as CFString,&windowList) == .success else {failure="windowRead";misses=0;return .missing}
            let wins = windowList as? [AXUIElement] ?? []
            windows = wins.count
            for win in wins {
                windowOrigin = nil
                guard walk.enqueue(win,depth:0,row:nil) else {failure="nodeLimit";incomplete=true;break}
                while !incomplete,let (node,depth,row) = walk.next() {visit(node,depth,row)}
            }
            guard !incomplete,!blocked else {misses = 0;return .missing}
            if !web && buttons < 2 && pass == 1 {
                let code = AXUIElementSetAttributeValue(app,"AXManualAccessibility" as CFString,kCFBooleanTrue)
                trace.add("electronAccessibility=\(code.rawValue)")
                misses = 0
                return .missing
            }
            // A "Hide Sidebar" label can remain on the toolbar after collapse.
            // A positive hit on a row takes precedence over labels and frames.
            visible = listIsVisible(rows:rows.count,uncertain:uncertain,marker:sidebarMarker,hidden:hiddenRows)
            let aligned = column(layout,window:bounds,header:sidebarMarker && windows == 1 && web)
            confirmed = aligned.count
            let stable = aligned.filter{priorLayout[$0] == layout[$0]}
            priorLayout = layout.filter{aligned.contains($0.key)}
            if confirmed >= 3 {visible = true}
            if attempted {afterToggle += 1}
            if visible {sidebarAttempt = nil}
            if visible {misses = 0} else {misses += 1}
            if matches.count + unresolved.count > 1 {return .ambiguous}
            if matches.isEmpty && confirmed >= 3 && aligned.contains(t.title) {
                guard candidates.count == 1,let row = candidates.first else {return .ambiguous}
                guard stable.count >= 3,stable.contains(t.title) else {return .missing}
                layoutTarget = row
                if let frame = layout[t.title] {actionable[row] = (frame,bounds)}
                verified = attempted
                return .chat(row)
            }
            if !scrolled, let item = unresolved.first {
                pending = -3
                return .reveal(item)
            }
            if let chat = matches.first {
                verified = attempted
                return .chat(chat)
            }
            // If a probe closed an open pane, restore it exactly once after
            // two stable scans, then only try explicit controls.
            if attempted && !restored && !revealed.contains(0) && beforeToggle > 0 && raw.isEmpty && !sidebarMarker &&
                afterToggle >= 2 && wins.count == 1 && web && buttons >= 2 {
                pending = -2
                return .reveal(app)
            }
            if !attempted {beforeToggle = raw.count}
            // A closed sidebar exposes Show Sidebar. Give it priority over
            // Cmd-B. An expanded sidebar can still contain a collapsed project.
            if visible && sidebarMarker && confirmed >= 3 && wins.count == 1,
               let stage = projectAttempt, let group = controls[2],group.count == 1 {
                if pass-stage < 2 {return .missing}
                if !revealed.contains(3) {
                    pending = 3
                    return .reveal(group[0])
                }
            }
            if let rank = (visible ? [2,1] : [0]).first(where:{controls[$0] != nil && !revealed.contains($0)}),
               let options = controls[rank] {
                guard options.count == 1 else {return .ambiguous}
                pending = rank
                return .reveal(options[0])
            }

            // An acknowledged Show Sidebar press can be a no-op. Require the
            // same closed control and no rows two scans later before Cmd-B.
            if let stage = sidebarAttempt {
                guard pass-stage >= 2,controls[0]?.count == 1,raw.isEmpty,!sidebarMarker else {return .missing}
            }
            if canToggle(complete:!incomplete, windows:wins.count,hasChrome:web && buttons >= 2,
                         blocked:blocked,visible:visible,misses:misses,attempted:attempted) {
                pending = -1
                return .reveal(app)
            }
            if skipped > 0 {fullScan = true}
            if !attempted && !visible {lastFailure = "無法確認側欄狀態，30 秒後重試，不重送指令"}
            return .missing
        }
        let result = recover(scan:scan,valid:{
            #if WAKE_HELPER
            guard WakeAgent.live(CommandLine.arguments[2])?.id == t.id else {return false}
            #endif
            let threads = try DesktopHistory().list(1)
            titles = Set(threads.map(\.title).filter{!$0.isEmpty})
            let matches = threads.filter{$0.title == t.title}
            guard matches.count == 1,let live = matches.first else {trace.add("historyMatches=\(matches.count)");return false}
            if live.busy || live.turnKey != t.turnKey || live.id != t.id || live.path != t.path {trace.add("changed=true busy=\(live.busy)")}
            return !t.title.isEmpty && live.id == t.id && !live.busy && live.path == t.path && live.turnKey == t.turnKey
        },press:{node in
            if pending == -3 {
                scrolled = true
                let code = AXUIElementPerformAction(node,"AXScrollToVisible" as CFString)
                trace.add("scroll=target ax=\(code.rawValue)")
                return false
            }
            if pending == -2 {
                restored = true
                let sent = openSidebar(pid)
                trace.add("shortcut=restore posted=\(sent)")
                return sent
            }
            if pending == -1 {
                attempted = true
                lastFailure = "已嘗試展開側欄，尚未找到原串，30 秒後重試"
                let sent = openSidebar(pid)
                trace.add("shortcut=cmd-b posted=\(sent) target=Antigravity")
                return sent
            }
            if pending == nil && selectionDispatched {return false}
            if let row = layoutTarget, CFEqual(row,node) {
                selectionDispatched = true
                var hidden:CFTypeRef?, enabled:CFTypeRef?
                _ = AXUIElementCopyAttributeValue(row,"AXHidden" as CFString,&hidden)
                _ = AXUIElementCopyAttributeValue(row,kAXEnabledAttribute as CFString,&enabled)
                guard hidden as? Bool != true, enabled as? Bool != false else {return false}
                if let (frame,window) = actionable[row], navigate(pid,app,row,frame,window,project:false,title:t.title,trace:trace) {return true}
                #if WAKE_HELPER
                return false
                #else
                let status = AXUIElementPerformAction(row,kAXPressAction as CFString)
                trace.add("press=chat evidence=stableColumn ax=\(status.rawValue)")
                return status == .success
                #endif
            }
            guard let (frame,window) = actionable[node],
                  exposure(frame:frame,window:window,hidden:false,hit:{hit(app,node,$0)}) == .shown else {
                trace.add("press=skipped reason=visibilityChanged")
                return false
            }
            if pending == 3 {
                revealed.insert(3)
                let posted = navigate(pid,app,node,frame,window,project:true,title:project,trace:trace)
                trace.add("projectDisclosure=\(posted) rect=\(frame.offsetBy(dx:-window.minX,dy:-window.minY))")
                return posted
            }
            if pending == 0 {sidebarAttempt = pass}
            if pending == 2 {projectAttempt = pass}
            if let rank = pending {revealed.insert(rank)}
            if pending == nil {
                selectionDispatched = true
                if navigate(pid,app,node,frame,window,project:false,title:t.title,trace:trace) {return true}
            }
            let status = AXUIElementPerformAction(node,kAXPressAction as CFString)
            trace.add("press=\(pending == nil ? "chat" : "expand") rank=\(pending ?? -9) ax=\(status.rawValue) shortcutVerified=\(verified)")
            return status == .success
        },wait:Thread.sleep(forTimeInterval:))
        #if WAKE_HELPER
        if selectionDispatched && result.hasPrefix("已") {return "已嘗試選取原串，等待確認，不重送指令"}
        #endif
        if selectionDispatched && result.hasPrefix("暫時無法定位") {return "已嘗試選取原串，等待確認，不重送指令"}
        if verified && result.hasPrefix("已展開") {return "已使用 ⌘B 展開側欄，確認原串可見並選取，等待執行"}
        if result.hasPrefix("暫時無法定位") && !verified {return lastFailure}
        return result
    }
}

// Serialized by recoveryQueue. No titles, chat IDs, prompts or message bodies.
private final class WakeTrace {
    private var lines = [String]()
    private let tag = UUID().uuidString.prefix(8)
    func add(_ message:String) {
        lines.append(Date().ISO8601Format()+" "+tag+" "+message)
    }
    func flush() {
        let url = storage.appendingPathComponent("wake.log")
        let data = Data((lines.joined(separator:"\n")+"\n").utf8)
        do {
            if !fm.fileExists(atPath:url.path) || (try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0 > 512*1024 {
                try data.write(to:url,options:.atomic)
            } else {
                let handle = try FileHandle(forWritingTo:url)
                defer {try? handle.close()}
                try handle.seekToEnd()
                try handle.write(contentsOf:data)
            }
        } catch {NSLog("AI Relay wake log write failed (%ld)", (error as NSError).code)}
    }
}
