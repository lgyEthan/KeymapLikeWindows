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

// PNG representations in a modern ICNS container. This avoids requiring an
// IconServices session from iconutil during headless builds.
func bigEndianBytes(_ value: UInt32) -> Data {
    var bigEndian = value.bigEndian
    return withUnsafeBytes(of: &bigEndian) { Data($0) }
}

let representations = [
    ("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128),
    ("ic08", 256), ("ic09", 512), ("ic10", 1024),
    ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)
]
var body = Data()
for (tag, size) in representations {
    guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        fail("Could not allocate the \(size)-pixel icon.")
    }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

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
