// Colour encodings the renderer's shaders share — one statement of each.

// The exact sRGB transfer function, not a 2.2 gamma approximation: the linear toe below 0.0031308 is
// what keeps darks from crushing, and it is what the hardware path does, so the two agree.
vec3 linearToSrgb(vec3 linear) {
  vec3 cutoff = step(vec3(0.0031308), linear);
  vec3 low = linear * 12.92;
  vec3 high = 1.055 * pow(max(linear, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055;
  return mix(low, high, cutoff);
}

// The scene's colour as lit: multiplied by the light image, except where the unlit mask says an unlit
// quad is on top. The one statement of it, for the post pass and bloom alike.
vec3 lit(vec3 color, vec3 light, float unlit) {
  return color * mix(light, vec3(1.0), unlit);
}

// Tonemaps: scene-referred colour, any brightness, to 0..1. The numbers are `Environment.Tonemap`'s.
const uint tonemap_none = 0u;
const uint tonemap_reinhard = 1u;
const uint tonemap_aces = 2u;

vec3 tonemapped(vec3 color, uint tonemap) {
  if (tonemap == tonemap_reinhard) return color / (1.0 + color);
  if (tonemap == tonemap_aces) {
    // Narkowicz's fit of the ACES filmic curve.
    return clamp((color * (2.51 * color + 0.03)) / (color * (2.43 * color + 0.59) + 0.14), 0.0, 1.0);
  }
  return color;
}
