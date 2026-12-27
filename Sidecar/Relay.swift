import Foundation
import Darwin

// Launched only by the Antigravity App. No credentials, sockets or shell commands
// are accepted from AI Relay. Each persisted delivery UUID may be claimed once.
@main struct RelaySidecar {
    static let base = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AIRelay")
    static let dir = base.appendingPathComponent("Antigravity")
    static func write(_ s:String,_ name:String) {
        try? Data(s.utf8).write(to:dir.appendingPathComponent(name),options:.atomic)
    }
    static func scan() {
        guard let data = try? Data(contentsOf:base.appendingPathComponent("jobs.json")),
              let jobs = try? JSONDecoder().decode([Job].self,from:data) else {return}
        for job in jobs {
            guard job.status == "原串送出中",job.desktopMode == true,job.current == 1,
                  let t = job.origin,t.provider == 1,UUID(uuidString:t.id) != nil,
                  let token = job.deliveryID,UUID(uuidString:token) != nil,
                  let sent = job.desktopSent,abs(sent.timeIntervalSinceNow) < 75,
                  let model = job.model,model.range(of:"^[a-z0-9-]+$",options:.regularExpression) != nil,
                  !job.desktopPrompt.isEmpty,job.desktopPrompt.utf8.count < 100000 else {continue}
            let path = dir.appendingPathComponent(token).path
            let fd = open(path,O_CREAT|O_EXCL|O_WRONLY,0o600)
            guard fd >= 0 else {continue}
            close(fd)
            do {
                let live: DesktopThread
                do {live = try DesktopHistory().latest(t)}
                catch let e as DatabaseUnavailable {
                    // This receipt guarantees agentapi has never started for this UUID.
                    write("preflight-db "+e.message,token)
                    continue
                }
                guard live.revision == t.revision, live.path == t.path else {throw HistoryError("對話已更新，取消傳送。")}
                let task = Process()
                task.executableURL = URL(fileURLWithPath:"/Applications/Antigravity.app/Contents/Resources/bin/language_server")
                task.arguments = ["agentapi","send-message","--as-user","--model="+model,"--",t.id,job.desktopPrompt]
                task.standardInput = FileHandle.nullDevice
                let output = Pipe()
                task.standardOutput = output;task.standardError = output
                try task.run()
                DispatchQueue.global().asyncAfter(deadline:.now()+40){if task.isRunning {task.terminate()}}
                let bytes = output.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                let response = (try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any]
                if let err = response?["error"] as? String {throw HistoryError(String(err.prefix(400)))}
                guard task.terminationStatus == 0 else {throw HistoryError("agentapi 未確認傳送，請核對原串。")}
                write("accepted",token)
            } catch {write("error "+error.localizedDescription,token)}
        }
    }
    static func main() throws {
        guard ProcessInfo.processInfo.environment["ANTIGRAVITY_LS_ADDRESS"] != nil else {exit(1)}
        try fm.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let fd = open(base.path,O_EVTONLY)
        guard fd >= 0 else {exit(1)}
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.rename],queue:.main)
        watcher.setEventHandler { scan() }
        watcher.resume()
        write(String(getpid()),"ready")
        scan()
        withExtendedLifetime(watcher){dispatchMain()}
    }
}
