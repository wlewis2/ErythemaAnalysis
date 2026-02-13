import UIKit
import Metal

/// Result of erythema analysis
struct ErythemaAnalysisResult {
    /// Area score: percentage of analyzed skin showing erythema (0-100)
    let areaScore: Int

    /// Intensity score: severity of erythema in affected areas (0-100)
    let intensityScore: Int

    /// Combined overall score (0-100)
    let overallScore: Int

    /// Total number of skin pixels analyzed
    let totalSkinPixels: Int

    /// Number of pixels showing erythema
    let affectedPixels: Int

    /// Image with heat map and debug overlays
    let annotatedImage: UIImage

    /// Segmentation debug info for visualization
    let segmentationDebug: SegmentationDebugInfo
}

/// Performs erythema analysis on images
class ErythemaAnalyzer {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private var directRedPipeline: MTLComputePipelineState?
    private let faceSegmentation = FaceSegmentation()

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            return nil
        }
        self.device = device
        self.commandQueue = queue
        setupPipeline()
    }

    private func setupPipeline() {
        guard let library = device.makeDefaultLibrary(),
              let function = library.makeFunction(name: "directRedTransform") else {
            return
        }
        directRedPipeline = try? device.makeComputePipelineState(function: function)
    }

    // MARK: - Main Analysis Function

    /// Analyze an image for erythema
    /// - Parameters:
    ///   - image: Input image to analyze
    ///   - brightness: Brightness adjustment (-1 to 1)
    ///   - contrast: Contrast adjustment (0 to 2)
    /// - Returns: Analysis result with scores and annotated image
    func analyze(image: UIImage, brightness: Float = 0.0, contrast: Float = 1.0) -> ErythemaAnalysisResult? {
        guard let cgImage = image.cgImage else { return nil }

        let width = cgImage.width
        let height = cgImage.height
        let bytesPerPixel = 4
        let bytesPerRow = bytesPerPixel * width

        // Get original pixel data
        var originalPixels = [UInt8](repeating: 0, count: width * height * bytesPerPixel)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard let context = CGContext(
            data: &originalPixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Step 1: Face Segmentation
        let segmentationResult = faceSegmentation.segmentFace(
            cgImage: cgImage,
            originalPixels: originalPixels
        )

        // Step 2: Process image with Direct Red filter
        guard let processedPixels = applyDirectRedFilter(
            pixels: originalPixels,
            width: width,
            height: height,
            brightness: brightness,
            contrast: contrast
        ) else { return nil }

        // Step 3: Calculate erythema scores
        let scores = calculateScores(
            processedPixels: processedPixels,
            analysisMask: segmentationResult.analysisMask,
            width: width,
            height: height
        )

        // Step 4: Create annotated image with heat map and debug overlays
        let annotatedImage = createAnnotatedImage(
            originalPixels: originalPixels,
            processedPixels: processedPixels,
            segmentationResult: segmentationResult,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            colorSpace: colorSpace,
            originalImage: image
        )

        return ErythemaAnalysisResult(
            areaScore: scores.areaScore,
            intensityScore: scores.intensityScore,
            overallScore: scores.overallScore,
            totalSkinPixels: scores.totalPixels,
            affectedPixels: scores.affectedPixels,
            annotatedImage: annotatedImage ?? image,
            segmentationDebug: segmentationResult.debugInfo
        )
    }

    // MARK: - Direct Red Filter (CPU Implementation)

    private func applyDirectRedFilter(
        pixels: [UInt8],
        width: Int,
        height: Int,
        brightness: Float,
        contrast: Float
    ) -> [UInt8]? {
        let bytesPerPixel = 4
        var output = [UInt8](repeating: 0, count: width * height * bytesPerPixel)

        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * bytesPerPixel
                // BGRA format
                let b = Float(pixels[idx])
                let g = Float(pixels[idx + 1])
                let r = Float(pixels[idx + 2])

                // Direct Red formula: 5G - 2R - 3B + 191.25
                var gray = 5.0 * g - 2.0 * r - 3.0 * b + 191.25

                // Apply brightness/contrast
                gray = (gray - 127.5) * contrast + 127.5 + brightness * 255.0
                gray = max(0, min(255, gray))

                let grayByte = UInt8(gray)
                output[idx] = grayByte     // B
                output[idx + 1] = grayByte // G
                output[idx + 2] = grayByte // R
                output[idx + 3] = 255      // A
            }
        }

        return output
    }

    // MARK: - Score Calculation

    private struct ScoreData {
        let areaScore: Int
        let intensityScore: Int
        let overallScore: Int
        let totalPixels: Int
        let affectedPixels: Int
    }

    private func calculateScores(
        processedPixels: [UInt8],
        analysisMask: [Bool],
        width: Int,
        height: Int
    ) -> ScoreData {
        let bytesPerPixel = 4
        var totalPixels = 0
        var affectedPixels = 0
        var totalIntensity: Double = 0
        var affectedIntensity: Double = 0

        // Threshold for considering a pixel "affected"
        // In Direct Red filter, darker = more erythema
        let affectedThreshold: UInt8 = 180

        for idx in 0..<(width * height) {
            if analysisMask[idx] {
                totalPixels += 1

                let pixelIdx = idx * bytesPerPixel
                let gray = processedPixels[pixelIdx] // All channels are same (grayscale)

                // Invert so darker = higher value
                let invertedIntensity = 255 - Int(gray)
                totalIntensity += Double(invertedIntensity)

                if gray < affectedThreshold {
                    affectedPixels += 1
                    affectedIntensity += Double(invertedIntensity)
                }
            }
        }

        guard totalPixels > 0 else {
            return ScoreData(areaScore: 0, intensityScore: 0, overallScore: 0, totalPixels: 0, affectedPixels: 0)
        }

        // Area score: percentage of skin showing erythema
        let areaScore = min(100, Int((Double(affectedPixels) / Double(totalPixels)) * 100))

        // Intensity score: average severity in affected areas
        let intensityScore: Int
        if affectedPixels > 0 {
            let avgIntensity = affectedIntensity / Double(affectedPixels)
            // Map from 75-255 (typical range) to 0-100
            intensityScore = min(100, max(0, Int((avgIntensity - 75) / 180.0 * 100)))
        } else {
            intensityScore = 0
        }

        // Overall score: weighted combination
        let overallScore = Int(Double(areaScore) * 0.4 + Double(intensityScore) * 0.6)

        return ScoreData(
            areaScore: areaScore,
            intensityScore: intensityScore,
            overallScore: overallScore,
            totalPixels: totalPixels,
            affectedPixels: affectedPixels
        )
    }

    // MARK: - Annotated Image Creation

    private func createAnnotatedImage(
        originalPixels: [UInt8],
        processedPixels: [UInt8],
        segmentationResult: FaceSegmentationResult,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        colorSpace: CGColorSpace,
        originalImage: UIImage
    ) -> UIImage? {
        let bytesPerPixel = 4
        var outputPixels = processedPixels

        // Find intensity range for normalization
        var minIntensity: UInt8 = 255
        var maxIntensity: UInt8 = 0

        for idx in 0..<(width * height) {
            if segmentationResult.analysisMask[idx] {
                let pixelIdx = idx * bytesPerPixel
                let intensity = processedPixels[pixelIdx]
                minIntensity = min(minIntensity, intensity)
                maxIntensity = max(maxIntensity, intensity)
            }
        }

        let intensityRange = max(1, Int(maxIntensity) - Int(minIntensity))

        // Apply heat map to analyzed regions, dim non-analyzed regions
        for y in 0..<height {
            for x in 0..<width {
                let idx = y * width + x
                let pixelIdx = idx * bytesPerPixel

                if segmentationResult.analysisMask[idx] {
                    // Apply heat map coloring
                    let intensity = processedPixels[pixelIdx]
                    let normalizedSeverity = 1.0 - (Float(intensity) - Float(minIntensity)) / Float(intensityRange)
                    let (heatR, heatG, heatB) = severityToHeatColor(normalizedSeverity)

                    // Blend with grayscale
                    let gray = Float(intensity)
                    let blendFactor: Float = 0.6
                    outputPixels[pixelIdx] = UInt8(gray * (1 - blendFactor) + Float(heatB) * blendFactor)
                    outputPixels[pixelIdx + 1] = UInt8(gray * (1 - blendFactor) + Float(heatG) * blendFactor)
                    outputPixels[pixelIdx + 2] = UInt8(gray * (1 - blendFactor) + Float(heatR) * blendFactor)
                } else {
                    // Dim non-analyzed regions
                    let gray = processedPixels[pixelIdx]
                    let dimmed = UInt8(Int(gray) * 40 / 100)
                    outputPixels[pixelIdx] = dimmed
                    outputPixels[pixelIdx + 1] = dimmed
                    outputPixels[pixelIdx + 2] = dimmed
                }
            }
        }

        // Draw debug overlays with bold lines
        let debugInfo = segmentationResult.debugInfo

        // 1. GREEN (bold): Person segmentation boundary
        drawMaskBoundary(
            mask: debugInfo.personMask,
            pixels: &outputPixels,
            width: width,
            height: height,
            r: 0, g: 255, b: 0,
            thickness: 3
        )

        // 2. BLUE (bold): Face bounding box from Vision
        if let faceBounds = debugInfo.faceBounds {
            drawRectangle(
                rect: faceBounds,
                pixels: &outputPixels,
                width: width,
                height: height,
                r: 0, g: 0, b: 255,
                thickness: 4
            )
        }

        // 3. CYAN (bold): Expanded face bounds
        if let expandedBounds = debugInfo.expandedFaceBounds {
            drawRectangle(
                rect: expandedBounds,
                pixels: &outputPixels,
                width: width,
                height: height,
                r: 0, g: 255, b: 255,
                thickness: 4
            )
        }

        // 4. RED (bold): Excluded regions (eyes, nose, lips)
        for region in debugInfo.excludedRegions {
            drawRectangle(
                rect: region.bounds,
                pixels: &outputPixels,
                width: width,
                height: height,
                r: 255, g: 0, b: 0,
                thickness: 3
            )
        }

        // 5. YELLOW (dots): Face contour points
        for point in debugInfo.faceContourPoints {
            drawDot(
                at: point,
                pixels: &outputPixels,
                width: width,
                height: height,
                r: 255, g: 255, b: 0,
                radius: 4
            )
        }

        // 6. MAGENTA (bold): Final analysis mask boundary
        drawMaskBoundary(
            mask: segmentationResult.analysisMask,
            pixels: &outputPixels,
            width: width,
            height: height,
            r: 255, g: 0, b: 255,
            thickness: 3
        )

        // Create output image
        guard let outputContext = CGContext(
            data: &outputPixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ),
        let outputCGImage = outputContext.makeImage() else {
            return nil
        }

        return UIImage(cgImage: outputCGImage, scale: originalImage.scale, orientation: originalImage.imageOrientation)
    }

    // MARK: - Drawing Helpers

    private func drawMaskBoundary(
        mask: [Bool],
        pixels: inout [UInt8],
        width: Int,
        height: Int,
        r: UInt8, g: UInt8, b: UInt8,
        thickness: Int
    ) {
        let bytesPerPixel = 4

        for y in thickness..<(height - thickness) {
            for x in thickness..<(width - thickness) {
                let idx = y * width + x
                if mask[idx] {
                    // Check if this is a boundary pixel
                    var isBoundary = false
                    for dy in -1...1 {
                        for dx in -1...1 {
                            let neighborIdx = (y + dy) * width + (x + dx)
                            if !mask[neighborIdx] {
                                isBoundary = true
                                break
                            }
                        }
                        if isBoundary { break }
                    }

                    if isBoundary {
                        // Draw thick boundary
                        for ty in -thickness/2...thickness/2 {
                            for tx in -thickness/2...thickness/2 {
                                let px = x + tx
                                let py = y + ty
                                if px >= 0 && px < width && py >= 0 && py < height {
                                    let pixelIdx = (py * width + px) * bytesPerPixel
                                    pixels[pixelIdx] = b
                                    pixels[pixelIdx + 1] = g
                                    pixels[pixelIdx + 2] = r
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func drawRectangle(
        rect: CGRect,
        pixels: inout [UInt8],
        width: Int,
        height: Int,
        r: UInt8, g: UInt8, b: UInt8,
        thickness: Int
    ) {
        let bytesPerPixel = 4

        let minX = max(0, Int(rect.origin.x))
        let maxX = min(width - 1, Int(rect.origin.x + rect.width))
        let minY = max(0, Int(rect.origin.y))
        let maxY = min(height - 1, Int(rect.origin.y + rect.height))

        // Top and bottom edges
        for x in minX...maxX {
            for t in 0..<thickness {
                // Top edge
                if minY + t < height {
                    let pixelIdx = ((minY + t) * width + x) * bytesPerPixel
                    pixels[pixelIdx] = b
                    pixels[pixelIdx + 1] = g
                    pixels[pixelIdx + 2] = r
                }
                // Bottom edge
                if maxY - t >= 0 {
                    let pixelIdx = ((maxY - t) * width + x) * bytesPerPixel
                    pixels[pixelIdx] = b
                    pixels[pixelIdx + 1] = g
                    pixels[pixelIdx + 2] = r
                }
            }
        }

        // Left and right edges
        for y in minY...maxY {
            for t in 0..<thickness {
                // Left edge
                if minX + t < width {
                    let pixelIdx = (y * width + (minX + t)) * bytesPerPixel
                    pixels[pixelIdx] = b
                    pixels[pixelIdx + 1] = g
                    pixels[pixelIdx + 2] = r
                }
                // Right edge
                if maxX - t >= 0 {
                    let pixelIdx = (y * width + (maxX - t)) * bytesPerPixel
                    pixels[pixelIdx] = b
                    pixels[pixelIdx + 1] = g
                    pixels[pixelIdx + 2] = r
                }
            }
        }
    }

    private func drawDot(
        at point: CGPoint,
        pixels: inout [UInt8],
        width: Int,
        height: Int,
        r: UInt8, g: UInt8, b: UInt8,
        radius: Int
    ) {
        let bytesPerPixel = 4
        let cx = Int(point.x)
        let cy = Int(point.y)

        for dy in -radius...radius {
            for dx in -radius...radius {
                if dx * dx + dy * dy <= radius * radius {
                    let px = cx + dx
                    let py = cy + dy
                    if px >= 0 && px < width && py >= 0 && py < height {
                        let pixelIdx = (py * width + px) * bytesPerPixel
                        pixels[pixelIdx] = b
                        pixels[pixelIdx + 1] = g
                        pixels[pixelIdx + 2] = r
                    }
                }
            }
        }
    }

    // MARK: - Heat Map Color

    private func severityToHeatColor(_ severity: Float) -> (UInt8, UInt8, UInt8) {
        let s = max(0, min(1, severity))

        let r: Float
        let g: Float
        let b: Float

        if s < 0.25 {
            // Green to Yellow-Green
            r = s * 4 * 200
            g = 220
            b = 50
        } else if s < 0.5 {
            // Yellow-Green to Yellow
            r = 200 + (s - 0.25) * 4 * 55
            g = 220 - (s - 0.25) * 4 * 20
            b = 50 - (s - 0.25) * 4 * 50
        } else if s < 0.75 {
            // Yellow to Orange
            r = 255
            g = 200 - (s - 0.5) * 4 * 100
            b = 0
        } else {
            // Orange to Red
            r = 255
            g = 100 - (s - 0.75) * 4 * 100
            b = 0
        }

        return (UInt8(max(0, min(255, r))), UInt8(max(0, min(255, g))), UInt8(max(0, min(255, b))))
    }
}
