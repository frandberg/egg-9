const std = @import("std");
const math = @import("math");
const core = @import("core");
const ig = @import("dear_imgui");

const Platform = @import("Platform.zig");
const Renderer = @import("Renderer.zig");

const WindowSystem = core.WindowSystem;
const Gpu = core.Gpu;
const rendering = core.rendering;

const Gui = @This();

/// Dear ImGui on one window: the ImGui context, the `Platform` feeding it, and the `Renderer` drawing
/// it. One `create`, one event forward, `newFrame` before the UI code, `render` after.
///
/// **Heap-allocated**, because `Platform` hands ImGui its own address as clipboard user data, and a
/// value returned from `create` would be copied away from that address.
///
/// **One ImGui context per `Gui`, made current by `create`.** ImGui keeps a global "current context";
/// with one `Gui` per process — the editor — that is the whole story. Two would need each to make
/// its context current before use, which nothing here does yet, and `create` refuses a second rather
/// than letting two quietly share whichever context was made last.
allocator: std.mem.Allocator,
context: *ig.Context,
platform: Platform,
renderer: Renderer,
/// The style before any display scaling, so a scale change starts again from it rather than scaling
/// an already-scaled style.
base_style: ig.Style,

pub const Desc = struct {
    window_system: WindowSystem.Context,
    window: WindowSystem.WindowHandle,
    gpu: Gpu.Context,
    /// Where the UI is drawn — normally the window's surface, after the scene (`WindowView.surfaceTarget`).
    output: rendering.RenderTarget,
    renderer: Renderer.Desc = .{},
    /// Where ImGui keeps window positions and docking layout between runs, or `null` for none.
    /// `null` by default: a file written into the working directory by a library is a surprise.
    ini_path: ?[:0]const u8 = null,
    /// Dockable windows. On by default, since a tool UI is what this is for.
    docking: bool = true,
};

pub fn create(allocator: std.mem.Allocator, desc: Desc) !*Gui {
    if (ig.getCurrentContext() != null) return error.ImGuiContextAlreadyExists;

    const self = try allocator.create(Gui);
    errdefer allocator.destroy(self);

    const context = ig.createContext(null) orelse return error.ImGuiContextCreationFailed;
    errdefer ig.destroyContext(context);

    const io = ig.getIO().?;
    io.ini_filename = if (desc.ini_path) |path| path.ptr else null;
    io.config_flags.nav_enable_keyboard = true;
    io.config_flags.docking_enable = desc.docking;

    ig.styleColorsDark(ig.getStyle());

    self.* = .{
        .allocator = allocator,
        .context = context,
        .platform = .init(desc.window_system, desc.window),
        .renderer = try .init(allocator, desc.gpu, desc.output, desc.renderer),
        .base_style = ig.getStyle().?.*,
    };
    self.applyScale(try desc.window_system.contentScale(desc.window));
    self.platform.installClipboard();
    return self;
}

pub fn destroy(self: *Gui) void {
    self.renderer.deinit();
    ig.destroyContext(self.context);
    self.allocator.destroy(self);
}

/// Forward every window event. Content-scale changes rescale the UI; the rest go to ImGui.
pub fn handleEvent(self: *Gui, event: WindowSystem.Event) void {
    switch (event) {
        .window_content_scale_changed => |changed| {
            if (changed.window.eql(self.platform.window)) self.applyScale(changed.scale);
        },
        else => self.platform.handleEvent(event),
    }
}

/// Whether ImGui is using the mouse this frame — over a window, dragging a slider. An app with its
/// own mouse controls (a camera) should leave the mouse alone while this is true.
pub fn wantsMouse(self: *const Gui) bool {
    _ = self;
    return ig.getIO().?.want_capture_mouse;
}

/// Whether ImGui is taking keyboard input this frame — a text field has focus.
pub fn wantsKeyboard(self: *const Gui) bool {
    _ = self;
    return ig.getIO().?.want_capture_keyboard;
}

/// Start a UI frame. Every `ig.*` call that builds UI goes between this and `render`.
pub fn newFrame(self: *Gui, dt: f32) !void {
    try self.platform.newFrame(dt);
    ig.newFrame();
}

/// Finish the UI frame and record it into `frame`, over whatever the output already holds.
pub fn render(self: *Gui, frame: rendering.Frame) !void {
    ig.render();
    try self.renderer.render(frame, ig.getDrawData().?);
}

/// An id for an engine texture in ImGui's draw data. See `Renderer.textureId`.
pub fn textureId(self: *Gui, texture: Gpu.Texture.Handle) !ig.TextureID {
    return self.renderer.textureId(texture);
}

/// The same, as the `TextureRef` that `ig.image` and friends take — an id with no ImGui-owned
/// texture data behind it, which is what an engine texture is to ImGui.
pub fn textureRef(self: *Gui, texture: Gpu.Texture.Handle) !ig.TextureRef {
    return .{ ._tex_data = null, ._tex_id = try self.textureId(texture) };
}

/// Sizes and fonts scaled for a display. `FontScaleDpi` makes 1.92 rasterize glyphs at the display's
/// density, so text is sharp rather than a scaled-up bitmap, and `ScaleAllSizes` grows padding and
/// spacing to match. Restarted from `base_style` each time, so repeated changes do not compound.
///
/// The larger of the two axes: displays scale uniformly in practice, and a style has one scale.
fn applyScale(self: *Gui, scale: math.Vec2f) void {
    const factor = @max(scale.x, scale.y);
    const style = ig.getStyle().?;
    style.* = self.base_style;
    style.scaleAllSizes(factor);
    style.font_scale_dpi = factor;
}
