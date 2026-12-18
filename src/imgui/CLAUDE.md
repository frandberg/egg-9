# src/imgui/

`imgui_integration`: Dear ImGui on the engine's interfaces. An `*_integration` module in the naming
rule's sense — it bridges ImGui and the engine and belongs to neither. Built on `core`, `egg-9`,
`math` and `utils` only, so it runs on any backend the engine runs on. The editor (`editor/`) uses it;
any app may import it.

- **Layout.** `Gui.zig` is the app-facing type (context, platform, renderer). `gui/` holds its two
  parts — `Platform.zig` (events and window state in), `Renderer.zig` and its `shaders/` (draw data
  out) — and `dock_flags.zig`. `widgets/` holds what an app builds UI from: `inspector.zig`,
  `Viewport.zig`, `payload.zig`, and `c_string.zig`, Zig text copied into a C string ImGui takes,
  cut at a whole character. `gizmo/` is ImGuizmo: `gizmo.zig` and the C shim beside it.
- **No stock backends.** Not ImGui's platform backends (`imgui_impl_osx`), because they install their
  own handlers on the native window, which would fight the engine's for the same window and tie the UI
  to one window system; not its renderer backends (`imgui_impl_metal`), because they want the raw
  device and its queue, which `core` does not hand out. `Platform` translates engine events and canvas queries instead, and `Renderer` draws
  on `Gpu.Context`. What ImGui needs from the window system — framebuffer vs window size, content
  scale, cursor shapes, the clipboard — is a general feature of `WindowSystem`, not something this
  module reaches past the interface for.
- **`Gui` draws on a `core.WindowSystem.Canvas` and reads its window through it** — sizes, scale,
  cursor — with a `Clipboard` beside it, rather than on a window handle and the window system. So the
  UI runs on whatever its host provides: a window, or a panel of another app's UI. **The renderer is
  handed its output each frame** (`Renderer.render(frame, draw_data, output)`), as `Renderer2D` is,
  and built for a color format rather than a target: a host may replace the target behind a canvas,
  and a target kept from `init` would name a destroyed image. The pipeline is built for one format,
  so an output in another is `error.OutputFormatChanged`.
- **What any app showing a scene or dragging values needs lives here, not in `editor/`.** `Viewport`
  is a scene in a dockable window — an offscreen target the size of a window plus the mappings between
  the window and the target's pixels — and `payload` is a typed drag-and-drop value copied in and out
  of ImGui's unaligned byte buffer under a kind name the app chooses. Neither knows anything of the
  editor. Where code fits decides where it goes, not how many apps use it today: waiting for a second
  user would leave the first user's tree holding general code and the next app copying it.
  `dockspace_node_flags` names the one private DockBuilder flag the bindings lack.
  - **A viewport is also a canvas another app can be handed (`Viewport.asCanvas`)** — how the editor
    plays its game in its UI. Showing an app in a panel is this module's job, as showing a scene is.
    The hosted app draws into the target, reads the target's size as its framebuffer's and that size
    in ImGui's coordinates as its window's, and asks for its cursor, which applies while the pointer
    is over the image — hidden rather than locked when captured, since the UI around it still needs
    the pointer. `mapEvent` rewrites the host window's events to name the viewport's own minted id,
    with the cursor measured from the image's top-left.
  - **A resize waits for the size to settle** (`Viewport.Resize`): each recreate allocates the target
    and every scene image a renderer sizes from it, the old ones alive until their frames finish, so
    following a splitter drag frame by frame would allocate and free them all every frame. Meanwhile the old image is stretched, and `toPixel` maps
    through the rectangle *and* the target's size so a click still lands on what it hits.
- **`Gui.captures(event)` says which events ImGui keeps from what is drawn beneath it** — a game
  under an in-game UI, a scene view. It is `core.InputState.forwards` (`src/core/CLAUDE.md`) asked for
  a consumer without the devices ImGui wants this frame: only what *starts* something is kept, and
  releases, cursor moves and focus changes always pass. The editor does not call it: with its scene in
  a window of the UI, ImGui wants the keyboard whenever that window is focused, so the editor asks
  `forwards` itself with the viewport's focus and hover (`editor/CLAUDE.md`).
  - **`want_capture_keyboard` is not "a text field is active"** (`Gui.wantsKeyboard`). With keyboard
    navigation on, ImGui wants the keyboard whenever any of its windows has focus. Clicking where no
    ImGui window is (a passthrough dockspace's center is a hit-test hole) clears focus.
    `EndMainMenuBar` re-focuses the topmost window, so an app that starts something from a menu and
    wants the keyboard below at once sets the focus itself — the editor focuses its viewport window
    by name on Play.
- **Draw it after the scene, onto the same surface.** `Renderer2D.render` then `Gui.render`: the
  runtime submits command buffers in the order they were vended, so the UI lands on top. The render
  pass loads rather than clears — unless `Gui.Desc.clear_color` is set, for an app whose scene lives
  in a window of the UI and so has nothing else drawing to the surface. It clears even on a frame
  with no UI geometry, or the surface would show a stale image.
- **A theme goes in through `Gui.Desc.style`, never after `create`.** `Gui` keeps a base style that
  every display-scale change starts again from (`applyScale`), so sizes are scaled once rather than
  compounded; a theme applied to the live style is overwritten by the first move to another display.
  The hook runs on ImGui's dark style before the base is kept.
- **The style is scaled by the display's scale less what the window's coordinates carry**
  (`Gui.styleScale`: content scale ÷ the window's pixels per coordinate), applied by `newFrame` when it
  changes. A macOS or Wayland window is measured in points, so ImGui's `DisplayFramebufferScale`
  already turns a Retina display's 2× into pixels, and the style stays at 1; a Windows or X11 window is
  measured in pixels, and the style grows by the whole content scale. Not the content scale alone,
  which scales a Retina UI twice — once by the coordinates, once by the style — and draws it double
  size. Applied in `newFrame`, not on the content-scale event, because the event may arrive before the
  window's new pixel size.
- **A font is rasterized at the window's pixel ratio by ImGui itself** (1.92's `FontRasterizerDensity`,
  from `DisplayFramebufferScale`), so it stays sharp at any scale; `FontScaleDpi` is the style's scale,
  growing its size only where the coordinates do not. Its bytes are copied into ImGui's own allocation,
  since ImGui frees the data it is given and an `@embedFile`'s bytes live in the executable.
  - **A merged font (`Font.merged`) is how icons work**: an icon font's private-use range merged into
    the text font, so an icon is a character in any label, drawn and clipped as text is. The text
    font's own glyphs in that range are excluded (`glyph_exclude_ranges`): where both fonts have a
    glyph the first added wins, and Inter keeps hundreds of stylistic alternates in the private-use
    area, which would otherwise replace the icons.
  - **`ImFontConfig` is built by hand (`defaultFontConfig`)**: the bindings expose its fields but not
    its constructor, so the constructor's values are written out, as ImGui 1.93.0's `imgui_draw.cpp`
    sets them. On an ImGui upgrade, compare them again (`src/tools/imgui_bindings/CLAUDE.md`): a
    field the constructor gains is left zero by a hand-built config — `ExtraSizeScale`, zero, scales
    the font to nothing.
- **Vertices and indices are pulled through a GPU address**, as `Renderer2D`'s sprites are: one
  dynamic storage buffer per frame holds both, and `imgui.vert` reads them as 32-bit words —
  `ImDrawVert` is 20 bytes (not an std430 stride) and `ImDrawIdx` is 16-bit, and unpacking words
  avoids requiring scalar-block-layout and 16-bit-storage features for two shifts and a mask.
  `RendererHasVtxOffset` is set: the per-command `VtxOffset` is pushed as `vertex_base`.
- **Textures follow ImGui 1.92's protocol** (`RendererHasTextures`). An `ImTextureID` is the
  texture's index in the device's global table plus one, so zero stays `ImTextureID_Invalid`, and
  `Gui.textureId` is just that arithmetic — any engine texture already has an id, with nothing
  registered or written, and the renderer keeps no table of its own (`src/core/CLAUDE.md`).
  - **`WantUpdates` recreates the texture rather than patching it.** ImGui only writes
    never-sampled regions, so a sub-rect copy would be safe in principle — but the engine's uploads
    run on the transfer queue while in-flight frames sample the image on the graphics queue, and the
    image cannot change layout for the copy without racing them. A new texture races nothing, and
    the old one is freed, and its index given back, once no frame in flight samples it; updates are
    rare (a new glyph size), so a texture each is affordable. A frame-ordered region upload is the change if
    they stop being rare.
  - **Creation waits for the upload** (`Gpu.Context.waitForUploads`): ImGui samples a texture the
    frame it is acknowledged and makes no residency check of its own.
- **Colors are decoded on an sRGB output.** ImGui's colors are display values. On an sRGB target
  the hardware encodes on write, so `imgui.vert` decodes first (`Format.Color.isSrgb` decides, once at
  `init`), or every color washes out. Blending then happens in the
  output's space, so an sRGB and a unorm output produce *different* overlaps by design — which is why
  the golden test keeps a reference per output encoding, and its probes derive both.
- **`widgets/inspector.zig` edits any plain-data value: the app's widgets, then the engine's panels,
  then reflection.** The reflection is the entity serializer's type walk aimed at widgets, with the
  same vocabulary — `BoundedString` and `Uuid` by type identity, tagged unions only, pointers rejected
  at compile time — so a field a component gains, or any settings struct an app edits, is editable
  with no UI written for it.
  - **A widget comes from a type, never from a field's name.** Not a name guess (a `Vec4f` called
    `tint` is a color), because a guess is wrong for every name it did not foresee, and the type
    already says what the value is: a `math.Color` is a color, a `Vec4f` four floats whatever it is
    called. `classify` is the one classifier for these.
  - **The engine's components have panels of their own**, recognized by type like the color:
    the transforms (`math.Transform2D`, `math.Transform3D`) and `physics2d.BodyDesc`. Not reflection, because it shows the rotation in
    radians, the shape as a union with a zero-sized payload on every switch, and a full mask as
    4294967295. Switching a body's shape keeps its size (a circle becomes the box around it).
    The body's panel is public (`editBody`), so an override drawing a body adds rows around it rather
    than redrawing it, and `BodyOptions.collider_read_only` shows the collider's shape, size and
    offset without editing them — for a collider set from elsewhere — its kind, filtering and
    material still editable.
  - **An entity's game components are their JSON, a row each** (`editGameComponents`, by its type,
    `engine.scene.GameComponents`): this module is built without any game, so it knows them only as
    text, committed when what is typed parses and fits (`editJson`, a row of one JSON value, which an
    app drawing a game's fields uses too). An app that knows the game's types — the editor, from its
    game library's description of them — draws its own widgets instead, as rows of a table this module
    opens (`beginTable`, `row`, `beginGroup`, `edit`): fields known only at run time, in the same grid.
  - **A color is edited as a color and an intensity** (`editColor`): the color in 0..1, picked
    and shown as sRGB display values, and an intensity in stops under it, each doubling the color;
    stored as their product, the linear floats the scene file holds, so a tint or a light can be
    brighter than white and reach the bloom's threshold. Not ImGui's HDR flag on the linear floats,
    because its picker's square sets brightness within 0..1, so picking undoes the intensity, and
    its swatch shows linear values as display colors, darker than they render and clamped. A color
    splits with its brightest channel at 1; the intensity being edited is kept in ImGui's state
    storage while the color is the one it made, or a darker pick reads back as less intensity and
    a drag in the square collapses it.
  - **A 3D rotation is edited as Euler angles in degrees**, by its type (`math.Quat`, `editRotation`) —
    a transform's turn and a collider's alike — each about its own axis in `math.Quat.fromEuler`'s
    order, and stored as the quaternion they make. **The angles typed
    are kept** in ImGui's state storage with the quaternion they made (`KeptAngles`), and shown while
    the rotation is still that one: read back through `toEuler`, 190° would become −170° under the
    cursor and a drag past straight up would jump. Any other rotation — an undo, the gizmo — shows its
    own angles. Not the quaternion's four numbers, which no one can type a turn in.
  - **A list (`BoundedArray`) is its items, each removable, and an Add below its capacity** — the
    element's `makeDefault` — so a list a component gains, an animator's states or transitions, needs
    no UI written for it.
  - **Collision layers are hex, by their type, `physics_parts.Layers`** — wherever one is, in the body
    panel or by reflection in any component.
  - **An override can draw some of a value's fields and hand the rest back** (`editOtherFields`,
    rows of the table already open, the named fields skipped). The editor's tilemap collider widget
    draws its map picker and the friction that needs a range reflection does not have; whatever else
    the component holds — its layers, and any field it gains — is reflection's.
  - **Ranges, tooltips and hidden fields belong on the component types** when they are wanted — the
    engine's, since a scene holds no others — never in a table here keyed by field name.
  - **Axes are colored red, green, blue** — X, Y, Z as every 3D tool and gizmo colors them — each a
    button that puts that axis back (0 for a position, 1 for a scale) beside its drag field. Every
    `Vec2f`/`Vec3f` gets them, so a collider's offset reads like a position.
  - **Fields are rows of a two-column table, label left, widget filling the right** — the property
    grid every inspector converges on: labels line up whatever their length, and a widget gets the
    width instead of sharing it with a label after it. ImGui indents only a table's first column, so
    a nested struct's fields are indented under its row there.
  - **`Inspector(Overrides)` lets an app supply widgets for types it knows better** — the editor's
    sprite picker knows the game's atlases, which this module cannot. `Overrides.handles(T)` is asked
    **at every level of the walk**, before the engine's panels, not only at the top, which would miss
    a `SpriteRef` inside the engine's `Sprite` or an app's own component.
  - **What is not about widgets is not here.** `copyChanged` (one edit carried across a selection,
    leaf by leaf) is editor behavior and lives in its inspector panel
    (`editor/src/panels/Inspector.zig`); `makeDefault` (a starting value for a component added or a
    variant switched to) is a walk over authored values and is `engine.scene.storage`'; the
    `BoundedString`/`BoundedArray`/`Uuid` identity checks are `utils`', one copy for the serializer,
    the value walks and this file.
  - **The widget tests run a real ImGui frame, headless.** A context with `renderer_has_textures` set
    builds its font atlas lazily and only *asks* for textures in the draw data, which a test never
    reads — so `newFrame`, a window, the walk and `render` run with no device and no font upload, and
    ImGui's own checks (an unbalanced ID or tree push asserts) run with them. That is what lets the
    override tests drive the real walk rather than a classifier that restates it.
- **Gizmos are ImGuizmo, through `gizmo/gizmo.zig`** — the handles, and the matrices they trade in:
  `matrices` for the camera, `compose2D`/`apply2D` and `compose3D`/`apply3D` for an entity. All of it is ImGuizmo's conventions,
  so it lives here; snapping to a grid and carrying a selection are the editor's. ImGuizmo's API is
  C++ in a namespace, which the bindings generator does not reach, so `gizmo/shim.cpp` exposes the
  calls a 2D and a 3D view use as C and `gizmo.zig` declares them by hand. `Operation`'s bits are
  ImGuizmo's; the shim exports its own constants and a test compares them, so an upstream renumbering
  fails a test rather than turning a move handle into a scale handle.
  - **`apply2D` and `apply3D` write back only what the operation changed** (their doc comments list
    what that keeps), not a decomposition of the returned matrix, because that rounds every field
    through trigonometry on every frame of a drag and loses a flip and any turn past a full circle.
    In 3D a turn is the rotation between the handed and the returned matrix, put before the entity's
    own (`apply3D`): an Euler decomposition would lose the same things and add gimbal lock. Both are
    handed a scale's magnitudes, since a mirror is no turn and ImGuizmo would read one as a turn.
  - **`matrices` takes a `Camera` and asks its kind what ImGuizmo is told**: it undoes the
    projection's Y flip, and for an orthographic camera moves the eye behind the camera's plane and
    marks the view orthographic, which `manipulate` hands ImGuizmo before each call (its doc comment
    says why). Its test runs world points through ImGuizmo's own screen mapping, written
    out from its source, and compares them with `camera.worldToPixel` under a turned, zoomed camera.
- **The API is Zig bindings generated from dear_bindings' description of ImGui**
  (`src/tools/imgui_bindings/`), exported as `imgui_integration.ig`:
  `ig.begin`, `ig.text`, typed `ig.Key`/`ig.MouseCursor`, packed-struct flags (`.{ .default_open =
  true }`), methods on the structs (`io.addKeyEvent`, `draw_list.addQuadEx`). Overloads follow
  dear_bindings: the short name takes the common arguments, `*Ex` the full list. Two places where the
  generated types need care, both noted beside the code:
  - **`ig.Key` has no `.tab`.** `ImGuiKey_Tab` and `ImGuiKey_NamedKey_BEGIN` are both 512 and the
    enum keeps only the second name, so Tab maps to `.named_key_begin`. The key mapping is otherwise
    by name — the engine's `Key` and ImGui's are named after the same positions — with the
    differences listed explicitly. `"only keys ImGui genuinely lacks map to none"` pins the exact set
    of unmapped keys, so a rename missing from the switch, which falls through to `.none`, fails it.
  - **`DrawCmd.user_callback` is typed as a non-optional function pointer**, but ImGui leaves it null
    for every ordinary command. A null comparison does not compile and `@intFromPtr` of a
    non-optional pointer may be folded to non-zero, so `hasUserCallback` reads the field's raw word.
- **`Gui.drawSprite` draws an atlas sprite as a thumbnail**, upright however the page stores it:
  the rotation rule is the atlas's own (`Atlas.Sprite.pageCorners`), not restated here.
  **`Gui.drawTexture` draws a whole texture as one**, fitted and centered by the same rule
  (`textureFit` is `spriteFit` of an untrimmed sprite the texture's size).
- **An offscreen target is an image too: `Gui.imageRef(target)`** — how an app shows its scene in a
  dockable window. Its id is the target's *handle* with the top bit set (`Renderer.offscreenTextureId`),
  not a table index, because a sampled target has one table element per frame slot and which one this
  frame reads is known only while recording. `Renderer.render` resolves it there through
  `CommandBuffer.offscreenTextureIndex`, and lists every target the frame shows in the pass's
  `sampled_targets`, so the backend orders the pass after the one that drew it. A texture id never reaches the tag bit (`GpuConfig.max_textures`
  is far below it), so the two cannot collide.
  - **The target must be in the output's color encoding** (`Gui.canvasFormat`): `imgui.frag` passes
    samples through, so a unorm target holding display values shown on an sRGB output is encoded
    twice and washes out.
  - **Leaving a target out of `sampled_targets` fails no test.** Nothing can see which element of a
    bindless table a shader samples, so the listing rests on what the interface promises; a backend
    that orders passes by it shows garbage without it.
- **App images have their own sampler and filter** (`Gui.Desc.image_filter`): engine textures and
  offscreen targets are sampled with the app's choice — `.nearest` for pixel art, so a 16 px sprite
  thumbnail and a pixel-art viewport stay crisp — while ImGui's own textures (the font atlas, the ones
  it asked the renderer to make) keep the linear sampler their anti-aliasing assumes.
- **Tests.** `zig build test` covers the device-free parts — key and cursor mapping, clip-rect
  conversion, texture ids, inspector type recognition, a sprite's and a texture's thumbnail fit, the style's scale per platform, the theme surviving
  a rescale, the viewport's mappings, event rewrite and resize settling, payload decoding, the gizmo's
  matrices and write-back — and the inspector's walk through a headless ImGui frame.
  `zig build test-golden` (`tests/rendering/imgui.zig`) renders a fixed frame — fills, an alpha
  overlap, a clip, text — through both output encodings, against probes and
  `tests/rendering/references/imgui_{srgb,unorm}.png`; the same frame at depth 3 with a decoy in the
  other slots; an offscreen target shown as an image at depth 3, its earlier frames cleared to
  magenta so a wrong slot shows; an app image probed either side of a texel boundary, which the
  linear sampler blurs; and a cleared output probed where the UI does not draw.
