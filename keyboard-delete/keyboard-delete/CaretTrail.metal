//
//  CaretTrail.metal
//  keyboard delete
//
//  A metallic comet trail behind the scrub caret. Used from SwiftUI via
//  `.colorEffect(ShaderLibrary.caretTrail(...))`, drawn behind the text.
//
//  The trail is the area the caret sweeps between `tail` and `head`: moving along
//  a line it's a caret-tall streak; jumping between lines it's a narrow vertical
//  streak; diagonal moves blend the two.
//

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

static float hash11(float n) {
    return fract(sin(n * 127.1) * 43758.5453);
}

/// - position: pixel position in points (SwiftUI provides it).
/// - head:     caret center; the trail is widest and brightest here.
/// - tail:     lagging end of the trail.
/// - height:   caret height, which sets the trail's thickness along a line.
/// - tint:     trail color (the caret red).
/// - strength: 0…1 peak opacity.
[[ stitchable ]] half4 caretTrail(float2 position, half4 color,
                                  float2 head, float2 tail, float height,
                                  half4 tint, float strength) {
    float2 path = head - tail;
    float lengthSquared = dot(path, path);
    if (lengthSquared < 1.0 || height <= 0.0) {
        return half4(0.0h);
    }

    // Nearest point on the path: t = 0 at the tail, 1 at the head.
    float t = saturate(dot(position - tail, path) / lengthSquared);
    float2 offset = position - (tail + path * t);

    // The swept caret: tall (caret height) and a few points wide, tapering to the tail.
    float taper = mix(0.3, 1.0, t);
    float halfHeight = height * 0.45 * taper;
    float halfWidth = 3.0 * taper;
    float coverage = (1.0 - smoothstep(halfWidth * 0.35, halfWidth, abs(offset.x)))
                   * (1.0 - smoothstep(halfHeight * 0.55, halfHeight, abs(offset.y)));
    if (coverage <= 0.0) {
        return half4(0.0h);
    }

    // Brushed metal: fine striations running along the direction of travel,
    // plus a specular line down the trail's center.
    float2 normal = normalize(float2(-path.y, path.x));
    float grain = hash11(floor(dot(position, normal) * 2.0));
    float centered = 1.0 - max(abs(offset.x) / halfWidth, abs(offset.y) / halfHeight);
    float specular = pow(saturate(centered), 3.0);

    float3 base = float3(tint.rgb) * (0.78 + grain * 0.3);
    float3 metal = mix(base, float3(1.0), specular * 0.55);

    // Fades toward the tail so the streak reads as motion, not a highlight.
    float alpha = coverage * pow(t, 1.2) * strength;
    return half4(half3(metal) * half(alpha), half(alpha)); // premultiplied
}
