// Usage: cutout <in.jpg> <out.png> <maxHeightPx>
// Removes the plain white background around a drawing (flood fill from the edges),
// softens the outline edge against transparency, crops, and scales down.
import AppKit
let a = CommandLine.arguments
guard let src = NSImage(contentsOfFile: a[1]), let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else { fatalError("can't read") }
let w = cg.width, h = cg.height
var px = [UInt8](repeating: 0, count: w * h * 4)
let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
func lum(_ i: Int) -> Int { (Int(px[i*4]) + Int(px[i*4+1]) + Int(px[i*4+2])) / 3 }
var bg = [Bool](repeating: false, count: w * h)
var stack: [Int] = []
for x in 0..<w { stack.append(x); stack.append((h-1)*w + x) }
for y in 0..<h { stack.append(y*w); stack.append(y*w + w-1) }
while let i = stack.popLast() {
    if bg[i] || lum(i) < 228 { continue }
    bg[i] = true
    let x = i % w, y = i / w
    if x > 0 { stack.append(i-1) }; if x < w-1 { stack.append(i+1) }
    if y > 0 { stack.append(i-w) }; if y < h-1 { stack.append(i+w) }
}
// distance (in px, up to 3) from background, for edge softening
var dist = [Int](repeating: 99, count: w * h)
for i in 0..<(w*h) where bg[i] { dist[i] = 0 }
for d in 1...3 {
    for i in 0..<(w*h) where dist[i] == 99 {
        let x = i % w, y = i / w
        let n = [x > 0 ? i-1 : i, x < w-1 ? i+1 : i, y > 0 ? i-w : i, y < h-1 ? i+w : i]
        if n.contains(where: { dist[$0] == d-1 }) { dist[i] = d }
    }
}
var minX = w, minY = h, maxX = 0, maxY = 0
for i in 0..<(w*h) {
    let x = i % w, y = i / w
    if bg[i] { px[i*4] = 0; px[i*4+1] = 0; px[i*4+2] = 0; px[i*4+3] = 0; continue }
    if dist[i] <= 3 {
        // un-blend from white: lighter edge pixels become partly transparent ink
        let l = Double(lum(i))
        let alpha = max(0, min(1, (255 - l) / (255 - 40)))
        let al = dist[i] == 3 ? max(alpha, 0.85) : alpha
        if al < 0.03 { px[i*4+3] = 0; px[i*4] = 0; px[i*4+1] = 0; px[i*4+2] = 0; continue }
        for c in 0..<3 {
            let v = Double(px[i*4+c])
            let un = (v - 255 * (1 - al)) / al
            px[i*4+c] = UInt8(max(0, min(255, un * al)))  // premultiplied
        }
        px[i*4+3] = UInt8(al * 255)
    }
    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
}
let out = ctx.makeImage()!.cropping(to: CGRect(x: minX - 4, y: minY - 4, width: maxX - minX + 9, height: maxY - minY + 9))!
let maxH = Int(a[3])!
let scale = min(1, Double(maxH) / Double(out.height))
let ow = Int(Double(out.width) * scale), oh = Int(Double(out.height) * scale)
let c2 = CGContext(data: nil, width: ow, height: oh, bitsPerComponent: 8, bytesPerRow: 0,
                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
c2.interpolationQuality = .high
c2.draw(out, in: CGRect(x: 0, y: 0, width: ow, height: oh))
let rep = NSBitmapImageRep(cgImage: c2.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
print("wrote \(a[2]) \(ow)x\(oh)")
