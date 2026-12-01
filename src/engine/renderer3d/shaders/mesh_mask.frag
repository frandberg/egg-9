#version 450
// A masked material: a fragment drawn only where its alpha reaches the cutoff (`shading.glsl`).
#extension GL_ARB_shading_language_include : require
#define ALPHA_MASK
#include "shading.glsl"
