import CoreGraphics
import Foundation

/// Vertical image stitcher for Scroll Capture.
/// Finds the exact overlap between the bottom of the accumulated image and the top
/// of the next frame using fast grayscale row-strip correlation, then appends only
/// the newly scrolled content.
enum ImageStitcher {
    struct StitchOutcome {
        let image: CGImage
        let appendedRows: Int
        let reachedBottom: Bool
    }

    /// Maximum total output height in pixels to prevent runaway memory usage.
    static let maxStitchedHeight = 24_000

    static func appendFrame(accumulated: CGImage, nextFrame: CGImage) -> StitchOutcome {
        guard accumulated.width == nextFrame.width else {
            return StitchOutcome(image: accumulated, appendedRows: 0, reachedBottom: true)
        }

        let width = accumulated.width
        let accHeight = accumulated.height
        let nextHeight = nextFrame.height
        guard width > 0, accHeight > 20, nextHeight > 20 else {
            return StitchOutcome(image: accumulated, appendedRows: 0, reachedBottom: true)
        }

        // Compare only the bottom window of `accumulated` (up to nextHeight rows) with `nextFrame`.
        let tailHeight = min(accHeight, nextHeight)
        let tailRect = CGRect(x: 0, y: accHeight - tailHeight, width: width, height: tailHeight)
        guard let tailImage = accumulated.cropping(to: tailRect) else {
            return StitchOutcome(image: accumulated, appendedRows: 0, reachedBottom: true)
        }

        let sampleCols = min(128, width)
        let tailGray = sampleGrayscaleGrid(image: tailImage, targetCols: sampleCols)
        let nextGray = sampleGrayscaleGrid(image: nextFrame, targetCols: sampleCols)

        // Quick identical-frame check (bottom of scrollable view reached).
        if tailHeight == nextHeight, meanAbsoluteDiff(tailGray, nextGray, offsetA: 0, offsetB: 0, rows: nextHeight, cols: sampleCols) < 1.2 {
            return StitchOutcome(image: accumulated, appendedRows: 0, reachedBottom: true)
        }

        // Ignore a small sticky top/bottom margin (e.g. sticky headers/scrollbars) when matching.
        let ignoreTop = min(40, nextHeight / 10)
        let ignoreBottom = min(20, nextHeight / 12)
        let stripHeight = min(64, max(16, (nextHeight - ignoreTop - ignoreBottom) / 4))
        let anchorRowInTail = tailHeight - ignoreBottom - stripHeight

        guard anchorRowInTail >= 0 else {
            return StitchOutcome(image: accumulated, appendedRows: 0, reachedBottom: true)
        }

        // Search for where `tail[anchorRowInTail ..< anchorRowInTail + stripHeight]` appears in `nextFrame`.
        var bestRowInNext = -1
        var bestScore = Double.greatestFiniteMagnitude
        let maxSearchRow = nextHeight - stripHeight - ignoreBottom

        if ignoreTop <= maxSearchRow {
            for candidateRow in ignoreTop...maxSearchRow {
                let score = meanAbsoluteDiff(
                    tailGray,
                    nextGray,
                    offsetA: anchorRowInTail,
                    offsetB: candidateRow,
                    rows: stripHeight,
                    cols: sampleCols
                )
                if score < bestScore {
                    bestScore = score
                    bestRowInNext = candidateRow
                }
            }
        }

        // If we found a strong match, compute how many new rows scrolled into view.
        let scrollDelta: Int
        if bestRowInNext >= 0, bestScore < 14.0 {
            // The anchor row moved upward from `anchorRowInTail` to `bestRowInNext`.
            scrollDelta = anchorRowInTail - bestRowInNext
        } else {
            // Fallback: no overlap detected (very fast scroll or solid-color gap).
            // Append the non-margin body so we don't silently drop content.
            scrollDelta = max(0, nextHeight - ignoreTop - ignoreBottom)
        }

        if scrollDelta <= 2 {
            return StitchOutcome(image: accumulated, appendedRows: 0, reachedBottom: true)
        }

        let newHeight = min(maxStitchedHeight, accHeight + scrollDelta)
        let actualAppend = newHeight - accHeight
        guard actualAppend > 0 else {
            return StitchOutcome(image: accumulated, appendedRows: 0, reachedBottom: true)
        }

        // Crop the newly revealed bottom slice from nextFrame (just below the matched anchor).
        let sourceStartY = max(0, nextHeight - actualAppend)
        let sliceRect = CGRect(x: 0, y: sourceStartY, width: width, height: actualAppend)
        guard let newSlice = nextFrame.cropping(to: sliceRect) else {
            return StitchOutcome(image: accumulated, appendedRows: 0, reachedBottom: true)
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: newHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return StitchOutcome(image: accumulated, appendedRows: 0, reachedBottom: true)
        }

        // CGContext origin is bottom-left:
        // - `newSlice` goes at y = 0 ..< actualAppend
        // - `accumulated` goes at y = actualAppend ..< newHeight
        ctx.draw(newSlice, in: CGRect(x: 0, y: 0, width: width, height: actualAppend))
        ctx.draw(accumulated, in: CGRect(x: 0, y: actualAppend, width: width, height: accHeight))

        guard let stitched = ctx.makeImage() else {
            return StitchOutcome(image: accumulated, appendedRows: 0, reachedBottom: true)
        }

        return StitchOutcome(
            image: stitched,
            appendedRows: actualAppend,
            reachedBottom: newHeight >= maxStitchedHeight
        )
    }

    private static func sampleGrayscaleGrid(image: CGImage, targetCols: Int) -> [UInt8] {
        let rows = image.height
        var buffer = [UInt8](repeating: 0, count: targetCols * rows)
        let graySpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &buffer,
            width: targetCols,
            height: rows,
            bitsPerComponent: 8,
            bytesPerRow: targetCols,
            space: graySpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return buffer
        }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetCols, height: rows))
        return buffer
    }

    private static func meanAbsoluteDiff(
        _ a: [UInt8],
        _ b: [UInt8],
        offsetA: Int,
        offsetB: Int,
        rows: Int,
        cols: Int
    ) -> Double {
        guard rows > 0, cols > 0 else { return .greatestFiniteMagnitude }
        // Trim 10% on left/right edges to ignore scrollbars or window borders.
        let colStart = cols / 10
        let colEnd = max(colStart + 1, cols - colStart)
        var total = 0
        var count = 0

        for r in 0..<rows {
            let baseA = (offsetA + r) * cols
            let baseB = (offsetB + r) * cols
            for c in colStart..<colEnd {
                total += abs(Int(a[baseA + c]) - Int(b[baseB + c]))
                count += 1
            }
        }
        return count > 0 ? Double(total) / Double(count) : .greatestFiniteMagnitude
    }
}
