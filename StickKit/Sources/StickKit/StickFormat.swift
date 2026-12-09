import Compression
import Foundation
import simd

/// `.stk` file layout, version 3. All numbers little-endian; positions are signed 16-bit millimetres
/// (±32 m at 1 mm), which is far finer than the eye can see on a phone.
///
///     "STK1"                      4 bytes  magic
///     version         u8          3 (version 2 is still read; see below)
///     pointCount      u8          19 skeleton joints + extra prop points
///     frameCount      u16
///     durationMs      u16
///     propCount       u8
///     props           …           see `Prop` tags below
///     frameBytes      u32         length of the compressed block that follows
///     frames          frameBytes  DEFLATE (as `NSData.CompressionAlgorithm.zlib` writes it) of
///                                 frameCount × pointCount × 3 i16, point-major: for each point, for each axis
///                                 (x, y, z), every frame in order. Each value is the position in millimetres
///                                 minus a prediction from the frames before it: 0 for the first frame, the
///                                 first frame for the second, then 2 × previous − the one before (constant
///                                 speed). Arithmetic wraps at 16 bits. Smooth motion leaves tiny numbers,
///                                 which DEFLATE packs to a fraction of their size.
///
/// Version 2 had no frameBytes and stored frames as plain frameCount × pointCount × (i16 x, i16 y, i16 z).
///
/// Prop tags:
///     1 barbell   a u8, b u8, plateRadius u16 mm
///     2 dumbbell  point u8, axis i8×3 (unit vector × 127)
///     3 box       center i16×3 mm, size u16×3 mm, yaw i16 (radians × 10 000), color u8
///     4 cylinder  a i16×3 mm, b i16×3 mm, radius u16 mm, color u8
///     5 link      from anchor, to anchor, shape u8, width u16 mm, thickness u16 mm, color u8
///     6 attachedBox  at anchor, size u16×3 mm, yaw i16, color u8
///     7 kettlebell   handle u8, along u8
///     8 flat hand    wrist u8, palm faces i8×3, fingers point i8×3 (unit vectors × 127)
///
/// Anchor: kind u8, then 0 = fixed (i16×3 mm) or 1 = point (index u8, offset i16×3 mm).
public enum StickFormatError: Error, Equatable {
    case badMagic
    case unsupportedVersion(UInt8)
    case truncated
    case unknownProp(UInt8)
    case pointIndexOutOfRange(Int)
    case unknownColor(UInt8)
    case trailingBytes(Int)
    /// The compressed frames don't unpack to frameCount × pointCount positions.
    case badFrameData
}

extension StickAnimation {
    public static let fileExtension = "stk"
    static let magic = Array("STK1".utf8)
    static let version: UInt8 = 3

    public func encoded() -> Data {
        var w = ByteWriter()
        w.bytes(Self.magic)
        w.u8(Self.version)
        w.u8(UInt8(pointCount))
        w.u16(UInt16(frames.count))
        w.u16(UInt16((duration * 1000).rounded()))
        w.u8(UInt8(props.count))
        for prop in props {
            switch prop {
            case let .barbell(a, b, plateRadius):
                w.u8(1); w.u8(UInt8(a)); w.u8(UInt8(b)); w.u16(ByteWriter.unsignedMM(plateRadius))
            case let .dumbbell(point, axis):
                let n = simd_normalize(axis)
                w.u8(2); w.u8(UInt8(point))
                for c in [n.x, n.y, n.z] { w.i8(Int8((c * 127).rounded())) }
            case let .box(center, size, yaw, color):
                w.u8(3); w.position(center)
                for c in [size.x, size.y, size.z] { w.u16(ByteWriter.unsignedMM(c)) }
                w.i16(Int16(clamping: Int((yaw * 10_000).rounded()))); w.u8(color.rawValue)
            case let .cylinder(a, b, radius, color):
                w.u8(4); w.position(a); w.position(b); w.u16(ByteWriter.unsignedMM(radius)); w.u8(color.rawValue)
            case let .link(from, to, shape, width, thickness, color):
                w.u8(5); w.anchor(from); w.anchor(to); w.u8(shape.rawValue)
                w.u16(ByteWriter.unsignedMM(width)); w.u16(ByteWriter.unsignedMM(thickness)); w.u8(color.rawValue)
            case let .attachedBox(at, size, yaw, color):
                w.u8(6); w.anchor(at)
                for c in [size.x, size.y, size.z] { w.u16(ByteWriter.unsignedMM(c)) }
                w.i16(Int16(clamping: Int((yaw * 10_000).rounded()))); w.u8(color.rawValue)
            case let .kettlebell(handle, along):
                w.u8(7); w.u8(UInt8(handle)); w.u8(UInt8(along))
            case let .flatHand(wrist, palm, fingers):
                w.u8(8); w.u8(UInt8(wrist))
                for v in [palm, fingers] {
                    let n = simd_normalize(v)
                    for c in [n.x, n.y, n.z] { w.i8(Int8((c * 127).rounded())) }
                }
            }
        }
        let packed = Self.packFrames(frames, pointCount: pointCount)
        w.u32(UInt32(packed.count))
        w.bytes(Array(packed))
        return w.data
    }

    public init(data: Data) throws {
        var r = ByteReader(data)
        guard try r.bytes(4) == Self.magic else { throw StickFormatError.badMagic }
        let version = try r.u8()
        guard version == 2 || version == Self.version else { throw StickFormatError.unsupportedVersion(version) }
        let pointCount = Int(try r.u8())
        let frameCount = Int(try r.u16())
        let duration = Float(try r.u16()) / 1000
        guard pointCount >= Joint.allCases.count, frameCount > 0, duration > 0 else { throw StickFormatError.truncated }

        func index(_ i: UInt8) throws -> Int {
            guard Int(i) < pointCount else { throw StickFormatError.pointIndexOutOfRange(Int(i)) }
            return Int(i)
        }
        func color(_ raw: UInt8) throws -> PaletteColor {
            guard let c = PaletteColor(rawValue: raw) else { throw StickFormatError.unknownColor(raw) }
            return c
        }
        func anchor(_ r: inout ByteReader) throws -> Anchor {
            switch try r.u8() {
            case 0: return .fixed(try r.position())
            case 1:
                let i = try index(r.u8())
                return .point(i, offset: try r.position())
            case let kind: throw StickFormatError.unknownProp(kind)
            }
        }

        var props: [Prop] = []
        for _ in 0..<Int(try r.u8()) {
            let tag = try r.u8()
            switch tag {
            case 1:
                props.append(.barbell(a: try index(r.u8()), b: try index(r.u8()), plateRadius: Float(try r.u16()) / 1000))
            case 2:
                let point = try index(r.u8())
                let axis = SIMD3<Float>(Float(try r.i8()), Float(try r.i8()), Float(try r.i8())) / 127
                props.append(.dumbbell(point: point, axis: axis))
            case 3:
                let center = try r.position()
                let size = SIMD3<Float>(Float(try r.u16()), Float(try r.u16()), Float(try r.u16())) / 1000
                let yaw = Float(try r.i16()) / 10_000
                props.append(.box(center: center, size: size, yaw: yaw, color: try color(r.u8())))
            case 4:
                let a = try r.position(), b = try r.position()
                let radius = Float(try r.u16()) / 1000
                props.append(.cylinder(a: a, b: b, radius: radius, color: try color(r.u8())))
            case 5:
                let from = try anchor(&r), to = try anchor(&r)
                let rawShape = try r.u8()
                guard let shape = LinkShape(rawValue: rawShape) else { throw StickFormatError.unknownProp(rawShape) }
                let width = Float(try r.u16()) / 1000
                let thickness = Float(try r.u16()) / 1000
                props.append(.link(from: from, to: to, shape: shape, width: width, thickness: thickness, color: try color(r.u8())))
            case 6:
                let at = try anchor(&r)
                let size = SIMD3<Float>(Float(try r.u16()), Float(try r.u16()), Float(try r.u16())) / 1000
                let yaw = Float(try r.i16()) / 10_000
                props.append(.attachedBox(at: at, size: size, yaw: yaw, color: try color(r.u8())))
            case 7:
                props.append(.kettlebell(handle: try index(r.u8()), along: try index(r.u8())))
            case 8:
                let wrist = try index(r.u8())
                let palm = SIMD3<Float>(Float(try r.i8()), Float(try r.i8()), Float(try r.i8())) / 127
                let fingers = SIMD3<Float>(Float(try r.i8()), Float(try r.i8()), Float(try r.i8())) / 127
                props.append(.flatHand(wrist: wrist, palm: palm, fingers: fingers))
            default:
                throw StickFormatError.unknownProp(tag)
            }
        }

        var frames: [[SIMD3<Float>]] = []
        if version == 2 {
            frames.reserveCapacity(frameCount)
            for _ in 0..<frameCount {
                frames.append(try (0..<pointCount).map { _ in try r.position() })
            }
        } else {
            let length = Int(try r.u32())
            frames = try Self.unpackFrames(Data(try r.bytes(length)), frameCount: frameCount, pointCount: pointCount)
        }
        guard r.remaining == 0 else { throw StickFormatError.trailingBytes(r.remaining) }
        self.init(duration: duration, frames: frames, props: props)
    }

    public init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url))
    }

    /// Point-major, second-order-delta, DEFLATE-compressed frames (see the layout above).
    static func packFrames(_ frames: [[SIMD3<Float>]], pointCount: Int) -> Data {
        var raw = ByteWriter()
        for point in 0..<pointCount {
            for axis in 0..<3 {
                var previous: Int16 = 0, beforeThat: Int16 = 0
                for (f, frame) in frames.enumerated() {
                    let value = ByteWriter.signedMM(frame[point][axis])
                    raw.i16(value &- predicted(frame: f, previous: previous, beforeThat: beforeThat))
                    beforeThat = previous
                    previous = value
                }
            }
        }
        guard let packed = try? (raw.data as NSData).compressed(using: .zlib) else {
            preconditionFailure("DEFLATE compression of \(raw.data.count) bytes failed")
        }
        return packed as Data
    }

    static func unpackFrames(_ packed: Data, frameCount: Int, pointCount: Int) throws -> [[SIMD3<Float>]] {
        let expected = frameCount * pointCount * 6
        // DEFLATE can't expand data by more than about 1032:1, so a header claiming more is damaged. Checking first
        // means a bad file can't make us allocate a huge buffer.
        guard !packed.isEmpty, expected <= packed.count * 1032 else { throw StickFormatError.badFrameData }
        // One spare byte: if the stream fills it, the block holds more than the header says.
        var raw = Data(count: expected + 1)
        let written = raw.withUnsafeMutableBytes { output in
            packed.withUnsafeBytes { input in
                compression_decode_buffer(output.bindMemory(to: UInt8.self).baseAddress!, expected + 1,
                                          input.bindMemory(to: UInt8.self).baseAddress!, packed.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expected else { throw StickFormatError.badFrameData }
        raw.removeLast()
        var r = ByteReader(raw)
        var millimetres = [SIMD3<Int16>](repeating: .zero, count: frameCount * pointCount)
        for point in 0..<pointCount {
            for axis in 0..<3 {
                var previous: Int16 = 0, beforeThat: Int16 = 0
                for f in 0..<frameCount {
                    let value = try r.i16() &+ predicted(frame: f, previous: previous, beforeThat: beforeThat)
                    millimetres[f * pointCount + point][axis] = value
                    beforeThat = previous
                    previous = value
                }
            }
        }
        return (0..<frameCount).map { f in
            (0..<pointCount).map { point in
                let m = millimetres[f * pointCount + point]
                return SIMD3<Float>(Float(m.x), Float(m.y), Float(m.z)) / 1000
            }
        }
    }

    /// Where the next value is expected: nothing yet, then standing still, then carrying on at the same speed.
    private static func predicted(frame: Int, previous: Int16, beforeThat: Int16) -> Int16 {
        switch frame {
        case 0: 0
        case 1: previous
        default: (previous &* 2) &- beforeThat
        }
    }
}

struct ByteWriter {
    private(set) var data = Data()

    mutating func bytes(_ b: [UInt8]) { data.append(contentsOf: b) }
    mutating func u8(_ v: UInt8) { data.append(v) }
    mutating func i8(_ v: Int8) { data.append(UInt8(bitPattern: v)) }
    mutating func u16(_ v: UInt16) { data.append(UInt8(v & 0xFF)); data.append(UInt8(v >> 8)) }
    mutating func i16(_ v: Int16) { u16(UInt16(bitPattern: v)) }
    mutating func u32(_ v: UInt32) { u16(UInt16(v & 0xFFFF)); u16(UInt16(v >> 16)) }

    mutating func position(_ p: SIMD3<Float>) {
        for c in [p.x, p.y, p.z] { i16(Self.signedMM(c)) }
    }

    mutating func anchor(_ a: Anchor) {
        switch a {
        case let .fixed(p):
            u8(0); position(p)
        case let .point(i, offset):
            u8(1); u8(UInt8(i)); position(offset)
        }
    }

    static func signedMM(_ metres: Float) -> Int16 {
        Int16(clamping: Int((metres * 1000).rounded()))
    }

    static func unsignedMM(_ metres: Float) -> UInt16 {
        UInt16(clamping: Int((metres * 1000).rounded()))
    }
}

struct ByteReader {
    private let bytes: [UInt8]
    private var offset = 0

    init(_ data: Data) { bytes = Array(data) }

    var remaining: Int { bytes.count - offset }

    mutating func bytes(_ n: Int) throws -> [UInt8] {
        guard remaining >= n else { throw StickFormatError.truncated }
        defer { offset += n }
        return Array(bytes[offset..<offset + n])
    }

    mutating func u8() throws -> UInt8 { try bytes(1)[0] }
    mutating func i8() throws -> Int8 { Int8(bitPattern: try u8()) }
    mutating func u16() throws -> UInt16 {
        let b = try bytes(2)
        return UInt16(b[0]) | UInt16(b[1]) << 8
    }
    mutating func i16() throws -> Int16 { Int16(bitPattern: try u16()) }
    mutating func u32() throws -> UInt32 {
        let low = UInt32(try u16())
        let high = UInt32(try u16())
        return low | high << 16
    }

    mutating func position() throws -> SIMD3<Float> {
        SIMD3(Float(try i16()), Float(try i16()), Float(try i16())) / 1000
    }
}
