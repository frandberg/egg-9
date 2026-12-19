//! The editor's look: dark grays, with red where something is active, selected or focused.
//!
//! Passed to `Gui.Desc.style`, so it is applied before `Gui` keeps the base style every display-scale
//! change starts again from — set afterwards, a move to another display would bring the stock colors
//! back (`src/imgui/CLAUDE.md`). Sizes here are at a content scale of 1; `Gui` scales them.
//!
//! The rule the palette follows: gray says *what is there*, red says *what you are doing* — hovered,
//! held, selected, focused, dragged — so the eye finds the active thing without the panels shouting.

const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const ig = imgui.ig;

fn gray(value: f32) ig.Vec4 {
    return .{ .x = value, .y = value, .z = value, .w = 1 };
}

fn red(alpha: f32) ig.Vec4 {
    return .{ .x = 0.86, .y = 0.24, .z = 0.24, .w = alpha };
}

const red_dim = ig.Vec4{ .x = 0.55, .y = 0.17, .z = 0.17, .w = 1 };
const red_bright = ig.Vec4{ .x = 0.93, .y = 0.33, .z = 0.33, .w = 1 };

const palette = [_]struct { ig.Col, ig.Vec4 }{
    .{ .text, gray(0.90) },
    .{ .text_disabled, gray(0.50) },
    .{ .window_bg, gray(0.12) },
    .{ .child_bg, gray(0.11) },
    .{ .popup_bg, gray(0.13) },
    .{ .border, gray(0.20) },
    .{ .border_shadow, .{ .x = 0, .y = 0, .z = 0, .w = 0 } },
    .{ .frame_bg, gray(0.17) },
    .{ .frame_bg_hovered, gray(0.21) },
    .{ .frame_bg_active, gray(0.24) },
    .{ .title_bg, gray(0.09) },
    .{ .title_bg_active, gray(0.10) },
    .{ .title_bg_collapsed, gray(0.09) },
    .{ .menu_bar_bg, gray(0.09) },
    .{ .scrollbar_bg, gray(0.10) },
    .{ .scrollbar_grab, gray(0.24) },
    .{ .scrollbar_grab_hovered, gray(0.30) },
    .{ .scrollbar_grab_active, red_dim },
    .{ .check_mark, red_bright },
    .{ .slider_grab, red_dim },
    .{ .slider_grab_active, red_bright },
    .{ .button, gray(0.19) },
    .{ .button_hovered, red_dim },
    .{ .button_active, red(1) },
    .{ .header, gray(0.19) },
    .{ .header_hovered, red(0.45) },
    .{ .header_active, red(0.65) },
    .{ .separator, gray(0.20) },
    .{ .separator_hovered, red_dim },
    .{ .separator_active, red(1) },
    .{ .resize_grip, gray(0.20) },
    .{ .resize_grip_hovered, red_dim },
    .{ .resize_grip_active, red(1) },
    .{ .input_text_cursor, red_bright },
    .{ .tab, gray(0.10) },
    .{ .tab_hovered, red_dim },
    .{ .tab_selected, gray(0.16) },
    .{ .tab_selected_overline, red(1) },
    .{ .tab_dimmed, gray(0.09) },
    .{ .tab_dimmed_selected, gray(0.13) },
    .{ .tab_dimmed_selected_overline, red_dim },
    .{ .docking_preview, red(0.55) },
    .{ .docking_empty_bg, gray(0.07) },
    .{ .table_header_bg, gray(0.15) },
    .{ .table_border_strong, gray(0.22) },
    .{ .table_border_light, gray(0.17) },
    .{ .text_link, red_bright },
    .{ .text_selected_bg, red(0.35) },
    .{ .drag_drop_target, red_bright },
    .{ .nav_cursor, red(1) },
    .{ .modal_window_dim_bg, .{ .x = 0, .y = 0, .z = 0, .w = 0.55 } },
    .{ .tree_lines, gray(0.28) },
};

pub fn apply(style: *ig.Style) void {
    style.window_rounding = 4;
    style.child_rounding = 4;
    style.popup_rounding = 4;
    style.frame_rounding = 3;
    style.grab_rounding = 3;
    style.tab_rounding = 3;
    style.scrollbar_rounding = 6;
    style.window_border_size = 1;
    style.frame_border_size = 0;
    style.tab_border_size = 0;
    style.window_padding = .{ .x = 8, .y = 8 };
    style.frame_padding = .{ .x = 6, .y = 4 };
    style.item_spacing = .{ .x = 8, .y = 5 };
    style.item_inner_spacing = .{ .x = 5, .y = 4 };
    style.indent_spacing = 14;

    for (palette) |entry| style.colors[@intCast(@backingInt(entry[0]))] = entry[1];
}

/// What the surface is cleared to around the docked windows — the darkest gray in the palette, linear.
pub const background = [4]f32{ 0.004, 0.004, 0.004, 1 };

/// Overlay colors, as ImGui's packed ABGR: the selection in red, colliders in a quiet green that reads
/// against both the art and the selection.
pub const selection: u32 = 0xFF4A4AE0;
pub const collider: u32 = 0x9060D060;
pub const collider_selected: u32 = 0xFF70F070;

/// One of these colors as linear values, for what a renderer draws in it — a 3D view's colliders.
pub fn toLinear(comptime abgr: u32) engine.math.Color {
    return .fromSrgb8(@truncate(abgr), @truncate(abgr >> 8), @truncate(abgr >> 16), @truncate(abgr >> 24));
}
/// A light's reach faint and warm, so a level of them stays readable; its handle's rim stronger.
pub const light: u32 = 0x6050C8F0;
pub const light_handle: u32 = 0xE050C8F0;
/// A source's reach faint and cool, apart from a light's; its handle a disc of the same blue, its rim
/// stronger.
pub const source: u32 = 0x60E8C060;
pub const source_handle: u32 = 0xFFE8C060;
pub const source_rim: u32 = 0xFF5A3A20;
/// What a camera shows, at the viewport's size: the scene's starting camera stronger than the rest.
pub const camera: u32 = 0xC0F0F0F0;
pub const camera_other: u32 = 0x50F0F0F0;
/// The grid faint, so it is there to read off without competing with the art; the lines through the
/// origin in the axis colors the inspector and the gizmo use — X red, Y green.
pub const grid: u32 = 0x1CFFFFFF;
pub const grid_x_axis: u32 = 0x803333B8;
pub const grid_y_axis: u32 = 0x80428F42;
pub const grid_z_axis: u32 = 0x80B85C33;

/// Text saying something is wrong, in the accent red: an error in the Log, what keeps a component from
/// being drawn or a scene from being saved in the inspector.
pub const error_text = ig.Vec4{ .x = 0.95, .y = 0.38, .z = 0.38, .w = 1 };

/// The Log panel's other levels: warnings amber, the rest in grays.
pub const log_warning = ig.Vec4{ .x = 0.95, .y = 0.75, .z = 0.35, .w = 1 };
pub const log_info = ig.Vec4{ .x = 0.85, .y = 0.85, .z = 0.85, .w = 1 };
pub const log_debug = ig.Vec4{ .x = 0.55, .y = 0.55, .z = 0.55, .w = 1 };

/// A selected row in the Hierarchy: the accent red, quieter than a hovered one. ImGui draws a selected
/// row in the `header` color, which the inspector's component headers use too, so the panel pushes
/// this over it rather than the palette making every header red.
pub const selected_row = red(0.32);

/// A prefab instance's name in the Hierarchy: a cool blue, apart from the grays of the rest and the red
/// of what is selected, so the instances of a level read at a glance.
pub const prefab_instance = ig.Vec4{ .x = 0.55, .y = 0.75, .z = 0.95, .w = 1 };

/// The status bar's word for a game playing: the accent red, as the toolbar's pressed Play is.
pub const playing = red_bright;

/// The UI font's size in points.
pub const font_size: f32 = 15;
/// How far down the icons sit, as a fraction of the font's size: Lucide's em box is a line's height
/// with its picture centered, where Inter's letters rest on a baseline.
pub const icon_drop = 0.12;
