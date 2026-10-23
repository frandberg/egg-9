//! The scene editor's build: the editor app, built once for no project — it opens one at run time
//! (`editor/CLAUDE.md`) — and its unit tests, which egg-9's own build runs (`addTests`). egg-9's root
//! builds it for `zig build editor` there; `egg9.project.add` builds it in a project, run on that
//! project.
//!
//! **Through the engine's builder.** The editor's sources, its fonts and the engine's modules are
//! reached through `engine_builder` — the builder that ran egg-9's `build()` — never through the
//! caller's `b`, whose paths are a project's. So the same call builds the editor anywhere.

const std = @import("std");

const App = @import("../build/app/App.zig");
const asset_pipeline = @import("../build/assets/assets.zig");

/// The editor's name: its window, its settings directory, its bundle.
pub const name = "egg-9 Editor";

/// The editor app, built with `b`, and its install (`-Deditor-kind` says how). Its own registry,
/// `editor/assets/registry.json`, is empty: the editor serves the assets of the project it opens
/// (`Assets.openRoot`), and its own manifest only has to exist.
pub fn add(b: *std.Build, engine_builder: *std.Build, tools: asset_pipeline.Tools) App {
    const installation_kind = b.option(App.InstallationKind, "editor-kind", "How to install the editor: default, portable or dist") orelse .default;
    const engine = engineModule(engine_builder, "egg-9");

    // Its name, and what it runs builds with — egg-9's root, for New project, and the `zig` that built
    // it, so a project's game library carries the editor's fingerprint — the editor's own, whatever it
    // opens.
    const editor_options = b.addOptions();
    editor_options.addOption([:0]const u8, "name", name);
    editor_options.addOption([:0]const u8, "engine_root", engine_builder.root.joinStringZ(b.allocator, "") catch @panic("OOM"));
    editor_options.addOption([:0]const u8, "zig_exe", b.allocator.dupeSentinel(u8, b.graph.zig_exe, 0) catch @panic("OOM"));

    const imports = editorImports(engine_builder);
    const editor_module = engine_builder.createModule(.{
        .root_source_file = engine_builder.path("editor/src/root.zig"),
        .target = engine.resolved_target.?,
        .optimize = engine.optimize.?,
        .imports = &imports,
    });
    editor_module.addOptions("editor_options", editor_options);
    // The UI font and the icons merged into it (`ui/icons.zig`), embedded. Anonymous imports because
    // `@embedFile` cannot reach outside a module's own directory, and each font sits beside its licence
    // in `editor/fonts/`, not among the sources.
    editor_module.addAnonymousImport("inter_ttf", .{ .root_source_file = engine_builder.path("editor/fonts/Inter-Regular.ttf") });
    editor_module.addAnonymousImport("lucide_ttf", .{ .root_source_file = engine_builder.path("editor/fonts/Lucide.ttf") });
    editor_module.linkLibrary(createFolderPicker(engine_builder, engine.resolved_target.?, engine.optimize.?));

    return App.create(b, .{
        .name = "Editor",
        .engine_builder = engine_builder,
        .installation_kind = installation_kind,
        .app_module = editor_module,
        .assets = .{ .tools = tools, .registry_path = "editor/assets/registry.json", .registry_builder = engine_builder },
        .gfx_backend = .vulkan,
        .macos_info_plist = .{ .generated = .{ .bundle_identifier = "dev.egg9.editor", .bundle_name = name } },
    });
}

/// The editor's unit tests, as a step: its logic that needs no window or device — viewport mappings,
/// input routing, selection, history. A root of their own, since `root.zig` is a whole app, which a
/// test binary cannot be. The options are fixed here: the tests need them to compile and read none.
pub fn addTests(b: *std.Build) *std.Build.Step {
    const engine = engineModule(b, "egg-9");
    const options = b.addOptions();
    options.addOption([:0]const u8, "name", name);
    inline for (.{ "engine_root", "zig_exe" }) |option| options.addOption([:0]const u8, option, "test-" ++ option);
    const imports = editorImports(b);
    const tests_module = b.createModule(.{
        .root_source_file = b.path("editor/src/tests.zig"),
        .target = engine.resolved_target.?,
        .optimize = engine.optimize.?,
        .imports = &imports,
    });
    tests_module.addOptions("editor_options", options);
    // The tests compile what calls the picker, though none opens it.
    tests_module.linkLibrary(createFolderPicker(b, engine.resolved_target.?, engine.optimize.?));
    return &b.addRunArtifact(b.addTest(.{ .root_module = tests_module })).step;
}

/// nativefiledialog-extended, the native folder picker behind `ui/folder_picker.zig`: the one source
/// its own CMake build picks for the target's OS — on Linux the XDG desktop portal over D-Bus, not
/// GTK, so `dbus-1` is the one system library it needs there (`build/CLAUDE.md`).
fn createFolderPicker(engine_builder: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const upstream = engine_builder.dependency("nfd", .{});
    const library = engine_builder.addLibrary(.{
        .name = "nfd",
        .root_module = engine_builder.createModule(.{
            .target = target,
            // As ImGuizmo's: C++ compiled in Debug traps on what its authors never sanitised.
            .optimize = if (optimize == .debug) .safe else optimize,
            .link_libc = true,
        }),
    });
    const module = library.root_module;
    module.addIncludePath(upstream.path("src/include"));
    // As its CMake build compiles it with GCC or Clang.
    const cpp_flags: []const []const u8 = &.{ "-fno-exceptions", "-fno-rtti" };
    switch (target.result.os.tag) {
        .macos => {
            // Folders only, never a type filter: the filter API of macOS 11 and its framework go unused.
            module.addCSourceFile(.{ .file = upstream.path("src/nfd_cocoa.m"), .flags = &.{"-DNFD_MACOS_ALLOWEDCONTENTTYPES=0"} });
            module.linkFramework("AppKit", .{});
        },
        .windows => {
            module.link_libcpp = true;
            module.addCSourceFile(.{ .file = upstream.path("src/nfd_win.cpp"), .flags = cpp_flags });
            for ([_][]const u8{ "ole32", "uuid", "shell32" }) |system| module.linkSystemLibrary(system, .{});
        },
        .linux => {
            module.link_libcpp = true;
            module.addCSourceFile(.{ .file = upstream.path("src/nfd_portal.cpp"), .flags = cpp_flags ++ &[_][]const u8{"-DNFD_PORTAL"} });
            module.linkSystemLibrary("dbus-1", .{});
        },
        else => std.debug.panic("the editor's folder picker has no backend for {t}", .{target.result.os.tag}),
    }
    return library;
}

/// The engine's modules the editor imports, by the names it imports them as.
fn editorImports(engine_builder: *std.Build) [6]std.Build.Module.Import {
    return .{
        .{ .name = "egg-9", .module = engineModule(engine_builder, "egg-9") },
        .{ .name = "application", .module = engineModule(engine_builder, "application") },
        .{ .name = "imgui_integration", .module = engineModule(engine_builder, "imgui_integration") },
        // The authoring formats — the registry the registry index reads — which the engine facade does
        // not re-export: a game has no use for them.
        .{ .name = "asset", .module = engineModule(engine_builder, "asset") },
        // `isBoundedString` and its kin, for carrying an edit across a selection leaf by leaf.
        .{ .name = "utils", .module = engineModule(engine_builder, "utils") },
        // The registry's one write path, for registering what the editor makes: a scene, a prefab.
        .{ .name = "registry_ops", .module = engineModule(engine_builder, "registry_ops") },
    };
}

fn engineModule(engine_builder: *std.Build, module_name: []const u8) *std.Build.Module {
    return engine_builder.modules.get(module_name) orelse std.debug.panic("egg-9 has no module '{s}'", .{module_name});
}
