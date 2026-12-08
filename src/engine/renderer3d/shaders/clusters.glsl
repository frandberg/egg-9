// A mesh's clusters as the 3D renderer draws them (`ClusterList.zig`, which asserts the layouts): the
// clusters of a mesh's buffer, each clustered submesh a pass draws as an instance, the work its cull
// is split into, and what the cull leaves for each pipeline to draw. Included by `mesh.glsl`, after the
// vertices and draws it names.

// One cluster: `asset.MeshLayout.Cluster`.
struct Cluster {
  // The sphere round its triangles: center and radius.
  vec4 bounds;
  // The spheres its own deviation and its parent's are measured over.
  vec4 sphere;
  vec4 parent_sphere;
  float deviation;
  float parent_deviation;
  // Its vertices, a run of the indices, and its triangles, a run of the cluster triangles.
  uint first_index;
  uint vertex_count;
  uint first_triangle;
  uint triangle_count;
};

layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer Clusters {
  Cluster clusters[];
};

// A mesh's indices, from where a cluster's `first_index` counts.
layout(buffer_reference, std430, buffer_reference_align = 4) readonly buffer ClusterIndices {
  uint indices[];
};

// A mesh's cluster triangles, from where a cluster's `first_triangle` counts: each three places among
// its cluster's vertices, a byte each from the lowest (`asset.MeshLayout.ClusterTriangle`).
layout(buffer_reference, std430, buffer_reference_align = 4) readonly buffer ClusterTriangles {
  uint triangles[];
};

// A clustered submesh drawn: `ClusterList.Instance`.
struct ClusterInstance {
  Vertices vertices;
  Clusters clusters;
  ClusterIndices indices;
  ClusterTriangles triangles;
  // Its record in the draws: its placement and its material.
  uint draw;
  // The pipeline it is drawn by, and where that pipeline's visible list starts.
  uint list;
  uint visible_offset;
  // Its run of the mesh's clusters.
  uint first_cluster;
  uint cluster_count;
  // Its placement's largest scale.
  float scale;
};

layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer ClusterInstances {
  ClusterInstance instances[];
};

// Each a clustered submesh and its first cluster of 64, one group of the cull each.
layout(buffer_reference, std430, buffer_reference_align = 8) readonly buffer ClusterChunks {
  uvec2 chunks[];
};

// Each a clustered submesh and a cluster of its mesh to draw.
layout(buffer_reference, std430, buffer_reference_align = 8) buffer VisibleClusters {
  uvec2 entries[];
};

// Each pipeline's indirect draw: its vertex count, instance count, first vertex and first instance.
layout(buffer_reference, std430, buffer_reference_align = 16) buffer ClusterArgs {
  uint words[];
};

// Counters a cull adds into, by address.
layout(buffer_reference, std430, buffer_reference_align = 4) buffer ClusterCounts {
  uint counts[];
};

// What a pass's cull tests by: `ClusterList.CullFrame`.
struct CullFrame {
  // The view's six sides, each toward the inside (`culling.findPlanes`).
  vec4 planes[6];
  // The camera's eye, and what a unit spans at distance d: pixels_per_unit / (w_per_depth d +
  // w_constant) (`Detail`).
  vec4 eye_pixels_per_unit;
  float w_per_depth;
  float w_constant;
  // The most a cluster drawn may stray, in pixels.
  float max_pixels;
  // Non-zero when the cull counts what it keeps into `counted`.
  uint counting;
  ClusterChunks chunks;
  ClusterInstances instances;
  Draws draws;
  VisibleClusters visible;
  ClusterArgs args;
  // Two counters (`Gpu.Counters`): the clusters kept, and their triangles.
  ClusterCounts counted;
};

layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer CullFrames {
  CullFrame frame;
};

// The cluster triangles a pipeline draws an instance as: a cluster's most.
const uint cluster_max_triangles = 128u;
