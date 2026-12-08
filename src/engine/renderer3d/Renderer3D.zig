//! The engine's 3D renderer: a frame drawn as meshes, depth-tested and shaded, into scene images it
//! owns; exposed and tonemapped onto whatever output it is handed.
//!
//! **It keeps what it draws, in groups**, as `Renderer2D` does. A group (`createGroup`) is one world's
//! drawables and how they look — its environment and clear color. A drawable — a mesh, a light — is
//! added to a
//! group, placed by a matrix (`math.Mat4f`, its entity's world placement) and reached by a handle
//! (`Drawable`): moved (`setTransform`), shown or hidden (`setVisible`), removed. Each is kept ready to
//! draw, so `render(…, group, …)` draws the group's visible drawables the camera sees, each submesh
//! culled by its own box, with nothing handed over that frame. The renderer must outlive the handles
//! into it.
//!
//! **And it draws what exists for one frame**: `drawMesh` and `drawLight` record a mesh or a light for
//! the next `render` alone, drawn with whichever group it draws and forgotten after it, on every path —
//! what an app's preview, a debug view or an editor's view of an authored scene draws; `drawLines`
//! records lines, drawn over the finished frame a constant number of pixels wide, hidden behind what is
//! nearer.
//!
//! **Handed its output each frame.** `render` takes any `RenderTarget` and sizes its scene images to it,
//! recreating them when it changes. The world is placed by the camera passed to `render` — any kind,
//! perspective or orthographic — left-handed, +y up, +z forward, in meters.
//!
//! A plain value (`init`/`deinit`): nothing of it points into itself, so it may be moved until something
//! keeps a pointer to it — a world borrowing it. Its passes are private.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const utils = @import("utils");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const Camera = @import("../camera/Camera.zig").Camera;
const AssetSet = @import("../assets/AssetSet.zig");
const ForwardPass = @import("ForwardPass.zig");
const ShadowPass = @import("ShadowPass.zig");
const BloomPass = @import("../render_parts/BloomPass.zig");
const PostPass = @import("PostPass.zig");
const LinesPass = @import("LinesPass.zig");
const SceneImages = @import("SceneImages.zig");
const Samplers = @import("Samplers.zig");
const Environment = @import("light/Environment.zig");
const Mesh = @import("mesh/Mesh.zig");
const MeshSet = @import("mesh/MeshSet.zig");
const Detail = @import("mesh/Detail.zig");
const DrawList = @import("DrawList.zig");
const ClusterList = @import("ClusterList.zig");
const Light = @import("light/Light.zig");
const LightSet = @import("light/LightSet.zig");

const Renderer3D = @This();

/// One world's drawables and how they look, reached by a handle: `createGroup`.
pub const Group = utils.SlotHandle(.render_group_3d);
/// A mesh drawn in a group — not the asset it draws (`asset.MeshHandle`).
pub const MeshHandle = MeshSet.Handle;
pub const LightHandle = LightSet.Handle;
/// A line `drawLines` draws: its two ends in the world, and its color.
pub const Line = LinesPass.Line;
/// How `render` colors surfaces: lit, or a debug view of what the level of detail drew (`setColoring`).
pub const Coloring = ForwardPass.Coloring;

/// Any drawable: what `setTransform`, `setVisible`, `transform` and `remove` take.
pub const Drawable = union(enum) {
    mesh: MeshHandle,
    light: LightHandle,
};

/// How a group looks.
const Look = struct {
    environment: Environment = .{},
    clear_color: math.Color = .{ .r = 0.1, .g = 0.1, .b = 0.1, .a = 1 },
};

allocator: std.mem.Allocator,
gpu: Gpu.Context,
/// What `drawMesh` and `drawLight` record, kept as a group of its own that no handle outside reaches,
/// so a drawable for one frame is resolved, culled and lit as a kept one is; emptied by every `render`.
frame_group: Group,
/// Created at the first `render`, at the output's size, and recreated when that changes.
scene: ?SceneImages = null,
groups: utils.SlotMap(.render_group_3d, Look),
meshes: MeshSet,
lights: LightSet,
samplers: Samplers = .{},
forward_pass: ForwardPass,
shadow_pass: ShadowPass,
/// The environment's bloom, its chain made the first time a frame blooms.
bloom_pass: BloomPass,
post_pass: PostPass,
lines_pass: LinesPass,
/// Where each pass records its time on the GPU, with `Options.measure` on a device that can time one.
pass_times: ?Gpu.PassTimes.Handle,
/// What each pass's cull keeps — the forward pass's clusters and triangles, then the shadow's — where
/// submeshes are drawn by their clusters on a device that counts (`Gpu.Limits.counters`).
counters: ?Gpu.Counters.Handle,
/// What the last `render` recorded.
counts: Counts = .{},
/// `Options.detail_pixels`.
detail_pixels: f32,
/// `setColoring`.
coloring: Coloring = .lit,

/// A pass of the renderer's frame, as `Stats` times it: the cull of each pass's clusters before it.
pub const Pass = enum { shadow_cull, shadow, forward_cull, forward, bloom, post, lines };

/// Each pass's slot of `pass_times`; bloom's chain a run after them.
const pass_slots = std.enums.EnumArray(Pass, u32).init(.{ .shadow_cull = 0, .shadow = 1, .forward_cull = 2, .forward = 3, .post = 4, .lines = 5, .bloom = 6 });
const pass_slot_count = 6 + BloomPass.max_passes;

/// What a frame cost: each pass's time on the GPU, and what its CPU recorded (`readStats`).
pub const Stats = struct {
    /// Each pass's time on the GPU in the newest measured frame that has finished — bloom's its whole
    /// chain's — `null` for a pass that frame did not run, and for every pass while none is measured:
    /// `Options.measure` off, a device that cannot time a pass (`Gpu.Limits.pass_times`), or no measured
    /// frame finished yet.
    gpu_times: std.enums.EnumArray(Pass, ?std.Io.Duration),
    /// That frame's number (`Gpu.Context.readPassTimes`), `null` while none is measured.
    gpu_frame: ?u64,
    /// What the GPU chose to draw by clusters in the newest finished frame, read a frame or more late
    /// as `gpu_times` are, whatever the measuring: `null` before one has finished, and where submeshes
    /// are not drawn by their clusters (`Options.clusters`, `Gpu.Limits.compute`, `mesh_shaders`) or the
    /// device does not
    /// count (`Gpu.Limits.counters`).
    clustered: ?Clustered,
    /// The last `render`'s scene and shadow: whatever the measuring.
    counts: Counts,
};

/// What a `render` recorded on the CPU.
/// The cut the GPU chose in one frame (`Stats.clustered`).
pub const Clustered = struct {
    /// That frame's number (`Gpu.Context.readCounters`).
    frame: u64,
    forward: Cut,
    /// Nothing without a shadowed sun.
    shadow: Cut,

    /// The clusters a pass drew, and their triangles.
    pub const Cut = struct {
        clusters: u32 = 0,
        triangles: u32 = 0,
    };
};

pub const Counts = struct {
    /// The scene's submeshes in view, each one draw at the level the camera chose, and those culled by
    /// their box.
    forward: Draws = .{},
    /// The shadow's casters, the same way; nothing without a shadowed sun.
    shadow: Draws = .{},
    /// The point lights shading the scene.
    point_lights: u32 = 0,
    /// The point lights listed across the view's clusters: how many a fragment shades, summed over
    /// the clusters.
    cluster_lights: u32 = 0,

    pub const Draws = struct {
        drawn: u32 = 0,
        culled: u32 = 0,
        /// The triangles of what was drawn, each at its level.
        triangles: u64 = 0,
        /// The submeshes in view drawn by their clusters, which the GPU chose: in neither `drawn` nor
        /// `triangles` — what it drew of them is `Stats.clustered`.
        clustered: u32 = 0,
        /// How many times a pipeline was bound, and a mesh's buffers.
        pipelines_bound: u32 = 0,
        meshes_bound: u32 = 0,
    };
};

pub const Options = struct {
    /// The sun's shadow map's side, in texels: the shadow distance's view spread over it, so more is
    /// sharper. Made the first time a frame is shadowed.
    shadow_map_size: u32 = 2048,
    /// Samples each pixel of the scene holds: at four, an edge is smoothed by the share of the pixel
    /// each surface covers, a masked material's cut edge too, at four times the scene's memory.
    samples: Gpu.Samples = .four,
    /// Record each pass's time on the GPU, for `readStats`. Where the device cannot time a pass
    /// (`Gpu.Limits.pass_times`) nothing is recorded and the times read `null`. One `render` a frame:
    /// a second in the same frame names its slots again, `error.PassTimesSlotRepeated`.
    measure: bool = false,
    /// How far a mesh's level of detail may stray from its full surface on the output, in pixels: each
    /// submesh is drawn at the coarsest level within it, where it is nearest the camera. At one pixel a
    /// change of level moves no edge visibly; more draws fewer triangles, and shows.
    detail_pixels: f32 = 1,
    /// Draw a submesh baked with clusters (`asset.MeshLayout.Cluster`) by its clusters, where the device
    /// has compute and mesh shaders (`Gpu.Limits.compute`, `mesh_shaders`): each frame the GPU chooses, cluster by cluster, the coarsest
    /// within `detail_pixels` and those in view, so a large mesh is fine near the camera and coarse far
    /// from it at once. `false` draws every submesh by its levels.
    clusters: bool = true,
};

/// What `init` fails with: the device's errors, out of memory among them.
pub const InitError = Gpu.Context.Error;
/// What adding to a group fails with: a removed or never-issued group, and out of memory.
pub const GroupError = std.mem.Allocator.Error || error{ HandleInvalid, HandleStale };
/// What `addMesh` fails with: the group, loading the mesh, and resolving its textures on the device.
pub const AddMeshError = GroupError || MeshSet.AddError;
/// What `addLight` fails with: the group, and a second directional light in it.
pub const AddLightError = GroupError || LightSet.AddError;
/// What `drawMesh` fails with: loading the mesh, and resolving its textures on the device.
pub const DrawMeshError = MeshSet.AddError;
/// What `drawLight` fails with: out of memory, and a second directional light drawn for the frame.
pub const DrawLightError = LightSet.AddError;
/// What `render` fails with: recording, an output in a format the post pass cannot write, and a
/// directional light drawn for the frame beside the group's own.
pub const RenderError = rendering.CommandBuffer.Error || error{ RenderTargetFormatUnsupported, DirectionalLightRepeated };

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context, options: Options) InitError!Renderer3D {
    const clusters = options.clusters and gpu.limits().compute and gpu.limits().mesh_shaders;
    var forward = try ForwardPass.init(allocator, gpu, options.samples, clusters);
    errdefer forward.deinit();
    var shadow = try ShadowPass.init(allocator, gpu, options.shadow_map_size, clusters);
    errdefer shadow.deinit();
    // Its first level is the scene thresholded: a 3D scene's color is already lit.
    var bloom = try BloomPass.init(allocator, gpu, SceneImages.color_format, null);
    errdefer bloom.deinit();
    var post = try PostPass.init(allocator, gpu);
    errdefer post.deinit();
    var lines = try LinesPass.init(allocator, gpu);
    errdefer lines.deinit();
    const pass_times: ?Gpu.PassTimes.Handle = if (options.measure and gpu.limits().pass_times) try gpu.createPassTimes(.{ .count = pass_slot_count }) else null;
    errdefer if (pass_times) |times| gpu.destroyPassTimes(times);
    const counters: ?Gpu.Counters.Handle = if (clusters and gpu.limits().counters) try gpu.createCounters(.{ .count = 4 }) else null;
    errdefer if (counters) |made| gpu.destroyCounters(made);
    var groups: utils.SlotMap(.render_group_3d, Look) = .init(allocator);
    errdefer groups.deinit();
    const frame_group = try groups.create(.{});
    return .{
        .allocator = allocator,
        .gpu = gpu,
        .frame_group = frame_group,
        .groups = groups,
        .meshes = .init(allocator),
        .lights = .init(allocator),
        .forward_pass = forward,
        .shadow_pass = shadow,
        .bloom_pass = bloom,
        .post_pass = post,
        .lines_pass = lines,
        .pass_times = pass_times,
        .counters = counters,
        .detail_pixels = options.detail_pixels,
    };
}

/// In reverse: the passes before the images they draw into. Every group and drawable still held goes too.
pub fn deinit(self: *Renderer3D) void {
    if (self.pass_times) |times| self.gpu.destroyPassTimes(times);
    if (self.counters) |counters| self.gpu.destroyCounters(counters);
    self.lights.deinit();
    self.meshes.deinit();
    self.groups.deinit();
    self.samplers.deinit(self.allocator, self.gpu);
    self.lines_pass.deinit();
    self.post_pass.deinit();
    self.bloom_pass.deinit();
    self.shadow_pass.deinit();
    self.forward_pass.deinit();
    if (self.scene) |scene| scene.destroy(self.gpu);
}

/// A new group, empty, lit by the default environment and cleared to a dark gray until its look is set.
pub fn createGroup(self: *Renderer3D) std.mem.Allocator.Error!Group {
    return self.groups.create(.{});
}

/// `group` gone, with every drawable in it. A stale handle is logged and ignored: this is a cleanup
/// path.
pub fn destroyGroup(self: *Renderer3D, group: Group) void {
    _ = self.groups.take(group) catch |err| {
        std.log.scoped(.engine).err("destroy of render group {f}: {t}", .{ group, err });
        return;
    };
    self.meshes.removeGroup(group);
    self.lights.removeGroup(group);
}

/// How `group` is lit and tonemapped from the next `render` — usually its scene's. Nothing for a
/// removed group.
pub fn setEnvironment(self: *Renderer3D, group: Group, environment: Environment) void {
    (self.groups.get(group) orelse return).environment = environment;
}

/// What shows wherever nothing is drawn in `group`, linear — usually its scene's. Nothing for a removed
/// group.
pub fn setClearColor(self: *Renderer3D, group: Group, color: math.Color) void {
    (self.groups.get(group) orelse return).clear_color = color;
}

/// How every group's surfaces are colored from the next `render` on: `.lit` by their materials and
/// lights, or a debug view of the level of detail — each triangle or each cluster a flat color of its
/// own, shaded by how squarely it faces along the view so its shape shows. A masked material is still
/// cut; lines, bloom and the tonemap are as lit.
pub fn setColoring(self: *Renderer3D, coloring: Coloring) void {
    self.coloring = coloring;
}

/// `mesh` drawn in `group` at `placement` — its entity's world placement — its asset loaded into
/// `assets` if it was not, which must hold it while it is drawn.
pub fn addMesh(self: *Renderer3D, group: Group, assets: *AssetSet, mesh: Mesh, placement: math.Mat4f) AddMeshError!MeshHandle {
    _ = try self.groups.validate(group);
    return self.meshes.add(self.gpu, &self.samplers, assets, group, mesh, placement);
}

/// `light` cast in `group` from `placement` — its entity's world placement: a directional light shines
/// along its +z, a point light from its position. `error.DirectionalLightRepeated` while `group` has a
/// directional light already.
pub fn addLight(self: *Renderer3D, group: Group, light: Light, placement: math.Mat4f) AddLightError!LightHandle {
    _ = try self.groups.validate(group);
    return self.lights.add(group, light, placement);
}

/// `mesh` drawn at `placement` by the next `render` alone, whichever group it draws, its asset loaded
/// into `assets` if it was not, which must hold it until then.
pub fn drawMesh(self: *Renderer3D, assets: *AssetSet, mesh: Mesh, placement: math.Mat4f) DrawMeshError!void {
    _ = try self.meshes.add(self.gpu, &self.samplers, assets, self.frame_group, mesh, placement);
}

/// `light` cast from `placement` by the next `render` alone. One directional light a frame:
/// `error.DirectionalLightRepeated` for another, and `render` refuses one beside its group's own.
pub fn drawLight(self: *Renderer3D, light: Light, placement: math.Mat4f) DrawLightError!void {
    _ = try self.lights.add(self.frame_group, light, placement);
}

/// `lines` drawn by the next `render` alone, each `width` pixels wide whatever its distance, over the
/// finished frame — its color as given, whatever the exposure and tonemap — and hidden behind what the
/// scene drew nearer.
pub fn drawLines(self: *Renderer3D, lines: []const Line, width: f32) std.mem.Allocator.Error!void {
    try self.lines_pass.add(lines, width);
}

/// What `drawMesh`, `drawLight` and `drawLines` recorded, forgotten.
fn discardFrame(self: *Renderer3D) void {
    self.meshes.removeGroup(self.frame_group);
    self.lights.removeGroup(self.frame_group);
    self.lines_pass.discard();
}

/// `drawable` moved, turned or scaled to `placement`, from the next `render`. Nothing for a removed one.
pub fn setTransform(self: *Renderer3D, drawable: Drawable, placement: math.Mat4f) void {
    switch (drawable) {
        .mesh => |handle| self.meshes.setTransform(handle, placement),
        .light => |handle| self.lights.setTransform(handle, placement),
    }
}

/// Where `drawable` is, as last handed over, or `null` once it is removed.
pub fn transform(self: *const Renderer3D, drawable: Drawable) ?math.Mat4f {
    return switch (drawable) {
        .mesh => |handle| self.meshes.transform(handle),
        .light => |handle| self.lights.transform(handle),
    };
}

/// `drawable` drawn or not, from the next `render`; it keeps its place either way. Nothing for a
/// removed one.
pub fn setVisible(self: *Renderer3D, drawable: Drawable, visible: bool) void {
    switch (drawable) {
        .mesh => |handle| self.meshes.setVisible(handle, visible),
        .light => |handle| self.lights.setVisible(handle, visible),
    }
}

/// `drawable` gone. A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *Renderer3D, drawable: Drawable) void {
    switch (drawable) {
        .mesh => |handle| self.meshes.remove(handle),
        .light => |handle| self.lights.remove(handle),
    }
}

/// Draw `group` through `camera` onto `output`, lit and tonemapped as its environment says, with what
/// was drawn for this frame — forgotten after, whether or not it succeeds. `error.HandleStale` for a
/// removed group. Anything recorded into `frame` after this lands on top.
pub fn render(self: *Renderer3D, frame: Frame, group: Group, camera: Camera, output: rendering.RenderTarget) RenderError!void {
    defer self.forward_pass.discard();
    defer self.shadow_pass.discard();
    // Every path, early returns and errors included: a draw left over is drawn again next frame.
    defer self.discardFrame();
    const look = try self.groups.validate(group);
    const size = try output.findSize(self.gpu);
    if (size.width == 0 or size.height == 0) return;
    const scene = try self.fitScene(size);
    const view_projection = camera.viewProjectionMatrix(size);
    const detail: Detail = .init(camera, size, self.detail_pixels);

    self.counts = .{};
    const kept_sun = self.lights.findSun(group);
    const frame_sun = self.lights.findSun(self.frame_group);
    if (kept_sun != null and frame_sun != null) return error.DirectionalLightRepeated;
    for ([_]Group{ group, self.frame_group }) |drawn| {
        self.counts.forward.culled += try self.meshes.draw(drawn, &self.forward_pass.list, if (self.forward_pass.clusters) |*list| list else null, view_projection, detail, .all);
        try self.lights.draw(drawn, &self.forward_pass);
    }
    self.counts.forward.drawn = @intCast(self.forward_pass.list.calls.items.len);
    self.counts.forward.triangles = self.forward_pass.list.countTriangles();
    self.counts.forward.clustered = if (self.forward_pass.clusters) |list| list.countInstances() else 0;
    self.counts.point_lights = @intCast(self.forward_pass.point_lights.items.len);
    // The sun's shadow, drawn before the scene that samples it.
    const shadow: ?ForwardPass.Shadow = if (kept_sun orelse frame_sun) |sun| shadowed: {
        const settings = sun.shadow orelse break :shadowed null;
        const sphere = ShadowPass.fitSphere(camera.frustumCorners(size, 0, settings.distance));
        // Casters as far again behind the sphere, toward the sun, still shadow into it.
        const light_view = ShadowPass.fitLightView(sphere, sun.forward, self.shadow_pass.size, settings.distance);
        // Each caster at the level the camera chose for it, so a surface never shadows itself with a
        // shape it is not drawn in.
        for ([_]Group{ group, self.frame_group }) |drawn| self.counts.shadow.culled += try self.meshes.draw(drawn, &self.shadow_pass.list, if (self.shadow_pass.clusters) |*list| list else null, light_view, detail, .casters);
        self.counts.shadow.drawn = @intCast(self.shadow_pass.list.calls.items.len);
        self.counts.shadow.triangles = self.shadow_pass.list.countTriangles();
        self.counts.shadow.clustered = if (self.shadow_pass.clusters) |list| list.countInstances() else 0;
        const map = try self.shadow_pass.render(frame, light_view, detail, self.findSlot(.shadow), self.findSlot(.shadow_cull), self.findCounted(2));
        self.counts.shadow.pipelines_bound = self.shadow_pass.list.bound.pipelines;
        self.counts.shadow.meshes_bound = self.shadow_pass.list.bound.meshes;
        break :shadowed .{
            .map = map,
            .view_projection = light_view,
            .texel = 2 * sphere.radius / @as(f32, @floatFromInt(self.shadow_pass.size)),
            .distance = settings.distance,
            .sampler = self.shadow_pass.sampler,
        };
    } else null;
    const environment = look.environment;
    try self.forward_pass.render(frame, .{
        .view = camera.viewMatrix(),
        .projection = camera.projectionMatrix(size),
        .view_projection = view_projection,
        .camera_position = camera.transform().position,
        .ambient = environment.ambient,
        .detail = detail,
        .coloring = self.coloring,
    }, shadow, .{ .scene = scene, .clear_color = look.clear_color }, self.findSlot(.forward), self.findSlot(.forward_cull), self.findCounted(0));
    self.counts.forward.pipelines_bound = self.forward_pass.list.bound.pipelines;
    self.counts.cluster_lights = @intCast(self.forward_pass.cluster_indices.items.len);
    self.counts.forward.meshes_bound = self.forward_pass.list.bound.meshes;
    // Bloom reads the lit scene; the post pass adds it before exposure.
    const bloom_timed: ?BloomPass.Timed = if (self.pass_times) |times| .{ .times = times, .first = pass_slots.get(.bloom) } else null;
    const bloom = if (environment.bloom) |settings| try self.bloom_pass.render(frame, scene.color, scene.size, settings, null, bloom_timed) else null;
    const output_format = switch (try output.findFormat(self.gpu)) {
        .color => |color| color,
        else => return error.RenderTargetFormatUnsupported,
    };
    try self.post_pass.render(frame, scene, output, output_format, environment, bloom, self.findSlot(.post));
    try self.lines_pass.render(frame, scene, output, output_format, view_projection, self.findSlot(.lines));
}

/// `pass`'s slot, while measuring.
fn findSlot(self: *const Renderer3D, pass: Pass) ?Gpu.PassTimes.Slot {
    const times = self.pass_times orelse return null;
    return .{ .times = times, .index = pass_slots.get(pass) };
}

/// Where a pass's cull counts what it keeps: `first` the forward pass's 0, the shadow's 2.
fn findCounted(self: *const Renderer3D, first: u32) ?ClusterList.Counted {
    return .{ .counters = self.counters orelse return null, .first = first };
}

/// What the frames cost: the newest measured frame's times on the GPU and the newest finished frame's
/// cut, each read without waiting, and what the last `render` recorded.
pub fn readStats(self: *const Renderer3D) Gpu.Context.Error!Stats {
    var stats: Stats = .{ .gpu_times = .initFill(null), .gpu_frame = null, .clustered = null, .counts = self.counts };
    if (self.counters) |counters| {
        var counted: [4]u32 = undefined;
        if (try self.gpu.readCounters(counters, &counted)) |frame| stats.clustered = .{
            .frame = frame,
            .forward = .{ .clusters = counted[0], .triangles = counted[1] },
            .shadow = .{ .clusters = counted[2], .triangles = counted[3] },
        };
    }
    const times = self.pass_times orelse return stats;
    var slots: [pass_slot_count]?std.Io.Duration = undefined;
    stats.gpu_frame = try self.gpu.readPassTimes(times, &slots) orelse return stats;
    for (std.enums.values(Pass)) |pass| {
        if (pass == .bloom) continue;
        stats.gpu_times.set(pass, slots[pass_slots.get(pass)]);
    }
    var bloom: ?std.Io.Duration = null;
    for (slots[pass_slots.get(.bloom)..]) |slot| if (slot) |time| {
        bloom = .fromNanoseconds((if (bloom) |sum| sum.nanoseconds else 0) + time.nanoseconds);
    };
    stats.gpu_times.set(.bloom, bloom);
    return stats;
}

/// The scene images at `size`, recreating them if the output has changed size. The replacements are
/// made before the old ones go, so a failure leaves the renderer drawing at the old size.
fn fitScene(self: *Renderer3D, size: math.Size2Du) !SceneImages {
    if (self.scene) |scene| {
        if (scene.size.eql(size)) return scene;
    }
    const replacement = try SceneImages.create(self.gpu, size, self.forward_pass.samples);
    if (self.scene) |old| old.destroy(self.gpu);
    self.scene = replacement;
    return replacement;
}
