#!/bin/bash
# Native macOS fixture. No Antigravity access or user data required.
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
sed -e '/private static func openSidebar/,/^    }/c\
    private static func openSidebar(_ pid:pid_t)->Bool {DispatchQueue.main.sync {Fixture.toggle()};return true}
' -e 's/private static func select/static func select/' -e 's/private final class WakeTrace/final class WakeTrace/' Wake.swift > "$work/Wake.swift"
cat > "$work/Fixture.swift" <<'SWIFT'
import AppKit
struct DesktopThread {
 let title="Relay Test Row",id=UUID().uuidString,path="/tmp/Fixture",turnKey="1",busy=false,provider=1
}
let test=DesktopThread()
struct DesktopHistory { func list(_ provider:Int)throws->[DesktopThread]{[test]} }
@main class Fixture:NSObject, @unchecked Sendable {
 @MainActor static var toggle:()->Void = {}
 let button=NSButton()
 let fallback=CommandLine.arguments.count > 2
 var taps=[String]()
 @objc func wrongRow(){fatalError("Hidden row selected")}
 @objc func runAction(){
  taps.append(button.title)
  if !fallback {button.title=test.title}
 }
 @MainActor static func main(){
  let app=NSApplication.shared
  let fixture=Fixture()
  let win=NSWindow(contentRect:NSRect(x:150,y:150,width:360,height:190),styleMask:[.titled],backing:.buffered,defer:false)
  win.title="AI Relay — isolated sidebar test"
  let b=fixture.button
  b.frame=NSRect(x:10,y:20,width:300,height:40)
  b.title="Show Sidebar";b.target=fixture;b.action=#selector(runAction)
  var parent=win.contentView!
  for _ in 0..<100 {
    let child=NSView(frame:parent.bounds)
    child.setAccessibilityElement(true)
    child.setAccessibilityRole(.group)
    parent.addSubview(child)
    parent=child
  }
  let ghost=NSButton(frame:b.frame)
  ghost.title=test.title
  ghost.target=fixture
  ghost.action=#selector(wrongRow)
  if fixture.fallback {
    parent.setAccessibilityRole(NSAccessibility.Role(rawValue:"AXWebArea"))
    let other=NSButton(frame:NSRect(x:10,y:100,width:200,height:30))
    other.title="Other";win.contentView!.addSubview(other)
    toggle={fixture.taps.append("Cmd-B");b.title=test.title}
  } else {win.contentView!.addSubview(ghost)}
  win.contentView!.addSubview(b)
  win.orderFrontRegardless()
  DispatchQueue.global().asyncAfter(deadline:.now()+0.5){
    let log=WakeTrace();let result=DesktopWake.select(getpid(),test,log);log.flush()
    DispatchQueue.main.async {
      print(result,fixture.taps)
      let expected=fixture.fallback ? ["Show Sidebar","Cmd-B",test.title] : ["Show Sidebar",test.title]
      exit(fixture.taps == expected ? 0 : 1)
    }
  }
  DispatchQueue.main.asyncAfter(deadline:.now()+20){exit(2)}
  app.run()
 }
}
let fm=FileManager.default;let storage=URL(fileURLWithPath:CommandLine.arguments[1])
SWIFT
swiftc -module-cache-path /tmp/relay-swift-cache "$work/Wake.swift" "$work/Fixture.swift" -o "$work/test"
"$work/test" "$work"
grep -q 'sidebarRows=0 hidden=1 hiddenRows=1' "$work/wake.log"
grep -q 'sidebarRows=1 .*matches=1' "$work/wake.log"
echo 'PASS: ignored the obscured row, expanded once, selected the exposed row'
"$work/test" "$work" fallback
grep -q 'shortcut=cmd-b posted=true' "$work/wake.log"
echo 'PASS: no-op disclosure followed by one simulated shortcut and one selection'
