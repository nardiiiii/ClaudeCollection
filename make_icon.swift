import AppKit

// Colori Claude
let terracotta = NSColor(red: 0xD9/255, green: 0x77/255, blue: 0x57/255, alpha: 1)   // #D97757
let crail      = NSColor(red: 0xC1/255, green: 0x5F/255, blue: 0x3C/255, alpha: 1)   // #C15F3C
let cream      = NSColor(red: 0xFA/255, green: 0xF9/255, blue: 0xF5/255, alpha: 1)   // #FAF9F5
let pampas     = NSColor(red: 0xF0/255, green: 0xEE/255, blue: 0xE6/255, alpha: 1)   // #F0EEE6

/// Disegna lo "spark" di Claude: raggi affusolati irregolari attorno a un centro.
func drawSpark(center c: CGPoint, radius r: CGFloat, color: NSColor) {
    color.setFill()
    // (angolo in gradi, lunghezza relativa, larghezza relativa)
    let rays: [(CGFloat, CGFloat, CGFloat)] = [
        (90, 1.00, 0.30), (123, 0.84, 0.27), (155, 0.97, 0.29), (188, 0.80, 0.27),
        (220, 1.00, 0.30), (252, 0.86, 0.27), (285, 0.96, 0.29), (318, 0.82, 0.27),
        (350, 1.00, 0.30), (22, 0.85, 0.27), (56, 0.93, 0.28),
    ]
    let inner = r * 0.16
    for (deg, len, wid) in rays {
        let a = deg * .pi / 180
        let dir = CGPoint(x: cos(a), y: sin(a))
        let nrm = CGPoint(x: -dir.y, y: dir.x)
        let L = r * len
        let wBase = r * wid * 0.5     // mezza larghezza vicino al centro
        let wTip = r * wid * 0.22     // mezza larghezza in punta (raggio arrotondato)
        let p = NSBezierPath()
        let b1 = CGPoint(x: c.x + dir.x*inner + nrm.x*wBase, y: c.y + dir.y*inner + nrm.y*wBase)
        let b2 = CGPoint(x: c.x + dir.x*inner - nrm.x*wBase, y: c.y + dir.y*inner - nrm.y*wBase)
        let tipC = CGPoint(x: c.x + dir.x*(L - wTip), y: c.y + dir.y*(L - wTip))
        let t1 = CGPoint(x: tipC.x + nrm.x*wTip, y: tipC.y + nrm.y*wTip)
        p.move(to: b1)
        p.line(to: t1)
        p.appendArc(withCenter: tipC, radius: wTip, startAngle: deg + 90, endAngle: deg - 90, clockwise: true)
        p.line(to: b2)
        p.close()
        p.fill()
    }
    NSBezierPath(ovalIn: NSRect(x: c.x - r*0.30, y: c.y - r*0.30, width: r*0.60, height: r*0.60)).fill()
}

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Sfondo: squircle crema stile macOS con leggera ombra
    let inset = s * 0.09
    let rect = NSRect(x: inset, y: inset, width: s - 2*inset, height: s - 2*inset)
    let bg = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow(); sh.shadowColor = NSColor.black.withAlphaComponent(0.25)
    sh.shadowBlurRadius = s * 0.025; sh.shadowOffset = NSSize(width: 0, height: -s * 0.01); sh.set()
    pampas.setFill(); bg.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: cream, ending: pampas)!.draw(in: bg, angle: -90)

    // Logo Claude al centro (leggermente spostato in basso a sinistra per lasciare spazio al +)
    drawSpark(center: CGPoint(x: s * 0.47, y: s * 0.46), radius: s * 0.28, color: terracotta)

    // Badge "+" in alto a destra
    let br = s * 0.12
    let bc = CGPoint(x: rect.maxX - br * 1.45, y: rect.maxY - br * 1.45)
    let badge = NSBezierPath(ovalIn: NSRect(x: bc.x - br, y: bc.y - br, width: br*2, height: br*2))
    cream.setFill()
    NSBezierPath(ovalIn: NSRect(x: bc.x - br*1.18, y: bc.y - br*1.18, width: br*2.36, height: br*2.36)).fill()
    crail.setFill(); badge.fill()
    let arm = br * 0.55, th = br * 0.26
    cream.setFill()
    NSBezierPath(roundedRect: NSRect(x: bc.x - arm, y: bc.y - th/2, width: arm*2, height: th), xRadius: th/2, yRadius: th/2).fill()
    NSBezierPath(roundedRect: NSRect(x: bc.x - th/2, y: bc.y - arm, width: th, height: arm*2), xRadius: th/2, yRadius: th/2).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for px in [16, 32, 64, 128, 256, 512, 1024] {
    if px <= 512 { try! render(px).write(to: URL(fileURLWithPath: "\(set)/icon_\(px)x\(px).png")) }
    if px >= 32 { try! render(px).write(to: URL(fileURLWithPath: "\(set)/icon_\(px/2)x\(px/2)@2x.png")) }
}
if CommandLine.arguments.count > 1 { try! render(512).write(to: URL(fileURLWithPath: CommandLine.arguments[1])) }
