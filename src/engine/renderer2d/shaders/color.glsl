// Colour encodings the renderer's shaders share — one statement of each.

// The exact sRGB transfer function, not a 2.2 gamma approximation: the linear toe below 0.0031308 is
// what keeps darks from crushing, and it is what the hardware path does, so the two agree.
vec3 linearToSrgb(vec3 linear) {
  vec3 cutoff = step(vec3(0.0031308), linear);
  vec3 low = linear * 12.92;
  vec3 high = 1.055 * pow(max(linear, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055;
  return mix(low, high, cutoff);
}
