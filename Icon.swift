import AppKit
let folder = URL(fileURLWithPath:"/tmp/Relay.iconset")
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
for n in [16,32,128,256,512] {
    for scale in [1,2] {
        let w = n*scale
        let b = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:w,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:b)
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x:CGFloat(w)/1024,y:CGFloat(w)/1024)
        let box = NSBezierPath(roundedRect:NSRect(x:92,y:92,width:840,height:840),xRadius:195,yRadius:195)
        NSGradient(starting:NSColor(red:0.13,green:0.26,blue:0.38,alpha:1),ending:NSColor(red:0.04,green:0.06,blue:0.18,alpha:1))!.draw(in:box,angle:65)
        for i in 0...1 {
            let p = NSBezierPath()
            p.move(to:NSPoint(x:265,y:490));p.curve(to:NSPoint(x:418,y:653),controlPoint1:NSPoint(x:265,y:588),controlPoint2:NSPoint(x:326,y:653))
            p.line(to:NSPoint(x:735,y:653));p.move(to:NSPoint(x:625,y:760));p.line(to:NSPoint(x:735,y:653));p.line(to:NSPoint(x:625,y:546))
            p.lineWidth = 75;p.lineCapStyle = .round;p.lineJoinStyle = .round
            (i==0 ? NSColor.white : NSColor(red:0.26,green:0.91,blue:0.79,alpha:1)).setStroke();p.stroke()
            ctx.translateBy(x:1024,y:1024);ctx.rotate(by:.pi)
        }
        try b.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("icon_\(n)x\(n)"+(scale==2 ? "@2x":"")+".png"))
    }
}
