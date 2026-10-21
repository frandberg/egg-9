# editor/

The scene editor: a separate app, like `examples/platformer/`, built on `imgui_integration` (`src/imgui/`). The
root `CLAUDE.md` holds the build and smoke-test commands; `src/imgui/CLAUDE.md` holds the ImGui
integration's rules.

- In a project, `zig build editor` runs it; `zig build install` installs `zig-out/bin/Editor`. Smoke-test the
  installed binary with the same interrupt-within-seconds rule as the platformer.
- **The editor is an app like any other** (`application`, `src/application/CLAUDE.md`): it declares
  one canvas, `.main`, which its UI draws to, and `on_close = .ask`; its program (`root.zig`) makes
  that canvas a 1280×800 window named for its game, and the runtime makes it. It used to make its own window and surface. It plays its game the way
  the runtime runs one — as an app it hosts (`play/`, below).
- **The editor is parts that own their state — a reversal.** `Application.zig` is the composition and
  the four callbacks, holding only what every part shares: its context and the UI, the
  `RegistryIndex`, the editor's `AssetSet`, the `Status` line. The parts:
  - `document/Document` — the scene, the selection, the history, the tilemaps being painted
    (`TileEdits`) and a brush stroke under way, and what changes them as a whole: the clipboard, undo,
    redo, save, revert, reading tile sources;
  - `scene_view/SceneView` — the viewport and the scene seen through it: the edit view's renderer and
    drawing, the camera, picking, box selection, the gizmo, the grid, the brush's settings;
  - `play/PlaySession(host)` — the game playing the scene, through its `GameApi`, paused or stepped, with what it is
    lent: its canvases and the scene served to it (`ServedScene`), held together as one `Playing`;
  - `project/Project` — the project: its game built, run as its own program and exported, and new
    projects made, each a `zig build` it watches (below);
  - `panels/` — the `Hierarchy` tree, `Inspector` with its widgets, `Log`, and the Assets panel
    (`AssetBrowser`), each owning its own state (which rows are closed and a rename under way; the
    sprite filter; the log's lines and its debug toggle);
  - `ui/` — the UI over every part, and so the only code that takes `*Application`: `Commands`, every
    action the editor offers with its state each frame (below); `Palette`, the command palette;
    `menus.zig`, the menu, the toolbar, the status bar and the confirm dialog, drawn from the commands.
    A panel never takes the application: it is handed `*Commands` and asks.
  Each part takes what it reads of the others on each call — a panel that edits the scene takes a
  `*Document` — or, where it keeps one, a pointer set at init (the drawing's `*const TileEdits`, the
  `*Status`), which in-place init makes safe (`src/application/CLAUDE.md`). The game is its library,
  loaded by `play/GameLibrary.zig` and played through its `GameApi`; the scene is
  `engine.scene.Scene`.
  - **Each part in its directory, with the helpers it owns** (root `CLAUDE.md`, Structure):
    `document/` (`Document`, `Selection`, `History`, `clipboard`, `tags`, `instances`, `parenting`,
    `TileEdits`),
    `scene_view/` (`SceneView`, `SceneDrawing`, `framing`, `grid`, `gizmo` — the grid snap and
    carrying a selection, which ImGuizmo's handles hand back), `play/` (`PlaySession`, `ServedScene`), `project/` (`Project`, `Process`),
    `panels/` (with `log_sink`, the `logFn` and its ring the Log panel shows). What every part shares
    has a directory by concern: `assets/` — the `RegistryIndex` and `assets_overlay` (the one way the
    editor serves an `Assets` over another, for `TileEdits` and `ServedScene` alike) — and `ui/` —
    `Commands`, `Palette`, `menus`, `layout`, `theme`, the `Status` line and `payload_kinds`, the drag kinds the Assets panel
    offers and the viewport and the inspector accept. The root holds the program alone: `root`,
    `Application` and the test root. **Two moves:** after the parts came to own their state, they and
    their helpers still sat flat in `src/`, twenty files at one level; three functions sat in the file
    that first needed them — the registry's reading in `Document`, the layout file in `Application`,
    the drag kinds in the Assets panel. Then what they share still sat at the root beside the program,
    ten files, until it went to `assets/` and `ui/`. `log_sink` is not `panels/log.zig` because a
    case-insensitive disk takes that for `Log.zig`.
  - **The split before this moved functions, not ownership:** one struct of about forty fields, every
    concern file a namespace of `fn(self: *Application)` copying a 26-name alias header, every helper
    `pub`. Its reason — "every part reads the same state" — was true only because nothing owned
    anything. It was one 1,500-line file before that.
  - Checked by temporary patches driving ImGui's input on the installed binary: a brush stroke on the
    ground's empty cell (painted, one undo step, undone), a gizmo drag on the X arrow (moved along X
    only, one undo step, undone with the scene clean), a save of the unchanged scene (byte-identical),
    painting then Play (the game's tiles 82 → 83), and Play, pause, step and stop.
- **`editor/build.zig` owns `Project`, what the editor is built for** — the game's name and bundle
  identifier, its module, its registry, the scene to open, the game's install step and executable —
  and `egg9.project.add`
  (`build/project/project.zig`) fills it from a project's `project.zon`, for the platformer here and any
  project downstream. **It is built through the engine's builder** — the editor's sources, fonts and
  the engine's modules reached through the builder that ran egg-9's `build()`, never the caller's
  `b` — so the same call builds an editor in a project depending on egg-9. It took this repository's
  internal `Modules` once, which no project has, and the platformer's build handed the root a `Built` to
  assemble it from. The editor imports the `asset` module for the registry its
  registry index reads, which the engine facade does not re-export.
  - **The editor is named for its game: "<name> Editor"** — its window, its macOS bundle (identifier
    the game's plus `.editor`) and its settings directory, so two games' editors keep their layouts
    and identities apart. It was "Editor", with the settings directory `egg-9` and one bundle
    identifier for every game's editor — knowledge of no game, which is the same mistake as knowing one.
    The executable stays `Editor`. Nothing in the editor's code names a game: its comments described
    what the platformer draws and makes, and say what any game does now.
- **The project (`project/`)**: the editor builds, runs and exports the game it is built for, and
  makes new projects — the Project menu, Ctrl+B and Ctrl+R, and the toolbar's hammer and screen. Each
  is `zig build` in the build root as a program of its own (`project/Process.zig`), watched on a
  thread that logs each line of its stderr as it comes — under `build` or `game`, at the level it was
  written at, so a compiler's error is an error in the Log — and keeps how it ended for the next
  `onUpdate` (`Project.poll`), which says so in the status line and does what follows.
  - **Where everything is comes from the build** (`editor_options`): the build root, the game's
    install step and executable, egg-9's root and the `zig` that built the editor. Not the install
    prefix, which a build script cannot know in Zig 0.17: a default-installed editor finds it from its
    own executable (`<prefix>/bin/Editor`) and builds into it, so Run starts the game beside it; a
    packaged one builds into the build root's `zig-out`.
  - **A build reinstalls the editor's own assets too** (`install-Editor-assets`, a default install's),
    and the editor declares `reload_assets`, so its runtime reads what the build changed while it runs.
    `Application.watchAssets` sees the revision move and drops what it built from assets — the
    drawing's map and text quads and map bodies (`SceneDrawing.forgetBuilt`), the parsed prefabs
    (`Prefabs.forgetAll`) — and, if the game plays, stops and starts it, since a game builds its quads
    when it starts. Checked by a probe: the atlas's image re-encoded, the editor started with the game
    playing, Build from the editor: the runtime reloaded (revision 1), the atlas's page went from
    texture 0 to texture 10, play restarted, with no validation errors and no editor restart.
  - **Build is the game's install step alone** (`install-<name>`), not `install`, which would also
    rebuild the editor running it. **Run** is that build, then the game's executable started
    directly — never `zig build run`, so Stop's interrupt reaches the game, which shuts down as it does
    under a terminal's Ctrl+C. Each program is its own process group, and an interrupt goes to the
    group: a build's compilers stop with it. **Export** asks for a folder and, on macOS, a kind
    (`dist` with MoltenVK, or `portable`), then `zig build export --prefix <folder>`.
  - **One build at a time**: Build, Run, Export and New project are off while one runs; a running
    game can always be stopped. Closing the editor interrupts both and waits.
  - **New project** asks for a name and the folder to make it in (beside this project, at first),
    then three builds, each waiting on the one before: the generator (`zig build new-project` in
    egg-9's root, `src/tools/project_init/`), the new project's editor (`install-Editor`, in its
    directory), and that editor started as a program of its own, outliving this one. Then it offers
    to close this editor — an editor is its project's in this stage — asking about unsaved edits as
    closing always does. **The editor's build is watched, not launched**: `zig build editor` started
    and left alone failed where nobody could see — a project with egg-9 by an absolute path, which Zig
    refuses — and the offer to close came anyway.
  - **A folder is typed** (`ui/ProjectDialog.zig`): ImGui has no file dialog, and a native one is a
    platform integration of its own.
  - **File → Open project edits another project in this editor's place**: a folder with a `build.zig`
    and a `project.zon` (`RecentProjects.isProject`), unsaved edits asked about first, then the same
    last two steps as New project — its editor built, watched, and started — and this editor closes.
    **File → Recent projects** lists the projects opened last, kept in a settings directory every
    project's editor shares (`project/RecentProjects.zig`, `layout.findSharedSettingsPath`), since each
    project's own is named for its game; a project is remembered when an editor opens on it. The
    recent list's rule — first, once, the oldest dropped — is written once (`ui/recent.zig`), for recent
    scenes too. The platformer example is a project like any other, and opens like one. Checked by a probe: a scratch project opened with an unsaved edit asked first; the
    answer built its editor (62 s cold), started it, and closed this one; the project was remembered.
  - **Each project builds its own editor — a departure from the plan's "one editor binary".** The
    editor's code is the same for every project now — the game is a library, nothing of it compiled
    in — but each project's build installs it with that project's facts (where to build, what to
    run) and its assets' manifest, made from the project's registry. One installed binary serving any
    project would read those at run time (the runtime's artifact root from `EGG9_ASSET_ROOT`, the
    project from its `project.zon`), for the gain of not building the editor once per project; what
    the plan wanted it for — Open project — works without it.
  - Checked by probes on the installed editor: Build, Run (the game's lines in the Log under `game`),
    Stop four seconds later (the game ended, its device destroyed), Export to a scratch folder (a
    `Platformer.app`), a second build refused while one ran; a compile error put in the platformer's game
    failed Build with the compiler's line at error level and "the build failed" in the status line;
    New project made a project in a scratch folder, built its editor (75 s cold), started it, and
    offered to close this one; the new editor stopped on an interrupt. The dialogs read back from the
    GPU. The commands each build is are unit-tested, and a line's level.
- **It edits the scene *source* file and saves back to it.** Loading the built artifact through
  `Assets` would edit a copy in the build cache; the next `zig build` turns the saved source into the
  artifact the game loads.
  - **Which scene is the document's (`Document.scene_path`), not the build's — a reversal.** It was
    `editor_options.scene_path`, baked in at build time and read in eight places. Now the editor starts
    on the scene opened last, while its file is there, or the project's first scene (`project.zon`'s
    `first_scene`, made absolute so the binary finds it from wherever it runs), and opens any other: File → Open scene lists the registry's scenes, File → Recent the last
    eight opened (`ui/Settings.zig`, beside the layout), and a scene double-clicked in the Assets panel
    opens. Opening asks first while there are unsaved edits — the confirm dialog holds the path —
    resets the history and the selection, which were about the old scene, keeps the painted maps,
    which are the maps', and frames the view afresh. A file that cannot be read leaves everything as
    it was, the reason in the status line, and the edits still unsaved. Not while the game plays.
  - **Play still plays the scene the game loads**: the one being edited when the game loads it (found
    in the registry by its source file), otherwise the game's own as built — the existing limit.
  - Checked by a probe: another scene opened (1 entity, the view to be framed again), an edit, then
    opening the level asked first; "Don't save" opened it, 22 entities and clean; a missing file was
    refused with the level kept; Recent held both; a save byte-identical.
  - **Saves are atomic** (`Document.writeAtomically`): the scene and every painted map are written to a
    temporary file beside the source, synced, and renamed over it. `writeFile` truncated the source and
    wrote into it, so a crash or a full disk mid-save left the level half written — the one file the
    editor exists to keep. Checked by a temporary patch saving a scratch copy of the level opened with
    `-DEditorScene`: byte-identical, and nothing left beside it. Across files it is one file at a time:
    a map that fails to save after the scene did is named in the status line.
- **The editor plays its game from a library, and reloads it when it is rebuilt — a reversal.** It
  imported the game's module as `game` and compiled it in, so a change to the game's code meant
  closing the editor, rebuilding it, and opening it again. The game is now its project's
  `game-library` (`application.library`, `build/CLAUDE.md`), installed beside the editor, and
  `play/GameLibrary.zig` loads it:
  - **from a copy under a fresh name** (`<prefix>/lib/.loaded/`), since macOS hands back the library
    it already has open for a path, however the file changed; the copy is deleted on unload, and stale
    ones from a crashed editor at start;
  - **refused unless its fingerprint is the editor's** — the same compiler, target, mode and engine
    sources — with both named in the log and the reason in the status line; within one fingerprint,
    Zig's layouts are trusted to match;
  - **installed with the editor's error names and log**, so the editor's errors read right in the game
    and the game's lines reach the Log under `game`;
  - **unloaded only once play has stopped**: nothing of the library may outlive it.
  **Reloaded when it is rebuilt** — by Build, which builds `game-library` now, or by a terminal: the
  editor looks at the library's time once a second (`Application.watchGame`); play stops, the library
  is unloaded and the new one loaded, and play starts again if it was playing — the scene, its unsaved
  edits, the history, the selection and the panels untouched; only the game's own state starts afresh
  (a code reload restarts play, as decided). Each build is tried once, so a refused one is not retried
  every second. **Checked by probes on the installed editor**: the platformer's game logging "version A"
  at start, an unsaved edit made and Play started; the game changed to log "version B" and
  `zig build game-library` run in a terminal (2.4 s); the editor reloaded and played version B with
  the edit still unsaved, its undo step there and 23 entities; the loaded copy gone after. A library
  built in ReleaseFast swapped in was refused once, by fingerprint, and the Debug one built after it
  loaded. The game is still an app (`application`), validated in its library, and its step must be
  the editor's — checked when play starts now, not at compile time. **What the editor
  edits is not the game's**: a scene holds the engine's components only (`engine.scene`,
  `src/engine/CLAUDE.md`), so editing needs nothing of the game — a reversal of `Game.Components`, the
  set the game declared and the editor read. Only Play needs the game. **Nothing about how to show the
  art**: that was `Game.art` once (a scale, a filter, a starting zoom) after the platformer moved to 16 px
  pixel art and the editor's hardcoded 300 px per unit drew every tile 300 px wide and blurred it. The
  scale and the filter are the asset's now (`pixels_per_unit`, `filter`), so the editor draws the art
  as the game does with nothing to be told, and it frames the scene itself (below). The platformer's is `examples/platformer/src/game/root.zig`. It used to be only the components module
  (`game_scene`); the editor takes the whole game now, so it can play the scene with the game's own
  logic.
- **The editor edits `engine.scene.Scene` and names its components directly** (`.transform`,
  `.sprite`, …). It found the engine's components among a game's by type once (`components.zig`,
  `componentOfType`), with compile errors for a game missing a transform or a sprite; the set being
  the engine's, that and `SceneDrawing`'s generic parameter went. This replaced `editorView` before
  that, a per-game function mapping a fat struct to what the editor draws: the component types *are*
  that mapping.
- **Prefab instances are edited as authored and drawn whole.** The document keeps two scenes:
  `scene`, as authored — an instance is its prefab, its place and its overrides — which is what is
  edited, saved, diffed for undo and copied; and `resolved`, every instance made whole by the engine's
  own resolution (`engine.scene.resolveInstances`, the same call a game's load makes), rebuilt each
  frame before the viewport draws, picks and outlines, never edited, never saved. One rule and one
  resolution, so the editor shows what the game will load. Prefabs are loaded once through the
  editor's assets — from their source files (`assets/SourceAssets.zig`, below) — and kept parsed in the engine's cache
  (`engine.scene.Prefabs`); one that fails to load is logged once, and its instances drawn as their own
  components (`.keep_own`, where a game's load uses `.fail`).
  - **One resolution, where there were two — a merge.** The editor had its own (`instances.view` over
    a `Prefabs` cache of its own), and the two already differed when a prefab failed: the game's
    logged twice and the editor's swallowed the error. `document/instances.zig` keeps what is the
    editor's — overriding and reverting a component.
  - **Rebuilt every frame rather than patched**: a scene of a few hundred entities is a few hundred
    plain copies, and a cache would have to know every way the scene and the prefabs change. The
    inspector reads the last frame's.
  - **Placed from the Assets panel's Prefabs**, dropped as `{ transform, prefab }`, tagged after the
    prefab (`tags.free`). A duplicate or a paste keeps its prefab.
  - **The inspector shows what the prefab gives under "From <prefab>"**, read-only, each with
    "Override", which copies it into the instance (whole: `scene.resolve`'s rule); an own component
    the prefab also has carries "Revert to prefab". Only while every selected entity is an instance of
    one prefab. "Add component" offers neither `prefab` — an instance is made by placing — nor what the
    prefab gives, which is "Override". The `prefab` field is a registry picker.
  - **A selection is saved as a prefab** (Edit → Save as prefab, or the Hierarchy's menu): one
    entity, not already an instance, named in a dialog (`ui/Naming.zig`). Its components but its tag,
    parent and transform are written as `prefabs/<name>.json`, registered (`assets/registering.zig`),
    and the entity made its first instance — those components dropped and the prefab named in their
    place, so it looks the same and now follows the prefab; one undo step for the scene, though the
    file and its registry entry stay. A name whose file is there is refused, never overwritten. Its
    children stay children: a prefab of several entities is not built.
  - **Not built:** editing a prefab with its instances following.
  - Checked by a probe — coin_1 drawn with the prefab's sprite and body while holding neither, the blue
    crate's own sprite kept, a dropped coin, an override then a revert, a duplicate keeping its prefab,
    play with the unsaved instances, a byte-stable save — and `instances.zig`'s tests, each inverted.
- **Tags stay one entity's each (`document/tags.zig`).** A tag is what the build makes a constant of,
  so every way the editor adds an entity takes a free one: a drop the asset's name, a paste or a
  duplicate its original's, numbered past what is taken from the tag's stem (`crate_2`'s copy is
  `crate_5` when `crate_3` and `crate_4` exist), cut to fit without splitting a character. Whose a tag
  is, is the engine's question (`engine.scene.findTagOwner`), asked by `tags.free` and the inspector
  alike — the editor restated the rule once. The inspector edits a tag on the primary only — never
  carried across a selection — and flags one another entity has or an empty one, rather than refusing
  it as it is typed, which would stop a tag being cleared and retyped. Saving refuses a scene whose
  tags conflict (`engine.scene.findTagConflicts`), naming each shared tag in the log with every entity
  using it; an empty tag fails the save itself (`error.EmptyTag`, `engine.entities`). Checked by a
  probe: a duplicate tagged `crate_5`, a save refused over two `crate_2`s and another over an empty tag,
  and a clean save byte-stable; the tag tests inverted.
- **The scene is drawn, outlined and picked through `scene_view/SceneDrawing.zig`** — the editor's, moved out
  of the engine (a second interpreter of the scene is a tool's, not a game's) — each kind in uuid
  order, as the game walks it. Which of two things at one depth is on top is the renderer's key
  (`Quad.sort_order`, a tilemap's tiles the backdrop) and then that order, so the edit view stacks
  equal-depth things as Play does — checked pair by pair against the game's draw order. It used to
  rest on drawing tilemaps first here because the platformer did. Each drawn map's quads, and each
  colliding map's bodies, are cached per entity and rebuilt only when that component or the
  transform changes, or the map's revision, so a bad tileset name is reported once (in the
  inspector) rather than logged every frame; a `TilemapCollider`'s merged rectangles are outlined
  like any body — every collider through
  its shape's own outline (`physics.Placed.outline`), as a game's debug view draws it, but on the
  UI's draw list so it stays a hairline at any zoom; and it is picked anywhere
  in the rectangle it covers, empty cells included — it is one entity, and selecting it by its gaps
  would be a hunt for a tile.
- **The editor holds a reference to each tilemap it draws** (through an `engine.AssetSet`, with its atlases), and decides
  whether to load by what it holds, not by whether the asset is loaded. Loads are counted
  (`src/core/CLAUDE.md`): a tilemap a hosted game loaded is gone when the game unloads it, so
  "already loaded" was never the editor's to rely on. The game's registry is the editor's too, so the
editor draws with the game's own atlases at the game's own scale. One installed editor serving any
project would need its registry and assets at run time instead of the build's — a listed next step
(the departure from "one editor binary", above).
- **The scene is the single source of truth, redrawn every frame.** The inspector writes straight
  into `Scene`'s entities and the viewport resolves each one afresh, so an edit is on screen the frame
  it is made and there is no second copy to keep in step. Resolution failures (a sprite name typed
  half-way) skip that entity and show the error under the inspector rather than failing the frame.
- **The inspector heads with the entity's tag** (its uuid on hover), then the Parent picker, then a
  header per component with the component's icon. **A header's right-click menu** resets it to its
  defaults, removes it, copies its values or pastes copied ones — each for every selected entity, as
  an edit is carried, and never a tag, which is one entity's. "Add component" has a filter. Nothing
  selected says how to select something.
- **The inspector is a panel per component type, and reflection for the rest** — one collapsing
  header per component, each through `imgui_integration.inspector` (`src/imgui/CLAUDE.md`): the
  engine's panels for `Transform` (X/Y/Z, degrees, scale), `BodyDesc` and `Color`, reflection for what
  the game adds, so a new component or field is editable with no editor change. Closing a header
  removes the component; "Add component" lists the absent ones and fills a new one with
  `engine.entities.defaultValue`.
  - **The editor's own widgets are what needs the game's assets (`panels/widgets.zig`)**, handed to the
    inspector as its overrides: a `SpriteRef` is an atlas picked by name and a sprite picked from a
    list with a thumbnail of each (and a filter), then a larger preview; a `Tilemap`'s map, and a
    `TilemapCollider`'s, is picked by name, the collider's friction drawn with its range, and the rest
    handed back to reflection (`inspector.editOtherFields`) — it drew all of its fields by hand once, to reach a hex widget the
    layers now get by their type. A sprite name used to be typed, and drew nothing until it was right; an atlas was a uuid. The
    engine's `Sprite` is drawn flat — atlas, sprite, preview, tint — rather than as a row called "Ref"
    that opens. A handle the registry lacks shows as its uuid and is never loaded, which would only fail
    every frame.
  - **Thumbnails are `Gui.drawSprite`** — upright and trimmed where they were (`src/imgui/CLAUDE.md`).
    They were drawn here first, with the rotation rule copied from the sprite shader; it is
    `Atlas.Sprite.pageCorners` now.
  - **Names come from the registry (`assets/RegistryIndex.zig`)**, read from the source registry
    (`editor_options.registry_path`, made absolute like the scene's) at startup, after the editor
    registers something, and whenever the file changes — its modification time looked at once a
    second (`Application.watchRegistry`), so an asset added with `asset-reg` while the editor runs is
    listed at once. Reread in place: everything holds a pointer to the one field. The manifest a build
    installs maps uuids to files and knows no names. No registry, no names — a warning, and uuids
    where names would be.
  - **Scenes and prefabs are served from their source files (`assets/SourceAssets.zig`)**: an
    `Assets` over the runtime's whose scene and prefab entries read the file the registry names, and
    pass everything else on — what the document draws with and the game it plays loads through. A
    scene's and a prefab's artifact is its source copied verbatim (`build/CLAUDE.md`), so reading the
    source gives the same bytes without a build: a scene made new or a prefab just saved is drawn,
    resolved and played at once. Textures, atlases and fonts are built — a page uploaded, a font baked
    — and still come from the runtime's manager, so a new one is drawn after the next build. Loads are
    counted here as the manager counts them; the routing is tested against a fake, each case
    inverted. `engine.scene.Prefabs.forget` drops a prefab the editor has just written.
  - **What the editor registers goes through the registry tool's one write path** (`registry_ops`,
    `src/tools/asset_registry/CLAUDE.md`) — the same calls `asset-reg -- add` makes, built for the
    app's target — so a name is checked and a uuid minted exactly as the command line does. A failure
    is a sentence in the status line, never the end of the editor.
  - **File → New scene** writes an empty `scenes/<name>.json` beside the registry's others,
    registers it and opens it (asking first over unsaved edits); a file already there is refused.
  - **Import: the Assets panel's Unregistered** lists the files under the registry's directory that no
    entry names (`assets/unregistered.zig`) — not an atlas's page or its normal map, which the atlas
    reaches, nor a file no kind fits (a licence, a note) — each with the kind its extension and, for
    JSON, its directory suggest. One chosen opens a form (`panels/MetaDataForm.zig`): its kind, a name
    (empty takes the one derived from the file) and the kind's metadata, each field by its type, as
    `asset-reg -- add` takes them as flags — enums, bools, numbers, strings and optional strings, a
    compile error for any other type, so a new field cannot be left out. Not the inspector's
    reflection, which refuses the slices metadata holds strings in. Register goes through the one
    write path; scenes, prefabs and tilemaps are used at once, and textures, atlases, fonts and
    shaders after the next build, which the form says. Scanned when the panel opens, on request and
    after a registration, never each frame. Checked by a probe: a prefab file dropped into the tree
    was listed as a prefab and registered (2 prefabs → 3); the probe's file and entry were removed.
  - Checked by a probe: the flower saved as `probe_flower` became an instance with no sprite of its
    own and drew the prefab's, served from source with no build; one undo gave it its sprite back,
    clean; the same name again was refused; a new scene registered (two listed) and opened empty;
    the level reopened; a save byte-identical. The probe's files and entries were removed after.
  - **Every string is copied out of the registry's bytes**, which are freed once parsed: `std.json`'s
    leaky parse leaves a string pointing into its input wherever it can. The names were copied and the
    source paths were not, which the tile brush's probe found — every tilemap's source read as
    `FileNotFound` from a freed path. The test parses from a buffer it frees first, and fails without
    the copy.
  - **With several entities selected, the inspector shows the components all of them have**, the
    primary's values in them; an edit is made to the primary and carried to the others leaf by leaf
    (`copyChanged`, `panels/Inspector.zig` — in the engine for a while, but carrying an edit across a
    selection is this inspector's behaviour, not a scene operation), so dragging X moves each to that X
    and leaves its own Y — Unity's rule.
    Closing a header removes the component from all of them, "Add component" adds it to each that lacks
    it, and a line says how many components only some of them have. **Mixed values are not shown**:
    the fields show the primary's, and only a changed field is carried.
  - Checked by a temporary patch that selected every entity of the level in turn, then all four crates,
    then one: every panel drew under ImGui's own checks, and the index listed one atlas and three
    tilemaps.
- **Entities are listed by their tag**, which every entity of a scene has (`engine.scene.findUntagged`),
  so every way the editor adds one gives it a free tag — "New" too, which made an untagged entity
  once. "Duplicate" copies every selected entity and "Delete" takes every selected entity, each with
  its descendants (below). A save refuses an untagged entity, and a parent naming nothing or a cycle.
- **The Hierarchy is a tree (`panels/Hierarchy.zig`)**: each entity under its parent, with tree
  lines, siblings in natural tag order (`crate_2` before `crate_10`, any case) — a list position
  means nothing to the game, where depth decides what draws over what, so nothing is stored for it
  and dragging only reparents. It was a flat list in uuid order, untagged entities shown by uuid.
  - **Each row says what the entity is** by an icon — as drawn, so an instance's is its prefab's —
    and a prefab's instances are blue. Rows are open unless closed; the closed ones are the panel's.
    A primary picked elsewhere — the viewport, the palette — opens its ancestors and scrolls to it.
  - **The filter** shows each entity whose tag holds the text, any case, with its ancestors dimmed.
  - **Selecting is a list's**: click, Ctrl (Cmd) to toggle, Shift for the range over the rows as
    shown; a click below the rows clears the selection.
  - **A drag reparents**: rows dropped on a row become its children, on the space below the rows,
    roots, each kept where it is on screen (`Document.reparent`); a selected row carries the whole
    selection. An asset dropped on a row becomes a new child of it (`Document.addAsset`, the one way
    an entity is made from a dropped asset, which the viewport uses too; `payload_kinds.acceptAsset`
    the one reading of the drop).
  - **Renaming retags** (double-click, F2, or the menu): the tag is the entity's name. Enter or a
    click away commits; Escape cancels; an empty tag is refused and a taken one numbered past what is
    taken, saying so.
  - **Its right-click menu is the commands'** — New child, Rename, Duplicate, Delete, Move to the top,
    Copy, Paste, Frame selection — enabled exactly as the menus are; right-clicking a row makes it the
    selection unless it was in it.
  - Checked by probes on the installed editor that read the UI back from the GPU (an offscreen copy of
    the frame, since a screenshot needs a permission this machine lacks): the tree with the glows under
    their coins, the filter, the menu. And by driven input: glow_1 dragged onto crate_1 went under it,
    still at x = −5.5 in the world, one undo back; retagged to glow_2, which glow_2 has, it became
    glow_4 with a message, one undo back. The natural order's test is inverted.
- **Parents (`document/parenting.zig`)**: a child's transform is relative to its parent
  (`src/engine/CLAUDE.md`), so the editor works in two spaces. What is drawn, picked, outlined,
  framed, painted and dragged is in the world, through `Document.hierarchy` — the engine's
  `scene.Hierarchy` of `resolved`, rebuilt with it each frame, a broken parent drawn as a root. What
  is written is each entity's own transform.
  - **The gizmo works on the primary's world placement** (`imgui.gizmo.compose`/`apply` take a
    `WorldTransform` now) and `gizmo.localize` writes the answer back relative to the parent: only
    the parts the drag changed — position, turn or scale, compared in the world — so an untouched
    field keeps its exact value instead of a rounding from the world and back. `carry` moves the
    rest of the selection in the world too. A selected entity whose ancestor is selected is left to
    move with it (`gizmo.movesWithAncestor`); moved as well, it would go twice as far.
  - **A child goes where its parent goes**: copy, cut, duplicate and delete take each selected
    entity's descendants (`collectWithDescendants`). A pasted copy whose parent was copied with it
    is its copy's child (`insertCopies`' remap); one whose parent stayed behind lands beside its
    original under the same parent; one whose parent the scene lacks — pasted from another scene —
    becomes a root. The paste offset is in the world, applied to the fragment's roots only
    (`settleCopies`).
  - **The Parent picker** heads the inspector: None, or any entity but a selected one or one below
    it, which would close a cycle. Choosing one calls `Document.reparent`, which keeps each entity
    where it is on screen, rewriting its transform relative to the new parent, and refuses a cycle.
    Editing the uuid as a field would have left the child jumping to its offset from the new parent,
    so `parent` is not a component header and not in "Add component". The transform's header says
    "Relative to its parent" when it is.
  - **The tag's and the transform's headers have no close button, and neither is in "Add
    component"**: every entity has both. A save refuses an entity without a transform, as the engine's
    load would. New entity is placed at the centre of the view, so it is seen; New child at its
    parent's origin. Checked by a probe: a new entity at the view's centre, (0, −2), one undo back to a
    clean scene, and the level — its environment given an identity transform — saved byte-identical.
  - Checked by a probe on the installed editor: crate_3 put under crate_2 stayed at (−9, −3) in the
    world with a local (1, −1), and one undo left the scene clean; deleting crate_2 took crate_3
    (22 → 20) and one undo brought both back, still parented; duplicating crate_2 made two copies, the
    copy of crate_3 under the copy of crate_2; undone to the file, and a save byte-identical.
    `parenting.zig`'s and `gizmo.zig`'s tests are each inverted.
- **Copy, cut and paste carry a scene file (`document/clipboard.zig`)** — the selected entities saved in the
  scene format, put on the system clipboard as text. So a copy survives a trip through a text editor,
  pastes into a second editor of the same game, and is checked on the way in by the parser that loads
  a level: text that is not a scene is refused with the parser's own error, in the status bar. A
  private clipboard of `Entity` values would have been simpler and would have done none of that.
  - **Pasted entities are copies**: fresh uuids (`Scene.insertCopies`), with references among the
    pasted entities following them and references to anything else kept. Pasting twice gives two sets.
  - **Copies land beside their originals** (`copy_offset`, half a unit right and down) and become the
    selection, so a paste is seen rather than hidden exactly on top, and can be dragged away at once.
  - **Duplicate is copy-and-paste that leaves the clipboard alone** — the same fragment, never handed
    to the system — so duplicating does not destroy something copied from another program.
  - Each is one undo step, by being an edit (`document/History.zig` below). Checked by a temporary patch that
    duplicated two of the level's 20 entities and undid it: 22, then 20 and the scene clean. The system
    clipboard was left out of that probe on purpose — it is the user's; the unit tests cover the round
    trip.
- **Every action is a command, defined once (`ui/Commands.zig`)**: its label, its keys, when it can
  be done (`find`) and what it does (`run`), one switch each. The menu bar, the toolbar, the
  Hierarchy's buttons and the palette draw from it, so an action is enabled the same wherever it is
  offered, and its key is shown wherever it is ("Cmd+S" on a Mac).
  - **A reversal.** Each action was written out where it was offered, and they had drifted: Copy was
    off during play as a key and on in the menu, Revert could be chosen while the game played, the
    Hierarchy's buttons ignored play, and its New made an entity without a tag.
  - **Panels ask; the application acts.** `refresh` finds every command's state once, as the
    frame's UI starts; a menu, a button, a key or the palette `ask`s; the application runs what was
    asked once the panels are drawn (`runAsked`), inside the frame's history session, so each is one
    undo step like any other edit. A panel is handed `*Commands`, never the application.
  - **Two rules, and nothing else** (`isOffered`, `isKeyLive`, each tested and inverted): an action
    that edits the scene is off while the game plays, wherever it is offered — an edit mid-play would
    be recorded against a scene the player cannot see; and a key reaches its command during play, or
    while a text field has the keyboard (`io.want_text_input`), only if the command says so — Save
    and the play keys do; the rest are the game's, or the field's own undo, clipboard and letters.
  - **The keys** (Ctrl, or Cmd on a Mac): S save; Z undo, Shift+Z or Y redo; C, X, V, D copy, cut,
    paste, duplicate; A select all; Shift+N a new entity; Shift+P the palette; Delete or Backspace
    delete; F frames the selection — centres the view on it and zooms out until it fits, never in; W,
    E, R the move, rotate and scale handles; G the grid; L lighting; B the tile brush; F5, F6, F10
    play, pause, step. Routed globally (`ImGuiInputFlags_RouteGlobal`), so they work wherever the
    mouse is; a test checks no chord runs two commands.
- **The command palette (`ui/Palette.zig`, Ctrl+Shift+P)**: every enabled command by name and, once
  something is typed, every entity by tag, matched by its letters in order and ranked by how little
  the match skips. A command chosen is asked like a menu item; an entity is selected and framed.
  - Checked by a probe: a duplicate asked of the commands made one entity and an undo asked of them
    took it back, the scene clean; Step off while the game was stopped; the palette drawn open; a save
    byte-identical.
- **Every change can be undone (`document/History.zig`)** — Edit → Undo/Redo, Ctrl+Z, Ctrl+Shift+Z or Ctrl+Y
  (Cmd on a Mac).
  - **Changes are found by diffing the scene, not reported by whoever made them.** A session snapshots
    the whole scene and, on commit, records every entity that was created, destroyed or edited as one
    command of before/after `Scene.Entity` values. Nothing that edits the scene has to remember the
    history — the inspector, New, Duplicate, Delete, and every editing feature that comes later are
    undoable by being edits. The cost is a copy and a compare of every entity per gesture, which an
    editor-sized scene affords many times a frame. The alternative, each action recording itself, is
    the kind of bookkeeping that is forgotten exactly once per new feature.
  - **Tile strokes are the exception: reported, not diffed.** A map's cells live outside the scene
    (`TileEdits`), and copying every map each gesture to diff it would be the one cost that grows with
    the level. The brush knows when a stroke starts and ends, so it hands over the cells before and
    after (`History.recordTiles`) and they join the open session — a stroke is one step, and one that
    also moved an entity is still one. Undo and redo write them back through `TileEdits.setCells`.
  - **A session is a gesture**: opened as the frame's UI starts, committed once no widget is held
    (`ig.isAnyItemActive`), so dragging a value for two seconds is one step back. A session that
    changed nothing records nothing — compared by `scene.eql`, since an unchanged name with a
    different undefined tail is no change. The test pokes the tail by hand: Debug fills `undefined`
    with one pattern, so without that it passed against `std.meta.eql` too.
  - **Undo restores under the same uuid**: a value becomes `replace`, a missing entity `put`, `null`
    `destroy`. An entity brought back by undo returns to its place: a scene is kept in uuid order
    (`src/engine/CLAUDE.md`), which is also the Hierarchy's order — stable, and the file's.
  - **"Unsaved" is a position in the history, not a flag** — undoing back to the save point makes the
    scene clean again, past it dirty. A save commits the open gesture first, so the save point
    includes it. A revert starts a new history: undoing into edits made against the discarded scene
    would apply them to one they were not made against.
  - The 256 oldest steps are kept; checked by a scripted edit, delete and two undos whose scene saved
    byte-identical to the file on disk.
- **Several entities can be selected (`document/Selection.zig`)**: an ordered set plus a *primary* — the last
  picked — which the inspector shows and outlines more heavily. In the Hierarchy a click selects one,
  Ctrl (Cmd) toggles one and Shift selects the range from the anchor, which stays put so the range can
  be extended again; in the viewport Shift adds and Ctrl/Cmd toggles, and a left drag past ImGui's
  threshold draws a box selecting every entity whose drawn centre it holds (any modifier adds to what
  was selected). A click on empty space clears. The selection is pruned of whatever the scene lost — a
  revert, a cut, an undo of a paste. Each rule has a test that fails without it.
- **Its look is `ui/theme.zig`: dark grays, red for what is active.** Gray says what is there, red what
  you are doing — hovered, held, selected, focused, dragged — so the eye finds the active thing without
  the panels shouting. A selected Hierarchy row is red too, pushed by the panel over ImGui's `header`
  colour, which the inspector's component headers share and keep gray; prefab instances are blue;
  tree lines a quiet gray. The look was checked by reading the UI back from the GPU (the shot probe:
  the frame rendered into a readable target and saved as an image), since a screenshot needs a
  permission this machine lacks. It goes in through `Gui.Desc.style`, not onto the live style, or a move to
  another display would restore ImGui's stock colours (`src/imgui/CLAUDE.md`). The font is Inter
  (`editor/fonts/`, OFL — the licence sits beside it), embedded through an anonymous import because
  `@embedFile` cannot leave a module's directory, and rasterized at the display's density.
  - **Icons are Lucide's glyphs merged into it** (`editor/fonts/Lucide.ttf`, ISC, its licence beside
    it; lucide-static 1.49.0), so an icon is a character in a label. `ui/icons.zig` names each for what
    it means in the editor — `sprite`, not `image` — and a test checks every one is in the range the
    font is merged for.
- **The default layout is three columns** (`ui/layout.zig`): the Hierarchy on the left, the Viewport in
  the middle with the Assets and the Log tabbed under it, the Inspector on the right, with a toolbar
  under the menu and a status bar along the bottom (the scene and whether it is saved, the entity
  count, play state, the last message). The toolbar is commands' glyphs (`Commands.iconButton`) —
  play, pause and step, the gizmo's handles and Local, grid and snap with the grid's step, colliders
  and lighting, undo and redo, the palette — each named, with its key and purpose, on hover, and
  pressed while it is on; Play shows Stop while the game plays. Menu items carry the same glyphs. Built with ImGui's DockBuilder (`ig.internal`) **only when no saved layout exists**: the
  user's own arrangement wins, and View → Reset layout rebuilds the default.
  - **The panels are declared once (`ui/panels.zig`)**: each one's title — also its window's id —
    where the default layout docks it, whether it can be closed and whether it comes in front in its
    slot. The layout's docking, the View menu's Panels, the close buttons and the layout file's
    version are read from there, and `Application.showPanel` is the one place each is called with what
    it takes. A new panel — a 3D view, a timeline, a mixer — is its file, an entry and an arm. It was
    a name constant in `layout.zig`, a line in `build`, a call in `onRender` and a version bumped by
    hand, and no panel could be closed or brought back.
  - **Which panels are closed is remembered** (`ui/Settings.zig`, `editor-settings.json` beside the
    layout file), by title, so a panel added later opens the first time. Written when one is closed
    or shown again. The viewport is the scene and cannot be closed. Checked by a probe: closing the Log
    wrote it to the file, and the file read back with the Log closed and the Inspector open.
  - **The front panels are brought in front by focusing them once, the frame after the layout is
    built** (`bring_front`; the Assets, in front of the Log). Docking order does not decide which tab
    of a node shows — the Log came out in front whichever was docked first — and a window's tab id is
    a hash only ImGui computes, so naming the tab on the node would be reaching into internals. Found by a probe whose drag from the Assets
    panel landed on the Log instead: the panel had drawn on the first frame and never again.
  - **The layout is remembered in the user's settings directory** (`application.Context.userConfigDir` —
    Application Support, `%APPDATA%`, XDG), never beside the binary: a signed macOS bundle must not
    write into itself, and an install directory is a build product. No directory, no memory — with a
    warning, rather than a file in whatever the working directory happens to be.
  - **The file's name carries `panels.layout_version`**, a hash of every panel's title and slot. A
    layout saved by an older editor knows nothing of a window added since, which would then float
    wherever ImGui put it; a new version starts from the default. It was a number bumped by hand.
- **The Log panel shows what the program logged** — the editor's messages, the engine's, the game's
  while it plays — coloured by level, debug lines on request, following the newest while scrolled to the
  bottom. The editor installs a `logFn` through its root's `std_options` (forwarded by the runtime), which
  writes to stderr as before and keeps the line in `log_sink.buffer`, a ring of the newest 512. That buffer
  is the editor's one global, because a `logFn` has no context; it is locked, because uploads complete
  and log off the frame's thread. Every status-bar message is logged too, so the history is there.
- **Nothing that would lose unsaved edits happens without asking.** Closing the window with unsaved
  edits opens Save / Don't save / Cancel — the editor declares `on_close = .ask`, so `window_quit` is
  a request it holds, and the program ends when its `onUpdate` returns `.quit` — and File → Revert asks
  before reloading. Checked by a probe: a close with an unsaved delete opened the dialog, and after
  an undo a close ended the program. A failed
  save keeps the editor open, with the reason in the status bar and the log.
- **The scene is in a dockable window, the viewport (`imgui.Viewport`, `src/imgui/`)**: an offscreen target the size
  of the window, which the edit view (and the playing game) renders into and the window shows with
  `Gui.imageRef`. It used to be drawn to the whole surface behind a passthrough dockspace, so it could
  not be docked, tabbed or sized, and every mapping was "the window's pixels". Now the UI is the only
  thing drawing to the surface, so `Gui.Desc.clear_color` clears it.
  - **Every mapping goes through the image's rectangle and the target's size** (`Viewport.toPixel` /
    `toScreen`), never the framebuffer scale alone: while a resize settles, the image is the old target
    stretched, and only rectangle-and-size keeps a click on what it hits. Tested with a stretched rect.
  - **The target follows the window once its size has held for six frames** (`Viewport.Resize`). Each
    recreate stalls the device for every image remade — the target, and the renderer's scene images
    (colour, depth, the unlit mask), its light image and its bloom chain — so following a splitter drag frame by frame would hitch the whole editor; the old image stretches
    meanwhile. The recreate happens in `onUpdate`, between frames, because destroying the old target
    waits only for submitted work.
  - **Overlays draw on the viewport window's draw list**, while the window is current, so they are
    clipped to it; the scene's quads are submitted there too.
- **The primary selection has a gizmo** — ImGuizmo's move, rotate or scale handles (`imgui.gizmo`,
  `src/imgui/CLAUDE.md`), chosen in the toolbar or with W, E, R; moving and turning along the world's
  axes or, with "Local", the entity's own. A drag of the primary carries the rest of the selection
  with it, moved by as much or turned and stretched about the primary's position (`gizmo.carry`).
  - **Only what the drag changes is written, and never z (`imgui.gizmo.apply`).** ImGuizmo hands back
    a whole matrix; decomposing it would round every field each frame and lose two things a matrix
    cannot hold — a flip, and turns past a circle. Those are ImGuizmo's conventions, so the write-back
    lives with `gizmo.matrices` in `src/imgui/`; the editor's `scene_view/gizmo.zig` keeps what is its own: the
    grid snap and carrying the selection.
  - **ImGuizmo activates only where no ImGui item is hovered**, so the viewport is a plain `ig.image`,
    which is not an item; an `invisibleButton` there would keep every handle dead. A click on a handle
    is not a pick (`gizmo.isOver`), and the gesture ends when the handle is let go (`gizmo.isUsing`) as
    well as when no widget is held — ImGuizmo is not an ImGui item, so `isAnyItemActive` cannot see it.
  - **The grid is drawn at the snapping step, and thinned by doubling** as the view zooms out
    (`grid.spacing`: lines at least ten points apart), so every line shown is one a move can land on.
    The lines through the origin are in the axis colours. G toggles it.
  - **Snapping puts a move on the grid, not a step from where it started.** ImGuizmo's own snapping
    counts steps from the drag's start, so an entity at 0.3 went to 0.8 — never onto a line the grid
    shows. Moves are handed to it unsnapped and snapped here, on the axes they moved: a drag along X
    leaves Y alone. Turns snap to 15° and stretches to 0.25 through ImGuizmo, which counts those from
    the start, as a step of either means. Holding Ctrl or Cmd during a drag inverts the toggle.
  - **Checked** by a temporary patch that fed ImGui a press on the X handle and a 60-point drag with
    snapping on: the crate went from −10 to −9 with y and z untouched, the selection stayed as it was,
    and one undo put it back with the scene clean — one step for the whole drag.
- **The Assets panel (`panels/AssetBrowser.zig`) lists the game's atlases, tilemaps, prefabs and fonts** from the registry,
  and an atlas's sprites as thumbnails, filtered by name, at a size the slider sets. **Its assets are
  dragged, not clicked into place**: a sprite or a tilemap dropped on the viewport becomes an entity
  under the cursor (snapped to the grid while snapping is on), named after what was dropped, at depth
  0 — in front, where it is seen — and selected; dropped on a sprite or tilemap field in the inspector,
  it sets that field. Either is one undo step, by being an edit. **A dropped tilemap gets both its
  components** — the renderer's `Tilemap` and, when the game has one, physics' `TilemapCollider` —
  naming the one map: a map is usually both, and taking the collider off scenery is one click.
  - **The inspector no longer edits a map's cell size**: it is the map file's (`cell_size`), like an
    atlas's `pixels_per_unit`, since the tilemap became two components that both need it. Editing it
    from here, with undo, would be a feature of its own.
  - **A drag carries a value (`imgui.payload`, the kinds in `ui/payload_kinds.zig`)** — the
    `SpriteRef` or the tilemap handle — copied by
    ImGui when the drag starts, never a pointer into the panel. It is read back by copying out of
    ImGui's buffer, not by pointing into it: the buffer has no alignment promise and a `SpriteRef`
    holds a `u128`. The test reads one from an odd address, and panics with "incorrect alignment"
    against the in-place read.
  - The panel loads an atlas the first time it is opened, through the editor's `AssetSet`, so the
    editor holds one reference per atlas it has shown, as for every atlas it draws.
  - **Checked** by a temporary patch that fed ImGui a press on the crate's tile and a drag into the
    viewport's centre: one crate entity, named "crate", under the drop point (to the point ImGui floors
    a cursor to), selected; one undo removed it and left the scene clean.
- **Tilemaps are painted in the viewport (`document/TileEdits.zig`)**: Paint in a tilemap's panel, or B, and
  the left button paints the tile picked from its palette's thumbnails, the right button or Shift
  erases, the cell under the cursor outlined in the colour of what a press would do. Picking, the
  gizmo and right-button panning give way while it is on; the middle button still pans. Painting is
  inside the map: it does not grow.
  - **Each map is read from its source file the first time the editor draws it**, and that is what
    the editor's drawing and the game it plays are served (`TileEdits.assets`). The loaded artifact is
    whatever the last build made, and the source may be newer: painting on the artifact and saving
    would write the stale copy plus the edits over it. So what is shown, painted, played and saved are
    the same cells. A map whose source cannot be read is drawn as built and is not paintable, with a
    warning naming why.
  - **Painted cells reach the viewport, the outlines and Play with no rebuild, and nothing is pushed
    anywhere.** The editor's `AssetSet` and the game it plays (its `Context.assets`) are both
    served through `TileEdits.assets()` (the game through `ServedScene` over it): an `Assets` over the
    runtime's whose `tilemap` answers a map being painted
    from the edits — the same `Map`, kept where it is through a re-read, so a pointer stays valid —
    and forwards everything else, loads and unloads included, so counting is the runtime's. It
    replaced `AssetEdits.replaceTilemap`, which overwrote the runtime's loaded map and needed a sync
    step after every stroke, undo and revert (`src/core/CLAUDE.md`, the reversal). **Each map has a
    revision** bumped by every change, which the drawing's tile cache compares — so an undo, a redo,
    a revert and a first read refresh it with no notification to forget. Checked by a temporary patch
    that painted the ground's empty cell: the edit view's tile quads went 69 → 70, the game's 82 → 83
    in Play, and setting the cells back returned the view to 69. The overlay's routing is unit-tested
    against a fake `Assets` (every entry but `tilemap` is a generated forward), each case inverted.
  - **Save writes every changed map to its source** (`tilemap.write`, one row per line), and Revert
    reads them back. Unsaved is the history's, as for entities: a stroke is a command.
  - What `TileEdits` decides (a palette index it lacks, a cell off the map, modified since saved, the
    revision, a re-read in place) is unit-tested with no runtime, with the history's stroke test
    running on a real one.
  - **Checked** by a temporary patch that clicked the ground's empty cell with the brush on: the cell
    filled in the editor's copy and the asset manager's; Play ran with it filled and Stop left it; Save
    wrote `ground.json` with exactly one row changed and `level.json` byte-identical; Undo emptied it
    again in both and left the scene dirty, the save point being after the stroke. The file was restored
    from git afterwards.
- **Animated sprites play in the edit view**, on the view's own clock (`SceneDrawing.clock`, advanced
  each frame): a sprite with an `animation` is drawn as it shows at that time
  (`SceneDrawing.resolveSprite`: a `Playback` started by `renderer2d.sprite.lookupAnimation` and
  advanced by the clock), so a scene being edited moves as it will in play, its coins turning. No live
  state is kept: the time is all a frame needs. It was the engine's `resolveAnimated`, which nothing
  but the editor called. The inspector's `animation` panel
  picks a frame tag of the entity's sprite atlas — `Widgets.sprite_atlas`, the drawn sprite's, so an
  instance's is its prefab's — and previews it playing at its speed. Checked by a probe: a coin
  instance's frame alternating as the clock ran, and a byte-stable save.
- **The edit view is lit as the game lights it**: the scene's environment
  (`engine.scene.findEnvironment` over the scene as drawn) set on the view's renderer each frame, and
  every `light` cast (`SceneDrawing.placeLight`, `Renderer2D.drawLight`) — so a dusk level is edited at
  dusk. The toolbar's **Lighting** toggle (and L, and View → Lighting) shows every sprite at its own
  colour instead, which placing things in a dark corner needs; off, the view's environment is the
  default, and the renderer drops the lights an unlit frame is handed.
  - **A light is outlined by its reach and picked by a handle**: a faint circle of its radius, and at
    its centre a disc of its colour a fixed 14 pixels across, whatever the zoom. Handles are picked
    ahead of anything drawn (`SceneDrawing.pickLight`): a light inside a sprite is still reachable, and
    one with nothing else on its entity has only its handle. Picking by its reach instead would make a
    light the topmost thing across most of the screen around it. Its bounds for framing and box
    selection are the square its radius reaches. `light` and `environment` are inspected through
    reflection, like the rest.
  - Checked by a probe on the installed editor: the level's 7 lights (player, saw and five coins
    through their prefab) and its environment read back on the view's renderer — the dusk ambient,
    ACES, the bloom; the saw picked at its centre and not from inside its reach off the handle;
    Lighting off resetting the view's environment to the default and on restoring it; and a save
    leaving `level.json` byte-identical. `pickLight` and the walk's lights are unit-tested; the test
    fails with the handle doubled, with depth ignored, and with lights left out of the walk.
  - **Normal maps need nothing of the editor**: the edit view draws through the same renderer, sprite
    resolution hands each quad its atlas's normal page, and a light's `height` is inspected by
    reflection. Checked by a probe: the platformer atlas's normal page loaded, the saw's quad carrying
    it, and a save leaving `level.json` byte-identical.
- **Text is drawn, picked and placed like any other drawable** (`renderer2d.text`,
  `src/engine/CLAUDE.md`). `SceneDrawing` caches each text's glyph quads and the rectangle it covers,
  rebuilt when its component or transform changes — a string being typed rebuilds per keystroke, a few
  dozen quads — and prunes them with the entity, as it does a tilemap's; a text that cannot be drawn
  (a font the build has not baked) says why under the inspector. It is picked anywhere in the
  rectangle it covers, between letters too: one entity, not a hunt for a stroke. The Assets panel lists
  the registry's fonts; one dropped on the viewport is `{ transform, text }` writing "Text" in it,
  tagged `text`, and dropped on a text's Font it sets that. The font is a registry picker
  (`widgets.fontPicker`); the string, size, colour and alignment are reflection's.
  - Checked by a probe on the installed editor: the platformer's sign drawn as its 18 glyphs; a text added
    as a font drop adds one (through `Document.add`, not a dragged mouse), 4 quads, edited to
    "Hello, egg" and 9, picked at its centre; two undos back to a clean
    scene; Play drawing the game's own 18; a save leaving `level.json` byte-identical. The walk and the
    cache's pruning are unit-tested, inverted.
- **Picking is against the drawn rectangle, ranked as the renderer stacks** (`SceneDrawing.pick`,
  `Topmost`): nearest `z`, then the higher `sort_order`, then the later-drawn. Every entity is drawn,
  not every one collides, so colliders are the wrong thing to click. Smallest `z` is what is on top,
  since the renderer draws farthest first; a crate standing on the ground is picked over it at the
  same depth, which `"a sprite is picked over a tilemap at its depth, whichever is walked later"`
  fails without the key. A click in the viewport goes through the image to a target pixel, then
  `Orthographic.pixelToWorld`; outlines go the other way through `worldToPixel` and the image.
- **It owns its `Renderer2D`, which draws into the viewport's target**; the window and surface are
  its declared canvas's, made by the runtime.
- **The editor opens framed on the scene** (`scene_view/framing.zig`): once the viewport has a size and the
  first draw has loaded what the bounds need, the view is centred on everything the scene draws
  (`engine.scene.measureDrawnBounds`, over the scene as drawn — the editor once gathered it through its
  own drawing, as the platformer did by hand) and
  zoomed until it fills the view with a quarter's margin. An empty scene opens at
  `SceneView.default_scale`, which the zoom range is relative to. It used to open at the game's
  starting zoom, which described the game's camera rather than the scene, and left a level whose spawn
  was off-centre half out of view. F frames the selection the same way, but only ever zooms out.
  The maths is unit-tested, each case inverted; a probe on the installed editor logged the level
  (−12.5…12.5 × −6.5…2.5) centred, filling 80% of the view's width.
- **The camera is the viewport's**: the wheel zooms about the cursor (`PanZoom`'s anchor), a middle- or
  right-button drag carries the view with the cursor (`PanZoom.drag`), the arrow keys pan while the
  viewport window has the keyboard, a left click picks. Not WASD, which it was: W, E and R choose the
  gizmo's handles, as in every editor that has them. Read from ImGui's own state while the window is current
  — hovered, focused — rather than gated on `Gui.wantsMouse`, which is always true over a window.
  Dragging a window's body does not move it (`config_windows_move_from_title_bar_only`): a drag in the
  viewport is the scene's.
- **Play runs the game on the scene being edited, unsaved edits included** — the game's own code, from
  its library, an app hosted the way the runtime runs one alone. Play menu, or F5
  to play and stop, F6 to pause and resume, F10 to step once while paused; Escape in the game stops
  it, because the game asks (`Request.quit`) and the editor decides what that means. Design:
  `docs/design/app-is-the-game.md` (and `game-shell.md` before it); it replaced an earlier plan for a
  physics-only preview with no game logic at all.
  - **`play/play_session.zig` is the session**: the game behind its `GameApi`
    (`application.library`), paused or stepping, a start or stop waiting for the next `onUpdate`, and
    what the game is lent. **Run-time, not generic over the game — a reversal**: it was
    `PlaySession(Game, host)`, the game's canvases an enum and its checks compile errors. A game loaded
    as a library is known only at run time, so its canvases are names (panels titled "Game: <name>"),
    and what it declares is checked when play starts: its step must be the editor's
    (`error.TimeStepMismatch`, a compile error once), its device and canvases the host's to lend. A
    game's failure crosses as its error's name (`failure`, shown in the status line). Its tests play
    fake games through the same api with no library (`Library(Fake).entry()`), each check inverted.
    **One `?Playing` holds the game and everything lent to it** — the served scene, the primary
    viewport, the extra panels — since they come and go together. They were four fields tied by an
    unwritten rule (`served = undefined` while not playing).
  - **The game is handed the editor's versions of what it declared**: `start` takes the editor's own
    `application.Context` — its memory, I/O, device and clipboard — plus its assets, with the maps
    being painted and the scene being edited served as they are, and its canvases as viewports of the
    editor's UI; the game's context is built through `Context.init`, which checks the game was given
    what it declared — in the game's library, from the `application.library.Lent` the session builds,
    its canvases by name.
  - **The game loads its own scene; the editor serves it the edits (`play/ServedScene.zig`).** A scene
    is an asset, so the game loads its level as it does under the runtime, and the editor's assets
    answer the scene being edited — found in the registry by its source file
    (`RegistryIndex.findBySource`) — with its save, taken when Play starts, and pass every other scene to
    what was built. So a scene that cannot be saved does not play either, with the save's diagnostics
    in the status line (`"a scene that cannot be saved does not play, and says where"`), and a scene
    the game does not load — another scene opened, or one the registry lacks, which logs a warning
    — plays as built: **the editor's limit, not the game's contract.** It was handed the scene once (a
    save→parse copy lent to `init`, and before that `Scene.canonicalCopy`); a declared start scene the
    editor would bind was weighed and declined, since a scene is the game's asset to load.
    `ServedScene`'s routing is tested both ways against a fake `Assets`, each inverted.
  - **The game's canvases are viewports (`imgui.Viewport.asCanvas`, `src/imgui/CLAUDE.md`)**: its first
    in the scene view's viewport, where the edit view draws, and each further one in a panel of its own
    while it plays (`Game: <name>`), first opened at the editor's own 640×360 (`panel_size`) and
    resized between frames like the scene view's. The game is rendered only once every canvas has a
    target. **The size is the editor's, a reversal**: it was the window size the game declared, and a
    window's size is the game's *program*'s now (`Desc.windows`), which the editor never sees. A probe
    giving the platformer a second canvas found a panel loop that had to be `inline` and a panel opening
    at ImGui's 32×32 minimum without a first size — and, rerun, that the user's layout file still held
    the first probe's 32×32 `Game: map`, which `first_use_ever` obeys; a probe that opens a panel
    must remove its entry from the layout file afterwards.
  - **Pause and step are the session's, not `Hosted`'s** — holding a game still is this host's
    decision, and the runtime never makes it. Paused, a tick calls `Hosted.idle` (edges cleared, no
    update); a step is one `tick`. `"paused, the game does not update; a step updates it exactly once"`
    fails with `step` ignored.
  - **Stop is `onDeinit`.** Ownership is explicit and nothing is global, so there is no state to reset
    by hand. The assets the game loaded are counted (`src/core/CLAUDE.md`), so its atlases going do
    not take the editor's with them — checked by playing, stopping, playing and stopping again with a
    probe counting the editor's sprites whose atlas was still resident: 30 of 30 each time, and 0 of
    30 with the count disabled, which also lost the editor's tilemap on the second Play. The panels go
    after the game, which drew into them, and the scene view's viewport forgets the game's cursor.
  - **Starting and stopping are applied at the top of `onUpdate`, never where they are asked for.**
    The menu is built in `onRender`, mid-recording; stopping there would destroy the game's renderer
    while the frame being recorded still uses it, since `destroy*` waits only for submitted work.
    `onUpdate` is between frames. A failed `update` stops play at once; a failed `render` asks for a
    stop at the next `onUpdate`.
  - **The game reads its own input, routed by `engine.InputState.forwards`** (`PlaySession.route`) as
    to a consumer with the keyboard while one of its viewports is focused and the pointer while that
    one is hovered: key presses and text while focused, button presses and the wheel under the cursor,
    and every release, cursor move and focus change — so keys typed into the inspector never reach it,
    and a key released over a panel still comes up. Not `Gui.captures`: with the scene in a window,
    ImGui wants the keyboard whenever that window has focus, and would keep every key from the game.
    Each event goes to the canvas under the pointer (or the focused one, or the first), about that
    canvas's id and with the cursor in its view (`Viewport.mapEvent`), so `ctx.findCanvas` answers in
    the game as under the runtime. The editor's own window events — its closing, resizing and display
    scale — are not the game's. The routing uses the previous frame's hover and focus, since events
    arrive before the frame's UI is built. Its edges are cleared after every tick, paused or not
    (`application.Hosted`).
  - **Play focuses the viewport window**, so the game has the keyboard at once — choosing Play from the
    menu would otherwise leave the focus wherever it was. The play shortcuts are routed globally so they
    work while the game has the keyboard — the game sees them too, and ignores them.
  - **The game draws itself, through its own camera, into its canvases**; overlays and picking are off
    while it plays, and clicks are the game's. The panels stay editable on the authored scene, and
    edits apply at the next Play.
  - **Limits.** What plays unsaved is the scene's components and the painted tiles; any other asset
    edit reaches play after a rebuild, since the game loads built artifacts. Two `Renderer2D`s are live
    while playing, each with full-size scene images per frame in flight (about 150 MB extra at
    2560×1600 and three frames). Stop stalls once, destroying the game's renderer and background
    textures, which is affordable for a button press. Detaching the view to the editor's camera
    during play is not done. A cursor the game captures is hidden over its viewport, not locked.
  - **Checked** by temporary patches: play, stop and play again after deleting a body-bearing entity
    unsaved — the game's world went from 15 bodies to 14; earlier, a sprite renamed to one the atlas
    lacks gave `cannot play: UnknownAtlasSprite` and a clean Play once restored, with no validation
    errors and no leaks reported at exit. Pause, step and the keyboard hand-over are checked by hand.
- **Verified** (on the earlier `demo.json`; `level.json` was checked to round-trip through
  `Scene.save` byte for byte the same way, after each format change): an unmodified save is byte-identical to the file (the scene writer is
  deterministic and the file was normalised to its output), and changing one tint then saving diffs
  exactly that one line. Both were checked with a temporary patch that saved at startup.
- Not yet: playing a scene the game does not load itself.
