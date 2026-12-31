import AppKit
import Foundation

let names = ["mono"]
let file = FileManager.default
let base = URL(fileURLWithPath: file.currentDirectoryPath)
func draw(_ name: String, _ size: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
    let scale = CGFloat(size)/100
    ctx.scaleBy(x:scale,y:scale)
    func color(_ rgb: Int) -> CGColor {
        CGColor(srgbRed:CGFloat(rgb>>16)/255, green:CGFloat((rgb>>8)&255)/255, blue:CGFloat(rgb&255)/255,alpha:1)
    }
    let mint = color(0x59F1BC), ink=color(0x102529), white=color(0xFFFFFF)
    let colors: [String:[Int]] = [
        "pulse":[0x343e43,0x0c1318], "pin":[0x8cffe1,0x19cca9],
        "orbit":[0x477cff,0x2036bd], "signal":[0xfffefa,0xe6e9e9],
        "mono":[0x2a2a2e,0x101012], "beacon":[0xff925e,0xf54539]]
    let frame = CGPath(roundedRect:CGRect(x:9,y:9,width:82,height:82),cornerWidth:18.5,cornerHeight:18.5,transform:nil)
    ctx.saveGState()
    ctx.setShadow(offset:CGSize(width:0,height:-1.7), blur:3, color:CGColor(gray:0,alpha:0.23))
    ctx.addPath(frame);ctx.setFillColor(white);ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(frame);ctx.clip()
    let gradient = CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB)!,colors:colors[name]!.map(color) as CFArray,locations:nil)!
    ctx.drawLinearGradient(gradient,start:CGPoint(x:50,y:91),end:CGPoint(x:50,y:9),options:[])
    ctx.setLineCap(.round);ctx.setLineJoin(.round)
    func dot(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ c:CGColor) {
        ctx.setFillColor(c);ctx.fillEllipse(in:CGRect(x:x-r,y:y-r,width:r*2,height:r*2))
    }
    func line(_ p:[(CGFloat,CGFloat)],_ width:CGFloat,_ c:CGColor) {
        ctx.setStrokeColor(c);ctx.setLineWidth(width)
        ctx.addLines(between:p.map{CGPoint(x:$0.0,y:$0.1)});ctx.strokePath()
    }
    func ring(_ r:CGFloat,_ width:CGFloat,_ c:CGColor) {
        ctx.setStrokeColor(c);ctx.setLineWidth(width)
        ctx.strokeEllipse(in:CGRect(x:50-r,y:50-r,width:r*2,height:r*2))
    }
    switch name {
    case "pulse":
        line([(21,48),(32,48),(41,69),(54,31),(63,53),(71,53)],6,white)
        dot(74,53,6.6,mint)
    case "pin":
        ctx.move(to:CGPoint(x:50,y:21))
        ctx.addCurve(to:CGPoint(x:28,y:56),control1:CGPoint(x:47,y:24),control2:CGPoint(x:28,y:42))
        ctx.addArc(center:CGPoint(x:50,y:56),radius:22,startAngle:.pi,endAngle:0,clockwise:true)
        ctx.addCurve(to:CGPoint(x:50,y:21),control1:CGPoint(x:72,y:42),control2:CGPoint(x:53,y:24))
        ctx.setFillColor(ink);ctx.fillPath();dot(50,56,9,mint)
    case "orbit":
        ring(24,4,white)
        ctx.translateBy(x:50,y:50);ctx.rotate(by:.pi/5)
        ctx.strokeEllipse(in:CGRect(x:-11,y:-24,width:22,height:48))
        line([(-24,0),(24,0)],4,white);dot(23,0,8,color(0x304fda));dot(23,0,5.5,mint)
    case "signal":
        for i in 0...2 {let x=CGFloat(0+31+i*13);line([(x,33),(x,CGFloat(40+10*i))],8,ink)}
        dot(70,68,6.5,color(0x00b789))
    case "mono":
        for x:CGFloat in [30,70] {line([(x,39),(x,55)],6.5,white);dot(x,66,3.8,mint)}
        line([(41,29),(41,57)],6.5,white)
        ctx.setStrokeColor(white);ctx.strokeEllipse(in:CGRect(x:41,y:38,width:19,height:19))
    default:
        dot(50,50,6.5,white)
        for radius:CGFloat in [16,27] {
            for a:CGFloat in [0,.pi] {
                ctx.setStrokeColor(white);ctx.setLineWidth(4.5)
                ctx.addArc(center:CGPoint(x:50,y:50),radius:radius,startAngle:a-0.86,endAngle:a+0.86,clockwise:false);ctx.strokePath()
            }
        }
    }
    return bitmap.representation(using:.png,properties:[:])!
}
for name in names {
    let folder = base.appendingPathComponent("build.noindex/"+name+".iconset")
    try file.createDirectory(at:folder,withIntermediateDirectories:true)
    for n in [16,32,128,256,512] {
        for s in [1,2] {
            let png=draw(name,n*s)
            let dest="icon_\(n)x\(n)"+(s==2 ? "@2x":"")+".png"
            try png.write(to:folder.appendingPathComponent(dest))
            if n==256 && s==1 {try png.write(to:base.appendingPathComponent("../site/icons/"+name+".png"))}
        }
    }
}
