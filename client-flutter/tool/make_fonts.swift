// Шрифты клиента из woff2-файлов нынешнего клиента: ttf (Flutter на Windows не читает woff2) и растровый набор эмодзи.
//
//   swiftc -O tool/make_fonts.swift -o /tmp/fonts
//   /tmp/fonts ttf <папка> .../noto-emoji-*.woff2          — распаковать woff2 в ttf
//   /tmp/fonts bitmap <ppem> <папка> .../noto-emoji-*.ttf  — растровый набор (sbix) для Windows
//   /tmp/fonts ios <ppem> <папка> .../noto-emoji-*.ttf     — он же для iPhone (client-flutter/ios/emoji)
//
// Зачем: Flutter на Windows не читает woff2 и не рисует COLRv1 и OpenType-SVG; растровые sbix рисует.
import CoreGraphics
import CoreText
import Foundation
import zlib

func be16(_ v: Int) -> Data { var x = UInt16(truncatingIfNeeded: v).bigEndian; return Data(bytes: &x, count: 2) }
func be32(_ v: Int) -> Data { var x = UInt32(truncatingIfNeeded: v).bigEndian; return Data(bytes: &x, count: 4) }
func u16(_ d: Data, _ o: Int) -> Int { Int(d[d.startIndex+o]) << 8 | Int(d[d.startIndex+o+1]) }
func u32(_ d: Data, _ o: Int) -> Int { u16(d, o) << 16 | u16(d, o+2) }
func sum(_ d: Data) -> Int {
  var p = [UInt8](d); while p.count % 4 != 0 { p.append(0) }
  var s: UInt32 = 0
  for i in stride(from: 0, to: p.count, by: 4) { s = s &+ (UInt32(p[i]) << 24 | UInt32(p[i+1]) << 16 | UInt32(p[i+2]) << 8 | UInt32(p[i+3])) }
  return Int(s)
}

/// Собирает sfnt из таблиц и проставляет контрольную сумму в head
func sfnt(_ source: [String: Data]) -> Data {
  var tables = source
  var head = tables["head"]!; head.replaceSubrange(head.startIndex+8..<head.startIndex+12, with: Data(count: 4)); tables["head"] = head
  let tags = tables.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
  let n = tags.count
  var es = 0; while (1 << (es + 1)) <= n { es += 1 }
  var out = be32(tables["CFF "] != nil ? 0x4F54544F : 0x00010000) + be16(n) + be16((1 << es) * 16) + be16(es) + be16(n * 16 - (1 << es) * 16)
  var at = 12 + 16 * n
  var body = Data(); var headAt = 0
  for tag in tags {
    let t = tables[tag]!
    out += tag.data(using: .ascii)! + be32(sum(t)) + be32(at) + be32(t.count)
    if tag == "head" { headAt = at }
    var padded = t; while padded.count % 4 != 0 { padded.append(0) }
    body += padded; at += padded.count
  }
  out += body
  out.replaceSubrange(headAt+8..<headAt+12, with: be32(Int(UInt32(0xB1B0AFBA) &- UInt32(sum(out)))))
  return out
}

/// woff2 → ttf: CoreText читает woff2 сам, берём у него уже разобранные таблицы
func unpack(_ path: String, into dir: String) throws {
  let data = try Data(contentsOf: URL(fileURLWithPath: path))
  guard let desc = CTFontManagerCreateFontDescriptorFromData(data as CFData) else { fatalError("не читается: \(path)") }
  let font = CTFontCreateWithFontDescriptor(desc, 16, nil)
  let array = CTFontCopyAvailableTables(font, [])!
  var tables: [String: Data] = [:]
  for i in 0..<CFArrayGetCount(array) {
    let tag = UInt32(truncatingIfNeeded: UInt(bitPattern: CFArrayGetValueAtIndex(array, i)))
    let name = String(bytes: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: tag >> $0) }, encoding: .ascii)!
    tables[name] = CTFontCopyTable(font, tag, [])! as Data
  }
  let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent + ".ttf"
  try sfnt(tables).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
  print(name)
}

/// 128 цветов на глаз не отличаются от оригинала (64 тоже почти, и набор был бы меньше ещё на 2,5 МБ)
let maxColors = 128

/// PNG с палитрой: картинки эмодзи почти плоские, а файл выходит в несколько раз меньше полноцветного.
/// На входе пиксели RGBA с умноженной прозрачностью.
func palettePNG(_ pixels: UnsafeMutablePointer<UInt8>, width: Int, height: Int, stride: Int) -> Data {
  var count: [UInt32: Int] = [:]
  var image = [UInt32](repeating: 0, count: width * height)
  for y in 0..<height {
    for x in 0..<width {
      let p = pixels + y * stride + x * 4
      let c = p[3] == 0 ? 0 : UInt32(p[0]) << 24 | UInt32(p[1]) << 16 | UInt32(p[2]) << 8 | UInt32(p[3])
      image[y * width + x] = c
      count[c, default: 0] += 1
    }
  }
  func channel(_ c: UInt32, _ i: Int) -> Int { Int(c >> (24 - 8 * i) & 255) }
  // Медианное сечение: делим самую «разношёрстную» группу цветов по самому широкому каналу
  struct Box { var colors: [UInt32]; var channel = 0; var score = 0 }
  func box(_ colors: [UInt32]) -> Box {
    var b = Box(colors: colors)
    var total = 0
    for c in colors { total += count[c]! }
    var widest = 0
    for i in 0..<4 {
      var lo = 255, hi = 0
      for c in colors { let v = channel(c, i); lo = min(lo, v); hi = max(hi, v) }
      if hi - lo > widest { widest = hi - lo; b.channel = i }
    }
    b.score = colors.count > 1 ? widest * total : 0
    return b
  }
  var boxes = [box(count.keys.filter { $0 != 0 }.sorted())]
  while boxes.count < maxColors - 1 {
    guard let i = boxes.indices.max(by: { boxes[$0].score < boxes[$1].score }), boxes[i].score > 0 else { break }
    let ch = boxes[i].channel
    let sorted = boxes[i].colors.sorted { channel($0, ch) < channel($1, ch) }
    let half = sorted.reduce(0) { $0 + count[$1]! } / 2
    var seen = 0, cut = 1
    for (k, c) in sorted.enumerated() { seen += count[c]!; if seen >= half { cut = max(1, min(k + 1, sorted.count - 1)); break } }
    boxes[i] = box(Array(sorted[..<cut]))
    boxes.append(box(Array(sorted[cut...])))
  }
  var palette: [[Int]] = [[0, 0, 0, 0]]  // нулевой цвет — прозрачный
  for b in boxes where !b.colors.isEmpty {
    var sum = [0, 0, 0, 0], total = 0
    for c in b.colors { let n = count[c]!; total += n; for i in 0..<4 { sum[i] += channel(c, i) * n } }
    palette.append(sum.map { ($0 + total / 2) / total })
  }
  var index: [UInt32: UInt8] = [0: 0]
  for c in count.keys where c != 0 {
    var best = 0, distance = Int.max
    for (k, p) in palette.enumerated() {
      var d = 0
      for i in 0..<4 { let v = channel(c, i) - p[i]; d += v * v }
      if d < distance { distance = d; best = k }
    }
    index[c] = UInt8(best)
  }
  var raw = [UInt8]()
  raw.reserveCapacity((width + 1) * height)
  for y in 0..<height { raw.append(0); for x in 0..<width { raw.append(index[image[y * width + x]]!) } }
  var length = compressBound(uLong(raw.count))
  var packed = [UInt8](repeating: 0, count: Int(length))
  precondition(compress2(&packed, &length, raw, uLong(raw.count), 9) == Z_OK)

  func chunk(_ tag: String, _ body: Data) -> Data {
    let t = tag.data(using: .ascii)! + body
    let crc = t.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt(t.count)) }
    return be32(body.count) + t + be32(Int(crc))
  }
  var colors = Data(), alphas = Data()
  for p in palette {
    for i in 0..<3 { colors.append(UInt8(p[3] == 0 ? 0 : min(255, (p[i] * 255 + p[3] / 2) / p[3]))) }  // в PNG прозрачность не умножена
    alphas.append(UInt8(p[3]))
  }
  return Data([137, 80, 78, 71, 13, 10, 26, 10]) + chunk("IHDR", be32(width) + be32(height) + Data([8, 3, 0, 0, 0]))
    + chunk("PLTE", colors) + chunk("tRNS", alphas) + chunk("IDAT", Data(packed[..<Int(length)])) + chunk("IEND", Data())
}

/// Размеры значка из sbix CoreText берёт из контура глифа, а он пустой: Flutter на iPhone отводил под картинку
/// нулевое место и не рисовал ничего. Здесь у каждого глифа с картинкой появляется контур из двух точек по углам
/// картинки — сам он ничего не закрашивает.
func boxes(_ tables: inout [String: Data], _ sizes: [Int: (width: Int, height: Int)], descent: Int, ppem: Int) {
  let units = u16(tables["head"]!, 18)
  let loca = tables["loca"]!, glyf = tables["glyf"]!, long = u16(tables["head"]!, 50) == 1
  func at(_ g: Int) -> Int { long ? u32(loca, 4 * g) : 2 * u16(loca, 2 * g) }
  var newGlyf = Data(), newLoca = Data()
  for g in 0..<u16(tables["maxp"]!, 4) {
    newLoca += be32(newGlyf.count)
    if let size = sizes[g] {
      let x = size.width * units / ppem, low = -descent * units / ppem, high = (size.height - descent) * units / ppem
      newGlyf += be16(1) + be16(0) + be16(low) + be16(x) + be16(high) + be16(1) + be16(0) + Data([1, 1])
      newGlyf += be16(0) + be16(x) + be16(low) + be16(high - low)
    } else {
      newGlyf += glyf.subdata(in: glyf.startIndex + at(g)..<glyf.startIndex + at(g + 1))
    }
    while newGlyf.count % 4 != 0 { newGlyf.append(0) }
  }
  newLoca += be32(newGlyf.count)
  var head = tables["head"]!
  head.replaceSubrange(head.startIndex + 50..<head.startIndex + 52, with: be16(1))
  tables["head"] = head; tables["glyf"] = newGlyf; tables["loca"] = newLoca
}

/// COLR → sbix: картинки цветных глифов рисует CoreText
func bitmap(_ path: String, ppem: Int, into dir: String, outlines: Bool = false) throws {
  let file = try Data(contentsOf: URL(fileURLWithPath: path))
  var tables: [String: Data] = [:]
  for i in 0..<u16(file, 4) {
    let r = 12 + 16 * i
    let tag = String(data: file.subdata(in: r..<r+4), encoding: .ascii)!
    tables[tag] = file.subdata(in: u32(file, r+8)..<u32(file, r+8) + u32(file, r+12))
  }
  let colr = tables["COLR"]!
  var bases = Set<Int>()
  for i in 0..<u16(colr, 2) { bases.insert(u16(colr, u32(colr, 4) + 6 * i)) }
  if u16(colr, 0) >= 1 {
    let list = u32(colr, 14)
    for i in 0..<u32(colr, list) { bases.insert(u16(colr, list + 4 + 6 * i)) }
  }
  let numGlyphs = u16(tables["maxp"]!, 4)
  let desc = CTFontManagerCreateFontDescriptorFromData(file as CFData)!
  let font = CTFontCreateWithFontDescriptor(desc, CGFloat(ppem), nil)
  let descent = Int(ceil(CTFontGetDescent(font)))
  let height = Int(ceil(CTFontGetAscent(font))) + descent
  var glyphData: [Data] = []
  var sizes: [Int: (width: Int, height: Int)] = [:]
  for g in 0..<numGlyphs {
    guard bases.contains(g) else { glyphData.append(Data()); continue }
    var glyph = CGGlyph(g)
    var advance = CGSize.zero
    CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
    let width = max(1, Int(ceil(advance.width)))
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    var position = CGPoint(x: 0, y: descent)
    CTFontDrawGlyphs(font, &glyph, &position, 1, ctx)
    let png = palettePNG(ctx.data!.assumingMemoryBound(to: UInt8.self), width: width, height: height, stride: ctx.bytesPerRow)
    // С контуром CoreText отсчитывает картинку от его нижнего края, без него — от базовой линии: спуск учитывается раз
    glyphData.append(be16(0) + be16(outlines ? 0 : -descent) + "png ".data(using: .ascii)! + png)
    sizes[g] = (width, height)
  }
  var strike = be16(ppem) + be16(72)
  var offset = 4 + 4 * (numGlyphs + 1)
  for d in glyphData { strike += be32(offset); offset += d.count }
  strike += be32(offset)
  for d in glyphData { strike += d }
  tables["sbix"] = be16(1) + be16(1) + be32(1) + be32(12) + strike
  tables["COLR"] = nil; tables["CPAL"] = nil
  if outlines { boxes(&tables, sizes, descent: descent, ppem: ppem) }
  let name = URL(fileURLWithPath: path).lastPathComponent.replacingOccurrences(of: "emoji", with: "bitmap")
  try sfnt(tables).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
  print(name, "глифов с картинкой", bases.count)
}

let args = Array(CommandLine.arguments.dropFirst())
if args.count >= 3, args[0] == "ttf" {
  for path in args.dropFirst(2) { try unpack(path, into: args[1]) }
} else if args.count >= 4, args[0] == "bitmap" || args[0] == "ios", let ppem = Int(args[1]) {
  for path in args.dropFirst(3) { try bitmap(path, ppem: ppem, into: args[2], outlines: args[0] == "ios") }
} else {
  print("запуск: ttf <папка> *.woff2 | bitmap|ios <ppem> <папка> *.ttf")
  exit(1)
}
