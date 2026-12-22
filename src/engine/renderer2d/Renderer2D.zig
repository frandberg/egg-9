//! The engine's 2D renderer: a frame drawn as tiled background layers, then depth-sorted sprites,
//! into scene images it owns; lit, bloomed and tonemapped onto whatever output it is handed; then a
//! screen layer over that, in the output's pixels.
//!
//! **It keeps what it draws, in groups.** A group (`createGroup`) is one world's drawables and how
//! they look — its environment, clear color and backdrops. A drawable — a sprite, a text, a shape, a
//! light, a tilemap — is added to a group, placed by a matrix (`math.Mat4f`, its entity's placement)
//! and reached by a handle (`Drawable`): moved (`setTransform`), shown or hidden (`setVisible`), a
//! sprite's frame (`setFrame`), a text's string (`setString`), removed. Each is kept ready to draw,
//! resolved when it changes, so `render(…, group, …)` draws the group's visible drawables the camera
//! sees with nothing handed over that frame. The renderer must outlive the handles into it.
//!
//! **And it draws what it is handed for one frame.** `drawBackground`, `draw` (quads),
//! `drawTriangle`, `lines`, `drawLight` and `drawScreen` record for the next `render`, which draws them over the group's at an
//! equal depth and forgets them: a debug view, an editor's view of a scene, an app's own quads.
//!
//! **Handed its output each frame.** `render` takes any `RenderTarget` — a window's surface, an
//! offscreen image — and the renderer sizes its scene images to it, recreating them when it changes.
//! There is no `resize` to call and no event to forward. The world is placed by the camera passed to
//! `render` — an orthographic one, the kind a 2D renderer draws through — in world units with y up;
//! the screen layer by the output's pixels.
//!
//! **How a group is lit is its environment** (`setEnvironment`), usually its scene's
//! (`scene2d.Settings.environment`); at its defaults the frame is drawn unlit and untonemapped.
//!
//! A plain value (`init`/`deinit`); nothing of it points into itself, so it may be moved until
//! something keeps a pointer to it — a world borrowing it. Its passes are private: an app wanting a
//! different frame writes a different renderer on the same interfaces (`Gpu.Context`, `Frame`,
//! `CommandBuffer`).

const std = @import("std");
const shader_code = @import("../render_parts/shader_code.zig");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const BackgroundPass = @import("BackgroundPass.zig");
const SpritePass = @import("SpritePass.zig");
const PostPass = @import("PostPass.zig");
const SceneImages = @import("SceneImages.zig");
const SilhouettePass = @import("SilhouettePass.zig");
const Camera = @import("../camera/Camera.zig").Camera;
const Environment = @import("light/Environment.zig");
const LightPass = @import("LightPass.zig");
const BloomPass = @import("../render_parts/BloomPass.zig");
const screen_space = @import("screen/screen.zig");
const utils = @import("utils");
const AssetSet = @import("../assets/AssetSet.zig");
const SpriteSet = @import("sprite/SpriteSet.zig");
const TextSet = @import("text/TextSet.zig");
const ShapeSet = @import("shape/ShapeSet.zig");
const LightSet = @import("light/LightSet.zig");
const TilemapSet = @import("tilemap/TilemapSet.zig");
const PartSet = @import("rig/PartSet.zig");
const Sprite = @import("sprite/Sprite.zig");
const Text = @import("text/Text.zig");
const Shape = @import("shape/Shape.zig");
const Light = @import("light/Light.zig");
const Tilemap = @import("tilemap/Tilemap.zig");

const Renderer2D = @This();

/// One world's drawables and how they look, reached by a handle: `createGroup`.
pub const Group = utils.SlotHandle(.render_group_2d);
pub const SpriteHandle = SpriteSet.Handle;
pub const TextHandle = TextSet.Handle;
pub const ShapeHandle = ShapeSet.Handle;
pub const LightHandle = LightSet.Handle;
pub const TilemapHandle = TilemapSet.Handle;
/// A rig's figure of parts in the renderer (`addRig`).
pub const RigHandle = PartSet.Handle;
/// A part a rig can draw: a sprite of an atlas, by name — its rectangle, or a mesh of its image — or a
/// shape in one color (`asset.Rig.Shape`).
pub const RigPart = PartSet.Part;
/// A rig's part drawn from a sprite (`RigPart.sprite`).
pub const RigSpritePart = PartSet.SpritePart;
/// A rig's mesh part's triangles over its sprite's image (`RigSpritePart.mesh`).
pub const RigMesh = PartSet.Mesh;
/// A rig's part as posed: which part, its tint, its matrix — or a mesh part's vertices — in the rig's
/// frame, and the silhouette it is drawn in (`poseRig`).
pub const RigPartPose = PartSet.PartPose;
/// Parts of a rig drawn as one shape: flat together, outlined round the whole, shaded, edged, toned and
/// shadowed as it says, and composited among the rig's other parts in their order (`addRig`); a posed
/// part names its own as a `RigSilhouette.Membership`.
pub const RigSilhouette = PartSet.Silhouette;
/// What of a rig's silhouette each pose sets: its light (`poseRig`).
pub const RigSilhouettePose = PartSet.Silhouette.Pose;

/// Any drawable: what `setTransform`, `setVisible`, `transform` and `remove` take.
pub const Drawable = union(enum) {
    sprite: SpriteHandle,
    text: TextHandle,
    shape: ShapeHandle,
    light: LightHandle,
    tilemap: TilemapHandle,
    rig: RigHandle,
};

/// How a group looks, and the backdrops behind it.
const Look = struct {
    environment: Environment = .{},
    clear_color: math.Color = .{ .r = 0.1, .g = 0.1, .b = 0.1, .a = 1 },
    backdrops: std.ArrayList(BackgroundLayer) = .empty,
};

allocator: std.mem.Allocator,
gpu: Gpu.Context,
formats: SceneImages.Formats,
/// Created at the first `render`, at the output's size, and recreated when that changes.
scene: ?SceneImages = null,
groups: utils.SlotMap(.render_group_2d, Look),
sprites: SpriteSet,
texts: TextSet,
shapes: ShapeSet,
lights: LightSet,
tilemaps: TilemapSet,
rigs: PartSet,
/// The light the scene is multiplied by: the ambient, and every light added. Made the first time a
/// frame is lit, at the scene's size, and remade with it — an unlit renderer never has one.
light_image: ?LightImage = null,
background_pass: BackgroundPass,
sprite_pass: SpritePass,
post_pass: PostPass,
/// The frame's lights, drawn into `light_image` when the environment has an ambient.
light_pass: LightPass,
/// The environment's bloom, its chain made the first time a frame blooms.
bloom_pass: BloomPass,
/// The screen layer: quads placed in the output's pixels, drawn onto it after the post pass — a HUD.
/// Nothing the post pass does to the scene — light, bloom, exposure, the tonemap — reaches it.
// A second pass, not a second `render` of `sprites`: a pass writes its frame slot's buffer from the
// start each time, so it renders once a frame.
screen_pass: SpritePass,
/// The frame's rig silhouettes, drawn into images of their own before the sprites composite them.
silhouette_pass: SilhouettePass,

/// A textured, solid or distance-field quad: what `draw` and `drawScreen` take.
pub const Quad = SpritePass.Quad;
/// A textured or solid triangle, placed corner by corner, its texture coordinates any three points:
/// what `drawTriangle` takes.
pub const Triangle = SpritePass.Triangle;
/// A tiled, parallax-scrolled background layer: what `drawBackground` takes.
pub const BackgroundLayer = BackgroundPass.Layer;
/// A point light in the world: what `drawLight` takes, usually made by `light.Light.placeAt`.
pub const PointLight = LightPass.PointLight;
/// Lines, polylines and arrows at one width and depth, drawn as solid quads: what `lines` returns.
pub const Lines = @import("Lines.zig");

pub const Options = struct {
    /// The scene images' formats: linear `r16g16b16a16_sfloat` color and a depth buffer by default.
    formats: SceneImages.Formats = .{},
    /// The sprite buffer's starting capacity, in quads. It doubles whenever a frame needs more.
    max_quads: u32 = 1024,
    /// The triangle buffer's starting capacity, in triangles — a rig's mesh parts, `drawTriangle`. It
    /// doubles whenever a frame needs more.
    max_triangles: u32 = 1024,
};

/// What `init` fails with: the device's errors, and a sprite capacity of no quads or no triangles.
pub const InitError = SpritePass.InitError;
/// What adding to a group fails with: a removed or never-issued group, and out of memory.
pub const GroupError = std.mem.Allocator.Error || error{ HandleInvalid, HandleStale };
/// What `addSprite` fails with: the group, and finding the sprite in its atlas or texture.
pub const AddSpriteError = GroupError || SpriteSet.AddError;
/// What `addText` fails with: the group, loading the font, and a string that is not UTF-8.
pub const AddTextError = GroupError || TextSet.AddError;
/// What `addTilemap` fails with: the group, and building the map's quads.
pub const AddTilemapError = GroupError || TilemapSet.AddError;
/// What adding a rig or a rig's part fails with: its group, finding each part's sprite, and a shape
/// that is not whole.
pub const AddRigError = GroupError || PartSet.AddError;
/// What `setString` fails with. See `TextSet.SetStringError`.
pub const SetStringError = TextSet.SetStringError;

/// What `render` fails with: recording, and an output in a format the post pass cannot write.
pub const RenderError = rendering.CommandBuffer.Error || error{RenderTargetFormatUnsupported};

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context, options: Options) InitError!Renderer2D {
    // The first pass into the scene, so it is the one that clears.
    // Cleared to `clear_color`, set at each `render`.
    var background = try BackgroundPass.init(allocator, gpu, options.formats, .{
        .clear_color = .{ .float = .{ 0, 0, 0, 1 } },
    });
    errdefer background.deinit();

    // Loads what the background drew; clears only depth.
    var sprites = try SpritePass.init(allocator, gpu, .{
        .max_quads = options.max_quads,
        .max_triangles = options.max_triangles,
        .clear_color = null,
    });
    errdefer sprites.deinit();

    // Over what the post pass wrote: it loads the output and has no depth. A HUD is a handful of
    // quads, and the buffer grows if one is not.
    var screen = try SpritePass.init(allocator, gpu, .{ .max_quads = 64, .max_triangles = 64, .clear_color = null });
    errdefer screen.deinit();

    var silhouettes = try SilhouettePass.init(allocator, gpu);
    errdefer silhouettes.deinit();

    var post = try PostPass.init(allocator, gpu);
    errdefer post.deinit();

    var lights = try LightPass.init(allocator, gpu);
    errdefer lights.deinit();

    // Its first level is the lit scene: times the light image, except under the unlit mask.
    var bloom = try BloomPass.init(allocator, gpu, LightPass.image_format, shader_code.embed("bloom_down_lit_frag"));
    errdefer bloom.deinit();

    return .{
        .allocator = allocator,
        .gpu = gpu,
        .formats = options.formats,
        .groups = .init(allocator),
        .sprites = .init(allocator),
        .texts = .init(allocator),
        .shapes = .init(allocator),
        .lights = .init(allocator),
        .tilemaps = .init(allocator),
        .rigs = .init(allocator),
        .background_pass = background,
        .sprite_pass = sprites,
        .post_pass = post,
        .screen_pass = screen,
        .silhouette_pass = silhouettes,
        .light_pass = lights,
        .bloom_pass = bloom,
    };
}

/// In reverse: the passes before the images they use. Every group and drawable still held goes too.
pub fn deinit(self: *Renderer2D) void {
    self.tilemaps.deinit();
    self.rigs.deinit();
    self.lights.deinit();
    self.shapes.deinit();
    self.texts.deinit();
    self.sprites.deinit();
    var groups = self.groups.iterator();
    while (groups.next()) |group| group.value.backdrops.deinit(self.allocator);
    self.groups.deinit();
    self.bloom_pass.deinit();
    self.light_pass.deinit();
    if (self.light_image) |image| self.gpu.destroyOffscreenTarget(image.target);
    self.silhouette_pass.deinit();
    self.screen_pass.deinit();
    self.post_pass.deinit();
    self.sprite_pass.deinit();
    self.background_pass.deinit();
    if (self.scene) |scene| scene.destroy(self.gpu);
}

/// A new group, empty, unlit, cleared to a dark gray until its look is set.
pub fn createGroup(self: *Renderer2D) std.mem.Allocator.Error!Group {
    return self.groups.create(.{});
}

/// `group` gone, with every drawable in it. A stale handle is logged and ignored: this is a cleanup
/// path.
pub fn destroyGroup(self: *Renderer2D, group: Group) void {
    var look = self.groups.take(group) catch |err| {
        std.log.scoped(.engine).err("destroy of render group {f}: {t}", .{ group, err });
        return;
    };
    look.backdrops.deinit(self.allocator);
    self.sprites.removeGroup(group);
    self.texts.removeGroup(group);
    self.shapes.removeGroup(group);
    self.lights.removeGroup(group);
    self.tilemaps.removeGroup(group);
    self.rigs.removeGroup(group);
}

/// How `group` is lit and tonemapped from the next `render` — usually its scene's
/// (`scene2d.Settings.environment`). The defaults draw it unlit, exactly. Nothing for a removed group.
pub fn setEnvironment(self: *Renderer2D, group: Group, environment: Environment) void {
    (self.groups.get(group) orelse return).environment = environment;
}

/// What shows wherever no backdrop covers `group`, linear — usually its scene's
/// (`scene2d.Settings.clear_color`). Nothing for a removed group.
pub fn setClearColor(self: *Renderer2D, group: Group, color: math.Color) void {
    (self.groups.get(group) orelse return).clear_color = color;
}

/// `layer` behind everything in `group`, in front of the backdrops added before it.
/// `error.HandleStale` for a removed group.
pub fn addBackdrop(self: *Renderer2D, group: Group, layer: BackgroundLayer) GroupError!void {
    try (try self.groups.validate(group)).backdrops.append(self.allocator, layer);
}

/// `sprite` drawn in `group` at `placement` — its entity's world placement, or its placement in
/// points from its anchor on the screen layer — its atlas or texture loaded into `assets` if it was
/// not, which must hold it while the sprite is drawn. Shows an atlas sprite's own frame, or the whole
/// texture. Errors as `sprite.resolve`'s: a name the atlas lacks is `error.AtlasSpriteUnknown`, logged
/// with the name.
pub fn addSprite(self: *Renderer2D, group: Group, assets: *AssetSet, sprite: Sprite, placement: math.Mat4f, space: screen_space.Space) AddSpriteError!SpriteHandle {
    _ = try self.groups.validate(group);
    return self.sprites.add(assets, group, sprite, placement, space);
}

/// `text` written in `group` at `placement`, as a sprite is placed, its font loaded into `assets` if
/// it was not, which must hold it while the text is drawn. Codepoints the font lacks are logged once
/// here. Errors: the font's load, and `error.InvalidUtf8`.
pub fn addText(self: *Renderer2D, group: Group, assets: *AssetSet, text: Text, placement: math.Mat4f, space: screen_space.Space) AddTextError!TextHandle {
    _ = try self.groups.validate(group);
    return self.texts.add(assets, group, text, placement, space);
}

/// `shape` drawn in `group` at `placement`, as a sprite is placed.
pub fn addShape(self: *Renderer2D, group: Group, shape: Shape, placement: math.Mat4f, space: screen_space.Space) GroupError!ShapeHandle {
    _ = try self.groups.validate(group);
    return self.shapes.add(group, shape, placement, space);
}

/// `light` cast in `group` from `placement`, in the world. It lights only a group whose environment
/// has an ambient.
pub fn addLight(self: *Renderer2D, group: Group, light: Light, placement: math.Mat4f) GroupError!LightHandle {
    _ = try self.groups.validate(group);
    return self.lights.add(group, light, placement);
}

/// `tilemap`'s tiles drawn in `group` at `placement`, in the world, its map and the atlases its
/// palette names loaded into `assets` if they were not, which must hold them while it is drawn.
/// Errors as `tilemap.buildQuads`'s.
pub fn addTilemap(self: *Renderer2D, group: Group, assets: *AssetSet, tilemap: Tilemap, placement: math.Mat4f) AddTilemapError!TilemapHandle {
    _ = try self.groups.validate(group);
    return self.tilemaps.add(assets, group, tilemap, placement);
}

/// A rig's figure added to `group` at `placement` — its entity's — drawing none of `parts` until posed
/// (`poseRig`), their atlases loaded into `assets`, and the parts a pose names members of one of
/// `silhouettes` drawn as it (copied; at most 256, each of at most 255 members). Drawn unlit, flat: a
/// silhouette is not lit by the group's lights nor shaded by its parts' normal maps. A sprite an atlas
/// lacks is `error.AtlasSpriteUnknown`, and a mesh part's sprite trimmed or rotated in its atlas
/// `error.RigMeshSpriteTrimmed`, each logged with the name; a shape part that is not whole is refused by
/// `asset.Rig.Shape.validate`'s error.
pub fn addRig(self: *Renderer2D, group: Group, assets: *AssetSet, parts: []const RigPart, silhouettes: []const RigSilhouette, placement: math.Mat4f) AddRigError!RigHandle {
    _ = try self.groups.validate(group);
    return self.rigs.add(assets, group, parts, silhouettes, placement);
}

/// `part` added to the rig, at the index it returns — a part the rig's file does not name, a weapon the
/// game hands it. Errors as `addRig`'s. Nothing for a removed rig.
pub fn addRigPart(self: *Renderer2D, rig: RigHandle, assets: *AssetSet, part: RigPart) PartSet.AddError!u16 {
    return self.rigs.addPart(rig, assets, part);
}

/// The rig drawing `poses` from the next `render`, in their order at its depth, the first behind: what
/// its rig system posed, each region part's matrix or mesh part's vertices in the rig's frame, which
/// the rig's placement takes into the world (`setTransform`) — a mesh's triangles in its order — each
/// silhouette's member at most one of them, and each of its silhouettes as `silhouettes` says, one per
/// silhouette it was added with. The vertices are copied. Nothing for a removed rig.
pub fn poseRig(self: *Renderer2D, rig: RigHandle, poses: []const RigPartPose, silhouettes: []const RigSilhouettePose) std.mem.Allocator.Error!void {
    return self.rigs.pose(rig, poses, silhouettes);
}

/// `drawable` moved, turned or scaled to `placement`, from the next `render`. Nothing for a removed
/// one.
pub fn setTransform(self: *Renderer2D, drawable: Drawable, placement: math.Mat4f) void {
    switch (drawable) {
        .sprite => |handle| self.sprites.setTransform(handle, placement),
        .text => |handle| self.texts.setTransform(handle, placement),
        .shape => |handle| self.shapes.setTransform(handle, placement),
        .light => |handle| self.lights.setTransform(handle, placement),
        .tilemap => |handle| self.tilemaps.setTransform(handle, placement),
        .rig => |handle| self.rigs.setTransform(handle, placement),
    }
}

/// Where `drawable` is, as last handed over, or `null` once it is removed.
pub fn transform(self: *const Renderer2D, drawable: Drawable) ?math.Mat4f {
    return switch (drawable) {
        .sprite => |handle| self.sprites.transform(handle),
        .text => |handle| self.texts.transform(handle),
        .shape => |handle| self.shapes.transform(handle),
        .light => |handle| self.lights.transform(handle),
        .tilemap => |handle| self.tilemaps.transform(handle),
        .rig => |handle| self.rigs.transform(handle),
    };
}

/// The depth at which `drawable` covers `point` in the world, as it is drawn — a sprite its frame's
/// rectangle, transparent texels too; a text its glyphs' boxes; a shape its disc or its outline's band;
/// a rig its region parts' rectangles and its mesh parts' triangles — or `null` where it does not, or
/// is hidden, on the screen layer, or removed. Lights and tilemaps cover nothing. What picking a drawable in the world asks (`World2D.pick`).
pub fn findDepthAt(self: *const Renderer2D, drawable: Drawable, point: math.Vec2f) ?f32 {
    return switch (drawable) {
        .sprite => |handle| self.sprites.findDepthAt(handle, point),
        .text => |handle| self.texts.findDepthAt(handle, point),
        .shape => |handle| self.shapes.findDepthAt(handle, point),
        .rig => |handle| self.rigs.findDepthAt(handle, point),
        .light, .tilemap => null,
    };
}

/// `drawable` drawn or not, from the next `render`; it keeps its place either way. Nothing for a
/// removed one.
pub fn setVisible(self: *Renderer2D, drawable: Drawable, visible: bool) void {
    switch (drawable) {
        .sprite => |handle| self.sprites.setVisible(handle, visible),
        .text => |handle| self.texts.setVisible(handle, visible),
        .shape => |handle| self.shapes.setVisible(handle, visible),
        .light => |handle| self.lights.setVisible(handle, visible),
        .tilemap => |handle| self.tilemaps.setVisible(handle, visible),
        .rig => |handle| self.rigs.setVisible(handle, visible),
    }
}

/// `drawable` gone. A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *Renderer2D, drawable: Drawable) void {
    switch (drawable) {
        .sprite => |handle| self.sprites.remove(handle),
        .text => |handle| self.texts.remove(handle),
        .shape => |handle| self.shapes.remove(handle),
        .light => |handle| self.lights.remove(handle),
        .tilemap => |handle| self.tilemaps.remove(handle),
        .rig => |handle| self.rigs.remove(handle),
    }
}

/// The sprite showing frame `frame` of its atlas from the next `render` — what its animator says —
/// `mirrored` left to right in the sprite's own frame, under whatever its placement does; nothing for
/// a frame the atlas lacks. Nothing for a removed sprite, or one that is a whole texture.
pub fn setFrame(self: *Renderer2D, sprite: SpriteHandle, frame: u32, mirrored: bool) void {
    self.sprites.setFrame(sprite, frame, mirrored);
}

/// The sprite multiplied by `tint` from the next `render`: white draws it as it is; a game flashes a
/// sprite it hit red and back. Nothing for a removed sprite.
pub fn setTint(self: *Renderer2D, sprite: SpriteHandle, tint: math.Color) void {
    self.sprites.setTint(sprite, tint);
}

/// The text writing `string` from the next `render` — a score, a counter. `error.CapacityExceeded`
/// for a string longer than a `Text` holds and `error.InvalidUtf8` for one that is not text, the old
/// one kept either way; `error.HandleStale` for a removed text.
pub fn setString(self: *Renderer2D, text: TextHandle, string: []const u8) SetStringError!void {
    try self.texts.setString(text, string);
}

/// Record a quad for the next `render`, in the world, over what the group draws at its depth.
/// Nothing is kept past that `render`.
pub fn draw(self: *Renderer2D, quad: Quad) std.mem.Allocator.Error!void {
    try self.sprite_pass.draw(quad);
}

/// Record a triangle for the next `render`, in the world, sorted among the quads by its depth and
/// `sort_order` and drawn over what the group draws at its depth. Nothing is kept past that `render`.
pub fn drawTriangle(self: *Renderer2D, triangle: Triangle) std.mem.Allocator.Error!void {
    try self.sprite_pass.drawTriangle(triangle);
}

/// Record a light for the next `render`. It lights only a frame whose environment has an ambient; an
/// unlit frame drops it.
pub fn drawLight(self: *Renderer2D, light: PointLight) std.mem.Allocator.Error!void {
    try self.light_pass.draw(light);
}

/// Record a quad for the next `render`'s screen layer: placed in pixels of the output, from its
/// bottom-left corner with y up — the world's orientation, so sprites and text are placed alike —
/// drawn over everything the camera sees, whatever the camera does. `transform.position.z` and `sort_order`
/// order screen quads among themselves, farthest first, as in the world; there is no depth test.
/// `renderer2d.screen` places things against the output's corners and edges.
pub fn drawScreen(self: *Renderer2D, quad: Quad) std.mem.Allocator.Error!void {
    try self.screen_pass.draw(quad);
}

/// Lines drawn through this renderer at `style`'s width and depth, recorded for the next `render`
/// as `draw` records quads.
pub fn lines(self: *Renderer2D, style: Lines.Style) Lines {
    return .{ .renderer = self, .style = style };
}

/// Record a background layer for the next `render`, in front of the group's backdrops and the layers
/// already recorded, and behind every quad.
pub fn drawBackground(self: *Renderer2D, layer: BackgroundLayer) std.mem.Allocator.Error!void {
    try self.background_pass.draw(layer);
}

/// Draw `group` — its backdrops, tiles, shapes, texts, sprites and lights, lit and tonemapped as it
/// says — and this frame's recorded draws through `camera`, onto `output`, and the screen layer over
/// it, its drawables placed at `content_scale` pixels to the point (`WindowSystem.Canvas.contentScale`).
/// `error.HandleStale` for a removed group.
///
/// Anything recorded into `frame` after this lands on top — command buffers are submitted in the
/// order they were vended — which is how an overlay (a debug UI) draws to the same output.
///
/// What was recorded is dropped on every path, as after drawing: an output with no area (a
/// minimized window) draws nothing, and a frame that fails leaves nothing for the next.
pub fn render(self: *Renderer2D, frame: Frame, group: Group, camera: Camera, output: rendering.RenderTarget, content_scale: f32) RenderError!void {
    // A pass that rendered has forgotten its draws already; one that never ran would keep them, and
    // the next frame would draw them again beside its own.
    defer self.discard();

    const look = try self.groups.validate(group);
    const size = try output.findSize(self.gpu);
    if (size.width == 0 or size.height == 0) return;
    const scene = try self.fitScene(size);
    // What the passes need of the camera, asked once: whatever its kind, a matrix to draw and cull
    // by, and the map a background's pixels take back into the world.
    const view_projection = camera.viewProjectionMatrix(size);
    const ndc_to_world = camera.ndcToWorld(size);

    // The group's drawables, handed to the passes as they are kept: tiles, shapes, texts, sprites, rigs —
    // the order equal depths tie by — then lights.
    const view: screen_space.View = .{ .size = size, .content_scale = content_scale };
    try self.tilemaps.draw(group, &self.sprite_pass);
    try self.shapes.draw(group, &self.sprite_pass, &self.screen_pass, view);
    try self.texts.draw(group, &self.sprite_pass, &self.screen_pass, view);
    try self.sprites.draw(group, &self.sprite_pass, &self.screen_pass, view);
    self.silhouette_pass.begin(size);
    try self.rigs.draw(group, &self.sprite_pass, &self.silhouette_pass, .{ .view_projection = view_projection, .size = size, .content_scale = content_scale });
    try self.lights.draw(group, &self.light_pass);

    // Each records its own command buffer, and the order is the dependency: the sprites composite
    // over the background, the lights and bloom read the scene, the post pass samples them all, and
    // the screen layer lands on what it wrote.
    const environment = look.environment;
    self.background_pass.clear_color = .{ .float = look.clear_color.toArray() };
    try self.background_pass.render(frame, ndc_to_world, scene, look.backdrops.items);
    // The silhouettes before the sprites that composite them.
    const silhouettes = try self.silhouette_pass.render(frame);
    try self.sprite_pass.render(frame, view_projection, .{
        .color = scene.colorTarget(),
        .color_format = self.formats.color,
        .depth = scene.depthTarget(),
        .depth_format = self.formats.depth,
        .lit = .{ .mask = .{ .offscreen = scene.mask }, .normals = .{ .offscreen = scene.normals } },
        .silhouettes = silhouettes,
        .size = scene.size,
    });
    // Lit, the scene is multiplied by a light image the post pass samples; unlit, there is none.
    const light: ?Gpu.OffscreenTarget.Handle = if (environment.ambient) |ambient| lit: {
        const image = try self.fitLightImage(size);
        try self.light_pass.render(frame, view_projection, image, scene.normals, size, ambient);
        break :lit image;
    } else null;
    // Bloom reads the lit scene, so it follows the light; the post pass adds it before exposure.
    const bloom = if (environment.bloom) |settings| try self.bloom_pass.render(frame, scene.color, scene.size, settings, if (light) |lit| .{ lit, scene.mask } else null, null) else null;
    const output_format = switch (try output.findFormat(self.gpu)) {
        .color => |color| color,
        else => return error.RenderTargetFormatUnsupported,
    };
    try self.post_pass.render(frame, scene, output, output_format, environment, light, bloom);
    try self.screen_pass.render(frame, screen_space.makeCamera(size).viewProjectionMatrix(size), .{
        .color = output,
        .color_format = output_format,
        .size = size,
        // An sRGB output encodes on write, as the post pass relies on; any other must be encoded here.
        .encode_srgb = !output_format.isSrgb(),
    });
}

/// Drops what every pass has recorded.
fn discard(self: *Renderer2D) void {
    self.background_pass.discard();
    self.sprite_pass.discard();
    self.silhouette_pass.discard();
    self.light_pass.discard();
    self.screen_pass.discard();
}

const LightImage = struct {
    target: Gpu.OffscreenTarget.Handle,
    size: math.Size2Du,
};

/// The light image at `size`, made or remade as the scene images are.
fn fitLightImage(self: *Renderer2D, size: math.Size2Du) !Gpu.OffscreenTarget.Handle {
    if (self.light_image) |image| {
        if (image.size.eql(size)) return image.target;
    }
    const replacement = try self.gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = LightPass.image_format }, .sampled = true });
    if (self.light_image) |old| self.gpu.destroyOffscreenTarget(old.target);
    self.light_image = .{ .target = replacement, .size = size };
    return replacement;
}

/// The scene images at `size`, recreating them if the output has changed size.
// The replacements are built before the old ones are destroyed, so a failure leaves the renderer
// drawing at the old size. The old ones are freed once the frames drawing into them finish.
fn fitScene(self: *Renderer2D, size: math.Size2Du) !SceneImages {
    if (self.scene) |scene| {
        if (scene.size.eql(size)) return scene;
    }
    const replacement = try SceneImages.create(self.gpu, size, self.formats);
    if (self.scene) |old| old.destroy(self.gpu);
    self.scene = replacement;
    return replacement;
}
