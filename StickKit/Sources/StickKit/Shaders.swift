/// Metal source, compiled at runtime so the package builds with plain `swift build`
/// (SwiftPM doesn't compile .metal files outside Xcode).
enum StickShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Vertex {
        packed_float3 position;
        packed_float3 normal;
        float end;              // capsule: +1 top half, -1 bottom half; 0 otherwise
    };

    struct Instance {
        float4 c0, c1, c2;      // rotation columns
        float4 center;
        float4 extent;          // half sizes; w = scale of the capsule's -y end
        float4 color;
    };

    struct Frame {
        float4x4 viewProj;
        float4 eye;
        float4 light;
        float4 outlineColor;
        float2 viewport;        // drawable size in pixels
        float projY;            // projection[1][1]
        float outlinePixels;
        float4 backdropTop;     // w = spotlight strength
        float4 backdropBottom;
        float4 backdropLine;
    };

    struct Draw {
        uint capsule;
        float outline;          // 0 = fill pass, 1 = outline (inverted hull) pass
        float2 pad;
    };

    struct ShapeOut {
        float4 position [[position]];
        float3 normal;
        float3 world;
        float4 color;
        float3 local;           // position on the unit mesh, for muscle fibres; the shorts colour on the athlete
        float muscle;           // 1 for ellipsoids (muscles)
        float shorts;           // athlete only: > 0 inside the shorts
        float hair;             // athlete only: > 0 inside the hair
        float3 hairColor;
    };

    vertex ShapeOut shape_vertex(uint vid [[vertex_id]],
                                 uint iid [[instance_id]],
                                 const device Vertex *vertices [[buffer(0)]],
                                 const device Instance *instances [[buffer(1)]],
                                 constant Frame &f [[buffer(2)]],
                                 constant Draw &d [[buffer(3)]]) {
        Vertex v = vertices[vid];
        Instance inst = instances[iid];
        float3 local = float3(v.position);

        // Grow the hull by a fixed number of screen pixels, so lines look
        // the same in a 48 pt thumbnail and a full-screen view.
        float dist = distance(f.eye.xyz, inst.center.xyz);
        float worldPerPixel = dist * 2.0 / (f.viewport.y * f.projY);
        // color.w scales the line: 1 for most shapes, thinner for muscles.
        float inflate = d.outline * f.outlinePixels * worldPerPixel * inst.color.w;

        float3 p;
        float3 n = float3(v.normal);
        if (d.capsule == 2) {
            // Ellipsoid: the capsule mesh's unit sphere halves, scaled on every axis, no straight part.
            float3 r = inst.extent.xyz;
            p = local * (r + inflate);
            n = local / max(r, float3(1e-4));
        } else if (d.capsule != 0) {
            // Rounded shape: x and z radii can differ (an oval torso), and the end at -y
            // can be scaled by extent.w (limbs that taper). The caps use the smaller radius.
            float s = v.end > 0 ? 1.0 : inst.extent.w;
            float3 r = float3(inst.extent.x, min(inst.extent.x, inst.extent.z), inst.extent.z) * s;
            p = local * (r + inflate) + float3(0, v.end * inst.extent.y, 0);
            n = local / max(r, float3(1e-4));
        } else {
            p = local * (inst.extent.xyz + inflate);
        }

        float3x3 R = float3x3(inst.c0.xyz, inst.c1.xyz, inst.c2.xyz);
        float3 world = inst.center.xyz + R * p;

        ShapeOut o;
        o.position = f.viewProj * float4(world, 1);
        o.normal = R * n;
        o.world = world;
        o.color = inst.color;
        o.local = local;
        o.muscle = d.capsule == 2 ? 1.0 : 0.0;
        o.shorts = -1.0;
        o.hair = -1.0;
        o.hairColor = float3(0);
        return o;
    }

    // Skinned athlete: each vertex blends up to four segment matrices.
    struct BodyVertex {
        packed_float3 position;
        packed_float3 normal;
        uchar4 segments;
        uchar4 weights;
        uchar4 extra;           // muscle tag, highlight weight, cavity, material
        uchar4 extra2;          // shorts field (128 = hem), hand (1 left, 2 right), hair field (128 = hairline), padding
    };

    struct BodyParams {
        float4x4 segments[17];
        uint primary;           // bit per MuscleTag to highlight fully
        uint secondary;         // …and lightly
        float2 open;            // how open each hand is (left, right): 0 fist, 1 flat
        float4 highlight;
        float4 skin;
        float4 shorts;
        float4 dark;            // eyes and hair
    };

    vertex ShapeOut body_vertex(uint vid [[vertex_id]],
                                const device BodyVertex *vertices [[buffer(0)]],
                                constant BodyParams &b [[buffer(1)]],
                                constant Frame &f [[buffer(2)]],
                                constant Draw &d [[buffer(3)]],
                                const device float4 *openHands [[buffer(4)]]) {
        BodyVertex v = vertices[vid];
        float4 w = float4(v.weights) / 255.0;
        float4x4 m = b.segments[v.segments.x] * w.x + b.segments[v.segments.y] * w.y
                   + b.segments[v.segments.z] * w.z + b.segments[v.segments.w] * w.w;
        float3 rest = float3(v.position), restN = float3(v.normal);
        if (v.extra2.y != 0) {
            float open = v.extra2.y == 1 ? b.open.x : b.open.y;
            rest = mix(rest, openHands[vid * 2].xyz, open);
            restN = normalize(mix(restN, openHands[vid * 2 + 1].xyz, open));
        }
        float3 world = (m * float4(rest, 1)).xyz;
        float3 n = normalize((m * float4(restN, 0)).xyz);

        float dist = distance(f.eye.xyz, world);
        float worldPerPixel = dist * 2.0 / (f.viewport.y * f.projY);
        world += n * d.outline * f.outlinePixels * worldPerPixel;

        uint material = v.extra.w;
        float4 color = material >= 2 ? b.dark : b.skin;
        float3 cloth = b.shorts.rgb;
        uint bit = 1u << v.extra.x;
        float tagWeight = float(v.extra.y) / 255.0;
        float amount = (b.primary & bit) != 0 ? 1.0 : ((b.secondary & bit) != 0 ? 0.45 : 0.0);
        if (v.extra.x != 0 && amount > 0) {
            color.rgb = mix(color.rgb, b.highlight.rgb, amount * tagWeight);
            if (amount > 0.9) cloth = mix(cloth, b.highlight.rgb, 0.5 * tagWeight);
        }
        // Creases between muscles read darker, like shading in an anatomy drawing; fabric only a little.
        float cavity = float(v.extra.z) / 255.0;
        color.rgb *= 1.0 - 0.42 * cavity;
        cloth *= 1.0 - 0.12 * cavity;

        ShapeOut o;
        o.position = f.viewProj * float4(world, 1);
        o.normal = n;
        o.world = world;
        o.color = float4(color.rgb, 1);
        // Eyes carry their rest position (and, below, the eyeball's centre), so the fragment can draw the
        // iris and pupil as exact circles however coarse the eyeball mesh is.
        o.local = material == 2 ? rest : cloth;
        o.muscle = material == 2 ? 2.0 : 0.0;
        o.shorts = material >= 2 ? -1.0 : (float(v.extra2.x) - 128.0) / 127.0;
        o.hair = material >= 2 ? -1.0 : (float(v.extra2.z) - 128.0) / 127.0;
        o.hairColor = b.dark.rgb * (1.0 - 0.2 * cavity);
        // For eyes, the eyeball's centre (rest pose) instead: positions are linear across each triangle, so the
        // direction from the centre is exact per pixel and the iris and pupil come out as true circles.
        if (material == 2) o.hairColor = rest - restN * 0.016;
        return o;
    }

    fragment float4 shape_fragment(ShapeOut in [[stage_in]], constant Frame &f [[buffer(0)]]) {
        float3 n = normalize(in.normal);
        float3 l = normalize(f.light.xyz);
        float3 v = normalize(f.eye.xyz - in.world);
        float wrap = dot(n, l) * 0.5 + 0.5;     // soft, never fully black
        float sky = n.y * 0.5 + 0.5;            // a little lighter on top
        float rim = pow(1.0 - saturate(dot(n, v)), 3.0);
        float shade = 0.56 + 0.32 * wrap + 0.12 * sky;
        // The athlete's shorts: a crisp hem wherever the interpolated field crosses zero.
        float3 base = in.shorts > 0.0 ? in.local : in.color.rgb;
        // Buzz cut: the interpolated field gives a smooth hairline (field units are 3 cm) that fades in over
        // about a centimetre, with a little of the scalp showing through, like close-cropped hair.
        base = mix(base, in.hairColor, 0.88 * smoothstep(-0.08, 0.3, in.hair));
        // Muscle fibres: fine grooves running along the muscle, fading out at its ends.
        if (in.muscle > 1.5) {
            // Eyeball: off-white, a dark iris with a darker rim, a black pupil and a small catch light.
            float gaze = dot(normalize(in.local - in.hairColor), float3(0, 0, 1));
            float3 eye = float3(0.92, 0.91, 0.89);
            eye = mix(eye, float3(0.20, 0.17, 0.15), smoothstep(0.895, 0.905, gaze));
            eye = mix(eye, float3(0.33, 0.28, 0.24), smoothstep(0.93, 0.96, gaze));
            eye = mix(eye, float3(0.04, 0.04, 0.05), smoothstep(0.984, 0.988, gaze));
            float glint = pow(saturate(dot(n, normalize(l + v))), 90.0);
            return float4(eye * (0.62 + 0.38 * wrap) + glint * 0.6, 1);
        }
        if (in.muscle > 0.5) {
            float angle = atan2(in.local.z, in.local.x);
            float fibre = smoothstep(0.9, 1.0, abs(sin(angle * 13.0 + in.local.y * 1.5)));
            float ends = 1.0 - smoothstep(0.5, 0.92, abs(in.local.y));
            // Barely there on plain skin; clear on highlighted (coloured) muscles.
            float colourful = smoothstep(0.1, 0.3, max(in.color.r, max(in.color.g, in.color.b)) - min(in.color.r, min(in.color.g, in.color.b)));
            shade *= 1.0 - mix(0.025, 0.11, colourful) * fibre * ends;
        }
        // A soft satin highlight so rounded forms read as sculpted.
        float spec = pow(saturate(dot(n, normalize(l + v))), 28.0) * 0.10;
        return float4(base * shade + rim * 0.05 + spec, 1);
    }

    fragment float4 outline_fragment(ShapeOut in [[stage_in]], constant Frame &f [[buffer(0)]]) {
        // Full-weight lines are ink; thin ones (muscles) are a soft crease in a darker shade of the skin.
        float ink = smoothstep(0.6, 1.0, in.color.w);
        return float4(mix(in.color.rgb * 0.7, f.outlineColor.rgb, ink), 1);
    }

    // Full-screen gradient behind everything.
    struct BackgroundOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex BackgroundOut background_vertex(uint vid [[vertex_id]]) {
        float2 p = float2(float((vid << 1) & 2), float(vid & 2));
        BackgroundOut o;
        o.position = float4(p * 2.0 - 1.0, 0, 1);
        o.uv = float2(p.x, 1.0 - p.y);
        return o;
    }

    fragment float4 background_fragment(BackgroundOut in [[stage_in]], constant Frame &f [[buffer(0)]]) {
        // Gradient under a soft spotlight. The app's Theme stage colours match these ends.
        float3 c = mix(f.backdropTop.xyz, f.backdropBottom.xyz, saturate(in.uv.y));
        float glow = 1.0 - smoothstep(0.0, 0.62, length((in.uv - float2(0.5, 0.40)) * float2(1.0, 0.85)));
        return float4(c + glow * glow * f.backdropTop.w, 1);
    }

    // Floor: faint grid that fades out, plus a soft contact shadow under the figure.
    struct GroundOut {
        float4 position [[position]];
        float3 world;
    };

    vertex GroundOut ground_vertex(uint vid [[vertex_id]], constant Frame &f [[buffer(0)]]) {
        const float2 corners[6] = { float2(-1, -1), float2(1, -1), float2(1, 1),
                                    float2(-1, -1), float2(1, 1), float2(-1, 1) };
        float2 c = corners[vid] * 3.0;
        GroundOut o;
        o.world = float3(c.x, 0, c.y);
        o.position = f.viewProj * float4(o.world, 1);
        return o;
    }

    fragment float4 ground_fragment(GroundOut in [[stage_in]], constant Frame &f [[buffer(0)]]) {
        float2 g = in.world.xz / 0.25;
        float2 cell = abs(fract(g - 0.5) - 0.5) / fwidth(g);
        float line = 1.0 - min(min(cell.x, cell.y), 1.0);
        float r = length(in.world.xz);
        float lineAlpha = line * 0.06 * (1.0 - smoothstep(0.6, 2.2, r));
        // The pool of light the figure stands in.
        float pool = 0.055 * (1.0 - smoothstep(0.25, 1.35, r));
        float shadow = 0.45 * (1.0 - smoothstep(0.0, 0.6, length(in.world.xz * float2(1.0, 1.25))));
        // Premultiplied: grid lines and a pool of light over a black contact shadow.
        float3 colour = f.backdropLine.xyz * lineAlpha + float3(pool);
        float alpha = lineAlpha + pool;
        return float4(colour, alpha + (1.0 - alpha) * shadow);
    }
    """
}
