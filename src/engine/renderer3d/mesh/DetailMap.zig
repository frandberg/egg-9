//! Detail finer than a mesh's own textures, for seeing it up close: a color texture and a normal
//! texture repeated across its surface, each projected along the mesh's three axes and blended by which
//! way the surface faces, so no seam of the mesh's texture coordinates shows in it. A large scanned
//! ground stays sharp underfoot while its own textures give it its shapes and colors.
//!
//! **It adds only what is finer than the mesh's texels.** Each texture is taken against itself
//! averaged over one of the mesh's texels, or a pixel where that is larger (its mip level of that
//! size): the color as a ratio, the normal as its slope, so what the mesh's own textures already show
//! — a stone's color, its shape — is theirs alone, and once a pixel spans more than a texel of the
//! mesh's it adds nothing. A mesh whose texture is the detail's own mip level is so drawn as the
//! detail's whole texture would be; on a mesh of another material it shows the detail texture's fine
//! shapes, so it is chosen to look like the mesh's material up close. A mesh with no textures takes
//! each against its average. Both textures need their mip levels (`texture.MetaData`'s default): with
//! none, a texture is its own average everywhere and adds nothing.

const std = @import("std");
const asset = @import("asset");

const DetailMap = @This();

/// Its color, sRGB as a color is: what the surface's base color is multiplied by, divided by its
/// average. `null` for none.
color: ?asset.TextureHandle = null,
/// Tangent-space normals, linear, +z out of the surface and green up the image, as a mesh's own are.
/// `null` for none.
normal: ?asset.TextureHandle = null,
/// How far the textures run before they repeat, in the mesh's own units: a texture's real size, for
/// a photographed one — so a stretched entity stretches its detail with it.
size: f32 = 1,
/// How much of the detail is laid over the surface: 0 none, 1 all of it, held between them.
strength: f32 = 1,

/// What drawing this detail loads, appended to `handles`: its textures.
pub fn listAssets(self: DetailMap, allocator: std.mem.Allocator, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    if (self.color) |color| try handles.append(allocator, .{ .texture = color });
    if (self.normal) |normal| try handles.append(allocator, .{ .texture = normal });
}
