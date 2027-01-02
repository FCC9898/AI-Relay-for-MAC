import SwiftUI
import AppKit

let storage = fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("AIRelay")
let state = storage.appendingPathComponent("job.json")
let queueFile = storage.appendingPathComponent("jobs.json")

@MainActor final class Board:ObservableObject {
    @Published var items:[Controller] = []
    @Published var selected = ""
    @Published var error = ""
    enum Power:Int,CaseIterable {
        case performance, balanced, saver
        var label:String {tr(["效能","平衡","節能"][rawValue])}
        static var saved:Power {
            let d = UserDefaults.standard
            if let n = d.object(forKey:"relayPower") as? Int, let setting = Power(rawValue:n) {return setting}
            return d.bool(forKey:"allowSleep") ? .saver : .balanced
        }
    }
    @Published var power = Power.saved {
        didSet {
            UserDefaults.standard.set(power.rawValue,forKey:"relayPower")
            UserDefaults.standard.set(power == .saver,forKey:"allowSleep")
            for c in items {c.updateActivity()}
            timer?.invalidate()
            schedule()
        }
    }
    private var timer:Timer?
    private var dispatching = false
    private static let reads = DispatchQueue(label:"relay.monitor",qos:.utility)
    func schedule(){
        guard !dispatching else {return}
        guard owns,let date = items.compactMap({$0.deadline}).min() else {
            timer?.invalidate();timer = nil
            return
        }
        if let timer,timer.isValid,timer.fireDate <= date {return}
        timer?.invalidate()
        let delay = max(0.25,date.timeIntervalSinceNow)
        let next = Timer(timeInterval:delay,repeats:false){[weak self] _ in
            Task { @MainActor in self?.fireDue() }
        }
        next.tolerance = power == .performance ? 0 : min(2,delay*0.01)
        timer = next
        RunLoop.main.add(next,forMode:.common)
    }
    private func fireDue(){
        dispatching = true
        let now = Date()
        var requests = [(String,UUID,Job)]()
        for c in items {
            guard let date = c.deadline,date <= now else {continue}
            if c.j.origin != nil && (c.j.desktopSent != nil || c.j.watching == true) {
                let key = UUID()
                c.readToken = key
                requests.append((c.j.id,key,c.j))
            } else {c.tick()}
        }
        dispatching = false
        schedule()
        guard !requests.isEmpty else {return}
        Self.reads.async { [weak self,requests] in
            let history = DesktopHistory(batch:HistoryBatch())
            for (id,key,job) in requests {
                let sample = MonitorSample(job,history)
                DispatchQueue.main.async { [weak self] in
                    guard let self,let c = self.items.first(where:{$0.j.id == id}),c.readToken == key else {return}
                    c.readToken = nil
                    defer {self.schedule()}
                    guard self.owns,let due = c.deadline,due <= Date() else {return}
                    if job.desktopSent != nil {c.inspectDesktop(sample:sample)}
                    else {c.watch(sample:sample)}
                }
            }
        }
    }
    var current:Controller? {items.first{$0.j.id == selected} ?? items.first}
    private var lock:Int32 = -1
    @Published var appearance = RelayAppearance.saved {
        didSet {
            UserDefaults.standard.set(appearance.rawValue,forKey:RelayAppearance.key)
            NSApp?.appearance = appearance.native
        }
    }
    @Published var english = UIStrings.english {
        didSet {
            UserDefaults.standard.set(english,forKey:"englishUI")
            (NSApp?.delegate as? Delegate)?.updateMenu()
        }
    }
    var owns = false
    init(){
        do {
            try fm.createDirectory(at:storage,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            lock = open(storage.appendingPathComponent("lock").path,O_CREAT|O_RDWR,0o600)
            guard lock >= 0 && flock(lock,LOCK_EX|LOCK_NB) == 0 else {error = "已有另一個 AI Relay 正在執行，或無法鎖定設定檔。";return}
            let legacy = !fm.fileExists(atPath:queueFile.path)
            var jobs:[Job] = []
            if !legacy {jobs = try JSONDecoder().decode([Job].self,from:Data(contentsOf:queueFile))}
            else if fm.fileExists(atPath:state.path) {jobs = [try JSONDecoder().decode(Job.self,from:Data(contentsOf:state))]}
            if jobs.isEmpty {jobs = [Job()]}
            for var job in jobs {
                if job.status == "執行中" {
                    job.status = "需要確認";job.reason = "前次執行意外中斷，請確認舊程序已停止再繼續。"
                    job.record(job.reason!)
                } else if job.status == "需要確認", job.reason == "unable to open database file",
                          job.desktopMode == true, job.current == 0, job.rounds == 0,
                          job.desktopSent == nil, job.origin?.quota == true, job.codexID == job.origin?.id,
                          job.plan == .automatic {
                    // v1.8 stopped during preflight, before the first delivery.
                    job.waitForDatabase("上次讀取 Codex 資料庫失敗")
                } else if legacy && job.status == "需要確認" && job.writerConflict && job.current == 0 && job.codexID != nil {
                    job.waitForWriter(Date(),initial:true)
                }
                items.append(Controller(self,job))
            }
            selected = items[0].j.id
            owns = true
            try persist()
            for c in items {c.updateActivity()}
            timer?.invalidate()
            schedule()
        } catch {owns = false;self.error = "無法載入排程："+error.localizedDescription}
    }
    deinit {if lock >= 0 {close(lock)}}
    func persist() throws {
        guard owns else {throw HistoryError("排程檔無法寫入")}
        try JSONEncoder().encode(items.map{$0.j}).write(to:queueFile,options:.atomic)
    }
    func existing(_ t:DesktopThread)->Controller? {
        items.first{$0.j.origin?.instructionKey == t.instructionKey || (t.provider == 0 && $0.j.codexID == t.id)}
    }
    func conflict(_ target:Controller)->Bool {
        func resolved(_ path:String)->String {
            let url = URL(fileURLWithPath:path).standardizedFileURL.resolvingSymlinksInPath()
            return url.path.lowercased().precomposedStringWithCanonicalMapping + "/"
        }
        let path = resolved(target.j.folder)
        return items.contains { other in
            guard other !== target, other.runner != nil || other.j.status == "執行中" || other.j.desktopSent != nil && other.j.active else {return false}
            let p = resolved(other.j.folder)
            return path.hasPrefix(p) || p.hasPrefix(path)
        }
    }
    func add(_ job:Job) throws {
        guard owns else {throw HistoryError("排程檔無法寫入")}
        if let t = job.origin,let prior = existing(t) {
            guard !prior.j.active && prior.runner == nil else {throw HistoryError("此對話已有執行中的排程，請先在主畫面暫停。")}
            items.removeAll{$0 === prior}
        }
        items.removeAll{$0.j.origin == nil && $0.j.goal.isEmpty && $0.j.folder.isEmpty && !$0.j.active}
        let c = Controller(self,job)
        items.insert(c,at:0);selected = job.id
        c.start()
    }
    func draft(){
        if let draft = items.first(where:{$0.j.origin == nil && $0.j.status == "待命" && $0.j.goal.isEmpty}) {
            selected = draft.j.id;return
        }
        let c = Controller(self,Job())
        items.insert(c,at:0);selected = c.j.id;c.save()
    }
    func remove(_ c:Controller){
        guard !c.j.active,c.runner == nil else {return}
        items.removeAll{$0 === c}
        if items.isEmpty {draft()} else {selected = items[0].j.id;items[0].save()}
    }
    func shutdown(){
        for c in items where c.runner != nil && c.j.desktopSent == nil {c.pause()}
        if owns {try? persist()}
    }
}

// Immutable, single-poll results. A pause or edit invalidates the read token.
struct MonitorSample {
    let live:Result<DesktopThread,Error>
    var quota:Result<Bool,Error>?
    var context:Result<String,Error>?
    var received:Result<Bool,Error>?
    var queue:Result<[String],Error>?
    var replied:Result<Bool,Error>?
    var answer:Result<String,Error>?
    init(_ job:Job,_ h:DesktopHistory){
        guard let source = job.origin else {live = .failure(HistoryError("找不到原對話，請重新選取。"));return}
        live = Result {try h.current(source)}
        guard case let .success(t) = live else {return}
        if job.series != nil,job.desktopSent != nil,!t.busy,t.turnKey != source.turnKey {
            answer = Result {try h.finalReply(t)}
        }
        if job.desktopSent == nil {
            guard !t.busy,t.turnKey == source.turnKey,t.path == source.path else {return}
            quota = Result {try h.quotaStopped(t)}
            if t.provider == 1,case .success(true) = quota {context = Result {try h.context(t)}}
        } else if source.provider == 0 {
            received = Result {try h.received(source.id,message:job.desktopPrompt)}
            if t.turnKey == source.turnKey || (try? received?.get()) != true {
                queue = Result {try h.queueIDs(source.id)}
            }
        } else if t.turnKey != source.turnKey {
            received = Result {try h.agyReceived(t,message:job.desktopPrompt)}
            if !t.busy,case .success(true) = received {
                quota = Result {try h.quotaStopped(t)}
                if case .success(false) = quota {replied = Result {try h.agyReplied(t)}}
            }
        }
    }
}

@MainActor final class Controller:ObservableObject {
    @Published var j = Job() {didSet {if readToken != nil {arm()}}}
    @Published var error = ""
    fileprivate var readToken:UUID?
    private var probe:UUID?
    weak var board:Board?
    var owns:Bool {board?.owns == true}
    var allowSleep:Bool {board?.power == .saver}
    init(_ board:Board,_ job:Job){self.board = board;self.j = job}
    func updateActivity(){
        let awake = j.active && !(allowSleep && ["等待資料庫恢復","等待額度","等待排程","等待原串解鎖","等待專案"].contains(j.status))
        if awake && activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.idleSystemSleepDisabled],reason:"AI Relay 自動接力")
        } else if !awake, let a = activity {
            ProcessInfo.processInfo.endActivity(a); activity = nil
        }
    }
    fileprivate var deadline:Date? {
        guard owns,readToken == nil,probe == nil,runner == nil,j.active,j.status != "執行中" else {return nil}
        return j.until[j.current]
    }
    func arm(){
        readToken = nil
        board?.schedule()
    }
    @Published var stopping = false
    var runner:Runner?
    var activity:NSObjectProtocol?
    @discardableResult func save()->Bool {
        guard owns else { return false }
        do {
            try board?.persist()
            error = ""
            updateActivity()
            arm()
            return true
        } catch {
            self.error = error.localizedDescription; j.status = "需要確認"
            updateActivity();arm();return false
        }
    }
    func start(){
        guard owns && runner == nil else {return}
        if j.desktopSent != nil {
            j.status = "已排入原串";j.until[j.current] = Date();save();return
        }
        if j.rounds == 0 { j.current = j.first }
        if j.series == nil && j.rounds >= 20 { j.rounds = 0 }
        j.reason = nil
        j.schedule(Date()); j.record(j.plan?.rawValue ?? "已啟用自動接力")
        save()
    }
    func pause(){
        probe = nil
        j.status = "已暫停"; j.record("手動暫停"); save()
        if let p = runner?.process, p.isRunning { stopping = true; p.terminate() }
    }
    private func retryDatabase(_ error:DatabaseUnavailable) {
        j.waitForDatabase(error.message)
        save()
    }
    // Only the reserved turn can trigger a handoff. A new instruction, normal
    // finish, cancellation or unrelated error must not start another agent.
    func watch(_ history:DesktopHistory = DesktopHistory(), sample:MonitorSample? = nil){
        guard let source = j.origin, j.watching == true, j.active else {return}
        do {
            let live = try sample?.live.get() ?? history.current(source)
            let recovering = j.status == "等待資料庫恢復"
            if recovering {j.reason = nil; j.status = "預約監看"}
            guard let key = source.turnKey, live.turnKey == key, live.path == source.path else {
                j.watching = false; j.status = "預約失效"
                j.record("原對話已有新指令或更換專案，未接管。請重新預約。");save();return
            }
            if live.busy {
                j.watchErrors = nil
                j.until[j.current] = Date().addingTimeInterval(30)
                if recovering {save()} else {arm()}
                return
            }
            guard try sample?.quota?.get() ?? history.quotaStopped(live) else {
                j.watching = false; j.status = "預約結束"
                j.record("原工作已停止，未偵測到額度錯誤，不再執行。");save();return
            }
            if live.provider == 1 {j.goal = try sample?.context?.get() ?? history.context(live)}
            j.origin = live; j.watching = false; j.watchErrors = nil
            j.record("原對話因額度受限而停止，開始確認恢復時間。")
            j.schedule(Date())
            save()
        } catch let e as DatabaseUnavailable {retryDatabase(e);return}
        catch {
            let count = (j.watchErrors ?? 0)+1
            j.watchErrors = count
            if count >= 5 {j.status = "需要確認";j.reason = error.localizedDescription}
            j.until[j.current] = Date().addingTimeInterval(60)
            j.record("監看暫時無法讀取："+error.localizedDescription)
            save()
        }
    }
    var wakeRequest: (DesktopThread,String?,@escaping(String)->Void)->Void = { source,delivery,done in
        if source.provider == 0 {DesktopWake.request(source,done:done)}
        else if let delivery {WakeClient.run(delivery,done:done)}
        else {done("對話 ID 無效")}
    }
    private func waiting(_ source:DesktopThread,_ sent:Date,_ now:Date) {
        let previous = j.status
        j.status = "等待喚醒"
        if previous != j.status {
            j.reason = source.provider == 0 ? (j.last.contains("could not resume") ? "Codex 已排隊，CLI 無法直接恢復桌面回合" : "Codex 仍在排隊，尚未開始執行") : "Antigravity 已受理，原串尚未開始執行"
            j.record(j.reason!)
        }
        let next = (j.lastWake ?? sent).addingTimeInterval(30)
        j.until[j.current] = min(next,now.addingTimeInterval(5))
        guard now >= next else {
            if previous != j.status {save()} else {arm()}
            return
        }
        j.lastWake = now
        j.wakeCount = (j.wakeCount ?? 0)+1
        j.until[j.current] = now.addingTimeInterval(5)
        j.record("第 "+String(j.wakeCount!)+" 次喚醒原串，未重送訊息")
        guard save() else {return}
        wakeRequest(source,j.deliveryID) { [weak self] result in
            DispatchQueue.main.async {
                guard let self,self.j.desktopSent == sent,self.j.lastWake == now,self.j.status == "等待喚醒" else {return}
                self.j.reason = result
                self.j.record(result)
                self.save()
            }
        }
    }
    func inspectAntigravity(_ history:DesktopHistory,source:DesktopThread,sent:Date,sample:MonitorSample? = nil) {
        let now = Date(), age = Date().timeIntervalSince(sent), previous = j.status
        let remote = storage.appendingPathComponent("Antigravity")
        let receipt = j.deliveryID.flatMap{try? String(contentsOf:remote.appendingPathComponent($0),encoding:.utf8)}
        // Only a definitive pre-send failure permits a new delivery ID.
        if let receipt, receipt.hasPrefix("preflight-db ") {
            j.desktopSent = nil
            j.deliveryID = nil
            j.rounds = max(0,j.rounds-1)
            j.waitForDatabase(String(receipt.dropFirst("preflight-db ".count)))
            save()
            return
        }
        do {
            let live = try sample?.live.get() ?? history.current(source)
            let matched = try live.turnKey != source.turnKey && (sample?.received?.get() ?? history.agyReceived(live,message:j.desktopPrompt))
            if j.series != nil && (live.path != source.path || (live.turnKey != source.turnKey && !matched)) {
                j.endSeries("原串已變更，停止連續續工",review:true);save();return
            }
            if live.turnKey != source.turnKey,matched {
                if live.busy {
                    j.status = "桌面執行中";j.reason = "已確認原串收到訊息。請在 Antigravity 查看進度。"
                } else if try sample?.quota?.get() ?? history.quotaStopped(live) {
                    if j.series != nil {j.advance(live,reply:"",quota:true,now:now);save();return}
                    j.origin = live;j.desktopSent = nil;j.status = "等待額度"
                    j.until[1] = now.addingTimeInterval(300);j.reason = "原串額度耗盡，稍後重新查詢。"
                } else if try sample?.replied?.get() ?? history.agyReplied(live) {
                    if j.series != nil {
                        let answer = try sample?.answer?.get() ?? history.finalReply(live)
                        j.advance(live,reply:answer,quota:false,now:now);save();return
                    }
                    j.origin = live;j.desktopSent = nil;j.status = "桌面回合結束"
                    j.reason = "已確認 Antigravity 原對話出現新回覆。"
                } else if age > 90 {
                    j.status = "需要確認";j.reason = "原串收到訊息但尚未確認回覆，請查看 Antigravity。"
                }
            } else if let receipt,receipt.hasPrefix("error ") {
                j.status = "需要確認";j.reason = String(receipt.dropFirst(6));j.last = receipt
            } else if receipt == "accepted",live.turnKey == source.turnKey,live.path == source.path,!live.busy {
                waiting(live,sent,now);return
            } else if age > 90 {
                j.status = "需要確認";j.reason = "原串尚未確認收件。請查看 Antigravity 自動化及原串，系統不會重送。"
            } else if receipt == "accepted" {
                j.status = "已排入原串";j.reason = "Antigravity 已受理，等待原串更新。"
            }
        } catch let e as DatabaseUnavailable {retryDatabase(e);return}
        catch {
            j.reason = "等待 Antigravity 同步："+error.localizedDescription
            if age > 120 {j.status = "需要確認"}
        }
        if j.desktopSent != nil {j.until[1] = now.addingTimeInterval(age < 60 ? 3 : 20)}
        if previous != j.status {j.record(j.status);save()} else {arm()}
    }
    func inspectDesktop(_ history:DesktopHistory = DesktopHistory(), sample:MonitorSample? = nil){
        guard let source = j.origin,let sent = j.desktopSent else {return}
        let now = Date()
        if source.provider == 1 {inspectAntigravity(history,source:source,sent:sent,sample:sample);return}
        let previous = j.status
        do {
            let live = try sample?.live.get() ?? history.current(source)
            let received = try sample?.received?.get() ?? history.received(source.id,message:j.desktopPrompt)
            if j.series != nil && (live.path != source.path || (live.turnKey != source.turnKey && !received)) {
                j.endSeries("原串已變更，停止連續續工",review:true);save();return
            }
            if live.turnKey != source.turnKey && received {
                if live.busy {
                    j.status = "桌面執行中"
                    j.reason = "已在原對話確認指令。請在 ChatGPT 查看進度或停止工作。"
                } else {
                    if j.series != nil && (live.quota || live.revision.hasSuffix("completed")) {
                        let answer = live.quota ? "" : try sample?.answer?.get() ?? history.finalReply(live)
                        j.advance(live,reply:answer,quota:live.quota,now:now);save();return
                    }
                    j.desktopSent = nil
                    j.origin = live
                    if live.quota {
                        j.status = "等待額度";j.reason = "桌面原串再度遇到額度限制。"
                        j.until[0] = now.addingTimeInterval(300)
                    } else if live.revision.hasSuffix("completed") {
                        j.status = "桌面回合結束";j.reason = "原串已回覆，請在 ChatGPT 查看結果。"
                    } else {
                        j.status = "需要確認";j.reason = "桌面回合中斷或失敗，請查看原對話。"
                    }
                }
            } else {
                let ids = try sample?.queue?.get() ?? history.queueIDs(source.id)
                if !ids.isEmpty {
                    let receipt = "Queued message "+ids[0]+" for thread "+source.id
                    guard ids.count == 1,UUID(uuidString:ids[0]) != nil,j.last.localizedCaseInsensitiveContains(receipt),
                          live.path == source.path,live.turnKey == source.turnKey,!live.busy else {
                        j.status = "需要確認";j.reason = "原串狀態或佇列編號不符，停止喚醒，未重送。";save();return
                    }
                    waiting(live,sent,now);return
                }
                if now.timeIntervalSince(sent) > 90 {
                    j.status = "需要確認"
                    j.reason = "找不到對應的桌面回合，請檢查原串。為避免重複送出，已停止重送。"
                } else {
                    j.status = "已排入原串";j.reason = "正在核對原串是否收到續工指令。"
                }
            }
        } catch let e as DatabaseUnavailable {retryDatabase(e);return}
        catch {
            j.reason = "無法讀取桌面回合，將重新檢查，不會重送。"+error.localizedDescription
        }
        if j.desktopSent != nil {j.until[0] = now.addingTimeInterval(now.timeIntervalSince(sent)<60 ? 5 : 30)}
        if previous != j.status {j.record(j.status);save()} else {arm()}
    }
    func tick(){
        guard owns,runner == nil,probe == nil,j.active else {return}
        guard j.until[j.current] <= Date() else {arm();return}
        if j.desktopSent != nil {inspectDesktop();return}
        if j.watching == true {watch();return}
        if j.plan == nil {launch();return}
        let key = UUID(), provider = j.current, model = j.model ?? ""
        probe = key
        if j.status == "等待資料庫恢復" {j.reason = nil}
        j.status = "查詢額度"
        updateActivity()
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let quota = Quota.read(provider,model:model)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.probe == key else {return}
                self.probe = nil
                guard self.j.active else {return}
                self.j.usageSummary = quota?.summary ?? "暫時無法查詢額度，請確認 CLI 登入與網路。"
                if quota?.ready == true {
                    self.j.scheduledDate = nil
                    self.j.record("已確認 "+names[provider]+" 額度可用")
                    self.launch()
                } else {
                    let now = Date()
                    let reset = quota?.reset.flatMap{$0 > now ? $0.addingTimeInterval(5) : nil}
                    self.j.until[provider] = reset ?? now.addingTimeInterval(300)
                    self.j.status = "等待額度"
                    self.j.record((quota == nil ? "查詢失敗" : "額度不足")+"，"+self.j.until[provider].formatted()+" 再查")
                    self.save()
                }
            }
        }
    }
    func retry(_ fork:Bool){
        guard runner == nil, !j.active || j.status == "等待原串解鎖" else {return}
        probe = nil
        j.forkNext = fork
        j.until[j.current] = Date()
        start()
    }
    private func launch(){
        if j.series != nil && (j.desktopMode != true || j.origin?.provider != j.current || j.plan == nil) {
            j.endSeries("原串已變更，停止連續續工",review:true);save();return
        }
        if j.atLimit {j.endSeries("已達續工次數上限");save();return}
        if board?.conflict(self) == true {
            j.status = "等待專案";j.reason = "另一個任務正在寫入相同或重疊的資料夾，15 秒後重試。"
            j.until[j.current] = Date().addingTimeInterval(15);save();return
        }
        j.reason = nil
        if let source = j.origin {
            do {
                let latest = try DesktopHistory().latest(source)
                guard latest.revision == source.revision && latest.path == source.path && (j.series == nil || latest.turnKey == source.turnKey) else {
                    throw HistoryError("原串已變更，請重新接管以免重複執行。")
                }
            } catch let e as DatabaseUnavailable {retryDatabase(e);return}
            catch { j.status = "需要確認";j.reason = error.localizedDescription;j.record(error.localizedDescription);save();return }
        }
        let i = j.current
        guard fm.isExecutableFile(atPath:binaries[i]),fm.isWritableFile(atPath:j.folder) else {
            j.status = "需要確認"; error = "找不到 \(binaries[i]) 或專案無法寫入，請檢查磁碟與權限。"; j.record(error); let e = error; save(); error = e; return
        }
        if j.desktopMode == true {
            do {
                if let series = j.series {
                    j.instruction = series.prompt(UUID().uuidString)
                }
                if i == 1 {
                    let ready = storage.appendingPathComponent("Antigravity/ready")
                    guard j.origin?.provider == 1,j.model != nil,j.desktopPrompt.utf8.count < 100000 else {
                        throw HistoryError("請確認原對話、模型及指令長度。")
                    }
                    guard let pid = (try? String(contentsOf:ready,encoding:.utf8)).flatMap(Int32.init),pid > 0,kill(pid,0) == 0 else {
                        j.status = "等待桌面連線";j.reason = "請開啟 Antigravity 並啟用 AI Relay 自動化。30 秒後再檢查。"
                        j.until[1] = Date().addingTimeInterval(30);save();return
                    }
                    j.deliveryID = UUID().uuidString
                } else if try DesktopHistory().queued(j.origin?.id ?? "") != 0 || j.origin?.provider != 0 || j.origin?.id != j.codexID {
                    throw HistoryError("原串已有待送訊息或 ID 不符，請先檢查原對話。")
                }
                j.lastWake = nil;j.wakeCount = nil
                j.desktopSent = Date()
                j.until[i] = Date().addingTimeInterval(3)
                j.status = "原串送出中";j.record("送出桌面原串續工指令");j.last = ""
            } catch let e as DatabaseUnavailable {retryDatabase(e);return}
            catch {j.status = "需要確認";j.reason = error.localizedDescription;save();return}
        } else {j.status = "執行中"; j.record(names[i]+" 開始工作")}
        j.rounds += 1
        guard save() else {return}
        if j.desktopMode == true && i == 1 {return}
        let task = Runner(); runner = task
        do {
            try task.run(j,executable:binaries[i]) { [weak self] result in
                guard let self else {return}
                self.runner = nil; self.stopping = false
                if self.j.desktopMode == true {
                    self.j.last = result.body
                    self.j.record(result.ok ? "佇列命令已完成，核對桌面回合" : "傳送結果不明，檢查原串以避免重送")
                    self.inspectDesktop()
                    return
                }
                if !result.body.contains("already has an active writer"),self.j.forkNext != true, let origin = self.j.origin, origin.provider == 0, i == 0, self.j.codexID == origin.id,
                   let fresh = try? DesktopHistory().latest(origin), fresh.path == origin.path {
                    self.j.origin = fresh
                }
                if self.j.active { self.j.finish(result) }
                self.save()
            }
        } catch { runner = nil;j.desktopSent = nil; j.status = "需要確認"; j.last = error.localizedDescription;j.reason = j.last; save() }
    }
}
struct JobRow:View {
    @ObservedObject var c:Controller
    let selected:Bool
    var j:Job {c.j}
    var body:some View {
        VStack(alignment:.leading,spacing:6){
            HStack {
                Text(names[j.current]).font(.caption.bold()).fixedSize()
                Spacer()
                Text(c.stopping ? tr("正在停止") : tr(j.status)).font(.caption.bold()).fixedSize(horizontal:false,vertical:true).multilineTextAlignment(.trailing)
                    .foregroundStyle(j.status == "需要確認" ? Color.red : j.status == "執行中" ? .green : j.active ? .orange : .secondary)
            }
            Text(j.origin == nil && j.goal.isEmpty ? tr("新任務") : j.title).lineLimit(2).font(.headline)
            Text((j.current == 0 ? j.codexModel : j.model) ?? tr("預設模型")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if j.series != nil {Text(tr("續工進度")+"  "+j.progress).font(.caption.bold()).monospacedDigit()}
            if j.status == "等待喚醒",let sent = j.desktopSent {
                HStack {Text(tr("已等候"));Text(sent,style:.timer).monospacedDigit();Text(tr("喚醒 ")+String(j.wakeCount ?? 0)+(UIStrings.english ? "" : " 次"))}.font(.caption)
                Text(displayMessage(j.reason ?? "")).font(.caption).foregroundStyle(.orange).lineLimit(2)
            } else if j.active, j.until[j.current] > Date(),j.status != "預約監看" {
                Label(j.until[j.current].formatted(date:.abbreviated,time:.shortened),systemImage:"clock")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let plan = j.plan {Text(tr(plan.rawValue)).font(.caption).foregroundStyle(.secondary)}
        }.padding(11).frame(maxWidth:.infinity,alignment:.leading)
        .background(selected ? Color.accentColor.opacity(0.14) : Color(nsColor:.windowBackgroundColor),in:RoundedRectangle(cornerRadius:10))
        .overlay(RoundedRectangle(cornerRadius:10).stroke(selected ? Color.accentColor.opacity(0.6) : .clear))
        .contentShape(Rectangle())
    }
}
struct Desk:View {
    @ObservedObject var board:Board
    @LocalState<Bool> private var picking = false
    var body:some View {
        HStack(spacing:0){
            VStack(alignment:.leading,spacing:13){
                HStack {
                    Image(systemName:"arrow.triangle.swap").font(.title2.bold()).foregroundStyle(.cyan).padding(7).background(Color.indigo.opacity(0.85),in:RoundedRectangle(cornerRadius:9))
                    Text("AI Relay").font(.system(size:24,weight:.bold,design:.rounded))
                    Spacer()
                    ForEach(0..<4,id:\.self) { i in
                        Capsule().fill(i<2 ? Color.cyan : Color.pink).frame(width:4,height:16).rotationEffect(.degrees(25))
                    }
                }
                // English action labels need their full intrinsic button widths.
                let actions = board.english ? AnyLayout(VStackLayout(alignment:.leading,spacing:8)) : AnyLayout(HStackLayout())
                actions {
                    Button(tr("接管既有對話"),systemImage:"plus.bubble"){picking = true}.buttonStyle(.borderedProminent)
                    Button(tr("新任務")){board.draft()}
                }.fixedSize().disabled(!board.owns)
                Text(tr("任務與排程 · ")+String(board.items.count)).font(.headline).foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(spacing:8){
                        ForEach(board.items,id:\.j.id){ item in
                            Button {board.selected = item.j.id} label:{
                                JobRow(c:item,selected:board.selected == item.j.id)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Picker("Language / 語言",selection:$board.english) {
                    Text("繁體中文").tag(false)
                    Text("English").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                VStack(alignment:.leading,spacing:5) {
                    Label(tr("外觀設定"),systemImage:"circle.lefthalf.filled").font(.caption.bold())
                    Picker(tr("外觀設定"),selection:$board.appearance) {
                        ForEach(RelayAppearance.allCases,id:\.self) { mode in Text(mode.title).tag(mode) }
                    }.pickerStyle(.segmented).labelsHidden()
                }
                Label(tr("電源模式"),systemImage:"bolt").font(.caption.bold())
                Picker(tr("電源模式"),selection:$board.power){
                    ForEach(Board.Power.allCases,id:\.self){mode in Text(mode.label).tag(mode)}
                }.pickerStyle(.segmented).labelsHidden()
                if board.power == .saver {Text(tr("等額度時允許睡眠")).font(.caption).fixedSize(horizontal:false,vertical:true)}
                Text(tr("關閉視窗後繼續執行。退出 App 會停止排程。")).font(.caption).fixedSize(horizontal:false,vertical:true).foregroundStyle(.secondary)
                Button(tr("顯示本機紀錄")){NSWorkspace.shared.open(storage)}.buttonStyle(.link)
            }.padding(18).frame(width:board.english ? 312 : 290).background(RelaySky(sidebar:true))
            Divider()
            if let item = board.current,board.owns {
                JobDetail(c:item).id(item.j.id)
            } else {Text(displayMessage(board.error)).padding().frame(maxWidth:.infinity)}
        }.frame(minWidth:940,minHeight:650)
        .background(RelaySky())
        .id(board.english)
        .environment(\.locale,Locale(identifier:board.english ? "en_US" : "zh_TW"))
        .sheet(isPresented:$picking){ThreadPicker(board:board)}
    }
}
struct JobDetail:View {
    @ObservedObject var c:Controller
    @LocalState<String> private var permissionMessage = ""
    var job:Job {c.j}
    var locked:Bool {job.active || c.runner != nil || c.stopping}
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:15){
                HStack {
                    Text(job.origin?.title ?? tr("開發任務")).font(.title2.bold()).lineLimit(2)
                    Spacer()
                    if job.status == "執行中" {ProgressView().controlSize(.small)}
                    Text(c.stopping ? tr("正在停止") : tr(job.status)).bold().fixedSize().foregroundStyle(job.active ? Color.teal : .secondary)
                }
                HStack {
                    Button(tr("選擇專案…")){
                        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false
                        if p.runModal() == .OK,let u = p.url {c.j.folder = u.path;c.save()}
                    }
                    Text(job.folder.isEmpty ? tr("尚未指定資料夾") : job.folder).lineLimit(1).truncationMode(.middle).help(job.folder)
                }.disabled(locked || job.rounds > 0 || job.origin != nil)
                Text(job.origin.map{(job.desktopMode == true ? names[$0.provider]+tr(" 原串續工") : tr($0.kind))+" · "+$0.title} ?? tr("任務目標與驗收條件")).lineLimit(1).font(.headline)
                if let instruction = job.series?.base ?? job.instruction {
                    Text(tr("自訂續工指令 · ")+instruction).lineLimit(2).help(instruction).textSelection(.enabled)
                }
                TextEditor(text:$c.j.goal).font(.body).padding(8).frame(height:100).background(.background,in:RoundedRectangle(cornerRadius:8)).disabled(locked || job.rounds > 0 || job.origin != nil)
                HStack {
                    Picker(tr("優先使用"),selection:$c.j.first){ Text("Codex").tag(0);Text("Antigravity").tag(1) }.fixedSize().disabled(locked || job.rounds > 0 || job.origin != nil)
                    Spacer()
                    Button(tr("移除")){
                        let a = NSAlert();a.messageText = tr("從清單移除此任務？");a.informativeText = tr("會保留原對話、專案檔案和自訂指令。");a.addButton(withTitle:tr("移除"));a.addButton(withTitle:tr("取消"))
                        if a.runModal() == .alertFirstButtonReturn {c.board?.remove(c)}
                    }.disabled(locked)
                    if job.desktopSent != nil {
                        if job.status == "等待喚醒" {Button(tr("暫停喚醒")){c.pause()}}
                        else if job.active {Text(tr("桌面接手中")).foregroundStyle(.secondary)}
                        else {Button(tr("重新檢查原串")){c.start()}}
                    } else if job.active { Button(tr("暫停")){c.pause()}.disabled(c.stopping) }
                    else if ["桌面回合結束","預約結束","預約失效"].contains(job.status) {
                        Text(tr("已停止監看")).foregroundStyle(.secondary)
                    } else {
                        Button(job.watching == true ? tr("繼續監看") : job.rounds == 0 ? tr("開始接力") : tr("繼續任務")){c.start()}
                        .buttonStyle(.borderedProminent).disabled(c.stopping || job.status == "已完成" || job.folder.isEmpty || job.goal.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !c.owns)
                    }
                }
                Text(job.plan.map{tr($0.rawValue)+tr(" · 僅使用 ")+names[job.first]+tr(" · 排程期間請保持 App 開啟")} ?? tr("開始後，兩個服務都可讀寫所選專案並接收任務內容。請選擇可信任的專案。")).font(.callout).foregroundStyle(.secondary)
                if let series = job.series {
                    Text(tr("續工進度")+"  "+job.progress+" · "+String(series.interval)+tr(" 秒間隔")).font(.headline)
                }
                if job.desktopMode == true {Text(job.current == 0 ? tr("桌面原串續工 · 沿用原對話模型") : tr("桌面原串續工 · Antigravity")).foregroundStyle(.teal)}
                if (job.desktopMode == true && job.current == 1) || job.status == "待命" {
                    HStack {
                        Button(tr("檢查喚醒權限")) {
                            WakeClient.run("check") { result in
                                if result == "allowed" {permissionMessage = tr("已允許輔助使用")}
                                else if result == "denied" {
                                    permissionMessage = tr("請允許 AI Relay Wake 使用輔助使用功能")
                                    if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {NSWorkspace.shared.open(url)}
                                } else {permissionMessage = tr(result)}
                            }
                        }
                        Text(permissionMessage.isEmpty ? tr("Antigravity 自動選取原串需要輔助使用權限。") : permissionMessage).font(.caption)
                    }
                }
                if job.status == "等待喚醒",let sent = job.desktopSent {
                    HStack {Text(tr("已等候"));Text(sent,style:.timer).monospacedDigit().fixedSize();Text(tr("每 30 秒嘗試開啟原串，不重送指令。暫停喚醒不會撤回訊息。"))}
                }
                if let reason = job.reason {
                    Text(displayMessage(reason)).foregroundStyle(.orange).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                }
                if job.desktopMode != true && (job.status == "等待原串解鎖" || (job.status == "需要確認" && job.writerConflict)) {
                    HStack {
                        Button(tr("重試原串")){c.retry(false)}
                        Button(tr("分支續工…")){
                            let a = NSAlert();a.messageText = tr("另開 Codex 對話分支？")
                            a.informativeText = tr("分支會在相同資料夾工作，後續訊息會留在新對話。")
                            a.addButton(withTitle:tr("在分支續工"));a.addButton(withTitle:tr("取消"))
                            if a.runModal() == .alertFirstButtonReturn {c.retry(true)}
                        }
                    }
                }
                if !c.error.isEmpty {Text(displayMessage(c.error)).foregroundStyle(.red)}
                if job.status == "預約監看" {Text(tr("每 30 秒檢查原對話。只有因額度耗盡而停止才會接管。")).foregroundStyle(.orange)}
                if let model = job.model ?? job.codexModel {Text(tr("續工模型 · ")+model).font(.caption).foregroundStyle(.secondary)}
                if let summary = job.usageSummary,job.active {Text(displayMessage(summary)).font(.caption).foregroundStyle(.secondary)}
                if ["等待資料庫恢復","等待額度","等待排程","等待原串解鎖","等待專案"].contains(job.status) {
                    Text(tr("下次執行或查詢 ")+job.until[job.current].formatted()).foregroundStyle(.orange)
                }
                Divider()
                HStack {Text(tr("工作紀錄")).font(.headline);Spacer();Text(UIStrings.english ? "Run \(job.rounds)" : "第 \(job.rounds) 次執行").foregroundStyle(.secondary)}
                Group {
                    VStack(alignment:.leading,spacing:9) {
                        if job.log.isEmpty {Text(tr("開始後會在這裡顯示交接時間與執行結果。")).foregroundStyle(.secondary)}
                        ForEach(job.log.indices,id:\.self){ k in Text(displayMessage(job.log[k])).monospacedDigit()
                            if k == 0 && !job.last.isEmpty {Text(job.last).foregroundStyle(.secondary).padding(10).background(.quaternary,in:RoundedRectangle(cornerRadius:8))}
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                }.frame(minHeight:115)
            }.padding(20).background(Color(nsColor:.windowBackgroundColor).opacity(0.92),in:RoundedRectangle(cornerRadius:16)).overlay(RoundedRectangle(cornerRadius:16).stroke(LinearGradient(colors:[.cyan.opacity(0.55),.purple.opacity(0.24),.pink.opacity(0.5)],startPoint:.topLeading,endPoint:.bottomTrailing))).padding(18).padding(.bottom,55)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}
@MainActor final class Delegate:NSObject,NSApplicationDelegate {
    let board = Board()
    var window:NSWindow!
    func updateMenu(){
        let app = NSApplication.shared
        let menu = NSMenu();let main = menu.addItem(withTitle:"AI Relay",action:nil,keyEquivalent:"");main.submenu = NSMenu()
        main.submenu?.addItem(withTitle:tr("退出 AI Relay"),action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit = menu.addItem(withTitle:tr("編輯"),action:nil,keyEquivalent:""); edit.submenu = NSMenu()
        for (title,action,key) in [(tr("還原"),"undo:","z"),(tr("剪下"),"cut:","x"),(tr("複製"),"copy:","c"),(tr("貼上"),"paste:","v"),(tr("全選"),"selectAll:","a")] { edit.submenu?.addItem(withTitle:title,action:Selector(action),keyEquivalent:key) }
        app.mainMenu = menu
    }
    func applicationDidFinishLaunching(_ notification:Notification){
        let app = NSApplication.shared
        app.appearance = board.appearance.native
        updateMenu()
        window = NSWindow(contentViewController:NSHostingController(rootView:Desk(board:board)))
        window.title = "AI Relay";window.isReleasedWhenClosed = false;window.setContentSize(NSSize(width:1050,height:740));window.center();window.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(rearm),name:NSWorkspace.didWakeNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(rearm),name:.NSSystemClockDidChange,object:nil)
    }
    @objc func rearm(){for c in board.items {c.readToken = nil};board.schedule()}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {window.makeKeyAndOrderFront(nil);return true}
    func applicationWillTerminate(_ notification:Notification){
        board.shutdown()
    }
}
@main struct RelayApp {
    @MainActor static func main(){
        let app = NSApplication.shared;let d = Delegate();app.delegate = d;app.setActivationPolicy(.regular);withExtendedLifetime(d){ app.run() }
    }
}
