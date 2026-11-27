import simd

/// Where a hand's fist closes this frame: the grip centre and the handle's direction (the knuckle line).
public struct HandGrip: Sendable, Equatable {
    public var center: SIMD3<Float>
    public var axis: SIMD3<Float>
    /// The direction from wrist to fist, roughly along the forearm.
    public var reach: SIMD3<Float>
    /// Where the wrist ends up behind the fist; the forearm stretches or shortens to meet it.
    public var wrist: SIMD3<Float>
}

/// An open hand this frame: which way the palm faces and the fingers point (world directions).
public struct FlatHand: Sendable, Equatable {
    public var palm: SIMD3<Float>
    public var fingers: SIMD3<Float>
    /// 1 fully flat; less curls the fingers part way, hooking them round a bar resting on them.
    public var openness: Float = 1
}

/// Closes the athlete's fists around whatever each hand holds.
///
/// Animations put equipment at the wrist joint (that suited the old mitten hands). A real fist grips
/// about `fistReach` beyond the wrist, so for each hand this finds the handle, then meets halfway:
/// movable equipment slides out towards the fist and the fist slides back along the forearm. Fixed
/// bars (pull-up bars, machine handles) don't move, so the fist does all of it. A loaded barbell
/// never moves down into the floor.
enum Grip {
    struct Handle {
        var center: SIMD3<Float>
        var axis: SIMD3<Float>
        /// Prop points that move with the fist, if the equipment can move.
        var movable: [Int]
        /// Lowest the handle line may go (a barbell's plates resting on the floor).
        var floor: Float = -.infinity
        /// How far movable equipment slides out to the fist, 0–1 (a bar resting on the body slides less).
        var slide: Float = 1
        var distance: Float
    }

    static let wrists = [Joint.wristL.rawValue, Joint.wristR.rawValue]
    static let elbows = [Joint.elbowL.rawValue, Joint.elbowR.rawValue]
    /// Where a bar rests on an open hand: this far along the fingers from the wrist joint (the finger
    /// pads near the tips), and this far off the palm side (finger thickness plus the bar's radius).
    static let flatBarAlong: Float = 0.165
    static let flatBarAbove: Float = 0.025
    /// A bar this close to a wrist is being held.
    static let reach: Float = 0.09

    /// Grips and open hands for (left, right), and the points props should be drawn from.
    static func solve(points p: [SIMD3<Float>], props: [Prop], fistReach: Float)
        -> (grips: [HandGrip?], flat: [FlatHand?], propPoints: [SIMD3<Float>]) {
        var moved = p
        var grips: [HandGrip?] = [nil, nil]
        var flat: [FlatHand?] = [nil, nil]
        for side in 0..<2 {
            let w = wrists[side]
            if let hand = props.lazy.compactMap({ prop -> FlatHand? in
                guard case let .flatHand(wrist, palm, fingers) = prop, wrist == w else { return nil }
                return FlatHand(palm: palm, fingers: fingers)
            }).first {
                flat[side] = hand
                // A bar held on an open hand (a fingertip front rack) rests on the finger pads near the
                // tips, on the palm side.
                for case let .barbell(a, b, _) in props where a == w || b == w {
                    let palm = simd_normalize(hand.palm), fingers = simd_normalize(hand.fingers)
                    moved[w] = p[w] + fingers * flatBarAlong + palm * flatBarAbove
                    flat[side]?.openness = 0.6
                }
                continue
            }
            var forearm = p[w] - p[elbows[side]]
            forearm = simd_length(forearm) > 1e-5 ? simd_normalize(forearm) : [0, -1, 0]
            guard let handle = handles(for: w, points: p, props: props, forearm: forearm).min(by: { $0.distance < $1.distance }),
                  simd_length(handle.axis) > 1e-4 else { continue }
            let axis = simd_normalize(handle.axis)
            var along = forearm - axis * simd_dot(forearm, axis)
            guard simd_length(along) > 0.2 else { continue }   // forearm runs along the bar: leave the hand alone
            along = simd_normalize(along)

            var shift = handle.movable.isEmpty ? 0 : fistReach * handle.slide
            if along.y < -1e-3, handle.floor > -.infinity {
                shift = max(0, min(shift, (handle.center.y - handle.floor) / -along.y))
            }
            let center = handle.center + along * shift
            for i in handle.movable { moved[i] = p[i] + along * shift }
            grips[side] = HandGrip(center: center, axis: axis, reach: along, wrist: center - along * fistReach)
        }
        return (grips, flat, moved)
    }

    /// Everything the hand at wrist point `w` could be holding.
    static func handles(for w: Int, points p: [SIMD3<Float>], props: [Prop], forearm: SIMD3<Float>) -> [Handle] {
        let wrist = p[w]
        var found: [Handle] = []
        func line(_ a: SIMD3<Float>, _ b: SIMD3<Float>, movable: [Int] = [], floor: Float = -.infinity) {
            let d = b - a
            let t = simd_length_squared(d) > 1e-8 ? simd_clamp(simd_dot(wrist - a, d) / simd_length_squared(d), 0, 1) : 0
            let closest = a + d * t
            let distance = simd_distance(closest, wrist)
            if distance < reach { found.append(Handle(center: closest, axis: d, movable: movable, floor: floor, distance: distance)) }
        }
        for prop in props {
            switch prop {
            case let .barbell(a, b, plateRadius):
                let axis = p[a] - p[b]
                let dir = simd_length(axis) > 1e-4 ? simd_normalize(axis) : SIMD3<Float>(1, 0, 0)
                let c = (p[a] + p[b]) / 2
                // A bar resting on the body (across the back in a squat, the front of the shoulders, the hips)
                // stays put and the hands move to it. Blend by distance, so a bar leaving the shoulders
                // (overhead press) eases out to the fists instead of jumping.
                let nearest = [Joint.neck, .chest, .pelvis].map { simd_distance(p[$0.rawValue], c) }.min() ?? 1
                line(c - dir * 0.6, c + dir * 0.6,
                     movable: [a, b].filter { $0 == w || simd_distance(p[$0], wrist) < reach },
                     floor: plateRadius)
                if !found.isEmpty, found[found.count - 1].axis == (c + dir * 0.6) - (c - dir * 0.6) {
                    found[found.count - 1].slide = simd_smoothstep(0.14, 0.30, nearest)
                }
            case let .dumbbell(point, axis):
                let dir = Prop.handleAxis(point: point, axis: axis, points: p)
                line(p[point] - dir * 0.07, p[point] + dir * 0.07, movable: [point])
            case let .kettlebell(handle, along):
                var down = p[handle] - p[along]
                down = simd_length(down) > 1e-4 ? simd_normalize(down) : [0, -1, 0]
                var side = simd_cross(down, [0, 0, 1])
                if simd_length(side) < 1e-3 { side = simd_cross(down, [1, 0, 0]) }
                side = simd_normalize(side)
                line(p[handle] - side * 0.065, p[handle] + side * 0.065, movable: [handle])
            case let .cylinder(a, b, _, _):
                line(a, b)
            case let .link(from, to, shape, width, _, _):
                guard shape != .slab else { continue }
                let a = from.resolve(p), b = to.resolve(p)
                let fromPoint: Int? = if case let .point(i, _) = from { i } else { nil }
                let toPoint: Int? = if case let .point(i, _) = to { i } else { nil }
                let heldEnd = [fromPoint, toPoint].compactMap { $0 }.first { simd_distance(p[$0], wrist) < reach }
                if width < 0.025, let end = heldEnd {
                    // A cable ending at the hand: its handle runs across the cable and the forearm.
                    let cable = (end == toPoint ? b - a : a - b)
                    let across = simd_cross(cable, forearm)
                    if simd_length(across) > 1e-4 {
                        let movable = end >= Joint.allCases.count || end == w ? [end] : []
                        found.append(Handle(center: p[end], axis: across, movable: movable,
                                            distance: simd_distance(p[end], wrist)))
                    }
                } else if width >= 0.025 {
                    line(a, b, movable: [fromPoint, toPoint].compactMap { $0 }.filter { $0 >= Joint.allCases.count })
                }
            case .box, .attachedBox, .flatHand:
                continue
            }
        }
        return found
    }

    /// The hand segment's matrix for an open hand: turned at the wrist so the palm and fingers face
    /// the given ways. The wrist joint stays put.
    static func flatTransform(_ hand: FlatHand, side: Int, wrist: SIMD3<Float>, model: BodyModel) -> simd_float4x4 {
        func basis(_ palm: SIMD3<Float>, _ fingers: SIMD3<Float>) -> simd_float3x3 {
            let n = simd_normalize(palm)
            var f = fingers - n * simd_dot(fingers, n)
            f = simd_length(f) > 1e-4 ? simd_normalize(f) : simd_normalize(simd_cross(n, [1, 0, 0]))
            return simd_float3x3(columns: (f, n, simd_cross(f, n)))
        }
        let rotation = basis(hand.palm, hand.fingers) * basis(model.openPalm[side], model.openFingers[side]).transpose
        let restWrist = side == 0 ? model.restPose[.wristL] : model.restPose[.wristR]
        let translation = wrist - rotation * restWrist
        return simd_float4x4(columns: (SIMD4(rotation.columns.0, 0), SIMD4(rotation.columns.1, 0),
                                       SIMD4(rotation.columns.2, 0), SIMD4(translation, 1)))
    }

    /// The hand segment's matrix for a grip: the rest fist moved onto the handle, knuckles along it.
    static func handTransform(_ grip: HandGrip, side: Int, model: BodyModel, current: simd_float4x4) -> simd_float4x4 {
        let wrist = side == 0 ? model.restPose[.wristL] : model.restPose[.wristR]
        let restFist = model.fistCenter[side]
        let restK = simd_normalize(model.knuckleAxis[side])
        var restH = restFist - wrist
        restH = simd_normalize(restH - restK * simd_dot(restH, restK))
        let restN = simd_cross(restK, restH)

        // Keep the thumb on the side it was on before gripping, so the forearm doesn't flip.
        let linear = simd_float3x3(SIMD3(current.columns.0.x, current.columns.0.y, current.columns.0.z),
                                   SIMD3(current.columns.1.x, current.columns.1.y, current.columns.1.z),
                                   SIMD3(current.columns.2.x, current.columns.2.y, current.columns.2.z))
        let wasK = linear * restK
        let k = simd_dot(grip.axis, wasK) >= 0 ? grip.axis : -grip.axis
        var h = grip.reach - k * simd_dot(grip.reach, k)
        h = simd_length(h) > 1e-4 ? simd_normalize(h) : restH
        let n = simd_cross(k, h)

        let rotation = simd_float3x3(columns: (k, h, n)) * simd_float3x3(columns: (restK, restH, restN)).transpose
        let translation = grip.center - rotation * restFist
        return simd_float4x4(columns: (SIMD4(rotation.columns.0, 0), SIMD4(rotation.columns.1, 0),
                                       SIMD4(rotation.columns.2, 0), SIMD4(translation, 1)))
    }
}
