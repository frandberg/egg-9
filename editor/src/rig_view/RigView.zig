//! A rig document seen: the rig drawn as the game draws it — its shapes, sprites and silhouettes, by a
//! `Renderer2D` of the view's own through the engine's own hand-off (`engine.RigFigure`) — at rest
//! or in its test pose, over its reference images, with its bones drawn on it as lines from joint to
//! end, the selected one's joint and end as handles; and in a corner the figure at about the size the
//! game shows it and as a black silhouette. Its camera pans and zooms as the 2D view's does.
//!
//! **Its own renderer and viewport**, not the scene view's: a renderer draws one output a frame (its
//! passes write their frame slot's buffers from the start each time), and the rig is shown beside the
//! scene, in a tab of its own. A second renderer draws the previews, for the same reason.
//!
//! **The rig is made again only when it changes** — its file's bytes hashed each frame — and posed
//! every frame through a `rig2d.RigSet`: the test pose's turns and moves as the bones' overrides, its
//! reaches as the ik constraints' targets, which the engine's solver bends the chains to. A rig the
//! engine would refuse keeps the last one drawn, the reason shown.
//!
//! **Its units are the rig's pixels**: the figure is placed scaled by its `pixels_per_unit`, so the
//! world the camera sees, a bone's place and a drag's point are all in the numbers the file holds.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const RigDocument = @import("../rig_document/RigDocument.zig");
const picking = @import("picking.zig");
const framing = @import("../scene_view2d/framing.zig");
const theme = @import("../ui/theme.zig");

const ig = imgui.ig;
const Viewport = imgui.Viewport;
const math = engine.math;
const rig2d = engine.rig2d;
const Renderer2D = engine.renderer2d.Renderer2D;
const Rig = engine.asset.Rig;

const RigView = @This();

/// Screen pixels per rig pixel before anything is framed, and what the zoom range is relative to.
const default_scale: f32 = 3;
/// How far from a handle, or a bone with no shape, a press still takes it, in screen points.
const reach_points: f32 = 7;
/// How far apart two clicks may be and still be one place, cycling through what is under it.
const again_points: f32 = 4;

const bone_color: u32 = 0xB0F0F0F0;
const bone_dim: u32 = 0x60F0F0F0;
const ruler_color: u32 = 0xC060D0F0;

allocator: std.mem.Allocator,
renderer: Renderer2D,
look: Renderer2D.Group,
preview_renderer: Renderer2D,
preview_look: Renderer2D.Group,
/// The rig's tab: what the figure is drawn into.
viewport: Viewport,
/// The previews in its corner.
preview: Viewport,
camera: engine.camera.Camera,
camera_control: engine.camera.PanZoom2D,
rigs: rig2d.RigSet,
figure: engine.RigFigure,
/// The rig as last made from the document, and its figures.
built: ?Built = null,
/// Why the document's rig is not drawn as it is now: the engine refuses it, or its skeleton cannot be
/// made. The last one made is drawn meanwhile.
problem: ?anyerror = null,
drag: ?Drag = null,
/// The document's revision when the drag began: a bone replaced, reordered or removed since — an undo,
/// a delete mid-drag — ends it, since its index may name another bone or none.
drag_revision: u64 = 0,
/// A middle- or right-button drag carrying the view, until released.
panning: bool = false,
/// Where the last click was, in screen points, and the document's revision then: a click there again,
/// on the same bones, goes through what is under it.
last_click: ?struct { at: math.Vec2f, revision: u64 } = null,
/// Whether the view was framed on the rig, which waits for the viewport to have a size.
framed: bool = false,
/// What the figure covers at rest or posed, in the rig's pixels: what the ruler measures and the
/// previews and framing fit.
bounds: math.AABB2f = .empty,
/// The bytes of a rig the view could not make, hashed: not tried again until they change.
refused_hash: ?u64 = null,
/// The bones as last drawn, in the rig's pixels: what a click picks among.
shown: std.ArrayList(picking.Bone) = .empty,
overrides: std.ArrayList(?rig2d.Skeleton.Local) = .empty,
/// Reference images that could not be loaded — not built yet, or none — tried again once the assets
/// reload (`forgetBuilt`).
refused: std.ArrayList(engine.asset.TextureHandle) = .empty,

const Built = struct {
    skeleton: *rig2d.Skeleton,
    played: rig2d.RigSet.Handle,
    drawn: Renderer2D.RigHandle,
    preview_color: Renderer2D.RigHandle,
    preview_black: Renderer2D.RigHandle,
    /// The document's rig's bytes it was made from, hashed.
    hash: u64,
};

/// A left drag in the view, until released.
pub const Drag = union(enum) {
    /// A bone's joint moved, at rest.
    joint: usize,
    /// A bone's end moved — its turn and length — at rest.
    end: usize,
    /// A bone turned from its rest in the test pose, about its joint as posed.
    turn: struct { bone: usize, joint: math.Vec2f, from: f32, turned: f32 },
    /// An ik chain reaching for the cursor in the test pose.
    reach: usize,
    /// The roots moved in the test pose — a crouch.
    root: struct { from: math.Vec2f, moved: [2]f32 },
};

pub fn init(self: *RigView, allocator: std.mem.Allocator, gpu: engine.Gpu.Context, format: engine.Gpu.Format.Color) Renderer2D.InitError!void {
    var renderer = try Renderer2D.init(allocator, gpu, .{});
    errdefer renderer.deinit();
    const look = try renderer.createGroup();
    var preview_renderer = try Renderer2D.init(allocator, gpu, .{});
    errdefer preview_renderer.deinit();
    const preview_look = try preview_renderer.createGroup();
    self.* = .{
        .allocator = allocator,
        .renderer = renderer,
        .look = look,
        .preview_renderer = preview_renderer,
        .preview_look = preview_look,
        .viewport = .init(gpu, format),
        .preview = .init(gpu, format),
        .camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = default_scale } }) },
        .camera_control = .{ .pan_speed = 200, .zoom_range = .{ default_scale / 16, default_scale * 16 } },
        .rigs = .init(allocator),
        .figure = .init(allocator),
    };
    const clear: math.Color = .{ .r = 0.03, .g = 0.03, .b = 0.035, .a = 1 };
    self.renderer.setClearColor(look, clear);
    self.preview_renderer.setClearColor(preview_look, .{ .r = 0.6, .g = 0.6, .b = 0.6, .a = 1 });
}

pub fn deinit(self: *RigView) void {
    self.forget();
    self.shown.deinit(self.allocator);
    self.overrides.deinit(self.allocator);
    self.refused.deinit(self.allocator);
    self.figure.deinit();
    self.rigs.deinit();
    self.preview.deinit();
    self.viewport.deinit();
    self.preview_renderer.deinit();
    self.renderer.deinit();
}

/// The rig drawn forgotten — a rig closed, or the assets reloaded, its atlases with them — and the
/// references refused tried again.
pub fn forget(self: *RigView) void {
    if (self.built) |built| self.drop(built);
    self.built = null;
    self.problem = null;
    self.refused_hash = null;
    self.refused.clearRetainingCapacity();
}

/// What a frame shows forgotten, and the view framed afresh: for a rig opened.
pub fn reset(self: *RigView) void {
    self.forget();
    self.framed = false;
    self.drag = null;
    self.last_click = null;
}

fn drop(self: *RigView, built: Built) void {
    self.renderer.remove(.{ .rig = built.drawn });
    self.preview_renderer.remove(.{ .rig = built.preview_color });
    self.preview_renderer.remove(.{ .rig = built.preview_black });
    self.rigs.remove(built.played);
    built.skeleton.deinit();
    self.allocator.destroy(built.skeleton);
}

/// Between frames: each viewport's target follows its window once its size has settled.
pub fn applyResize(self: *RigView) engine.Gpu.Context.Error!void {
    try self.viewport.applyResize();
    try self.preview.applyResize();
}

/// Whether a drag in the view is under way: the frame's history session stays open until it ends.
pub fn isDragging(self: *const RigView) bool {
    return self.drag != null;
}

/// What `show` fails with: out of memory.
pub const ShowError = std.mem.Allocator.Error;

/// The view in the current window, filling what is left of it: the figure, its bones and the ruler on
/// it, the previews in its corner, and the camera and the bones' handles answering the mouse.
pub fn show(self: *RigView, gui: *imgui.Gui, document: *RigDocument, owned: *engine.AssetSet, dt: f32) ShowError!void {
    self.viewport.show(gui);
    try self.build(document, owned);
    try self.pose(document);
    try self.drawReferences(document, owned);
    if (!self.framed and self.viewport.size.width != 0 and self.viewport.size.height != 0 and !self.bounds.isEmpty()) {
        self.frameRig();
        self.framed = true;
    }
    const draw_list = ig.getWindowDrawList().?;
    self.drawBones(draw_list, document);
    self.drawRuler(draw_list, document);
    try self.input(document, dt);
    self.showPreviews(gui, document);
}

/// The figure and the previews into their targets.
pub fn render(self: *RigView, frame: engine.rendering.Frame) Renderer2D.RenderError!void {
    if (self.viewport.renderTarget()) |output| try self.renderer.render(frame, self.look, self.camera, output, 1);
    if (self.preview.renderTarget()) |output| try self.preview_renderer.render(frame, self.preview_look, self.findPreviewCamera(), output, 1);
}

/// Center the view on the figure, zoomed until it fills it with a margin.
pub fn frameRig(self: *RigView) void {
    framing.frame(&self.camera, self.viewport.size, self.bounds, .fit, self.camera_control.zoom_range);
}

/// The skeleton made again from the document's rig when its bytes changed, and its figures with it.
fn build(self: *RigView, document: *RigDocument, owned: *engine.AssetSet) ShowError!void {
    var out: std.Io.Writer.Allocating = .init(self.allocator);
    defer out.deinit();
    document.rig.write(&out.writer) catch return error.OutOfMemory;
    const hash = std.hash.Wyhash.hash(0, out.written());
    if (self.built) |built| if (built.hash == hash) return;
    // Refused once for these bytes: tried again when they change.
    if (self.refused_hash == hash) return;
    self.refused_hash = hash;
    document.rig.validate() catch |err| {
        self.problem = err;
        return;
    };
    const sizes = try self.allocator.alloc([2]f32, document.rig.attachments.len);
    defer self.allocator.free(sizes);
    for (document.rig.attachments, sizes) |attachment, *size| {
        size.* = .{ 0, 0 };
        // A mesh's vertices are placed by its sprite's size; a quad's and a shape's are not read.
        if (attachment.mesh == null) continue;
        const handle = engine.asset.AtlasHandle.parse(attachment.atlas.?) catch unreachable; // validated
        const atlas = owned.loadAtlas(handle) catch |err| {
            self.problem = err;
            return;
        };
        const index = atlas.find(attachment.sprite.?) orelse {
            self.problem = error.AtlasSpriteUnknown;
            return;
        };
        const sprite = atlas.sprite(index) orelse unreachable; // found above
        size.* = .{ @floatFromInt(sprite.size.width), @floatFromInt(sprite.size.height) };
    }
    const skeleton = try self.allocator.create(rig2d.Skeleton);
    errdefer self.allocator.destroy(skeleton);
    skeleton.* = rig2d.Skeleton.init(self.allocator, &document.rig, sizes, null) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            self.allocator.destroy(skeleton);
            self.problem = err;
            return;
        },
    };
    errdefer skeleton.deinit();
    const played = try self.rigs.add(skeleton);
    errdefer self.rigs.remove(played);
    const placement = findPlacement(document.rig.pixels_per_unit, .{ .x = 0, .y = 0 });
    _ = self.rigs.setPlacement(played, placement) catch unreachable; // made above
    const drawn = self.figure.add(&self.renderer, self.look, owned, skeleton, placement) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            self.rigs.remove(played);
            skeleton.deinit();
            self.allocator.destroy(skeleton);
            self.problem = err;
            return;
        },
    };
    errdefer self.renderer.remove(.{ .rig = drawn });
    // The previews draw what the main figure drew: the same parts resolve the same way.
    const preview_color = self.figure.add(&self.preview_renderer, self.preview_look, owned, skeleton, placement) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => unreachable,
    };
    errdefer self.preview_renderer.remove(.{ .rig = preview_color });
    const preview_black = self.figure.add(&self.preview_renderer, self.preview_look, owned, skeleton, placement) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => unreachable,
    };
    if (self.built) |old| self.drop(old);
    self.built = .{ .skeleton = skeleton, .played = played, .drawn = drawn, .preview_color = preview_color, .preview_black = preview_black, .hash = hash };
    self.problem = null;
    self.refused_hash = null;
}

/// The rig's placement: its pixels made world units again, so the world the camera sees is in the
/// rig's pixels, moved by `offset`.
fn findPlacement(pixels_per_unit: f32, offset: math.Vec2f) math.Mat4f {
    return .{
        .{ pixels_per_unit, 0, 0, 0 },
        .{ 0, pixels_per_unit, 0, 0 },
        .{ 0, 0, 1, 0 },
        .{ offset.x, offset.y, 0, 1 },
    };
}

/// The rig posed — at rest while built, in the test pose while posed, as the game would pose it with
/// those overrides and targets — and its figures handed the pose; the bones as drawn and what the
/// figure covers measured.
fn pose(self: *RigView, document: *RigDocument) ShowError!void {
    const built = self.built orelse {
        self.shown.clearRetainingCapacity();
        self.bounds = .empty;
        return;
    };
    const skeleton = built.skeleton;
    // While the document's rig is refused, the one drawn is older: posed at rest, since the pose names
    // bones the two may not share.
    const current = self.problem == null;
    try self.overrides.resize(self.allocator, skeleton.bones.len);
    if (current) {
        document.setUpPose(&self.rigs, built.played, skeleton, self.overrides.items);
    } else {
        for (0..skeleton.bones.len) |bone| self.rigs.setOverride(built.played, @intCast(bone), null) catch unreachable;
        for (skeleton.rig.constraints, 0..) |constraint, index| if (constraint.ik != null) self.rigs.setIkTarget(built.played, @intCast(index), null) catch unreachable;
    }
    const ppu = skeleton.rig.pixels_per_unit;
    _ = try self.rigs.update(0);
    try self.figure.pose(&self.renderer, &self.rigs, built.played, built.drawn, skeleton, .white);

    // What the figure covers: each shape's span and width, as drawn, and every bone.
    var bounds = math.AABB2f.empty;
    for (self.figure.draws.items) |draw| {
        const matrix = switch (draw.shape) {
            .matrix => |matrix| matrix,
            .vertices => continue,
        };
        const part = skeleton.attachments[draw.attachment];
        const shape = switch (part.source) {
            .shape => |shape| shape,
            .sprite => continue,
        };
        const half = @max(shape.widths[0], shape.widths[1]) / 2;
        const ends = [2]f32{ -shape.overlaps[0], shape.length + shape.overlaps[1] };
        for (ends) |along| for ([2]f32{ -half, half }) |across| {
            const corner = rig2d.Skeleton.placePoint(matrix, .{ .x = along, .y = across });
            bounds = bounds.extend(.{ .x = corner.x * ppu, .y = corner.y * ppu });
        };
    }
    self.shown.clearRetainingCapacity();
    try self.shown.ensureTotalCapacity(self.allocator, skeleton.bones.len);
    for (skeleton.rig.bones, 0..) |bone, index| {
        const matrix = self.rigs.boneTransform(built.played, @intCast(index)) catch unreachable;
        const start: math.Vec2f = .{ .x = matrix[3][0], .y = matrix[3][1] };
        const end = rig2d.Skeleton.placePoint(matrix, .{ .x = bone.length, .y = 0 });
        bounds = bounds.extend(start).extend(end);
        var shown: picking.Bone = .{ .start = start, .end = end };
        if (current) if (document.findShape(index)) |shape| {
            shown.half_width = @max(shape.widths[0], shape.widths[1]) / 2;
            shown.order = @intCast(document.findSlot(index).?);
        };
        self.shown.appendAssumeCapacity(shown);
    }
    self.bounds = bounds;
    // The previews: one in color, one in black beside it, posed alike.
    try self.figure.pose(&self.preview_renderer, &self.rigs, built.played, built.preview_color, skeleton, .white);
    try self.figure.pose(&self.preview_renderer, &self.rigs, built.played, built.preview_black, skeleton, .{ .r = 0, .g = 0, .b = 0, .a = 1 });
    const width = if (bounds.isEmpty()) 0 else bounds.max.x - bounds.min.x;
    const gap = width * 0.6 + 8;
    self.preview_renderer.setTransform(.{ .rig = built.preview_color }, findPlacement(ppu, .{ .x = -gap, .y = 0 }));
    self.preview_renderer.setTransform(.{ .rig = built.preview_black }, findPlacement(ppu, .{ .x = gap, .y = 0 }));
}

/// Each reference image shown, drawn under the figure for this frame: its texture at its place and
/// scale, as see-through as it says. One whose texture cannot be loaded draws nothing and is tried
/// again once the assets reload.
fn drawReferences(self: *RigView, document: *RigDocument, owned: *engine.AssetSet) ShowError!void {
    for (document.authoring.references) |reference| {
        if (!reference.shown) continue;
        const handle = engine.asset.TextureHandle.parse(reference.texture) catch continue;
        const was_refused = for (self.refused.items) |refused| {
            if (refused.eql(handle)) break true;
        } else false;
        if (was_refused) continue;
        const texture = owned.texture(handle) orelse loaded: {
            break :loaded owned.loadTexture(handle) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    try self.refused.append(self.allocator, handle);
                    continue;
                },
            };
        };
        try self.renderer.draw(.{
            // Behind the figure, which is at depth 0.
            .transform = .{
                .position = .{ .x = reference.x, .y = reference.y, .z = 1 },
                .scale = .{ .x = @as(f32, @floatFromInt(texture.size.width)) * reference.scale, .y = @as(f32, @floatFromInt(texture.size.height)) * reference.scale },
            },
            .texture = texture.handle,
            .tint = .{ .r = 1, .g = 1, .b = 1, .a = std.math.clamp(reference.opacity, 0, 1) },
            .filter = texture.filter,
            .unlit = true,
        });
    }
}

fn toScreen(self: *const RigView, point: math.Vec2f) ig.Vec2 {
    const screen = self.viewport.screenAt(self.camera.worldToPixel(point, self.viewport.size));
    return .{ .x = screen.x, .y = screen.y };
}

fn toRig(self: *const RigView, screen: math.Vec2f) math.Vec2f {
    return self.camera.pixelToWorld(self.viewport.pixelAt(screen), self.viewport.size);
}

/// How many screen points one rig pixel spans.
fn measurePointsPerPixel(self: *const RigView) f32 {
    const origin = self.toScreen(.{ .x = 0, .y = 0 });
    const one = self.toScreen(.{ .x = 1, .y = 0 });
    return @max(std.math.hypot(one.x - origin.x, one.y - origin.y), 1e-6);
}

/// Each bone a line from its joint to its end over the figure — the selected one stronger, its joint
/// and end handles.
fn drawBones(self: *const RigView, draw_list: *ig.DrawList, document: *const RigDocument) void {
    for (self.shown.items, 0..) |bone, index| {
        const selected = document.selected == index;
        const start = self.toScreen(bone.start);
        const end = self.toScreen(bone.end);
        draw_list.addLineEx(start, end, if (selected) theme.selection else bone_color, if (selected) 2.5 else 1.5, .{});
        draw_list.addCircleFilled(start, if (selected) reach_points * 0.6 else 2.5, if (selected) theme.selection else bone_dim, 12);
        if (selected) draw_list.addCircle(end, reach_points * 0.6, theme.selection);
    }
}

/// The ruler beside the figure: its height counted in heads from its feet up, each head a tick, and the
/// count at its top.
fn drawRuler(self: *const RigView, draw_list: *ig.DrawList, document: *const RigDocument) void {
    if (self.bounds.isEmpty()) return;
    const head = document.findHeadHeight() orelse return;
    const x = self.bounds.min.x - 10;
    const bottom = self.toScreen(.{ .x = x, .y = self.bounds.min.y });
    const top = self.toScreen(.{ .x = x, .y = self.bounds.max.y });
    draw_list.addLineEx(bottom, top, ruler_color, 1.5, .{});
    const height = self.bounds.max.y - self.bounds.min.y;
    var count: usize = 0;
    while (@as(f32, @floatFromInt(count)) * head <= height + 1e-3) : (count += 1) {
        const tick = self.toScreen(.{ .x = x, .y = self.bounds.min.y + @as(f32, @floatFromInt(count)) * head });
        draw_list.addLine(.{ .x = tick.x - 6, .y = tick.y }, .{ .x = tick.x, .y = tick.y }, ruler_color);
        if (count > 0) {
            var buffer: [16]u8 = undefined;
            const label = std.fmt.bufPrintSentinel(&buffer, "{d}", .{count}, 0) catch continue;
            draw_list.addText(.{ .x = tick.x - 8 - ig.calcTextSize(label.ptr).x, .y = tick.y - ig.getFontSize() / 2 }, ruler_color, label.ptr);
        }
    }
    var buffer: [32]u8 = undefined;
    const total = std.fmt.bufPrintSentinel(&buffer, "{d:.1} heads", .{height / head}, 0) catch return;
    draw_list.addText(.{ .x = top.x - ig.calcTextSize(total.ptr).x / 2, .y = top.y - ig.getFontSize() * 1.6 }, ruler_color, total.ptr);
}

/// The previews in the view's bottom-right corner: the figure in color at about the size the game
/// shows it, and beside it in black, its silhouette alone.
fn showPreviews(self: *RigView, gui: *imgui.Gui, document: *const RigDocument) void {
    if (self.bounds.isEmpty() or self.viewport.rect.size.x < 160) return;
    const scale = std.math.clamp(document.authoring.preview_scale, 0.05, 4);
    const width = self.bounds.max.x - self.bounds.min.x;
    const height = self.bounds.max.y - self.bounds.min.y;
    const size: ig.Vec2 = .{
        .x = std.math.clamp((width * 2.2 + 24) * scale + 16, 80, self.viewport.rect.size.x * 0.45),
        .y = std.math.clamp(height * 1.15 * scale + 16, 60, self.viewport.rect.size.y * 0.45),
    };
    const rect = self.viewport.rect;
    ig.setCursorScreenPos(.{ .x = rect.min.x + rect.size.x - size.x - 8, .y = rect.min.y + rect.size.y - size.y - 8 });
    ig.pushStyleVarImVec2(.window_padding, .{ .x = 0, .y = 0 });
    defer ig.popStyleVar();
    if (ig.beginChild("##previews", size, .{ .borders = true }, Viewport.window_flags)) self.preview.show(gui);
    ig.endChild();
    if (ig.isItemHovered(.{})) ig.setTooltip("About the game's size, and its silhouette: what reads at a glance. Its scale is the Teaching section's.");
}

/// The previews' camera: on the figure, at the preview's scale.
fn findPreviewCamera(self: *const RigView) engine.camera.Camera {
    var camera: engine.camera.Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 1 } }) };
    if (!self.bounds.isEmpty()) {
        var transform = camera.transform();
        transform.position.x = (self.bounds.min.x + self.bounds.max.x) / 2;
        transform.position.y = (self.bounds.min.y + self.bounds.max.y) / 2;
        camera.setTransform(transform);
    }
    // Fit to the target: both figures and their gap.
    if (self.preview.size.width != 0 and self.preview.size.height != 0 and !self.bounds.isEmpty()) {
        const width = (self.bounds.max.x - self.bounds.min.x) * 2.2 + 24;
        const height = (self.bounds.max.y - self.bounds.min.y) * 1.15;
        const fit = @min(@as(f32, @floatFromInt(self.preview.size.width)) / width, @as(f32, @floatFromInt(self.preview.size.height)) / height);
        camera.zoomBy(fit);
    }
    return camera;
}

/// The view's controls: the wheel zooms about the cursor, a middle- or right-button drag carries the
/// view, a click picks a bone — again in one place, the next one under it — and a left drag on a bone
/// moves it: at rest its joint or end, posed its turn, its chain's reach, or the roots.
fn input(self: *RigView, document: *RigDocument, dt: f32) ShowError!void {
    const io = ig.getIO().?;
    const mouse: math.Vec2f = .{ .x = io.mouse_pos.x, .y = io.mouse_pos.y };
    if (self.viewport.hovered) {
        if (io.mouse_wheel != 0) self.camera_control.apply(&self.camera, .{
            .scroll = io.mouse_wheel,
            .pivot = .{ .pixel = self.viewport.pixelAt(mouse), .target_size = self.viewport.size },
        }, dt);
        if (ig.isMouseClicked(.middle) or ig.isMouseClicked(.right)) self.panning = true;
    }
    if (self.panning) {
        if (!ig.isMouseDown(.middle) and !ig.isMouseDown(.right)) {
            self.panning = false;
        } else {
            const from = math.Vec2f{ .x = mouse.x - io.mouse_delta.x, .y = mouse.y - io.mouse_delta.y };
            engine.camera.PanZoom2D.drag(&self.camera, self.viewport.pixelAt(from), self.viewport.pixelAt(mouse), self.viewport.size);
        }
    }
    const point = self.toRig(mouse);
    if (self.drag) |*drag| {
        if (!ig.isMouseDown(.left) or !isDragLive(drag.*, self.drag_revision, document)) {
            self.drag = null;
            return;
        }
        try applyDrag(document, drag, point);
        return;
    }
    if (!self.viewport.hovered or !ig.isMouseClicked(.left)) return;
    if (self.problem != null) return;
    const tolerance = reach_points / self.measurePointsPerPixel();
    if (self.findHandle(document, point, tolerance)) |drag| {
        self.drag = drag;
        self.drag_revision = document.revision;
        return;
    }
    var under: [picking.max_under]usize = undefined;
    const found = picking.findUnder(self.shown.items, point, tolerance, &under);
    const again = if (self.last_click) |last| last.revision == document.revision and std.math.hypot(last.at.x - mouse.x, last.at.y - mouse.y) <= again_points else false;
    self.last_click = .{ .at = mouse, .revision = document.revision };
    document.selected = picking.cycle(found, document.selected, again);
    // Posed, a bone picked is dragged at once: a press on a hand moves the hand.
    if (document.mode == .pose) if (document.selected) |bone| {
        self.drag = self.startPoseDrag(document, bone, point);
        self.drag_revision = document.revision;
    };
}

/// The handle of the selected bone under `point`, as the drag it starts: at rest its end or its joint;
/// posed, a root's joint moves the roots, and its end turns it or reaches with its chain.
fn findHandle(self: *const RigView, document: *const RigDocument, point: math.Vec2f, tolerance: f32) ?Drag {
    const bone = document.selected orelse return null;
    if (bone >= self.shown.items.len) return null;
    const shown = self.shown.items[bone];
    const near_end = std.math.hypot(point.x - shown.end.x, point.y - shown.end.y) <= tolerance;
    const near_joint = std.math.hypot(point.x - shown.start.x, point.y - shown.start.y) <= tolerance;
    return switch (document.mode) {
        .build => if (near_end) .{ .end = bone } else if (near_joint) .{ .joint = bone } else null,
        .pose => if (near_joint and document.findParent(bone) == null)
            .{ .root = .{ .from = point, .moved = document.authoring.pose.root } }
        else if (near_end)
            self.startPoseDrag(document, bone, point)
        else
            null,
    };
}

/// A drag of `bone` in the test pose: its chain's reach, if an ik constraint ends at it, else its turn
/// about its joint as posed.
fn startPoseDrag(self: *const RigView, document: *const RigDocument, bone: usize, point: math.Vec2f) Drag {
    if (document.findReachingConstraint(bone)) |constraint| return .{ .reach = constraint };
    const joint = self.shown.items[bone].start;
    return .{ .turn = .{
        .bone = bone,
        .joint = joint,
        .from = std.math.radiansToDegrees(std.math.atan2(point.y - joint.y, point.x - joint.x)),
        .turned = document.findTurn(bone),
    } };
}

/// Whether `drag`, begun at `revision`, still names what it moves: a bone replaced, reordered or
/// removed since ends it.
pub fn isDragLive(drag: Drag, revision: u64, document: *const RigDocument) bool {
    return switch (drag) {
        .joint, .end => |bone| document.isBoneLive(bone, revision),
        .turn => |turn| document.isBoneLive(turn.bone, revision),
        .reach => |constraint| document.isConstraintLive(constraint, revision),
        .root => revision == document.revision,
    };
}

fn applyDrag(document: *RigDocument, drag: *const Drag, point: math.Vec2f) ShowError!void {
    switch (drag.*) {
        .joint => |bone| try document.moveJoint(bone, point),
        .end => |bone| try document.moveEnd(bone, point),
        .turn => |turn| {
            const now = std.math.radiansToDegrees(std.math.atan2(point.y - turn.joint.y, point.x - turn.joint.x));
            try document.setTurn(turn.bone, @import("../rig_document/angles.zig").wrapDegrees(turn.turned + now - turn.from));
        },
        .reach => |constraint| try document.setReach(constraint, point),
        .root => |root| document.authoring.pose.root = .{ root.moved[0] + point.x - root.from.x, root.moved[1] + point.y - root.from.y },
    }
}
