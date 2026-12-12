
import AppKit
let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.translateBy(x: 0, y: S); ctx.scaleBy(x: 1, y: -1) // top-left origin
func c(_ h: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat((h>>16)&255)/255, green: CGFloat((h>>8)&255)/255, blue: CGFloat(h&255)/255, alpha: a) }
// background gradient
let bg = CGGradient(colorsSpace: cs, colors: [c(0x3A74F0), c(0x1438A0)] as CFArray, locations: [0,1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: S), options: [])
ctx.setLineCap(.round); ctx.setLineJoin(.round)
// page
ctx.saveGState()
ctx.translateBy(x: 512, y: 512); ctx.rotate(by: -6 * .pi/180); ctx.translateBy(x: -512, y: -512)
let page = CGRect(x: 190, y: 170, width: 600, height: 690)
ctx.setShadow(offset: CGSize(width: 10, height: 24), blur: 40, color: c(0x061A55, 0.55))
ctx.addPath(CGPath(roundedRect: page, cornerWidth: 48, cornerHeight: 48, transform: nil)); ctx.setFillColor(c(0xFFFDF6)); ctx.fillPath()
ctx.setShadow(offset: .zero, blur: 0, color: nil)
ctx.setStrokeColor(c(0xCFDBF4)); ctx.setLineWidth(9)
for y in stride(from: 340, through: 780, by: 110) { ctx.move(to: CGPoint(x: 250, y: CGFloat(y))); ctx.addLine(to: CGPoint(x: 730, y: CGFloat(y))) }
ctx.strokePath()
// handwriting scribbles (math-ish strokes sitting on lines)
ctx.setStrokeColor(c(0x283044)); ctx.setLineWidth(17)
func scribble(_ y: CGFloat, _ w: CGFloat) {
  ctx.move(to: CGPoint(x: 268, y: y-6)); ctx.addCurve(to: CGPoint(x: 330, y: y-6), control1: CGPoint(x: 285, y: y-50), control2: CGPoint(x: 315, y: y-50))
  ctx.addCurve(to: CGPoint(x: 392, y: y-30), control1: CGPoint(x: 345, y: y+30), control2: CGPoint(x: 375, y: y+6))
  ctx.move(to: CGPoint(x: 430, y: y-36)); ctx.addLine(to: CGPoint(x: 480, y: y-36))
  ctx.move(to: CGPoint(x: 430, y: y-16)); ctx.addLine(to: CGPoint(x: 480, y: y-16))
  ctx.move(to: CGPoint(x: 520, y: y-10)); ctx.addCurve(to: CGPoint(x: 520+w, y: y-12), control1: CGPoint(x: 540, y: y-52), control2: CGPoint(x: 500+w, y: y-48))
  ctx.strokePath()
}
scribble(326, 110); scribble(436, 150); scribble(546, 80)
// red tutor circle around the middle line
ctx.setStrokeColor(c(0xEC3A2F)); ctx.setLineWidth(20)
ctx.move(to: CGPoint(x: 252, y: 420))
ctx.addCurve(to: CGPoint(x: 700, y: 372), control1: CGPoint(x: 250, y: 360), control2: CGPoint(x: 600, y: 356))
ctx.addCurve(to: CGPoint(x: 700, y: 466), control1: CGPoint(x: 770, y: 396), control2: CGPoint(x: 770, y: 452))
ctx.addCurve(to: CGPoint(x: 262, y: 458), control1: CGPoint(x: 600, y: 490), control2: CGPoint(x: 330, y: 492))
ctx.addCurve(to: CGPoint(x: 290, y: 384), control1: CGPoint(x: 226, y: 440), control2: CGPoint(x: 240, y: 404))
ctx.strokePath()
ctx.restoreGState()
// pencil
ctx.saveGState()
ctx.translateBy(x: 690, y: 690); ctx.rotate(by: 40 * .pi/180)
ctx.setShadow(offset: CGSize(width: 8, height: 16), blur: 26, color: c(0x061A55, 0.5))
let body = CGRect(x: -44, y: -360, width: 88, height: 400)
let wood = CGGradient(colorsSpace: cs, colors: [c(0xE9A92A), c(0xFFD866), c(0xF2BC3C)] as CFArray, locations: [0,0.5,1])!
ctx.beginTransparencyLayer(auxiliaryInfo: nil)
ctx.saveGState(); ctx.addRect(body); ctx.clip(); ctx.drawLinearGradient(wood, start: CGPoint(x: -44, y: 0), end: CGPoint(x: 44, y: 0), options: []); ctx.restoreGState()
ctx.setFillColor(c(0xB8C1D1)); ctx.fill(CGRect(x: -44, y: -400, width: 88, height: 44))
ctx.addPath(CGPath(roundedRect: CGRect(x: -44, y: -470, width: 88, height: 84), cornerWidth: 22, cornerHeight: 22, transform: nil)); ctx.setFillColor(c(0xF38DA2)); ctx.fillPath()
ctx.setFillColor(c(0xB8C1D1)); ctx.fill(CGRect(x: -44, y: -404, width: 88, height: 50))
ctx.move(to: CGPoint(x: -44, y: 40)); ctx.addLine(to: CGPoint(x: 44, y: 40)); ctx.addLine(to: CGPoint(x: 0, y: 160)); ctx.closePath(); ctx.setFillColor(c(0xF4DDB5)); ctx.fillPath()
ctx.move(to: CGPoint(x: -15, y: 119)); ctx.addLine(to: CGPoint(x: 15, y: 119)); ctx.addLine(to: CGPoint(x: 0, y: 160)); ctx.closePath(); ctx.setFillColor(c(0x283044)); ctx.fillPath()
ctx.endTransparencyLayer()
ctx.restoreGState()
let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
