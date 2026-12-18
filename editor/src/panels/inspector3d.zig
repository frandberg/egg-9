//! What the Inspector shows of a 3D scene alone: why a mesh draws nothing. The Inspector and the Scene
//! panel call each at the point they call `inspector2d`'s of the same name, each answered as a 3D scene —
//! no prefabs, no animators, no settings beyond what every kind has — has it.

const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const document_file = @import("../document/document.zig");
const SceneView2D = @import("../scene_view2d/SceneView2D.zig");
const SceneView3D = @import("../scene_view3d/SceneView3D.zig");
const SceneDrawing2D = @import("../scene_view2d/SceneDrawing2D.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const Widgets = @import("widgets.zig").Widgets;
const Request = @import("Inspector.zig").Request;
const theme = @import("../ui/theme.zig");

const ig = imgui.ig;

const Document = document_file.Document(.scene3d);
const Scene = Document.Scene;
const EntityUuid = engine.asset.EntityUuid;

/// The widgets' 3D parts: with `primary`, the mesh a body may be fitted to.
pub fn fillWidgets(widgets: *Widgets, document: *Document, primary: ?EntityUuid) void {
    const uuid = primary orelse return;
    widgets.body_fit = .{
        .fit = document.authoring.findFit(uuid),
        .has_mesh = document.isSelectionDrawing(.mesh),
    };
}

/// No component is a prefab's override.
pub fn showOverride(_: *Document, _: EntityUuid, comptime _: Scene.Component, _: *const RegistryIndex) void {}

/// Nothing below the components.
pub fn showSections(_: *Document, _: EntityUuid, _: imgui.inspector.Inspector(Widgets), _: *const RegistryIndex) ?Request {
    return null;
}

/// Why the primary's mesh draws nothing, which would otherwise show only as nothing where it stands.
pub fn showDrawFailures(_: *Document, primary: EntityUuid, _: *SceneView2D, view3d: *const SceneView3D, _: *engine.AssetSet) void {
    if (view3d.drawing.findFailure(primary)) |err| ig.textColored(theme.error_text, "Cannot draw: %s", @errorName(err).ptr);
}

/// Nothing beyond what every kind's settings have.
pub fn showSettings(_: *Document, _: imgui.inspector.Inspector(Widgets), _: *const SceneDrawing2D) void {}
