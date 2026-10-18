# Design: `engine.game` becomes `engine.applet`, and the engine's wording made neutral

**Status: superseded 2026-10-18, never started** — by `docs/design/app-is-the-game.md`: the hosted
piece became the app itself, so it needs no name of its own. Kept as the record of the names weighed.
The wording half (neutral words for whoever builds on the engine) survives as a listed next step in
the root `CLAUDE.md`.

**Was:** planned 2026-10-15, not started. Written at commit `f38c2e0`, before any of it. The
counts and line numbers below are from that commit, so re-check them before relying on them.

## Why

egg-9 calls the piece a host runs a **game**: `engine.game` (`Services`, `Request`, `Hosted(Game)`,
`check`/`validate`), `shell.Desc.game`, and the editor's `game` module. The engine is meant to be a
**real-time application engine**, and games are only one kind of program built on it. Two things
were settled with the user before this was written:

- **The new name is `applet`.** An `Application` (the runtime contract) hosts applets: the shell runs
  one on its own, and the editor plays one. Nothing else in the tree uses the word. The other names
  considered lose for these reasons:
  - **`app` or `Application`** is already the runtime contract, and the editor is one.
  - **`program`** is the docs' word for any executable.
  - **`sim`** reads as the physics step next to `physics/`, and a viewer is not a simulation.
  - **`guest`** is an odd name for the main thing a project writes.
- **Scope:** the rename covers the interface, its hosts and the editor's contract. It also covers
  every place "game" means whoever builds on the engine: the shared-library test "Would a game call
  it?", "every game writes it", and the root headline "game/graphics engine".
- **The sandbox stays a game.** It is a platformer, so its `Game` type, `sandbox/src/game/` and its
  own `game` module keep their names. To the engine, it is an applet.

Nothing behaves differently afterwards. No settings directory, bundle id, ini file, executable name
or asset contains "game" (checked), so nothing a user has on disk moves.

**What the rename touches:**
- About 40 code identifiers in 18 files.
- About 800 uses of the word in comments and docs:
  - about 380 about the interface;
  - about 230 using "game" for any consumer of the engine;
  - the rest are the sandbox, genre examples, third-party names, and history.

## Decisions

1. **The editor's contract becomes "the module *is* the applet type".**
   - Today the editor imports a module named `game` and reads `.Game` from it.
   - Renaming that export to `Applet` would mean the sandbox's module re-exporting `Game` as
     `Applet`. That is two names for one type, which root `CLAUDE.md` rules out: "One spelling per
     thing", and "A facade re-exports; it does not define".
   - Instead, the root file of the applet module is the type itself:
     - the editor writes `const Applet = @import("applet");`;
     - the sandbox program writes `.applet = @import("game")`.
   - That way the contract names no declaration.
   - The cost is turning `sandbox/src/game/Game.zig` into a file-level struct. The struct body runs
     from about line 103 to 415 and would be dedented.
   - It also fixes a casing problem. `Game.zig` is PascalCase today but has no top-level fields; as a
     file-level struct it would.
2. **The replacement word depends on what "game" means where it appears**, for every use that isn't
   about the sandbox:
   - **"applet"** for the hosted piece, and wherever a project's own logic lives ("applet code",
     "Would an applet call it?").
   - **"project"** for build and product identity: name, bundle id, registry, atlases, settings.
     "Per-game editor" becomes "per-project editor", matching `editor/build.zig`'s `Project`.
   - **"the caller" or "the owner"** for whoever uses the physics or scene API. Never "the user",
     which clashes with `physics.World(User)`.
   - **"program"** for any executable.
   - **Never "app" or "application"** for this meaning. `Application` is the runtime contract and
     the editor is one, so "Would an application call it?" would include the editor, and the test
     would stop meaning anything.
3. **These stay as they are:**
   - the sandbox and its gameplay (player, coins, saw);
   - examples where "game" is the genre and the example really is a game ("a platformer follows the
     player, a strategy game pans");
   - Godot's "when a game is exported", the `Games-by-Mason` URLs, and the Unity/Unreal comparisons.

   Sentences that *assume* every consumer is a game still change. For example, "a visible gameplay
   decision" becomes neutral wording.
4. **History:**
   - **Removed identifiers keep their spelling**, because they name what existed: `game.Art`,
     `Game.art`, `Game(config)`, `engine.game.Shell`, `game_scene`.
   - **Identifiers that still exist are updated wherever they are cited**, including the "Also done"
     log in the root `CLAUDE.md`.
   - **`docs/design/game-shell.md` becomes `docs/design/applet-shell.md`.**
     - Its status block switches to current identifiers and gets one line recording the rename, with
       its date.
     - Its body stays as the record written before the design was built.
     - Four links to it need fixing: in the root, `sandbox/`, `editor/` and `src/engine/`
       `CLAUDE.md`.

## Commits (straight to main, in order)

### 1. "The sandbox's game module is its type"

This changes no behaviour; it is the prerequisite for decision 1.

- **`sandbox/src/game/Game.zig`:**
  - The `pub const Game = struct {…}` body moves to file scope, keeping `const Self = @This();`.
  - The private helpers stay as file-level declarations before the fields: `Level`, `Sprite`,
    `Player`, `Pose`, the tuning constants and `backgrounds`. `jump_keys` and `approach` stay after
    the fields.
  - The struct's doc comment merges into the file's `//!`.
  - Run `zig fmt` on the file.
- **Delete `sandbox/src/game/root.zig`.**
- **`sandbox/build.zig`:** `game_module`'s `root_source_file` becomes `sandbox/src/game/Game.zig`.
- **`sandbox/src/root.zig`:** `.game = @import("game")`.
- **`editor/src/components.zig`:** `pub const Game = @import("game");`.
- **Docs:**
  - `editor/CLAUDE.md`'s contract paragraph says the module is the type.
  - `sandbox/CLAUDE.md`'s description of `src/game/` says the same, replacing "`root.zig` exporting
    `Game` plus how the art is shown", which was already out of date.

### 2. "`engine.game` is `engine.applet`"

This commit renames the code, its strings and its test names, and updates the prose that describes
the interface.

- **`src/engine/game/game.zig` becomes `src/engine/applet/applet.zig`:**
  - The type parameter `Game` becomes `Applet`, and the field `Hosted.game` becomes `.applet`.
  - In the messages:
    - `"engine.game: "` becomes `"engine.applet: "`;
    - "a game is a struct type" becomes "an applet is a struct type";
    - "— a game declares" becomes "— an applet declares".
  - The expected signatures name `engine.applet.Services` and `engine.applet.Request`.
  - The five test names say "applet".
  - None of the `check` tests match on "game", so they still pass after the rewording.
- **`src/engine/root.zig`:**
  - `pub const applet = @import("applet/applet.zig")`.
  - Update the test-collection line (`:118`) too. If it is lost, the file's tests silently stop
    running (root `CLAUDE.md`).
- **`src/shell/root.zig`:**
  - `Desc.game` becomes `Desc.applet`.
  - `const applet = engine.applet;`
  - `hosted: applet.Hosted(Applet)`.
  - The compile error becomes "shell.Shell: an applet draws to its window…".
- **`sandbox/src/root.zig`:** `.applet = @import("game")`.
- **`sandbox/src/game/Game.zig`:**
  - `engine.game.Services` and `.Request` become `engine.applet.*`.
  - The doc comment says the sandbox's game is an applet: "A game, and to the engine an applet".
- **The editor:**
  - **`editor/build.zig`:**
    - `Project.game_module` becomes `applet_module`, imported as
      `.{ .name = "applet", .module = project.applet_module }`.
    - `Project`'s doc comment says "the project the editor is built for".
  - **`build.zig:48`:** `.applet_module = sandbox_built.game_module`. The sandbox's own
    `Built.game_module` keeps its name, because it is the sandbox's game.
  - **`editor/src/components.zig`:**
    - `pub const Applet = @import("applet");`, checked by `engine.applet.validate(Applet)`.
    - The compile errors become "the applet's Components need…".
    - Its test name says "applet".
  - **`editor/src/play/PlaySession.zig`:**
    - `PlaySession(comptime Applet: type)`.
    - `engine.game.*` becomes `engine.applet.*`, and `.game = undefined` becomes
      `.applet = undefined`.
    - The test name becomes "paused, the applet does not update; a step updates it exactly once".
      `editor/CLAUDE.md` quotes this name word for word, so change both together.
  - **`editor/src/Application.zig`:**
    - `PlaySession(components.Applet)` and `engine.applet.Services`.
    - The status and log strings change: "applet update failed", "stopped by the applet", and so on.
  - **`editor/src/scene_view/SceneView.zig`:**
    - `gameEvent` becomes `appletEvent`; it has one caller.
    - The tilemap error string says "the applet's components".
- **`tests/assets/asset_set.zig`:** the local `games` becomes `applets`, and its comment changes to
  match.
- **Interface prose:** every sentence about the hosted piece, in comments and in docs. The main
  places:
  - `src/engine/CLAUDE.md`: the `## game/` section becomes `## applet/`, and its intro line changes.
  - `src/shell/CLAUDE.md` and the doc comment in `src/shell/root.zig`.
  - `editor/CLAUDE.md`: the build-per-project contract, Play, and `PlaySession`.
  - `src/core/CLAUDE.md`, plus `Assets.zig`, `InputState.zig` and `Input.zig`.
  - `src/application/CLAUDE.md`, `src/runtime/AssetManager/Manager.zig`, `AssetSet.zig` and
    `vulkan/backend.zig:128`.
  - The root `CLAUDE.md`'s architecture diagram and its "Where the rules live" index lines.
- **The design doc:** rename `docs/design/game-shell.md` as described in decision 4.
- **Record the reasoning:**
  - Add a bullet to the `applet/` section of `src/engine/CLAUDE.md`: "**`applet`, not `game`: a
    rename**". It says:
    - what an applet is;
    - the four names it beat, from "Why";
    - that the sandbox's `Game` is a game written as an applet.
  - Add an entry to the root `CLAUDE.md`'s **Naming** design principle: `applet` for the piece a
    host runs, pointing to `src/engine/CLAUDE.md`.

### 3. "An engine for real-time applications"

This commit covers the general wording, following decisions 2 and 3.

- **Root `CLAUDE.md`:**
  - The headline becomes "egg-9 is a small Zig engine for real-time applications, games among them,
    with a Vulkan backend…".
  - "This is a game engine:" becomes "This is an engine for real-time applications:".
  - The shared-library principle and checklist item 5 become "Would an applet call it?", "shared by
    applets and the editor", and so on.
    - The same test is restated in `src/engine/CLAUDE.md` (about line 884),
      `editor/src/panels/Inspector.zig:129` and `editor/src/scene_view/SceneDrawing.zig:8`; reword
      those the same way.
  - "Scene and game data" becomes "Scene and applet data".
  - "Knows no game types" becomes "knows no applet types".
  - In the "Also done" log: "game code" becomes "applet code", "per-game" becomes "per-project", and
    "no game's identities" becomes "no project's identities".
- **Physics** uses "the caller" or "the owner": `World.zig` (22 uses), `BodyDesc`, `broad`,
  `physics.zig`, `dynamics_test.zig`, `invariants_test.zig` and `tilemap/`. The test "a contact the
  game disables between the phases is not resolved" becomes "…the caller disables…".
- **Scene** uses "applet": `scene.zig`, `scene_test.zig`, `serialize.zig`. The test "…version of the
  game's components still loads" becomes "…of its components…".
- **The error string** "…in-play state belongs in the game's live entity type" becomes "…in a live
  entity type". It appears in `serialize.zig:353` and `utils/slot_map.zig:27`, and is quoted in
  `src/engine/CLAUDE.md` (about line 963); change all three together.
- **Everything else the inventory classed as a general consumer:**
  - **Engine:**
    - the `engine/root.zig` facade doc;
    - `renderer2d` (`Lines`, `Renderer2D`, `tilemaps`).
  - **Core:**
    - `core/input/keys.zig`: "a game bound its jump" becomes "the sandbox bound its jump", and the
      same in `src/core/CLAUDE.md`, since it really was the sandbox.
  - **ImGui:** `inspector.zig`, `Gui.zig`, `Viewport.zig`; "in-game UI" becomes "in-app UI".
  - **Utils:** `LogBuffer.zig` ("in-app console") and `time.zig`.
  - **Other modules:**
    - `math/Grid.zig`;
    - `assets/format/*`;
    - `application/interface.zig` and `application/root.zig`.
  - **Editor:** the comments about the project's identity in `build.zig`, `Catalog`, `AssetBrowser`,
    `widgets`, `clipboard` and `Document`.
  - **Build and benchmarks:**
    - `build/assets/assets.zig`: the doc example's `game_module` becomes `applet_module`;
    - `bench/`;
    - `build/internal/modules.zig:114`.
  - **Docs:** the general lines in the `CLAUDE.md` files of `src/assets`, `src/imgui`,
    `src/runtime`, `editor/` and `sandbox/`.
  - **`SceneView.zig:413`:** "a game of finding a tile" becomes "a hunt for a tile", as
    `editor/CLAUDE.md` already says.

## After the commits

- **Memory:**
  - update `engine-library-sandbox-use-case.md` so its "would a game call this?" becomes "would an
    applet call this?";
  - add a `user` memory: egg-9 is a real-time application engine, not a game engine, so avoid
    game-centric names in the engine and the editor, and call the hosted piece an applet;
  - add the matching line to `MEMORY.md`.
- **This document:** set its status to implemented, and remove the root `CLAUDE.md`'s "Next" bullet
  that points here.

## Verification

- **Baseline first.** Before changing anything, run `zig build test --summary all` and note each
  step's test count.
- **After each commit:**
  - `zig build`, which builds the engine, the sandbox and the editor;
  - `zig build test --summary all`, where every step's count must equal the baseline (renames don't
    change counts, and deleting `sandbox/src/game/root.zig` removes no test);
  - `zig fmt --check` on the changed `.zig` files.
- **Compile error, by inversion:**
  - Temporarily rename `Components` in `Game.zig` and run `zig build`.
  - Expect `engine.applet: …Game must declare \`pub const Components\`…` through the shell, and the
    editor's equivalent through `components.zig`.
  - Restore the file from a copy in the scratchpad.
- **Grep audit, at the end:**
  - `git grep -nE '\bengine\.game\b|\.game\b|gameEvent|Hosted\(Game\)|game_module'` should match
    only:
    - history that cites removed names;
    - the sandbox's own `game_module` (`sandbox/build.zig`, and `build.zig`'s
      `sandbox_built.game_module`).
  - Then read through every hit of `git grep -niwE 'games?|gameplay'`. Each must be the sandbox, a
    genre example, a third-party name, or a removed name in history.
- **Smoke tests**, each on the installed binary with an interrupt within seconds:
  - `zig build install && ./zig-out/bin/Sandbox & pid=$!; sleep 3; kill -INT "$pid"; wait "$pid"`
    should log no errors;
  - the same with `./zig-out/bin/Editor`.
- **Play probe:**
  - Add a temporary patch to `editor/src/Application.zig` that starts Play on the first rendered
    frame and stops it about 120 frames later.
  - Run it on the installed editor, and check the log shows play starting and stopping with no error.
  - Restore the file from a copy in the scratchpad.
- **Not run:** `test-gpu` and `test-golden`. Neither reaches `engine.game` or the hosts.
