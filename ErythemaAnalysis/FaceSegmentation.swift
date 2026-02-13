import UIKit
import Vision

/// Result of face segmentation containing masks and debug information
struct FaceSegmentationResult {
    /// Final analysis mask - true for pixels that should be analyzed
    let analysisMask: [Bool]

    /// Debug information for visualization
    let debugInfo: SegmentationDebugInfo

    /// Image dimensions
    let width: Int
    let height: Int
}

/// Debug information for visualizing segmentation steps
struct SegmentationDebugInfo {
    /// Person segmentation from Vision (green outline)
    var personMask: [Bool]

    /// Face bounding box in pixel coordinates (blue rectangle)
    var faceBounds: CGRect?

    /// Expanded face region for analysis (cyan rectangle)
    var expandedFaceBounds: CGRect?

    /// Excluded regions (eyes, eyebrows, nose, lips) - red outlines
    var excludedRegions: [ExcludedRegion]

    /// Points along the face contour/jawline (yellow dots)
    var faceContourPoints: [CGPoint]

    /// Raw Vision bounding box values for debugging
    var visionBoundingBox: CGRect?

    init() {
        self.personMask = []
        self.faceBounds = nil
        self.expandedFaceBounds = nil
        self.excludedRegions = []
        self.faceContourPoints = []
        self.visionBoundingBox = nil
    }
}

/// Represents an excluded facial feature region
struct ExcludedRegion {
    let name: String
    let bounds: CGRect
    let points: [CGPoint]
}

/// Face segmentation engine using Vision framework
class FaceSegmentation {

    // MARK: - Main Segmentation Function

    /// Segment facial skin from an image, excluding non-skin regions
    /// - Parameters:
    ///   - cgImage: Input image
    ///   - originalPixels: Raw pixel data in BGRA format
    /// - Returns: Segmentation result with mask and debug info
    func segmentFace(cgImage: CGImage, originalPixels: [UInt8]) -> FaceSegmentationResult {
        let width = cgImage.width
        let height = cgImage.height
        let pixelCount = width * height

        var analysisMask = [Bool](repeating: false, count: pixelCount)
        var debugInfo = SegmentationDebugInfo()
        debugInfo.personMask = [Bool](repeating: false, count: pixelCount)

        // STEP 1: Person Segmentation
        // Use Vision to identify which pixels belong to a person
        let personMask = performPersonSegmentation(cgImage: cgImage, width: width, height: height)
        debugInfo.personMask = personMask
        analysisMask = personMask

        // STEP 2: Face Detection and Landmark Identification
        // Find the face and its features (eyes, nose, lips, etc.)
        guard let faceData = detectFaceAndLandmarks(cgImage: cgImage, width: width, height: height) else {
            // No face detected - return empty mask
            return FaceSegmentationResult(
                analysisMask: [Bool](repeating: false, count: pixelCount),
                debugInfo: debugInfo,
                width: width,
                height: height
            )
        }

        debugInfo.visionBoundingBox = faceData.visionBoundingBox
        debugInfo.faceBounds = faceData.faceBounds
        debugInfo.faceContourPoints = faceData.contourPoints
        debugInfo.excludedRegions = faceData.excludedRegions

        // STEP 3: Expand Face Bounds to Include Forehead
        // Vision's face bounding box often cuts off the forehead
        let expandedBounds = expandFaceBounds(
            faceBounds: faceData.faceBounds,
            imageWidth: width,
            imageHeight: height
        )
        debugInfo.expandedFaceBounds = expandedBounds

        // STEP 4: Restrict Analysis to Face Region
        // Only analyze pixels within the expanded face bounds
        for y in 0..<height {
            for x in 0..<width {
                let idx = y * width + x
                if analysisMask[idx] {
                    let inFaceRegion = expandedBounds.contains(CGPoint(x: x, y: y))
                    analysisMask[idx] = inFaceRegion
                }
            }
        }

        // STEP 5: Exclude Facial Features
        // Remove eyes, eyebrows, nose, and lips from analysis
        for region in faceData.excludedRegions {
            excludeRegionFromMask(
                region: region,
                mask: &analysisMask,
                width: width,
                height: height
            )
        }

        // STEP 6: Skin Color Filtering
        // Remove pixels that don't look like skin (hair, background edges)
        applySkinColorFilter(
            mask: &analysisMask,
            pixels: originalPixels,
            width: width,
            height: height
        )

        // STEP 7: Connected Component Filtering
        // Keep only the largest connected region to remove stray pixels
        analysisMask = keepLargestConnectedComponent(
            mask: analysisMask,
            width: width,
            height: height
        )

        return FaceSegmentationResult(
            analysisMask: analysisMask,
            debugInfo: debugInfo,
            width: width,
            height: height
        )
    }

    // MARK: - Step 1: Person Segmentation

    private func performPersonSegmentation(cgImage: CGImage, width: Int, height: Int) -> [Bool] {
        var mask = [Bool](repeating: false, count: width * height)

        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])

        do {
            try handler.perform([request])

            guard let result = request.results?.first else { return mask }

            let maskBuffer = result.pixelBuffer
            let maskWidth = CVPixelBufferGetWidth(maskBuffer)
            let maskHeight = CVPixelBufferGetHeight(maskBuffer)

            CVPixelBufferLockBaseAddress(maskBuffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(maskBuffer, .readOnly) }

            guard let baseAddress = CVPixelBufferGetBaseAddress(maskBuffer) else { return mask }

            let maskPtr = baseAddress.assumingMemoryBound(to: UInt8.self)
            let bytesPerRow = CVPixelBufferGetBytesPerRow(maskBuffer)

            // Map mask to image coordinates
            for y in 0..<height {
                let maskY = y * maskHeight / height
                for x in 0..<width {
                    let maskX = x * maskWidth / width
                    let maskIdx = maskY * bytesPerRow + maskX
                    mask[y * width + x] = maskPtr[maskIdx] > 128
                }
            }
        } catch {
            print("Person segmentation failed: \(error)")
        }

        return mask
    }

    // MARK: - Step 2: Face Detection

    private struct FaceData {
        let visionBoundingBox: CGRect
        let faceBounds: CGRect
        let contourPoints: [CGPoint]
        let excludedRegions: [ExcludedRegion]
    }

    private func detectFaceAndLandmarks(cgImage: CGImage, width: Int, height: Int) -> FaceData? {
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])

        do {
            try handler.perform([request])

            guard let face = request.results?.first else { return nil }

            let visionBox = face.boundingBox

            // Convert Vision coordinates to image coordinates
            // Vision: origin at bottom-left, normalized (0-1)
            // Image: origin at top-left, pixel coordinates
            let faceBounds = convertVisionToImageCoordinates(
                visionBox: visionBox,
                imageWidth: width,
                imageHeight: height
            )

            // Extract face contour points
            var contourPoints: [CGPoint] = []
            if let landmarks = face.landmarks, let contour = landmarks.faceContour {
                contourPoints = convertLandmarkPoints(
                    contour,
                    boundingBox: visionBox,
                    imageWidth: width,
                    imageHeight: height
                )
            }

            // Identify regions to exclude
            var excludedRegions: [ExcludedRegion] = []

            if let landmarks = face.landmarks {
                // Left eye
                if let leftEye = landmarks.leftEye {
                    let region = createExcludedRegion(
                        name: "Left Eye",
                        landmark: leftEye,
                        boundingBox: visionBox,
                        imageWidth: width,
                        imageHeight: height,
                        padding: 10
                    )
                    excludedRegions.append(region)
                }

                // Right eye
                if let rightEye = landmarks.rightEye {
                    let region = createExcludedRegion(
                        name: "Right Eye",
                        landmark: rightEye,
                        boundingBox: visionBox,
                        imageWidth: width,
                        imageHeight: height,
                        padding: 10
                    )
                    excludedRegions.append(region)
                }

                // Left eyebrow
                if let leftEyebrow = landmarks.leftEyebrow {
                    let region = createExcludedRegion(
                        name: "Left Eyebrow",
                        landmark: leftEyebrow,
                        boundingBox: visionBox,
                        imageWidth: width,
                        imageHeight: height,
                        padding: 5
                    )
                    excludedRegions.append(region)
                }

                // Right eyebrow
                if let rightEyebrow = landmarks.rightEyebrow {
                    let region = createExcludedRegion(
                        name: "Right Eyebrow",
                        landmark: rightEyebrow,
                        boundingBox: visionBox,
                        imageWidth: width,
                        imageHeight: height,
                        padding: 5
                    )
                    excludedRegions.append(region)
                }

                // Nose
                if let nose = landmarks.nose {
                    let region = createExcludedRegion(
                        name: "Nose",
                        landmark: nose,
                        boundingBox: visionBox,
                        imageWidth: width,
                        imageHeight: height,
                        padding: 3
                    )
                    excludedRegions.append(region)
                }

                // Outer lips
                if let outerLips = landmarks.outerLips {
                    let region = createExcludedRegion(
                        name: "Lips",
                        landmark: outerLips,
                        boundingBox: visionBox,
                        imageWidth: width,
                        imageHeight: height,
                        padding: 5
                    )
                    excludedRegions.append(region)
                }

                // Inner lips (additional exclusion)
                if let innerLips = landmarks.innerLips {
                    let region = createExcludedRegion(
                        name: "Inner Lips",
                        landmark: innerLips,
                        boundingBox: visionBox,
                        imageWidth: width,
                        imageHeight: height,
                        padding: 2
                    )
                    excludedRegions.append(region)
                }
            }

            return FaceData(
                visionBoundingBox: visionBox,
                faceBounds: faceBounds,
                contourPoints: contourPoints,
                excludedRegions: excludedRegions
            )

        } catch {
            print("Face detection failed: \(error)")
            return nil
        }
    }

    // MARK: - Coordinate Conversion

    /// Convert Vision normalized coordinates to image pixel coordinates
    private func convertVisionToImageCoordinates(visionBox: CGRect, imageWidth: Int, imageHeight: Int) -> CGRect {
        // Vision: origin at bottom-left, normalized 0-1
        // Image: origin at top-left, pixel coordinates

        let x = visionBox.origin.x * CGFloat(imageWidth)
        let y = (1.0 - visionBox.origin.y - visionBox.height) * CGFloat(imageHeight)
        let w = visionBox.width * CGFloat(imageWidth)
        let h = visionBox.height * CGFloat(imageHeight)

        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Convert landmark points to image coordinates
    private func convertLandmarkPoints(
        _ landmark: VNFaceLandmarkRegion2D,
        boundingBox: CGRect,
        imageWidth: Int,
        imageHeight: Int
    ) -> [CGPoint] {
        return landmark.normalizedPoints.map { point in
            // Point is normalized within the bounding box
            let x = (boundingBox.origin.x + point.x * boundingBox.width) * CGFloat(imageWidth)
            let y = (1.0 - (boundingBox.origin.y + point.y * boundingBox.height)) * CGFloat(imageHeight)
            return CGPoint(x: x, y: y)
        }
    }

    /// Create an excluded region from a landmark
    private func createExcludedRegion(
        name: String,
        landmark: VNFaceLandmarkRegion2D,
        boundingBox: CGRect,
        imageWidth: Int,
        imageHeight: Int,
        padding: Int
    ) -> ExcludedRegion {
        let points = convertLandmarkPoints(
            landmark,
            boundingBox: boundingBox,
            imageWidth: imageWidth,
            imageHeight: imageHeight
        )

        guard !points.isEmpty else {
            return ExcludedRegion(name: name, bounds: .zero, points: [])
        }

        let minX = points.map { $0.x }.min()! - CGFloat(padding)
        let maxX = points.map { $0.x }.max()! + CGFloat(padding)
        let minY = points.map { $0.y }.min()! - CGFloat(padding)
        let maxY = points.map { $0.y }.max()! + CGFloat(padding)

        let bounds = CGRect(
            x: max(0, minX),
            y: max(0, minY),
            width: min(CGFloat(imageWidth), maxX) - max(0, minX),
            height: min(CGFloat(imageHeight), maxY) - max(0, minY)
        )

        return ExcludedRegion(name: name, bounds: bounds, points: points)
    }

    // MARK: - Step 3: Expand Face Bounds

    private func expandFaceBounds(faceBounds: CGRect, imageWidth: Int, imageHeight: Int) -> CGRect {
        // Add padding to include forehead (Vision often cuts it off)
        let foreheadPadding = faceBounds.height * 0.5  // 50% above for forehead
        let sidePadding = faceBounds.width * 0.1       // 10% on sides
        let chinPadding = faceBounds.height * 0.05     // 5% below chin

        let expandedX = max(0, faceBounds.origin.x - sidePadding)
        let expandedY = max(0, faceBounds.origin.y - foreheadPadding)
        let expandedWidth = min(CGFloat(imageWidth) - expandedX, faceBounds.width + sidePadding * 2)
        let expandedHeight = min(CGFloat(imageHeight) - expandedY, faceBounds.height + foreheadPadding + chinPadding)

        return CGRect(x: expandedX, y: expandedY, width: expandedWidth, height: expandedHeight)
    }

    // MARK: - Step 5: Exclude Regions

    private func excludeRegionFromMask(region: ExcludedRegion, mask: inout [Bool], width: Int, height: Int) {
        let bounds = region.bounds

        let startX = max(0, Int(bounds.origin.x))
        let endX = min(width - 1, Int(bounds.origin.x + bounds.width))
        let startY = max(0, Int(bounds.origin.y))
        let endY = min(height - 1, Int(bounds.origin.y + bounds.height))

        guard startX <= endX && startY <= endY else { return }

        for y in startY...endY {
            for x in startX...endX {
                mask[y * width + x] = false
            }
        }
    }

    // MARK: - Step 6: Skin Color Filtering

    private func applySkinColorFilter(mask: inout [Bool], pixels: [UInt8], width: Int, height: Int) {
        let bytesPerPixel = 4

        for y in 0..<height {
            for x in 0..<width {
                let idx = y * width + x
                if mask[idx] {
                    let pixelIdx = idx * bytesPerPixel
                    // BGRA format
                    let b = Int(pixels[pixelIdx])
                    let g = Int(pixels[pixelIdx + 1])
                    let r = Int(pixels[pixelIdx + 2])

                    if !isSkinColor(r: r, g: g, b: b) {
                        mask[idx] = false
                    }
                }
            }
        }
    }

    /// Check if a pixel color looks like skin
    private func isSkinColor(r: Int, g: Int, b: Int) -> Bool {
        // Rule 1: Basic RGB relationships for skin
        let rule1 = r > 95 && g > 40 && b > 20 &&
                    (max(r, max(g, b)) - min(r, min(g, b))) > 15 &&
                    abs(r - g) > 15 && r > g && r > b

        // Rule 2: Normalized RGB
        let sum = max(1, r + g + b)
        let rn = Double(r) / Double(sum)
        let gn = Double(g) / Double(sum)
        let rule2 = rn > 0.36 && rn < 0.465 && gn > 0.28 && gn < 0.363

        // Rule 3: YCbCr color space check
        let y = 0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b)
        let cb = 128.0 - 0.169 * Double(r) - 0.331 * Double(g) + 0.500 * Double(b)
        let cr = 128.0 + 0.500 * Double(r) - 0.419 * Double(g) - 0.081 * Double(b)
        let rule3 = y > 80 && cb > 77 && cb < 127 && cr > 133 && cr < 173

        return rule1 || rule2 || rule3
    }

    // MARK: - Step 7: Connected Component Filtering

    private func keepLargestConnectedComponent(mask: [Bool], width: Int, height: Int) -> [Bool] {
        var result = [Bool](repeating: false, count: width * height)
        var visited = [Bool](repeating: false, count: width * height)
        var largestComponent: [Int] = []

        // Find all connected components using flood fill
        for startY in 0..<height {
            for startX in 0..<width {
                let startIdx = startY * width + startX

                if mask[startIdx] && !visited[startIdx] {
                    // Flood fill to find this component
                    var component: [Int] = []
                    var stack: [(x: Int, y: Int)] = [(startX, startY)]

                    while !stack.isEmpty {
                        let (x, y) = stack.removeLast()
                        let idx = y * width + x

                        if x < 0 || x >= width || y < 0 || y >= height { continue }
                        if !mask[idx] || visited[idx] { continue }

                        visited[idx] = true
                        component.append(idx)

                        // 4-connected neighbors
                        stack.append((x - 1, y))
                        stack.append((x + 1, y))
                        stack.append((x, y - 1))
                        stack.append((x, y + 1))
                    }

                    if component.count > largestComponent.count {
                        largestComponent = component
                    }
                }
            }
        }

        // Keep only the largest component
        for idx in largestComponent {
            result[idx] = true
        }

        return result
    }
}
