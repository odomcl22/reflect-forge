import AppKit
let out = URL(fileURLWithPath:"build/Reflect.iconset")
try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
for points in [16,32,128,256,512] {
 for scale in [1,2] {
    let n = points * scale
    let image = NSImage(size:NSSize(width:n,height:n))
    image.lockFocus()
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
    let box=NSBezierPath(roundedRect:NSRect(x:96,y:96,width:832,height:832),xRadius:190,yRadius:190)
    ctx.setShadow(offset:CGSize(width:0,height:-12),blur:16,color:NSColor.black.withAlphaComponent(0.27).cgColor)
    NSColor.black.setFill();box.fill()
    ctx.setShadow(offset:.zero,blur:0,color:nil)
    func rgb(_ r:Int,_ g:Int,_ b:Int)->NSColor { NSColor(srgbRed:CGFloat(r)/255,green:CGFloat(g)/255,blue:CGFloat(b)/255,alpha:1) }
    NSGradient(starting:rgb(13,24,28),ending:rgb(32,57,57))!.draw(in:box,angle:90)
    rgb(66,93,91).setStroke();box.lineWidth=4;box.stroke()
    func band(_ pts:[(Int,Int)], _ a:NSColor, _ b:NSColor) {
        let p=NSBezierPath()
        for (i,xy) in pts.enumerated() {
            let pt=NSPoint(x:xy.0,y:xy.1)
            if i==0 {p.move(to:pt)} else {p.line(to:pt)}
        }
        p.close()
        NSGradient(starting:a,ending:b)!.draw(in:p,angle:80)
    }
    band([(210,537),(478,790),(624,790),(356,537)],rgb(71,206,180),rgb(201,255,230))
    band([(422,537),(650,752),(815,537),(670,537),(639,581),(592,537)],rgb(79,211,180),rgb(213,255,236))
    band([(210,487),(356,487),(624,234),(478,234)],rgb(35,108,109),rgb(87,216,181))
    band([(422,487),(592,487),(639,443),(670,487),(815,487),(650,272)],rgb(33,101,107),rgb(88,214,183))
    image.unlockFocus()
    let rep=NSBitmapImageRep(data:image.tiffRepresentation!)!
    let filename="icon_\(points)x\(points)"+(scale==2 ? "@2x":"")+".png"
    try rep.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent(filename))
 }
}
