import AppKit
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers

enum ImageRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Renders the base CGImage with all annotations and optional crop applied.
    /// Returns a full-resolution CGImage ready for PNG export or clipboard copy.
    static func render(baseImage: CGImage, item: CaptureItem) -> CGImage {
        let fullWidth = baseImage.width
        let fullHeight = baseImage.height
        let imageSize = CGSize(width: fullWidth, height: fullHeight)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: fullWidth,
            height: fullHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return baseImage
        }

        // Draw original image (CGContext origin is bottom-left).
        ctx.draw(baseImage, in: CGRect(origin: .zero, size: imageSize))

        // Flip coordinate system to top-left origin so NormalizedPoint maps 1:1 with SwiftUI.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(fullHeight))
        ctx.scaleBy(x: 1.0, y: -1.0)

        let scaleBase = max(1.0, min(imageSize.width, imageSize.height) / 800.0)

        for annotation in item.annotations {
            draw(annotation: annotation, in: ctx, baseImage: baseImage, imageSize: imageSize, scaleBase: scaleBase)
        }

        ctx.restoreGState()

        guard let annotated = ctx.makeImage() else {
            return baseImage
        }

        // Apply crop if present.
        if let crop = item.cropRect, crop.isValid {
            let cropPx = CGRect(
                x: floor(crop.x * CGFloat(fullWidth)),
                y: floor(crop.y * CGFloat(fullHeight)),
                width: max(1, floor(crop.width * CGFloat(fullWidth))),
                height: max(1, floor(crop.height * CGFloat(fullHeight)))
            ).intersection(CGRect(origin: .zero, size: imageSize))

            if !cropPx.isEmpty, let cropped = annotated.cropping(to: cropPx) {
                return cropped
            }
        }

        return annotated
    }

    static func pngData(from cgImage: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
    }

    static func encode(_ cgImage: CGImage, as format: ExportFormat, quality: Double = 0.9) -> Data? {
        switch format {
        case .png:
            return pngData(from: cgImage)
        case .jpeg:
            let opaque = flattenOntoWhite(cgImage) ?? cgImage
            return encodeWithImageIO(opaque, type: .jpeg, quality: quality)
        case .webp:
            return encodeWithImageIO(cgImage, type: .webP, quality: quality)
        case .pdf:
            return pdfData(from: cgImage)
        }
    }

    private static func encodeWithImageIO(_ cgImage: CGImage, type: UTType, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            return nil
        }
        let clamped = min(1.0, max(0.1, quality))
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: clamped
        ]
        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static func flattenOntoWhite(_ cgImage: CGImage) -> CGImage? {
        let width = cgImage.width
        let height = cgImage.height
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return nil
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(rect)
        ctx.draw(cgImage, in: rect)
        return ctx.makeImage()
    }

    private static func pdfData(from cgImage: CGImage) -> Data? {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data) else { return nil }
        // Use 0.5x point scale so Retina 2x captures display at natural 1:1 size with full resolution.
        var mediaBox = CGRect(
            x: 0,
            y: 0,
            width: max(1, CGFloat(cgImage.width) / 2.0),
            height: max(1, CGFloat(cgImage.height) / 2.0)
        )
        guard let pdfCtx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return nil
        }
        pdfCtx.beginPDFPage(nil)
        pdfCtx.draw(cgImage, in: mediaBox)
        pdfCtx.endPDFPage()
        pdfCtx.closePDF()
        return data as Data
    }

    private static func draw(
        annotation: Annotation,
        in ctx: CGContext,
        baseImage: CGImage,
        imageSize: CGSize,
        scaleBase: CGFloat
    ) {
        let startPt = annotation.start.toPixelPoint(imageSize: imageSize)
        let endPt = annotation.end.toPixelPoint(imageSize: imageSize)
        let stroke = max(2.0, CGFloat(annotation.lineWidth) * scaleBase)

        ctx.saveGState()
        defer { ctx.restoreGState() }

        switch annotation.kind {
        case .rectangle:
            let rect = annotation.boundingRect.toPixelRect(imageSize: imageSize)
            let radius = min(10.0 * scaleBase, min(rect.width, rect.height) * 0.15)
            let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.setStrokeColor(annotation.color.cgColor)
            ctx.setLineWidth(stroke)
            ctx.addPath(path)
            ctx.strokePath()

        case .arrow:
            drawArrow(in: ctx, from: startPt, to: endPt, color: annotation.color.cgColor, lineWidth: stroke)

        case .highlighter:
            let rect = annotation.boundingRect.toPixelRect(imageSize: imageSize)
            ctx.setFillColor(annotation.color.cgColor.copy(alpha: 0.36) ?? annotation.color.cgColor)
            ctx.setBlendMode(.multiply)
            ctx.fill(rect)

        case .blur:
            let rect = annotation.boundingRect.toPixelRect(imageSize: imageSize)
            drawRedactedRegion(
                in: ctx,
                baseImage: baseImage,
                topLeftRect: rect,
                imageSize: imageSize,
                style: annotation.effectiveBlurStyle,
                intensity: annotation.effectiveBlurIntensity,
                scaleBase: scaleBase
            )

        case .text:
            drawTextCallout(in: ctx, at: startPt, text: annotation.text, color: annotation.color, scaleBase: scaleBase)
        }
    }

    private static func drawArrow(
        in ctx: CGContext,
        from start: CGPoint,
        to end: CGPoint,
        color: CGColor,
        lineWidth: CGFloat
    ) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 2 else { return }

        let angle = atan2(dy, dx)
        let headLength = max(lineWidth * 4.2, min(length * 0.35, lineWidth * 6.0))
        let headAngle: CGFloat = .pi / 6.5

        let shaftEnd = CGPoint(
            x: end.x - cos(angle) * headLength * 0.72,
            y: end.y - sin(angle) * headLength * 0.72
        )

        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)

        ctx.move(to: start)
        ctx.addLine(to: shaftEnd)
        ctx.strokePath()

        let leftWing = CGPoint(
            x: end.x - headLength * cos(angle - headAngle),
            y: end.y - headLength * sin(angle - headAngle)
        )
        let rightWing = CGPoint(
            x: end.x - headLength * cos(angle + headAngle),
            y: end.y - headLength * sin(angle + headAngle)
        )

        ctx.move(to: end)
        ctx.addLine(to: leftWing)
        ctx.addLine(to: rightWing)
        ctx.closePath()
        ctx.fillPath()
    }

    /// Generates a blurred or pixelated CGImage for a cropped region (in top-left pixel coordinates).
    static func redactedRegionImage(
        from baseImage: CGImage,
        topLeftRect: CGRect,
        style: BlurStyle,
        intensity: Double,
        scaleBase: CGFloat
    ) -> CGImage? {
        let imageSize = CGSize(width: baseImage.width, height: baseImage.height)
        let clamped = topLeftRect.intersection(CGRect(origin: .zero, size: imageSize)).integral
        guard clamped.width >= 2, clamped.height >= 2 else { return nil }
        guard let cropped = baseImage.cropping(to: clamped) else { return nil }

        let ciImage = CIImage(cgImage: cropped)
        let output: CIImage?

        switch style {
        case .gaussian:
            // Clamp edges before Gaussian blur so the border doesn't fade to transparent.
            let radius = max(4.0, CGFloat(intensity) * scaleBase * 0.85)
            let clampedCI = ciImage.clampedToExtent()
            if let filter = CIFilter(name: "CIGaussianBlur") {
                filter.setValue(clampedCI, forKey: kCIInputImageKey)
                filter.setValue(radius, forKey: kCIInputRadiusKey)
                output = filter.outputImage?.cropped(to: ciImage.extent)
            } else {
                output = nil
            }

        case .pixelate:
            let blockSize = max(6.0, CGFloat(intensity) * scaleBase * 0.75)
            if let filter = CIFilter(name: "CIPixellate") {
                filter.setValue(ciImage, forKey: kCIInputImageKey)
                filter.setValue(blockSize, forKey: kCIInputScaleKey)
                output = filter.outputImage?.cropped(to: ciImage.extent)
            } else {
                output = nil
            }
        }

        guard let finalCI = output else { return nil }
        return ciContext.createCGImage(finalCI, from: ciImage.extent)
    }

    private static func drawRedactedRegion(
        in ctx: CGContext,
        baseImage: CGImage,
        topLeftRect: CGRect,
        imageSize: CGSize,
        style: BlurStyle,
        intensity: Double,
        scaleBase: CGFloat
    ) {
        let clamped = topLeftRect.intersection(CGRect(origin: .zero, size: imageSize)).integral
        guard let redactedCG = redactedRegionImage(
            from: baseImage,
            topLeftRect: clamped,
            style: style,
            intensity: intensity,
            scaleBase: scaleBase
        ) else {
            return
        }

        // ctx is currently flipped (top-left origin), so flip locally when drawing CGImage.
        ctx.saveGState()
        let cornerRadius = min(6.0 * scaleBase, min(clamped.width, clamped.height) * 0.15)
        let clipPath = CGPath(roundedRect: clamped, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()
        ctx.translateBy(x: clamped.minX, y: clamped.maxY)
        ctx.scaleBy(x: 1.0, y: -1.0)
        ctx.draw(redactedCG, in: CGRect(origin: .zero, size: clamped.size))
        ctx.restoreGState()
    }

    private static func drawTextCallout(
        in ctx: CGContext,
        at origin: CGPoint,
        text: String,
        color: CodableColor,
        scaleBase: CGFloat
    ) {
        let content = text.isEmpty ? "Note" : text
        let fontSize = max(16.0, 22.0 * scaleBase)
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white
        ]
        let attrStr = NSAttributedString(string: content, attributes: attrs)
        let textSize = attrStr.size()

        let padX = 12.0 * scaleBase
        let padY = 6.0 * scaleBase
        let pillRect = CGRect(
            x: origin.x,
            y: origin.y,
            width: textSize.width + padX * 2,
            height: textSize.height + padY * 2
        )

        let radius = 8.0 * scaleBase
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.setFillColor(color.cgColor)
        ctx.addPath(pillPath)
        ctx.fillPath()

        // Draw NSAttributedString in flipped context via NSGraphicsContext.
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        attrStr.draw(at: CGPoint(x: pillRect.minX + padX, y: pillRect.minY + padY))
        NSGraphicsContext.restoreGraphicsState()
    }
}
