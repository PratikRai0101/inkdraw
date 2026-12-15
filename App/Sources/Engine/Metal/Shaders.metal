#include <metal_stdlib>
using namespace metal;

// MARK: - Shared uniforms / vertex formats (must match Swift layouts)

struct CameraUniforms {
    float2 offset;      // screen-space translation in points
    float2 viewport;    // viewport size in points
    float zoom;
    float pixelScale;   // drawable pixels per point
};

struct FilterUniforms {
    float4 params;      // x: Excalidraw perceptual dark filter, y: Night Reading Invert (0 or 1)
};

struct InkVertex {
    float4 color;       // premultiplied sRGB + alpha
    float2 position;    // world-space position
    float2 padding;
};

struct InkVaryings {
    float4 position [[position]];
    float4 color;
};

struct CompositeVertex {
    float4 position;    // clip-space position
    float2 uv;
    float2 padding;
};

struct CompositeVaryings {
    float4 position [[position]];
    float2 uv;
};

struct BackgroundUniforms {
    float2 offset;
    float2 viewport;
    float4 surfaceColor;
    float4 lineColor;
    float4 deskColor;
    float4 pageRect;    // x, y, width, height in world coordinates
    float4 params0;     // x: zoom, y: pixelScale, z: mode, w: reserved
    float4 params1;     // x: spacing (world), y: line half-width (world), z: bounded (0/1), w: reserved
};

// MARK: - Camera projection

static inline float4 worldToClip(float2 world, constant CameraUniforms& camera) {
    float2 screen = world * camera.zoom + camera.offset;
    float2 ndc = float2(
        (screen.x / max(camera.viewport.x, 0.0001)) * 2.0 - 1.0,
        1.0 - (screen.y / max(camera.viewport.y, 0.0001)) * 2.0
    );
    return float4(ndc, 0.0, 1.0);
}

// MARK: - Ink pass (strokes & vector polygons)

vertex InkVaryings inkVertexShader(uint vertexID [[vertex_id]],
                                   device const InkVertex* vertices [[buffer(0)]],
                                   constant CameraUniforms& camera [[buffer(1)]]) {
    InkVertex v = vertices[vertexID];
    InkVaryings out;
    out.position = worldToClip(v.position, camera);
    out.color = v.color;
    return out;
}

// Excalidraw's exact CSS filter: invert(93%) hue-rotate(180deg), applied in
// sRGB space. Coefficients are the SVG feColorMatrix hue-rotate matrix at 180°.
static inline float3 excalidrawDarkFilter(float3 c) {
    const float p = 0.93;
    const float scale = 1.0 - 2.0 * p; // -0.86
    float3 inverted = p + c * scale;
    float3 out;
    out.r = -0.574 * inverted.r + 1.430 * inverted.g + 0.144 * inverted.b;
    out.g =  0.426 * inverted.r + 0.430 * inverted.g + 0.144 * inverted.b;
    out.b =  0.426 * inverted.r + 1.430 * inverted.g - 0.856 * inverted.b;
    return clamp(out, 0.0, 1.0);
}

fragment float4 inkFragmentShader(InkVaryings in [[stage_in]],
                                  constant FilterUniforms& filter [[buffer(0)]]) {
    float4 color = in.color; // premultiplied alpha
    if (filter.params.x > 0.5 || filter.params.y > 0.5) {
        float alpha = color.a;
        float3 straight = alpha > 0.0001 ? color.rgb / alpha : float3(0.0);
        if (filter.params.x > 0.5) {
            straight = excalidrawDarkFilter(straight);
        }
        if (filter.params.y > 0.5) {
            straight = 1.0 - straight;
        }
        color = float4(straight * alpha, alpha);
    }
    return color;
}

// MARK: - World-space textured element pass (text & images)

struct TexturedVertex {
    float4 color;       // straight RGB tint + alpha opacity
    float2 position;    // world-space position
    float2 uv;
};

struct TexturedVaryings {
    float4 position [[position]];
    float4 color;
    float2 uv;
};

vertex TexturedVaryings texturedVertexShader(uint vertexID [[vertex_id]],
                                             device const TexturedVertex* vertices [[buffer(0)]],
                                             constant CameraUniforms& camera [[buffer(1)]]) {
    TexturedVertex v = vertices[vertexID];
    TexturedVaryings out;
    out.position = worldToClip(v.position, camera);
    out.color = v.color;
    out.uv = v.uv;
    return out;
}

fragment float4 texturedFragmentShader(TexturedVaryings in [[stage_in]],
                                       texture2d<float> texture [[texture(0)]],
                                       constant FilterUniforms& filter [[buffer(0)]]) {
    constexpr sampler textureSampler(address::clamp_to_edge, filter::linear);
    float4 texel = texture.sample(textureSampler, in.uv); // premultiplied alpha
    float alpha = texel.a;
    float3 straight = alpha > 0.0001 ? texel.rgb / alpha : float3(0.0);
    straight *= in.color.rgb;
    if (filter.params.x > 0.5) {
        straight = excalidrawDarkFilter(straight);
    }
    if (filter.params.y > 0.5) {
        straight = 1.0 - straight;
    }
    alpha *= in.color.a;
    return float4(straight * alpha, alpha);
}

// MARK: - Textured composite pass (cached committed scene layers)

vertex CompositeVaryings compositeVertexShader(uint vertexID [[vertex_id]],
                                               device const CompositeVertex* vertices [[buffer(0)]]) {
    CompositeVertex v = vertices[vertexID];
    CompositeVaryings out;
    out.position = v.position;
    out.uv = v.uv;
    return out;
}

fragment float4 compositeFragmentShader(CompositeVaryings in [[stage_in]],
                                        texture2d<float> texture [[texture(0)]],
                                        constant FilterUniforms& filter [[buffer(0)]]) {
    constexpr sampler textureSampler(address::clamp_to_edge, filter::linear);
    float4 color = texture.sample(textureSampler, in.uv); // premultiplied
    if (filter.params.x > 0.5 || filter.params.y > 0.5) {
        float alpha = color.a;
        float3 straight = alpha > 0.0001 ? color.rgb / alpha : float3(0.0);
        if (filter.params.x > 0.5) {
            straight = excalidrawDarkFilter(straight);
        }
        if (filter.params.y > 0.5) {
            straight = 1.0 - straight;
        }
        color = float4(straight * alpha, alpha);
    }
    return color;
}

// MARK: - Background & paper template pass

vertex float4 backgroundVertexShader(uint vertexID [[vertex_id]]) {
    float2 positions[3] = {
        float2(-1.0, -1.0),
        float2(3.0, -1.0),
        float2(-1.0, 3.0)
    };
    return float4(positions[vertexID], 0.0, 1.0);
}

static inline float lineCoverage(float distanceToLine, float halfWidth, float antialias) {
    return 1.0 - smoothstep(halfWidth - antialias, halfWidth + antialias, distanceToLine);
}

fragment float4 backgroundFragmentShader(float4 position [[position]],
                                         constant BackgroundUniforms& u [[buffer(0)]]) {
    float pixelScale = max(u.params0.y, 0.0001);
    float zoom = max(u.params0.x, 0.000001);
    int mode = int(u.params0.z + 0.5);
    bool bounded = u.params1.z > 0.5;
    float spacing = max(u.params1.x, 1.0);
    float halfWidth = max(u.params1.y, 0.3);

    float2 screenPoints = position.xy / pixelScale;
    float2 world = (screenPoints - u.offset) / zoom;
    float antialias = 1.0 / max(zoom * pixelScale, 0.0001); // world units per pixel

    float3 color = u.surfaceColor.rgb;
    float4 line = u.lineColor;

    if (bounded) {
        float2 local = world - u.pageRect.xy;
        float2 size = u.pageRect.zw;
        bool inside = local.x >= 0.0 && local.y >= 0.0 && local.x <= size.x && local.y <= size.y;
        if (!inside) {
            return float4(u.deskColor.rgb, 1.0);
        }
        // Gentle page-edge shading so the sheet reads as an object on the desk.
        float edgeDistance = min(min(local.x, size.x - local.x), min(local.y, size.y - local.y));
        float edgeShade = 1.0 - smoothstep(0.0, 2.0 / zoom, edgeDistance);
        color = mix(color, color * 0.90, edgeShade * 0.3);
    }

    float2 local = bounded ? (world - u.pageRect.xy) : world;

    switch (mode) {
        case 0: {
            // Board: subtle dot grid.
            float2 nearest = round(world / spacing) * spacing;
            float d = length(world - nearest);
            float radius = 1.15;
            float cov = 1.0 - smoothstep(radius - antialias, radius + antialias, d);
            color = mix(color, line.rgb, cov * line.a);
            break;
        }
        case 1: {
            // Blank paper.
            break;
        }
        case 2: {
            // Ruled paper.
            float d = abs(fract(local.y / spacing + 0.5) - 0.5) * spacing;
            float cov = lineCoverage(d, halfWidth, antialias);
            color = mix(color, line.rgb, cov * line.a);
            break;
        }
        case 3: {
            // Grid paper.
            float2 f = abs(fract(local / spacing + 0.5) - 0.5) * spacing;
            float cov = max(
                lineCoverage(f.x, halfWidth, antialias),
                lineCoverage(f.y, halfWidth, antialias)
            );
            color = mix(color, line.rgb, cov * line.a);
            break;
        }
        case 4: {
            // Dotted paper.
            float2 nearest = round(local / spacing) * spacing;
            float d = length(local - nearest);
            float radius = 1.2;
            float cov = 1.0 - smoothstep(radius - antialias, radius + antialias, d);
            color = mix(color, line.rgb, cov * line.a);
            break;
        }
        case 5: {
            // Cornell notes: ruled lines, cue column, and header divider.
            float dy = abs(fract(local.y / spacing + 0.5) - 0.5) * spacing;
            float ruled = lineCoverage(dy, halfWidth, antialias);
            float cueX = u.pageRect.z * 0.28;
            float cue = lineCoverage(abs(local.x - cueX), halfWidth, antialias);
            float header = lineCoverage(abs(local.y - spacing * 2.5), halfWidth, antialias);
            float cov = max(max(ruled, cue), header);
            color = mix(color, line.rgb, cov * line.a);
            break;
        }
        default: {
            break;
        }
    }

    if (u.params0.w > 0.5) {
        color = 1.0 - color;
    }

    return float4(color, 1.0);
}
