# src/imgui/

`imgui_integration`: Dear ImGui on the engine's interfaces. An `*_integration` module in the naming
rule's sense — it bridges ImGui and the engine and belongs to neither. Built on `core`, `egg-9`,
`math` and `utils` only, so it runs on any backend the engine runs on. The editor (`editor/`) is its
first user; any app may import it.

- **No stock backends.** `imgui_impl_glfw` installs its own callbacks on the native window, which
  would fight the engine's and tie the UI to GLFW; `imgui_impl_vulkan` wants the raw device, queue
  and descriptor pool, which `core` does not hand out. `Platform` translates engine events and
  window-system queries instead, and `Renderer` draws on `Gpu.Context`. Every window-system
  capability ImGui needed and the engine lacked — framebuffer vs window size, content scale, cursor
  shapes, the clipboard — was added to `WindowSystem.Context` as a general feature, not here.
- **`Gui` draws on a `core.WindowSystem.Canvas` and reads its window through it** — sizes, scale,
  cursor — with a `Clipboard` beside it, rather than on a window handle and the window system. So the
  UI runs on whatever its host provides: a window, or a panel of another app's UI. **The renderer is
  handed its output each frame** (`Renderer.render(frame, draw_data, output)`), as `Renderer2D` is,
  and built for a colour format rather than a target: a host may replace the target behind a canvas,
  and a target kept from `init` would name a destroyed image. An output in another format is
  `error.OutputFormatChanged`, since the pipeline is built for one.
- **`Gui` is the app-facing type**: context + platform + renderer, heap-allocated because `Platform`
  gives ImGui its own address as clipboard user data. One per process — ImGui's current context is a
  global, and `create` refuses a second rather than letting two share it silently.
- **`Viewport` is a scene shown in a dockable window, and `payload` typed drag-and-drop values —
  both written in the editor first, moved here — a reversal of "no second user yet".** Neither knows
  anything of the editor: a viewport is an offscreen target the size of a window plus the mappings
  between the window and the target's pixels (any app showing a scene in its UI wants both), and a
  payload is a value copied in and out of ImGui's unaligned byte buffer under a kind name the app
  chooses. Waiting for a second user would leave the first user's tree holding the general code and
  the next app copying it; where it fits decides where it goes, not how many use it.
  `dockspace_node_flags` names the one private DockBuilder flag the bindings lack, which the editor's
  layout spelled `1 << 10`.
  - **A viewport is also a canvas another app can be handed (`Viewport.asCanvas`)** — how the editor
    plays its game in its UI. The hosted app draws into the target (asked each frame, since the
    viewport recreates it on resize), reads the target's size as its framebuffer's and that size in
    ImGui's coordinates as its window's, and asks for its cursor, which applies while the pointer is
    over the image — hidden rather than locked when captured, since the UI around it still needs the
    pointer. `mapEvent` turns the host window's events into the app's: about the viewport's own
    minted id, the cursor from the image's top-left. It was the editor's `gameEvent`; showing an app
    in a panel is this module's job, as showing a scene is. Its test fails without the id rewrite. (The editor's `LogBuffer` went to `utils` for the same reason: it is no
  ImGui code at all.)
- **`Gui.captures(event)` says which events ImGui keeps from what is drawn beneath it** — a game
  under an in-game UI, a scene view. It is `core.InputState.forwards` (`src/core/CLAUDE.md`) asked for a
  consumer without the devices ImGui wants this frame: only what *starts* something is kept, and
  releases, cursor moves and focus changes always pass. That rule was written here first and again in
  the editor's routing of events to the game it plays; it is one function in core now, tested there.
  The editor does not call this: with its scene in a window of the UI, ImGui wants the keyboard
  whenever that window is focused, so the editor asks `forwards` itself with the viewport's focus and
  hover (`editor/CLAUDE.md`).
  - **`want_capture_keyboard` is not "a text field is active".** With keyboard navigation on, which
    `Gui.create` turns on, ImGui wants the keyboard whenever *any* of its windows has focus — arrow
    keys move between widgets. Clicking where no ImGui window is (a passthrough dockspace's centre is
    a hit-test hole) clears focus and gives the keyboard back. `EndMainMenuBar` re-focuses the
    topmost window, so an app that starts something from a menu and wants the keyboard below at once
    sets the focus itself — the editor focuses its viewport window by name on Play.
- **Draw it after the scene, onto the same surface.** `Renderer2D.render` then `Gui.render`: the
  runtime submits command buffers in the order they were vended, so the UI lands on top. The render
  pass loads rather than clears — unless `Gui.Desc.clear_color` is set, for an app whose scene lives
  in a window of the UI (an editor viewport) and so has nothing else drawing to the surface. It
  clears even on a frame with no UI geometry, or the surface would show a stale image.
  Golden-tested by a probe of a pixel the UI does not touch.
- **A theme goes in through `Gui.Desc.style`, never after `create`.** `Gui` keeps a base style that
  every display-scale change starts again from (`applyScale`), so sizes are scaled once rather than
  compounded; a theme applied to the live style after `create` is overwritten by the first move to
  another display. The hook runs on ImGui's dark style before the base is kept. The test applies a
  theme, rescales, and finds its colour — and fails if the base is kept before the hook.
- **A font is `Gui.Desc.font`: TTF bytes and a size in points**, rasterized at the display's density
  so it stays sharp at any scale. The bytes are copied into ImGui's own allocation, which the font
  atlas owns, since ImGui frees the data it is given — bytes that, from an `@embedFile`, live in the
  executable.
  - **Another font can be merged into it (`Font.merged`)** for the glyphs it lacks — an icon font's,
    so an icon is a character in any label, drawn and clipped as text is, with nothing drawn by hand.
    Only the codepoints named (`first`…`last`, a private-use range) are taken, and the text font's own
    glyphs in that range are excluded (`glyph_exclude_ranges`): where both fonts have a glyph the first
    added wins, and Inter keeps 746 stylistic alternates in the private-use area, so Lucide's plus drew
    as one of them — found by reading the UI back from the GPU. `drop` moves the icons onto the text's
    line. The range lives on
    the `Gui`, since ImGui keeps the pointer and reads it whenever it rasterizes a glyph.
  - **`ImFontConfig` is built by hand (`defaultFontConfig`)**: the bindings expose its fields but not
    its constructor, so the constructor's values — zeroed, owned by the atlas, no limit on an advance,
    the rasterizer's multiply and density at 1 — are written out, checked against `imgui_draw.cpp`
    for 1.92.
- **Vertices and indices are pulled through a GPU address**, as `Renderer2D`'s sprites are: one
  dynamic storage buffer per frame holds both, and `imgui.vert` reads them as 32-bit words —
  `ImDrawVert` is 20 bytes (not an std430 stride) and `ImDrawIdx` is 16-bit, and unpacking words
  avoids requiring scalar-block-layout and 16-bit-storage features for two shifts and a mask.
  `RendererHasVtxOffset` is set: the per-command `VtxOffset` is pushed as `vertex_base`.
- **Textures follow ImGui 1.92's protocol** (`RendererHasTextures`). An `ImTextureID` is the
  texture's index in the device's global table plus one, so zero stays `ImTextureID_Invalid`, and
  `Gui.textureId` is just that arithmetic — any engine texture already has an id, with nothing
  registered or written. The renderer once kept its own table, slot allocator and registration map;
  the global tables replaced all three (`src/core/CLAUDE.md`).
  - **`WantUpdates` recreates the texture rather than patching it.** ImGui only
    writes never-sampled regions, so a sub-rect copy would be safe in principle — but the engine's
    uploads run on the transfer queue while in-flight frames sample the image on the graphics queue,
    and the image cannot change layout for the copy without racing them. A new texture races
    nothing, and destroying the old one waits for the device (and only then gives its index back);
    updates are rare (a new glyph size), so that is affordable. A frame-ordered region upload is the
    change if they stop being rare.
  - Creation waits for the upload (`Gpu.Context.waitForUploads`): ImGui samples a texture the frame
    it is acknowledged and makes no residency check of its own.
- **Colours are decoded on an sRGB output.** ImGui's colours are display values. On an sRGB target
  the hardware encodes on write, so `imgui.vert` decodes first (`Format.Color.isSrgb` decides once at
  `init`, as the 2D renderer's blit does), or every colour washes out. Blending then happens in the output's
  space, which means an sRGB and a unorm output produce *different* overlaps by design — so the golden
  test keeps a reference per output encoding, and its probes derive both.
- **`widgets/inspector.zig` edits any plain-data value: the app's widgets, then the engine's panels,
  then reflection.** The reflection is the scene serializer's type walk aimed at widgets, with the same
  vocabulary — `BoundedString` and `Uuid` by type identity, tagged unions only, pointers rejected at
  compile time — so a field a component gains, or any settings struct an app edits, is editable with
  no UI written for it.
  - **A widget comes from a type, never from a field's name.** A `math.Color` gets an RGBA picker with
    an alpha bar because it is a `Color`; a `Vec4f` is four floats whatever it is called. It used to be
    a name guess — a `Vec4f` called `tint` or `color` — which is exactly the knowledge a component
    type now carries. `special` is the one classifier for these, and its test fails without the `Color`
    arm.
  - **The engine's components have panels of their own**, recognised by type like the colour:
    `entities.Transform` as position X/Y/Z, rotation in degrees and scale X/Y; `physics.BodyDesc` as kind,
    shape and size, offset, sensor and one-way, with material and filtering under a collapsed
    "Advanced". Reflection showed the rotation in radians, the shape as a union with a zero-sized
    payload on every switch, and the mask as 4294967295. Switching shape now keeps the size (a circle
    becomes the box around it).
  - **Collision layers are hex, by their type, `physics.Layers`** — wherever one is, in the body panel
    or by reflection in any component. They were `u32`s, which reflection showed in decimal, so the
    hex widget (`editBits`) had to be exported and the editor's tilemap widget drew every one of its
    fields by hand to use it.
  - **An override can draw some of a value's fields and hand the rest back** (`editOtherFields`,
    rows of the table already open, the named fields skipped). The editor's tilemap collider widget
    draws its map picker and the friction that needs a range reflection does not have; whatever else
    the component holds — its layers, and any field it gains — is reflection's. The test counts
    an overridden field drawn by the caller and fails when the skip list is ignored.
  - **Axes are coloured red, green, blue** — X, Y, Z as every 3D tool and gizmo colours them — each a
    button that puts that axis back (0 for a position, 1 for a scale) beside its drag field. Every
    `Vec2f`/`Vec3f` gets them, so a collider's offset reads like a position.
  - **Fields are rows of a two-column table, label left, widget filling the right** — the property
    grid every inspector converges on: labels line up whatever their length, and a widget gets the
    width instead of sharing it with a label after it. A nested struct is a row that opens, its fields
    indented under it (ImGui indents only a table's first column). Labels are field names read as
    words (`title`: `gravity_scale` is "Gravity scale").
  - **`Inspector(Overrides)` lets an app supply widgets for types it knows better** — the editor's
    sprite picker knows the game's atlases, which this module cannot. `Overrides.handles(T)` is asked
    **at every level of the walk**, before the engine's panels, so the picker appears wherever a
    `SpriteRef` is — inside the engine's `Sprite`, inside an app's own component — not only where a
    component is one. Asking only at the top was the obvious first version; the test fails against it.
    An override draws its own rows (`row`, `beginGroup`/`endGroup`); a `null` label means it is the
    whole of what is edited — a component under its header — and draws its rows with no group.
    `plain` (and the free `edit`/`editFields`) is the inspector with no overrides.
  - **What is not about widgets is not here.** `copyChanged` (one edit applied to a selection, leaf by
    leaf) and `defaultValue` (a starting value for a component added or a variant switched to) were
    written in this file. `defaultValue` is a walk over authored values, like `scene.eql`, and is
    `engine.scene`'s now; `copyChanged` carries an edit across a selection, which is the editor's
    behaviour, and is its inspector panel's (`editor/src/panels/Inspector.zig`), tests and all. The
    `BoundedString`/`BoundedArray`/`Uuid` identity checks are `utils`', one copy for the serializer, the
    value walks and this file.
  - **The widget tests run a real ImGui frame, headless.** A context with `renderer_has_textures` set
    builds its font atlas lazily and only *asks* for textures in the draw data, which a test never
    reads — so `newFrame`, a window, the walk and `render` run with no device and no font upload, and
    ImGui's own checks (an unbalanced ID or tree push asserts) run with them. That is what lets the
    override test drive the real walk rather than a classifier that restates it.
- **Gizmos are ImGuizmo, through `gizmo/gizmo.zig`** — move, turn and scale handles over a view, and the
  matrices it trades in: `matrices(camera, size)` for the view, `compose(transform)` for an entity and
  `apply(operation, before, handed, returned)` for writing its answer back — only what the operation
  changes, never z, a flip's sign kept and turns past a circle continued. The entity half was the
  editor's; it is ImGuizmo's conventions as much as the camera half, so both live here, tested and
  inverted. Snapping to a grid and carrying a selection stay the editor's. Its API is
  C++ in a namespace, which the bindings generator does not reach, so `gizmo/shim.cpp` exposes the
  calls an orthographic editor uses as C and `gizmo.zig`, beside it, declares them by hand. `Operation`'s bits are
  ImGuizmo's; the shim exports its own constants and a test compares them, so an upstream renumbering
  fails a test rather than turning a move handle into a scale handle.
  - **`matrices(camera, size)` adapts the engine's camera to ImGuizmo's conventions.** It undoes the
    projection's Y flip — the engine flips for Vulkan's NDC, ImGuizmo flips itself as OpenGL wants —
    and moves the eye one unit behind the camera's plane with the projection compensating, because
    ImGuizmo divides by the eye-to-entity vector and an entity exactly under the camera at its depth
    made that zero. The test runs world points through ImGuizmo's own screen mapping, written out from
    its source, and compares them with `camera.worldToPixel` under a turned, zoomed camera; it fails
    without the unflip.
- **The API is `dear_imgui_zig`'s generated Zig bindings**, exported as `imgui_integration.ig`:
  `ig.begin`, `ig.text`, typed `ig.Key`/`ig.MouseCursor`, packed-struct flags (`.{ .default_open =
  true }`), methods on the structs (`io.addKeyEvent`, `draw_list.addQuadEx`). Overloads follow
  dear_bindings: the short name takes the common arguments, `*Ex` the full list. Two places where the
  generated types needed care, both recorded beside the code:
  - **`ig.Key` has no `.tab`.** `ImGuiKey_Tab` and `ImGuiKey_NamedKey_BEGIN` are both 512 and the
    enum keeps only the second name, so Tab maps to `.named_key_begin`. The key mapping is otherwise
    by name — the engine's `Key` and ImGui's are named after the same positions — with the
    differences listed explicitly. `"only keys ImGui genuinely lacks map to none"` pins the exact set
    of unmapped keys, which is how the Tab case was found: a rename missing from the switch falls
    through to `.none` and grows that set.
  - **`DrawCmd.user_callback` is typed as a non-optional function pointer**, but ImGui leaves it null
    for every ordinary command. A null comparison does not compile and `@intFromPtr` of a
    non-optional pointer may be folded to non-zero, so `hasUserCallback` reads the field's raw word.
- **`Gui.drawSprite(draw_list, atlas, index, origin, size)` draws a sprite as a thumbnail** — upright,
  however the page stores it (`Atlas.Sprite.pageCorners`), and trimmed where its content was in its
  fitted bounds (`spriteFit`). It was the editor's; drawing an atlas sprite in ImGui is this module's
  job, and the rotation rule it needs is the atlas's own. The fit is tested, inverted for the trim and
  the centring.
- `Gui.textureRef` wraps any engine texture — by its global index, nothing registered — as the
  `TextureRef` that `ig.image` takes.
- **An offscreen target is an image too: `Gui.imageRef(target)`** — how an editor shows its scene in
  a dockable window. Its id is the target's *handle* with the top bit set (`Renderer.offscreenTextureId`),
  not a table index, because a sampled target has one table element per frame slot and which one this
  frame reads is known only while recording. `Renderer.render` resolves it there through
  `CommandBuffer.offscreenTextureIndex`, and lists every target the frame shows in the pass's
  `sampled_targets`, which moves it out of its attachment layout before the pass begins — the only
  point dynamic rendering allows. A texture id never reaches the tag bit (`max_textures` is far below
  it), so the two cannot collide.
  - **The target must be in the output's colour encoding** (`Gui.canvasFormat`): `imgui.frag` passes
    samples through, so a unorm target holding display values shown on an sRGB output is encoded
    twice and washes out.
  - **Golden-tested at depth 3 with a decoy**: each frame clears the target, earlier frames to
    magenta, and only the last frame's colour may show. Reading slot 0 instead fails it (and the scene
    golden at depth 3 with it). **Leaving the target out of `sampled_targets` does not fail here** —
    MoltenVK ignores image layouts, and the validation layer cannot see which element of a bindless
    table a shader samples — so that listing is argued from the spec, not pinned. A driver that
    honours layouts would show garbage without it.
- **App images have their own sampler and filter** (`Gui.Desc.image_filter`): engine textures and
  offscreen targets are sampled with the app's choice — `.nearest` for pixel art, so a 16 px sprite
  thumbnail and a pixel-art viewport stay crisp — while ImGui's own textures (the font atlas, the ones
  it asked the renderer to make) keep the linear sampler their anti-aliasing assumes. Golden-tested by
  a probe either side of a texel boundary, which the linear sampler fails.
- **Tests**: `zig build test` covers the device-free parts (key and cursor mapping, clip-rect
  conversion, texture ids, inspector type recognition, a sprite's thumbnail fit, which events ImGui
  keeps, the gizmo's matrix write-back) and
  the inspector's walk through a headless ImGui frame. `zig build test-golden` renders a fixed frame
  — fills, an alpha overlap, a clip, text — through both output encodings and at depth 3 with a decoy,
  against probes and `tests/rendering/references/imgui_{srgb,unorm}.png`. Inverted: skipping the
  decode, skipping the scissor, and slot-0 buffer addresses each fail it.
