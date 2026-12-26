// Сверка дизайна наложением: снимок нынешнего клиента и снимок нового, одного размера.
//   swiftc -O tool/design_diff.swift -o /tmp/design_diff && /tmp/design_diff эталон.png новый.png разница.png
// Печатает долю заметно отличающихся точек; в картинке разницы они красные поверх бледного эталона.
import CoreGraphics
import Foundation
import ImageIO

func load(_ path: String) -> (CGImage, [UInt8]) {
  let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
  let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
  var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
  let context = CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
  return (image, pixels)
}

let args = CommandLine.arguments
let (a, first) = load(args[1])
let (b, second) = load(args[2])
guard a.width == b.width, a.height == b.height else {
  print("разный размер: \(a.width)×\(a.height) и \(b.width)×\(b.height)")
  exit(1)
}
var out = [UInt8](repeating: 255, count: first.count)
var different = 0
for i in stride(from: 0, to: first.count, by: 4) {
  let delta = max(abs(Int(first[i]) - Int(second[i])), abs(Int(first[i + 1]) - Int(second[i + 1])), abs(Int(first[i + 2]) - Int(second[i + 2])))
  if delta > 24 {
    different += 1
    out[i] = 230; out[i + 1] = 30; out[i + 2] = 30
  } else {
    for k in 0..<3 { out[i + k] = UInt8(170 + Int(first[i + k]) / 3) }
  }
}
let context = CGContext(data: &out, width: a.width, height: a.height, bitsPerComponent: 8, bytesPerRow: a.width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let target = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[3]) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(target, context.makeImage()!, nil)
CGImageDestinationFinalize(target)
print(String(format: "отличается %.2f%% точек", Double(different) * 100 / Double(a.width * a.height)))
