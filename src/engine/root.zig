pub const Core = @import("core");
const asset = @import("asset");

const transform_store = @import("world/transform_store.zig");

pub const WindowSystem = Core.WindowSystem;
pub const Graphics = Core.Graphics;
pub const Renderer = Core.Renderer;
pub const Presentation = Core.Presentation;
pub const Asset = struct {
    pub const Config = asset.Config;
    pub const Manager = asset.Manager;
    pub const Registry = asset.Registry;

    pub const Kind = asset.Kind;
    pub const TextureHandle = asset.TextureHandle;
    pub const ShaderHandle = asset.ShaderHandle;
};
pub const camera = @import("camera/camera.zig");
pub const TransformStore = transform_store.Store;

pub const Application = Core.Application;
pub const Config = Core.Config;
pub const GraphicsApi = Core.GraphicsApi;
pub const WindowSystemApi = Core.WindowSystemApi;
pub const RuntimeContext = Core.RuntimeContext;

pub const BatchRenderer = @import("batch_renderer/BatchRenderer.zig");
