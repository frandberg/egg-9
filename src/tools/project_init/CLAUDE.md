# src/tools/project_init/

The project generator: a new project's directory, ready for `zig build run` and `zig build editor`.
The root `CLAUDE.md` holds the commands (`new-project`, `test-project`); `build/CLAUDE.md` holds
`egg9.project.add`, which every generated `build.zig` calls, and the steps that run this.

- **Typed through `zig build new-project -- <dir> --name=<Name>` in egg-9**, which passes
  `--engine=<egg-9's root>`; the editor's New project is to run the same command. A tool rather than
  a template directory copied by hand, because four things in a project are computed: the package
  name, the fingerprint, the path to egg-9 and the uuids.
- **What a project is made of** (`scaffold.zig`, pure, every rule tested without a disk):
  - `build.zig` — the one `egg9.project.add` call; `build.zig.zon` — egg-9 by path; `project.zon` —
    the name, the bundle identifier and the paths `project.add` reads;
  - `src/root.zig` — the program: the game on GLFW and Vulkan in a 1280×720 window titled with the
    name; `src/game/root.zig` and `Game.zig` — an app declaring one canvas, the GPU, 60 Hz and
    `on_close = .quit`, a renderer and a camera made, Escape quitting, and comments saying where to go
    next;
  - `assets/registry.json` — one scene, `main`, **written by `asset.Registry.write`**, the registry's
    own writer, so it is in the format the next build reads rather than a template's guess at it;
    `assets/scenes/main.json` — one entity, tagged `origin`, with an identity transform, as a scene
    must have (`src/engine/CLAUDE.md`);
  - `.gitignore` — the cache, `zig-out` and `zig-pkg`, where Zig 0.17 fetches packages.
- **Templates are files** (`templates/*.tmpl`, embedded), with `{{key}}` placeholders. A placeholder
  with no value, or one never closed, fails the render — a project that compiled with `{{name}}` in
  a string would ship it. The test renders every template and parses each `.zig` and `.zon` with
  `std.zig.Ast`, reads the scene's tags through `asset.scene.readEntityTags` and the registry through
  `asset.Registry.parse`; that a project *builds* is `test-project`'s, which no unit test could check.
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
  build root"), so a project far from egg-9 climbs to the filesystem's root and down again. An
  absolute path where the two share nothing but the root was tried, and the project could not build —
  found by the editor's New project making one in a temporary directory. `/` between parts on every
  platform. Escaped as a Zig string, since a path may hold a quote.
- **Only into a new or empty directory.** Writing over a directory's files would lose whatever was
  there. A refusal is printed and exits with status 1 — it is the answer to what was typed, not a
  fault, so no error trace.
- **`project_init`, host-targeted and not installed.** It runs where the build runs, needs only
  `asset` (host instance, `src/tools/asset_registry/CLAUDE.md`) and `clap`, and nothing downstream
  finds it by name. One concern of a few files, so its files sit at its root (root `CLAUDE.md`,
  Structure).
- Checked: `zig build test-project` built a generated project's game, editor and `dist` export, all
  three ran and stopped cleanly on an interrupt, and the editor opened the project's `main.json`;
  `new-project` typed into a scratch directory, refused the same directory again, and refused `Fn`.
  The rules' tests are each inverted.
