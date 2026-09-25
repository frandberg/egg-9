#version 450

layout(location = 0) in vec2 v_texcoord;

layout(location = 0) out vec4 frag_color;

layout(binding = 0) uniform sampler u_sampler;
layout(binding = 1) uniform texture2D u_source;

// A straight copy. Blending is off on this pipeline, so the source's alpha is written through
// rather than composited against whatever the output was cleared to. Anything more — tonemapping,
// gamma, a colour grade — belongs here, which is the reason this pass exists as its own type.
void main() {
  frag_color = texture(sampler2D(u_source, u_sampler), v_texcoord);
}
