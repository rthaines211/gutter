#version 460 core
// Page curl: the sheet wraps round a cylinder whose axis is the fold line.
// Works in a frame where the fold starts at the right edge (uDir = +1);
// uDir = -1 mirrors x, so a left-edge fold is the mirror image, tilt included.
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform vec2 uFold;
uniform float uAngle;
uniform float uRadius;
uniform float uDir;
uniform vec3 uPaper;
uniform sampler2D uSheet;

out vec4 fragColor;

const float PI = 3.14159265;

bool inSheet(vec2 p) {
  return p.x >= 0.0 && p.y >= 0.0 && p.x <= uSize.x && p.y <= uSize.y;
}

// Sheet point in the working frame back to a texture sample.
vec4 sheetAt(vec2 p) {
  if (uDir < 0.0) p.x = uSize.x - p.x;
  vec2 uv = p / uSize;
  // Before Flutter 3.47 a snapshot is stored bottom-up on OpenGL ES (Android
  // devices without good Vulkan), so the page would turn upside down.
#if defined(IMPELLER_TARGET_OPENGLES) && !defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)
  uv.y = 1.0 - uv.y;
#endif
  return texture(uSheet, uv);
}

vec4 back(vec2 p, float shade) {
  vec4 c = sheetAt(p);
  return vec4(mix(c.rgb, uPaper, 0.7) * shade, 1.0);
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 f = uFold;
  if (uDir < 0.0) {
    p.x = uSize.x - p.x;
    f.x = uSize.x - f.x;
  }
  vec2 n = vec2(cos(uAngle), sin(uAngle)); // toward the lifted edge
  float d = dot(p - f, n);
  vec2 base = p - n * d; // foot of p on the fold line
  float r = max(uRadius, 0.001);

  if (d < 0.0) {
    // Flat back of the sheet lying over the page, past the half turn.
    vec2 src = base + n * (PI * r - d);
    if (inSheet(src)) {
      fragColor = back(src, 0.85 + 0.15 * clamp(-d / r, 0.0, 1.0));
      return;
    }
    fragColor = sheetAt(p); // flat, not yet folded
    return;
  }

  if (d <= r) {
    float a = asin(d / r);
    vec2 upper = base + n * (r * (PI - a)); // back side, on top
    if (inSheet(upper)) {
      // 0.85 at the crest (d = 0), matching the flat back beside it.
      fragColor = back(upper, 0.85 - 0.15 * (d / r));
      return;
    }
    vec2 lower = base + n * (r * a); // front side, bending away
    if (inSheet(lower)) {
      vec4 c = sheetAt(lower);
      fragColor = vec4(c.rgb * (1.0 - 0.45 * d / r), c.a);
      return;
    }
  }

  // Lifted away: the page underneath shows, with a soft cast shadow.
  float s = 0.35 * (1.0 - clamp((d - r) / r, 0.0, 1.0));
  fragColor = vec4(0.0, 0.0, 0.0, s);
}
