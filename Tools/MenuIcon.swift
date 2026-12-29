import AppKit
// A monochrome input-source mark made of four pen strokes and a speech tail.
let pixels = 40
guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,
    bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
      let graphics = NSGraphicsContext(bitmapImageRep:bitmap) else { exit(1) }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = graphics
NSColor.black.setStroke()
let outline = NSBezierPath(roundedRect:NSRect(x:3.5,y:6.5,width:33,height:30),xRadius:7,yRadius:7)
outline.lineWidth = 3
outline.stroke()
let p = NSBezierPath()
p.lineWidth = 3
p.lineCapStyle = .round
for (x,h) in [(11,6),(17,16),(23,10),(29,5)] {
    p.move(to:NSPoint(x:CGFloat(x),y:21-CGFloat(h)/2))
    p.line(to:NSPoint(x:CGFloat(x),y:21+CGFloat(h)/2))
}
p.move(to:NSPoint(x:15,y:6.5))
p.line(to:NSPoint(x:10,y:2.5))
p.stroke()
NSGraphicsContext.restoreGraphicsState()
bitmap.size = NSSize(width:20,height:20)
try bitmap.tiffRepresentation!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
