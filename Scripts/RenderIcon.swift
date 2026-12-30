import AppKit

// First render Design/FitLockIcon.svg with qlmanage -t -s 1024 -o /tmp/FitLock-icon.
// Then pass its PNG and the app asset destination to this script to strip alpha losslessly.
let source = URL(fileURLWithPath: CommandLine.arguments[1])
let destination = URL(fileURLWithPath: CommandLine.arguments[2])
let image = NSImage(contentsOf: source)!
var rect = CGRect(x: 0, y: 0, width: 1024, height: 1024)
let original = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)!
let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8,
    bytesPerRow: 1024 * 4, space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.draw(original, in: rect)
let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
try png.write(to: destination)
