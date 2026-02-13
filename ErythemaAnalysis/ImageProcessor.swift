import Metal
import MetalKit
import UIKit

/// Processes still images with Metal shaders
class ImageProcessor {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private var computePipelineStates: [FilterType: MTLComputePipelineState] = [:]

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            return nil
        }
        self.device = device
        self.commandQueue = queue
        setupPipelines()
    }

    private func setupPipelines() {
        guard let library = device.makeDefaultLibrary() else { return }

        for filter in FilterType.allCases {
            guard let function = library.makeFunction(name: filter.shaderFunctionName) else {
                continue
            }
            do {
                let pipeline = try device.makeComputePipelineState(function: function)
                computePipelineStates[filter] = pipeline
            } catch {
                print("Failed to create pipeline for \(filter): \(error)")
            }
        }
    }

    /// Process an image with the specified filter
    func processImage(
        _ image: UIImage,
        filter: FilterType,
        brightness: Float = 0.0,
        contrast: Float = 1.0
    ) -> UIImage? {
        guard let cgImage = image.cgImage,
              let pipeline = computePipelineStates[filter] else {
            return nil
        }

        let width = cgImage.width
        let height = cgImage.height

        // Create input texture
        let textureDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        textureDescriptor.usage = [.shaderRead]

        guard let inputTexture = device.makeTexture(descriptor: textureDescriptor) else {
            return nil
        }

        // Load image data into texture
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bytesPerPixel = 4
        let bytesPerRow = bytesPerPixel * width
        var pixelData = [UInt8](repeating: 0, count: width * height * bytesPerPixel)

        guard let context = CGContext(
            data: &pixelData,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            return nil
        }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        inputTexture.replace(
            region: MTLRegion(origin: MTLOrigin(x: 0, y: 0, z: 0),
                            size: MTLSize(width: width, height: height, depth: 1)),
            mipmapLevel: 0,
            withBytes: pixelData,
            bytesPerRow: bytesPerRow
        )

        // Create output texture
        let outputDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        outputDescriptor.usage = [.shaderRead, .shaderWrite]

        guard let outputTexture = device.makeTexture(descriptor: outputDescriptor) else {
            return nil
        }

        // Process
        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let computeEncoder = commandBuffer.makeComputeCommandEncoder() else {
            return nil
        }

        computeEncoder.setComputePipelineState(pipeline)
        computeEncoder.setTexture(inputTexture, index: 0)
        computeEncoder.setTexture(outputTexture, index: 1)

        var brightnessVal = brightness
        var contrastVal = contrast
        computeEncoder.setBytes(&brightnessVal, length: MemoryLayout<Float>.size, index: 0)
        computeEncoder.setBytes(&contrastVal, length: MemoryLayout<Float>.size, index: 1)

        let threadGroupSize = MTLSize(width: 16, height: 16, depth: 1)
        let threadGroups = MTLSize(
            width: (width + threadGroupSize.width - 1) / threadGroupSize.width,
            height: (height + threadGroupSize.height - 1) / threadGroupSize.height,
            depth: 1
        )

        computeEncoder.dispatchThreadgroups(threadGroups, threadsPerThreadgroup: threadGroupSize)
        computeEncoder.endEncoding()

        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        // Read back result
        var outputPixelData = [UInt8](repeating: 0, count: width * height * bytesPerPixel)
        outputTexture.getBytes(
            &outputPixelData,
            bytesPerRow: bytesPerRow,
            from: MTLRegion(origin: MTLOrigin(x: 0, y: 0, z: 0),
                          size: MTLSize(width: width, height: height, depth: 1)),
            mipmapLevel: 0
        )

        // Create output image
        guard let outputContext = CGContext(
            data: &outputPixelData,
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

        return UIImage(cgImage: outputCGImage, scale: image.scale, orientation: image.imageOrientation)
    }
}
