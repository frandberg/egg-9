//! The scene editor's build: the editor app, built once at egg-9's root for no project — it opens one
//! at run time (`editor/CLAUDE.md`) — and its unit tests, which egg-9's own build runs (`addTests`).

const std = @import("std");

const App = @import("../build/app/App.zig");
const asset_pipeline = @import("../build/assets/assets.zig");
const fingerprint = @import("../build/internal/fingerprint.zig");
const modules = @import("../build/internal/modules.zig");

/// The editor's name: its window, its settings directory, its bundle.
pub const name = "egg-9 Editor";

/// The editor app, built with egg-9's root builder `b`, and its install (`-Deditor-kind` says how),
/// which carries the build tools beside the editor, built for its target, and `egg9`, its command
/// line. `host_tools` are the
/// tools this build runs: for the editor's own assets — its registry, `editor/assets/registry.json`,
/// is empty, since the editor serves the assets of the project it opens (`Assets.openRoot`) and its
/// own manifest only has to exist — and the fingerprint it compares a game library's with
/// (`build/internal/fingerprint.zig`). Installed as `-Deditor-kind` says.
pub fn add(b: *std.Build, host_tools: modules.Tools) App {
    const installation_kind = b.option(App.InstallationKind, "editor-kind", "How to install the editor: default, or portable to run anywhere") orelse .default;
    const engine = engineModule(b, "egg-9");

    // Its name, and what it runs builds with — egg-9's root, for New project, and the `zig` that built
    // it, so a project's game library is built by the compiler its fingerprint names — the editor's
    // own, whatever it opens. A default install names this checkout and this compiler, where they
    // are. A portable one carries both in its bundle (`portableResources`) and names them from its
    // executable's directory, resolved at startup (`project/tools.zig`'s `resolveFromExecutable`), so
    // the app needs nothing outside itself and nothing of the machine it was built on.
    const portable = installation_kind == .portable;
    const editor_options = b.addOptions();
    editor_options.addOption([:0]const u8, "name", name);
    editor_options.addOption(bool, "portable", portable);
    editor_options.addOption([:0]const u8, "engine_root", if (portable) "../" ++ bundled_engine else b.root.joinStringZ(b.allocator, "") catch @panic("OOM"));
    editor_options.addOption([:0]const u8, "zig_exe", if (portable) "../" ++ bundled_zig_exe else b.allocator.dupeSentinel(u8, b.graph.zig_exe, 0) catch @panic("OOM"));
    editor_options.addOption([]const []const u8, "tool_names", &tool_options);
    editor_options.addOption([]const u8, "cli_name", cli_name);

    const imports = editorImports(b);
    const editor_module = b.createModule(.{
        .root_source_file = b.path("editor/src/root.zig"),
        .target = engine.resolved_target.?,
        .optimize = engine.optimize.?,
        .imports = &imports,
    });
    editor_module.addOptions("editor_options", editor_options);
    editor_module.addAnonymousImport("fingerprint", .{ .root_source_file = fingerprint.makeFingerprint(b, host_tools.fingerprint.getEmittedBin(), b, engine.resolved_target.?, engine.optimize.?) });
    // The UI font and the icons merged into it (`ui/icons.zig`), embedded. Anonymous imports because
    // `@embedFile` cannot reach outside a module's own directory, and each font sits beside its license
    // in `editor/fonts/`, not among the sources.
    editor_module.addAnonymousImport("inter_ttf", .{ .root_source_file = b.path("editor/fonts/Inter-Regular.ttf") });
    editor_module.addAnonymousImport("lucide_ttf", .{ .root_source_file = b.path("editor/fonts/Lucide.ttf") });

    // The tools it carries run where it does: the host's when it is built for the host, a set of their
    // own when it is cross-compiled. Beside them, `egg9`, its command line (`src/cli.zig`).
    const carried = if (engine.resolved_target.?.query.isNative()) host_tools else modules.createTools(b, engine.resolved_target.?);
    const cli = b.addExecutable(.{
        .name = cli_name,
        .root_module = b.createModule(.{
            .root_source_file = b.path("editor/src/cli.zig"),
            .target = engine.resolved_target.?,
            .optimize = engine.optimize.?,
            // `renamex_np`, swapping an installed editor for a new one (`system_install.zig`).
            .link_libc = true,
        }),
    });
    cli.root_module.addOptions("editor_options", editor_options);
    const helpers = b.allocator.alloc(*std.Build.Step.Compile, tool_names.len + 1) catch @panic("OOM");
    helpers[0..tool_names.len].* = toolsArray(carried);
    helpers[tool_names.len] = cli;
    return App.create(b, .{
        .name = "Editor",
        .engine_builder = b,
        .installation_kind = installation_kind,
        .app_module = editor_module,
        .assets = .{
            .tools = .{
                .shader_compiler = host_tools.shader_compiler.getEmittedBin(),
                .shader_converter = host_tools.shader_converter.getEmittedBin(),
                .asset_registry = host_tools.asset_registry.getEmittedBin(),
                .asset_baker = host_tools.asset_baker.getEmittedBin(),
            },
            .registry_path = "editor/assets/registry.json",
        },
        .helpers = helpers,
        .macos_info_plist = .{ .generated = .{ .bundle_identifier = "dev.egg9.editor", .bundle_name = name } },
        .resources = if (portable) portableResources(b) else &.{},
    });
}

/// Where a portable editor's bundle carries egg-9's sources and Zig, under `Contents/Resources/`, and
/// where its executable in `Contents/MacOS/` finds them from: one directory up.
const bundled_engine = "Resources/egg-9";
const bundled_zig_exe = "Resources/zig/zig";

/// What a portable editor carries to build projects with, nothing of this machine's:
/// - **egg-9's sources**, exactly what a fetched egg-9 has — the package's `.paths` — so a project
///   built against them (`--fork`, `project/tools.zig`) hashes to the editor's fingerprint, which is of
///   those files under `src/` (`build/internal/fingerprint.zig`);
/// - **the Zig release it builds them with** (`zig_toolchain`, fetched only here): the executable and
///   its `lib/`, beside each other, where it looks for it.
fn portableResources(b: *std.Build) []const App.Resource {
    var resources: std.ArrayList(App.Resource) = .empty;
    for (packagePaths(b)) |path| {
        const stat = b.root.root_dir.handle.statFile(b.graph.io, path, .{}) catch |err|
            std.debug.panic("build.zig.zon lists '{s}' in .paths, which cannot be read: {t}", .{ path, err });
        resources.append(b.allocator, .{
            .source = b.path(path),
            .dest = b.pathJoin(&.{ std.fs.path.basename(bundled_engine), path }),
            .kind = if (stat.kind == .directory) .directory else .file,
        }) catch @panic("OOM");
    }
    // Configure runs again once it is fetched.
    if (b.lazyDependency("zig_toolchain", .{})) |zig| {
        resources.append(b.allocator, .{ .source = zig.path("zig"), .dest = "zig/zig", .kind = .file }) catch @panic("OOM");
        resources.append(b.allocator, .{ .source = zig.path("lib"), .dest = "zig/lib", .kind = .directory }) catch @panic("OOM");
    }
    return resources.items;
}

/// The paths `build.zig.zon` says egg-9's package is: what a project fetching egg-9 gets.
fn packagePaths(b: *std.Build) []const []const u8 {
    const source = b.root.root_dir.handle.readFileAllocOptions(b.graph.io, "build.zig.zon", b.allocator, .limited(1 << 20), .of(u8), 0) catch |err|
        std.debug.panic("cannot read build.zig.zon: {t}", .{err});
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    const package = std.zon.parse.fromSlice(struct { paths: []const []const u8 }, .{
        .gpa = b.allocator,
        .arena = b.allocator,
        .source = source,
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = true,
    }) catch |err| {
        diagnostics.log("build.zig.zon");
        std.debug.panic("cannot read build.zig.zon's .paths: {t}", .{err});
    };
    return package.paths;
}

/// The editor's unit tests, as a step: its logic that needs no window or device — viewport mappings,
/// input routing, selection, history. A root of their own, since `root.zig` is a whole app, which a
/// test binary cannot be. The options are fixed here: the tests need them to compile and read none.
pub fn addTests(b: *std.Build) *std.Build.Step {
    const engine = engineModule(b, "egg-9");
    const options = b.addOptions();
    options.addOption([:0]const u8, "name", name);
    options.addOption(bool, "portable", false);
    inline for (.{ "engine_root", "zig_exe" }) |option| options.addOption([:0]const u8, option, "test-" ++ option);
    options.addOption([]const []const u8, "tool_names", &tool_options);
    options.addOption([]const u8, "cli_name", cli_name);
    const imports = editorImports(b);
    const tests_module = b.createModule(.{
        .root_source_file = b.path("editor/src/tests.zig"),
        .target = engine.resolved_target.?,
        .optimize = engine.optimize.?,
        .imports = &imports,
    });
    tests_module.addOptions("editor_options", options);
    // A real mixer, with no output, lent a played game as the editor's runtime lends its own: imported
    // by the play session's tests alone, which the editor's own module never names (root `CLAUDE.md`,
    // Structure, the recorded exception).
    tests_module.addImport("mixer", engineModule(b, "mixer"));
    tests_module.addAnonymousImport("fingerprint", .{ .root_source_file = b.addWriteFiles().add("fingerprint.zig", "pub const fingerprint = \"test-fingerprint\";\n") });
    return &b.addRunArtifact(b.addTest(.{ .root_module = tests_module })).step;
}

/// The engine's modules the editor imports, by the names it imports them as.
fn editorImports(engine_builder: *std.Build) [7]std.Build.Module.Import {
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
        // The platform's own folder picker, for Open project, New project and Export.
        .{ .name = "file_dialog", .module = engineModule(engine_builder, "file_dialog") },
    };
}

/// The tools as the executables `App` installs beside the editor.
fn toolsArray(tools: modules.Tools) [tool_names.len]*std.Build.Step.Compile {
    var array: [tool_names.len]*std.Build.Step.Compile = undefined;
    inline for (tool_names, 0..) |tool, index| array[index] = @field(tools, tool);
    return array;
}

const tool_names = @typeInfo(modules.Tools).@"struct".field_names;

/// `egg9`'s executable: what the editor runs every build of a project through, found beside it.
pub const cli_name = "egg9";

/// The tools by the names the editor passes them under, which a project's build reads them by
/// (`asset_pipeline.artifact_names`), in the order of `modules.Tools`.
const tool_options = [_][]const u8{
    asset_pipeline.artifact_names.shader_compiler,
    asset_pipeline.artifact_names.shader_converter,
    asset_pipeline.artifact_names.asset_registry,
    asset_pipeline.artifact_names.asset_baker,
    asset_pipeline.artifact_names.fingerprint,
    asset_pipeline.artifact_names.darwin_extractor,
    asset_pipeline.artifact_names.darwin_generator,
};

fn engineModule(engine_builder: *std.Build, module_name: []const u8) *std.Build.Module {
    return engine_builder.modules.get(module_name) orelse std.debug.panic("egg-9 has no module '{s}'", .{module_name});
}
