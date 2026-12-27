import AppKit
import ApplicationServices

// No prompt, clipboard, keystroke or message API is used here.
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
            DispatchQueue.global(qos:.utility).async {
                guard AXIsProcessTrusted() else {done("請在系統設定 → 隱私權與安全性 → 輔助使用，允許 AI Relay 選取原串");return}
                do {
                    let matches = try DesktopHistory().list(1).filter{$0.title == t.title}
                    guard matches.count == 1,let live = matches.first,live.id == t.id,!live.busy,live.path == t.path,live.turnKey == t.turnKey,!t.title.isEmpty else {
                        done("原串忙碌、已變更或同名，略過選取");return
                    }
                    done(select(pid,t.title))
                } catch {done(error.localizedDescription)}
            }
        }
    }
    private static func select(_ pid:pid_t,_ title:String)->String {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.4)
        func attr(_ node:AXUIElement,_ key:String)->AnyObject? {
            var value:CFTypeRef?
            guard AXUIElementCopyAttributeValue(node,key as CFString,&value) == .success else {return nil}
            return value
        }
        var matches=[AXUIElement]()
        let start = ProcessInfo.processInfo.systemUptime
        var count = 0, incomplete = false
        func visit(_ node:AXUIElement,_ depth:Int,_ row:AXUIElement?) {
            if incomplete {return}
            count += 1
            guard depth < 55,count < 3000,ProcessInfo.processInfo.systemUptime-start < 6 else {incomplete=true;return}
            let role = attr(node,"AXRole") as? String ?? ""
            if ["AXMenuBar","AXTextField","AXTextArea","AXDialog"].contains(role){return}
            let target = ["AXButton","AXRow","AXLink","AXRadioButton"].contains(role) ? node : row
            if let target, ["AXTitle","AXDescription","AXValue"].contains(where:{attr(node,$0) as? String == title}),
               !matches.contains(where:{CFEqual($0,target)}) {matches.append(target)}
            for child in attr(node,"AXChildren") as? [AXUIElement] ?? [] {visit(child,depth+1,target)}
        }
        for win in attr(app,"AXWindows") as? [AXUIElement] ?? [] {visit(win,0,nil)}
        guard !incomplete,matches.count==1,let target=matches.first else {return "無法唯一定位原串，請展開 Antigravity 對話列表"}
        let result=AXUIElementPerformAction(target,kAXPressAction as CFString)
        return result == .success ? "已選取 Antigravity 原串，尚未確認執行" : "無法選取原串（\(result.rawValue)）"
    }
}
