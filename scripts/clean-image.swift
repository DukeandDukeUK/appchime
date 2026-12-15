// Makes published pictures safe to share: converts to sRGB, optionally resizes, and writes a PNG or
// JPEG that carries no ICC profile, Exif, XMP or other metadata (a display's ICC profile can hold its
// serial number). A picture without an alpha channel is written without one. Also checks files that
// are already written.
//
//   clean-image <in> <out.png|out.jpg> [--width N] [--quality 0.0-1.0]
//   clean-image --verify <file>...      lists every PNG chunk / JPEG segment; fails on anything else
//
// Allowed in a PNG: IHDR, sRGB, IDAT, IEND. Allowed in a JPEG: SOI, APP0 (JFIF), DQT, SOF, DHT, DRI,
// SOS + image data, EOI. Neither may contain the bytes mmod, iCCP, ICC_PROFILE, Exif or xmpmeta.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }

// MARK: PNG

func crc32(_ bytes: [UInt8]) -> UInt32 {
    var table = [UInt32](repeating: 0, count: 256)
    for i in 0..<256 {
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        table[i] = c
    }
    var c: UInt32 = 0xFFFFFFFF
    for b in bytes { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
    return c ^ 0xFFFFFFFF
}
func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

func pngChunks(_ d: [UInt8]) -> [(type: String, data: ArraySlice<UInt8>)] {
    guard d.count > 8, Array(d[0..<8]) == pngSignature else { fail("not a PNG") }
    var out: [(String, ArraySlice<UInt8>)] = []
    var i = 8
    while i + 12 <= d.count {
        let len = Int(d[i]) << 24 | Int(d[i + 1]) << 16 | Int(d[i + 2]) << 8 | Int(d[i + 3])
        let type = String(bytes: d[(i + 4)..<(i + 8)], encoding: .ascii) ?? "????"
        guard i + 12 + len <= d.count else { fail("truncated PNG chunk \(type)") }
        out.append((type, d[(i + 8)..<(i + 8 + len)]))
        i += 12 + len
        if type == "IEND" { break }
    }
    if i != d.count { fail("bytes after IEND") }
    return out
}
func chunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
    let t = Array(type.utf8)
    return be32(UInt32(data.count)) + t + data + be32(crc32(t + data))
}
/// Keeps only IHDR, IDAT and IEND, and adds an sRGB chunk (perceptual) after IHDR.
func stripPNG(_ d: [UInt8]) -> [UInt8] {
    var out = pngSignature
    for c in pngChunks(d) {
        switch c.type {
        case "IHDR": out += chunk("IHDR", Array(c.data)); out += chunk("sRGB", [0])
        case "IDAT", "IEND": out += chunk(c.type, Array(c.data))
        default: break
        }
    }
    return out
}

// MARK: JPEG

struct Segment { var marker: UInt8; var bytes: ArraySlice<UInt8> }   // bytes = whole segment incl. FF marker
func jpegSegments(_ d: [UInt8]) -> [Segment] {
    guard d.count > 4, d[0] == 0xFF, d[1] == 0xD8 else { fail("not a JPEG") }
    var out = [Segment(marker: 0xD8, bytes: d[0..<2])]
    var i = 2
    while i + 2 <= d.count {
        guard d[i] == 0xFF else { fail("bad JPEG marker at \(i)") }
        let m = d[i + 1]
        if m == 0xD9 { out.append(Segment(marker: m, bytes: d[i..<(i + 2)])); i += 2; break }
        guard i + 4 <= d.count else { fail("truncated JPEG segment") }
        let len = Int(d[i + 2]) << 8 | Int(d[i + 3])
        var end = i + 2 + len
        if m == 0xDA {
            // Entropy-coded data runs to the next marker that isn't a stuffed byte or a restart marker.
            var j = end
            while j + 1 < d.count {
                if d[j] == 0xFF, d[j + 1] != 0x00, !(0xD0...0xD7).contains(d[j + 1]) { break }
                j += 1
            }
            end = j
        }
        guard end <= d.count else { fail("truncated JPEG segment") }
        out.append(Segment(marker: m, bytes: d[i..<end]))
        i = end
    }
    if i != d.count { fail("bytes after EOI") }
    return out
}
let jfif: [UInt8] = [0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00]
let jpegKeep: Set<UInt8> = [0xD8, 0xDB, 0xC0, 0xC1, 0xC2, 0xC4, 0xDD, 0xDA, 0xD9]
/// Keeps SOI, a plain JFIF APP0, quantisation/Huffman tables, frame, restart interval, scans and EOI.
func stripJPEG(_ d: [UInt8]) -> [UInt8] {
    var out: [UInt8] = []
    for s in jpegSegments(d) where jpegKeep.contains(s.marker) {
        out += s.bytes
        if s.marker == 0xD8 { out += jfif }
    }
    return out
}

// MARK: verify

let forbidden = ["mmod", "iCCP", "ICC_PROFILE", "Exif", "xmpmeta", "eXIf", "iTXt", "tEXt", "zTXt", "dsec", "desc"]
func contains(_ d: [UInt8], _ needle: String) -> Bool {
    let n = Array(needle.utf8)
    guard d.count >= n.count else { return false }
    var i = 0
    while i <= d.count - n.count {
        if d[i] == n[0], Array(d[i..<(i + n.count)]) == n { return true }
        i += 1
    }
    return false
}
func verify(_ path: String) -> Bool {
    guard let data = FileManager.default.contents(atPath: path) else { print("FAIL \(path): unreadable"); return false }
    let d = [UInt8](data)
    var ok = true
    var listing: [String] = []
    if d.starts(with: pngSignature) {
        let allowed: Set<String> = ["IHDR", "sRGB", "IDAT", "IEND"]
        var idat = 0
        for c in pngChunks(d) {
            if c.type == "IDAT" { idat += 1; continue }
            if idat > 0 { listing.append("IDAT×\(idat)"); idat = 0 }
            listing.append(c.type)
            if !allowed.contains(c.type) { ok = false }
        }
    } else if d.starts(with: [0xFF, 0xD8]) {
        let names: [UInt8: String] = [0xD8: "SOI", 0xD9: "EOI", 0xDA: "SOS", 0xDB: "DQT", 0xC0: "SOF0", 0xC1: "SOF1",
                                       0xC2: "SOF2", 0xC4: "DHT", 0xDD: "DRI"]
        for s in jpegSegments(d) {
            if s.marker == 0xE0 {
                let isJFIF = s.bytes.count == jfif.count && Array(s.bytes) == jfif
                listing.append(isJFIF ? "APP0(JFIF)" : "APP0(other)")
                if !isJFIF { ok = false }
            } else if let n = names[s.marker] { listing.append(n) }
            else { listing.append(String(format: "FF%02X", s.marker)); ok = false }
        }
    } else { print("FAIL \(path): not PNG or JPEG"); return false }
    // The words checked are metadata markers; a JPEG's entropy-coded data could in theory contain one by
    // chance, so check the headers of a JPEG and the whole of a PNG (compressed IDAT is excluded there).
    var headerBytes = d
    if d.starts(with: pngSignature) {
        headerBytes = pngChunks(d).filter { $0.type != "IDAT" }.flatMap { Array($0.type.utf8) + Array($0.data) }
    } else {
        headerBytes = jpegSegments(d).filter { $0.marker != 0xDA }.flatMap { Array($0.bytes) }
            + jpegSegments(d).filter { $0.marker == 0xDA }.flatMap { s -> [UInt8] in
                let len = Int(s.bytes[s.bytes.startIndex + 2]) << 8 | Int(s.bytes[s.bytes.startIndex + 3])
                return Array(s.bytes.prefix(2 + len))
            }
    }
    let hits = forbidden.filter { contains(headerBytes, $0) }
    let wholeHits = ["mmod", "iCCP", "ICC_PROFILE", "Exif", "xmpmeta"].filter { contains(d, $0) }
    if !hits.isEmpty { ok = false }
    print("\(ok ? "OK  " : "FAIL") \(path): \(listing.joined(separator: " "))"
          + (hits.isEmpty ? "" : "  forbidden in headers: \(hits)")
          + (wholeHits.isEmpty ? "" : "  (found anywhere in the file: \(wholeHits))"))
    return ok && wholeHits.isEmpty
}

// MARK: convert

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--verify" {
    let results = args.dropFirst().map(verify)
    exit(results.allSatisfy { $0 } && !results.isEmpty ? 0 : 1)
}
guard args.count >= 2 else { fail("usage: clean-image <in> <out.png|out.jpg> [--width N] [--quality q]  |  --verify <file>...") }
let input = URL(fileURLWithPath: args[0]), output = URL(fileURLWithPath: args[1])
var width: Int?
var quality = 0.86
var k = 2
while k < args.count {
    switch args[k] {
    case "--width": width = Int(args[k + 1]); k += 2
    case "--quality": quality = Double(args[k + 1]) ?? quality; k += 2
    default: fail("unknown option \(args[k])")
    }
}
guard let src = CGImageSourceCreateWithURL(input as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
else { fail("cannot read \(input.path)") }
let isJPEG = ["jpg", "jpeg"].contains(output.pathExtension.lowercased())
let w = width ?? image.width
let h = Int((Double(image.height) * Double(w) / Double(image.width)).rounded())
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
// Drawing into an sRGB context converts from whatever profile the input carried.
// A picture without an alpha channel stays without one (a PNG with no transparency).
let opaque = isJPEG || [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                          bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : CGImageAlphaInfo.premultipliedLast).rawValue)
else { fail("cannot make sRGB context") }
ctx.interpolationQuality = .high
if isJPEG { ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
guard let converted = ctx.makeImage() else { fail("cannot draw") }
let encoded = NSMutableData()
guard let dest = CGImageDestinationCreateWithData(encoded, (isJPEG ? UTType.jpeg : UTType.png).identifier as CFString, 1, nil)
else { fail("cannot encode") }
CGImageDestinationAddImage(dest, converted, (isJPEG ? [kCGImageDestinationLossyCompressionQuality: quality] : [:]) as CFDictionary)
guard CGImageDestinationFinalize(dest) else { fail("cannot encode") }
let raw = [UInt8](encoded as Data)
let clean = isJPEG ? stripJPEG(raw) : stripPNG(raw)
do { try Data(clean).write(to: output, options: .atomic) } catch { fail("cannot write \(output.path)") }
guard verify(output.path) else { fail("verification failed for \(output.path)") }
