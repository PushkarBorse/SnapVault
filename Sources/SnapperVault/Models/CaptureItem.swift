import Foundation
import CoreGraphics
import SwiftUI

enum CaptureMode: String, Codable, CaseIterable {
    case region = "Region"
    case fullScreen = "Full Screen"
    case scroll = "Scroll Capture"
}

enum AnnotationTool: String, CaseIterable, Identifiable {
    case select = "Select"
    case rectangle = "Box"
    case arrow = "Arrow"
    case highlighter = "Highlight"
    case text = "Text"
    case blur = "Blur"
    case crop = "Crop"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .select: return "cursorarrow"
        case .rectangle: return "rectangle"
        case .arrow: return "arrow.up.right"
        case .highlighter: return "highlighter"
        case .text: return "textformat"
        case .blur: return "eye.slash"
        case .crop: return "crop"
        }
    }

    var shortcutHint: String {
        switch self {
        case .select: return "V"
        case .rectangle: return "R"
        case .arrow: return "A"
        case .highlighter: return "H"
        case .text: return "T"
        case .blur: return "B"
        case .crop: return "C"
        }
    }
}

struct CodableColor: Codable, Equatable, Hashable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    static let red = CodableColor(red: 0.94, green: 0.22, blue: 0.22, alpha: 1.0)
    static let orange = CodableColor(red: 0.98, green: 0.52, blue: 0.12, alpha: 1.0)
    static let yellow = CodableColor(red: 0.98, green: 0.84, blue: 0.14, alpha: 1.0)
    static let green = CodableColor(red: 0.18, green: 0.78, blue: 0.36, alpha: 1.0)
    static let blue = CodableColor(red: 0.16, green: 0.52, blue: 0.98, alpha: 1.0)
    static let white = CodableColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    static let black = CodableColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1.0)

    static let presets: [CodableColor] = [.red, .orange, .yellow, .green, .blue, .white, .black]

    var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}

/// Normalized coordinates in [0, 1] relative to the uncropped image dimensions,
/// with origin at top-left (y increases downward) to match SwiftUI layout.
struct NormalizedPoint: Codable, Equatable, Hashable {
    var x: Double
    var y: Double

    func toPixelPoint(imageSize: CGSize) -> CGPoint {
        CGPoint(x: x * imageSize.width, y: y * imageSize.height)
    }

    static func fromPixelPoint(_ pt: CGPoint, imageSize: CGSize) -> NormalizedPoint {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return NormalizedPoint(x: 0, y: 0)
        }
        return NormalizedPoint(
            x: max(0, min(1, pt.x / imageSize.width)),
            y: max(0, min(1, pt.y / imageSize.height))
        )
    }
}

struct NormalizedRect: Codable, Equatable, Hashable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var minX: Double { x }
    var minY: Double { y }
    var maxX: Double { x + width }
    var maxY: Double { y + height }

    var isValid: Bool {
        width > 0.005 && height > 0.005
    }

    static func from(start: NormalizedPoint, end: NormalizedPoint) -> NormalizedRect {
        let minX = min(start.x, end.x)
        let minY = min(start.y, end.y)
        let maxX = max(start.x, end.x)
        let maxY = max(start.y, end.y)
        return NormalizedRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    func toPixelRect(imageSize: CGSize) -> CGRect {
        CGRect(
            x: x * imageSize.width,
            y: y * imageSize.height,
            width: width * imageSize.width,
            height: height * imageSize.height
        )
    }
}

enum BlurStyle: String, Codable, CaseIterable, Identifiable {
    case gaussian = "Blur"
    case pixelate = "Pixelate"

    var id: String { rawValue }
}

enum AnnotationKind: String, Codable {
    case rectangle
    case arrow
    case highlighter
    case text
    case blur
}

struct Annotation: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var kind: AnnotationKind
    var start: NormalizedPoint
    var end: NormalizedPoint
    var color: CodableColor
    /// Line width as a fraction of the image's shorter side (default ~0.006), or direct pixel baseline scaled on render.
    var lineWidth: Double
    var text: String = ""
    var blurStyle: BlurStyle? = nil
    var blurIntensity: Double? = nil

    var effectiveBlurStyle: BlurStyle {
        blurStyle ?? .gaussian
    }

    var effectiveBlurIntensity: Double {
        blurIntensity ?? 24.0
    }

    var boundingRect: NormalizedRect {
        NormalizedRect.from(start: start, end: end)
    }
}

struct CaptureItem: Identifiable, Codable, Equatable {
    var id: UUID
    var createdAt: Date
    var title: String
    var mode: CaptureMode
    var pixelWidth: Int
    var pixelHeight: Int
    var annotations: [Annotation]
    var cropRect: NormalizedRect?
    /// Clean human-readable filename stored directly in ~/Pictures/SnapperVault/ (e.g. "Region 2026-12-17 23.06.37.png").
    var displayFilename: String? = nil

    var visibleFilename: String { displayFilename ?? "\(id.uuidString).png" }
    var metaOriginalFilename: String { "\(id.uuidString)_original.png" }
    var metadataFilename: String { "\(id.uuidString).json" }

    // Legacy v0.1–v0.4 filenames used during automatic migration
    var originalFilename: String { "\(id.uuidString).png" }
    var renderedFilename: String { "\(id.uuidString)_edited.png" }

    var hasEdits: Bool {
        !annotations.isEmpty || cropRect != nil
    }
}
