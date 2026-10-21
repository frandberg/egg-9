//! ImGui's docking flags the bindings stop short of.

const ig = @import("dear_imgui");

/// `ImGuiDockNodeFlags_DockSpace`, one of ImGui's private flags, which the bindings' `DockNodeFlags`
/// does not include. A node made with DockBuilder (`ig.internal.dockBuilderAddNodeEx`) must carry it, or ImGui
/// treats it as a floating dock node and the dockspace submitted over it later does not adopt it.
pub const dockspace_node_flags: ig.DockNodeFlags = @bitCast(@as(c_int, 1 << 10));
