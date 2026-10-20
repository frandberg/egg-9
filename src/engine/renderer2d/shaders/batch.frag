#version 450
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "color.glsl"
#include "sprite.glsl"

// One colour attachment: the screen layer's output, encoded when its format does not.
layout(location = 0) out vec4 frag_color;

void main() {
  frag_color = encoded(shadeSprite());
}
