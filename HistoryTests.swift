import Foundation
import SQLite3

@main struct HistoryTests {
    static func main() throws {
        let root = fm.temporaryDirectory.appendingPathComponent("AI Relay #"+UUID().uuidString)
        let dir = root.appendingPathComponent(".gemini/antigravity")
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:root) }
        let path = dir.appendingPathComponent("conversation_summaries.db").path
        let history = DesktopHistory(root:root.path)
        let id = UUID().uuidString
        var db:OpaquePointer?
        func execute(_ sql:String) {
            precondition(sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK)
        }
        precondition(sqlite3_open(path,&db) == SQLITE_OK)
        execute("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE conversation_summaries(conversation_id,title,workspace_uris,last_modified_time,status,not_fully_idle,step_count,nesting_depth,last_user_input_step_index);
        INSERT INTO conversation_summaries VALUES ('\(id)','Sample','["file:///tmp"]','2026-12-26 01:02:03','CASCADE_RUN_STATUS_IDLE',0,1,0,0);
        CREATE TABLE conversations_fts(conversation_id,user_body,user_step_byte_offsets,agent_body,agent_step_byte_offsets,chunk_index);
        INSERT INTO conversations_fts VALUES ('\(id)','測試','[[0,0]]','','[]',0);
        """)
        precondition(sqlite3_close(db) == SQLITE_OK)
        db = nil
        for suffix in ["-wal","-shm"] where fm.fileExists(atPath:path+suffix) {try fm.removeItem(atPath:path+suffix)}
        let item = try history.list(1).first!
        let msg = try history.context(item)
        precondition(!item.busy && msg.contains("測試") && !fm.fileExists(atPath:path+"-wal"))
        precondition(sqlite3_open(path,&db) == SQLITE_OK)
        execute("UPDATE conversation_summaries SET not_fully_idle=1")
        let active = try history.list(1).first!
        precondition(active.busy && fm.fileExists(atPath:path+"-wal"))
        precondition(sqlite3_close(db) == SQLITE_OK)
        let closed = try history.list(1).first!
        precondition(closed.busy)
        let exact = try history.agyReceived(item,message:"測試")
        let different = try history.agyReceived(item,message:"其他測試")
        let pending = try history.agyReplied(item)
        precondition(exact && !different && !pending)
        db = nil
        precondition(sqlite3_open(path,&db) == SQLITE_OK)
        execute("UPDATE conversations_fts SET agent_body='收到',agent_step_byte_offsets='[[1,0]]'")
        sqlite3_close(db)
        let replied = try history.agyReplied(item)
        precondition(replied)
        print("PASS: exact original Antigravity message and subsequent reply")
        let steps = dir.appendingPathComponent("conversations")
        try fm.createDirectory(at:steps,withIntermediateDirectories:true)
        db = nil
        precondition(sqlite3_open(steps.appendingPathComponent(id+".db").path,&db) == SQLITE_OK)
        execute("CREATE TABLE steps(idx,step_type,step_payload);INSERT INTO steps VALUES (0,15,'Individual quota reached')")
        let ordinary = try history.quotaStopped(item)
        precondition(!ordinary)
        execute("UPDATE steps SET step_type=17,step_payload=cast(x'8301496e646976696475616c2071756f74612072656163686564' as blob)")
        let limited = try history.quotaStopped(item)
        precondition(limited)
        sqlite3_close(db)
        print("PASS: Antigravity terminal quota event vs ordinary text")
        print("PASS: closed WAL, preview, live WAL state, closed again")
    }
}
