const std = @import("std");
const builtin = @import("builtin");
const vk = @import("vulkan");
const wsi = @import("window_system_integration.zig");
const config = @import("config");
const DynamicLibrary = @import("DynamicLibrary.zig");

const bare_lib_filename = switch (builtin.os.tag) {
    .macos => "libvulkan.1.dylib",
    .linux => "libvulkan.so.1",
    .windows => "vulkan-1.dll",
    else => @compileError("unsupported Vulkan platform"),
};

// macOS only, because macOS is the only platform where the SDK is where the library comes from.
// Matches `build/app/install.zig`'s own `$VULKAN_SDK/lib/libvulkan.1.dylib` resolution.
const sdk_subdir = "lib";

const moltenvk_filename = "libMoltenVK.dylib";

const Loader = @This();

lib: DynamicLibrary,
getInstanceProcAddr: vk.PfnGetInstanceProcAddr,
/// Whether a Khronos loader sits between us and the driver, rather than us having opened an ICD
/// directly.
///
/// Load-bearing, not informational: layers and `VK_KHR_portability_enumeration` are *loader*
/// features, so requesting either against a bare ICD fails instance creation outright. A dist
/// build on macOS bundles only MoltenVK, so it is exactly that case — see `openVulkanLibrary`.
has_loader: bool,

pub const InstallMode = struct {
    portable: bool,
    dist: bool,
};

pub fn init(wsi_api: ?config.WindowSystemApi, mode: InstallMode, allocator: std.mem.Allocator, sdk_root: ?[]const u8) !Loader {
    var opened = try openVulkanLibrary(mode, allocator, sdk_root);
    errdefer opened.lib.close();

    const getInstanceProcAddr = opened.lib.lookup(vk.PfnGetInstanceProcAddr, "vkGetInstanceProcAddr") orelse return error.LoaderFnNotFound;

    if (wsi_api) |api| {
        wsi.init(api, getInstanceProcAddr);
    }

    return .{
        .lib = opened.lib,
        .getInstanceProcAddr = getInstanceProcAddr,
        .has_loader = opened.has_loader,
    };
}

const OpenedLibrary = struct {
    lib: DynamicLibrary,
    has_loader: bool,
};

fn openVulkanLibrary(mode: InstallMode, allocator: std.mem.Allocator, sdk_root: ?[]const u8) !OpenedLibrary {
    if (builtin.os.tag == .macos) {
        // The only platform with no system Vulkan at all, so the library has to come from the SDK
        // or out of the bundle.
        if (!mode.portable) {
            const root = sdk_root orelse return error.VulkanSdkNotSet;
            const path = try std.fs.path.join(allocator, &.{ root, sdk_subdir, bare_lib_filename });
            defer allocator.free(path);
            return .{ .lib = try DynamicLibrary.open(allocator, path), .has_loader = true };
        }

        // install.zig always bundles libvulkan.1.dylib and libMoltenVK.dylib
        // together for non-dist portable builds, and only libMoltenVK.dylib
        // for dist builds - pick the one that's actually there directly
        // instead of probing.
        if (mode.dist) {
            // MoltenVK is an ICD, not a loader: no layers, no portability enumeration.
            return .{ .lib = try DynamicLibrary.open(allocator, "@rpath/" ++ moltenvk_filename), .has_loader = false };
        }
        return .{ .lib = try DynamicLibrary.open(allocator, "@rpath/" ++ bare_lib_filename), .has_loader = true };
    }

    // Windows and Linux: the loader is a *system* component — `vulkan-1.dll` in System32 from the
    // driver's Vulkan Runtime, `libvulkan.so.1` from the distro's vulkan-loader package. The SDK
    // ships neither (on Windows it has only the `vulkan-1.lib` import library), so there is no SDK
    // path to point at and `VULKAN_SDK` is deliberately ignored here.
    //
    // Opening by bare name is also what lets the OS search order work for you: `LD_LIBRARY_PATH`
    // (which the SDK's setup-env.sh sets), or a DLL dropped beside the executable. Layers are
    // unaffected — the loader finds those through the registry or `*_layer.d`, not through which
    // loader binary was opened. Matches `installPortableAppWindowsLinux`, which bundles no library.
    return .{ .lib = try DynamicLibrary.open(allocator, bare_lib_filename), .has_loader = true };
}

pub fn deinit(self: *Loader) void {
    self.lib.close();
}
