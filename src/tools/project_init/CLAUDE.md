# src/tools/project_init/

The project generator: a new project's directory, ready for the editor to open and build.
The root `CLAUDE.md` holds the commands (`new-project`, `test-project`); `build/CLAUDE.md` holds
`egg9.project.add`, which every generated `build.zig` calls, and the steps that run this.

- **Typed through `zig build new-project -- <dir> --name=<Name>` in egg-9**, which passes
  `--engine=<egg-9's root>`; the editor's New project runs the same command. A tool rather than a
  template directory copied by hand, because four things in a project are computed: the package
  name, the fingerprint, the path to egg-9 and the uuids.
- **What a project is made of** (`scaffold.zig`, pure, every rule tested without a disk):
  - `build.zig` — the one `egg9.project.add` call; `build.zig.zon` — egg-9 by path; `project.zon` —
    the name, the bundle identifier and the paths `project.add` reads;
  - `src/root.zig` — the program: the game on the window system and GPU backend its target has, in a
    1280×720 window titled with the name, starting on `main`; `src/game/root.zig` and `Game.zig` — an app declaring one canvas, the
    GPU, 60 Hz, `on_close = .quit` and a start scene, making a renderer and loading the scene it
    starts on into a live world drawn by it (`engine.World2D.With(GameComponents).load`, its own
    components declared and none yet), updating it and rendering it through its camera, Escape
    quitting, and comments saying where to go next;
  - `assets/registry.json` — one scene, `main`, **written by `asset.Registry.write`**, the registry's
    own writer, so it is in the format the next build reads rather than a template's guess at it;
    `assets/scenes/main.json` — a camera, named the scene's starting one in its settings, and a white
    square tagged `origin`, so a new project shows its scene at once;
  - `.gitignore` — the cache, `zig-out` and `zig-pkg`, where Zig 0.17 fetches packages.
- **Templates are files** (`templates/*.tmpl`, embedded), with `{{key}}` placeholders. Their comments
  are read by a game's author in their own project, so they speak to that reader, not to egg-9's. A
  placeholder with no value, or one never closed, fails the render — a project that compiled with
  `{{name}}` in a string would ship it. The test renders every template and parses each `.zig` and
  `.zon` with `std.zig.Ast`, reads the scene's tags through `asset.scene.readEntityTags` and the
  registry through `asset.Registry.parse`, and parses `project.zon` as `asset.Project`, each path it
  names one of the files made; that a project *builds* is `test-project`'s, which no unit
  test could check.
- **Names, refused rather than repaired.** The name is the executable's, the bundle's and the window's:
  letters, digits, `_` and `-`, starting with a letter, at most 32 characters (Zig's limit on a package
  name). The package name is it lowercased with `-` as `_`, and must not be a keyword — `.name = .fn`
  does not parse. The bundle identifier is given or `com.example.<name>`, Apple's rule checked. A name
  that would make an invalid `build.zig.zon` is refused with the reason, before anything is written.
- **The fingerprint is made as `zig init` makes one**: a random id, never `0` or all ones, in the low
  half; the CRC-32 of the package name in the high half, which Zig checks against `.name`. Zig's own
  check lives in the compiler (`Package.Fingerprint`), which no module imports, so the test restates
  it and asks it of 64 fingerprints.
- **egg-9 by a relative path, always.** Zig refuses an absolute one ("expected path relative to
  build root"), even where the two share nothing but the filesystem's root — a project in a temporary
  directory, say — so a project far from egg-9 climbs to the root and down again. `/` between parts
  on every platform. Escaped as a Zig string, since a path may hold a quote.
- **Only into a new or empty directory.** Writing over a directory's files would lose whatever was
  there. A refusal is printed and exits with status 1 — it is the answer to what was typed, not a
  fault, so no error trace.
- **`project_init`, host-targeted and not installed.** It runs where the build runs, needs only
  `asset` (host instance, `build/CLAUDE.md`, known hazards) and `clap`, and nothing downstream finds
  it by name. One concern of a few files, so its files sit at its root (root `CLAUDE.md`, Structure).
