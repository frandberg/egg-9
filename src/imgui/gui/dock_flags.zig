//! ImGui's docking flags the bindings stop short of.

const ig = @import("dear_imgui");

/// `ImGuiDockNodeFlags_DockSpace`, one of the private flags the bindings' `DockNodeFlags` stops short
/// of: a node made by DockBuilder must carry it, or ImGui treats it as a floating dock node and the
/// dockspace submitted over it later does not adopt it. Named here so a layout says what it means
/// rather than `1 << 10`.
pub const dockspace_node_flags: ig.DockNodeFlags = @bitCast(@as(c_int, 1 << 10));
