//! The sprite pass: the quads and triangles of one frame, culled to the camera, sorted farthest first
//! in one order and drawn a draw call per run of one kind. Private to the renderer, which runs two —
//! the world's and the screen layer's; its `Quad` is `Renderer2D.Quad`, its `Triangle`
//! `Renderer2D.Triangle`.
//!
//! Immediate: `draw`, `drawPlaced`, `drawTriangle` and `drawPlacedTriangle` append to this frame's
//! columns and `render` consumes and clears them (`src/engine/CLAUDE.md`, the sprite pass). What the
//! renderer keeps from frame to frame — its drawables — it hands over again each frame as `Placed`
//! quads, their matrices already made, and triangles placed.
const std = @import("std");
const shader_code = @import("../render_parts/shader_code.zig");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const CommandBuffer = rendering.CommandBuffer;
const culling = @import("../render_parts/culling.zig");
const RecordBuffer = @import("../render_parts/record_buffer.zig").RecordBuffer;
const PipelineCache = @import("../render_parts/pipeline_cache.zig").PipelineCache;

const SpritePass = @This();

/// Where a frame's quads and triangles are drawn: a color attachment and perhaps a depth one, one
/// size — the scene images for the world, the output itself for the screen layer.
pub const Target = struct {
    color: rendering.RenderTarget,
    color_format: Gpu.Format.Color,
    depth: ?rendering.RenderTarget = null,
    depth_format: ?Gpu.Format.Depth = null,
    /// What the light is shaded by, which only the scene has. See `Lit`.
    lit: ?Lit = null,
    /// The silhouette images' slot ranks, written beside the color, and the slots' records that tone
    /// them — for a pass drawing a rig's groups flat (`SilhouettePass`). Never with `lit`.
    ranked: ?Ranked = null,
    /// The frame's silhouette images, sampled by its groups' composites (`QuadData.silhouette`): `null`
    /// for a frame drawing none.
    silhouettes: ?Silhouettes = null,
    size: math.Size2Du,
    /// The shader encodes sRGB: the color is display-referred and its format does not encode on
    /// write. Blending then happens on encoded values, the usual cost of such an output. `false` for
    /// the linear scene, and for an sRGB output, which encodes itself.
    encode_srgb: bool = false,
};

/// The scene's attachments beside its color, written under the same alpha blend so they follow
/// coverage as the color does — the top surface wins, a translucent edge mixes.
pub const Lit = struct {
    /// The unlit mask (`mask_format`): where an unlit quad is on top, which the post pass leaves out
    /// of the light.
    mask: rendering.RenderTarget,
    /// The normal buffer (`normals_format`): each pixel's surface normal in the world, `rg` its x and
    /// y as `0..1` for `-1..1`, `b` how much of it is a normal-mapped quad's (1) rather than a flat
    /// one's (0) — what the light pass shades by (`LightPass`).
    normals: rendering.RenderTarget,
};

/// What a pass drawing a rig's groups flat writes beside the color, and what it reads.
pub const Ranked = struct {
    /// Which slot of its group is topmost at each pixel, covering any of it (`ranks_format`): what a
    /// group's composite keeps a pixel by.
    ranks: rendering.RenderTarget,
    /// Which slot of its group is topmost covering at least half of each pixel (`ranks_format`): what the
    /// pixel shows, which the group's effects are decided by.
    shown: rendering.RenderTarget,
    /// The slots' records (`SilhouettePass`), each draw's named by its `QuadData.member`: what it is
    /// toned by. A dynamic storage buffer, its frame slot's address resolved on the pass's own recorder.
    members: Gpu.Buffer.Handle,
};

/// The images a frame's rig groups are composited from (`SilhouettePass`): each pixel's color, its
/// effects applied, and which slot of its group it is.
pub const Silhouettes = struct {
    color: Gpu.OffscreenTarget.Handle,
    ranks: Gpu.OffscreenTarget.Handle,
};

/// What a pipeline is built for: its attachments' formats, and the kind of shape it draws. One pipeline
/// per set the pass has drawn, made the first time.
const Formats = struct {
    /// Quads (`batch.vert`) or triangles (`batch_triangle.vert`), through the same fragment shaders.
    kind: Kind,
    color: Gpu.Format.Color,
    depth: ?Gpu.Format.Depth,
    outputs: Outputs,
};

/// What a pipeline writes beside the color, and the fragment shader that writes it.
const Outputs = enum {
    /// The color alone (`batch.frag`).
    color,
    /// The mask and the normal buffer (`Lit`, `batch_lit.frag`).
    lit,
    /// Each pixel's slot rank (`Target.ranked`, `batch_ranked.frag`).
    ranked,
};

/// The unlit mask's format: one channel, 0 lit and 1 unlit, blended as coverage.
pub const mask_format: Gpu.Format.Color = .r8_unorm;
/// The normal buffer's format: eight bits a channel is ample for a direction a light is shaded by.
pub const normals_format: Gpu.Format.Color = .r8g8b8a8_unorm;
/// The silhouette images' ranks' format: a slot's rank in its group over 255, exact in eight bits, 0
/// where no slot of a group is.
pub const ranks_format: Gpu.Format.Color = .r8_unorm;
/// What the normal buffer is cleared to: no normal at all, weight 0 — what a flat quad writes too.
const flat_normal: [4]f32 = .{ 0.5, 0.5, 0, 0 };

pub const Desc = struct {
    /// The quad buffer's starting capacity, in quads; `render` doubles it when a frame needs more.
    ///
    /// A quad costs 80 B (`@sizeOf(GpuQuad)`), and the buffer is one allocation per frame slot
    /// (`GpuConfig.max_frames_in_flight`): 1024 quads is 240 KB at the default depth of 3, 100k
    /// quads 24 MB.
    max_quads: u32,
    /// The triangle buffer's starting capacity, in triangles; `render` doubles it when a frame needs
    /// more. A triangle costs 96 B (`@sizeOf(GpuTriangle)`), one allocation per frame slot as well.
    max_triangles: u32,
    /// What the color attachment is cleared to, or `null` to keep what an earlier pass drew there —
    /// a background, say. Depth is always cleared: this is the pass that uses it.
    clear_color: ?rendering.RenderPass.ColorClearValue,
};

allocator: std.mem.Allocator,
gpu: Gpu.Context,
/// `Desc.clear_color`: what the scene's color is cleared to, or `null` to load it.
clear_color: ?rendering.RenderPass.ColorClearValue,

/// One `GpuQuad` per drawn quad, rewritten every frame and read by `batch.vert` through its address.
/// Its capacity is raised when a frame needs more, never lowered.
quads: RecordBuffer(GpuQuad),
/// One `GpuTriangle` per drawn triangle, rewritten every frame and read by `batch_triangle.vert`
/// through its address, grown as the quads' is.
triangles: RecordBuffer(GpuTriangle),

pipeline_layout: Gpu.PipelineLayout.Handle,
/// By the formats drawn to and the kind drawn, built on first use.
pipelines: PipelineCache(Formats) = .{},

/// One sampler per filter, both clamped: under linear filtering, repeat would wrap a sprite's edge
/// into its opposite one. Both global indices ride in the push constants, and a bit of each quad's
/// record picks one (`Quad.filter`).
linear_sampler: Gpu.Sampler.Handle,
nearest_sampler: Gpu.Sampler.Handle,

/// This frame's recorded draws, cleared by every `render`. Held here only to keep its capacity
/// across frames, as `order` is.
draws: std.MultiArrayList(Draw) = .empty,
/// Indices into `draws` that survived culling, farthest first. Rebuilt by every `render`; not a
/// column of `draws`, since it is a filtered subset with a length of its own.
order: std.ArrayList(u32) = .empty,

/// One quad to draw this frame: a sprite, a tile, a glyph, a line or a solid rectangle. Passed by
/// value and copied, so the caller keeps nothing of the renderer's once the call returns.
///
/// The quad is the unit square, `-0.5..0.5` on each axis, placed by `transform` in world units (y
/// up) — or, on the screen layer, in the output's pixels. Its depth is `transform.position.z`.
pub const Quad = struct {
    /// Places the unit square: its translation is the quad's center and its depth, its scale the
    /// quad's size, its rotation in radians counterclockwise. A negative scale mirrors the quad.
    transform: math.Transform2D,
    /// The texture to sample, or `null` for a quad of solid `tint` — what a debug line or a fade is
    /// (`Renderer2D.Lines`). Never defaulted: a forgotten texture is a compile error, not a white
    /// square. A texture, never an offscreen target.
    texture: ?Gpu.Texture.Handle,
    /// Which part of the texture to draw, normalized `0..1` with the origin at the texture's
    /// top-left; `null` draws all of it. Whatever knows the texture's pixels — an atlas — converts.
    source: ?math.Rectf = null,
    /// The source rect holds this sprite turned 90° **clockwise**, as atlas packers do to fit
    /// sprites together more tightly. Set it and the texcoords are turned back; `source` must then
    /// be the rect the pixels actually occupy, which is the sprite's rect transposed.
    /// `core.Assets.Atlas.Sprite` reports both, so an atlas sprite passes them straight through.
    source_rotated: bool = false,
    /// Multiplied with the sampled texel, in linear color. White leaves the texture as it is; alpha
    /// scales the whole quad's opacity.
    tint: math.Color = .white,
    /// How the texture is sampled: `.nearest` keeps pixel art's texels hard-edged squares when
    /// magnified. The art's choice — an atlas's or a texture's `filter` metadata, which
    /// `sprite.resolve` and `tilemap.buildQuads` copy here — so one frame draws art of both kinds.
    filter: Gpu.Sampler.Filter = .linear,
    /// Which of two quads at the same depth is on top: the lower draws first, so the higher covers
    /// it. Depth always decides first; this breaks its ties, and the order quads were handed to
    /// `draw` breaks what is left. A tilemap's tiles are `tilemap.backdrop_sort_order` (−1), so a map
    /// is the backdrop to what stands at its depth. A handful of bands, never a second depth.
    sort_order: i16 = 0,
    /// Out of the light: drawn at its own color in a lit scene, as a glow or a lamp is, the ambient
    /// and the lights passing it by. It covers what is beneath it as its color does, so a lit quad
    /// in front is lit again.
    unlit: bool = false,
    /// What covers the quad: its texel's color (`.texture`), how far each point is from an edge
    /// (`.distance_field`, a font's glyph), the ellipse inscribed in it (`.ellipse`, a circle on a
    /// square quad), or a tapering box with rounded corners (`.rounded`, a capsule). A solid quad
    /// samples nothing, so a distance field is meaningless on one; a rounded quad is solid.
    coverage: Coverage = .texture,
    /// The texture's normal map, sampled where the texture is — an atlas's normal page
    /// (`Assets.Atlas.normal_page`), which `sprite.resolve` copies here — or `null` for a quad lit
    /// flat. Its texels are normals in the texture's own frame, x right and y up in the image; the
    /// pass turns them into the world with the quad — turned, flipped and, for a `source_rotated`
    /// sprite, turned back with its texcoords. A non-uniform scale is not applied to them.
    normal_map: ?Gpu.Texture.Handle = null,
    /// Only what falls inside this rectangle of the target is drawn, in its pixels from its top-left —
    /// a scroll area's edges; `null` draws everywhere. It may reach past the target, which cuts it
    /// there. Quads in a row of the draw order with one clip are drawn together, so a clip costs a
    /// draw where it changes.
    clip: ?math.Recti = null,

    pub const Coverage = union(enum) {
        /// The texel is a color, multiplied by `tint`.
        texture,
        /// The texel's red is a distance, 0.5 on an edge and more inside — a font's page
        /// (`asset.FontLayout`). The quad is `tint` where the distance is past the edge, the edge
        /// spread over one screen pixel, so it stays crisp at any size; drawn smaller than its
        /// texels, each pixel is covered by how much of it is inside. Sample it `.linear`: the edge is
        /// found between texels.
        distance_field: DistanceField,
        /// The quad cut to the ellipse inscribed in it — a circle when the quad is square — the edge
        /// spread over one screen pixel at any size. Its color is the texel's times `tint`, or `tint`
        /// for a solid quad — which is drawn a pixel larger than its quad, so the ellipse's edge is
        /// spread whole where it meets the quad's.
        ellipse: Ellipse,
        /// The quad cut to a box along its x axis, tapering from its left edge to its right, its corners
        /// rounded — a capsule, a rounded rectangle — the edge spread over one screen pixel at any size
        /// and turn, stretched as the quad is, the quad drawn a pixel larger so the box's edge is spread
        /// whole along the quad's. A solid quad's alone, `tint`: a texture with it is a caller's fault,
        /// asserted, since its box takes the words a texture's source rect would.
        rounded: Rounded,
    };

    pub const DistanceField = struct {
        /// How many texels the distance takes to run from 0 to 1 — `asset.FontLayout.distance_range`.
        /// With the draw's scale it says how far the distance moves across one screen pixel.
        range: f32,
    };

    pub const Ellipse = struct {
        /// How much of the ellipse is left out at its center, as a fraction of its size: 0 fills it, and
        /// above 0 it is a ring, its inner edge the same ellipse shrunk by this much — a circle's
        /// `1 - width / radius` for a stroke `width` wide.
        hole: f32 = 0,
        /// Its height at the quad's right edge over its height at its left, above 0: 1 is the ellipse,
        /// any other an egg — its height at each point along x the ellipse's share of the height a
        /// straight line between the two ends has there, the taller end the quad's height.
        taper: f32 = 1,
    };

    /// A box along the quad's x axis, filling its width, centered on its x axis and tapering in a
    /// straight line from its height at the left edge to its height at the right — a limb's shape —
    /// with its corners rounded. Measured in the quad's heights, as its transform sizes it before any
    /// turn, so a quad stretched further stretches it as it stretches a texture.
    pub const Rounded = struct {
        /// The quad's width over its height, as its transform sizes it: how many heights long the box is.
        /// Above 0.
        aspect: f32,
        /// Half the box's height at the quad's left edge and at its right, in the quad's heights: each
        /// above 0 and at most 0.5, the taller end 0.5 for a box as tall as the quad.
        half_heights: [2]f32,
        /// How round its corners are, from 0 (square) to 1: each end's corners a radius of this much of
        /// the largest that end takes — the circle touching the end and both sides, half the end's height
        /// when it does not taper — both ends' made smaller alike where the length cannot hold them.
        roundness: f32 = 1,

        /// Each end's corners' radius, left then right, in the quad's heights (`roundness`). `aspect`
        /// must be above 0.
        pub fn computeRadii(self: Rounded) [2]f32 {
            std.debug.assert(self.aspect > 0);
            const along = self.measureAlong();
            const half_heights = self.half_heights;
            // The largest each end takes: the circle on the axis touching the end and both sides,
            // `h · along.x / (1 ∓ slope)`, written `h · (1 ± slope) / along.x` so a side near upright
            // divides by nothing that rounds to 0.
            var radii: [2]f32 = .{
                self.roundness * half_heights[0] * (1 + along[1]) / along[0],
                self.roundness * half_heights[1] * (1 - along[1]) / along[0],
            };
            // No larger than the box: a corner whose sides are nearly in line is rounded to no effect
            // past that, and an arc far larger than the box would be measured by cancellation.
            const largest = self.aspect + half_heights[0] + half_heights[1];
            for (&radii) |*radius| radius.* = @min(radius.*, largest);
            // Each corner's arc meets the side as far from its end as `radius · (1 ∓ slope) / along.x`:
            // together no more than the side.
            const needed = radii[0] * (1 - along[1]) + radii[1] * (1 + along[1]);
            if (needed > self.aspect) {
                for (&radii) |*radius| radius.* *= self.aspect / needed;
            }
            return radii;
        }

        /// How far `point`, in the quad's own square (`-0.5..0.5` on each axis), or past it, is from the
        /// box's edge, in the quad's heights: negative inside, 0 on the edge. The nearest of the edge's
        /// pieces — each end's straight, each corner's arc, the side between — on the side of the
        /// edge it is on. `sprite.glsl`'s `measureRounded` is the same, on the GPU.
        pub fn measureDistance(self: Rounded, point: math.Vec2f) f32 {
            const Vector = math.Vector;
            const radii = self.computeRadii();
            const along_array = self.measureAlong();
            const along: math.Vec2f = .{ .x = along_array[0], .y = along_array[1] };
            // The side's inward normal.
            const inward: math.Vec2f = .{ .x = along.y, .y = -along.x };
            // Folded onto the top half: the bottom half's pieces are no nearer to it.
            const at: math.Vec2f = .{ .x = point.x * self.aspect, .y = @abs(point.y) };
            const left = -0.5 * self.aspect;
            const right = 0.5 * self.aspect;
            const left_center: math.Vec2f = .{ .x = left + radii[0], .y = self.half_heights[0] - radii[0] * (1 - along.y) / along.x };
            const right_center: math.Vec2f = .{ .x = right - radii[1], .y = self.half_heights[1] - radii[1] * (1 + along.y) / along.x };
            // Where each arc meets the side.
            const left_touch = Vector.sub(left_center, Vector.mulScalar(inward, radii[0]));
            const right_touch = Vector.sub(right_center, Vector.mulScalar(inward, radii[1]));
            var nearest = @min(
                measureToSegment(at, .{ .x = left, .y = 0 }, .{ .x = left, .y = left_center.y }),
                measureToSegment(at, .{ .x = right, .y = 0 }, .{ .x = right, .y = right_center.y }),
            );
            nearest = @min(nearest, measureToSegment(at, left_touch, right_touch));
            // An arc spans the directions from its center between its end's outward normal and the
            // side's; a point outside that cone is nearer one of its ends, which the straights hold.
            const from_left = Vector.sub(at, left_center);
            const in_left_cone = from_left.y >= 0 and Vector.dot(from_left, along) <= 0;
            const from_right = Vector.sub(at, right_center);
            const in_right_cone = from_right.y >= 0 and Vector.dot(from_right, along) >= 0;
            if (in_left_cone) nearest = @min(nearest, @abs(Vector.length(from_left) - radii[0]));
            if (in_right_cone) nearest = @min(nearest, @abs(Vector.length(from_right) - radii[1]));
            // Inside the tapering box, and in neither corner's pocket between its arc and its corner.
            const in_box = at.x >= left and at.x <= right and Vector.dot(Vector.sub(at, .{ .x = left, .y = self.half_heights[0] }), inward) >= 0;
            const in_pocket = (in_left_cone and Vector.length(from_left) > radii[0]) or (in_right_cone and Vector.length(from_right) > radii[1]);
            return if (in_box and !in_pocket) -nearest else nearest;
        }

        fn measureToSegment(point: math.Vec2f, start: math.Vec2f, end: math.Vec2f) f32 {
            const Vector = math.Vector;
            const span = Vector.sub(end, start);
            const length_squared = Vector.dot(span, span);
            const share = if (length_squared > 0) std.math.clamp(Vector.dot(Vector.sub(point, start), span) / length_squared, 0, 1) else 0;
            return Vector.length(Vector.sub(point, Vector.add(start, Vector.mulScalar(span, share))));
        }

        /// The direction of the top side from left to right, unit length.
        fn measureAlong(self: Rounded) [2]f32 {
            const rise = self.half_heights[1] - self.half_heights[0];
            const length = @sqrt(self.aspect * self.aspect + rise * rise);
            return .{ self.aspect / length, rise / length };
        }
    };
};

/// One triangle to draw this frame: a piece of a mesh whose texture coordinates are no rectangle — a
/// rig's part bent by its bones — placed corner by corner. Passed by value and copied, so the caller
/// keeps nothing of the renderer's once the call returns.
///
/// Drawn in the one order quads are: farthest first by `depth`, then by `sort_order`, then in the order
/// it was recorded among quads and triangles alike; textured, tinted, filtered and lit as a quad is.
pub const Triangle = struct {
    /// Its corners in world units, y up — or on the screen layer, the output's pixels. Either winding:
    /// 2D draws both sides.
    corners: [3]math.Vec2f,
    /// Every corner's depth: where the sort puts it, as a quad's `transform.position.z`.
    depth: f32,
    /// The texture to sample, or `null` for a triangle of solid `tint`. Never defaulted, as a quad's
    /// is not. A texture, never an offscreen target.
    texture: ?Gpu.Texture.Handle,
    /// Where each corner samples the texture, in `corners`' order: normalized `0..1` from the
    /// texture's top-left. Unread for a solid triangle.
    texcoords: [3]math.Vec2f,
    /// `Quad.tint`.
    tint: math.Color = .white,
    /// `Quad.filter`.
    filter: Gpu.Sampler.Filter = .linear,
    /// `Quad.sort_order`.
    sort_order: i16 = 0,
    /// `Quad.unlit`.
    unlit: bool = false,
    /// The texture's normal map, sampled where the texture is, or `null` for a triangle lit flat. Its
    /// texels are normals in the image's frame, x right and y up as the page stores it; the pass
    /// turns them into the world by how the triangle lays the image out — turned and flipped with it.
    /// A non-uniform stretch is not applied to them.
    normal_map: ?Gpu.Texture.Handle = null,
    /// `Quad.clip`.
    clip: ?math.Recti = null,

    /// Whether the triangle covers `point`, in the space its corners are in: inside it or on its edge,
    /// whichever way it winds. Its texels are not read. A triangle of no area covers nothing.
    pub fn contains(self: Triangle, point: math.Vec2f) bool {
        const Vector = math.Vector;
        const a = self.corners[0];
        const b = self.corners[1];
        const c = self.corners[2];
        const area = Vector.cross(Vector.sub(b, a), Vector.sub(c, a));
        if (area == 0) return false;
        // Each edge's side of the point, signed by the winding so either way round reads alike.
        const sign: f32 = if (area > 0) 1 else -1;
        return sign * Vector.cross(Vector.sub(b, a), Vector.sub(point, a)) >= 0 and
            sign * Vector.cross(Vector.sub(c, b), Vector.sub(point, b)) >= 0 and
            sign * Vector.cross(Vector.sub(a, c), Vector.sub(point, c)) >= 0;
    }
};

/// What the sort reads, and nothing else: farthest first, then lowest `sort_order`, then what the
/// renderer keeps before what was drawn for this frame alone.
const SortKey = struct {
    depth: f32,
    sort_order: i16,
    /// Recorded with `draw` for this frame alone, rather than kept by the renderer (`drawPlaced`): at
    /// one depth and order, drawn over what is kept, as an overlay is.
    immediate: bool,
};

/// One recorded quad or triangle, stored column-wise, the columns split by who reads them
/// (`src/engine/CLAUDE.md`, the sprite pass).
const Draw = struct {
    sort_key: SortKey,
    /// Resolved to a table index by `render`, so `draw` makes no device call.
    texture: ?Gpu.Texture.Handle,
    normal_map: ?Gpu.Texture.Handle,
    /// Read once per draw, where the draws are split into runs of one kind and clip.
    clip: ?math.Recti,
    shape: Shape,
};

/// What the cull and the record's packing read of a draw: a quad's placement and look, or a triangle's.
const Shape = union(Kind) {
    quad: QuadData,
    triangle: TriangleData,
};

/// Which kind of shape a draw is, and so which record, buffer and pipeline it is drawn through.
const Kind = enum { quad, triangle };

/// Everything `packTriangle` reads of a triangle, as `QuadData` is a quad's.
const TriangleData = struct {
    corners: [3]math.Vec2f,
    depth: f32,
    texcoords: [3]math.Vec2f,
    tint: math.Color,
    filter: Gpu.Sampler.Filter,
    unlit: bool,
    /// `QuadData.rank`.
    rank: u8 = 0,
    /// `QuadData.member`.
    member: u32 = 0,
};

/// Everything `packQuad` reads, and nothing the sort or the batcher does. Kept together so the quad
/// write is one access into one column rather than three.
pub const QuadData = struct {
    /// Where the unit square goes: its transform as a matrix, as the shader reads it.
    affine: Affine,
    source: ?math.Rectf,
    source_rotated: bool,
    tint: math.Color,
    filter: Gpu.Sampler.Filter = .linear,
    coverage: Quad.Coverage = .texture,
    unlit: bool = false,
    /// A rig group's composite (`SilhouettePass`): the quad samples the frame's silhouette images
    /// (`Target.silhouettes`) in place of a texture, its `source` in their pixels, and keeps only the
    /// pixels whose slot rank is in this window — `0` to `0` the outline outside the silhouette. Drawn
    /// with no texture, unlit and flat.
    silhouette: ?RankWindow = null,
    /// A draw into the silhouette images (`Target.ranked`): its slot's rank in its group's draw order,
    /// from 1, written for each pixel it covers. 0 elsewhere, unread.
    rank: u8 = 0,
    /// A draw into the silhouette images: its slot's record among the frame's (`Ranked.members`), which
    /// its color is toned by, below `1 << 24`. 0 elsewhere, unread.
    member: u32 = 0,
};

/// The ranks a group's composite keeps, `first` to `last` inclusive (`QuadData.silhouette`).
pub const RankWindow = struct {
    first: u8,
    last: u8,
};

/// A quad's placement as the shader reads it: where the unit square's x and y axes go — its 2D
/// linear part, turn, scale and mirror together — and its center, `z` its depth. What
/// `Transform2D.mat4` makes, kept to the seven numbers a 2D quad needs, so a quad kept from frame to
/// frame is composed once when it moves and copied each frame after.
pub const Affine = struct {
    /// `(x_axis.x, x_axis.y, y_axis.x, y_axis.y)`: columns 0 and 1 of the matrix, xy only.
    axes: [4]f32,
    origin: [3]f32,

    pub const identity: Affine = .{ .axes = .{ 1, 0, 0, 1 }, .origin = .{ 0, 0, 0 } };

    /// `matrix`'s 2D part: the xy of its first two columns, and its translation. What it does to z
    /// beyond moving it is left out, as a 2D quad has nothing there.
    pub fn fromMat4(matrix: math.Mat4f) Affine {
        return .{
            .axes = .{ matrix[0][0], matrix[0][1], matrix[1][0], matrix[1][1] },
            .origin = .{ matrix[3][0], matrix[3][1], matrix[3][2] },
        };
    }

    /// `transform`'s matrix (`Transform2D.mat4`), its 2D part.
    pub fn fromTransform(transform: math.Transform2D) Affine {
        return fromMat4(transform.mat4());
    }

    /// `local` placed by `self`: a point of `local`'s space taken through `local`, then `self` — a
    /// glyph's quad in its text's frame, placed where the text is. Depths add.
    pub fn compose(self: Affine, local: Affine) Affine {
        const a = self.axes;
        const b = local.axes;
        const o = local.origin;
        return .{
            .axes = .{ a[0] * b[0] + a[2] * b[1], a[1] * b[0] + a[3] * b[1], a[0] * b[2] + a[2] * b[3], a[1] * b[2] + a[3] * b[3] },
            .origin = .{ a[0] * o[0] + a[2] * o[1] + self.origin[0], a[1] * o[0] + a[3] * o[1] + self.origin[1], self.origin[2] + o[2] },
        };
    }

    /// `point` taken through `self`'s 2D part: where a point of the local space lands, its depth left
    /// out.
    pub fn apply(self: Affine, point: math.Vec2f) math.Vec2f {
        const a = self.axes;
        return .{ .x = a[0] * point.x + a[2] * point.y + self.origin[0], .y = a[1] * point.x + a[3] * point.y + self.origin[1] };
    }

    /// The depth: where the sort puts it.
    pub fn depth(self: Affine) f32 {
        return self.origin[2];
    }

    /// How much it scales an area: its 2D part's determinant, negative for a mirror.
    pub fn determinant(self: Affine) f32 {
        const a = self.axes;
        return a[0] * a[3] - a[2] * a[1];
    }

    /// Its 2D part undone — `apply` of it takes back where `apply` of `self` put a point — its depth
    /// 0; `null` for one of no area.
    pub fn inverse(self: Affine) ?Affine {
        const a = self.axes;
        const scale = self.determinant();
        if (scale == 0 or !std.math.isFinite(scale)) return null;
        const undone = [4]f32{ a[3] / scale, -a[1] / scale, -a[2] / scale, a[0] / scale };
        const o = self.origin;
        return .{
            .axes = undone,
            .origin = .{ -(undone[0] * o[0] + undone[2] * o[1]), -(undone[1] * o[0] + undone[3] * o[1]), 0 },
        };
    }
};

/// A quad with its matrix made: what the renderer keeps of each of its drawables' quads, and hands to
/// `drawPlaced` each frame. `Placed.fromQuad` makes one of a `Quad`.
pub const Placed = struct {
    texture: ?Gpu.Texture.Handle,
    normal_map: ?Gpu.Texture.Handle = null,
    sort_order: i16 = 0,
    /// `Quad.clip`.
    clip: ?math.Recti = null,
    data: QuadData,

    pub fn fromQuad(quad: Quad) Placed {
        return .{
            .texture = quad.texture,
            .normal_map = quad.normal_map,
            .sort_order = quad.sort_order,
            .clip = quad.clip,
            .data = .{
                .affine = .fromTransform(quad.transform),
                .source = quad.source,
                .source_rotated = quad.source_rotated,
                .tint = quad.tint,
                .filter = quad.filter,
                .coverage = quad.coverage,
                .unlit = quad.unlit,
            },
        };
    }

    /// This quad, made in `placement`'s local space, placed by it (`Affine.compose`).
    pub fn placeBy(self: Placed, placement: Affine) Placed {
        var placed = self;
        placed.data.affine = placement.compose(self.data.affine);
        return placed;
    }

    /// Whether this quad covers `point`, in the space it is placed in: inside the unit square its
    /// affine places, or for a quad cut to its ellipse (`Quad.Coverage.ellipse`), inside the ellipse
    /// and outside its hole, and for a rounded one (`Quad.Coverage.rounded`), inside its box. Its texels are not read: a sprite covers its whole rectangle, transparent
    /// texels too. A quad of no area covers nothing.
    pub fn contains(self: Placed, point: math.Vec2f) bool {
        const axes = self.data.affine.axes;
        const origin = self.data.affine.origin;
        const determinant = axes[0] * axes[3] - axes[2] * axes[1];
        if (determinant == 0) return false;
        // `point` in the unit square's own coordinates: the affine's 2D part undone.
        const dx = point.x - origin[0];
        const dy = point.y - origin[1];
        const u = (axes[3] * dx - axes[2] * dy) / determinant;
        const v = (axes[0] * dy - axes[1] * dx) / determinant;
        return switch (self.data.coverage) {
            .ellipse => |ellipse| ellipse: {
                // The inscribed ellipse is the unit circle at twice the square's coordinates, its height
                // at each x shrunk by the taper's share there.
                const height = ((1 - (u + 0.5)) + ellipse.taper * (u + 0.5)) / @max(1, ellipse.taper);
                const across = v / height;
                const reach = 4 * (u * u + across * across);
                break :ellipse @abs(u) <= 0.5 and reach <= 1 and reach >= ellipse.hole * ellipse.hole;
            },
            .rounded => |rounded| @abs(u) <= 0.5 and rounded.measureDistance(.{ .x = u, .y = v }) <= 0,
            .texture, .distance_field => @abs(u) <= 0.5 and @abs(v) <= 0.5,
        };
    }
};

/// One quad as the vertex shader reads it — `Quad` in `batch.vert`, in std430 layout. One record per
/// quad; the shader makes its six vertices from `gl_VertexIndex`. The transform is its 2D linear part
/// and a translation: the rest of a 2D transform's matrix is constant.
const GpuQuad = extern struct {
    /// `Affine.axes`.
    axes: [4]f32,
    /// `Affine.origin`.
    origin: [3]f32,
    /// The table index in the low 24 bits (`index_mask`) and eight flags above it: `rounded_bit` for a
    /// quad cut to its rounded box (`Quad.Coverage.rounded`), `silhouette_bit` for
    /// a rig group's composite (`QuadData.silhouette`), whose index is its silhouette color image's,
    /// `ellipse_bit` for a quad cut to its ellipse (`Quad.Coverage.ellipse`), `unlit_bit` for a quad the light does not
    /// reach (`Quad.unlit`), `distance_bit` for a texel that is a distance
    /// (`Quad.Coverage.distance_field`), `nearest_bit` for a quad sampled nearest, `solid_bit` for one
    /// that samples nothing (index 0, unread), and `rotated_bit` for a source rect holding the sprite
    /// turned clockwise — the shaders' `quad_flags.glsl`, which a test reads. 24 bits of index is far
    /// beyond any device's table (a million entries is 20 bits).
    texture_and_flags: u32,
    /// `(u, v, width, height)` of the source rect, top-left origin; a rounded quad, which samples
    /// nothing, its `Rounded.aspect`, its two half heights and its left radius (`Rounded.computeRadii`).
    source: [4]f32,
    tint: [4]f32,
    /// The normal map's index in the global table, or `no_normal_map` for a quad lit flat. A word
    /// of its own, since the texture word has no bits to spare.
    normal_index: u32,
    /// A distance field's `Quad.DistanceField.range`, an ellipse's `Quad.Ellipse.taper`, a rounded
    /// quad's right radius, or 0 for any other quad, unread.
    field_range: f32,
    /// An ellipse's `Quad.Ellipse.hole`, or 0 for any other quad, unread.
    ellipse_hole: f32,
    /// A draw into the silhouette images, its `QuadData.rank` in the low byte and its `member` above it
    /// (`packRanked`); a silhouette composite, its rank image's
    /// index in the global table, its window's ranks in `field_range` and `ellipse_hole`; 0 otherwise,
    /// unread.
    extra: u32 = 0,

    const no_normal_map: u32 = std.math.maxInt(u32);
    const index_mask: u32 = (1 << 24) - 1;
    const rounded_bit: u32 = 1 << 24;
    const silhouette_bit: u32 = 1 << 25;
    const ellipse_bit: u32 = 1 << 26;
    const unlit_bit: u32 = 1 << 27;
    const distance_bit: u32 = 1 << 28;
    const nearest_bit: u32 = 1 << 29;
    const solid_bit: u32 = 1 << 30;
    const rotated_bit: u32 = 1 << 31;

    comptime {
        // std430 offsets of `Quad` in `batch.vert`: a field reordered on one side only draws garbage
        // with no error anywhere.
        std.debug.assert(@sizeOf(GpuQuad) == 80);
        std.debug.assert(@offsetOf(GpuQuad, "axes") == 0);
        std.debug.assert(@offsetOf(GpuQuad, "origin") == 16);
        std.debug.assert(@offsetOf(GpuQuad, "texture_and_flags") == 28);
        std.debug.assert(@offsetOf(GpuQuad, "source") == 32);
        std.debug.assert(@offsetOf(GpuQuad, "tint") == 48);
        std.debug.assert(@offsetOf(GpuQuad, "normal_index") == 64);
        std.debug.assert(@offsetOf(GpuQuad, "field_range") == 68);
        std.debug.assert(@offsetOf(GpuQuad, "ellipse_hole") == 72);
        std.debug.assert(@offsetOf(GpuQuad, "extra") == 76);
    }
};

/// One triangle as the vertex shader reads it — `Triangle` in `batch_triangle.vert`, in std430 layout.
/// One record per triangle; the shader makes its three vertices from `gl_VertexIndex`. Its texture word
/// is a quad's (`GpuQuad.texture_and_flags`), with only the unlit, nearest and solid flags ever set.
const GpuTriangle = extern struct {
    /// Each corner's x and y.
    corners: [3][2]f32,
    /// Every corner's z.
    depth: f32,
    texture_and_flags: u32,
    /// Each corner's texture coordinates, normalized from the texture's top-left.
    texcoords: [3][2]f32,
    /// `GpuQuad.normal_index`.
    normal_index: u32,
    /// A draw into the silhouette images, its rank and member as a quad's `extra` holds them
    /// (`packRanked`); 0 otherwise, unread.
    extra: u32 = 0,
    tint: [4]f32,
    /// Where the image's x and its up lie in the world, each unit length or zero — what a quad's
    /// normalized axes are to `batch.vert`, worked out from how the triangle lays its texture
    /// coordinates out (`imageAxes`).
    axes: [4]f32,

    comptime {
        // std430 offsets of `Triangle` in `batch_triangle.vert`, pinned as `GpuQuad`'s are.
        std.debug.assert(@sizeOf(GpuTriangle) == 96);
        std.debug.assert(@offsetOf(GpuTriangle, "corners") == 0);
        std.debug.assert(@offsetOf(GpuTriangle, "depth") == 24);
        std.debug.assert(@offsetOf(GpuTriangle, "texture_and_flags") == 28);
        std.debug.assert(@offsetOf(GpuTriangle, "texcoords") == 32);
        std.debug.assert(@offsetOf(GpuTriangle, "normal_index") == 56);
        std.debug.assert(@offsetOf(GpuTriangle, "extra") == 60);
        std.debug.assert(@offsetOf(GpuTriangle, "tint") == 64);
        std.debug.assert(@offsetOf(GpuTriangle, "axes") == 80);
    }
};

/// What `batch.vert` and `batch_triangle.vert` read as push constants: the camera, and where this
/// frame's records of the kind being drawn are.
const PushConstants = extern struct {
    /// `Mat4f` as plain arrays: an `extern struct` cannot hold `@Vector`s, whose in-memory layout
    /// the C ABI does not pin. Same bytes — column-major, four floats per column.
    view_projection: [4][4]f32,
    /// `CommandBuffer.gpuAddress` of this frame's slot of the quad buffer (`quads`) for a run of quads,
    /// of the triangle buffer (`triangles`) for a run of triangles.
    records: u64,
    /// The two samplers' global indices, read by the fragment stage (`sprite.glsl`) at these offsets;
    /// a flag per quad picks between them.
    linear_sampler: u32,
    nearest_sampler: u32,
    /// `Target.encode_srgb`, for the fragment stage.
    encode_srgb: u32,
    /// `Ranked.members`, for the fragment stage of a pass drawing the silhouette images; 0 otherwise.
    members: u64,
    /// `Target.size` in pixels, for the vertex stage: a solid quad cut to a shape is padded a pixel
    /// along its axes, so the outer half of its edge's spread is drawn where the shape meets its edge.
    target_size: [2]f32,

    comptime {
        std.debug.assert(@offsetOf(PushConstants, "linear_sampler") == 72);
        std.debug.assert(@offsetOf(PushConstants, "nearest_sampler") == 76);
        std.debug.assert(@offsetOf(PushConstants, "encode_srgb") == 80);
        std.debug.assert(@offsetOf(PushConstants, "members") == 88);
        std.debug.assert(@offsetOf(PushConstants, "target_size") == 96);
        std.debug.assert(@sizeOf(PushConstants) == 104);
    }
};

/// What `init` fails with: the device's errors, and a capacity of no quads or no triangles.
pub const InitError = Gpu.Context.Error || error{BatchCapacityZero};

pub fn init(
    allocator: std.mem.Allocator,
    gpu: Gpu.Context,
    desc: Desc,
) InitError!SpritePass {
    if (desc.max_quads == 0 or desc.max_triangles == 0) return error.BatchCapacityZero;

    const quads = try RecordBuffer(GpuQuad).init(gpu, desc.max_quads);
    errdefer quads.deinit(gpu);
    const triangles = try RecordBuffer(GpuTriangle).init(gpu, desc.max_triangles);
    errdefer triangles.deinit(gpu);

    const linear_sampler = try gpu.createSampler(.{ .min_filter = .linear, .mag_filter = .linear, .address_u = .clamp_to_edge, .address_v = .clamp_to_edge });
    errdefer gpu.destroySampler(linear_sampler);
    const nearest_sampler = try gpu.createSampler(.{ .min_filter = .nearest, .mag_filter = .nearest, .address_u = .clamp_to_edge, .address_v = .clamp_to_edge });
    errdefer gpu.destroySampler(nearest_sampler);

    const shader_constant_range = Gpu.ShaderConstants.Range{
        .offset = 0,
        .size = @sizeOf(PushConstants),
        .visibility = .{ .vertex = true, .fragment = true },
    };
    const pipeline_layout = try gpu.createPipelineLayout(.{
        .shader_constants = &.{shader_constant_range},
    });
    errdefer gpu.destroyPipelineLayout(pipeline_layout);

    return SpritePass{
        .allocator = allocator,
        .clear_color = desc.clear_color,
        .linear_sampler = linear_sampler,
        .nearest_sampler = nearest_sampler,
        .gpu = gpu,
        .quads = quads,
        .triangles = triangles,
        .pipeline_layout = pipeline_layout,
    };
}

pub fn deinit(self: *SpritePass) void {
    self.order.deinit(self.allocator);
    self.draws.deinit(self.allocator);
    self.pipelines.deinit(self.allocator, self.gpu);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.gpu.destroySampler(self.nearest_sampler);
    self.gpu.destroySampler(self.linear_sampler);
    self.triangles.deinit(self.gpu);
    self.quads.deinit(self.gpu);
}

/// Records a quad to be drawn by the next `render`, for that frame alone: a plain append, no device
/// call.
pub fn draw(self: *SpritePass, quad: Quad) std.mem.Allocator.Error!void {
    try self.append(.fromQuad(quad), true);
}

/// Records a quad the renderer keeps, its matrix already made, for the next `render`. At one depth and
/// order it draws under what `draw` records.
pub fn drawPlaced(self: *SpritePass, placed: Placed) std.mem.Allocator.Error!void {
    try self.append(placed, false);
}

/// Records a triangle to be drawn by the next `render`, for that frame alone: a plain append, no
/// device call.
pub fn drawTriangle(self: *SpritePass, triangle: Triangle) std.mem.Allocator.Error!void {
    try self.appendTriangle(triangle, true);
}

/// Records a triangle the renderer keeps, already placed, for the next `render`. At one depth and
/// order it draws under what `draw` and `drawTriangle` record.
pub fn drawPlacedTriangle(self: *SpritePass, triangle: Triangle) std.mem.Allocator.Error!void {
    try self.appendTriangle(triangle, false);
}

/// Records a rig group's slot for a pass drawing the silhouette images (`Target.ranked`): `placed`,
/// writing `rank` for each pixel it covers, toned by its slot's record `member` among the frame's.
pub fn drawRanked(self: *SpritePass, placed: Placed, rank: u8, member: u32) std.mem.Allocator.Error!void {
    var ranked = placed;
    ranked.data.rank = rank;
    ranked.data.member = member;
    try self.append(ranked, false);
}

/// `drawRanked` for a triangle.
pub fn drawRankedTriangle(self: *SpritePass, triangle: Triangle, rank: u8, member: u32) std.mem.Allocator.Error!void {
    try self.appendTriangle(triangle, false);
    const data = &self.draws.items(.shape)[self.draws.len - 1].triangle;
    data.rank = rank;
    data.member = member;
}

fn append(self: *SpritePass, placed: Placed, immediate: bool) !void {
    try self.draws.append(self.allocator, .{
        // The depth is the translation's z, not a separate key: `batch.vert` lands every vertex of
        // the quad on exactly that z, so the sort agrees with the depth test.
        .sort_key = .{ .depth = placed.data.affine.depth(), .sort_order = placed.sort_order, .immediate = immediate },
        .texture = placed.texture,
        .normal_map = placed.normal_map,
        .clip = placed.clip,
        .shape = .{ .quad = placed.data },
    });
}

fn appendTriangle(self: *SpritePass, triangle: Triangle, immediate: bool) !void {
    try self.draws.append(self.allocator, .{
        // `batch_triangle.vert` lands every corner on exactly `depth`, as `batch.vert` does a quad's.
        .sort_key = .{ .depth = triangle.depth, .sort_order = triangle.sort_order, .immediate = immediate },
        .texture = triangle.texture,
        .normal_map = triangle.normal_map,
        .clip = triangle.clip,
        .shape = .{ .triangle = .{
            .corners = triangle.corners,
            .depth = triangle.depth,
            .texcoords = triangle.texcoords,
            .tint = triangle.tint,
            .filter = triangle.filter,
            .unlit = triangle.unlit,
        } },
    });
}

/// Drops this frame's draws without rendering them — what `render` does after drawing them, and a
/// frame that never reached this pass's `render` does instead.
pub fn discard(self: *SpritePass) void {
    self.draws.clearRetainingCapacity();
    // Indices into `draws`, meaningless once it is cleared.
    self.order.clearRetainingCapacity();
}

/// Farthest first; between equal depths, lowest `sort_order` first; then what is kept before what is
/// drawn for the frame alone.
fn drawsBefore(keys: []const SortKey, lhs: u32, rhs: u32) bool {
    const a = keys[lhs];
    const b = keys[rhs];
    if (a.depth != b.depth) return a.depth > b.depth;
    if (a.sort_order != b.sort_order) return a.sort_order < b.sort_order;
    return !a.immediate and b.immediate;
}

/// Fills `order` with the draws that may be seen through `view_projection` (`culling.isVisible` for a
/// quad, `culling.isTriangleVisible` for a triangle), farthest first, then by `sort_order`.
/// Culled before the sort, so offscreen draws cost nothing to order.
// `std.mem.sort` is stable, and that is load-bearing: equal keys are the common 2D case, and an
// unstable sort lets tied draws swap between frames — flicker. Never `sortUnstable`.
fn computeDrawOrder(
    shapes: []const Shape,
    keys: []const SortKey,
    view_projection: math.Mat4f,
    order: *std.ArrayList(u32),
    allocator: std.mem.Allocator,
) !void {
    order.clearRetainingCapacity();
    for (shapes, 0..) |shape, index| {
        const visible = switch (shape) {
            .quad => |quad| quad: {
                const affine = quad.affine;
                const center: math.Vec3f = .{ .x = affine.origin[0], .y = affine.origin[1], .z = affine.origin[2] };
                break :quad culling.isVisible(view_projection, center, .{ .x = affine.axes[0], .y = affine.axes[1] }, .{ .x = affine.axes[2], .y = affine.axes[3] });
            },
            .triangle => |triangle| triangle: {
                var corners: [3]math.Vec3f = undefined;
                for (&corners, triangle.corners) |*corner, at| corner.* = .{ .x = at.x, .y = at.y, .z = triangle.depth };
                break :triangle culling.isTriangleVisible(view_projection, corners);
            },
        };
        if (visible) try order.append(allocator, @intCast(index));
    }
    std.mem.sort(u32, order.items, keys, drawsBefore);
}

/// Draw this frame's quads and triangles into `target` through `view_projection` — a camera's, world
/// to clip space on the target (`Camera.viewProjectionMatrix`) — and forget them.
pub fn render(self: *SpritePass, frame: Frame, view_projection: math.Mat4f, target: Target) rendering.CommandBuffer.Error!void {
    // Every path, the early returns and errors included: a draw surviving into the next frame is
    // drawn again and accumulates — a slow leak, and a scene that never clears.
    defer self.discard();

    // Hoisted: `items` recomputes a column's slice on every call.
    const shapes = self.draws.items(.shape);

    // Farthest first, so a transparent quad composites against whatever is behind it, and only what
    // the camera sees.
    try computeDrawOrder(
        shapes,
        self.draws.items(.sort_key),
        view_projection,
        &self.order,
        self.allocator,
    );

    // Counted after culling, so what is offscreen never grows a buffer.
    var counts = std.EnumArray(Kind, u32).initFill(0);
    for (self.order.items) |index| counts.getPtr(shapes[index]).* += 1;
    try self.quads.reserve(self.gpu, counts.get(.quad));
    try self.triangles.reserve(self.gpu, counts.get(.triangle));

    const cmd_buffer = try frame.commandBuffer();
    // Only the kinds this frame draws: a frame of quads alone never makes the triangles' pipeline.
    var pipelines = std.EnumArray(Kind, ?Gpu.Pipeline.Handle).initFill(null);
    for (std.enums.values(Kind)) |kind| {
        if (counts.get(kind) == 0) continue;
        const outputs: Outputs = if (target.lit != null) .lit else if (target.ranked != null) .ranked else .color;
        pipelines.set(kind, try self.pipelines.findOrCreate(self.allocator, self.gpu, .{ .kind = kind, .color = target.color_format, .depth = target.depth_format, .outputs = outputs }, self.pipeline_layout, createPipeline));
    }

    self.beginRenderPass(cmd_buffer, target) catch |err| switch (err) {
        // A surface whose swapchain went out of date mid-resize: the frame is skipped and the next
        // one draws. The scene images are offscreen and always resolve, so for them this is real.
        error.AttachmentUnavailable => return,
        else => return err,
    };
    defer cmd_buffer.endRenderPass();

    const draw_count = self.order.items.len;
    if (draw_count == 0) return;

    // Each kind's records in draw order, into its own buffer: a run of one kind then reads a
    // contiguous range of it.
    if (counts.get(.quad) > 0) try self.writeRecords(cmd_buffer, .quad, counts.get(.quad), target.silhouettes);
    if (counts.get(.triangle) > 0) try self.writeRecords(cmd_buffer, .triangle, counts.get(.triangle), target.silhouettes);

    var push_constants = PushConstants{
        .view_projection = @bitCast(view_projection),
        .records = undefined, // set for each kind as its runs begin
        .linear_sampler = try self.gpu.samplerIndex(self.linear_sampler),
        .nearest_sampler = try self.gpu.samplerIndex(self.nearest_sampler),
        .encode_srgb = @intFromBool(target.encode_srgb),
        .members = if (target.ranked) |ranked| try cmd_buffer.gpuAddress(ranked.members) else 0,
        .target_size = .{ @floatFromInt(target.size.width), @floatFromInt(target.size.height) },
    };
    // One draw per run of one kind and one clip in the draw order, each under its scissor, and no
    // buffers bound: each vertex shader derives its record and its corner from `gl_VertexIndex`. A run
    // starts where the one before it left its kind's records.
    const clips = self.draws.items(.clip);
    const whole: math.Recti = .{ .origin = .{ .x = 0, .y = 0 }, .size = target.size };
    var scissor: ?math.Recti = null; // `beginRenderPass` set the whole target
    var bound: ?Kind = null;
    var drawn = std.EnumArray(Kind, u32).initFill(0);
    var start: usize = 0;
    while (start < draw_count) {
        const first = self.order.items[start];
        const kind: Kind = shapes[first];
        const clip = clips[first];
        var end = start + 1;
        while (end < draw_count and shapes[self.order.items[end]] == kind and std.meta.eql(clips[self.order.items[end]], clip)) end += 1;
        const run: u32 = @intCast(end - start);
        const at = drawn.get(kind);
        defer {
            drawn.set(kind, at + run);
            start = end;
        }
        const wanted = if (clip) |rect| cutToTarget(rect, target.size) orelse continue else whole;
        if (bound != kind) {
            try cmd_buffer.bindPipeline(pipelines.get(kind).?);
            // The address of *this frame's* slot, resolved by the recorder as the writes were. The
            // global tables came with the pipeline; there is nothing else to bind.
            push_constants.records = try cmd_buffer.gpuAddress(switch (kind) {
                .quad => self.quads.handle,
                .triangle => self.triangles.handle,
            });
            try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&push_constants));
            bound = kind;
        }
        if (!std.meta.eql(scissor orelse whole, wanted)) try cmd_buffer.setScissor(wanted);
        scissor = wanted;
        const vertices: u32 = switch (kind) {
            .quad => 6,
            .triangle => 3,
        };
        try cmd_buffer.draw(run * vertices, 1, at * vertices, 0);
    }
}

/// This frame's `count` records of `kind`, in draw order, written into its buffer's slot for the
/// recording frame.
fn writeRecords(self: *SpritePass, cmd_buffer: CommandBuffer, comptime kind: Kind, count: u32, silhouettes: ?Silhouettes) !void {
    const Record = switch (kind) {
        .quad => GpuQuad,
        .triangle => GpuTriangle,
    };
    const buffer = switch (kind) {
        .quad => self.quads.handle,
        .triangle => self.triangles.handle,
    };
    // Through the command buffer, not the context: the buffer is one allocation per frame slot and
    // only the recorder knows which is recording; the context would write a slot an earlier frame
    // may still be reading. The errdefer is disarmed once `endBufferWrite` succeeds: canceling a
    // closed write is a stale-handle error the cancel path logs at `.err`.
    const buffer_write = try cmd_buffer.beginBufferWrite(buffer, 0, @as(usize, count) * @sizeOf(Record));
    errdefer cmd_buffer.cancelBufferWrite(buffer_write);

    const shapes = self.draws.items(.shape);
    const textures = self.draws.items(.texture);
    const normal_maps = self.draws.items(.normal_map);

    // The silhouette images' elements this frame, resolved once: a target has one per frame slot.
    const silhouette_indices: ?[2]u32 = if (silhouettes) |images| .{ try cmd_buffer.offscreenTextureIndex(images.color), try cmd_buffer.offscreenTextureIndex(images.ranks) } else null;

    // Resolved here, not in `draw`, so only the draws that survived culling cost a lookup.
    var slot: usize = 0;
    for (self.order.items) |draw_index| {
        const shape = switch (shapes[draw_index]) {
            kind => |shape| shape,
            else => continue,
        };
        const texture_index: ?u32 = if (textures[draw_index]) |texture| try self.gpu.textureIndex(texture) else null;
        // The flags take the top eight bits; no device's table reaches them.
        std.debug.assert((texture_index orelse 0) <= GpuQuad.index_mask);
        const normal_index: ?u32 = if (normal_maps[draw_index]) |normal_map| try self.gpu.textureIndex(normal_map) else null;
        var record = switch (kind) {
            .quad => packQuad(shape, texture_index, normal_index),
            .triangle => packTriangle(shape, texture_index, normal_index),
        };
        if (kind == .quad) if (shape.silhouette != null) {
            // A composite is drawn only in a frame that made the silhouette images: `Renderer2D` hands
            // them over whenever its rigs drew a group.
            const indices = silhouette_indices.?;
            std.debug.assert(indices[0] <= GpuQuad.index_mask);
            record.texture_and_flags = (record.texture_and_flags & ~GpuQuad.index_mask) | indices[0];
            record.extra = indices[1];
        };
        const offset = slot * @sizeOf(Record);
        @memcpy(buffer_write.bytes[offset .. offset + @sizeOf(Record)], std.mem.asBytes(&record));
        slot += 1;
    }
    std.debug.assert(slot == count);

    try cmd_buffer.endBufferWrite(buffer_write);
}

/// `clip` cut to a target of `size`, or `null` where none of it is on the target.
fn cutToTarget(clip: math.Recti, size: math.Size2Du) ?math.Recti {
    const right = @min(@as(i64, clip.origin.x) + clip.size.width, size.width);
    const bottom = @min(@as(i64, clip.origin.y) + clip.size.height, size.height);
    const left = @max(clip.origin.x, 0);
    const top = @max(clip.origin.y, 0);
    if (right <= left or bottom <= top) return null;
    return .{ .origin = .{ .x = left, .y = top }, .size = .{ .width = @intCast(right - left), .height = @intCast(bottom - top) } };
}

test "a clip is cut to the target, and one wholly off it is nothing" {
    const size: math.Size2Du = .{ .width = 100, .height = 50 };
    try std.testing.expectEqual(math.Recti{ .origin = .{ .x = 0, .y = 10 }, .size = .{ .width = 20, .height = 40 } }, cutToTarget(.{ .origin = .{ .x = -10, .y = 10 }, .size = .{ .width = 30, .height = 90 } }, size).?);
    try std.testing.expectEqual(math.Recti{ .origin = .{ .x = 5, .y = 5 }, .size = .{ .width = 10, .height = 10 } }, cutToTarget(.{ .origin = .{ .x = 5, .y = 5 }, .size = .{ .width = 10, .height = 10 } }, size).?);
    try std.testing.expectEqual(@as(?math.Recti, null), cutToTarget(.{ .origin = .{ .x = 100, .y = 0 }, .size = .{ .width = 10, .height = 10 } }, size));
    try std.testing.expectEqual(@as(?math.Recti, null), cutToTarget(.{ .origin = .{ .x = -20, .y = 0 }, .size = .{ .width = 20, .height = 10 } }, size));
    try std.testing.expectEqual(@as(?math.Recti, null), cutToTarget(.{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 0, .height = 10 } }, size));
}

/// One quad as `batch.vert` reads it. Everything per-vertex — the corners, the V flip, the rotated
/// corner shift — happens in the shader; this is only the per-quad half. A `null` texture index is a
/// solid quad; a `null` normal index, a quad lit flat.
fn packQuad(quad_data: QuadData, texture_index: ?u32, normal_index: ?u32) GpuQuad {
    const affine = quad_data.affine;
    // The sub-rect, or the whole texture.
    const source = quad_data.source orelse math.Rectf{
        .origin = .{ .x = 0, .y = 0 },
        .size = .{ .width = 1, .height = 1 },
    };
    // A rounded quad is solid: its box rides in the words its source rect leaves unread.
    const radii: [2]f32 = switch (quad_data.coverage) {
        .rounded => |rounded| radii: {
            std.debug.assert(texture_index == null and quad_data.silhouette == null);
            break :radii rounded.computeRadii();
        },
        else => .{ 0, 0 },
    };
    return .{
        .axes = affine.axes,
        .origin = affine.origin,
        // A composite names no texture and is no solid quad: its index is its image's, set by
        // `writeRecords` once the recorder resolves it.
        .texture_and_flags = (texture_index orelse 0) |
            (if (texture_index == null and quad_data.silhouette == null) GpuQuad.solid_bit else 0) |
            (if (quad_data.filter == .nearest) GpuQuad.nearest_bit else 0) |
            (if (quad_data.coverage == .distance_field) GpuQuad.distance_bit else 0) |
            (if (quad_data.coverage == .ellipse) GpuQuad.ellipse_bit else 0) |
            (if (quad_data.coverage == .rounded) GpuQuad.rounded_bit else 0) |
            (if (quad_data.unlit) GpuQuad.unlit_bit else 0) |
            (if (quad_data.source_rotated) GpuQuad.rotated_bit else 0) |
            (if (quad_data.silhouette != null) GpuQuad.silhouette_bit else 0),
        .source = switch (quad_data.coverage) {
            .rounded => |rounded| .{ rounded.aspect, rounded.half_heights[0], rounded.half_heights[1], radii[0] },
            else => .{ source.origin.x, source.origin.y, source.size.width, source.size.height },
        },
        .tint = quad_data.tint.toArray(),
        .normal_index = normal_index orelse GpuQuad.no_normal_map,
        // A composite's window rides in the two words a texture quad leaves unread.
        .field_range = if (quad_data.silhouette) |window| @floatFromInt(window.first) else switch (quad_data.coverage) {
            .texture => 0,
            .ellipse => |ellipse| ellipse.taper,
            .distance_field => |field| field.range,
            .rounded => radii[1],
        },
        .ellipse_hole = if (quad_data.silhouette) |window| @floatFromInt(window.last) else switch (quad_data.coverage) {
            .texture, .distance_field, .rounded => 0,
            .ellipse => |ellipse| ellipse.hole,
        },
        .extra = packRanked(quad_data.rank, quad_data.member),
    };
}

/// A draw into the silhouette images' word: its rank in the low byte, its slot's record above it, as
/// `batch_ranked.frag` reads them.
fn packRanked(rank: u8, member: u32) u32 {
    std.debug.assert(member < 1 << 24);
    return rank | member << 8;
}

/// One triangle as `batch_triangle.vert` reads it: its corners, texture coordinates and look, and the
/// image's axes in the world its normals are turned by. A `null` texture index is a solid triangle; a
/// `null` normal index, one lit flat.
fn packTriangle(triangle: TriangleData, texture_index: ?u32, normal_index: ?u32) GpuTriangle {
    var record: GpuTriangle = .{
        .corners = undefined,
        .depth = triangle.depth,
        .texture_and_flags = (texture_index orelse 0) |
            (if (texture_index == null) GpuQuad.solid_bit else 0) |
            (if (triangle.filter == .nearest) GpuQuad.nearest_bit else 0) |
            (if (triangle.unlit) GpuQuad.unlit_bit else 0),
        .texcoords = undefined,
        .normal_index = normal_index orelse GpuQuad.no_normal_map,
        .extra = packRanked(triangle.rank, triangle.member),
        .tint = triangle.tint.toArray(),
        .axes = imageAxes(triangle.corners, triangle.texcoords),
    };
    for (&record.corners, triangle.corners) |*corner, at| corner.* = .{ at.x, at.y };
    for (&record.texcoords, triangle.texcoords) |*texcoord, at| texcoord.* = .{ at.x, at.y };
    return record;
}

/// Where the image's x and its up lie in the world, as a triangle lays its texture coordinates out over
/// its corners, each unit length: `(x.x, x.y, up.x, up.y)`, a quad's axes as `batch.vert` normalizes
/// them. The triangle maps texture coordinates to the world by one linear map — the corners' edges
/// over the coordinates' edges — whose columns are how far the world moves as u grows and as v grows;
/// the image's up is v shrinking, since v counts down. Zero for a triangle whose coordinates span no
/// area, which then lights flat on the map's normals alone, as a quad of no size does.
fn imageAxes(corners: [3]math.Vec2f, texcoords: [3]math.Vec2f) [4]f32 {
    const Vector = math.Vector;
    const e1 = Vector.sub(corners[1], corners[0]);
    const e2 = Vector.sub(corners[2], corners[0]);
    const d1 = Vector.sub(texcoords[1], texcoords[0]);
    const d2 = Vector.sub(texcoords[2], texcoords[0]);
    const determinant = Vector.cross(d1, d2);
    if (determinant == 0) return .{ 0, 0, 0, 0 };
    // `[e1 e2]` times the inverse of `[d1 d2]`: its first column is the world's move per u, its second
    // per v. Only their directions are kept, so the determinant's size plays no part, only its sign.
    const along_u = Vector.mulScalar(Vector.sub(Vector.mulScalar(e1, d2.y), Vector.mulScalar(e2, d1.y)), 1 / determinant);
    const along_v = Vector.mulScalar(Vector.sub(Vector.mulScalar(e2, d1.x), Vector.mulScalar(e1, d2.x)), 1 / determinant);
    const x = Vector.normalize(along_u);
    const up = Vector.normalize(Vector.mulScalar(along_v, -1));
    return .{ x.x, x.y, up.x, up.y };
}

fn beginRenderPass(self: *SpritePass, cmd_buffer: CommandBuffer, target: Target) !void {
    std.debug.assert(target.lit == null or target.ranked == null);
    const lit = target.lit orelse Lit{ .mask = target.color, .normals = target.color };
    const attachments = [_]rendering.RenderPass.ColorAttachment{
        .{ .target = target.color, .clear_value = self.clear_color },
        // Everything lit until an unlit quad covers it: the background beneath is lit too.
        .{ .target = lit.mask, .clear_value = .{ .float = .{ 0, 0, 0, 0 } } },
        // Flat until a normal-mapped quad covers it: the background beneath is flat too.
        .{ .target = lit.normals, .clear_value = .{ .float = flat_normal } },
    };
    // No slot of a group anywhere until one is drawn.
    const ranks: Ranked = target.ranked orelse .{ .ranks = target.color, .shown = target.color, .members = undefined };
    const ranked = [_]rendering.RenderPass.ColorAttachment{
        .{ .target = target.color, .clear_value = self.clear_color },
        .{ .target = ranks.ranks, .clear_value = .{ .float = .{ 0, 0, 0, 0 } } },
        .{ .target = ranks.shown, .clear_value = .{ .float = .{ 0, 0, 0, 0 } } },
    };
    // A group's composites sample the silhouette images, moved to `shader_read` before the pass opens.
    const sampled: [2]Gpu.OffscreenTarget.Handle = if (target.silhouettes) |images| .{ images.color, images.ranks } else undefined;

    const desc = rendering.RenderPass.Desc{
        .color_attachments = if (target.lit != null) &attachments else if (target.ranked != null) &ranked else attachments[0..1],
        .depth_stencil_attachment = if (target.depth) |depth| .{
            .target = depth,
        } else null,
        // Quads sample textures; only a group's composites sample offscreen targets.
        .sampled_targets = if (target.silhouettes != null) &sampled else &.{},
        .size = target.size,
    };
    try cmd_buffer.beginRenderPass(desc);
}

fn createPipeline(
    gpu: Gpu.Context,
    formats: Formats,
    pipeline_layout: Gpu.PipelineLayout.Handle,
) Gpu.Context.Error!Gpu.Pipeline.Handle {
    const vertex_shader = switch (formats.kind) {
        .quad => shader_code.embed("batch_vert"),
        .triangle => shader_code.embed("batch_triangle_vert"),
    };
    const fragment_shader = switch (formats.outputs) {
        .color => shader_code.embed("batch_frag"),
        .lit => shader_code.embed("batch_lit_frag"),
        .ranked => shader_code.embed("batch_ranked_frag"),
    };

    // The target's formats, which a pipeline must match; a scene resize keeps them.
    const color_format = formats.color;
    const depth_format = formats.depth;

    const color_formats = [_]Gpu.Format.Color{ color_format, mask_format, normals_format };
    const ranked_formats = [_]Gpu.Format.Color{ color_format, ranks_format, ranks_format };
    const desc = Gpu.Pipeline.GraphicsDesc{
        .layout = pipeline_layout,
        .color_formats = switch (formats.outputs) {
            .color => color_formats[0..1],
            .lit => &color_formats,
            .ranked => &ranked_formats,
        },
        .depth_format = depth_format,
        // `.less_or_equal`, not the `.less` default: drawn farthest first, a later quad at the
        // *same* depth must paint over the earlier one, and `.less` would reject it.
        .depth_state = if (depth_format != null) .{ .compare_op = .less_or_equal } else null,
        // A sprite renderer: transparent texels have to composite against what is behind them.
        .blend = .alpha,
        .primitives = .{ .vertices = .{ .shader = vertex_shader, .layout = .{ .stride = 0, .attributes = &.{} } } },
        .fragment_shader = fragment_shader,
        // No vertex input: each vertex shader pulls its records through an address.
    };
    return gpu.createGraphicsPipeline(desc);
}

/// A renderer with no GPU behind it: `draw`, `discard` and `computeDrawOrder` touch only the allocator
/// and the columns, so the ordering and culling are testable this way. Torn down by
/// `testRendererDeinit`, since `deinit` would destroy handles never created.
fn testRenderer(allocator: std.mem.Allocator) SpritePass {
    var renderer: SpritePass = undefined;
    renderer.allocator = allocator;
    renderer.draws = .empty;
    renderer.order = .empty;
    // What `render` reads before it asks for a command buffer.
    renderer.quads.capacity = 1024;
    renderer.triangles.capacity = 1024;
    return renderer;
}

fn testRendererDeinit(renderer: *SpritePass) void {
    renderer.order.deinit(renderer.allocator);
    renderer.draws.deinit(renderer.allocator);
}

/// Wide enough that nothing in a test is culled unless the test means it to be.
/// A view of 2000 x 2000 world units about the origin, depth `z` itself: everything the tests draw.
const everything_visible: math.Mat4f = .{ .{ 0.001, 0, 0, 0 }, .{ 0, 0.001, 0, 0 }, .{ 0, 0, 1, 0 }, .{ 0, 0, 0, 1 } };
/// A view of 2 x 2 world units about the origin, depth `z` itself.
const unit_view: math.Mat4f = .{ .{ 1, 0, 0, 0 }, .{ 0, 1, 0, 0 }, .{ 0, 0, 1, 0 }, .{ 0, 0, 0, 1 } };

fn testQuad(depth: f32) Quad {
    return testQuadAt(0.0, 0.0, depth);
}

fn testQuadAt(x: f32, y: f32, depth: f32) Quad {
    return .{
        .transform = .{
            .position = .{ .x = x, .y = y, .z = depth },
            .scale = .{ .x = 1.0, .y = 1.0 },
            .rotation = 0.0,
        },
        .texture = .next(),
    };
}

/// A target with no device behind it. `render` reads only `size` before it asks for a command buffer,
/// and the test frame refuses to vend one.
const test_target = Target{
    .color = .{ .offscreen = .{ .value = 0 } },
    .color_format = .r16g16b16a16_sfloat,
    .size = .{ .width = 800, .height = 600 },
};

var test_frame_ctx: u8 = 0;

const test_frame_vtab = rendering.Frame.VTab{
    .commandBuffer = &struct {
        fn commandBuffer(_: *anyopaque) Frame.Error!CommandBuffer {
            return error.FrameInactive;
        }
    }.commandBuffer,
};

/// A frame that cannot vend a command buffer, so `render` fails at its first device call.
fn testFrame() Frame {
    return .{ .ctx = &test_frame_ctx, .vtab = &test_frame_vtab };
}

fn testDrawOrder(renderer: *SpritePass, view_projection: math.Mat4f) !void {
    try computeDrawOrder(
        renderer.draws.items(.shape),
        renderer.draws.items(.sort_key),
        view_projection,
        &renderer.order,
        renderer.allocator,
    );
}

test "draw order is farthest first" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    try renderer.draw(testQuad(0.0));
    try renderer.draw(testQuad(0.9));
    try renderer.draw(testQuad(0.5));

    try testDrawOrder(&renderer, everything_visible);

    // Descending z: a transparent quad has to composite against what is behind it, and larger z is
    // farther under this camera's `near = 0, far = 1`.
    try std.testing.expectEqualSlices(u32, &.{ 1, 2, 0 }, renderer.order.items);
}

test "equal depths keep insertion order" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    // Enough elements, ties interleaved with different depths, that an unstable sort reorders them —
    // a handful of all-equal keys would be left alone by `pdq`'s insertion sort.
    const count = 96;
    for (0..count) |i| {
        try renderer.draw(testQuad(if (i % 2 == 0) @as(f32, 0.5) else @as(f32, 0.1)));
    }

    try testDrawOrder(&renderer, everything_visible);

    // Catches an unstable sort, which lets tied quads swap between frames: within each depth group
    // the original indices still ascend.
    var previous: ?u32 = null;
    for (renderer.order.items[0 .. count / 2]) |index| {
        if (previous) |p| try std.testing.expect(index > p);
        previous = index;
    }
    previous = null;
    for (renderer.order.items[count / 2 ..]) |index| {
        if (previous) |p| try std.testing.expect(index > p);
        previous = index;
    }
}

test "at one depth the lower sort order draws first, whatever order they came in" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    var front = testQuad(0.5);
    front.sort_order = 1;
    var back = testQuad(0.5);
    back.sort_order = -1;
    try renderer.draw(front); // 0
    try renderer.draw(testQuad(0.5)); // 1: the default, between them
    try renderer.draw(back); // 2
    try renderer.draw(testQuad(0.9)); // 3: farther, so first whatever its order

    try testDrawOrder(&renderer, everything_visible);

    // Depth first; then the key, so the quad submitted last but ordered back draws before the rest.
    try std.testing.expectEqualSlices(u32, &.{ 3, 2, 1, 0 }, renderer.order.items);
}

test "at one depth and order, what the renderer keeps draws before what is drawn for the frame alone" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    try renderer.draw(testQuad(0.5)); // 0: this frame's, recorded first
    try renderer.drawPlaced(.fromQuad(testQuad(0.5))); // 1: kept, handed over at `render`
    try renderer.drawPlaced(.fromQuad(testQuad(0.9))); // 2: kept, and farther

    try testDrawOrder(&renderer, everything_visible);

    // Depth first; then the kept quad, though recorded after, under the frame's own.
    try std.testing.expectEqualSlices(u32, &.{ 2, 1, 0 }, renderer.order.items);
}

test "an affine from a transform places the unit square as the transform does, and composing places a local quad" {
    const transform: math.Transform2D = .{ .position = .{ .x = 3, .y = -1, .z = 0.25 }, .rotation = 0.75, .scale = .{ .x = -2, .y = 0.5 } };
    const affine: Affine = .fromTransform(transform);
    // The unit square's corners, through its axes from its origin — as culling and `batch.vert` read
    // them — where the transform puts them.
    const signs = [4][2]f32{ .{ -0.5, -0.5 }, .{ 0.5, -0.5 }, .{ 0.5, 0.5 }, .{ -0.5, 0.5 } };
    for (transform.corners(), signs) |expected, sign| {
        try std.testing.expectApproxEqAbs(expected.x, affine.origin[0] + sign[0] * affine.axes[0] + sign[1] * affine.axes[2], 1e-5);
        try std.testing.expectApproxEqAbs(expected.y, affine.origin[1] + sign[0] * affine.axes[1] + sign[1] * affine.axes[3], 1e-5);
    }
    try std.testing.expectEqual(@as(f32, 0.25), affine.depth());
    // A quad a unit along its parent's x axis, half its size: placed by the parent, where the parent
    // puts that point, and scaled with it.
    const local: Affine = .fromTransform(.{ .position = .{ .x = 1, .y = 0, .z = 0.5 }, .scale = .{ .x = 0.5, .y = 0.5 } });
    const placed = affine.compose(local);
    const expected = transform.apply(.{ .x = 1, .y = 0 });
    try std.testing.expectApproxEqAbs(expected.x, placed.origin[0], 1e-5);
    try std.testing.expectApproxEqAbs(expected.y, placed.origin[1], 1e-5);
    try std.testing.expectEqual(@as(f32, 0.75), placed.origin[2]);
    for (affine.axes, placed.axes) |whole, half| try std.testing.expectApproxEqAbs(whole * 0.5, half, 1e-5);
}

test "a placed quad covers the rectangle its affine places, turned, and a cut one only its ellipse" {
    // 4 by 2 centered on (10, 5), turned a quarter counterclockwise: 2 wide and 4 tall on screen.
    const turned: Placed = .fromQuad(.{ .transform = .{ .position = .{ .x = 10, .y = 5, .z = 0 }, .rotation = std.math.pi / 2.0, .scale = .{ .x = 4, .y = 2 } }, .texture = null });
    try std.testing.expect(turned.contains(.{ .x = 10.9, .y = 6.9 }));
    try std.testing.expect(!turned.contains(.{ .x = 11.1, .y = 5 })); // past its turned width
    try std.testing.expect(!turned.contains(.{ .x = 10, .y = 7.1 })); // past its turned height
    // A mirrored quad covers the same rectangle.
    const mirrored: Placed = .fromQuad(.{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = -2, .y = 2 } }, .texture = null });
    try std.testing.expect(mirrored.contains(.{ .x = 0.9, .y = -0.9 }));
    try std.testing.expect(!mirrored.contains(.{ .x = 1.1, .y = 0 }));
    // A ring of radius 1, its hole half that: its corner and its middle are not covered, its band is.
    const ring: Placed = .fromQuad(.{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 2, .y = 2 } }, .texture = null, .coverage = .{ .ellipse = .{ .hole = 0.5 } } });
    try std.testing.expect(ring.contains(.{ .x = 0.7, .y = 0 }));
    try std.testing.expect(!ring.contains(.{ .x = 0.9, .y = 0.9 }));
    try std.testing.expect(!ring.contains(.{ .x = 0.3, .y = 0 }));
    // Of no area: nothing.
    const flat: Placed = .fromQuad(.{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 0, .y = 2 } }, .texture = null });
    try std.testing.expect(!flat.contains(.{ .x = 0, .y = 0 }));
}

test "quads outside the view are culled" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    // A 2x2 view centered on the origin, against unit quads — so a quad is visible iff its center is
    // within 1.5 of the origin on both axes.

    try renderer.draw(testQuadAt(0.0, 0.0, 0.0)); // 0: centered
    try renderer.draw(testQuadAt(5.0, 0.0, 0.0)); // 1: far off to the right
    try renderer.draw(testQuadAt(1.4, 0.0, 0.0)); // 2: straddling the right edge
    try renderer.draw(testQuadAt(0.0, -9.0, 0.0)); // 3: far below

    try testDrawOrder(&renderer, unit_view);

    // The straddling quad is kept: culling may never drop something partly on screen, so the test
    // is against the quad's corners, not its center.
    try std.testing.expectEqualSlices(u32, &.{ 0, 2 }, renderer.order.items);
}

test "culling leaves the surviving quads in depth order" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    try renderer.draw(testQuadAt(0.0, 0.0, 0.1)); // 0: visible, near
    try renderer.draw(testQuadAt(8.0, 0.0, 0.9)); // 1: culled
    try renderer.draw(testQuadAt(0.5, 0.0, 0.7)); // 2: visible, far

    try testDrawOrder(&renderer, unit_view);

    // Culling runs before the sort, so it removes elements from the order rather than reordering it.
    try std.testing.expectEqualSlices(u32, &.{ 2, 0 }, renderer.order.items);
}

test "through a turned camera, what is on screen is kept and what is off it dropped" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    // A camera turned an eighth of a turn, 10 world units square on a square target: the view is a
    // diamond, its corners 7.07 out along the axes, its edges 5 out along the diagonals.
    const Orthographic = @import("../camera/Orthographic.zig");
    const view = Orthographic.init(.{
        .projection = .{ .fit_height = 10 },
        .transform = .fromTransform2D(.{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = std.math.pi / 4.0, .scale = .{ .x = 1, .y = 1 } }),
    });
    const size: math.Size2Du = .{ .width = 100, .height = 100 };

    try renderer.draw(testQuadAt(6.5, 0.0, 0.5)); // 0: inside the diamond's right corner
    try renderer.draw(testQuadAt(4.5, 4.5, 0.5)); // 1: past the diamond's upper-right edge, inside its box
    try renderer.draw(testQuadAt(3.8, 3.8, 0.5)); // 2: straddling that edge

    try testDrawOrder(&renderer, view.viewProjectionMatrix(size));

    // The quad in the box around the view but off screen is dropped: culling tests the view itself.
    try std.testing.expectEqualSlices(u32, &.{ 0, 2 }, renderer.order.items);
}

test "draws do not survive a frame that failed" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    try renderer.draw(testQuad(0.0));
    try renderer.draw(testQuad(0.5));
    try std.testing.expectEqual(@as(usize, 2), renderer.draws.len);

    // Through `render` itself, on its error path: catches a discard that is not a `defer`, which
    // would let a failed frame's draws be drawn again by the next.
    try std.testing.expectError(
        error.FrameInactive,
        renderer.render(testFrame(), unit_view, test_target),
    );

    try std.testing.expectEqual(@as(usize, 0), renderer.draws.len);
}

test "a packed quad carries the transform's linear part and translation as the shader reads them" {
    const quad = packQuad(.{
        .affine = .fromTransform(.{ .position = .{ .x = 1, .y = 2, .z = 0.25 }, .rotation = std.math.pi / 2.0, .scale = .{ .x = 3, .y = 5 } }),
        .source = null,
        .source_rotated = false,
        .tint = .white,
    }, 7, null);
    // Turned a quarter counterclockwise: the local x axis now points up (scaled by 3), the local y axis
    // left (scaled by 5). `batch.vert` computes `axes.xy * x + axes.zw * y`.
    try std.testing.expectApproxEqAbs(@as(f32, 0), quad.axes[0], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 3), quad.axes[1], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, -5), quad.axes[2], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0), quad.axes[3], 1e-6);
    try std.testing.expectEqual([3]f32{ 1, 2, 0.25 }, quad.origin);
    // No sub-rect is the whole texture.
    try std.testing.expectEqual([4]f32{ 0, 0, 1, 1 }, quad.source);
    try std.testing.expectEqual(@as(u32, 7), quad.texture_and_flags);
}

test "the texture word keeps the index, the nearest, solid and rotated flags apart" {
    const quad = packQuad(.{
        .affine = .identity,
        .source = null,
        .source_rotated = true,
        .tint = .white,
        .filter = .nearest,
    }, GpuQuad.index_mask, null);
    // Both flags with the largest index: each reads back.
    try std.testing.expectEqual(GpuQuad.index_mask, quad.texture_and_flags & GpuQuad.index_mask);
    try std.testing.expect(quad.texture_and_flags & GpuQuad.nearest_bit != 0);
    try std.testing.expect(quad.texture_and_flags & GpuQuad.rotated_bit != 0);
    // One flag with a small index: it touches neither the index nor the other flag.
    const nearest = packQuad(.{ .affine = .identity, .source = null, .source_rotated = false, .tint = .white, .filter = .nearest }, 3, null);
    try std.testing.expectEqual(@as(u32, 3), nearest.texture_and_flags & GpuQuad.index_mask);
    try std.testing.expect(nearest.texture_and_flags & GpuQuad.nearest_bit != 0);
    try std.testing.expectEqual(@as(u32, 0), nearest.texture_and_flags & GpuQuad.rotated_bit);
    // Linear is no flag at all.
    const linear = packQuad(.{ .affine = .identity, .source = null, .source_rotated = false, .tint = .white }, 3, null);
    try std.testing.expectEqual(@as(u32, 3), linear.texture_and_flags);
    // No texture is the solid flag alone, over index 0, which the shader then never reads.
    const solid = packQuad(.{ .affine = .identity, .source = null, .source_rotated = true, .tint = .white, .filter = .nearest }, null, null);
    try std.testing.expectEqual(GpuQuad.solid_bit | GpuQuad.nearest_bit | GpuQuad.rotated_bit, solid.texture_and_flags);
}

test "a group's composite sets its own bit and no solid one, and carries its window; a ranked draw its rank and its slot's record" {
    const composite = packQuad(.{ .affine = .identity, .source = null, .source_rotated = false, .tint = .white, .unlit = true, .silhouette = .{ .first = 2, .last = 5 } }, null, null);
    try std.testing.expectEqual(GpuQuad.silhouette_bit | GpuQuad.unlit_bit, composite.texture_and_flags);
    try std.testing.expectEqual(@as(f32, 2), composite.field_range);
    try std.testing.expectEqual(@as(f32, 5), composite.ellipse_hole);
    try std.testing.expectEqual(GpuQuad.no_normal_map, composite.normal_index);
    // The largest index stays clear of the bit.
    try std.testing.expectEqual(@as(u32, 0), GpuQuad.index_mask & GpuQuad.silhouette_bit);
    // The rank in the low byte, the slot's record above it.
    const ranked = packQuad(.{ .affine = .identity, .source = null, .source_rotated = false, .tint = .white, .rank = 7, .member = 300 }, 3, null);
    try std.testing.expectEqual(@as(u32, 3), ranked.texture_and_flags);
    try std.testing.expectEqual(@as(u32, 7 + 300 * 256), ranked.extra);
    const triangle = packTriangle(.{ .corners = .{ .{ .x = 0, .y = 0 }, .{ .x = 1, .y = 0 }, .{ .x = 0, .y = 1 } }, .depth = 0, .texcoords = @splat(.{ .x = 0, .y = 0 }), .tint = .white, .filter = .linear, .unlit = false, .rank = 9, .member = 2 }, 3, null);
    try std.testing.expectEqual(@as(u32, 9 + 2 * 256), triangle.extra);
}

test "a distance-field quad sets its own bit, apart from the index and every other flag, and carries its range" {
    const field = packQuad(.{ .affine = .identity, .source = null, .source_rotated = false, .tint = .white, .coverage = .{ .distance_field = .{ .range = 8 } } }, GpuQuad.index_mask, null);
    try std.testing.expectEqual(GpuQuad.index_mask | GpuQuad.distance_bit, field.texture_and_flags);
    try std.testing.expectEqual(@as(f32, 8), field.field_range);
    // With every other flag set too, each reads back alone.
    const all = packQuad(.{ .affine = .identity, .source = null, .source_rotated = true, .tint = .white, .filter = .nearest, .coverage = .{ .distance_field = .{ .range = 6 } } }, 5, null);
    try std.testing.expectEqual(@as(u32, 5) | GpuQuad.distance_bit | GpuQuad.nearest_bit | GpuQuad.rotated_bit, all.texture_and_flags);
    try std.testing.expectEqual(@as(f32, 6), all.field_range);
}

test "an ellipse quad sets its own bit, apart from the index and every other flag, and carries its hole" {
    const ring = packQuad(.{ .affine = .identity, .source = null, .source_rotated = false, .tint = .white, .coverage = .{ .ellipse = .{ .hole = 0.75 } } }, GpuQuad.index_mask, null);
    try std.testing.expectEqual(GpuQuad.index_mask | GpuQuad.ellipse_bit, ring.texture_and_flags);
    try std.testing.expectEqual(@as(f32, 0.75), ring.ellipse_hole);
    // Its taper, 1 for the ellipse itself, in the word a distance field's range takes.
    try std.testing.expectEqual(@as(f32, 1), ring.field_range);
    const egg = packQuad(.{ .affine = .identity, .source = null, .source_rotated = false, .tint = .white, .coverage = .{ .ellipse = .{ .taper = 0.5 } } }, null, null);
    try std.testing.expectEqual(@as(f32, 0.5), egg.field_range);
    // A solid one with every other flag but the distance's, which is a coverage of its own: each reads
    // back alone.
    const all = packQuad(.{ .affine = .identity, .source = null, .source_rotated = true, .tint = .white, .filter = .nearest, .unlit = true, .coverage = .{ .ellipse = .{} } }, null, null);
    try std.testing.expectEqual(GpuQuad.ellipse_bit | GpuQuad.solid_bit | GpuQuad.nearest_bit | GpuQuad.unlit_bit | GpuQuad.rotated_bit, all.texture_and_flags);
    try std.testing.expectEqual(@as(f32, 0), all.ellipse_hole);
    // Any other coverage leaves it clear.
    const field = packQuad(.{ .affine = .identity, .source = null, .source_rotated = false, .tint = .white, .coverage = .{ .distance_field = .{ .range = 4 } } }, GpuQuad.index_mask, null);
    try std.testing.expectEqual(@as(u32, 0), field.texture_and_flags & GpuQuad.ellipse_bit);
    try std.testing.expectEqual(@as(f32, 0), field.ellipse_hole);
}

test "a rounded quad sets its own bit, apart from the index and every other flag, and carries its box and radii where a solid quad samples nothing" {
    const rounded: Quad.Rounded = .{ .aspect = 3, .half_heights = .{ 0.5, 0.25 }, .roundness = 0.5 };
    const radii = rounded.computeRadii();
    const quad = packQuad(.{ .affine = .identity, .source = null, .source_rotated = false, .tint = .white, .coverage = .{ .rounded = rounded } }, null, null);
    try std.testing.expectEqual(GpuQuad.rounded_bit | GpuQuad.solid_bit, quad.texture_and_flags);
    try std.testing.expectEqual([4]f32{ 3, 0.5, 0.25, radii[0] }, quad.source);
    try std.testing.expectEqual(radii[1], quad.field_range);
    try std.testing.expectEqual(@as(f32, 0), quad.ellipse_hole);
    // With every other flag a solid quad may carry, each reads back alone, and none reaches the index.
    const all = packQuad(.{ .affine = .identity, .source = null, .source_rotated = true, .tint = .white, .filter = .nearest, .unlit = true, .coverage = .{ .rounded = rounded } }, null, null);
    try std.testing.expectEqual(GpuQuad.rounded_bit | GpuQuad.solid_bit | GpuQuad.nearest_bit | GpuQuad.unlit_bit | GpuQuad.rotated_bit, all.texture_and_flags);
    try std.testing.expectEqual(@as(u32, 0), GpuQuad.index_mask & GpuQuad.rounded_bit);
    // Any other coverage leaves it clear.
    const ring = packQuad(.{ .affine = .identity, .source = null, .source_rotated = false, .tint = .white, .coverage = .{ .ellipse = .{} } }, GpuQuad.index_mask, null);
    try std.testing.expectEqual(@as(u32, 0), ring.texture_and_flags & GpuQuad.rounded_bit);
}

test "a rounded box's corners are as round as asked, never more than its length holds, and its distance is the distance to its edge" {
    // A capsule three heights long: each end a half circle of the half height.
    const capsule: Quad.Rounded = .{ .aspect = 3, .half_heights = .{ 0.5, 0.5 } };
    try std.testing.expectEqual([2]f32{ 0.5, 0.5 }, capsule.computeRadii());
    // Its end on the axis is on the edge, its middle half a height inside, its top on the edge, and the
    // quad's corner (1.5, 0.5) is √0.5 − 0.5 from the end circle centered at (1, 0).
    try std.testing.expectApproxEqAbs(@as(f32, 0), capsule.measureDistance(.{ .x = 0.5, .y = 0 }), 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, -0.5), capsule.measureDistance(.{ .x = 0, .y = 0 }), 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0), capsule.measureDistance(.{ .x = 0, .y = 0.5 }), 1e-6);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f32, 0.5)) - 0.5, capsule.measureDistance(.{ .x = 0.5, .y = 0.5 }), 1e-6);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f32, 0.5)) - 0.5, capsule.measureDistance(.{ .x = -0.5, .y = -0.5 }), 1e-6);
    // Half as round: corners of a quarter height, the corner √(2 · 0.25²) − 0.25 from its circle at
    // (1.25, 0.25); the end's middle on the edge.
    const half: Quad.Rounded = .{ .aspect = 3, .half_heights = .{ 0.5, 0.5 }, .roundness = 0.5 };
    try std.testing.expectEqual([2]f32{ 0.25, 0.25 }, half.computeRadii());
    try std.testing.expectApproxEqAbs(@sqrt(@as(f32, 0.125)) - 0.25, half.measureDistance(.{ .x = 0.5, .y = 0.5 }), 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0), half.measureDistance(.{ .x = 0.5, .y = 0.1 }), 1e-6);
    // Square: the quad's corner is on the edge, and a tenth of the quad's width past the end is 0.3 of
    // its height out.
    const square: Quad.Rounded = .{ .aspect = 3, .half_heights = .{ 0.5, 0.5 }, .roundness = 0 };
    try std.testing.expectApproxEqAbs(@as(f32, 0), square.measureDistance(.{ .x = 0.5, .y = 0.5 }), 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), square.measureDistance(.{ .x = 0.6, .y = 0.2 }), 1e-5);
    // A box shorter than it is tall, fully round: its ends' radii cut to half its length, 0.3, so it is
    // a rounded box across, not two circles overlapping.
    const short: Quad.Rounded = .{ .aspect = 0.6, .half_heights = .{ 0.5, 0.5 } };
    const short_radii = short.computeRadii();
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), short_radii[0], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), short_radii[1], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0), short.measureDistance(.{ .x = 0, .y = 0.5 }), 1e-6);
    // Tapering from half heights 0.5 to 0.25 over 2: fully round, each end's circle touches the end on
    // the axis, so both ends' middles are on the edge; the side runs from (−1, 0.5) to (1, 0.25), so at
    // x = 0 it is 0.375 high, and 0.1 above it is 0.1 · cos of its slope out, the slope's cosine
    // 2 / √(2² + 0.25²).
    const tapered: Quad.Rounded = .{ .aspect = 2, .half_heights = .{ 0.5, 0.25 } };
    try std.testing.expectApproxEqAbs(@as(f32, 0), tapered.measureDistance(.{ .x = -0.5, .y = 0 }), 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0), tapered.measureDistance(.{ .x = 0.5, .y = 0 }), 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0), tapered.measureDistance(.{ .x = 0, .y = 0.375 }), 1e-6);
    try std.testing.expectApproxEqAbs(0.1 * 2 / @sqrt(@as(f32, 4.0625)), tapered.measureDistance(.{ .x = 0, .y = 0.475 }), 1e-6);
    // Its sides close toward its tail, so the circle touching the wide end and both sides is smaller
    // than half that end — 0.5 · 0.992 / 1.124 — and the narrow end's larger — 0.25 · 0.992 / 0.876.
    const tapered_radii = tapered.computeRadii();
    try std.testing.expectApproxEqAbs(@as(f32, 0.4413), tapered_radii[0], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.2831), tapered_radii[1], 1e-4);
}

test "a short, steeply tapering box measures inside to its nearest edge, not to a corner centered past its other end" {
    // 0.145 heights long, half 0.5 high at its left and 0.18 at its right, fully round: its right
    // corner's circle — radius about 0.43, cut to fit the length — is centered left of its left end, so
    // its cone sweeps the inside. A point on the axis 0.014 inside the left end is nearest that end's
    // straight, which runs from the axis to the left corner's center, about 0.24 up.
    const steep: Quad.Rounded = .{ .aspect = 0.145, .half_heights = .{ 0.5, 0.18 } };
    const point: math.Vec2f = .{ .x = (-0.5 * 0.145 + 0.014) / 0.145, .y = 0 };
    try std.testing.expectApproxEqAbs(@as(f32, -0.014), steep.measureDistance(point), 1e-5);
    // And as far outside past it.
    try std.testing.expectApproxEqAbs(@as(f32, 0.014), steep.measureDistance(.{ .x = (-0.5 * 0.145 - 0.014) / 0.145, .y = 0 }), 1e-5);
}

test "a box nearly no length long and tapering steeply has finite radii and distances" {
    // 0.00001 heights long from a half height of 0.5 to 0.1: its side rises 0.4 over it, so its
    // direction's x rounds to 0.000025 and its y to −1, which divides the narrow end's largest radius
    // by nothing at all written as `h · along.x / (1 + slope)`.
    const flat: Quad.Rounded = .{ .aspect = 0.00001, .half_heights = .{ 0.5, 0.1 } };
    const radii = flat.computeRadii();
    for (radii) |radius| try std.testing.expect(std.math.isFinite(radius) and radius >= 0);
    // Its middle is inside, a tenth above its wide end's height outside — each a number.
    const middle = flat.measureDistance(.{ .x = 0, .y = 0 });
    try std.testing.expect(std.math.isFinite(middle) and middle < 0);
    const above = flat.measureDistance(.{ .x = 0, .y = 0.6 });
    try std.testing.expect(std.math.isFinite(above) and above > 0);
}

test "a placed rounded quad covers its box, an egg its tapered ellipse" {
    // A capsule 6 by 2 centered on the origin: its round end leaves the quad's corner out.
    const capsule: Placed = .fromQuad(.{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 6, .y = 2 } }, .texture = null, .coverage = .{ .rounded = .{ .aspect = 3, .half_heights = .{ 0.5, 0.5 } } } });
    try std.testing.expect(capsule.contains(.{ .x = 2.9, .y = 0 }));
    try std.testing.expect(capsule.contains(.{ .x = 0, .y = 0.95 }));
    try std.testing.expect(!capsule.contains(.{ .x = 2.9, .y = 0.9 }));
    try std.testing.expect(!capsule.contains(.{ .x = 3.1, .y = 0 }));
    // An egg twice as tall at its left as at its right, 4 by 2: near its right end, it is half as tall.
    const egg: Placed = .fromQuad(.{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 4, .y = 2 } }, .texture = null, .coverage = .{ .ellipse = .{ .taper = 0.5 } } });
    try std.testing.expect(egg.contains(.{ .x = -1, .y = 0.6 }));
    try std.testing.expect(!egg.contains(.{ .x = 1, .y = 0.6 }));
    try std.testing.expect(egg.contains(.{ .x = 1, .y = 0.4 }));
}

test "the texture word's bits are the ones the shaders read" {
    // `quad_flags.glsl` is the shaders' half of the agreement; read it, so a bit moved on one side
    // alone fails here rather than drawing the wrong flag with no error anywhere.
    const header = @embedFile("shaders/quad_flags.glsl");
    const bits = .{
        .{ "index_mask", GpuQuad.index_mask },
        .{ "ellipse_bit", GpuQuad.ellipse_bit },
        .{ "rounded_bit", GpuQuad.rounded_bit },
        .{ "unlit_bit", GpuQuad.unlit_bit },
        .{ "distance_bit", GpuQuad.distance_bit },
        .{ "nearest_bit", GpuQuad.nearest_bit },
        .{ "solid_bit", GpuQuad.solid_bit },
        .{ "rotated_bit", GpuQuad.rotated_bit },
        .{ "silhouette_bit", GpuQuad.silhouette_bit },
        .{ "no_normal_map", GpuQuad.no_normal_map },
    };
    inline for (bits) |bit| {
        const declared = "const uint " ++ bit[0] ++ " = 0x";
        const at = std.mem.indexOf(u8, header, declared) orelse return error.TestFlagNotDeclared;
        try std.testing.expectEqual(bit[1], try std.fmt.parseInt(u32, header[at + declared.len ..][0..8], 16));
    }
}

test "an unlit quad sets its own bit, apart from the index and every other flag" {
    const unlit = packQuad(.{ .affine = .identity, .source = null, .source_rotated = false, .tint = .white, .unlit = true }, GpuQuad.index_mask, null);
    try std.testing.expectEqual(GpuQuad.index_mask | GpuQuad.unlit_bit, unlit.texture_and_flags);
    const lit = packQuad(.{ .affine = .identity, .source = null, .source_rotated = false, .tint = .white }, GpuQuad.index_mask, null);
    try std.testing.expectEqual(GpuQuad.index_mask, lit.texture_and_flags);
}

test "a normal map's index has a word of its own, and none is the sentinel the shaders read" {
    const mapped = packQuad(.{ .affine = .identity, .source = null, .source_rotated = true, .tint = .white, .filter = .nearest }, 5, 9);
    try std.testing.expectEqual(@as(u32, 9), mapped.normal_index);
    // The texture word is untouched by it.
    try std.testing.expectEqual(@as(u32, 5) | GpuQuad.nearest_bit | GpuQuad.rotated_bit, mapped.texture_and_flags);
    const flat = packQuad(.{ .affine = .identity, .source = null, .source_rotated = false, .tint = .white }, 5, null);
    try std.testing.expectEqual(GpuQuad.no_normal_map, flat.normal_index);
}

test "a rotated source sets the top bit of the texture word and leaves the index intact" {
    const quad = packQuad(.{
        .affine = .identity,
        .source = .{ .origin = .{ .x = 0.25, .y = 0.5 }, .size = .{ .width = 0.125, .height = 0.0625 } },
        .source_rotated = true,
        .tint = .{ .r = 0.5, .g = 0.25, .b = 1, .a = 0.75 },
    }, 4095, null);
    try std.testing.expectEqual(@as(u32, 4095) | GpuQuad.rotated_bit, quad.texture_and_flags);
    try std.testing.expectEqual(@as(u32, 4095), quad.texture_and_flags & ~GpuQuad.rotated_bit);
    try std.testing.expectEqual([4]f32{ 0.25, 0.5, 0.125, 0.0625 }, quad.source);
    try std.testing.expectEqual([4]f32{ 0.5, 0.25, 1, 0.75 }, quad.tint);
}

test "a pass with room for no quads or no triangles is refused before the device is asked" {
    try std.testing.expectError(error.BatchCapacityZero, init(std.testing.allocator, undefined, .{ .max_quads = 0, .max_triangles = 8, .clear_color = null }));
    try std.testing.expectError(error.BatchCapacityZero, init(std.testing.allocator, undefined, .{ .max_quads = 8, .max_triangles = 0, .clear_color = null }));
}

/// A unit right triangle with its right angle at `(x, y)`, at `depth`, textured.
fn testTriangleAt(x: f32, y: f32, depth: f32) Triangle {
    return .{
        .corners = .{ .{ .x = x, .y = y }, .{ .x = x + 1, .y = y }, .{ .x = x, .y = y + 1 } },
        .depth = depth,
        .texture = .next(),
        .texcoords = .{ .{ .x = 0, .y = 1 }, .{ .x = 1, .y = 1 }, .{ .x = 0, .y = 0 } },
    };
}

test "triangles sort among quads by depth and sort order, and ties keep the order they came in across both kinds" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    try renderer.draw(testQuad(0.5)); // 0
    try renderer.drawTriangle(testTriangleAt(0, 0, 0.5)); // 1: tied with 0, after it
    try renderer.draw(testQuad(0.5)); // 2: tied, after both
    try renderer.drawTriangle(testTriangleAt(0, 0, 0.9)); // 3: farther, so first
    var back = testTriangleAt(0, 0, 0.5);
    back.sort_order = -1;
    try renderer.drawTriangle(back); // 4: at 0.5 but ordered back, before the ties
    try renderer.drawPlacedTriangle(testTriangleAt(0, 0, 0.1)); // 5: kept and nearest
    try renderer.drawTriangle(testTriangleAt(0, 0, 0.1)); // 6: this frame's, over the kept one

    try testDrawOrder(&renderer, everything_visible);

    // A sort keyed on the kind, or an unstable one, puts 1 elsewhere among 0 and 2.
    try std.testing.expectEqualSlices(u32, &.{ 3, 4, 0, 1, 2, 5, 6 }, renderer.order.items);
}

test "a triangle wholly off one side of the view is culled, and one reaching in by a corner kept" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    // The 2x2 view about the origin.
    try renderer.drawTriangle(testTriangleAt(0.9, 0, 0.5)); // 0: its right angle inside
    try renderer.drawTriangle(testTriangleAt(1.1, 0, 0.5)); // 1: wholly right of the view
    try renderer.drawTriangle(testTriangleAt(-1.5, -1.5, 0.5)); // 2: its hypotenuse past the bottom-left corner, its corners on two sides
    try renderer.drawTriangle(testTriangleAt(0, 0, 1.5)); // 3: past the far plane

    try testDrawOrder(&renderer, unit_view);

    try std.testing.expectEqualSlices(u32, &.{ 0, 2 }, renderer.order.items);
}

test "a triangle covers what is inside its corners, whichever way it winds" {
    const triangle = testTriangleAt(0, 0, 0);
    try std.testing.expect(triangle.contains(.{ .x = 0.2, .y = 0.2 }));
    try std.testing.expect(triangle.contains(.{ .x = 0.5, .y = 0.5 })); // on its long edge
    try std.testing.expect(!triangle.contains(.{ .x = 0.6, .y = 0.6 }));
    try std.testing.expect(!triangle.contains(.{ .x = -0.1, .y = 0.5 }));
    var clockwise = triangle;
    clockwise.corners = .{ triangle.corners[0], triangle.corners[2], triangle.corners[1] };
    try std.testing.expect(clockwise.contains(.{ .x = 0.2, .y = 0.2 }));
    try std.testing.expect(!clockwise.contains(.{ .x = 0.6, .y = 0.6 }));
    var flat = triangle;
    flat.corners[2] = .{ .x = 2, .y = 0 };
    try std.testing.expect(!flat.contains(.{ .x = 0.5, .y = 0 }));
}

test "a triangle's image axes are the quad's it was cut from, turned, flipped and in a stretched page alike" {
    // A quad cut in two as `batch.vert` lays its corners out: each half's axes are the quad's own,
    // normalized, which is what the quad's normals are turned by — so a normal-mapped mesh lights as
    // the sprite it bends.
    const signs = [4][2]f32{ .{ -0.5, -0.5 }, .{ 0.5, -0.5 }, .{ 0.5, 0.5 }, .{ -0.5, 0.5 } };
    const page = [4]math.Vec2f{ .{ .x = 0.25, .y = 0.75 }, .{ .x = 0.75, .y = 0.75 }, .{ .x = 0.75, .y = 0.5 }, .{ .x = 0.25, .y = 0.5 } };
    const transforms = [_]math.Transform2D{
        .{ .position = .{ .x = 3, .y = -1, .z = 0 }, .rotation = 0.75, .scale = .{ .x = 2, .y = 0.5 } },
        .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = std.math.pi, .scale = .{ .x = 4, .y = 4 } },
        .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = 0.3, .scale = .{ .x = -4, .y = 4 } },
    };
    for (transforms) |transform| {
        const affine: Affine = .fromTransform(transform);
        var corners: [4]math.Vec2f = undefined;
        for (&corners, signs) |*corner, sign| corner.* = affine.apply(.{ .x = sign[0], .y = sign[1] });
        const x = math.Vector.normalize(math.Vec2f{ .x = affine.axes[0], .y = affine.axes[1] });
        const up = math.Vector.normalize(math.Vec2f{ .x = affine.axes[2], .y = affine.axes[3] });
        for ([2][3]usize{ .{ 0, 1, 2 }, .{ 2, 3, 0 } }) |half| {
            const axes = imageAxes(.{ corners[half[0]], corners[half[1]], corners[half[2]] }, .{ page[half[0]], page[half[1]], page[half[2]] });
            for ([4]f32{ x.x, x.y, up.x, up.y }, axes) |want, got| try std.testing.expectApproxEqAbs(want, got, 1e-5);
        }
    }
    // Texture coordinates spanning no area have no axes.
    try std.testing.expectEqual([4]f32{ 0, 0, 0, 0 }, imageAxes(corners: {
        break :corners .{ .{ .x = 0, .y = 0 }, .{ .x = 1, .y = 0 }, .{ .x = 0, .y = 1 } };
    }, .{ .{ .x = 0, .y = 0 }, .{ .x = 1, .y = 1 }, .{ .x = 2, .y = 2 } }));
}

test "a packed triangle carries its corners, texture coordinates and depth, and the unlit, nearest and solid flags apart" {
    var triangle = testTriangleAt(2, 3, 0.25);
    triangle.tint = .{ .r = 0.5, .g = 0.25, .b = 1, .a = 0.75 };
    const data: TriangleData = .{ .corners = triangle.corners, .depth = triangle.depth, .texcoords = triangle.texcoords, .tint = triangle.tint, .filter = .linear, .unlit = false };
    const record = packTriangle(data, 7, 9);
    try std.testing.expectEqual([3][2]f32{ .{ 2, 3 }, .{ 3, 3 }, .{ 2, 4 } }, record.corners);
    try std.testing.expectEqual([3][2]f32{ .{ 0, 1 }, .{ 1, 1 }, .{ 0, 0 } }, record.texcoords);
    try std.testing.expectEqual(@as(f32, 0.25), record.depth);
    try std.testing.expectEqual(@as(u32, 7), record.texture_and_flags);
    try std.testing.expectEqual(@as(u32, 9), record.normal_index);
    try std.testing.expectEqual([4]f32{ 0.5, 0.25, 1, 0.75 }, record.tint);
    // Upright and square to the page: the image's x is the world's, its up the world's.
    try std.testing.expectEqual([4]f32{ 1, 0, 0, 1 }, record.axes);
    // Each flag with the largest index reads back alone, and solid is the flag over index 0.
    var flagged = data;
    flagged.filter = .nearest;
    flagged.unlit = true;
    const all = packTriangle(flagged, GpuQuad.index_mask, null);
    try std.testing.expectEqual(GpuQuad.index_mask | GpuQuad.nearest_bit | GpuQuad.unlit_bit, all.texture_and_flags);
    try std.testing.expectEqual(GpuQuad.no_normal_map, all.normal_index);
    try std.testing.expectEqual(GpuQuad.solid_bit, packTriangle(data, null, null).texture_and_flags);
}
