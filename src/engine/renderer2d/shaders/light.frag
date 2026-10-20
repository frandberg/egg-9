#version 450
// A light's contribution, added to the light image: full at its centre, falling to nothing at its
// radius as `(1 - d / radius) ^ falloff`.

layout(location = 0) in vec2 v_local;
layout(location = 1) in flat vec3 v_color;
layout(location = 2) in flat float v_falloff;

layout(location = 0) out vec4 frag_color;

void main() {
  float reach = max(1.0 - length(v_local), 0.0);
  frag_color = vec4(v_color * pow(reach, v_falloff), 1.0);
}
