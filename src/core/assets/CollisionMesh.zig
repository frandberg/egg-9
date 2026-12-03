//! A loaded collision mesh, as `Assets.collisionMesh` hands it back: its triangles in memory, read in
//! place from the buffer the baker wrote — corners, triangles, which of their edges are real, and the tree
//! of boxes over them — and its layout. What a static body collides as.

const asset = @import("asset");

/// The buffer's parts, as `asset.CollisionMeshLayout.split` reads them: checked when loaded, so a search
/// through the tree stays inside them.
parts: asset.CollisionMeshLayout.Parts,
layout: *const asset.CollisionMeshLayout,
