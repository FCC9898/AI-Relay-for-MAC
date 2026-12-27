import Foundation
@main struct Benchmark {
    static func main() throws {
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:dir)}
        let mock = dir.appendingPathComponent("mock")
        try #"""
        #!/bin/sh
        echo '{"type":"thread.started","thread_id":"11111111-2222-3333-4444-555555555555"}'
        /usr/bin/yes '{"type":"item.completed","text":"sample output for resource measurement"}' | /usr/bin/head -c 33554432
        echo
        echo '{"type":"turn.failed","error":{"message":"usage limit reached"}}'
        exit 1
        """#.write(to:mock,atomically:true,encoding:.utf8)
        try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:mock.path)
        let r = Runner()
        var reply:Reply?
        let start = Date()
        try r.run(Job(folder:dir.path,goal:"test"),executable:mock.path){reply = $0}
        while reply == nil && Date().timeIntervalSince(start)<90 {RunLoop.current.run(until:Date().addingTimeInterval(0.01))}
        precondition(reply?.limited == true)
        var stats = rusage()
        getrusage(RUSAGE_SELF,&stats)
        print("elapsed",Date().timeIntervalSince(start),"peak RSS MiB",Double(stats.ru_maxrss)/1048576)
    }
}
