pub const Core = @import("core");
const asset = @import("asset");

const transform_store = @import("world/transform_store.zig");

pub const math = @import("math");
pub const WindowSystem = Core.WindowSystem;
pub const Graphics = Core.Graphics;
pub const rendering = Core.rendering;
pub const Frame = Core.rendering.Frame;
pub const CommandBuffer = Core.rendering.CommandBuffer;
pub const Presentation = Core.Presentation;
/// Asset vocabulary and file formats. `Config`/`Manager` are deliberately absent: the runtime
/// asset *loader* was part of the deleted `src/engine/asset/` and hasn't been rebuilt yet — see
/// `src/runtime/AssetManager/`, which is still orphaned. Add them back here only once that loader
/// exists again.
pub const Asset = struct {
    pub const Kind = asset.Kind;
    pub const Uuid = asset.Uuid;
    pub const Handle = asset.Handle;
    pub const TextureHandle = asset.TextureHandle;
    pub const ShaderHandle = asset.ShaderHandle;
    pub const MetaData = asset.MetaData;
    pub const Registry = asset.Registry;
    pub const Manifest = asset.Manifest;
};
pub const camera = @import("camera/camera.zig");
pub const TransformStore = transform_store.Store;

pub const Application = Core.Application;
pub const Config = Core.Config;
pub const GraphicsApi = Core.GraphicsApi;
pub const WindowSystemApi = Core.WindowSystemApi;
pub const RuntimeContext = Core.RuntimeContext;

pub const BatchRenderer = @import("batch_renderer/BatchRenderer.zig");
