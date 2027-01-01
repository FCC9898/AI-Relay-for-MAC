#!/bin/bash
# Exercise the real AX traversal with a container covering individual labels.
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
sed -e 's/private static func select/static func select/' -e 's/private final class WakeTrace/final class WakeTrace/' Wake.swift > "$work/Wake.swift"
cat > "$work/Fixture.swift" <<'SWIFT'
import AppKit
struct DesktopThread {
 let title:String
 let id=UUID().uuidString,path="/tmp/Fixture",turnKey="1",busy=false,provider=1
}
let chats=(0..<4).map{DesktopThread(title:"Fixture row "+String($0))}
struct DesktopHistory { func list(_ provider:Int)throws->[DesktopThread]{chats} }
let fm=FileManager.default
let storage=URL(fileURLWithPath:CommandLine.arguments[1])
@main class Fixture:NSObject,@unchecked Sendable {
 let header=NSButton(frame:NSRect(x:8,y:415,width:160,height:32))
 var taps=[String]()
 @objc func pressed(_ sender:NSButton) {
    taps.append(sender.title)
    if sender === header {header.title="Hide Sidebar"}
 }
 @MainActor static func main(){
    let app=NSApplication.shared
    let fixture=Fixture()
    let win=NSWindow(contentRect:NSRect(x:100,y:100,width:620,height:470),styleMask:[.titled],backing:.buffered,defer:false)
    win.title="AI Relay — sidebar column fixture"
    let panel=win.contentView!
    let web=NSView(frame:panel.bounds)
    web.setAccessibilityElement(true)
    web.setAccessibilityRole(NSAccessibility.Role(rawValue:"AXWebArea"))
    panel.addSubview(web)
    let content=NSView(frame:NSRect(x:370,y:0,width:240,height:400))
    content.setAccessibilityElement(true)
    content.setAccessibilityRole(.group)
    web.addSubview(content)
    for i in 0..<1200 {
        let label=NSTextField(labelWithString:"content "+String(i))
        content.addSubview(label)
    }
    for (i,t) in chats.enumerated() {
        let b=NSButton(frame:NSRect(x:28,y:310-i*46,width:311,height:31))
        b.title=t.title;b.target=fixture;b.action=#selector(pressed(_:))
        web.addSubview(b)
    }
    let layer=NSView(frame:NSRect(x:10,y:130,width:356,height:240))
    layer.setAccessibilityElement(true)
    layer.setAccessibilityRole(.group)
    web.addSubview(layer)
    fixture.header.title="Show Sidebar"
    fixture.header.target=fixture
    fixture.header.action=#selector(pressed(_:))
    web.addSubview(fixture.header)
    win.orderFrontRegardless()
    DispatchQueue.global().asyncAfter(deadline:.now()+0.5){
        let log=WakeTrace()
        let result=DesktopWake.select(getpid(),chats[1],log)
        log.flush()
        DispatchQueue.main.async {
            print(result,fixture.taps)
            exit(fixture.taps == ["Show Sidebar",chats[1].title] ? 0 : 1)
        }
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+20){exit(2)}
    app.run()
 }
}
SWIFT
swiftc -module-cache-path /tmp/relay-swift-cache "$work/Wake.swift" "$work/Fixture.swift" -o "$work/test"
"$work/test" "$work" || { cat "$work/wake.log"; exit 1; }
grep 'scan=' "$work/wake.log" | cut -c 1-100
grep -q 'evidence=stableColumn ax=' "$work/wake.log"
echo 'PASS: stable column after expansion, one row selected'
