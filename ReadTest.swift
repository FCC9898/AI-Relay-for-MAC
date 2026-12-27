import Foundation
@main struct ReadTest {
 static func main() throws {
    for i in 0...1 {
        let h = DesktopHistory()
        let all = try h.list(i)
        let idle = all.filter{!$0.busy}
        var readable = 0
        for t in idle {
            if let text = try? h.context(t),text.contains("使用者｜"){readable += 1}
        }
        print(names[i],all.count,"idle",idle.count,"readable",readable,"paths",idle.filter{!$0.path.isEmpty}.count)
    }
 }
}
