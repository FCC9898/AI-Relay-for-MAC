import Foundation
import SQLite3

struct HistoryError: LocalizedError {
    let message:String
    init(_ value:String){message = value}
    var errorDescription:String? {message}
}

struct DatabaseUnavailable: LocalizedError {
    let message:String
    var errorDescription:String? {message}
}

// Never attach or migrate the apps' stores. SQLite includes committed WAL rows.
private final class Reader {
    private var db: OpaquePointer?
    private let filename:String
    private func failure() -> Error {
        let detail = filename + " · " + String(cString:sqlite3_errmsg(db))
        switch sqlite3_errcode(db) & 255 {
        case SQLITE_BUSY, SQLITE_LOCKED, SQLITE_CANTOPEN, SQLITE_IOERR, SQLITE_READONLY, SQLITE_PROTOCOL:
            return DatabaseUnavailable(message:detail)
        default: return HistoryError(detail)
        }
    }
    // A closed WAL database may have no sidecars, and a read-only
    // connection cannot always create them. Never ignore an active WAL.
    private var checkSnapshot: (() throws -> Void)?
    private static func closedStamp(_ path:String) -> String? {
        var info = stat()
        guard stat(path,&info) == 0 else {return nil}
        for suffix in ["-wal","-shm","-journal"] {
            var sidecar = stat()
            guard lstat(path+suffix,&sidecar) == -1, errno == ENOENT else {return nil}
        }
        return "\(info.st_ino):\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec)"
    }
    init(_ path:String) throws {
        filename = URL(fileURLWithPath:path).lastPathComponent
        var location = path
        var flags = SQLITE_OPEN_READONLY
        if let stamp = Self.closedStamp(path) {
            location = URL(fileURLWithPath:path).absoluteString + "?immutable=1"
            flags |= SQLITE_OPEN_URI
            checkSnapshot = {
                guard Self.closedStamp(path) == stamp else {
                    throw DatabaseUnavailable(message:"資料庫正在更新，請重新整理。")
                }
            }
        }
        guard sqlite3_open_v2(location,&db,flags,nil) == SQLITE_OK else {
            let error = failure()
            sqlite3_close(db); db = nil; throw error
        }
        sqlite3_busy_timeout(db,300)
    }
    deinit {sqlite3_close(db)}
    func rows(_ sql:String,_ id:String? = nil) throws -> [[String]] {
        try checkSnapshot?()
        var stmt:OpaquePointer?
        defer {sqlite3_finalize(stmt)}
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil) == SQLITE_OK else {throw failure()}
        if let id {
            sqlite3_bind_text(stmt,1,id,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))
        }
        var result = [[String]]()
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE {try checkSnapshot?();return result}
            guard rc == SQLITE_ROW else {throw failure()}
            result.append((0..<sqlite3_column_count(stmt)).map { n in
                guard let text = sqlite3_column_text(stmt,n) else {return ""}
                return String(cString:text)
            })
        }
    }
}

struct DesktopThread:Identifiable, Codable {
    var id:String, provider:Int, title:String, path:String, date:Date, revision:String
    var busy:Bool, quota:Bool
    var turnKey:String?
    var kind:String {provider == 0 ? "Codex 原串續寫" : "Antigravity 文字接力"}
}

// One serial background pass owns these connections. Never retain them
// across polls or use them for the final pre-send validation.
final class HistoryBatch {
    private var readers = [String:Reader]()
    private var latest = [String:DesktopThread]()
    fileprivate func reader(_ path:String) throws -> Reader {
        if let db = readers[path] {return db}
        let db = try Reader(path)
        readers[path] = db
        return db
    }
    func current(_ t:DesktopThread,load:() throws -> DesktopThread) rethrows -> DesktopThread {
        let key = String(t.provider)+":"+t.id
        if let cached = latest[key] {return cached}
        let value = try load()
        latest[key] = value
        return value
    }
}

struct DesktopHistory {
    var root = home
    var batch:HistoryBatch? = nil
    private func openReader(_ path:String) throws -> Reader {
        try batch?.reader(path) ?? Reader(path)
    }
    func list(_ provider:Int, id:String? = nil) throws -> [DesktopThread] {
        #if WAKE_HELPER
        guard provider == 1 else {return []}
        #else
        if provider == 0 {
            let db = try openReader(root+"/.codex/state_5.sqlite")
            let history = try openReader(root+"/.codex/thread_history_1.sqlite")
            let filter = id == nil ? "" : " AND id=?"
            let rows = try db.rows("""
            SELECT id,coalesce(nullif(name,''),title),cwd,updated_at FROM threads
            WHERE archived=0 AND source='vscode' \(filter) ORDER BY updated_at DESC
            """,id)
            return try rows.compactMap { r in
                guard UUID(uuidString:r[0]) != nil, let t = try history.rows("""
                SELECT turn_id,status,error_json FROM thread_turns WHERE thread_id=?
                ORDER BY rollout_ordinal DESC LIMIT 1
                """,r[0]).first else {return nil}
                let limited = t[1]=="failed" && Reply.parse(0,1,"","",t[2]).limited
                return DesktopThread(id:r[0],provider:0,title:r[1],path:r[2],date:Date(timeIntervalSince1970:Double(r[3]) ?? 0),revision:t[0]+t[1],busy:!["completed","failed","interrupted"].contains(t[1]),quota:limited,turnKey:t[0])
            }
        }
        #endif
        let db = try openReader(root+"/.gemini/antigravity/conversation_summaries.db")
        let filter = id == nil ? "" : " AND conversation_id=?"
        return try db.rows("""
        SELECT conversation_id,title,workspace_uris,strftime('%s',last_modified_time),last_modified_time,status,not_fully_idle,step_count,last_user_input_step_index
        FROM conversation_summaries WHERE nesting_depth=0 \(filter) ORDER BY last_modified_time DESC
        """,id).compactMap { r in
            guard UUID(uuidString:r[0]) != nil else {return nil}
            let uris = (try? JSONDecoder().decode([String].self,from:Data(r[2].utf8))) ?? []
            let url = uris.count == 1 ? URL(string:uris[0]) : nil
            return DesktopThread(id:r[0],provider:1,title:r[1],path:url?.isFileURL == true ? url!.path : "",date:Date(timeIntervalSince1970:Double(r[3]) ?? 0),revision:r[4]+":"+r[7],busy:r[5] != "CASCADE_RUN_STATUS_IDLE" || r[6] != "0",quota:false,turnKey:r[8])
        }
    }
    func current(_ t:DesktopThread) throws -> DesktopThread {
        if let batch {return try batch.current(t){try fetch(t)}}
        return try fetch(t)
    }
    private func fetch(_ t:DesktopThread) throws -> DesktopThread {
        guard let live = try list(t.provider,id:t.id).first else {throw HistoryError("找不到原對話，請重新選取。")}
        return live
    }
    func latest(_ t:DesktopThread) throws -> DesktopThread {
        let live = try current(t)
        guard !live.busy else {throw HistoryError("桌面對話仍在執行或等待操作。請等它停止後再接管。")}
        return live
    }
    func quotaStopped(_ t:DesktopThread) throws -> Bool {
        if t.provider == 0 {return t.quota}
        guard UUID(uuidString:t.id) != nil else {throw HistoryError("對話 ID 無效")}
        let steps = try openReader(root+"/.gemini/antigravity/conversations/"+t.id+".db")
        // Only inspect the terminal error event. Text in the chat is never a trigger.
        let row = try steps.rows("""
        SELECT idx, step_type, CASE WHEN step_type=17 THEN
           instr(lower(cast(step_payload as text)), 'quota reached')>0 OR
           instr(lower(cast(step_payload as text)), 'quota exhausted')>0 OR
           instr(lower(cast(step_payload as text)), 'usage limit')>0
           ELSE 0 END FROM steps ORDER BY idx DESC LIMIT 1
        """).first
        guard let row, let step = Int(row[0]),let count = Int(t.revision.split(separator:":").last ?? ""),step+1 == count else {
            throw HistoryError("等待 Antigravity 同步最後一步")
        }
        return row[1] == "17" && row[2] == "1"
    }
    func context(_ t:DesktopThread) throws -> String {
        var messages = [(Bool,String)]()
        if t.provider == 0 {
            let db = try openReader(root+"/.codex/thread_history_1.sqlite")
            let rows = try db.rows("""
            SELECT item_type,item_json FROM thread_items WHERE thread_id=? AND
            (item_type='userMessage' OR (item_type='agentMessage' AND json_extract(item_json,'$.phase') IS NOT 'commentary'))
            ORDER BY rollout_ordinal DESC LIMIT 10
            """,t.id)
            for row in rows.reversed() {
                guard let obj = try JSONSerialization.jsonObject(with:Data(row[1].utf8)) as? [String:Any] else {continue}
                if row[0]=="userMessage" {
                    let parts = obj["content"] as? [[String:Any]] ?? []
                    messages.append((true,parts.compactMap{$0["text"] as? String}.joined(separator:"\n")))
                } else {messages.append((false,obj["text"] as? String ?? ""))}
            }
        } else {
            let db = try openReader(root+"/.gemini/antigravity/conversation_summaries.db")
            let chunks = try db.rows("""
            SELECT user_body,user_step_byte_offsets,agent_body,agent_step_byte_offsets
            FROM conversations_fts WHERE conversation_id=? ORDER BY cast(chunk_index as integer) DESC LIMIT 5
            """,t.id)
            var steps = [Int:(Bool,String)]()
            for row in chunks {
                for i in [0,2] {
                    let bytes = Array(row[i].utf8)
                    guard !bytes.isEmpty, let marks = try? JSONDecoder().decode([[Int]].self,from:Data(row[i+1].utf8)),marks.allSatisfy({$0.count==2}) else {continue}
                    for (n,p) in marks.enumerated() {
                        let end = n+1 < marks.count ? marks[n+1][1] : bytes.count
                        if p[1]>=0 && p[1]<end && end<=bytes.count {
                            steps[p[0]] = (i==0,String(decoding:bytes[p[1]..<end],as:UTF8.self))
                        }
                    }
                }
            }
            if let key = t.turnKey.flatMap(Int.init),key >= 0,
               steps.filter({$0.value.0}).keys.max() != key {
                throw HistoryError("等待 Antigravity 同步本輪的使用者訊息。")
            }
            messages = steps.keys.sorted().compactMap{steps[$0]}
        }
        guard let last = messages.lastIndex(where:{$0.0 && !$0.1.isEmpty}) else {throw HistoryError("本機索引尚無可用的使用者文字。請重新整理或改選對話。")}
        let recent = messages[...last].suffix(7) + messages.dropFirst(last+1).suffix(2)
        return recent.map { user,text in
            let value = text.trimmingCharacters(in:.whitespacesAndNewlines)
            return (user ? "使用者" : "助理")+"｜"+(value.count>2200 ? String(value.prefix(1200))+"…〔節錄〕…"+String(value.suffix(950)) : value)
        }.joined(separator:"\n\n")
    }
}

extension DesktopHistory {
    func queueIDs(_ id:String) throws -> [String] {
        let db = try openReader(root+"/.codex/queue_1.sqlite")
        return try db.rows("SELECT id FROM queued_items WHERE thread_id=?",id).compactMap{$0.first}
    }
    func queued(_ id:String) throws -> Int {
        let db = try openReader(root+"/.codex/queue_1.sqlite")
        let result = try db.rows("SELECT count(*) FROM queued_items WHERE thread_id=?",id)
        guard let value = result.first?.first.flatMap(Int.init) else {throw HistoryError("無法確認原串佇列")}
        return value
    }
    func received(_ id:String, message:String) throws -> Bool {
        let h = try openReader(root+"/.codex/thread_history_1.sqlite")
        let rows = try h.rows("""
        SELECT item_json FROM thread_items WHERE thread_id=? AND item_type='userMessage'
        ORDER BY rollout_ordinal DESC LIMIT 1
        """,id)
        guard let raw = rows.first?.first,
              let obj = try JSONSerialization.jsonObject(with:Data(raw.utf8)) as? [String:Any],
              let parts = obj["content"] as? [[String:Any]] else {return false}
        return parts.contains { ($0["text"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines) == message }
    }
}

extension DesktopHistory {
    func agyReceived(_ thread:DesktopThread,message:String) throws -> Bool {
        guard let step = thread.turnKey.flatMap(Int.init) else {return false}
        let db = try openReader(root+"/.gemini/antigravity/conversation_summaries.db")
        let rows = try db.rows("""
        SELECT user_body,user_step_byte_offsets FROM conversations_fts
        WHERE conversation_id=? AND length(user_body)>0 ORDER BY cast(chunk_index as integer) DESC LIMIT 2
        """,thread.id)
        for row in rows {
            let bytes = Array(row[0].utf8)
            guard let marks = try? JSONDecoder().decode([[Int]].self,from:Data(row[1].utf8)),
                  let pos = marks.firstIndex(where:{$0.count == 2 && $0[0] == step}) else {continue}
            let start = marks[pos][1]
            let end = pos+1 < marks.count ? marks[pos+1].last ?? bytes.count : bytes.count
            guard start >= 0 && start < end && end <= bytes.count else {continue}
            let actual = String(decoding:bytes[start..<end],as:UTF8.self)
            return actual.trimmingCharacters(in:.whitespacesAndNewlines) == message
        }
        return false
    }
    func agyReplied(_ thread:DesktopThread) throws -> Bool {
        guard let step = thread.turnKey.flatMap(Int.init) else {return false}
        let db = try openReader(root+"/.gemini/antigravity/conversation_summaries.db")
        let rows = try db.rows("SELECT agent_step_byte_offsets FROM conversations_fts WHERE conversation_id=? ORDER BY cast(chunk_index as integer) DESC LIMIT 2",thread.id)
        return rows.contains { row in
            let marks = try? JSONDecoder().decode([[Int]].self,from:Data(row[0].utf8))
            return marks?.contains(where:{($0.first ?? -1) > step}) == true
        }
    }
}

extension DesktopHistory {
    func finalReply(_ t:DesktopThread) throws -> String {
        guard !t.busy,let key = t.turnKey else {return ""}
        if t.provider == 0 {
            let db = try openReader(root+"/.codex/thread_history_1.sqlite")
            let row = try db.rows("""
                SELECT turn_id,json_extract(item_json,'$.text') FROM thread_items
                WHERE thread_id=? AND item_type='agentMessage'
                AND json_extract(item_json,'$.phase') IS NOT 'commentary'
                ORDER BY rollout_ordinal DESC LIMIT 1
                """,t.id).first
            return row?.first == key ? row?.last ?? "" : ""
        }
        guard let step = Int(key) else {return ""}
        let db = try openReader(root+"/.gemini/antigravity/conversation_summaries.db")
        let rows = try db.rows("""
            SELECT agent_body,agent_step_byte_offsets FROM conversations_fts
            WHERE conversation_id=? ORDER BY cast(chunk_index as integer) DESC LIMIT 2
            """,t.id)
        for row in rows {
            guard let offsets = try? JSONDecoder().decode([[Int]].self,from:Data(row[1].utf8)),
                  let last = offsets.last,last.count == 2,last[0] > step else {continue}
            let bytes = row[0].utf8
            guard last[1] >= 0,last[1] < bytes.count else {return ""}
            return String(decoding:bytes.dropFirst(last[1]),as:UTF8.self)
        }
        return ""
    }
}
