import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

func fail(_ message: String) -> Never {
    fputs(message + "\n", stderr)
    exit(1)
}

guard CommandLine.arguments.count == 3 else { fail("Usage: make-icon source.png destination.icns") }
let sourceURL = URL(fileURLWithPath: CommandLine.arguments[1])
let destinationURL = URL(fileURLWithPath: CommandLine.arguments[2])
guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
      CGImageSourceGetType(source) == UTType.png.identifier as CFString,
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
      image.width == image.height, image.width >= 1024,
      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
    fail("The app icon must be a readable square PNG at least 1024 pixels wide.")
}

func bigEndianBytes(_ value: UInt32) -> Data {
    var bigEndian = value.bigEndian
    return withUnsafeBytes(of: &bigEndian) { Data($0) }
}

// IconServices expects the same ARGB format as iconutil for small 1x icons.
// The format stores four straight-alpha channels, each in runs of literals.
func smallIconData(from context: CGContext) -> Data {
    guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else {
        fail("Could not read the small icon pixels.")
    }
    var data = Data("ARGB".utf8)
    for channel in [3, 0, 1, 2] {
        var plane = Data(capacity: context.width * context.height)
        for row in 0..<context.height {
            for column in 0..<context.width {
                let offset = row * context.bytesPerRow + column * 4
                let alpha = Int(pixels[offset + 3])
                var value = pixels[offset + channel]
                if channel != 3 && alpha > 0 {
                    value = UInt8(min(255, (Int(value) * 255 + alpha / 2) / alpha))
                }
                plane.append(value)
            }
        }
        for start in stride(from: 0, to: plane.count, by: 128) {
            let end = min(start + 128, plane.count)
            data.append(UInt8(end - start - 1))
            data.append(plane[start..<end])
        }
    }
    return data
}

let representations = [
    ("ic04", 16), ("ic05", 32), ("ic07", 128),
    ("ic08", 256), ("ic09", 512), ("ic10", 1024),
    ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)
]
let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
var body = Data()
for (tag, size) in representations {
    guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: bitmapInfo) else {
        fail("Could not allocate the \(size)-pixel icon.")
    }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

    if tag == "ic04" || tag == "ic05" {
        let data = smallIconData(from: context)
        body.append(Data(tag.utf8))
        body.append(bigEndianBytes(UInt32(data.count + 8)))
        body.append(data)
        continue
    }

    let data = NSMutableData()
    guard let resized = context.makeImage(),
          let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
        fail("Could not encode the \(size)-pixel icon.")
    }
    CGImageDestinationAddImage(destination, resized, nil)
    guard CGImageDestinationFinalize(destination) else { fail("Could not write the \(size)-pixel icon.") }
    body.append(Data(tag.utf8))
    body.append(bigEndianBytes(UInt32(data.length + 8)))
    body.append(data as Data)
}
var icon = Data("icns".utf8)
icon.append(bigEndianBytes(UInt32(body.count + 8)))
icon.append(body)
try icon.write(to: destinationURL, options: .atomic)
