//! Dear ImGui on one canvas: the ImGui context, the `Platform` feeding it, and the `Renderer` drawing
//! it. `create` once, forward every window event to `handleEvent`, and each frame call `newFrame`
//! before the UI code and `render` after it.
//!
//! **Heap-allocated** (`create` returns a `*Gui`), because `Platform` hands ImGui its own address as
//! clipboard user data. Keep the pointer; never copy the value.
//!
//! **One per process.** ImGui keeps one global "current context", which `create` makes this `Gui`'s
//! and nothing here switches, so `create` refuses a second while the first is alive
//! (`error.ImGuiContextAlreadyExists`).

const std = @import("std");
const math = @import("math");
const core = @import("core");
const ig = @import("dear_imgui");

const Platform = @import("gui/Platform.zig");
const Renderer = @import("gui/Renderer.zig");

const WindowSystem = core.WindowSystem;
const Gpu = core.Gpu;
const rendering = core.rendering;

const Gui = @This();

allocator: std.mem.Allocator,
context: *ig.Context,
platform: Platform,
renderer: Renderer,
/// The style before any display scaling, so a scale change starts again from it rather than scaling
/// an already-scaled style.
base_style: ig.Style,
/// The display's scale the UI is drawn at — what a `Viewport` reports as its canvas's.
content_scale: math.Vec2f = .{ .x = 1, .y = 1 },
/// What the style's sizes are scaled by now (`styleScale`): the part of the display's scale that its
/// window's coordinates do not already carry.
style_scale: f32 = 1,
/// The codepoints a merged font gives (`Desc.Merged`), as ImGui reads them: a zero-terminated list of
/// first and last. ImGui keeps the pointer and reads it whenever it rasterizes a glyph, so it lives
/// here, as long as the context.
merged_ranges: [3]ig.Wchar = @splat(0),

pub const Desc = struct {
    /// Where the UI is drawn and its events come from — normally the app's canvas, drawn after the
    /// scene (`Renderer2D.render`). Its target is asked for each frame.
    canvas: WindowSystem.Canvas,
    clipboard: WindowSystem.Clipboard,
    gpu: Gpu.Context,
    /// Where ImGui keeps window positions and docking layout between runs, or `null` for none.
    /// `null` by default: a file written into the working directory by a library is a surprise.
    ini_path: ?[:0]const u8 = null,
    /// Dockable windows. On by default, since a tool UI is what this is for.
    docking: bool = true,
    /// How the app's images are filtered — engine textures and offscreen targets shown with
    /// `ig.image`. `.nearest` for pixel art, so a sprite thumbnail and a viewport stay crisp.
    image_filter: Gpu.Sampler.Filter = .linear,
    /// Clear the canvas before drawing the UI. `null` draws over the scene already there; an app whose
    /// scene is in a window of the UI sets this, since nothing else draws to the surface.
    clear_color: ?rendering.RenderPass.ColorClearValue = null,
    /// The app's theme: called once on ImGui's dark style, before the style is kept as the base every
    /// display-scale change starts again from. Set the theme here, not after `create`, or the first
    /// move to another display brings the stock colors back.
    style: ?*const fn (*ig.Style) void = null,
    /// The UI font, or `null` for ImGui's built-in pixel font.
    font: ?Font = null,

    pub const Font = struct {
        /// TrueType or OpenType bytes — an `@embedFile`. Copied into ImGui's own allocation, which the
        /// font atlas owns and frees with the context: without a config ImGui frees the data it is
        /// given, and these bytes usually live in the executable.
        ttf: []const u8,
        /// Size in points at a content scale of 1. Glyphs are rasterized at the display's density, so
        /// text stays sharp at any scale.
        size: f32,
        /// Glyphs it lacks, from another font merged into it: an icon font's, so an icon is a
        /// character in any label (`"\u{e0f6} Sprite"`), with nothing drawn by hand.
        merged: ?Merged = null,
    };

    pub const Merged = struct {
        /// Its TrueType or OpenType bytes, copied as `Font.ttf`'s are.
        ttf: []const u8,
        /// The codepoints taken from it, first to last — an icon font's private-use range. The text
        /// font's own glyphs there are left out, since the font added first wins where both have one.
        first: u21,
        last: u21,
        /// Moved down by this fraction of the size: an icon font's em box seldom sits on the text's
        /// baseline as its letters do.
        drop: f32 = 0,
    };
};

/// What `create` fails with: the canvas and the device asked, and the refusals `create`'s doc names.
pub const CreateError = WindowSystem.Canvas.Error || Gpu.Context.Error || error{ ImGuiContextAlreadyExists, RenderTargetFormatUnsupported, ImGuiFontUnreadable };

/// Make ImGui's context current on `desc.canvas`, with the renderer built for the canvas target's
/// color format and the UI scaled for its display. Free it with `destroy`.
///
/// `error.ImGuiContextAlreadyExists` when an ImGui context is already current (a second `Gui`);
/// `error.RenderTargetFormatUnsupported` when the canvas's target is not a color format;
/// `error.ImGuiFontUnreadable` when ImGui cannot read `desc.font`'s bytes — in a build with
/// assertions, ImGui's own assertion stops first, unless its error recovery is set to return.
pub fn create(allocator: std.mem.Allocator, desc: Desc) CreateError!*Gui {
    if (ig.getCurrentContext() != null) return error.ImGuiContextAlreadyExists;

    const self = try allocator.create(Gui);
    errdefer allocator.destroy(self);

    // ImGui constructs the context in its allocation before returning it: never null.
    const context = ig.createContext(null).?;
    errdefer ig.destroyContext(context);

    const io = ig.getIO().?;
    io.ini_filename = if (desc.ini_path) |path| path.ptr else null;
    io.config_flags.nav_enable_keyboard = true;
    io.config_flags.docking_enable = desc.docking;

    const format = switch (try (try desc.canvas.target()).findFormat(desc.gpu)) {
        .color => |color| color,
        else => return error.RenderTargetFormatUnsupported,
    };
    self.* = .{
        .allocator = allocator,
        .context = context,
        .platform = .init(desc.canvas, desc.clipboard),
        .renderer = try .init(allocator, desc.gpu, format, .{ .image_filter = desc.image_filter, .clear_color = desc.clear_color }),
        .base_style = baseStyle(desc.style),
    };
    errdefer self.renderer.deinit();
    if (desc.font) |font| try self.loadFont(font);
    // The style is scaled for it by the first `newFrame`, once the window's pixel ratio is known.
    self.content_scale = try desc.canvas.contentScale();
    self.platform.installClipboard();
    return self;
}

pub fn destroy(self: *Gui) void {
    self.renderer.deinit();
    ig.destroyContext(self.context);
    self.allocator.destroy(self);
}

/// Forward every window event; events about other canvases are ignored. A content-scale change of
/// this canvas rescales the UI from the next `newFrame`; the rest go to ImGui.
pub fn handleEvent(self: *Gui, event: WindowSystem.Event) void {
    switch (event) {
        .window_content_scale_changed => |changed| {
            if (changed.window.eql(self.platform.canvas.id)) self.content_scale = changed.scale;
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

/// Whether ImGui is taking keyboard input this frame. With keyboard navigation on — `create` turns it
/// on — that is whenever **any** ImGui window has focus, not only while a text field is active: arrow
/// keys move between widgets. Clicking where no ImGui window is (a passthrough dockspace's center)
/// clears focus and hands the keyboard back.
pub fn wantsKeyboard(self: *const Gui) bool {
    _ = self;
    return ig.getIO().?.want_capture_keyboard;
}

/// Whether ImGui keeps `event` from whatever is drawn beneath it this frame — a game, a scene view.
/// Forward an event to it only when this is false: what beneath receives is what a consumer without the
/// devices ImGui wants would (`core.InputState.forwards`).
pub fn captures(self: *const Gui, event: WindowSystem.Event) bool {
    _ = self;
    const io = ig.getIO().?;
    return !core.InputState.forwards(event, .{ .keyboard = !io.want_capture_keyboard, .pointer = !io.want_capture_mouse, .gamepads = true });
}

/// Start a UI frame. Every `ig.*` call that builds UI goes between this and `render`.
pub fn newFrame(self: *Gui, dt: f32) WindowSystem.Canvas.Error!void {
    try self.platform.newFrame(dt);
    self.applyScale();
    ig.newFrame();
}

/// Finish the UI frame and record it into `frame`, over whatever the canvas already holds (or onto it
/// cleared, with `Desc.clear_color`). Call it after everything else drawn to the canvas this frame.
/// `error.OutputFormatChanged` when the canvas's target is no longer in the format `create` saw.
pub fn render(self: *Gui, frame: rendering.Frame) (Renderer.RenderError || WindowSystem.Canvas.Error)!void {
    ig.render();
    try self.renderer.render(frame, ig.getDrawData().?, try self.platform.canvas.target());
}

/// An id for an engine texture in ImGui's draw data. See `Renderer.textureId`.
pub fn textureId(self: *Gui, texture: Gpu.Texture.Handle) Gpu.Context.Error!ig.TextureID {
    return self.renderer.textureId(texture);
}

/// The same, as the `TextureRef` that `ig.image` and friends take — an id with no ImGui-owned
/// texture data behind it, which is what an engine texture is to ImGui.
pub fn textureRef(self: *Gui, texture: Gpu.Texture.Handle) Gpu.Context.Error!ig.TextureRef {
    return .{ ._tex_data = null, ._tex_id = try self.textureId(texture) };
}

/// Sprite `index` of `atlas`, upright, fitted into the `size` square at `origin` on `draw_list` — a
/// thumbnail. Draws only; the caller lays out the item it belongs to. A rotated sprite is turned back
/// (`Atlas.Sprite.pageCorners`) and a trimmed one sits where its content was in its untrimmed bounds
/// (`spriteFit`). `mirrored`, turned over left to right, the trim with it: an animator's mirrored
/// direction (`Animator.Direction.mirrored`). Drawn with the app images' sampler (`Desc.image_filter`).
pub fn drawSprite(self: *Gui, draw_list: *ig.DrawList, atlas: core.Assets.Atlas, index: u32, origin: ig.Vec2, size: f32, mirrored: bool) void {
    const sprite = atlas.sprite(index) orelse return;
    const texture = self.textureRef(atlas.page) catch return;
    const rect = spriteFit(sprite, size);
    const left = origin.x + if (mirrored) size - rect.origin.x - rect.size.width else rect.origin.x;
    const top = origin.y + rect.origin.y;
    const right = left + rect.size.width;
    const bottom = top + rect.size.height;
    const upright = sprite.pageCorners();
    // Each side's corners swapped: the left edge samples the image's right.
    const uv = if (mirrored) .{ upright[1], upright[0], upright[3], upright[2] } else upright;
    draw_list.addImageQuadEx(
        texture,
        .{ .x = left, .y = top },
        .{ .x = right, .y = top },
        .{ .x = right, .y = bottom },
        .{ .x = left, .y = bottom },
        .{ .x = uv[0].x, .y = uv[0].y },
        .{ .x = uv[1].x, .y = uv[1].y },
        .{ .x = uv[2].x, .y = uv[2].y },
        .{ .x = uv[3].x, .y = uv[3].y },
        0xFFFFFFFF,
    );
}

/// The whole of `texture`, fitted into the `size` square at `origin` on `draw_list` and centered — a
/// thumbnail, as `drawSprite` draws a sprite's. Draws only; the caller lays out the item it belongs to.
/// Drawn with the app images' sampler (`Desc.image_filter`).
pub fn drawTexture(self: *Gui, draw_list: *ig.DrawList, texture: core.Assets.Texture, origin: ig.Vec2, size: f32) void {
    const ref = self.textureRef(texture.handle) catch return;
    const rect = textureFit(texture.size, size);
    draw_list.addImage(
        ref,
        .{ .x = origin.x + rect.origin.x, .y = origin.y + rect.origin.y },
        .{ .x = origin.x + rect.origin.x + rect.size.width, .y = origin.y + rect.origin.y + rect.size.height },
    );
}

/// Where a texture of `pixels` sits in a `size` square: scaled to fit and centered, as an untrimmed
/// sprite of its size does (`spriteFit`).
fn textureFit(pixels: math.Size2Du, size: f32) math.Rectf {
    const whole: math.Rectf = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } };
    return spriteFit(.{ .uv = whole, .local = whole, .size = pixels, .rotated = false }, size);
}

/// Where a sprite's surviving pixels sit in a `size` square that holds its untrimmed bounds, centered
/// and scaled to fit — so a trimmed sprite is drawn where its content is, not stretched to fill.
fn spriteFit(sprite: core.Assets.Atlas.Sprite, size: f32) math.Rectf {
    const width: f32 = @floatFromInt(@max(1, sprite.size.width));
    const height: f32 = @floatFromInt(@max(1, sprite.size.height));
    const scale = size / @max(width, height);
    const box_x = (size - width * scale) / 2;
    const box_y = (size - height * scale) / 2;
    return .{
        .origin = .{ .x = box_x + sprite.local.origin.x * width * scale, .y = box_y + sprite.local.origin.y * height * scale },
        .size = .{ .width = sprite.local.size.width * width * scale, .height = sprite.local.size.height * height * scale },
    };
}

/// A sampled offscreen target as the `TextureRef` that `ig.image` takes — a scene rendered for a
/// dockable window. The frame slot it reads is resolved when the UI is recorded; see
/// `Renderer.offscreenTextureId` for what the target must be.
pub fn imageRef(self: *Gui, target: Gpu.OffscreenTarget.Handle) ig.TextureRef {
    _ = self;
    return .{ ._tex_data = null, ._tex_id = Renderer.offscreenTextureId(target) };
}

/// The color format the UI is drawn in — what an offscreen target shown with `imageRef` should match.
pub fn canvasFormat(self: *const Gui) Gpu.Format.Color {
    return self.renderer.format;
}

/// Sizes and fonts scaled for the display, when its scale or the window's pixel ratio has changed
/// (`styleScale`). `ScaleAllSizes` grows padding and spacing and `FontScaleDpi` the font, restarted
/// from `base_style` each time, so repeated changes do not compound. Glyphs are rasterized at the
/// window's pixel ratio by ImGui itself, so text stays sharp whatever this scales.
fn applyScale(self: *Gui) void {
    const ratio = ig.getIO().?.display_framebuffer_scale;
    const factor = styleScale(self.content_scale, .{ .x = ratio.x, .y = ratio.y });
    if (factor == self.style_scale) return;
    self.style_scale = factor;
    ig.getStyle().?.* = scaledStyle(self.base_style, factor);
}

/// What the style is scaled by on a display of `content_scale` whose window has `framebuffer_scale`
/// pixels to its coordinate: the content scale less what the coordinates already carry. On macOS and
/// Wayland a window is measured in points, so a 2x display's pixels are its coordinates' business and
/// the style stays as it is; on Windows and X11 a window is measured in pixels, and the style grows by
/// the whole content scale.
///
/// The larger of the two axes of each: displays scale uniformly in practice, and a style has one scale.
fn styleScale(content_scale: math.Vec2f, framebuffer_scale: math.Vec2f) f32 {
    const ratio = @max(framebuffer_scale.x, framebuffer_scale.y);
    return @max(content_scale.x, content_scale.y) / (if (ratio > 0) ratio else 1);
}

/// ImGui's dark style with the app's theme on top: what every display-scale change starts again from.
/// The theme goes in *before* the copy is kept — set after it, the next rescale would overwrite it.
fn baseStyle(theme: ?*const fn (*ig.Style) void) ig.Style {
    const style = ig.getStyle().?;
    ig.styleColorsDark(style);
    if (theme) |apply| apply(style);
    return style.*;
}

fn scaledStyle(base: ig.Style, factor: f32) ig.Style {
    var style = base;
    style.scaleAllSizes(factor);
    style.font_scale_dpi = factor;
    return style;
}

fn loadFont(self: *Gui, font: Desc.Font) !void {
    const merged = font.merged orelse return addFont(font.ttf, font.size, null);
    self.merged_ranges = .{ merged.first, merged.last, 0 };
    // The text font's own glyphs in the range are left out, so the merged font's are the ones drawn:
    // where both have one, the font added first wins, and a text font such as Inter keeps hundreds of
    // stylistic alternates in the private-use area an icon font uses.
    var text = defaultFontConfig();
    text.glyph_exclude_ranges = &self.merged_ranges;
    try addFont(font.ttf, font.size, &text);
    var config = defaultFontConfig();
    config.merge_mode = true;
    config.glyph_ranges = &self.merged_ranges;
    config.glyph_offset = .{ .x = 0, .y = merged.drop * font.size };
    // Every icon as wide as the line is high, so a column of them lines up.
    config.glyph_min_advance_x = font.size;
    try addFont(merged.ttf, font.size, &config);
}

/// `ttf` added to ImGui's atlas, copied into ImGui's own allocation, which the atlas owns from the call
/// on — freed by it when the font cannot be read, too: these bytes usually live in the executable, and
/// ImGui frees what it is given.
fn addFont(ttf: []const u8, size: f32, config: ?*const ig.FontConfig) (std.mem.Allocator.Error || error{ImGuiFontUnreadable})!void {
    const data = ig.memAlloc(ttf.len) orelse return error.OutOfMemory;
    @memcpy(@as([*]u8, @ptrCast(data))[0..ttf.len], ttf);
    const atlas: *ig.FontAtlas = ig.getIO().?.fonts;
    if (atlas.addFontFromMemoryTTF(data, @intCast(ttf.len), size, config, null) == null) return error.ImGuiFontUnreadable;
}

/// `ImFontConfig` as its C++ constructor makes it, which the bindings cannot call: zeroed, the data
/// owned by the atlas, oversampling left to ImGui, its size unscaled, no limit on a glyph's advance,
/// the rasterizer at its plain multiply and density — the constructor in ImGui 1.93.0's
/// `imgui_draw.cpp`. Compare it again when ImGui is upgraded: a field the constructor gains is left
/// zero here.
fn defaultFontConfig() ig.FontConfig {
    var config = std.mem.zeroes(ig.FontConfig);
    config.font_data_owned_by_atlas = true;
    config.extra_size_scale = 1;
    config.glyph_max_advance_x = std.math.floatMax(f32);
    config.rasterizer_multiply = 1;
    config.rasterizer_density = 1;
    return config;
}

test "a second Gui while an ImGui context is current is refused" {
    const context = ig.createContext(null).?;
    defer ig.destroyContext(context);
    // Refused before anything of the description is read.
    try std.testing.expectError(error.ImGuiContextAlreadyExists, create(std.testing.allocator, undefined));
}

test "font bytes ImGui cannot read are refused by name" {
    const context = ig.createContext(null).?;
    defer ig.destroyContext(context);
    // ImGui asserts on a font it cannot read unless its error recovery returns instead, as a build
    // without assertions does; and logs it as an error unless told not to.
    const io = ig.getIO().?;
    io.config_error_recovery_enable_assert = false;
    io.config_error_recovery_enable_debug_log = false;
    // Longer than ImGui's least font, so it is read and refused rather than asserted on.
    const not_a_font: [128]u8 = @splat('x');
    try std.testing.expectError(error.ImGuiFontUnreadable, addFont(&not_a_font, 13, null));
}

test "a theme set by the style hook survives a change of display scale" {
    const context = ig.createContext(null).?;
    defer ig.destroyContext(context);
    const red = ig.Vec4{ .x = 1, .y = 0, .z = 0, .w = 1 };
    const theme = struct {
        fn apply(style: *ig.Style) void {
            style.colors[@backingInt(ig.Col.window_bg)] = .{ .x = 1, .y = 0, .z = 0, .w = 1 };
            style.window_rounding = 3;
        }
    }.apply;

    const scaled = scaledStyle(baseStyle(theme), 2);
    try std.testing.expectEqual(red, scaled.colors[@backingInt(ig.Col.window_bg)]);
    // Sizes scale from the theme's, colors do not.
    try std.testing.expectApproxEqAbs(@as(f32, 6), scaled.window_rounding, 1e-5);
    try std.testing.expectEqual(@as(f32, 2), scaled.font_scale_dpi);
}

test "the style grows by the display's scale only where the window's coordinates do not carry it" {
    // macOS Retina: measured in points, two pixels to each, so the style is not scaled again — a style
    // scaled by the content scale here draws the UI twice its size.
    try std.testing.expectEqual(@as(f32, 1), styleScale(.{ .x = 2, .y = 2 }, .{ .x = 2, .y = 2 }));
    // Wayland at 150%: points as well.
    try std.testing.expectEqual(@as(f32, 1), styleScale(.{ .x = 1.5, .y = 1.5 }, .{ .x = 1.5, .y = 1.5 }));
    // Windows at 150%: measured in pixels, so the style carries the whole scale.
    try std.testing.expectEqual(@as(f32, 1.5), styleScale(.{ .x = 1.5, .y = 1.5 }, .{ .x = 1, .y = 1 }));
    // A plain display.
    try std.testing.expectEqual(@as(f32, 1), styleScale(.{ .x = 1, .y = 1 }, .{ .x = 1, .y = 1 }));
    // A window with no area yet has no ratio; the content scale stands alone.
    try std.testing.expectEqual(@as(f32, 2), styleScale(.{ .x = 2, .y = 2 }, .{ .x = 0, .y = 0 }));
}

test "a texture fills its square along its longer side and is centered along the other" {
    // 32 by 16 in a 64 square: 64 wide, 32 tall, 16 down from the top.
    try std.testing.expectEqual(math.Rectf{ .origin = .{ .x = 0, .y = 16 }, .size = .{ .width = 64, .height = 32 } }, textureFit(.{ .width = 32, .height = 16 }, 64));
    // Taller than wide: the other way round.
    try std.testing.expectEqual(math.Rectf{ .origin = .{ .x = 24, .y = 0 }, .size = .{ .width = 16, .height = 64 } }, textureFit(.{ .width = 8, .height = 32 }, 64));
}

test "a trimmed sprite's content sits where it was in its fitted bounds" {
    // 16 by 32 untrimmed in a 64 square: drawn 32 wide and centered, so its bounds start 16 in. The
    // content is its right half, from a quarter of the way down, half its height.
    const sprite = core.Assets.Atlas.Sprite{
        .uv = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } },
        .local = .{ .origin = .{ .x = 0.5, .y = 0.25 }, .size = .{ .width = 0.5, .height = 0.5 } },
        .size = .{ .width = 16, .height = 32 },
        .rotated = false,
    };
    try std.testing.expectEqual(math.Rectf{ .origin = .{ .x = 32, .y = 16 }, .size = .{ .width = 16, .height = 32 } }, spriteFit(sprite, 64));
}
