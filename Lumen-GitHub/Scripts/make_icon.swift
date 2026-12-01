// Renders the Lumen app icon (1024×1024 PNG) with Core Graphics.
// Black squircle with a white isometric line cube and a tilted orbit with a small satellite.
// Drawn in a 300×300 design grid (origin top left, y pointing down) that is mapped onto the
// standard macOS icon body (824×824 inside the 1024 canvas).
// With --windows the body fills almost the whole canvas and has no shadow (Windows icons).
import AppKit

let out = CommandLine.arguments[1]
let windowsStyle = CommandLine.arguments.contains("--windows")
let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)

// Body with the usual macOS drop shadow
let inset: CGFloat = windowsStyle ? 24 : 100
let body = CGRect(x: inset, y: inset, width: S - 2 * inset, height: S - 2 * inset)
let radius = body.width * 68 / 300
let bodyPath = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)
ctx.saveGState()
if !windowsStyle {
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.35))
}
ctx.addPath(bodyPath); ctx.setFillColor(black); ctx.fillPath()
ctx.restoreGState()

// Switch to the design grid: (0,0) = top left of the body, 300 units = body width, y down.
let k = body.width / 300
ctx.addPath(bodyPath); ctx.clip()
ctx.translateBy(x: body.minX, y: body.maxY)
ctx.scaleBy(x: k, y: -k)
ctx.setLineCap(.round); ctx.setLineJoin(.round)

// Orbit: ellipse around (150,160), radii 130×42, tilted by −18°.
let orbit = CGAffineTransform(translationX: 150, y: 160).rotated(by: -18 * .pi / 180).scaledBy(x: 130, y: 42)
func orbitArc(_ from: CGFloat, _ to: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.addArc(center: .zero, radius: 1, startAngle: from, endAngle: to, clockwise: false, transform: orbit)
    return p
}
let backArc = orbitArc(.pi, 2 * .pi)
let frontArc = orbitArc(0, .pi)

func stroke(_ path: CGPath, _ color: CGColor, _ width: CGFloat) {
    ctx.addPath(path); ctx.setStrokeColor(color); ctx.setLineWidth(width); ctx.strokePath()
}

// 1. Back half of the orbit (hidden behind the cube)
stroke(backArc, white, 9)

// 2. Cube: black fill hides the orbit, white outline and inner edges
let hexagon = CGMutablePath()
hexagon.addLines(between: [CGPoint(x: 150, y: 70), CGPoint(x: 219, y: 110), CGPoint(x: 219, y: 190),
                           CGPoint(x: 150, y: 230), CGPoint(x: 81, y: 190), CGPoint(x: 81, y: 110)])
hexagon.closeSubpath()
ctx.addPath(hexagon); ctx.setFillColor(black); ctx.fillPath()
stroke(hexagon, white, 12)
let inner = CGMutablePath()
inner.addLines(between: [CGPoint(x: 81, y: 110), CGPoint(x: 150, y: 150), CGPoint(x: 219, y: 110)])
inner.move(to: CGPoint(x: 150, y: 150)); inner.addLine(to: CGPoint(x: 150, y: 230))
stroke(inner, white, 12)

// 3. Front half of the orbit, with a black gap where it crosses the cube
ctx.saveGState()
var grow = CGAffineTransform(translationX: 150, y: 150).scaledBy(x: 1.1, y: 1.1).translatedBy(x: -150, y: -150)
ctx.addPath(hexagon.copy(using: &grow)!); ctx.clip()   // cube plus its outline
stroke(frontArc, black, 21)
ctx.restoreGState()
stroke(frontArc, white, 9)

// 4. Satellite on the orbit, also with a black gap
let dot = CGPoint(x: 253, y: 155)
ctx.addEllipse(in: CGRect(x: dot.x - 19, y: dot.y - 19, width: 38, height: 38)); ctx.setFillColor(black); ctx.fillPath()
ctx.addEllipse(in: CGRect(x: dot.x - 13, y: dot.y - 13, width: 26, height: 26)); ctx.setFillColor(white); ctx.fillPath()

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
