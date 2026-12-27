import Foundation
@main struct Tests {
    static func main() throws {
        let base = fm.temporaryDirectory.appendingPathComponent("relay tests "+UUID().uuidString)
        try fm.createDirectory(at:base,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:base) }
        var j = Job(folder:base.path,goal:"test")
        let fake = base.appendingPathComponent("mock")
        func simulate(_ script:String) throws -> Reply {
            try ("#!/bin/sh\nset -eu\n"+script).write(to:fake,atomically:true,encoding:.utf8)
            try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:fake.path)
            var result:Reply?
            let r = Runner()
            try r.run(j,executable:fake.path){ result = $0 }
            let limit = Date().addingTimeInterval(10)
            while result == nil && Date() < limit {RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
            return result!
        }
        let now = Date()
        let limit = try simulate("touch checkpoint; echo 'ERROR: You’ve hit your usage limit.' >&2; exit 1")
        j.finish(limit,now:now)
        precondition(j.current == 1 && j.status == "準備接力")
        let other = try simulate(#"test -f checkpoint; echo '{"status":"ERROR","response":"quota exceeded"}'; exit 1"#)
        j.finish(other,now:now)
        j = try JSONDecoder().decode(Job.self,from:JSONEncoder().encode(j))
        precondition(j.status == "等待額度" && j.until[j.current] == now.addingTimeInterval(300))
        j.schedule(now.addingTimeInterval(301))
        precondition(j.status == "準備接力")
        j.finish(try simulate(#"printf '%s' '{"status":"SUCCESS","response":"quota exceeded test passed\nRELAY_DONE"}'"#))
        precondition(j.status == "已完成")
        j.current = 0
        j.finish(try simulate(#"while [ "$1" != "-o" ]; do shift; done; echo RELAY_DONE > "$2""#))
        precondition(j.status == "已完成")
        j.finish(try simulate("echo 'permission denied' >&2;exit 1"))
        precondition(j.status == "需要確認")
        let thread = UUID().uuidString
        let example = DesktopThread(id:thread,provider:0,title:"Mock",path:base.path,date:now,revision:"1",busy:false,quota:false)
        j.origin = example
        var another = example
        another.id = UUID().uuidString
        var agyOrigin = example
        agyOrigin.provider = 1
        let command = "只修測試\n不要改 UI"
        var store = try InstructionStore(directory:base)
        try store.save(command,for:example)
        try store.save("其他對話",for:another)
        try store.save("僅整理報告",for:agyOrigin)
        store = try InstructionStore(directory:base)
        precondition(store.saved.count == 3 && store.saved[example.instructionKey] == command)
        let defaultPrompt = j.prompt
        j.instruction = "  \n"
        precondition(j.prompt == defaultPrompt)
        j.instruction = store.saved[example.instructionKey]
        try store.save("",for:example)
        let reopened = try InstructionStore(directory:base)
        precondition(reopened.saved.count == 2 && reopened.saved[example.instructionKey] == nil)
        j.codexID = thread
        j = try JSONDecoder().decode(Job.self,from:JSONEncoder().encode(j))
        precondition(j.origin?.id == thread && j.codexID == thread)
        precondition(j.prompt.contains(command) && !j.prompt.contains("Continue ONLY") && !j.prompt.contains("其他對話"))
        let resumed = try simulate("""
        test "$6" = "resume" || exit 3
        while [ "$1" != "-o" ]; do shift; done
        test "$3" = "\(thread)" || exit 4
        case "$4" in *只修測試*不要改*) ;; *) exit 7;; esac
        echo RELAY_DONE > "$2"
        """)
        precondition(resumed.ok)
        j.current = 1
        let cliID = UUID().uuidString
        j.finish(Reply.parse(1,0,"{\"conversation_id\":\"\(cliID)\",\"status\":\"SUCCESS\",\"response\":\"RELAY_MORE\"}","",""))
        precondition(j.agyID == cliID)
        j.origin = agyOrigin
        j.instruction = reopened.saved[agyOrigin.instructionKey]
        j.goal = "更新後的節錄"
        let agy = try simulate("""
        while [ "$1" != "--conversation" ]; do [ "$#" -gt 0 ] || exit 5; shift; done
        test "$2" = "\(cliID)" || exit 6
        case "$4" in *僅整理報告*更新後的節錄*) ;; *) exit 8;; esac
        echo '{"status":"SUCCESS","response":"RELAY_DONE"}'
        """)
        precondition(agy.ok)
        print("PASS: per-provider and per-thread storage, reset, prompt snapshot and both CLI arguments")
        print("PASS: desktop origin persistence and explicit Codex/agy session routing")
        print("PASS: process handoff, double limit, persistent retry, both success formats, permission stop")
    }
}
