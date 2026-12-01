//! A mesh drawn at its entity: a `mesh` asset — its submeshes, each in one of its materials — placed by
//! its entity's world placement (`Renderer3D.addMesh`).

const asset = @import("asset");

mesh: asset.MeshHandle,
/// Whether it shadows what is behind it from a directional light that casts shadows.
cast_shadows: bool = true,
