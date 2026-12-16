#include <metal_stdlib>
using namespace metal;

// Inverse-map a feathered joint rather than moving the portrait or its badge.
static float2 jointSample(float2 point, float4 region, float2 travel) {
    float2 relative = (point - region.xy) / region.zw;
    float weight = 1.0 - smoothstep(0.25, 1.0, length(relative));
    return point - travel * weight;
}

static float blinkSample(float2 point, float2 center, float2 radius, float amount) {
    float edge = radius.y * 1.8;
    float dy = point.y - center.y;
    if (abs(dy) >= edge) { return point.y; }

    // Bring the upper lid toward the lower one, tapering at each corner.
    float falloff = 1.0 - smoothstep(0.30, 1.0, abs(point.x - center.x) / radius.x);
    float closure = saturate(amount) * falloff;
    float meeting = radius.y * 0.32 * closure;
    float sourceY = dy < meeting
        ? mix(-edge, 0.0, (dy + edge) / (meeting + edge))
        : mix(0.0, edge, (dy - meeting) / (edge - meeting));
    float distance = abs(sourceY);
    float narrow = radius.y * (1.0 - closure * 0.92);
    float stretched = distance < narrow
        ? distance * radius.y / narrow
        : mix(radius.y, edge, (distance - narrow) / (edge - narrow));
    return center.y + sign(sourceY) * stretched;
}

[[ stitchable ]] float2 fiboPortraitGesture(
    float2 position, float size, float4 eyes, float2 eyeRadius, float blink,
    float4 firstRegion, float4 secondRegion, float4 travel
) {
    float2 uv = position / size;
    uv = jointSample(uv, firstRegion, travel.xy);
    uv = jointSample(uv, secondRegion, travel.zw);
    float2 eye = uv.x < (eyes.x + eyes.z) * 0.5 ? eyes.xy : eyes.zw;
    uv.y = blinkSample(uv, eye, eyeRadius, blink);
    return clamp(uv * size, float2(0.0), float2(size));
}

// Flex the painted hand around its wrist and feather the turn into the forearm.
// The lower arm and shoulder texels never move with this pass.
[[ stitchable ]] float2 fiboPaintedWrist(float2 position, float2 wrist, float height, float angle) {
    float weight = 1.0 - smoothstep(wrist.y - height * 0.10, wrist.y + height * 0.15, position.y);
    float a = -angle * weight;
    float2 delta = position - wrist;
    float c = cos(a), s = sin(a);
    return wrist + float2(delta.x * c - delta.y * s, delta.x * s + delta.y * c);
}
