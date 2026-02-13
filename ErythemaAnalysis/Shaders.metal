#include <metal_stdlib>
using namespace metal;

// Brightness/Contrast adjustment (applied in 0-255 range)
float3 applyBrightnessContrast(float3 rgb, float brightness, float contrast) {
    float3 result = (rgb - 127.5f) * contrast + 127.5f + brightness * 255.0f;
    return clamp(result, 0.0f, 255.0f);
}

// MARK: - Passthrough (Original)

kernel void passthrough(
    texture2d<float, access::read> inTex [[texture(0)]],
    texture2d<float, access::write> outTex [[texture(1)]],
    constant float &brightness [[buffer(0)]],
    constant float &contrast [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= inTex.get_width() || gid.y >= inTex.get_height()) {
        return;
    }

    float4 pixel = inTex.read(gid);
    float3 rgb = pixel.rgb * 255.0f;
    rgb = applyBrightnessContrast(rgb, brightness, contrast);
    float4 result = float4(rgb / 255.0f, 1.0f);
    outTex.write(result, gid);
}

// MARK: - Direct Red Transform (Erythema Detection)
// Formula: 5G - 2R - 3B + 191.25
// Higher green relative to red and blue = lighter output
// More redness = darker output (lower value)

kernel void directRedTransform(
    texture2d<float, access::read> inTex [[texture(0)]],
    texture2d<float, access::write> outTex [[texture(1)]],
    constant float &brightness [[buffer(0)]],
    constant float &contrast [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= inTex.get_width() || gid.y >= inTex.get_height()) {
        return;
    }

    float4 pixel = inTex.read(gid);
    float3 rgb = pixel.rgb * 255.0f;

    // Direct erythema formula: 5G - 2R - 3B + 191.25
    // This produces a grayscale value where:
    // - Normal skin: mid-gray
    // - Red/inflamed skin: darker (more erythema)
    float gray = 5.0f * rgb.g - 2.0f * rgb.r - 3.0f * rgb.b + 191.25f;

    // Apply brightness/contrast
    gray = (gray - 127.5f) * contrast + 127.5f + brightness * 255.0f;
    gray = clamp(gray, 0.0f, 255.0f);
    gray = gray / 255.0f;

    float4 result = float4(gray, gray, gray, 1.0f);
    outTex.write(result, gid);
}

// MARK: - Render Shaders for Display

struct VertexOutput {
    float4 position [[position]];
    float2 texCoord;
};

vertex VertexOutput vertexShader(
    uint vertexID [[vertex_id]],
    const device float4 *vertices [[buffer(0)]]
) {
    VertexOutput vOut;
    float4 vtx = vertices[vertexID];
    vOut.position = float4(vtx.xy, 0.0f, 1.0f);
    vOut.texCoord = vtx.zw;
    return vOut;
}

fragment float4 fragmentShader(
    VertexOutput vIn [[stage_in]],
    texture2d<float> tex [[texture(0)]],
    sampler samp [[sampler(0)]]
) {
    return tex.sample(samp, vIn.texCoord);
}
