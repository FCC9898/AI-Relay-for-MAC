import SwiftUI
import AppKit

struct ThreadPicker:View {
    @ObservedObject var board:Board
    @Environment(\.dismiss) var dismiss
    @LocalState<Int> private var provider = 0
    @LocalState<String> private var search = ""
    @LocalState<[DesktopThread]> private var rows = [DesktopThread]()
    @LocalState<DesktopThread?> private var selected:DesktopThread?
    @LocalState<String> private var excerpt = ""
    @LocalState<String> private var path = ""
    @LocalState<String> private var issue = ""
    @LocalState<Bool> private var desktop = false
    @LocalState<Int> private var mode = 0
    @LocalState<Date> private var startTime = Date().addingTimeInterval(3600)
    @LocalState<String> private var chosenModel = "gemini-4-neon-medium"
    @LocalState<String> private var codexModel = ""
    @LocalState<[ModelChoice]> private var codexOptions = ModelChoice.codex()
    @LocalState<[ModelChoice]> private var agyOptions = [ModelChoice]()
    @LocalState<Bool> private var loadingModels = false
    @LocalState<String> private var quotaText = ""
    @LocalState<UUID?> private var request:UUID?
    @LocalState<Bool> private var preview = false
    @LocalState<InstructionStore?> private var instructions = nil
    @LocalState<[String:String]> private var drafts = [:]
    @LocalState<String> private var instructionError = ""
    let history = DesktopHistory()
    func text(for thread:DesktopThread)->String {
        drafts[thread.instructionKey] ?? instructions?.saved[thread.instructionKey] ?? ""
    }
    func saveInstruction(_ thread:DesktopThread) throws {
        guard var store = instructions else {throw HistoryError("本機指令檔無法讀取。")}
        try store.save(text(for:thread),for:thread)
        instructions = store
        drafts.removeValue(forKey:thread.instructionKey)
        instructionError = ""
    }
    func editor(_ t:DesktopThread)->some View {
        let key = t.instructionKey
        let value = text(for:t)
        let changed = value != (instructions?.saved[key] ?? "")
        let empty = value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        return VStack(alignment:.leading,spacing:5){
            HStack {
                Text("自訂續工指令").font(.headline)
                Text(changed ? "未儲存" : empty ? "使用預設" : "已儲存").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("還原預設"){drafts[key] = ""}.disabled(value.isEmpty)
                Button("儲存指令"){
                    do {try saveInstruction(t)} catch {instructionError = error.localizedDescription}
                }.disabled(!changed || instructions == nil)
            }
            TextEditor(text:Binding(get:{text(for:t)},set:{drafts[key] = $0}))
                .id(key).font(.body).accessibilityLabel("自訂續工指令")
                .overlay(alignment:.topLeading){
                    if value.isEmpty {
                        Text("例如：先跑測試，只修復失敗項目，完成後列出修改的檔案。")
                            .foregroundStyle(.secondary).padding(.horizontal,5).allowsHitTesting(false)
                    }
                }.padding(6).frame(minHeight:64,idealHeight:85,maxHeight:105)
                .background(.background,in:RoundedRectangle(cornerRadius:8))
            Text("只套用於這個對話。確認接管時會自動儲存，留白則使用預設指令。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    var previewText:String {
        var job = Job(folder:path,goal:excerpt)
        job.origin = selected;job.desktopMode = desktop
        if let selected {job.instruction = text(for:selected)}
        return job.prompt.replacingOccurrences(of:job.note,with:".ai-relay-<任務 ID>.md")
    }
    func refreshQuota(){
        guard mode != 0 else {request = nil;quotaText = "";return}
        let key = UUID(), i = provider, model = chosenModel
        request = key
        quotaText = "正在查詢額度…"
        DispatchQueue.global(qos:.utility).async {
            let q = Quota.read(i,model:model)
            DispatchQueue.main.async {
                guard request == key else {return}
                request = nil
                quotaText = q?.summary ?? "查詢失敗，排程將每 5 分鐘重查。"
            }
        }
    }
    func loadModels(){
        if provider == 0 {codexOptions = ModelChoice.codex();return}
        guard !loadingModels else {return}
        loadingModels = true
        DispatchQueue.global(qos:.utility).async {
            let options = ModelChoice.antigravity()
            DispatchQueue.main.async {
                loadingModels = false
                agyOptions = options
                if !options.contains(where:{$0.id == chosenModel}),let first = options.first {
                    chosenModel = first.id
                }
            }
        }
    }
    var modelControl:some View {
        HStack {
            if provider == 0 && desktop {
                Label("沿用 Codex 原串模型",systemImage:"desktopcomputer")
            } else if provider == 1 {
                Picker("續工模型",selection:$chosenModel){
                    if agyOptions.isEmpty { Text(loadingModels ? "讀取中…" : "無法讀取模型").tag(chosenModel) }
                    ForEach(agyOptions){ option in Text(option.name).tag(option.id) }
                }.onChange(of:chosenModel){_,_ in refreshQuota()}
            } else {
                Picker("續工模型",selection:$codexModel){
                    Text("沿用預設").tag("")
                    ForEach(codexOptions){ option in Text(option.name).tag(option.id) }
                }
            }
            if !desktop {
            Button("更新模型"){loadModels()}.disabled(loadingModels)
            Text(String(provider == 1 ? agyOptions.count : codexOptions.count)+" 款").font(.caption).foregroundStyle(.secondary)
            }
        }.frame(width:390)
    }
    var scheduleControls:some View {
        VStack(alignment:.leading,spacing:8) {
            Picker("續工方式",selection:$mode) {
                Text("立即接力").tag(0).disabled(selected?.busy == true || desktop)
                Text("額度恢復後續工").tag(1).disabled(selected?.busy == true)
                Text("指定時間續工").tag(2).disabled(selected?.busy == true)
                Text("預約接管").tag(3)
            }.pickerStyle(.segmented).onChange(of:mode){_,_ in refreshQuota()}
            HStack {
                Group {
                    Toggle("桌面原串續工",isOn:$desktop).onChange(of:desktop){_,enabled in
                        if enabled && mode == 0 {mode = 1}
                    }
                }
                if mode != 2 || provider == 1 || !desktop {modelControl}
                Spacer()
                if mode == 2 {
                    DatePicker("開始時間",selection:$startTime,in:Date()...,displayedComponents:[.date,.hourAndMinute])
                }
                if mode != 0 {Button("更新額度"){refreshQuota()}.disabled(request != nil)}
            }
            if mode != 0 {
                HStack {
                    Text(quotaText).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Text(mode == 3 ? "只在本輪因額度耗盡停止後續工，正常結束就取消。" : mode == 1 ? "已有額度會立即續工，只使用原服務。" : "到時先確認額度，不足就等待原服務恢復。").font(.callout)
                }
            }
        }
    }
    var canSubmit:Bool {
        guard instructions != nil,let t = selected,!path.isEmpty,!loadingModels || provider == 0 else {return false}
        if desktop && mode == 0 {return false}
        if provider == 1 && agyOptions.isEmpty {return false}
        if mode == 3 {return t.busy && t.turnKey != nil && !excerpt.isEmpty}
        return !t.busy && !excerpt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }
    func reload(){
        issue = ""; selected = nil; rows = []; excerpt = ""; path = ""
        do {rows = try history.list(provider)} catch {
            issue = "無法讀取 "+names[provider]+" 對話索引。請開啟 "+names[provider]+" 後重新整理。\n"+error.localizedDescription
        }
    }
    func choose(_ t:DesktopThread){
        selected = t; issue = ""; excerpt = ""; path = t.path
        do {
            let current = try history.current(t)
            selected = current; path = current.path
            let prior = board.existing(t)?.j
            desktop = prior?.desktopMode == true || (t.provider == 0 && prior?.writerConflict == true) || (prior == nil && desktop)
            codexModel = prior?.codexModel ?? ""
            if t.provider == 1 {
                chosenModel = prior?.model ?? agyOptions.first(where:{$0.id == "gemini-4-neon-medium"})?.id ?? agyOptions.first?.id ?? "gemini-4-neon-medium"
                if current.path.isEmpty {path = prior?.folder ?? ""}
            }
            if current.busy {mode = 3}
            else if let time = prior?.scheduledDate,time > Date() {mode = 2;startTime = time}
            else if mode == 3 || prior?.plan != nil {mode = 1}
            excerpt = try history.context(current)
        } catch {issue = error.localizedDescription}
    }
    var visible:[DesktopThread] {rows.filter{search.isEmpty || ($0.title+" "+$0.path).localizedCaseInsensitiveContains(search)}}
    var sidebar:some View {
        VStack(alignment:.leading,spacing:10){
            Picker("",selection:$provider){ Text("Codex").tag(0);Text("Antigravity").tag(1) }.labelsHidden().pickerStyle(.segmented).onChange(of:provider){_,_ in desktop = false;search = "";reload();loadModels();refreshQuota()}
            TextField("搜尋標題或專案",text:$search).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(spacing:4){
                    ForEach(visible){ t in
                        Button {choose(t)} label:{
                            VStack(alignment:.leading,spacing:5){
                                Text(t.title.isEmpty ? t.id : t.title).font(.headline).lineLimit(2)
                                Text(t.path.isEmpty ? "需指定專案" : URL(fileURLWithPath:t.path).lastPathComponent).foregroundStyle(.secondary).lineLimit(1)
                                HStack {
                                    Text(t.date.formatted(date:.abbreviated,time:.shortened))
                                    Spacer()
                                    if !text(for:t).isEmpty {
                                        Image(systemName:"text.bubble").help("此對話有自訂指令")
                                    }
                                    if board.existing(t) != nil {Image(systemName:"calendar.badge.clock")}
                                    if t.busy { Text("使用中").foregroundStyle(.orange) }
                                    else if t.quota {Text("額度受限").foregroundStyle(.orange)}
                                }.font(.caption).foregroundStyle(.secondary)
                            }.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(selected?.id == t.id ? Color.accentColor.opacity(0.16) : Color.clear,in:RoundedRectangle(cornerRadius:9)).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if visible.isEmpty {
                        Text(!issue.isEmpty && rows.isEmpty ? "對話索引讀取失敗" : (rows.isEmpty ? "本機索引尚無對話" : "沒有符合的對話"))
                            .foregroundStyle(.secondary).padding()
                    }
                }
            }
        }.frame(width:290)
    }
    var detail:some View {
        VStack(alignment:.leading,spacing:7){
            if let t = selected {
                Text(desktop ? names[t.provider]+" 桌面原串續工" : t.kind).font(.title3.bold())
                Text(t.title).lineLimit(2)
                HStack {
                    Text(path.isEmpty ? "無唯一專案路徑" : path).truncationMode(.middle).lineLimit(1).help(path)
                    if t.provider == 1 {
                        Button("選擇資料夾…"){
                            let p = NSOpenPanel();p.canChooseDirectories = true;p.canChooseFiles = false
                            if p.runModal() == .OK,let u = p.url {path = u.path}
                        }
                    }
                }
                if desktop {Text(provider == 1 ? "直接傳送至 Antigravity 原對話，使用選定模型。請保持桌面版開啟。" : "只送出自訂指令或預設續工文字。桌面版沿用原串的模型、權限與上下文。").foregroundStyle(.secondary)}
                else {Text(t.provider == 0 ? (mode == 0 ? "使用原串 ID 續寫。交接時另一個服務會收到下方文字。" : "使用 Codex 原串 ID 續寫，不切換服務。") : "從桌面索引擷取近期文字，在 CLI 另開接力對話，原桌面串不會更新。").foregroundStyle(.secondary)}
                editor(t)
                Text(desktop ? "原串節錄 · 僅供核對，不重送" : t.busy ? "監看中的對話 · 唯讀預覽" : "交接文字 · 可刪除敏感內容").font(.headline)
                TextEditor(text:$excerpt).frame(minHeight:54).font(.body).padding(6).background(.background,in:RoundedRectangle(cornerRadius:8)).disabled(t.busy || desktop)
                Text(t.busy ? "預約不會中斷原工作。若有新指令，預約失效。Antigravity 會在停止時重新擷取近期文字。" : mode == 3 ? "請選擇使用中的對話以預約接管。" : "交接節錄不含附件。排程期間請勿同時在原串操作。").font(.callout).foregroundStyle(.secondary)
            } else {
                Spacer()
                ContentUnavailableView("選擇桌面對話",systemImage:"bubble.left.and.bubble.right",description:Text("選取後可預覽近期訊息與專案路徑。"))
                Spacer()
            }
            if !instructionError.isEmpty {Text(instructionError).foregroundStyle(.red)}
            if !issue.isEmpty {Text(issue).foregroundStyle(.red).textSelection(.enabled)}
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    var body:some View {
        VStack(spacing:16){
            HStack {
                Text("接管既有對話").font(.title2.bold())
                Button("預覽續工指令"){preview = true}.disabled(selected == nil)
                    .sheet(isPresented:$preview){
                        VStack(alignment:.leading,spacing:12){
                            Text("續工指令預覽").font(.title2.bold())
                            Text("任務 ID 會在啟用時產生。預約中的 Antigravity 對話會在停止時更新節錄。").foregroundStyle(.secondary)
                            ScrollView {Text(previewText).font(.system(.body,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}
                            HStack {Spacer();Button("關閉"){preview = false}.keyboardShortcut(.cancelAction)}
                        }.padding().frame(width:650,height:480)
                    }
                Spacer()
                Text("\(visible.count) / \(rows.count) 筆對話").foregroundStyle(.secondary)
                Button("重新整理",systemImage:"arrow.clockwise"){reload()}
            }
            HStack(spacing:18){sidebar;Divider();detail}
            Divider()
            scheduleControls
            HStack {
                if let t = selected, let previous = board.existing(t) {
                    Text(previous.j.active ? "此對話已有排程，請先暫停再調整。" : "確認後將更新此對話的任務。").foregroundStyle(.orange)
                } else {Text("各對話獨立排程，同一專案依序執行。").foregroundStyle(.secondary)}
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button(mode == 3 ? "確認預約接管" : desktop && mode == 1 ? "有額度即送至原串" : mode == 0 ? "接管並開始" : "啟用續工排程"){
                    guard let t = selected else {return}
                    do {
                        let live = try history.current(t)
                        let matches = mode == 3 ? (live.busy && live.turnKey == t.turnKey && live.turnKey != nil) : (!live.busy && live.revision == t.revision)
                        guard matches && live.path == t.path else {throw HistoryError("對話已變更，請重新選取並檢查內容。")}
                        guard fm.isWritableFile(atPath:path) && URL(fileURLWithPath:path).hasDirectoryPath else {throw HistoryError("無法寫入專案，請檢查磁碟與資料夾權限。")}
                        if let prior = board.existing(t),prior.j.active || prior.runner != nil {throw HistoryError("這個對話正在排程中，請先暫停。")}
                        var job = Job(folder:path,goal:excerpt,first:t.provider,current:t.provider)
                        let command = text(for:t)
                        try saveInstruction(t)
                        job.instruction = command.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? nil : command
                        job.origin = live
                        if t.provider == 0 {
                            job.codexID = t.id
                            job.desktopMode = desktop
                            if !desktop && !codexModel.isEmpty {job.codexModel = codexModel}
                        } else {job.model = chosenModel;job.desktopMode = desktop}
                        if mode != 0 {
                            job.plan = mode == 3 ? .reserved : mode == 1 ? .automatic : .timed
                            if mode == 3 {job.watching = true}
                            if mode == 2 {
                                guard startTime > Date() else {throw HistoryError("請選擇未來的時間。")}
                                job.scheduledDate = startTime
                                job.record("預定 "+startTime.formatted()+" 開始查詢額度")
                            }
                        } else if live.quota {job.until[t.provider] = Date().addingTimeInterval(300);job.record("原對話額度受限，改由另一個服務接力")}
                        job.record("接管 "+t.kind+" · "+t.title)
                        try board.add(job)
                        dismiss()
                    } catch {issue = error.localizedDescription}
                }.buttonStyle(.borderedProminent).disabled(!canSubmit)
            }
        }.padding(22).frame(width:870,height:min(764,(NSScreen.main?.visibleFrame.height ?? 820)-84)).onAppear{
            do {instructions = try InstructionStore(directory:storage)}
            catch {instructionError = "指令檔讀取失敗："+error.localizedDescription}
            reload()
        }
    }
}
typealias LocalState<Value> = SwiftUI.State<Value>
