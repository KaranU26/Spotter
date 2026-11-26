import CoreGraphics
import Foundation
import Metal
import simd

public enum StickRendererError: Error {
    case noDevice
    case setupFailed(String)
}

// Layouts must match the structs in Shaders.swift.
private struct GPUInstance {
    var c0, c1, c2, center, half, color: SIMD4<Float>

    init(_ s: Shape) {
        c0 = SIMD4(s.rotation.columns.0, 0)
        c1 = SIMD4(s.rotation.columns.1, 0)
        c2 = SIMD4(s.rotation.columns.2, 0)
        center = SIMD4(s.center, 1)
        half = SIMD4(s.half, s.taper)
        color = s.color
    }
}

private struct FrameUniforms {
    var viewProj: simd_float4x4
    var eye: SIMD4<Float>
    var light: SIMD4<Float>
    var outlineColor: SIMD4<Float>
    var viewport: SIMD2<Float>
    var projY: Float
    var outlinePixels: Float
}

private struct DrawParams {
    var capsule: UInt32
    var outline: Float
    var pad: SIMD2<Float> = .zero
}

/// Draws a `StickScene`: background, floor grid, then every shape twice
/// (an enlarged back-face hull in the outline colour, then the shaded fill).
@MainActor
public final class StickRenderer {
    public static let colorFormat: MTLPixelFormat = .bgra8Unorm
    public static let depthFormat: MTLPixelFormat = .depth32Float

    /// One renderer for the whole app: shaders compile once, and views and thumbnails share it.
    /// Nil only on hardware without Metal.
    public static let shared: StickRenderer? = try? StickRenderer()

    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    public let sampleCount: Int

    private let shapePipeline: MTLRenderPipelineState
    private let outlinePipeline: MTLRenderPipelineState
    private let backgroundPipeline: MTLRenderPipelineState
    private let groundPipeline: MTLRenderPipelineState
    private let depthWrite: MTLDepthStencilState
    private let depthOff: MTLDepthStencilState
    private let meshes: [ShapeKind: GPUMesh]

    public init(device: MTLDevice? = nil, sampleCount: Int = 4) throws {
        guard let device = device ?? MTLCreateSystemDefaultDevice() else { throw StickRendererError.noDevice }
        guard let queue = device.makeCommandQueue() else { throw StickRendererError.setupFailed("command queue") }
        self.device = device
        self.commandQueue = queue
        self.sampleCount = sampleCount

        let library = try device.makeLibrary(source: StickShaders.source, options: nil)
        shapePipeline = try Self.pipeline(device, library, "shape_vertex", "shape_fragment", blended: false, sampleCount: sampleCount)
        outlinePipeline = try Self.pipeline(device, library, "shape_vertex", "outline_fragment", blended: false, sampleCount: sampleCount)
        backgroundPipeline = try Self.pipeline(device, library, "background_vertex", "background_fragment", blended: false, sampleCount: sampleCount)
        groundPipeline = try Self.pipeline(device, library, "ground_vertex", "ground_fragment", blended: true, sampleCount: sampleCount)

        let write = MTLDepthStencilDescriptor()
        write.depthCompareFunction = .less
        write.isDepthWriteEnabled = true
        let off = MTLDepthStencilDescriptor()
        off.depthCompareFunction = .always
        off.isDepthWriteEnabled = false
        guard let w = device.makeDepthStencilState(descriptor: write),
              let o = device.makeDepthStencilState(descriptor: off)
        else { throw StickRendererError.setupFailed("depth state") }
        depthWrite = w
        depthOff = o

        var meshes: [ShapeKind: GPUMesh] = [:]
        for (kind, data) in [(ShapeKind.capsule, MeshData.capsule()), (.cylinder, MeshData.cylinder()), (.box, MeshData.box())] {
            guard let mesh = GPUMesh(data, device: device) else { throw StickRendererError.setupFailed("mesh \(kind)") }
            meshes[kind] = mesh
        }
        self.meshes = meshes
    }

    private static func pipeline(_ device: MTLDevice, _ library: MTLLibrary, _ vertex: String, _ fragment: String, blended: Bool, sampleCount: Int) throws -> MTLRenderPipelineState {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: vertex)
        d.fragmentFunction = library.makeFunction(name: fragment)
        d.colorAttachments[0].pixelFormat = colorFormat
        d.depthAttachmentPixelFormat = depthFormat
        d.rasterSampleCount = sampleCount
        if blended {
            let c = d.colorAttachments[0]!
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.sourceAlphaBlendFactor = .one
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        return try device.makeRenderPipelineState(descriptor: d)
    }

    /// Light from above-left of the viewer, so every orbit angle is lit the same way.
    private static func headlight(_ camera: OrbitCamera) -> SIMD3<Float> {
        let forward = simd_normalize(camera.target - camera.eye)
        let right = simd_normalize(simd_cross(forward, [0, 1, 0]))
        let up = simd_cross(right, forward)
        return simd_normalize(-0.45 * right + 1.0 * up - 0.75 * forward)
    }

    /// Encodes the whole scene into an already-open render pass.
    /// `outlinePixels` is the line width in drawable pixels (points × screen scale).
    public func encode(_ scene: StickScene, camera: OrbitCamera, drawableSize: CGSize, outlinePixels: Float, into encoder: MTLRenderCommandEncoder) {
        let width = Float(max(drawableSize.width, 1))
        let height = Float(max(drawableSize.height, 1))
        let projection = camera.projection(aspect: width / height)
        var frame = FrameUniforms(
            viewProj: projection * camera.viewMatrix,
            eye: SIMD4(camera.eye, 1),
            light: SIMD4(Self.headlight(camera), 0),
            outlineColor: Palette.outline,
            viewport: [width, height],
            projY: projection.columns.1.y,
            outlinePixels: outlinePixels
        )
        let frameLength = MemoryLayout<FrameUniforms>.stride

        encoder.setFrontFacing(.counterClockwise)

        encoder.setRenderPipelineState(backgroundPipeline)
        encoder.setDepthStencilState(depthOff)
        encoder.setCullMode(.none)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        encoder.setRenderPipelineState(groundPipeline)
        encoder.setVertexBytes(&frame, length: frameLength, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)

        encoder.setDepthStencilState(depthWrite)
        encoder.setVertexBytes(&frame, length: frameLength, index: 2)
        encoder.setFragmentBytes(&frame, length: frameLength, index: 0)

        let groups = Dictionary(grouping: scene.shapes, by: \.kind)
        for kind in ShapeKind.allCases {
            guard let shapes = groups[kind], !shapes.isEmpty, let mesh = meshes[kind] else { continue }
            let instances = shapes.map(GPUInstance.init)
            instances.withUnsafeBytes { bytes in
                if bytes.count <= 4096 {
                    encoder.setVertexBytes(bytes.baseAddress!, length: bytes.count, index: 1)
                } else if let buffer = device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count) {
                    encoder.setVertexBuffer(buffer, offset: 0, index: 1)
                }
            }
            encoder.setVertexBuffer(mesh.vertices, offset: 0, index: 0)

            for outline in [true, false] {
                var draw = DrawParams(capsule: kind == .capsule ? 1 : 0, outline: outline ? 1 : 0)
                encoder.setRenderPipelineState(outline ? outlinePipeline : shapePipeline)
                encoder.setCullMode(outline ? .front : .back)
                encoder.setVertexBytes(&draw, length: MemoryLayout<DrawParams>.stride, index: 3)
                encoder.drawIndexedPrimitives(type: .triangle, indexCount: mesh.indexCount, indexType: .uint16,
                                              indexBuffer: mesh.indices, indexBufferOffset: 0, instanceCount: instances.count)
            }
        }
    }

    /// Renders off-screen and returns the image. Used for list thumbnails and for tests/snapshots.
    public func snapshot(_ scene: StickScene, camera: OrbitCamera, width: Int, height: Int, outlinePixels: Float) throws -> CGImage {
        func texture(_ format: MTLPixelFormat, multisample: Bool) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            d.usage = .renderTarget
            d.storageMode = .private
            if multisample {
                d.textureType = .type2DMultisample
                d.sampleCount = sampleCount
            }
            guard let t = device.makeTexture(descriptor: d) else { throw StickRendererError.setupFailed("texture") }
            return t
        }

        let msaa = sampleCount > 1
        let resolved = try texture(Self.colorFormat, multisample: false)
        let pass = MTLRenderPassDescriptor()
        if msaa {
            pass.colorAttachments[0].texture = try texture(Self.colorFormat, multisample: true)
            pass.colorAttachments[0].resolveTexture = resolved
            pass.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            pass.colorAttachments[0].texture = resolved
            pass.colorAttachments[0].storeAction = .store
        }
        pass.colorAttachments[0].loadAction = .clear
        pass.depthAttachment.texture = try texture(Self.depthFormat, multisample: msaa)
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare

        let bytesPerRow = width * 4
        guard
            let readback = device.makeBuffer(length: bytesPerRow * height, options: .storageModeShared),
            let commands = commandQueue.makeCommandBuffer(),
            let encoder = commands.makeRenderCommandEncoder(descriptor: pass)
        else { throw StickRendererError.setupFailed("snapshot encoder") }

        encode(scene, camera: camera, drawableSize: CGSize(width: width, height: height), outlinePixels: outlinePixels, into: encoder)
        encoder.endEncoding()

        guard let blit = commands.makeBlitCommandEncoder() else { throw StickRendererError.setupFailed("blit") }
        blit.copy(from: resolved, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: readback, destinationOffset: 0, destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytesPerRow * height)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()

        let data = Data(bytes: readback.contents(), count: bytesPerRow * height)
        guard
            let provider = CGDataProvider(data: data as CFData),
            let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw StickRendererError.setupFailed("image") }
        return image
    }
}
