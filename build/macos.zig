const std = @import("std");
const vulkan_loader = @import("vulkan_loader.zig");

pub const VulkanRuntimeMode = enum {
    loader,
    moltenvk_direct,
};

pub const VulkanRuntime = struct {
    b: *std.Build,
    mode: VulkanRuntimeMode,
    options_import: std.Build.Module.Import,
    moltenvk_lib_dir: std.Build.LazyPath,
    moltenvk_dylib: std.Build.LazyPath,
    icd_manifest: ?std.Build.LazyPath,
    loader: ?*std.Build.Step.Compile,

    pub fn libraryName(self: VulkanRuntime) []const u8 {
        return switch (self.mode) {
            .loader => "vulkan",
            .moltenvk_direct => "MoltenVK",
        };
    }

    pub fn addOptionsImport(self: VulkanRuntime, module: *std.Build.Module) void {
        module.addImport(self.options_import.name, self.options_import.module);
    }

    pub fn link(self: VulkanRuntime, module: *std.Build.Module) void {
        module.addRPathSpecial("@executable_path");

        switch (self.mode) {
            .loader => {
                module.linkLibrary(self.loader.?);
            },
            .moltenvk_direct => {
                module.addLibraryPath(self.moltenvk_lib_dir);
                module.linkSystemLibrary("MoltenVK", .{});
            },
        }
    }

    pub fn installFor(self: VulkanRuntime, exe: *std.Build.Step.Compile) void {
        exe.root_module.addRPathSpecial("@executable_path");

        const install_moltenvk = self.b.addInstallBinFile(self.moltenvk_dylib, "libMoltenVK.dylib");
        self.b.getInstallStep().dependOn(&install_moltenvk.step);

        if (self.loader) |loader| {
            const install_loader = self.b.addInstallBinFile(loader.getEmittedBin(), "libvulkan.dylib");
            const install_versioned_loader = self.b.addInstallBinFile(loader.getEmittedBin(), "libvulkan.1.dylib");
            self.b.getInstallStep().dependOn(&install_loader.step);
            self.b.getInstallStep().dependOn(&install_versioned_loader.step);
        }

        if (self.icd_manifest) |icd_manifest| {
            const install_icd = self.b.addInstallBinFile(icd_manifest, icdManifestInstallPath);
            self.b.getInstallStep().dependOn(&install_icd.step);
        }
    }

    pub fn configureRun(self: VulkanRuntime, run: *std.Build.Step.Run) void {
        run.step.dependOn(self.b.getInstallStep());

        const bin_dir = self.b.getInstallPath(.bin, "");
        run.setEnvironmentVariable("DYLD_LIBRARY_PATH", bin_dir);

        if (self.mode == .loader) {
            run.setEnvironmentVariable(
                "VK_ICD_FILENAMES",
                self.b.getInstallPath(.bin, icdManifestInstallPath),
            );
        }
    }
};

pub fn configureVulkan(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) VulkanRuntime {
    if (target.result.os.tag != .macos) {
        @panic("build/macos.zig only supports macOS targets");
    }

    const mode = b.option(
        VulkanRuntimeMode,
        "macos-vulkan-runtime",
        "macOS Vulkan runtime: loader or moltenvk_direct",
    ) orelse defaultRuntimeMode(optimize);

    const moltenvk = b.dependency("moltenvk", .{});
    const moltenvk_lib_dir = moltenvk.path(moltenvkDylibDir);
    const moltenvk_dylib = moltenvk.path(moltenvkDylibPath);

    const loader = switch (mode) {
        .loader => vulkan_loader.addVulkanLoader(b, target, optimize, vulkan_loader.resolveOptions(b, target)),
        .moltenvk_direct => null,
    };
    const icd_manifest = switch (mode) {
        .loader => createMoltenVkIcdManifest(b),
        .moltenvk_direct => null,
    };

    const options = b.addOptions();
    options.addOption([]const u8, "library_name", runtimeLibraryName(mode));
    options.addOption([]const u8, "runtime_mode", @tagName(mode));
    options.addOption(bool, "uses_loader", mode == .loader);

    return .{
        .b = b,
        .mode = mode,
        .options_import = .{
            .name = "macos_vulkan_runtime",
            .module = options.createModule(),
        },
        .moltenvk_lib_dir = moltenvk_lib_dir,
        .moltenvk_dylib = moltenvk_dylib,
        .icd_manifest = icd_manifest,
        .loader = loader,
    };
}

fn defaultRuntimeMode(optimize: std.builtin.OptimizeMode) VulkanRuntimeMode {
    return switch (optimize) {
        .Debug => .loader,
        .ReleaseSafe, .ReleaseFast, .ReleaseSmall => .moltenvk_direct,
    };
}

fn runtimeLibraryName(mode: VulkanRuntimeMode) []const u8 {
    return switch (mode) {
        .loader => "vulkan",
        .moltenvk_direct => "MoltenVK",
    };
}

fn createMoltenVkIcdManifest(b: *std.Build) std.Build.LazyPath {
    const write_files = b.addWriteFiles();
    return write_files.add("MoltenVK_icd.json", moltenvkIcdJson);
}

const moltenvkDylibDir = "MoltenVK/dylib/macOS";
const moltenvkDylibPath = moltenvkDylibDir ++ "/libMoltenVK.dylib";
const icdManifestInstallPath = "vulkan/icd.d/MoltenVK_icd.json";

const moltenvkIcdJson =
    \\\{
    \\  "file_format_version": "1.0.1",
    \\  "ICD": {
    \\    "library_path": "../../libMoltenVK.dylib",
    \\    "api_version": "1.3.0"
    \\  }
    \\\}
;
