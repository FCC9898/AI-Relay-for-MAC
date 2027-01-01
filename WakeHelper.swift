import AppKit
import ApplicationServices

#if WAKE_HELPER
let fm = FileManager.default
let home = fm.homeDirectoryForCurrentUser.path
let storage = fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("AIRelay")

// Only resolve an already accepted, still waiting job. No message or arbitrary
// UI operation can be specified on the command line.
private struct WakeJob: Decodable {
    let origin:DesktopThread?
    let deliveryID:String?
    let status:String
    let lastWake:Date?
    let desktopMode:Bool?
    let current:Int
    let desktopSent:Date?
}

@main struct WakeAgent {
    static func live(_ id:String)->DesktopThread? {
        guard let data = try? Data(contentsOf:storage.appendingPathComponent("jobs.json")),
              let jobs = try? JSONDecoder().decode([WakeJob].self,from:data),
              let j = jobs.first(where:{$0.deliveryID == id}),j.status == "等待喚醒",
              j.current == 1,j.desktopMode == true,j.desktopSent != nil,
              let date = j.lastWake, abs(date.timeIntervalSinceNow) < 26,
              let t = j.origin,t.provider == 1,
              (try? String(contentsOf:storage.appendingPathComponent("Antigravity/"+id),encoding:.utf8)) == "accepted"
        else {return nil}
        return t
    }
    static func main() {
        let args = CommandLine.arguments
        guard args.count == 3,let token = UUID(uuidString:args[1]) else {return}
        let file = storage.appendingPathComponent("wake-"+token.uuidString)
        func finish(_ result:String) {
            try? Data(result.utf8).write(to:file,options:.atomic)
            exit(0)
        }
        if args[2] == "check" {finish(AXIsProcessTrusted() ? "allowed" : "denied")}
        guard UUID(uuidString:args[2]) != nil,let t = live(args[2]) else {return finish("原串忙碌、已變更或同名，略過選取")}
        let lock = open(storage.appendingPathComponent("wake.lock").path,O_CREAT|O_RDWR,0o600)
        guard lock >= 0,flock(lock,LOCK_EX|LOCK_NB) == 0 else {return finish("暫時無法定位原串，30 秒後重試，不重送指令")}
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        DispatchQueue.main.asyncAfter(deadline:.now()+23){finish("暫時無法定位原串，30 秒後重試，不重送指令")}
        DispatchQueue.main.async {DesktopWake.request(t,done:finish)}
        app.run()
    }
}
#else
enum WakeClient {
    static var helper:URL {
        // The helper is installed alongside the main app and updated separately.
        Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("AI Relay Wake.app")
    }
    static func run(_ command:String,done:@escaping(String)->Void) {
        guard Bundle(url:helper)?.bundleIdentifier == "local.fcc.AIRelay.Wake" else {done("找不到 AI Relay Wake");return}
        let token = UUID().uuidString
        let file = storage.appendingPathComponent("wake-"+token)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.createsNewApplicationInstance = true
        config.arguments = [token,command]
        if let testHome = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] {
            config.environment = ["CFFIXED_USER_HOME":testHome]
        }
        NSWorkspace.shared.openApplication(at:helper,configuration:config){app,error in
            guard let app else {done(error?.localizedDescription ?? "找不到 AI Relay Wake");return}
            DispatchQueue.main.async {
                WakeCompletion(file,done).start(app)
            }
        }
    }
}
/// The helper atomically publishes its result before exiting. Observe exit,
/// including the race where it finished before Launch Services replied.
private final class WakeCompletion {
    let file:URL
    var callback:((String)->Void)?
    var observation:NSKeyValueObservation?
    var observedApp:NSRunningApplication?
    var timeout:Timer?
    init(_ file:URL,_ done:@escaping(String)->Void){self.file=file;callback=done}
    func start(_ app:NSRunningApplication){
        observedApp = app
        observation = app.observe(\.isTerminated,options:[.initial,.new]) { [weak self] app,_ in
            if app.isTerminated {DispatchQueue.main.async { [weak self] in self?.finish() }}
        }
        let timer = Timer(timeInterval:25,repeats:false){ [self] _ in finish() }
        timeout = timer
        RunLoop.main.add(timer,forMode:.common)
        if fm.fileExists(atPath:file.path) {finish()}
    }
    func finish(){
        guard let done = callback else {return}
        callback = nil
        observation?.invalidate();observation=nil;observedApp=nil
        timeout?.invalidate();timeout=nil
        let message = try? String(contentsOf:file,encoding:.utf8)
        try? fm.removeItem(at:file)
        done(message ?? "暫時無法定位原串，30 秒後重試，不重送指令")
    }
}
#endif
