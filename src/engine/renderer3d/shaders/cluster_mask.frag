#version 450
// A cluster's masked material (`shading.glsl`), its debug coloring's part read per triangle, as
// `cluster.mesh` writes it.
#extension GL_ARB_shading_language_include : require
#extension GL_EXT_mesh_shader : require
#define CLUSTERS
#define ALPHA_MASK
#include "shading.glsl"
