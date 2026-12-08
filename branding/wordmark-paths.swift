import CoreGraphics
import CoreText
import Foundation

guard CommandLine.arguments.count == 2 else {
    fatalError("Usage: swift branding/wordmark-paths.swift branding/sources")
}

let name = "Lean Memo"
let fontName = "HelveticaNeue-Bold"
let font = CTFontCreateWithName(fontName as CFString, 32, nil)
let characters = Array(name.utf16)
var glyphs = Array(repeating: CGGlyph(), count: characters.count)
guard CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count) else {
    fatalError("Could not map the Lean Memo wordmark to CoreText glyphs")
}

var advances = Array(repeating: CGSize.zero, count: glyphs.count)
CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, glyphs.count)
var origin = 0.0
var commands = [String]()

for (glyph, advance) in zip(glyphs, advances) {
    var transform = CGAffineTransform(translationX: origin, y: 0)
    CTFontCreatePathForGlyph(font, glyph, &transform)?.applyWithBlock { item in
        let element = item.pointee
        let operation: (String, Int)
        switch element.type {
        case .moveToPoint: operation = ("M", 1)
        case .addLineToPoint: operation = ("L", 1)
        case .addQuadCurveToPoint: operation = ("Q", 2)
        case .addCurveToPoint: operation = ("C", 3)
        case .closeSubpath: operation = ("Z", 0)
        @unknown default: fatalError("Unsupported Core Graphics path operation")
        }

        let points = (0..<operation.1).map { index in
            let point = element.points[index]
            return String(
                format: "%.3f %.3f",
                locale: Locale(identifier: "en_US_POSIX"),
                Double(point.x),
                Double(point.y)
            )
        }
        commands.append(operation.0 + points.joined(separator: " "))
    }
    origin += advance.width - 0.55
}

let outlines = [name: ["font": fontName, "size": 32, "width": origin, "path": commands.joined(separator: " ")]]
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let data = try JSONSerialization.data(withJSONObject: outlines, options: [.prettyPrinted, .sortedKeys])
try data.write(to: output.appendingPathComponent("wordmark-outlines.json"))
