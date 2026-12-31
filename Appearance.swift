import SwiftUI

enum RelayAppearance: String, CaseIterable {
    case light, dark, system
    static let key = "relayAppearance"
    static var saved: Self { Self(rawValue: UserDefaults.standard.string(forKey:key) ?? "") ?? .system }
    var native: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named:.aqua)
        case .dark: return NSAppearance(named:.darkAqua)
        }
    }
    var title:String {
        switch self {
        case .light: return tr("淺色")
        case .dark: return tr("深色")
        case .system: return tr("跟隨系統")
        }
    }
}

struct RelaySky: View {
    @Environment(\.colorScheme) var scheme
    var sidebar = false
    var body: some View {
        let dark = scheme == .dark
        let ink = dark ? Color(red:0.04,green:0.055,blue:0.13) : Color(red:0.955,green:0.97,blue:1)
        let cyan = dark ? Color.cyan : Color.teal
        let pink = dark ? Color.pink : Color.purple
        ZStack {
            ink
            LinearGradient(colors:[cyan.opacity(sidebar ? 0.16 : 0.08),.clear,pink.opacity(0.12)],startPoint:.topLeading,endPoint:.bottomTrailing)
            Canvas { ctx,size in
                let w = size.width,h = size.height
                var grid = Path()
                for x in stride(from:0.0,to:w,by:32) {
                    grid.move(to:CGPoint(x:x,y:0));grid.addLine(to:CGPoint(x:x,y:h))
                }
                for y in stride(from:0.0,to:h,by:32) {
                    grid.move(to:CGPoint(x:0,y:y));grid.addLine(to:CGPoint(x:w,y:y))
                }
                ctx.stroke(grid,with:.color(cyan.opacity(0.09)),lineWidth:0.6)
                if sidebar {return}
                let horizon=h-54, sun=CGPoint(x:w-122,y:horizon-76)
                ctx.fill(Path(CGRect(origin:.zero,size:size)),with:.radialGradient(Gradient(colors:[pink.opacity(0.27),.clear]),center:sun,startRadius:0,endRadius:210))
                var disk = ctx
                disk.clip(to:Path(ellipseIn:CGRect(x:sun.x-62,y:sun.y-62,width:124,height:124)))
                for i in 0..<16 {
                    let rect=CGRect(x:sun.x-62,y:sun.y-62+CGFloat(i)*8,width:124,height:i<6 ? 8 : 5)
                    disk.fill(Path(rect),with:.color(pink.opacity(dark ? 0.37 : 0.22)))
                }
                for i in 0...Int(w/21) {
                    let x=CGFloat(i)*21, high=CGFloat(16+(i*37+i*i*7)%77)
                    let tower=CGRect(x:x,y:horizon-high,width:19,height:high)
                    ctx.fill(Path(tower),with:.color(ink.opacity(0.9)))
                    ctx.stroke(Path(tower),with:.color(cyan.opacity(0.23)),lineWidth:1)
                    for k in 0..<Int(high/9) {
                        ctx.fill(Path(CGRect(x:x+4,y:tower.minY+4+CGFloat(k)*9,width:5,height:2)),with:.color((i%3==0 ? pink : cyan).opacity(0.32)))
                    }
                }
                var floor=Path()
                for i in -16...16 {
                    floor.move(to:CGPoint(x:w/2+CGFloat(i)*32,y:horizon))
                    floor.addLine(to:CGPoint(x:w/2+CGFloat(i)*95,y:h))
                }
                for dy in [0,5,14,29,51] {
                    floor.move(to:CGPoint(x:0,y:horizon+CGFloat(dy)));floor.addLine(to:CGPoint(x:w,y:horizon+CGFloat(dy)))
                }
                ctx.stroke(floor,with:.color(cyan.opacity(0.3)),lineWidth:1)
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
