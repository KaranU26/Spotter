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
        float inflate = d.outline * f.outlinePixels * worldPerPixel;

        float3 p;
        float3 n = float3(v.normal);
        if (d.capsule != 0) {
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
        return float4(in.color.rgb * shade + rim * 0.05, 1);
    }

    fragment float4 outline_fragment(ShapeOut in [[stage_in]], constant Frame &f [[buffer(0)]]) {
        return f.outlineColor;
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

    fragment float4 background_fragment(BackgroundOut in [[stage_in]]) {
        float3 top = float3(0.205, 0.220, 0.248);
        float3 bottom = float3(0.120, 0.130, 0.150);
        float3 c = mix(top, bottom, saturate(in.uv.y));
        float glow = 1.0 - smoothstep(0.0, 0.75, length(in.uv - float2(0.5, 0.42)));
        return float4(c + glow * 0.045, 1);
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

    fragment float4 ground_fragment(GroundOut in [[stage_in]]) {
        float2 g = in.world.xz / 0.25;
        float2 cell = abs(fract(g - 0.5) - 0.5) / fwidth(g);
        float line = 1.0 - min(min(cell.x, cell.y), 1.0);
        float r = length(in.world.xz);
        float lineAlpha = line * 0.085 * (1.0 - smoothstep(0.7, 2.6, r));
        float shadow = 0.38 * (1.0 - smoothstep(0.0, 0.6, length(in.world.xz * float2(1.0, 1.25))));
        // Premultiplied: white grid over a black shadow.
        return float4(float3(lineAlpha), lineAlpha + (1.0 - lineAlpha) * shadow);
    }
    """
}
