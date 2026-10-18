const std = @import("std");
const core = @import("core");
const ig = @import("dear_imgui");

const WindowSystem = core.WindowSystem;

const Platform = @This();

/// Feeds ImGui from the canvas it is drawn on: events in, display size and scale per frame, cursor
/// shape and clipboard out. No `imgui_impl_glfw`.
///
/// **From the event stream, not a second set of window callbacks.** The stock GLFW backend installs
/// its own callbacks on the native window, which would fight the engine's for the same window and
/// tie the editor to GLFW. Everything ImGui needs is already an engine event or a query on the
/// canvas, so this is a translation, and any host's canvas works here unchanged — a window, or a
/// panel of another app's UI.
canvas: WindowSystem.Canvas,
clipboard: WindowSystem.Clipboard,
/// The shape last set, so the window system is only asked when ImGui's choice changes.
cursor: ?WindowSystem.CursorShape = null,
cursor_hidden: bool = false,

/// Must be called with an ImGui context current. Stores `self` as the clipboard user data, so it
/// must not move afterwards — `Gui` holds it by value inside a heap allocation for that reason.
pub fn init(canvas: WindowSystem.Canvas, clipboard: WindowSystem.Clipboard) Platform {
    const io = ig.getIO().?;
    io.backend_platform_name = "egg-9";
    io.backend_flags.has_mouse_cursors = true;
    return .{ .canvas = canvas, .clipboard = clipboard };
}

/// Point ImGui's clipboard hooks at this platform. Separate from `init` because it stores `self`'s
/// address, which is only final once the caller has put it where it will stay.
pub fn installClipboard(self: *Platform) void {
    const platform_io = ig.getPlatformIO().?;
    platform_io.platform_clipboard_user_data = self;
    platform_io.platform_get_clipboard_text_fn = &getClipboardText;
    platform_io.platform_set_clipboard_text_fn = &setClipboardText;
}

/// Hand ImGui one event. Events for other canvases are ignored, so an app can forward everything.
pub fn handleEvent(self: *Platform, event: WindowSystem.Event) void {
    const io = ig.getIO().?;
    switch (event) {
        .key => |key| {
            if (!key.window.eql(self.canvas.id)) return;
            if (key.action == .repeat) return; // ImGui does its own repeat from held state.
            const down = key.action == .press;
            // Modifiers first, as ImGui asks: shortcuts read them when the key itself arrives.
            io.addKeyEvent(.mod_ctrl, key.mods.control);
            io.addKeyEvent(.mod_shift, key.mods.shift);
            io.addKeyEvent(.mod_alt, key.mods.alt);
            io.addKeyEvent(.mod_super, key.mods.super);
            const imgui_key = imguiKey(key.key);
            if (imgui_key != .none) io.addKeyEvent(imgui_key, down);
        },
        .char_input => |char| {
            if (!char.window.eql(self.canvas.id)) return;
            io.addInputCharacter(char.codepoint);
        },
        .mouse_button => |button| {
            if (!button.window.eql(self.canvas.id)) return;
            const index: c_int = switch (button.button) {
                .left => 0,
                .right => 1,
                .middle => 2,
                .four => 3,
                .five => 4,
                // ImGui tracks five buttons.
                else => return,
            };
            io.addMouseButtonEvent(index, button.action == .press);
        },
        // Screen coordinates, which is the space `display_size` is in — see `newFrame`.
        .cursor_moved => |moved| {
            if (!moved.window.eql(self.canvas.id)) return;
            io.addMousePosEvent(moved.position.x, moved.position.y);
        },
        .scrolled => |scrolled| {
            if (!scrolled.window.eql(self.canvas.id)) return;
            io.addMouseWheelEvent(scrolled.delta.x, scrolled.delta.y);
        },
        .window_focus_changed => |focus| {
            if (!focus.window.eql(self.canvas.id)) return;
            io.addFocusEvent(focus.focused);
        },
        .window_quit, .window_resized, .window_content_scale_changed => {},
    }
}

/// Size, scale and time for the frame about to start, and the cursor ImGui chose last frame.
///
/// `display_size` is the window in **screen coordinates** — the space cursor positions arrive in —
/// and `display_framebuffer_scale` the ratio to pixels, which is what the renderer scales clip rects
/// by. Queried every frame rather than tracked from events: the window system reports framebuffer
/// resizes, not screen-coordinate ones, and two queries cost nothing.
pub fn newFrame(self: *Platform, dt: f32) !void {
    const io = ig.getIO().?;
    const window_size = try self.canvas.windowSize();
    const framebuffer_size = try self.canvas.framebufferSize();
    io.display_size = .{ .x = @floatFromInt(window_size.width), .y = @floatFromInt(window_size.height) };
    if (window_size.width > 0 and window_size.height > 0) {
        io.display_framebuffer_scale = .{
            .x = @as(f32, @floatFromInt(framebuffer_size.width)) / @as(f32, @floatFromInt(window_size.width)),
            .y = @as(f32, @floatFromInt(framebuffer_size.height)) / @as(f32, @floatFromInt(window_size.height)),
        };
    }
    // ImGui asserts a positive step.
    io.delta_time = if (dt > 0) dt else 1.0 / 60.0;
    try self.updateCursor();
}

fn updateCursor(self: *Platform) !void {
    const io = ig.getIO().?;
    if (io.config_flags.no_mouse_cursor_change) return;
    const imgui_cursor = ig.getMouseCursor();
    if (imgui_cursor == .none or io.mouse_draw_cursor) {
        if (!self.cursor_hidden) try self.canvas.setCursorMode(.hidden);
        self.cursor_hidden = true;
        return;
    }
    if (self.cursor_hidden) try self.canvas.setCursorMode(.normal);
    self.cursor_hidden = false;
    const shape = cursorShape(imgui_cursor);
    if (self.cursor == shape) return;
    try self.canvas.setCursorShape(shape);
    self.cursor = shape;
}

fn cursorShape(cursor: ig.MouseCursor) WindowSystem.CursorShape {
    return switch (cursor) {
        .text_input => .text,
        .resize_all => .resize_all,
        .resize_ns => .resize_ns,
        .resize_ew => .resize_ew,
        .resize_nesw => .resize_nesw,
        .resize_nwse => .resize_nwse,
        .hand => .hand,
        .not_allowed => .not_allowed,
        // `wait` and `progress` have no standard window-system cursor; the arrow is the honest stand-in.
        else => .arrow,
    };
}

/// `cursorShape` the other way: what ImGui should show for a shape an app asked for over something
/// drawn in a window of the UI (`Viewport`). ImGui has no crosshair; the arrow stands in.
pub fn imguiCursor(shape: WindowSystem.CursorShape) ig.MouseCursor {
    return switch (shape) {
        .arrow, .crosshair => .arrow,
        .text => .text_input,
        .hand => .hand,
        .resize_ew => .resize_ew,
        .resize_ns => .resize_ns,
        .resize_nesw => .resize_nesw,
        .resize_nwse => .resize_nwse,
        .resize_all => .resize_all,
        .not_allowed => .not_allowed,
    };
}

fn getClipboardText(ctx: ?*ig.Context) callconv(.c) [*c]const u8 {
    _ = ctx;
    const self: *Platform = @ptrCast(@alignCast(ig.getPlatformIO().?.platform_clipboard_user_data));
    const text = self.clipboard.text() orelse return null;
    return text.ptr;
}

fn setClipboardText(ctx: ?*ig.Context, text: [*c]const u8) callconv(.c) void {
    _ = ctx;
    const self: *Platform = @ptrCast(@alignCast(ig.getPlatformIO().?.platform_clipboard_user_data));
    self.clipboard.setText(std.mem.span(text));
}

/// The engine's positional key as ImGui's. ImGui's keys are positional too (`a` is the key in the A
/// position), so this is a renaming, not a layout translation — text comes through `char_input`.
///
/// **By name, with a short list of renames.** The engine's `Key` and `ig.Key` are both named after
/// the same US-layout positions, so most keys map to the field of the same name; the switch below
/// lists only where the spellings differ. A key the engine has and ImGui does not (`f25`, `world_1`)
/// maps to `.none`, decided at compile time by `@hasField` rather than by a table that could drift.
fn imguiKey(key: core.Input.Key) ig.Key {
    return switch (key) {
        // `ImGuiKey_Tab` and `ImGuiKey_NamedKey_BEGIN` are both 512, and the generated enum keeps
        // only the second name — there is no `.tab`. Without this line Tab silently maps to `.none`;
        // the "only keys ImGui genuinely lacks" test is what caught it.
        .tab => .named_key_begin,
        .left => .left_arrow,
        .right => .right_arrow,
        .up => .up_arrow,
        .down => .down_arrow,
        .left_control => .left_ctrl,
        .right_control => .right_ctrl,
        .zero => .@"0",
        .one => .@"1",
        .two => .@"2",
        .three => .@"3",
        .four => .@"4",
        .five => .@"5",
        .six => .@"6",
        .seven => .@"7",
        .eight => .@"8",
        .nine => .@"9",
        .kp_0 => .keypad0,
        .kp_1 => .keypad1,
        .kp_2 => .keypad2,
        .kp_3 => .keypad3,
        .kp_4 => .keypad4,
        .kp_5 => .keypad5,
        .kp_6 => .keypad6,
        .kp_7 => .keypad7,
        .kp_8 => .keypad8,
        .kp_9 => .keypad9,
        .kp_decimal => .keypad_decimal,
        .kp_divide => .keypad_divide,
        .kp_multiply => .keypad_multiply,
        .kp_subtract => .keypad_subtract,
        .kp_add => .keypad_add,
        .kp_enter => .keypad_enter,
        .kp_equal => .keypad_equal,
        inline else => |same| if (@hasField(ig.Key, @tagName(same))) @field(ig.Key, @tagName(same)) else .none,
    };
}

test "keys map by name, with the renamed ones spelled out" {
    try std.testing.expectEqual(ig.Key.a, imguiKey(.a));
    try std.testing.expectEqual(ig.Key.z, imguiKey(.z));
    try std.testing.expectEqual(ig.Key.@"0", imguiKey(.zero));
    try std.testing.expectEqual(ig.Key.@"9", imguiKey(.nine));
    try std.testing.expectEqual(ig.Key.f1, imguiKey(.f1));
    try std.testing.expectEqual(ig.Key.f24, imguiKey(.f24));
    try std.testing.expectEqual(ig.Key.keypad0, imguiKey(.kp_0));
    try std.testing.expectEqual(ig.Key.left_arrow, imguiKey(.left));
    try std.testing.expectEqual(ig.Key.left_ctrl, imguiKey(.left_control));
    try std.testing.expectEqual(ig.Key.grave_accent, imguiKey(.grave_accent));
    try std.testing.expectEqual(@as(c_int, 512), @intFromEnum(imguiKey(.tab)));
    // ImGui has no F25.
    try std.testing.expectEqual(ig.Key.none, imguiKey(.f25));
}

test "only keys ImGui genuinely lacks map to none" {
    // The exact set, so a rename missing from the switch fails here: it falls through to the
    // by-name lookup, finds nothing, and adds itself to this list.
    const unmapped = [_]core.Input.Key{ .unknown, .world_1, .world_2, .f25 };
    var count: usize = 0;
    inline for (comptime std.meta.tags(core.Input.Key)) |key| {
        if (imguiKey(key) == .none) {
            count += 1;
            try std.testing.expect(std.mem.indexOfScalar(core.Input.Key, &unmapped, key) != null);
        }
    }
    try std.testing.expectEqual(unmapped.len, count);
}

test "a shape an app asks for maps back to the ImGui cursor it came from" {
    inline for (comptime std.meta.tags(WindowSystem.CursorShape)) |shape| {
        if (shape == .crosshair) continue;
        try std.testing.expectEqual(shape, cursorShape(imguiCursor(shape)));
    }
}

test "every ImGui cursor ImGui can ask for maps to a window-system shape" {
    try std.testing.expectEqual(WindowSystem.CursorShape.text, cursorShape(.text_input));
    try std.testing.expectEqual(WindowSystem.CursorShape.resize_nwse, cursorShape(.resize_nwse));
    try std.testing.expectEqual(WindowSystem.CursorShape.arrow, cursorShape(.wait));
}
