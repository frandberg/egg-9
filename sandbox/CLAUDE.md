# sandbox/

The sample app used to exercise engine features, and its own build. The root `CLAUDE.md` holds the
build and smoke-test commands; `src/core/CLAUDE.md` holds the `Application` interface this
implements.

- **`sandbox/build.zig`** — the example's own build, beside the code it builds. Every
  sandbox-specific value lives here and nowhere else: the registry/source paths, the bundle config,
  the `"Sandbox"` name, `SBInstallKind`. If one of those appears under
  `build/`, it is in the wrong file.
- **`sandbox/`** — a concrete `Application` (`sandbox/src/Application.zig`) declaring its own
  `Config` and implementing `onInit`/`onDeinit`/`onUpdate`/`onEvent`/`onRender` (the method set
  `src/core/application/reflect.zig` expects — `onInit`/`onDeinit` are required unconditionally,
  `onEvent`/`onRender` only when the corresponding service is enabled). `root.zig` wraps it as
  `app_desc` for the runtime to consume. Game/scene data (camera, batch renderer) lives here, owned
  by the app. The asset *manager* does not: the app names assets by uuid and gets them from
  `ctx.assets()`.
  - **`sandbox/assets/` is the asset tree with `registry.json` at its root**, which is what makes
    the registry's own directory the single anchor for every `source_path` — see
    `src/assets/CLAUDE.md`. The five entries are fixtures, and two of them are chosen rather than
    arbitrary:
    - `test_alpha.png` is RGBA with a left-to-right alpha ramp, so blending is *observable*. The
      other texture is opaque, and against it blended and unblended output are identical.
    - `test_atlas` covers all four frame shapes on purpose — plain, trimmed, rotated, and
      rotated-and-trimmed — because those conventions are ones this engine *picks* rather than
      reads from the format.
    - Every one declares `color_space: srgb`. That is not a default; see `src/runtime/CLAUDE.md` for
      why `linear` silently washes colour art out, and why `add` echoes the field it wrote.
