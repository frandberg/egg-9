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

pub const Options = struct {
    /// The sun's shadow map's side, in texels: the shadow distance's view spread over it, so more is
    /// sharper. Made the first time a frame is shadowed.
    shadow_map_size: u32 = 2048,
    /// Samples each pixel of the scene holds: at four, an edge is smoothed by the share of the pixel
    /// each surface covers, a masked material's cut edge too, at four times the scene's memory.
    samples: Gpu.Samples = .four,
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
    var forward = try ForwardPass.init(allocator, gpu, options.samples);
    errdefer forward.deinit();
    var shadow = try ShadowPass.init(allocator, gpu, options.shadow_map_size);
    errdefer shadow.deinit();
    // Its first level is the scene thresholded: a 3D scene's color is already lit.
    var bloom = try BloomPass.init(allocator, gpu, SceneImages.color_format, null);
    errdefer bloom.deinit();
    var post = try PostPass.init(allocator, gpu);
    errdefer post.deinit();
    var lines = try LinesPass.init(allocator, gpu);
    errdefer lines.deinit();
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
    };
}

/// In reverse: the passes before the images they draw into. Every group and drawable still held goes too.
pub fn deinit(self: *Renderer3D) void {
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
    defer self.shadow_pass.list.discard();
    // Every path, early returns and errors included: a draw left over is drawn again next frame.
    defer self.discardFrame();
    const look = try self.groups.validate(group);
    const size = try output.findSize(self.gpu);
    if (size.width == 0 or size.height == 0) return;
    const scene = try self.fitScene(size);
    const view_projection = camera.viewProjectionMatrix(size);

    const kept_sun = self.lights.findSun(group);
    const frame_sun = self.lights.findSun(self.frame_group);
    if (kept_sun != null and frame_sun != null) return error.DirectionalLightRepeated;
    for ([_]Group{ group, self.frame_group }) |drawn| {
        try self.meshes.draw(drawn, &self.forward_pass.list, view_projection, .all);
        try self.lights.draw(drawn, &self.forward_pass);
    }
    // The sun's shadow, drawn before the scene that samples it.
    const shadow: ?ForwardPass.Shadow = if (kept_sun orelse frame_sun) |sun| shadowed: {
        const settings = sun.shadow orelse break :shadowed null;
        const sphere = ShadowPass.fitSphere(camera.frustumCorners(size, 0, settings.distance));
        // Casters as far again behind the sphere, toward the sun, still shadow into it.
        const light_view = ShadowPass.fitLightView(sphere, sun.forward, self.shadow_pass.size, settings.distance);
        for ([_]Group{ group, self.frame_group }) |drawn| try self.meshes.draw(drawn, &self.shadow_pass.list, light_view, .casters);
        break :shadowed .{
            .map = try self.shadow_pass.render(frame, light_view),
            .view_projection = light_view,
            .texel = 2 * sphere.radius / @as(f32, @floatFromInt(self.shadow_pass.size)),
            .distance = settings.distance,
            .sampler = self.shadow_pass.sampler,
        };
    } else null;
    const environment = look.environment;
    try self.forward_pass.render(frame, .{
        .view_projection = view_projection,
        .camera_position = camera.transform().position,
        .ambient = environment.ambient,
    }, shadow, .{ .scene = scene, .clear_color = look.clear_color });
    // Bloom reads the lit scene; the post pass adds it before exposure.
    const bloom = if (environment.bloom) |settings| try self.bloom_pass.render(frame, scene.color, scene.size, settings, null) else null;
    const output_format = switch (try output.findFormat(self.gpu)) {
        .color => |color| color,
        else => return error.RenderTargetFormatUnsupported,
    };
    try self.post_pass.render(frame, scene, output, output_format, environment, bloom);
    try self.lines_pass.render(frame, scene, output, output_format, view_projection);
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
