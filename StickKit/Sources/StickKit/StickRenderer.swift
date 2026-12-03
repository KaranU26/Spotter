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
    /// xyz colour, w = spotlight strength.
    var backdropTop: SIMD4<Float>
    var backdropBottom: SIMD4<Float>
    var backdropLine: SIMD4<Float>
}

private struct BodyParams {
    var segments: (simd_float4x4, simd_float4x4, simd_float4x4, simd_float4x4, simd_float4x4, simd_float4x4,
                   simd_float4x4, simd_float4x4, simd_float4x4, simd_float4x4, simd_float4x4, simd_float4x4,
                   simd_float4x4, simd_float4x4, simd_float4x4, simd_float4x4, simd_float4x4)
    var primary: UInt32
    var secondary: UInt32
    /// How open each hand is (left, right): 0 a fist, 1 flat.
    var open: SIMD2<Float> = .zero
    var highlight: SIMD4<Float>
    var skin: SIMD4<Float>
    var shorts: SIMD4<Float>
    var dark: SIMD4<Float>
}

/// GPU copy of the skinned athlete.
private struct BodyBuffers {
    let vertices: MTLBuffer
    /// The open hands' positions and normals, per vertex.
    let openVertices: MTLBuffer
    let indices: MTLBuffer
    let indexCount: Int
    let restFrames: [SegmentFrame]
    let model: BodyModel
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
    private let bodyPipeline: MTLRenderPipelineState
    private let bodyOutlinePipeline: MTLRenderPipelineState
    private let body: BodyBuffers?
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
        bodyPipeline = try Self.pipeline(device, library, "body_vertex", "shape_fragment", blended: false, sampleCount: sampleCount)
        bodyOutlinePipeline = try Self.pipeline(device, library, "body_vertex", "outline_fragment", blended: false, sampleCount: sampleCount)
        if let model = BodyModel.athlete,
           let v = model.vertices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }),
           let o = model.openVertices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }),
           let i = model.indices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }) {
            body = BodyBuffers(vertices: v, openVertices: o, indices: i, indexCount: model.indices.count,
                               restFrames: model.restFrames, model: model)
        } else {
            body = nil
        }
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
        for (kind, data) in [(ShapeKind.capsule, MeshData.capsule()), (.cylinder, MeshData.cylinder()), (.box, MeshData.box()),
                             (.ellipsoid, MeshData.capsule(segments: 32, ringsPerHalf: 12))] {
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
    public func encode(_ scene: StickScene, camera: OrbitCamera, drawableSize: CGSize, outlinePixels: Float,
                       backdrop: Backdrop = .stage, highlight: MuscleHighlight = .none, into encoder: MTLRenderCommandEncoder) {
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
            outlinePixels: outlinePixels,
            backdropTop: SIMD4(backdrop.top, backdrop.glow),
            backdropBottom: SIMD4(backdrop.bottom, 0),
            backdropLine: SIMD4(backdrop.line, 0)
        )
        let frameLength = MemoryLayout<FrameUniforms>.stride

        encoder.setFrontFacing(.counterClockwise)

        encoder.setRenderPipelineState(backgroundPipeline)
        encoder.setFragmentBytes(&frame, length: frameLength, index: 0)
        encoder.setDepthStencilState(depthOff)
        encoder.setCullMode(.none)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        encoder.setRenderPipelineState(groundPipeline)
        encoder.setVertexBytes(&frame, length: frameLength, index: 0)
        encoder.setFragmentBytes(&frame, length: frameLength, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)

        encoder.setDepthStencilState(depthWrite)
        encoder.setVertexBytes(&frame, length: frameLength, index: 2)
        encoder.setFragmentBytes(&frame, length: frameLength, index: 0)

        let drawBody = body != nil && scene.pose != nil
        let groups = Dictionary(grouping: drawBody ? scene.shapes.filter { !$0.isFigure } : scene.shapes, by: \.kind)
        for kind in ShapeKind.allCases {
            guard let shapes = groups[kind], !shapes.isEmpty, let mesh = meshes[kind] else { continue }
            let instances = shapes.map { shape -> GPUInstance in
                var shape = shape
                if let colour = highlight.color(for: shape.tag, base: shape.color) {
                    shape.color = colour
                } else if let accent = backdrop.accent, shape.color == Palette.accent {
                    shape.color = SIMD4(accent, shape.color.w)
                }
                return GPUInstance(shape)
            }
            instances.withUnsafeBytes { bytes in
                if bytes.count <= 4096 {
                    encoder.setVertexBytes(bytes.baseAddress!, length: bytes.count, index: 1)
                } else if let buffer = device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count) {
                    encoder.setVertexBuffer(buffer, offset: 0, index: 1)
                }
            }
            encoder.setVertexBuffer(mesh.vertices, offset: 0, index: 0)

            for outline in [true, false] {
                var draw = DrawParams(capsule: kind == .capsule ? 1 : kind == .ellipsoid ? 2 : 0, outline: outline ? 1 : 0)
                encoder.setRenderPipelineState(outline ? outlinePipeline : shapePipeline)
                encoder.setCullMode(outline ? .front : .back)
                encoder.setVertexBytes(&draw, length: MemoryLayout<DrawParams>.stride, index: 3)
                encoder.drawIndexedPrimitives(type: .triangle, indexCount: mesh.indexCount, indexType: .uint16,
                                              indexBuffer: mesh.indices, indexBufferOffset: 0, instanceCount: instances.count)
            }
        }
        if drawBody, let body, let pose = scene.pose {
            encodeBody(body, pose: pose, scene: scene, highlight: highlight, frame: &frame, frameLength: frameLength, encoder: encoder)
        }
    }

    private func encodeBody(_ body: BodyBuffers, pose: Pose, scene: StickScene, highlight: MuscleHighlight, frame: inout FrameUniforms,
                            frameLength: Int, encoder: MTLRenderCommandEncoder) {
        let grips = scene.grips
        // A gripping hand's wrist sits just behind its fist; the forearm ends there.
        var pose = pose
        for (side, wrist) in [Joint.wristL, .wristR].enumerated() where side < grips.count {
            if let grip = grips[side] { pose[wrist] = grip.wrist }
        }
        var m = BodyRig.transforms(rest: body.restFrames, pose: pose)
        for (side, hand) in [BodySegment.handL, .handR].enumerated() {
            if side < grips.count, let grip = grips[side] {
                m[hand.rawValue] = Grip.handTransform(grip, side: side, model: body.model, current: m[hand.rawValue])
            } else if side < scene.flatHands.count, let flat = scene.flatHands[side] {
                m[hand.rawValue] = Grip.flatTransform(flat, side: side, wrist: pose[side == 0 ? .wristL : .wristR], model: body.model)
            }
        }
        let open = (0..<2).map { side -> Float in
            if side < grips.count, grips[side] != nil { return 0 }
            if scene.relaxedHands { return 1 }
            return side < scene.flatHands.count ? scene.flatHands[side]?.openness ?? 0 : 0
        }
        func mask(_ tags: Set<MuscleTag>) -> UInt32 { tags.reduce(0) { $0 | (1 << UInt32($1.rawValue)) } }
        var params = BodyParams(
            segments: (m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9], m[10], m[11], m[12], m[13], m[14], m[15], m[16]),
            primary: mask(highlight.primary), secondary: mask(highlight.secondary), open: SIMD2(open[0], open[1]),
            highlight: SIMD4(highlight.color, 1), skin: Palette.skin, shorts: Palette.shorts, dark: Palette.hair)
        encoder.setVertexBuffer(body.vertices, offset: 0, index: 0)
        encoder.setVertexBuffer(body.openVertices, offset: 0, index: 4)
        encoder.setVertexBytes(&params, length: MemoryLayout<BodyParams>.stride, index: 1)
        encoder.setVertexBytes(&frame, length: frameLength, index: 2)
        encoder.setFragmentBytes(&frame, length: frameLength, index: 0)
        for outline in [true, false] {
            var draw = DrawParams(capsule: 0, outline: outline ? 1 : 0)
            encoder.setRenderPipelineState(outline ? bodyOutlinePipeline : bodyPipeline)
            encoder.setCullMode(outline ? .front : .back)
            encoder.setVertexBytes(&draw, length: MemoryLayout<DrawParams>.stride, index: 3)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: body.indexCount, indexType: .uint16,
                                          indexBuffer: body.indices, indexBufferOffset: 0)
        }
    }

    /// Everything `snapshot` and `snapshotAsync` share: encodes the scene and the readback blit into a command buffer
    /// that has not been committed yet.
    private func encodeSnapshot(_ scene: StickScene, camera: OrbitCamera, width: Int, height: Int, outlinePixels: Float,
                                backdrop: Backdrop, highlight: MuscleHighlight)
        throws -> (commands: MTLCommandBuffer, readback: MTLBuffer, bytesPerRow: Int) {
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

        encode(scene, camera: camera, drawableSize: CGSize(width: width, height: height), outlinePixels: outlinePixels,
               backdrop: backdrop, highlight: highlight, into: encoder)
        encoder.endEncoding()

        guard let blit = commands.makeBlitCommandEncoder() else { throw StickRendererError.setupFailed("blit") }
        blit.copy(from: resolved, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: readback, destinationOffset: 0, destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytesPerRow * height)
        blit.endEncoding()
        return (commands, readback, bytesPerRow)
    }

    private func snapshotImage(from readback: MTLBuffer, width: Int, height: Int, bytesPerRow: Int) throws -> CGImage {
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

    /// Renders off-screen and returns the image. Used for list thumbnails and for tests/snapshots.
    public func snapshot(_ scene: StickScene, camera: OrbitCamera, width: Int, height: Int, outlinePixels: Float,
                         backdrop: Backdrop = .stage, highlight: MuscleHighlight = .none) throws -> CGImage {
        let job = try encodeSnapshot(scene, camera: camera, width: width, height: height, outlinePixels: outlinePixels,
                                     backdrop: backdrop, highlight: highlight)
        job.commands.commit()
        job.commands.waitUntilCompleted()
        return try snapshotImage(from: job.readback, width: width, height: height, bytesPerRow: job.bytesPerRow)
    }

    /// Same as `snapshot`, but waits for the GPU without blocking the calling thread.
    public func snapshotAsync(_ scene: StickScene, camera: OrbitCamera, width: Int, height: Int, outlinePixels: Float,
                              backdrop: Backdrop = .stage, highlight: MuscleHighlight = .none) async throws -> CGImage {
        let job = try encodeSnapshot(scene, camera: camera, width: width, height: height, outlinePixels: outlinePixels,
                                     backdrop: backdrop, highlight: highlight)
        let commands = job.commands
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            commands.addCompletedHandler { _ in c.resume() }
            commands.commit()
        }
        guard commands.status == .completed else { throw StickRendererError.setupFailed("snapshot gpu") }
        return try snapshotImage(from: job.readback, width: width, height: height, bytesPerRow: job.bytesPerRow)
    }
}
