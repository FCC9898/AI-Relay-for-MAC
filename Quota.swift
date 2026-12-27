import Foundation

enum ResumePlan:String,Codable {
    case reserved = "預約接管"
    case automatic = "額度恢復後續工"
    case timed = "指定時間續工"
}
struct Quota {
    typealias Object = [String:Any]
    struct Window {
        var percent:Double
        var reset:Date?
        var name:String
    }
    let windows:[Window]
    var ready:Bool { !windows.isEmpty && windows.allSatisfy{$0.percent > 0} }
    var reset:Date? {windows.filter{$0.percent <= 0}.compactMap(\.reset).max()}
    var summary:String {
        windows.map { w in
            let time = w.reset.map{" · "+$0.formatted(date:.abbreviated,time:.shortened)+" 重置"} ?? ""
            return w.name+" 剩餘 "+(w.percent > 0 && w.percent < 1 ? "<1" : String(Int(w.percent)))+"%"+time
        }.joined(separator:"\n")
    }
    static func parse(_ data:Data, provider:Int, model:String) -> Quota? {
        guard let obj = try? JSONSerialization.jsonObject(with:data) as? Object else {return nil}
        var windows = [Window]()
        if provider == 0 {
            guard let result = obj["result"] as? Object, let limits = result["rateLimits"] as? Object else {return nil}
            for k in ["primary","secondary"] {
                guard let w = limits[k] as? Object, let used = w["usedPercent"] as? Double, (0...100).contains(used) else {continue}
                let time = (w["resetsAt"] as? Double).map{Date(timeIntervalSince1970:$0)}
                let mins = w["windowDurationMins"] as? Int
                windows.append(Window(percent:100-used,reset:time,name:mins == 10080 ? "每週" : mins == 300 ? "五小時" : "額度"))
            }
            if windows.allSatisfy({$0.percent > 0}) && (result["ordinaryUsageAllowed"] as? Bool == false || limits["spendControlReached"] as? Bool == true) {return nil}
        } else {
            guard obj["status"] as? String == "SUCCESS", let cmd = obj["command"] as? Object,
                  let payload = cmd["data"] as? Object, let groups = payload["groups"] as? [Object],
                  let group = groups.first(where:{($0["name"] as? String)?.lowercased().contains(model.hasPrefix("gemini") ? "gemini" : "claude") == true}),
                  let entries = group["buckets"] as? [Object] else {return nil}
            for w in entries {
                guard let fraction = w["remaining_fraction"] as? Double, (0...1).contains(fraction) else {return nil}
                let time = (w["reset_time"] as? String).flatMap{ISO8601DateFormatter().date(from:$0)}
                windows.append(Window(percent:100*fraction,reset:time,name:w["window"] as? String == "weekly" ? "每週" : "五小時"))
            }
        }
        return windows.isEmpty ? nil : Quota(windows:windows)
    }
    static func read(_ provider:Int, model:String)->Quota? {
        let p = Process(), out = Pipe(), input = Pipe()
        p.executableURL = URL(fileURLWithPath:binaries[provider])
        p.currentDirectoryURL = fm.homeDirectoryForCurrentUser
        p.arguments = provider == 0 ? ["app-server"] : ["usage","--json"]
        p.standardInput = input
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do {try p.run()} catch {return nil}
        defer {
            try? input.fileHandleForWriting.close()
            try? out.fileHandleForReading.close()
            if p.isRunning {p.terminate()}
        }
        if provider == 0 {
            let rpc = """
            {"id":1,"method":"initialize","params":{"clientInfo":{"name":"ai_relay","version":"1.3"}}}
            {"method":"initialized","params":{}}
            {"id":2,"method":"account/rateLimits/read","params":{}}

            """
            do {try input.fileHandleForWriting.write(contentsOf:Data(rpc.utf8))} catch {return nil}
        } else {try? input.fileHandleForWriting.close()}
        var remaining = Data()
        let deadline = ProcessInfo.processInfo.systemUptime + 25
        let fd = out.fileHandleForReading.fileDescriptor
        while remaining.count < 1048576 && ProcessInfo.processInfo.systemUptime < deadline {
            var f = pollfd(fd:fd,events:Int16(POLLIN),revents:0)
            let rc = poll(&f,1,500)
            if rc < 0 {return nil}
            if rc == 0 {continue}
            var buf = [UInt8](repeating:0,count:16384)
            let n = Darwin.read(fd,&buf,buf.count)
            if n <= 0 {break}
            remaining.append(contentsOf:buf.prefix(n))
            if provider == 1 {continue}
            while let end = remaining.firstIndex(of:10) {
                let line = Data(remaining[..<end])
                remaining.removeSubrange(...end)
                if let response = try? JSONSerialization.jsonObject(with:line) as? Object, response["id"] as? Int == 2 {
                    return parse(line,provider:provider,model:model)
                }
            }
        }
        return parse(remaining,provider:provider,model:model)
    }
}

struct ModelChoice:Identifiable {
    let id:String, name:String
    static func codex()->[ModelChoice] {
        guard let data = fm.contents(atPath:home+"/.codex/models_cache.json"),
              let object = try? JSONSerialization.jsonObject(with:data) as? Quota.Object,
              let models = object["models"] as? [Quota.Object] else {return []}
        return models.compactMap { m in
            guard m["visibility"] as? String == "list", let slug = m["slug"] as? String else {return nil}
            return ModelChoice(id:slug,name:m["display_name"] as? String ?? slug)
        }
    }
    static func antigravity()->[ModelChoice] {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath:binaries[1])
        p.arguments = ["models"]
        p.currentDirectoryURL = fm.homeDirectoryForCurrentUser
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do {try p.run()} catch {return []}
        DispatchQueue.global().asyncAfter(deadline:.now()+20){if p.isRunning {p.terminate()}}
        let bytes = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {return []}
        return String(decoding:bytes,as:UTF8.self).split(whereSeparator:\.isNewline).compactMap { row in
            let fields = row.split(separator:"\t",maxSplits:1)
            guard fields.count == 2, ["gemini","claude","gpt"].contains(where:{fields[0].hasPrefix($0)}) else {return nil}
            return ModelChoice(id:String(fields[0]),name:String(fields[1]))
        }
    }
}
