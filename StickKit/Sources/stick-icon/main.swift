import CoreGraphics
import Foundation
import ImageIO
import StickAuthoring
import StickKit
import UniformTypeIdentifiers

// `swift run stick-icon <output.png> <exercise-id> <seconds> <yaw°> <pitch°> <distance> <target-joint> [size] [--light | --matte]`
//
// Renders one square frame of a baked exercise with a free camera, for app-icon and marketing artwork.
// Plates are drawn in the app's signal orange. --matte writes the figure and equipment on a transparent
// background (rendered on black and on white; alpha comes from the difference), for compositing.
let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 7, let time = Double(args[2]), let yaw = Float(args[3]), let pitch = Float(args[4]),
      let distance = Float(args[5]), let joint = Joint.allCases.first(where: { "\($0)" == args[6] }) else {
    print("usage: stick-icon <output.png> <exercise-id> <seconds> <yaw°> <pitch°> <distance> <target-joint> [size] [--light]")
    exit(2)
}
let size = args.count > 7 ? Int(args[7]) ?? 1024 : 1024
let light = args.contains("--light")
let matte = args.contains("--matte")
let animation = try StickAnimation(contentsOf: RepoPaths.baked(from: #filePath).appendingPathComponent("\(args[1]).stk"))
let scene = animation.scene(named: args[1], at: time)
let target = scene.pose?[joint] ?? animation.focus
let camera = OrbitCamera(target: target, yaw: yaw * .pi / 180, pitch: pitch * .pi / 180, distance: distance, fovY: 30 * .pi / 180)
let signal: SIMD3<Float> = [0.933, 0.294, 0.078]   // Theme.signal, light mode (#EE4B14)
let backdrop = light
    ? Backdrop(top: [0.93, 0.93, 0.94], bottom: [0.84, 0.845, 0.855], glow: 0.05, line: [0, 0, 0], accent: signal)
    : Backdrop(top: [0.085, 0.088, 0.098], bottom: [0.025, 0.027, 0.031], glow: 0.07, line: [0.025, 0.027, 0.031], accent: signal)
let renderer = try StickRenderer()
@MainActor func render(_ backdrop: Backdrop) throws -> CGImage {
    try renderer.snapshot(scene, camera: camera, width: size, height: size, outlinePixels: Float(size) / 300, backdrop: backdrop)
}
func pixels(_ image: CGImage) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: size * size * 4)
    let context = CGContext(data: &data, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    return data
}
let image: CGImage
if matte {
    func flat(_ v: Float) -> Backdrop { Backdrop(top: [v, v, v], bottom: [v, v, v], glow: 0, line: [v, v, v], accent: signal) }
    let black = pixels(try render(flat(0))), white = pixels(try render(flat(1)))
    var out = [UInt8](repeating: 0, count: size * size * 4)   // premultiplied RGBA
    for i in stride(from: 0, to: out.count, by: 4) {
        var alpha: Float = 0
        for c in 0..<3 { alpha += 1 - (Float(white[i + c]) - Float(black[i + c])) / 255 }
        alpha = min(1, max(0, alpha / 3))
        for c in 0..<3 { out[i + c] = UInt8(min(Float(black[i + c]), alpha * 255)) }   // colour over black = premultiplied colour
        out[i + 3] = UInt8((alpha * 255).rounded())
    }
    let context = CGContext(data: &out, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    image = context.makeImage()!
} else {
    image = try render(backdrop)
}
let url = URL(fileURLWithPath: args[0])
guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { exit(1) }
print("wrote \(url.path)")
