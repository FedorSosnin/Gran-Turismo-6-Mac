// Draws the app icon (a plain "GT6" badge, no third-party artwork) as a 1024x1024 PNG.
// Usage: swift make_icon.swift out.png
import AppKit

let size = 1024.0
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGradient(colors: [NSColor(red: 0.10, green: 0.13, blue: 0.20, alpha: 1),
                    NSColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 1)])!.draw(in: shape, angle: -90)
// A racing stripe
NSColor(red: 0.86, green: 0.12, blue: 0.16, alpha: 1).setFill()
NSBezierPath(rect: NSRect(x: 100, y: 330, width: 824, height: 26)).fill()
NSColor(white: 1, alpha: 0.9).setFill()
NSBezierPath(rect: NSRect(x: 100, y: 300, width: 824, height: 10)).fill()
let style = NSMutableParagraphStyle(); style.alignment = .center
func draw(_ s: String, _ font: NSFont, _ y: Double, _ color: NSColor) {
    let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style, .kern: 4]
    NSAttributedString(string: s, attributes: a).draw(in: NSRect(x: 100, y: y, width: 824, height: 340))
}
draw("GT6", NSFont.systemFont(ofSize: 300, weight: .heavy).italic, 420, .white)
draw("FOR MAC", NSFont.systemFont(ofSize: 92, weight: .semibold), 150, NSColor(white: 0.75, alpha: 1))
img.unlockFocus()

extension NSFont {
    var italic: NSFont { NSFontManager.shared.convert(self, toHaveTrait: .italicFontMask) }
}
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
