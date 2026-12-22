# src/engine/

Module name `egg-9` — higher-level engine features built purely on `core` interfaces. **Where code
goes here is the root `CLAUDE.md`'s Structure section**: this directory holds systems only, a
component lives under the system that consumes it, and the root holds `root.zig` alone.

The systems: `assets/` (`AssetSet`); `audio/` (the `Source` component, a sound an entity plays from
where it is in either kind of world, and the `SourceSet` that plays them); `camera/` (the camera and the opt-in `PanZoom2D`, `Follow2D`, `Fly3D` and
`Orbit3D` controllers); `ui/`, a game's own UI on the screen layer (`Ui`, `Style`, the `Layout` it is placed by, and the `Pose`, `Easing`, `Spring` and `Animation` its elements move by); `renderer2d/`, the 2D renderer — `Renderer2D` public, its passes (`BackgroundPass`,
`SpritePass`, `SilhouettePass`, `LightPass`, `PostPass`, and bloom through `render_parts/BloomPass`), its `SceneImages` and its shaders private, and
beside them `Lines` and background layers made from texture assets (`background.zig`) — and under
it the components it draws, each a directory with the part of the renderer that keeps them (`*Set`,
the drawables section below): `sprite/`, the `Sprite` component — an atlas sprite named by
`SpriteRef`, or a whole texture — and turning one, or one frame of an atlas, into a quad, or into a
sliced sprite's quads (`slice.zig`); `tilemap/`, the
`Tilemap` component and the quads a map makes; `text/`, the `Text` component, laying a string out
and its distance-field quads; `shape/`, the `Shape` component and the quads a rectangle or a circle
makes; `light/`, the `Light` and `Environment` components; and `screen/`, the screen layer's space
and the `ScreenAnchor` component that puts an entity there; `physics2d/`, 2D physics, with its
components — `BodyDesc`, and under `tilemap/` the `TilemapCollider` and the merged bodies a map's
solid cells make; `scene/`, what every kind of scene shares — under `storage/` how authored entities
are stored and saved in the scene file format, generic over the set, the tag and its rules, the
hierarchy, each generic over a kind's components, and which kind a scene asset is (`format.zig`); `scene2d/`, the 2D authored side — what a 2D scene
holds, the engine's 2D components and no others, above the systems whose components it names, its
prefabs, and a scene asset loaded and checked; `world2d/`, `World2D`, the engine's live 2D world,
opt-in, above the scene and the systems: a scene's entities, the systems they move in, and their
drawables in a renderer it borrows, updated and rendered as one; `animation/`, an atlas sprite
animated by an animator asset; `rig2d/`, a 2D skeleton of bones with sprite parts on them, animated by
clips and moved by its constraints (`Skeleton`, `Clip`, `Pose`, `RigSet`, `constraints.zig`); and for 3D, `renderer3d/` (`Renderer3D`, its forward, shadow, post
and lines passes, and its `mesh/` and `light/` components), `physics3d/`, `scene3d/` and `world3d/`,
each the 2D system's counterpart; `render_parts/`, `physics_parts/` and `world_parts/`, what every
renderer, every physics system and both worlds are built from. What runs an
app — a game among them — is not the engine's (`src/application/`). The engine forwards `math`, `utils` and the `asset` vocabulary, and
`core`'s interfaces, alongside its own (`root.zig`; the module surface, below).

**Terminology: "runtime" means only the `src/runtime/` module** — the run loop and platform glue.
App-side data in play is **live** (a live entity, the live world); data a level file holds is
**authored**. Keep the words apart in comments and test names: "runtime entity" reads as if entities
belonged in `src/runtime/`, and they never do.

The root `CLAUDE.md` holds the build commands, the layering diagram and the project-wide design
principles. `src/core/CLAUDE.md` holds the interfaces everything here is built on.

## Layout

- **`camera/` sits outside `renderer2d/`.** A camera is a *view*, consumed by whatever draws
  (`Renderer2D.render(frame, group, camera, output, content_scale)`) — not a thing that records draw work. It has no
  shaders and no GPU resources, and a second renderer would take the same camera.
- **`renderer2d/` is the 2D renderer: one public type, its private parts, and the components it
  consumes.** The passes, the scene images and the shaders exist to make one kind of frame, and every
  clear and load among them has to agree; so they are private, and the renderer's own API is
  `Renderer2D` (with its value types `Quad`, `BackgroundLayer`, `PointLight`, `Lines`, `Options`).
  One layout: the passes are parts, at the directory's root beside the renderer — bloom among them,
  since it is not light's — and the components it draws — sprites, tilemaps, text, shapes, lights — sit
  under it, each in a directory of its own.
  - **The facade groups them as `engine.renderer2d`** (`.Renderer2D`, `.sprite`, `.tilemap`, `.text`,
    `.shape`, `.light`, `.background`, `.screen`) in `root.zig` itself, not in a namespace file in the
    directory: that file would be `renderer2d.zig` beside `Renderer2D.zig`, which a
    case-insensitive disk takes for one file, and writing it overwrites the renderer.
    `sprite/sprites.zig`, `text/texts.zig` and `shape/shapes.zig` are plural for the same reason.
  - An app wanting a different frame is a different renderer, written against the same interface —
    the device's global tables, `Frame`, `CommandBuffer`. `root.zig` exports `rendering =
    Core.rendering`, the frame-scoped recording namespace, which is one reason the directory is not
    named `rendering/`.
- The GLSL lives in `renderer2d/shaders/`, beside the passes that use it, and its SPIR-V and MSL are
  committed beside it in `shaders/spirv/` and `shaders/msl/` (`build/CLAUDE.md`, the engine's own
  shaders): an edited shader is remade with `zig build engine-shaders`. The `.zig` files reach both
  through anonymous *module* imports attached by `build/internal/shaders.zig`, never by path —
  `render_parts/shader_code.zig`'s `embed("batch_vert")` names a shader's two at once — and every shader includes `src/core/gpu/bindless.glsl`
  for the global tables through `compileShader`'s include path.

## The module surface

- **`root.zig` is the engine's surface, and `Core` is private so that it is.** A public `Core` would
  make every curated re-export a second spelling of something already reachable — `engine.Gpu` and
  `engine.Core.Gpu` one decl — so the facade could be bypassed and nothing would have to choose it.
  Nor does the root restate `application.*` (`Config`, the API types, the context): an app imports
  `application` for those.
- **The root namespace mirrors the tree** (root `CLAUDE.md`, Structure): the lower modules an app
  uses — `math` and `utils` forwarded whole, `asset` curated to what an app reads; `core`'s vocabulary
  by its own namespaces (`Gpu`, `Audio`, `rendering`, `WindowSystem`, `Input`, `InputState`, `Assets`,
  `boundary`); and one entry per system. Nothing sits flat beside the namespace that holds it — a
  color is `math.Color`, a frame `rendering.Frame`, an atlas `Assets.Atlas`, a live-entity map
  `utils.SlotMap`, a per-second rate `utils.time.seconds` — so an app imports `egg-9` alone and finds
  each thing where its module keeps it. `asset` is snake_case because it has no top-level fields, the
  root `CLAUDE.md`'s test for a namespace.
- **Asset loading does not live here.** See `src/assets/CLAUDE.md` for the formats and
  `src/runtime/asset_manager/` for the loader. The `asset` facade re-exports the vocabulary an app
  uses — handles, kinds, the formats it reads (`AtlasLayout`, `FontLayout`, `Tilemap`, shader and
  texture metadata) — and has no `Manager`/`Config`: the loader is a runtime service reached through
  `Context.assets`, not something an app constructs. **Nor `Registry`/`Manifest`**: those are the
  authoring and install formats, and a tool imports the `asset` module for them (the editor's build
  does).

## camera/

- **`Camera` is a tagged union of the kinds and nothing else** (`camera/Camera.zig`): `orthographic`
  and `perspective`. **Its kinds are projections, not dimensions**: one camera type views a 2D world
  and a 3D one, each kind placed by a `math.Transform3D` and looking along its forward, a 2D view
  being one turned only about +z (`Transform3D.fromTransform2D`). Not a 2D camera beside a 3D one,
  which would split what both share — the matrices, the zoom, the controllers' hold on it — and leave
  an orthographic 3D view or a perspective 2D one belonging to neither. What every kind has — where it is — is
  duplicated in each kind rather than lifted onto the union, so a kind is whole on its own and its
  own settings are reached through its field (`camera.orthographic.projection`). Not a base struct
  of common fields beside a kind: the common part would be spelled twice, on the union and on the
  kind, and drift.
- **Whatever consumes a camera takes a `Camera` and asks it what any kind can answer** — its matrices,
  what it shows at its own depth (`visibleExtent`, `worldBounds`), the map from a target's NDC or
  pixels to the world and back, and a zoom in its kind's own units (`zoomBy`, `clampZoom`). The union
  forwards each to the kind (`inline else`), so a kind lacking one is a compile error at the union,
  and nothing outside it switches on the kind: a renderer draws through any camera it is handed, a
  controller moves any camera. Not a consumer that names its kind — a renderer that is "the
  orthographic path" — which would make every consumer decide again, for each new kind, what that
  kind means to it.
  - **What a camera answers about a plane is about its focus plane** (`visibleExtent`, `worldBounds`,
    `ndcToWorld`, `pixelToWorld`, `worldToPixel`): any plane ahead of an orthographic camera, which
    shows the same at every depth, and the one `focus_distance` ahead of a perspective one, since it
    shows more farther away. In world x and y, as a 2D world needs them — exact for a camera facing
    +z, as every 2D camera does. What a 3D consumer asks is the matrices, `frustumCorners`, the ray
    under a pixel (`pixelToRay`, what picks the thing under a cursor) and the pixel a world point lands
    on (`projectToPixel`, `null` nearer than the camera draws). Both are the union's own, written once
    over what every kind answers — the rectangles a view shows, its view-projection — so a kind has
    nothing to add for them. A ray's direction reaches the view's plane one unit ahead, so a distance
    along it is a depth along the view.
  - **A perspective camera's scale is no part of its view**: its eye is a position and a turn, and
    scaling a perspective view changes nothing visible but its depth range.
  - **The renderer asks two things, once a frame**: the view-projection matrix, which the sprite and
    light passes draw and cull by (`render_parts/culling.zig`, below), and the NDC map a background's
    pixels take back into the world (`NdcToWorld`). The screen layer's camera is its own, an
    orthographic one in output pixels: that space is defined in pixels, whatever the world's camera.
  - **The one switch left is ImGuizmo's**: whether a projection is orthographic is something ImGuizmo
    is told (`imgui_integration.gizmo.matrices`), so the gizmo asks the kind; only an orthographic eye
    needs moving back off its plane.
  - **`lerp` is a view between two**, placed between them and its zoom between theirs, for a frame
    drawn between steps; two kinds, or two orthographic projections, have nothing between them and
    give the second.
  - **The controllers move any camera over a 2D world**: `Follow2D` and `PanZoom2D` take a `*Camera`
    and use only its methods, moving its x and y; the suffix is the world's, not the camera's.
  - **The projections are `math`'s** (`makeOrthographic`, `makePerspective`), written once for every
    kind; each kind's `frustumCorners` places its view's rectangles through one helper
    (`camera/frustum.zig`).
  - **The component's kind is its projection** (`SceneCamera.projection`, a union of each kind's
    projection — `{ "orthographic": { "fixed_scale": 48 } }` in a scene file): what one kind of
    camera differs from another in. `placeAt` makes the `Camera` of that kind, as `Light.kind`
    makes a light of its kind.
  - **`cameras.zig`, not `camera.zig`**: a case-insensitive disk takes that for `Camera.zig`, as
    `sprites.zig` is plural beside `Sprite.zig`.

## camera/Orthographic.zig

- **The camera's inverse map is written once: `ndcToWorld(target_size)`**, an affine
  (`camera.NdcToWorld`: `origin + ndc.x·x + ndc.y·y`, every kind's answer) that `pixelToWorld` applies
  to a pixel's NDC and the background pass pushes to its shader. It is the camera's, not the
  background pass's: a function lives with the
  concern it answers (root `CLAUDE.md`, Structure), and a second copy of the inverse in a pass is a
  copy that drifts. `"the NDC map inverts the projection the shader draws with, turned and
  stretched"` sends NDC points through it and back through `viewProjectionMatrix`, a path it shares
  nothing with.
- **`pixelToWorld` and `worldToPixel`, not "screen".** They take a render target's pixels from its
  top-left, as a target is addressed. "Screen" already means two other things: the window system's
  screen coordinates, which must be scaled to pixels first, and the renderer's screen layer, whose
  pixels count from the bottom-left, y up (`renderer2d.screen`). One word, one meaning.
- **`Orthographic.Projection` is a union, not a height plus a mode flag**, so each convention
  carries only the parameter it needs and no field is ever meaningless. `fixed_scale` (pixels per
  world unit) keeps things the same size on screen and reveals more or less world on *both* axes;
  `fit_height`/`fit_width` pin one axis's world extent, which fixes the field of view in that axis
  at the cost of rescaling content when the window changes in it. This is a visible gameplay
  decision — under a fitted axis, a player cannot widen the window to see further — so the camera
  makes the app choose rather than assuming, which is why `Desc.projection` has no default.
  `zoomBy` exists because the scalars move in opposite directions: zooming in *raises* pixels per
  unit but *lowers* a fitted extent.
  - **The camera keeps its transform, not just the matrices it derives** (`transform()`). A pan is
    an amendment to the current transform; with only the matrices, every caller that pans keeps its
    own copy and pushes the whole thing back in, and two sources of truth for one value are not
    worth the 24 bytes saved. `PanZoom2D` and `Follow2D` amend the camera's own transform for the same
    reason, so a second thing moving the camera is not overwritten.
  - **`clampZoom` exists so clamping does not mean poking the union.** Bounds on a zoom are the most
    ordinary camera operation there is, and `zoomBy` alone cannot express them; without it a caller
    writes `camera.projection` directly and reads `.fixed_scale` off it *without checking the tag* —
    a panic the day the projection becomes `.fit_height`. The bounds are necessarily in the active
    variant's own units, irreducibly, for the same reason `zoomBy` exists, and `zoomScalar` reads
    whichever scalar is live.
  - **`worldBounds` is derived from `world_matrix`, not `visibleExtent` alone**, since the camera's
    own scale lives in the transform; it is the axis-aligned box around a turned view, so larger than
    what is visible and never smaller — the only safe direction for culling. Its tests project the
    bound's corners through the real `viewProjectionMatrix` rather than re-deriving the expected
    numbers, which is what makes them catch a bound that disagrees with the matrix the shader uses.

## renderer2d/Renderer2D.zig

- **`Renderer2D` is the 2D renderer: background layers, then depth-sorted sprites, into scene images
  it owns; lit, bloomed and tonemapped onto whatever output it is handed; then the screen layer over
  that.** The chain is correct only with every clear and load agreeing — the background clears the
  scene; the sprites load color, clear depth, the mask and the normals; the light pass clears its
  image to the ambient; bloom reads the lit scene; the post pass samples them all into the output;
  the screen layer loads the output — and that agreement lives here, once.
  - **The passes are private.** Not public parts an app assembles its own chain from: they exist to
    make this frame, a public pass is a contract on its internals (the scene images, the clear
    order), and the global tables mean a different renderer needs none of them — it is written
    against `Gpu.Context` the way this one is. The golden test drives `Renderer2D` only.
  - **It is handed its output each frame and sizes itself from it**: `render(frame, group, camera, output, content_scale)`.
    There is no `resize` and no event to forward — a window resize and a docked viewport being
    dragged are the same case — and the renderer knows nothing of windows; the runtime keeps a
    surface its window's size (`src/core/CLAUDE.md`).
  - A plain value (`init`/`deinit`): nothing points into it, since the passes take the scene images
    per call.
  - **The scene clear is the first pass's.** The sprite pass loads (`clear_color = null`) and the
    background pass clears, even with no layers.
  - **`render` drops every pass's recordings on every path**, by a `defer` at its top. Each pass
    forgets its own when it renders, but a failure before a pass runs — the scene images not made,
    an output with a depth format — would leave that pass's draws for the next frame, drawn again
    beside its own and growing without end. An output with no area (a minimized window) draws
    nothing and drops them the same way. `"a frame that fails draws nothing it recorded in the
    next"` drives `render` itself on the real device, since the renderer is made only on one.
  - **The output's color format is read once a frame**, by the renderer, and handed to the post pass
    and the screen layer.
  - **The screen layer draws in the output's pixels, over everything** (`drawScreen`): a second
    `SpritePass` instance, rendered onto the output after the post pass, with no depth and a camera of
    its own — one unit a pixel, the origin the output's bottom-left, y up, the world's orientation, so
    a sprite or a text is placed the same way in either (`text.Placement.layer`). Display-referred: it
    skips the scene, so nothing the post pass does to the scene reaches a HUD. A second instance, not a
    second `render` of the first, because a pass writes its frame slot's buffer from the start each
    time. `renderer2d/screen/` places against the output's corners and edges (`Anchor`, `locate`),
    and an entity's placement in points from one, scaled by the display (`place`, `ScreenAnchor`):
    a HUD reads the same size on a dense display.
    The golden test puts a screen quad on exact pixels with the world camera far off and zoomed,
    encoded once through an sRGB and a unorm output.
  - **Threading is the renderer's own.** The engine, `World2D` and the app loop are single-threaded. A
    renderer that wants its CPU work — culling, the sort, packing, recording — to overlap the next
    update owns that thread itself, behind the same calls on its handles: a double-buffered copy of
    its drawables, written by those calls and read by its thread drawing the frame before. Not a
    render thread in the runtime or `World2D`: what crosses between the two threads is the shape of the
    renderer's data, which only the renderer lays out (root `CLAUDE.md`, systems own their data). The
    GPU already runs frames behind the CPU (`GpuConfig.max_frames_in_flight`), so only CPU-side
    render work would move. Not built: nothing measured needs it yet.
  - **`render` is the last scene call, not the last call of the frame.** Command buffers are
    submitted in the order they are vended, so an overlay recorded after it — an editor's UI — lands
    on top of the same output. That is why there is no overlay hook.

## renderer2d/SpritePass.zig

- **The sprite pass is immediate: `draw`, `drawPlaced`, `drawTriangle` and `drawPlacedTriangle`
  record, `render` consumes and clears.**
  What is kept from frame to frame is the renderer's, one level up (the drawables, below): kept ready
  to draw and handed to the pass at each `render` as `Placed` quads, their matrices already made. The
  pass itself keeps nothing, because `render` rewrites every quad every frame and must — the quad
  buffer is `max_frames_in_flight` separate allocations — so a store of its own would hold a second
  copy of what the drawables hold.
  - **At one depth and order, what the renderer keeps draws before what `draw` records for the frame
    alone** (`SortKey.immediate`): a debug line or an app's own quad is an overlay. Kept quads are
    handed over at `render`, after the frame's own were recorded, so without the key their order
    would depend on when each was recorded.
  - **The draw buffer is scratch, not storage.** `draws` lives on the renderer only to keep its
    capacity across frames, exactly as `order` does. Nothing holds an index into it past a frame — no
    generations, no free list, no staleness rules.
  - `render` **`defer`s `discard`**, so every path clears including its early returns and errors. A
    recorded draw surviving into the next frame is replayed and then accumulates: a slow leak and a
    scene that never clears. `test "draws do not survive a frame that failed"` drives it through
    `render`'s error path, with a one-method fake `Frame` that refuses to vend a command buffer.
  - **One `MultiArrayList(Draw)`, not three `ArrayList`s** — for correctness first: one `len` and one
    allocation mean the columns cannot disagree in length, where three independent lists could have
    an append succeed on some and fail on others, and every index in `render` reads all of them at
    one position.
  - **Columns split by access pattern, not by field.** `sort_key` is read `O(n log n)` times by the
    sort and by nothing else; `texture` and `normal_map` once per surviving quad by `render`;
    `quad_data` once by the cull and once by `packQuad`. Splitting `quad_data`'s fields into columns
    as well would turn one random access per quad into several, since the draw order is sorted and the
    columns are not walked in step. `order` stays a separate `ArrayList` because it is a *filtered*
    subset — its length is its own. `items(.field)` recomputes a slice per call, so hoist it out of
    loops.
  - `Quad.transform` is a **`Transform2D`, not the `Mat4f` it becomes**: 24 bytes against 64, it is
    what callers already hold (`Atlas.Sprite.transform` returns one), and its matrix is made once,
    when the quad is recorded. **What the pass keeps of it is an `Affine`**: the matrix's 2D linear
    part and its origin, seven numbers, exactly what `GpuQuad` reads — so a kept quad is composed
    once when it moves and copied every frame after, and the GPU never computes a sine. An arbitrary
    or skewed matrix is not expressible, which is correct for a 2D quad renderer.
  - **Not `begin`/`draw`/`end`**: three calls with an ordering requirement is a state machine, and
    forgetting `begin` piles quads up across frames silently. A consumer that resets cannot be
    mis-sequenced.
  - What would push the buffer out into a caller-owned `DrawList`: a second consumer of the same
    draws (a glow or shadow pass reading what the main pass drew), or building the list off the render
    thread. Neither is true today, and the extraction is mechanical — move two fields and `draw` into
    a struct and have `render` take it.
- **Quads are drawn farthest first, by a stable sort, with no knob.** The depth is
  `transform.position.z`, extracted by `draw` into the `sort_key` column — *derived* rather than
  supplied, because it must agree with what the depth test sees: `batch.vert` gives every local
  corner `z = 0` and adds the quad's `origin`, which `packQuad` takes from column 3 of
  `Transform2D.mat4` — `Mat4f` is `[column_count]@Vector(row_count, T)` — so a quad's vertices all
  land on exactly that z. Extracting it at submission rather than gathering it during the sort lets
  the comparator read a contiguous slice of keys.
  - **Between equal depths, `Quad.sort_order` decides, lowest first** (default 0; a tilemap's tiles
    are `tilemap.backdrop_sort_order`, −1), so a map is the backdrop to a crate standing at its depth.
    A key, not a convention about submission order ("hand tiles over before sprites"), because a key
    is honored whoever submits, in whatever order — a game and an editor drawing the same scene stack
    it alike. What is left to submission order is a tie between two things of one kind, which every
    host walking the scene meets in uuid order. `i16`, like Unity's sorting order: a few bands, never a
    second depth. `"at one depth the lower sort order draws first, whatever order they came in"`
    covers it.
  - **Stability is load-bearing.** Everything at one z is the common 2D case, and an unstable sort
    would let tied quads swap between frames — flicker that is near-impossible to trace back here.
    `std.mem.sort` (block sort), never `std.mem.sortUnstable` (pdq).
  - No `front_to_back`/`none` modes: the first is for an opaque pass and blending is always on here,
    the second only helps a caller who sorted by something better. Add them with a second kind of
    pass. Stability means a pass that leaves everything at z=0 already gets the order its quads were
    handed to `draw` in.
  - The pipeline names `.less_or_equal` rather than taking `DepthState`'s `.less` default.
    Farthest-first order means a later quad at the *same* depth must paint over the earlier one;
    under `.less` it is rejected, which silently occludes co-planar sprites — the common 2D case.
- **Filtering is per quad (`Quad.filter`), and comes from the asset** — `filter` in atlas and texture
  metadata, which `sprite.resolve` and `tilemap.buildQuads` copy onto the quad. Not one sampler for
  the pass: that makes filtering a setting of whatever program draws, which every program drawing the
  same art has to restate; on the asset, a pixel-art atlas and a painted backdrop in one frame are each
  sampled as they were made. The pass owns a linear and a nearest sampler, both clamped (under linear
  filtering, repeat would wrap a sprite's edge into its opposite one), pushes both indices, and a flag
  in each quad's texture word picks one (`nonuniformEXT`, since neighboring fragments may differ). Two
  indices pushed and one bit per quad, not a sampler index per quad: the record stays small and
  `max_samplers` is not capped by a bit field. The golden test's `"each quad is filtered as it asks,
  nearest and linear in one frame"` probes either side of a texel boundary on one quad of each.
- **The pass draws onto a `Target` handed each frame**: color and perhaps depth attachments, their
  formats, the scene's mask and normal buffer when it has them (`Lit`), and whether the shader encodes
  sRGB — the scene images for the world, the output for the screen layer. Pipelines are built per set
  of formats on first use — color, depth, and whether there is a mask — as the post pass's are per
  output format. The encode is a push constant, `encode_srgb`, for an output whose format does not
  encode on write; the sRGB curve is `shaders/color.glsl`, the one the post pass includes too.
- **`Desc.clear_color`.** `null` loads the color a previous pass drew, which is how `Renderer2D` puts
  the background underneath; depth, where the target has it, is always cleared here, as the one pass
  that uses it — the scene's has, the screen layer's output has none.
- **Textures reach the shader through the device's global table.** Each quad carries its texture's
  global index (`Gpu.Context.textureIndex`) in its `GpuQuad`, and the pass's two samplers travel as
  push constants by their global indices. Nothing is written per frame, per batch or per texture, and
  no texture ever splits a draw: `render` issues one per run of a kind and a clip (below), however
  many textures a frame uses. `src/core/CLAUDE.md` has why the
  table sits below the interface, and `src/metal/CLAUDE.md` how it is kept.
  - Resolution happens in `render`, not `draw`. `draw` stays a plain append with no device call,
    which is what keeps the ordering and culling logic testable without a GPU, and only quads that
    survived culling cost a lookup.
  - **A quad names a texture, not an offscreen target.** A sampled target has global indices too, one
    per frame slot, but which is current is known only while recording
    (`CommandBuffer.offscreenTextureIndex`); drawing a render target as a sprite means a quad that
    carries a target handle and is resolved on the recorder — small, and waiting for a user. **The
    one exception is the renderer's own**: a rig silhouette's composite (`QuadData.silhouette`) samples
    the frame's silhouette images, which `render` is handed in its `Target` and resolves on the recorder
    for every composite at once, naming them as sampled targets — no handle in the quad.
  - **A quad with no texture is a solid quad of its tint** (`Quad.texture = null`, the solid bit;
    the shader returns the tint without sampling). Optional rather than defaulted, so a forgotten
    texture is not silently a white square, and no white texture has to be loaded to stand for
    "none". What `Renderer2D.Lines` draws with. The golden test `"a quad with no texture is its tint,
    exactly"` puts a magenta texture at table index 0 — the index a solid quad's word carries, unread.
- **Quads are pulled, not streamed as vertices.** No vertex or index buffer is bound: `render`
  writes one 80-byte `GpuQuad` per surviving quad into a dynamic `.storage` buffer, pushes that
  buffer's address for the recording frame (`CommandBuffer.gpuAddress`) beside the view-projection,
  and draws `6 × n` vertices. `batch.vert` derives the quad from `gl_VertexIndex / 6`, the corner from
  a `{0,1,2,2,3,0}` table (`shaders/quad.glsl`, shared with the light pass), and does the corner
  placement, the V flip and the rotated-corner shift. That leaves no static index buffer — no `u16`
  index type capping the quad count, no staging upload, no flush a growth must wait behind — for four
  multiply-adds per vertex, free on any GPU.
  - **A GPU address, not a descriptor, is how the per-frame buffer reaches the shader.** The buffer
    is one allocation per frame slot, so a binding naming it would be frame-scoped. Not a bindless
    *buffer* table with a per-frame run per buffer either, which is the offscreen-target machinery again for a second resource kind. An address is a value pushed with
    the draw: nothing is written ahead of the frame, nothing goes stale, and `reserve` replacing the
    buffer needs no rebinding because the next frame simply asks again.
  - **`GpuQuad`'s layout is asserted at comptime against the std430 offsets of `Quad` in
    `batch.vert`.** A field reordered on one side only draws garbage with no error anywhere.
  - **The flags ride in the texture word's top eight bits** — a rounded box in bit 24, a silhouette's
    composite in 25, ellipse in 26, unlit in 27, distance in 28, nearest in 29, solid in 30, rotated in
    31 — and `render` asserts no texture index reaches them: 24 bits of index is far past any device's
    table (a million entries is 20 bits), so one that does cannot happen, not an error a caller handles. A normal map's index has a word of its own (`normal_index`), since the
    texture word has no bit to spare, a distance field's range takes another and an ellipse's hole a
    third; the record is 80 B, five 16-byte rows. The shaders read the same bits from `shaders/quad_flags.glsl`, and `"the texture
    word's bits are the ones the shaders read"` reads that header and compares, so a bit moved on one
    side alone fails a test rather than drawing the wrong flag. Each flag has a packing test of its
    own, against the index and the other flags.
- **What covers a quad is its texel's color, a distance, or an ellipse (`Quad.coverage`)** —
  `.distance_field` for a font's glyph: red is the distance, 0.5 on the edge, and the quad is its tint
  where the distance is past the edge. A flag bit, not a second pipeline: the record and the draw are
  the sprite's, only the fragment's last step differs, and a frame of text and sprites stays one draw
  in one depth order.
  - **Drawn at its texels' size or larger, the edge is spread over one screen pixel from the field's
    own gradient** (`smoothstep` across the derivatives in `sprite.glsl`), so it is equally sharp at
    any size. The golden test `"a distance-field quad is its tint inside the edge…"` checks it on a
    hand-made disc field: the tint inside and the clear outside exactly, a pixel on the edge between.
  - **Drawn smaller, each pixel is covered by its share inside the edge**: four samples at the centers
    of its quarters, each read at the mip level made for a quarter (`textureGrad`), each the share of
    its quarter inside — the distance against how far it moves across the quarter, a ramp, exact for a
    straight edge — and their mean. One sample per pixel skips strokes thinner than a pixel, so text
    zoomed out loses letters and scatters pixels, and the gradient, flat wherever the field runs out
    within a pixel, makes every edge hard. Not `smoothstep` per quarter, which undercounts a quarter
    the edge only clips.
  - **That needs the field's range, so the quad carries it** (`Quad.DistanceField.range`,
    `GpuQuad.field_range`): how far the distance moves across a pixel is texels per pixel, from the
    coordinates' derivatives, over the range. The gradient alone cannot say it: it is zero where the
    field has run out, exactly where a minified pixel needs it.
  - The golden test `"a distance-field quad drawn smaller than its texels…"` checks it on a hand-made
    straight edge four texels to a pixel: a pixel three quarters inside covered three quarters, one
    wholly outside the clear, one inside the tint; the text reference covers the curves.
  - **`.ellipse` cuts a quad to the ellipse inscribed in it**, worked out in the fragment shader — a
    circle on a square quad, solid or textured, a ring with a `hole` — its edge spread over one screen
    pixel from the gradient of the distance, as a field's is. **Worked out, not a disc texture**: a
    texture is sharp only near the size it was made at, and a ring's every width would be another one.
    It is cut by the fragment's place in the quad's own square (`batch.vert`'s `out_local`), never the
    texcoords, which are the source rect's — an atlas sprite cut to a circle is the quad's circle. The
    golden test `"an ellipse quad covers the ellipse inscribed in it…"` checks a disc, a ring and a
    textured quad drawn from part of its texture: the tint inside and the clear outside exactly, a
    pixel on the edge between. **It may taper into an egg** (`Ellipse.taper`, in the word a distance
    field's range takes): its height at each x the ellipse's share of a straight line's between its
    two ends' heights — a rig's ellipse part wider at its head (`asset.Rig.Shape`).
  - **`.rounded` cuts a solid quad to a box along its x axis**, tapering in a straight line from its
    left end's height to its right's, its corners rounded (`Quad.Rounded`) — a rig's capsule, rounded
    rectangle or tapered limb. **A signed distance, not a texture or a mesh**, so its edge is spread
    over one screen pixel from the distance's own derivatives at any size, turn or stretch, as the
    ellipse's is; measured in the quad's heights, so a quad stretched further stretches the box as it
    would a texture. Its corners' radii are worked out once on the CPU (`computeRadii`) and ride with
    the box in the source rect's words, which a solid quad leaves unread, the right radius in the field
    range's — so the record stays 80 B and the shader only measures. A solid quad's alone, asserted:
    its texture coordinates are its box. **The distance is to the nearest of the edge's pieces** — each
    end's straight, each corner's arc within the directions it spans, the side between — signed by
    whether the point is in the box and out of both corners' pockets. Not the arc's distance wherever a
    point lies past its center, which a short, steep box breaks: a corner's center lands past the other
    end and its cone sweeps the inside, measuring a point beside an end as deep. **A radius is held to
    the box's size** (`aspect` and both half heights), and each end's largest written so a side near
    upright divides by nothing that rounds to 0: a box nearly no length long and steeply tapering
    otherwise asks a radius of infinity, and draws nothing. `measureDistance` is the shader's
    `measureRounded` on the CPU, what `Placed.contains` — picking — reads, and what the unit tests
    derive by hand; the golden tests of a rig's shape parts (below) probe the GPU's.
  - **A solid quad cut to a shape is drawn a pixel larger than its quad** (`batch.vert`), its place in
    its own square carried on past ±0.5: where the rounded box or the ellipse meets the quad's edge —
    every side of a capsule, the four ends of an ellipse — the outer half of the edge's spread would
    otherwise fall off the quad, half-strength stairs along a turned limb. The pixel is the target's,
    from its size (`PushConstants.target_size`) and how far the quad's axes reach on it at its center.
    Not a textured ellipse, which past its source rect would sample its neighbors in the page; and not
    a box inset in a quad padded on the CPU, which knows no pixel size. Inside the quad a pixel's place
    in its square is the same interpolated from the larger quad, so what was drawn is drawn as it was;
    the golden test `"a shape part's edge between pixels…"` probes a side off the pixel grid past the
    quad's edge, straight and turned.
- **Triangles are a second record and a second pipeline in the one stream** (`Triangle`,
  `GpuTriangle`, `batch_triangle.vert`): three corners, each its own texture coordinates, at one depth
  — what a rig's mesh part draws (`renderer2d/rig/`), and `Renderer2D.drawTriangle` records. **Not
  quads cut in half**: a mesh's texture coordinates are any three points of its page, which a quad's
  source rect and corner table cannot say; nor a quad record grown to say them, which would grow every
  sprite by a third for what a rig's parts use. **One stream, not a pass of their own**: a draw is a
  `Shape` — a quad's `QuadData` or a triangle's — in the one column, culled, sorted and tied exactly as
  a quad is, so a mesh part sorts between a rig's region parts and a sprite at its depth, and ties keep
  the order they came in across both kinds. `render` writes each kind's records into a buffer of its
  own in the draw order and splits its draws into runs of one kind and one clip, binding a kind's
  pipeline and pushing its buffer's address where the kind changes — a run then reads a contiguous range
  of its buffer — so a frame of quads alone is still one draw and never makes the triangles' pipeline.
  - **The fragment shaders are the quads'**: `batch_triangle.vert` writes `batch.vert`'s outputs, so
    texturing, tint, the filter flag, the unlit mask and the normal buffer are one code path. A triangle
    is never a distance field, an ellipse or a rotated source: its texture word is a quad's with only
    the unlit, nearest and solid flags set.
  - **Its normals are turned by the image's axes as its texture coordinates lay them out**
    (`imageAxes`, on the CPU, into the record): the world's move as u grows, and as v shrinks, each
    normalized — a quad's axes as `batch.vert` normalizes them. So a quad's texture drawn as two
    triangles lights exactly as the quad, turned, flipped, and from a rotated page too, where the page's
    up lies along the sprite's left with no flag. Worked out once per triangle per frame on the CPU,
    not per vertex on the GPU, which would need all three corners in each vertex.
  - **Culled by its corners** (`culling.isTriangleVisible`): dropped only when all three are outside
    one side of clip space, exact since a side's test is linear there. **Capacity grows** as the quads'
    does (`Desc.max_triangles`, 96 B a triangle).
  - The golden tests draw a texture as a quad and as two triangles and compare every pixel, nearest
    and linear; bend a mesh's center vertex and probe the texels it took along; sort a triangle between
    two translucent quads; cover the view with a triangle whose corners are all off it; and light every
    normal-mapped case as triangles too.
- **A quad may be clipped to a rectangle of the target** (`Quad.clip`, in its pixels from its top-left):
  `render` splits its one draw into a draw per run of quads with one clip in the draw order, each under
  `CommandBuffer.setScissor`, and the scissor back to the whole target where a run has none. What a
  scroll area clips with, and what every ImGui draw command carries. Not a rectangle in each quad's
  record discarded in the fragment shader, which would grow every quad, world sprites included, by a
  sixth for what a few UI quads use; nor quads cut on the CPU, right only for quads that do not turn.
  A clip costs a draw where it changes, and a clip wholly off the target draws nothing. The golden
  test `"a clipped quad draws only inside its clip…"` probes each edge, a clip the target cuts, and an
  unclipped quad after clipped ones.
- **Capacity grows; it is not a cap.** `Desc.max_quads` (default 1024) sizes the quad buffer, and
  `render` doubles it when a frame submits more (`record_buffer.zig`'s `reserve`) rather than failing.
  `draw` grows its own columns, so the only fixed size is the GPU buffer's. 100k quads render
  from the 1024 default by growth. Budget it — a quad is 80 B and the
  buffer is *dynamic*, so 100k quads is 24 MB at a frame depth of 3. It never shrinks: a scene that
  peaked once will peak again, and shrinking means another buffer made and the old one held until
  its frames finish.
  - **Growing destroys the old buffer** mid-frame, which is safe because a destroy frees only once no
    frame can read it, the one recording included (`src/core/CLAUDE.md`, destroying resources).
- **View culling lives in `render`, is unconditional, and is narrow-phase, in clip space**
  (`render_parts/culling.zig`, shared with the light pass): a quad is dropped only when it is wholly outside one
  side of the clip volume — left, right, top, bottom, near or far — through the view-projection
  matrix alone, so it is right for any kind of camera, a perspective one whose view widens with
  distance included. Per side, the quad's center and half its two axes taken toward the inside — a
  plane test on the parallelogram, exact, and no corners transformed. A rectangle in the world, the
  camera's visible box, is not the test: under perspective it drops what is farther away and still in
  view. It runs in the same walk
  that builds `order`, before the sort, so what is offscreen costs nothing to order either — and
  before the capacity check, so offscreen quads never force a grow.
  - **Not in `draw`**, which has no camera. Hoisting the camera to a field set before the draw loop
    would put back exactly the begin/draw/end sequencing the submission API exists without.
  - **No knob.** There is no reason to want offscreen geometry drawn, unlike the sort-order question
    where a future opaque pass genuinely wants the opposite. A pipeline that displaced vertices would
    break the bound — the knob would belong to that pipeline, not to culling.
  - The shape tested is the quad's own placement (its `Affine`: center and axes) and ignores
    `source`, which moves texture coordinates, never geometry. It keeps a quad past a corner of the
    view that no one side separates from it, and never drops one on screen, which is the only safe
    direction — keeping an offscreen quad costs one 80-byte write, dropping a visible one leaves a
    hole. `"through a perspective matrix, the view widens with distance…"` (`culling.zig`) and
    `"through a turned camera, what is on screen is kept and what is off it dropped"` cover it.
  - **This does not save walking your entities** — by the time a quad is here its entity has been
    touched and its `QuadData` copied. Skipping entities wholesale is broad-phase, needs a spatial
    structure, and belongs to whoever owns them: the renderer has no idea how the world is laid out.
    Both are worth having; this one is nearly free and holds regardless of what the caller submits.

## Rig silhouettes: `renderer2d/rig/silhouette.zig`, `SilhouettePass`

- **A rig's figure may draw parts as one silhouette** (`Renderer2D.RigSilhouette`, what a rig's groups
  are drawn as — `asset.Rig.Group`): flat together, outlined around the whole shape, shaded on the side
  away from a light, edged where a later member lies over an earlier one, each member toned — faded in
  from a point — its edge faded near a point, and casting a shadow onto the earlier members. The
  renderer names no rig: a posed part is a member of a silhouette or of none
  (`RigPartPose.silhouette`), and the points its fades are measured from are handed with each pose, in
  the figure's frame, as its vertices are.
- **What a pose may change is handed with each pose, not kept with the silhouette**: a member's tone
  and whether it draws its edge, fades it and casts its shadow (`Membership`), and the silhouette's
  light (`RigSilhouette.Pose`, one per silhouette with every `poseRig`). The silhouette keeps what does
  not change from pose to pose — its unit, its light's space, its lines, a member's fade distances and
  shadow offset. One spelling each: a value set both in the silhouette and the pose would leave which
  wins to a rule nobody reads.
- **The order is the figure's, kept exactly.** A rig is drawn at one depth in its pose's order, so the
  only things that can come between a silhouette's members are the figure's own other parts, and the
  order is known every frame. Each pose's members fall into **runs** — members next to each other in
  the order, no other part between (`findRuns`; a member of another silhouette ends a run too). The
  silhouette is drawn into images of its own, then composited back into the sprite stream at the
  rig's depth: the outline once, where its first member is drawn, keeping only the pixels outside the
  silhouette; then a quad per run where the run starts, keeping only that run's members' pixels. So a
  part drawn after members covers them and the outline, a later run covers a part drawn before it, and
  nothing of a run covers the outline's ring. Ties at one depth keep the order they came in, the sprite
  pass's stable sort, which is what places each composite.
- **The images are one set for every silhouette of the frame** (`SilhouettePass`): a region each, at
  the output's resolution — the members' bounds on the output, padded by the outline and a pixel,
  cut to the output and as far past it as any effect reads and a pixel — packed in rows at fixed
  pixels, so the images growing to hold a frame's regions moves none. **Cut by the reach, not the
  outline**: a pixel on the output's edge reads a shade's, a shadow's or an inner edge's offset away,
  and a region ending sooner would read its own edge as the silhouette's — a false shade band, a lost
  shadow along the screen's edge.
  - **Their room is two outputs tall** (`max_heights`), so a frame of figures filling the output more
    than twice over draws the rest as their parts rather than holding images many outputs large — each
    a frame slot's, in four images of up to eight bytes a pixel. **And they shrink**: after
    `shrink_after_frames` (120) frames in a row needing at most half their height, they are made again
    at what is needed, so a moment of many figures does not keep its memory for the run. Not shrunk at
    once, which would remake them each time a crowd comes and goes. Four images: the flat color,
  premultiplied, and beside it each pixel's **ranks** — which member of its silhouette is on top, by its
  place in the draw order from 1, 0 for none (`ranks_format`, r8), twice — drawn by a sprite pass of the
  silhouette pass's own (`Target.ranked`, `batch_ranked.frag`) with every member clipped to its region;
  then the effect color, a quad per region (`silhouette.vert`, `silhouette.frag`) reading the others by
  texel. A rank is written whole or not at all (alpha 1 or 0 under the blend), so the topmost member's
  is exact. A composite then samples the effect color and the rank by texel — its texture coordinates
  are the images' pixels, so they never move when the images grow — and keeps the pixel when its rank
  is in the composite's window.
  - **Two ranks, for two questions** (`SpritePass.Ranked`): which run draws a pixel — the topmost member
    covering any of it (`ranks`), so a faint fringe is drawn with its member's run and none is lost —
    and which member the pixel shows — the topmost covering at least half of it (`shown`), by its own
    shape, not its tint's fade — which every effect is decided by: the inner edge, a cast shadow. Decided
    by the first, a later member's faintest fringe would claim the pixel, the edge would fall a pixel
    outside where its member is seen and jump wherever the fringe's alpha crosses a byte's first step —
    a ragged, speckled line. A pixel no member covers half of — a fringe over nothing — shows its topmost.
  - **A member is toned as it is drawn flat**, by its record — each draw names its own beside its rank
    (`QuadData.member`), the flat pass reading the records' buffer the effect pass writes, a frame-scoped
    write landing in mapped memory before any of the frame runs — not by the effect pass after. A pixel of the flat color already mixes every member covering it, and a rank names one: toned
    by the topmost, a later member's soft edge would tone the earlier member under it too, a dark or
    bright fringe wherever a toned limb crosses the body. Toned before the blend, the edge mixes the two
    as each would draw toned by itself.
  - **Ranks, not member indices**: what each effect asks is which member is *later*, and a rank says
    it whatever order a clip's draw order puts the members in. Each region's members' records are
    handed in rank order, per frame, read by address as every per-frame record is (`GpuRegion`,
    `GpuMember`). So a silhouette holds at most 255 members (`asset.Rig.max_group_slots`), each named
    by one part of a pose at most, and a figure 256 silhouettes (`asset.Rig.max_groups`).
  - **Where a pixel is partly covered, the outline is under it in the effect color**, composited there:
    the run keeping that pixel draws the outline beneath its edge, and the outline's composite keeps
    only rank 0. Without it a silhouette's soft edge would show the scene through a gap in the line.
  - **Unlit and flat**: a composite writes the unlit mask whole and the normal buffer flat, so a
    silhouette's look is its effects', not the group's lights' or its parts' normal maps.
  - **Each effect is a disc of texel reads at most `max_effect_pixels` (8) wide**, in the output's pixels
    whatever the silhouette asks: a line's width, a shade's or a shadow's offset. The outline is the
    most of the silhouette's coverage within its width, each texel weighted by how much of the line
    reaches it (`coverWithin`: whole to the width, the pixel's share across the last); the inner edge
    the same over later members' ranks, times their fade. Not a distance field (jump flooding) of the
    region: a field is passes per region and a buffer more for widths of a few pixels a figure needs.
  - **A cast shadow is per pixel, from the ranks**: a pixel is in a later member's shadow when the
    rank its offset toward the light reads is that member's. So it falls only on members earlier than
    the caster, and only where the caster's own topmost pixels reach — a caster partly under another
    later member casts less than its whole shape would. The approximation is the ranks': one member a
    pixel.
  - **Lengths are the figure's units or points** (`Unit`): the figure's scaled by its placement and the
    camera's zoom (`measurePixels`, the mean of the scale), points by the display's content scale. The
    light is a direction in the world or in the figure's frame (`LightSpace`), turned onto the output
    with the camera, and with the figure's placement too in its frame — so a mirrored figure keeps its
    shade on the scene's dark side in the world, and on the side its art is drawn dark in its frame.
  - **A member may draw no inner edge** (`Member.edge`): the edge on the earlier members a later one
    lies over is the later member's, as its fade is.
  - **A silhouette the images have no room for is drawn as its parts**, each by itself, logged once per
    rig: past their two outputs' height, or a region wider than the rows, which cut to the output it
    never is. One wholly off the output and its outline draws nothing. Out of memory is never that fallback:
    every record is reserved before a region is placed, and the error goes up.
- **The golden tests probe each rule by hand** (`tests/rendering/renderer2d.zig`): an outline's ring at
  its width in figure units at two zooms and in points, the draw order across two runs and a part
  between them — against `references/silhouettes.png` too — the shade, and no false shade where a
  figure crosses the output's edge, a tone and its fade, a member's soft edge over an earlier one mixed
  as each would draw toned, a fringe too faint to be half its pixel leaving the edge and the shadow to
  the member under it, an inner edge far from its point and not near it, a member drawing none, one faded past covering any pixel showing nowhere, in the figure's frame shading a mirrored figure on its mirrored side, a shadow on the earlier
  member alone, and a mesh member drawn over frames on one renderer as the
  images grow for a taller pose and shrink back.

## renderer2d/BackgroundPass.zig

- **Background layers are not quads.** A background repeats without end and moves at a fraction of
  the camera's speed; a quad sits at one place in the world. With sprites it would take a quad large
  enough for any zoom, or copies re-placed to keep up with the camera — and a repeating sampler,
  which the sprite pass does not use, since clamping is what keeps sprite edges clean. So each layer
  is the full-screen triangle (`fullscreen.vert`, shared with the post pass and bloom), and
  `background.frag` maps the pixel back to the world and into the layer's tiles.
  - **NDC → world is an affine taken from the camera once per frame** (`Camera.ndcToWorld`),
    not an inverse matrix, so zoom and rotation are right for free and the shader does two
    multiply-adds. The camera's, not this pass's (the camera's section).
  - **`parallax` per axis; 1 is fixed in the world, 0 fixed on screen.** Zoom applies to every layer
    regardless. A zoom-independent layer would be a field of its own; nothing wants one yet.
  - **`repeat_y = false` is a band cut off in the shader, not a clamp.** Clamping would smear the
    band's edge row across the rest of the screen; a discard lets the layers behind show through.
    **It samples before it discards**: a mip level is chosen from the derivatives across a 2x2 quad of
    pixels, undefined once one of them has been discarded, so a band's top and bottom rows could read
    a wrong level. `"a background layer drawn at half size samples its first mip level"` pins the
    level; the edge itself is undefined behavior no probe can reliably show.
  - Immediate, like the sprite pass: `draw` records, `render` draws in recorded order (back first)
    and forgets. Each layer pushes its texture's global index and the index of the pass's repeating
    sampler for the layer's `filter` — its texture's, as for a quad. `"each background layer is
    filtered as it asks"` puts a nearest and a linear band in one frame.
  - **The golden test's probes are derived by hand**: tiling and wrap in both directions, the seam,
    half parallax shifting a layer, the band's edges, a half-alpha layer over another.

## renderer2d/SceneImages.zig

- **The renderer owns its scene images and hands them to each pass per frame.** Color, depth, the
  unlit mask and the normal buffer (the light section, below), created at the output's size and
  recreated when it changes; format, size and recreation travel together, so one place owns all of
  them. Not a public scene target that several renderers borrow by pointer, sitting *above* them the
  way URP's `UniversalRenderer` or Unreal's `FSceneTextures` do so renderers can share one depth
  buffer: with the passes private to one renderer, nothing else shares them, and passing the images
  per call rather than by pointer is what lets `Renderer2D` be a plain value. The pipelines, which
  must survive a resize, are built against the formats, which never change.
  - **The scene format is the engine's choice, never the output's**, and defaults to
    `r16g16b16a16_sfloat` — linear, 16-bit float. Every pipeline that draws into a scene is built
    against it, so inheriting the output's would make all of them depend on whatever format a surface
    or a caller's target has. Pinning it leaves only
    what draws onto the output coping with its format — the post pass and the screen layer — which
    is their job.
  - Linear float rather than an 8-bit display format because a scene is **scene-referred**:
    blending belongs in linear space, values above 1.0 have to survive for exposure and bloom, and
    tonemapping needs something to tonemap *from*. The cost is 8 bytes per pixel instead of 4, which
    scales with resolution rather than with scene complexity. `Options.formats` still lets an app ask
    for LDR, or no depth.
  - **The mask and the normal buffer are made with the color whether or not a frame is lit**, so
    lighting can come and go without remaking the scene.
  - **Resizing builds the new images before destroying the old**, so a failure leaves the renderer
    drawing at the old size; the old ones are freed once the frames drawing into them finish.

## renderer2d/PostPass.zig

- **The post pass turns the scene into the output**: the scene multiplied by the light image where
  the unlit mask lets it, bloom added, exposure and the tonemap applied, then the encode — each step
  the light section below describes. At the environment's defaults it is exactly a copy with an
  encode.
- **It is not a quad**, which is why it is not the sprite pass drawing one. It has no camera, no
  transform, no batching, no depth and no blending, and the standard full-screen *triangle* is
  generated from `gl_VertexIndex`, so it binds no vertex or index buffer at all. Routed through a quad
  renderer it would compute aspect → world extent → quad scale → view-projection only to arrive back
  at the identity, and re-derive that scale on every resize. A triangle twice the screen's size, not
  two, avoids the diagonal seam a two-triangle quad puts through the pixels it shares.
  - **One pipeline per output format, built on first use and cached.** The output is an argument to
    `render`, so one renderer can present to a surface and to an offscreen image; each format needs
    its own pipeline and its own encode decision.
  - **It converts scene-referred to display-referred, which is the reason the scene format can be
    pinned.** The scene is linear fp16; the output is whatever the device gave us. Against an sRGB
    attachment the hardware encodes on write and the shader must *not*, or the curve is applied
    twice; against any other format the shader must. The pass decides per output format
    (`Format.Color.isSrgb`, by name — `Format.Color` mirrors Vulkan's spelling, so an enumerated list
    would be a second thing to keep in step) and passes the answer as a push constant.
    - **`srgb` is matched as a name *segment*, not a suffix.** `endsWith(…, "_srgb")` is right for
      `b8g8r8a8_srgb` and wrong for `a8b8g8r8_srgb_pack32`, a legal surface format. Wrong in the
      worse direction:
      `encode_srgb` goes true, the shader applies the curve, the hardware applies it again, and the
      only symptom is a washed-out image. A test pins the segment match.
  - The non-sRGB branch is **explicit rather than implicit** precisely because it would otherwise
    rot: a surface is sRGB (Metal's layer is `bgra8_unorm_srgb`), so that path runs only for an
    output of another format. The
    golden test encodes through an sRGB and a unorm output both.
  - The encode is the exact sRGB transfer function, not a 2.2 gamma approximation — the linear toe
    below 0.0031308 is what keeps darks from crushing, and it is what the hardware path does, so
    the two agree.
  - Orientation is the identity, without a flip, unlike `batch.vert`: `uv.y = 0` maps to NDC
    `y = -1`, which is the top in the interface's clip space, and samples texel row 0, which is also the top. The quad
    path needs its V inversion because `Orthographic` negates Y so world +y is up; the triangle writes
    NDC directly and needs none.
  - **`AttachmentUnavailable` is the only error that skips a frame** — a surface with nothing to draw
    into this frame: a window hidden or minimized, handed no drawable. Anything else is a fault and
    returns: swallowed, it would be a silently successful `render`.

## render_parts/: what every renderer is built from

- **What several passes do is written once, in a part file of its own** (root `CLAUDE.md`, one answer
  per question), and **what more than one renderer uses sits in `render_parts/`**, beside the
  renderers — not in one renderer's directory for another to import sideways. `fullscreen.zig`, the
  full-screen triangle's pipeline (with `fullscreen.vert`); `pipeline_cache.zig`, pipelines made per
  key on first use, the sprite pass's per set of formats and the post pass's per output format;
  `record_buffer.zig`, a per-frame storage buffer of records read by address that doubles when a frame
  needs more, the sprite pass's quads and the light pass's lights; `culling.zig`, clip-space culling,
  right for any camera; `display.zig`, the `Tonemap` and `Bloom` an environment says, every
  renderer's terms (`engine.render_parts`); `BloomPass.zig`, bloom's chain over any scene image; and
  in the shaders `color.glsl`, the sRGB encode and the tonemaps, and `bloom.glsl`.
- **`BloomPass` takes a renderer's own first downsample**, reading two images beside its scene
  (`bloom.glsl`'s `extra_index0/1`), as the 2D renderer's reads its light image and unlit mask
  (`renderer2d/shaders/bloom_down_lit.frag`); without one, the first level is the scene thresholded.
  Not flags for one renderer's images in the shared pass, which would make every renderer's bloom
  know the 2D lit formula. The downsample's filter is written once (`BLOOM_DOWNSAMPLE`).
- **What one renderer's passes share stays in it**: the 2D renderer's `quad.glsl` (a quad pulled as
  six vertices, its corners), `quad_flags.glsl` (the texture word's bits, for `batch.vert` and
  `sprite.glsl`) and `lit.glsl` (the lit formula — the scene times the light image, except under the
  unlit mask — and the two images applied at a point, for the post pass and bloom's first level).

## renderer3d/

- **`Renderer3D` is the 3D renderer, shaped as the 2D one is**: one public type, its private passes —
  `ForwardPass`, `ShadowPass`, `PostPass`, and bloom through `render_parts/BloomPass` — its `SceneImages` (linear fp16 color and D32 depth, fitted to the output
  each frame, and their multisampled pair) and its shaders, and under it the components it draws (`mesh/`, the `Mesh` component and
  the `MeshSet` that keeps them; `light/`, the `Environment`). Groups, drawables behind handles placed
  by a `math.Mat4f`, `render(frame, group, camera, output)` with no resize to call: a world uses either
  renderer the same way. What both draw from is `render_parts/`.
  - **What exists for one frame is drawn beside what it keeps** (`drawMesh`, `drawLight`): an app's
    preview, a debug view, an editor's view of an authored scene. Kept as a group of the renderer's own
    that no handle outside reaches (`frame_group`), drawn with whichever group `render` draws and
    emptied by it on every path — so a mesh for one frame is resolved, culled, shadowed and lit by the
    same code as a kept one, not a second path beside it. One sun a frame: a frame's beside its group's
    is `error.DirectionalLightRepeated` at `render`, since the forward pass shades by one.
  - **Lines for one frame are drawn over the finished frame** (`drawLines`, `LinesPass`): after the post
    pass, onto the output, tested against the scene's depth and never writing it — hidden behind what is
    nearer, their color as given whatever the exposure and tonemap, a constant number of pixels wide
    whatever their distance (widened square to themselves on the target in `lines.vert`), pulled a hair
    nearer so an outline on its own surface wins the test. Cut where they pass the near plane before
    they are widened, so their width runs across what is seen. What a debug view draws through
    (`World3D.drawDebug`). Not quads in the scene image, which bloom and the tonemap would change.
    **Their edges are covered, not cut**: each quad reaches half a pixel past the line and its ends, and
    `lines.frag` gives each pixel the share of it inside — so a line on whole pixels is drawn exactly as
    a hard quad would, and one between them is smooth over a single sample.
  - **The scene is drawn at four samples** (`Options.samples`, four unless an app says one): the
    forward pass draws into a multisampled pair (`SceneImages.multisampled`) and resolves it into the
    scene images, color averaged and depth by its first sample, so bloom, the post pass and the lines
    read images of one sample as at one. The shadow map stays at one: its edges are filtered already.
    Not a post-process filter (FXAA, SMAA), which blurs what is not an edge and misses thin geometry;
    shading's own aliasing — a highlight's shimmer — is TAA's (README). **Samples are averaged before
    exposure and the tonemap**, so an edge between far brighter than white and dark stays hard: what a
    resolve weighted by brightness would answer, which needs a shader to read a multisampled image, which
    the interface does not offer.
  - **A masked material's edge is its coverage at four samples** (`shading.glsl`, `ALPHA_MASK`): its
    alpha is sharpened to a ramp one pixel wide about the cutoff and written with alpha-to-coverage
    (`ForwardPass`'s masked pipelines), so a leaf's cut edge is as smooth as a triangle's, and discarded
    only where it covers nothing. The frame record says which (`alpha_to_coverage`); at one sample the
    shader cuts at the cutoff, since one sample's coverage from alpha is the device's choice.
  - **What a frame cost is read back, not logged** (`Options.measure`, `readStats`): each pass's time on
    the GPU into a slot of the renderer's own `Gpu.PassTimes`, the clusters' culls each a pass of their
    own, bloom's chain a run of slots summed into one, read a frame late; and what the last `render`
    recorded — submeshes drawn, clustered and culled, pipelines and meshes bound, point lights — counted
    always, since counting costs nothing. **What the GPU chose to draw by clusters is counted where it
    chose it** (`Stats.clustered`): each pass's cull adds every cluster it keeps and its triangles into
    a `Gpu.Counters` set the renderer holds, the forward pass's two then the shadow's, read a frame or
    more late as the times are — always, two atomics a cluster kept. The forward cull asks for the set
    every frame, clustered instances or none, so a frame drawing nothing clustered reads as none rather
    than as the frame before it. The rest of the measuring is off by default: a
    device that cannot time a pass still draws, and nothing is made. One `render` a frame while
    measuring, or its slots are named twice. What a benchmark and a game's own overlay read alike.
  - **No screen layer yet**: a HUD over a 3D scene is a `Renderer2D`'s screen layer drawn onto the same
    output after it.
- **A mesh drawn is kept ready to draw** (`MeshSet`): its loaded mesh, borrowed from the asset set it
  was added through (valid until that set unloads it, or a reload — a world rebuilt on `revision`), each
  of its materials resolved once into what the shader reads — factors, each texture's global index and
  its sampler's — and its placement's normal matrix and whether it mirrors, made when it moves.
- **The forward pass and the shadow pass draw from one `DrawList`** (its file comment): the mesh set
  records each submesh as a call and a record; vertices are pulled by address, each record read by
  address and named by the draw's first instance, so a submesh is one indexed draw, ordered by pipeline
  then mesh so each is bound once a run. The two passes differ in their pipelines and their targets
  alone, so the bookkeeping is written once.
  - **Pipelines differ by four things** (`DrawList.Variant`): how its vertices are pulled — a
    submesh's by the index buffer, a cluster's through its triangles (below); a masked material's fragment shader
    discards (`mesh_mask.frag`, the same body as `mesh.frag` with `ALPHA_MASK` defined — a shader that
    can discard gives up early depth for every draw, so opaque draws keep one that cannot); a
    double-sided one culls nothing; and a mirrored placement winds its fronts the other way — a negative
    determinant turns a triangle round, so a single-sided mesh mirrored by its entity is drawn, not
    culled. Not a mirrored mesh's indices reversed per draw, which would be a second index buffer per
    mirrored drawable.
  - **A normal is carried by the placement's cofactors**, times its determinant's sign — the inverse
    transpose, up to a length the shader normalizes — so it stays square to a stretched surface; a
    tangent by the placement itself, its `w` turned by the same sign.
  - **The front face is counter-clockwise**: a triangle's front goes round counterclockwise seen from in
    front (`asset.MeshLayout`), and the projection negates y so the target shows what the camera sees
    upright. The golden test's single-sided quad pins it.
- **Each submesh is culled by its own box** (`render_parts/culling.zig`'s `isBoxVisible`): its bounds'
  center and three edges carried by the placement, so a stretched or turned mesh is culled as drawn.
- **And drawn at the coarsest level of detail within `Options.detail_pixels`** (`mesh/Detail.zig`, one
  a frame from the camera): each baked level's deviation from the full surface (`asset.MeshLayout.Level`)
  times the placement's largest scale, projected at the depth where the submesh's box is nearest the
  eye. **From the projection alone** — what a unit spans at depth d is the projection's y scale over clip
  space's w there — so any kind of camera chooses alike, with nothing switching on the kind. **One pixel
  by default, so a change of level moves no edge visibly and needs no blend or hysteresis.** A box behind
  the eye, which only a shadow sees, is measured at its distance; one the eye is inside draws whole.
  **A caster's shadow takes the level the camera chose for it**: drawn coarser than it is shaded, a
  surface would shadow itself where its shape differs. Counted in `Counts.Draws.triangles`. On an M4
  Pro, `bench-render`'s 256 spheres of 65 536 triangles draw 11.3 million triangles whole — 4.5 ms of
  shadow and 4.9 of forward — and 172 thousand at their levels, 0.22 and 0.25 ms.
- **A submesh baked with clusters is drawn cluster by cluster, its cut chosen on the GPU each frame**
  (`ClusterList`, `Options.clusters`, on a device with compute and mesh shaders): the CPU culls it by
  its box as any submesh and records it as an instance, its placement and material a record of the
  draw list; a compute pass before each pass that draws (`cluster_cull.comp`) tests every cluster of
  every instance, a thread each, and lists those to draw by pipeline, counting each into that
  pipeline's indirect draw; the pass then draws one indirect mesh draw per pipeline, a threadgroup a
  cluster (`cluster.mesh`), each of the cluster's vertices placed once and its triangles written over
  them. A large mesh is then fine where it is near and coarse where it is far, at once, which a level
  for the whole submesh cannot be.
  - **A cluster is drawn when its own deviation spans no more than `detail_pixels` and its parent's
    spans more** (`asset.MeshLayout.Cluster`), each on its own sphere: a test of one cluster alone,
    whose answers together cover the surface once with no crack wherever the camera is — so long as a
    sphere inside another never spans more, which holds **measured at the sphere's distance from the
    eye** (`Detail.measureSpherePixels`), not its depth as a level is: a level's test switches to the
    distance behind the eye, and a parent reaching behind the eye would then span less than its child.
    At a view's edge a cluster strays up to 1/cos of its angle off the view more than at its center.
    Written in Zig and again in the shader, the Zig one what the unit tests pin.
  - **Then its sphere against the view's six planes** (`culling.findPlanes`, `isSphereVisible`). Not by
    facing — no normal cone is baked — nor by occlusion yet (README).
  - **The shadow's cull chooses with the camera's projection**, through the sun's planes: a caster's
    clusters are the camera's, as a caster's level is.
  - **One draw per pipeline, its threadgroups the GPU's count** (`src/core/CLAUDE.md`), so the CPU's
    cost is the same however many clusters are drawn. The visible lists and the draws' arguments are
    dynamic buffers, a frame slot each; the CPU writes each draw's counts as 0, 1 and 1, and the cull
    counts the first up — no clear.
  - **A mesh shader, so a vertex the cluster's triangles share is placed once** (each cluster's own
    vertices, baked, `asset.MeshLayout.Cluster`). Not a vertex shader pulling a cluster's corners
    three a triangle with no index buffer, which places each vertex as often as triangles meet at it,
    some six times: on the examples' cove at 25 m, offscreen at 1280×720, that forward pass took 3.11
    ms and its shadow 0.91 where this takes 2.22 and 0.58 — the forward pass of 445 thousand triangles
    by clusters then cheaper than 1.85 million by levels, 2.54 ms. Not the cull writing each cluster's
    indices into an index buffer for one indexed draw, which a prototype measured faster still (1.81
    ms) but which costs 1.5 KB of indices a cluster drawn, every frame, in a buffer sized for every
    cluster the instances hold: about 120 MB a frame slot a pass for the cove's 78 thousand.
  - **Each address is read through the chain from the push constants**, never from a copy of a record
    holding it (`cluster.glsl`), as the lights are (below). A cluster pipeline's push constants put
    its visible list where a submesh's put its vertices and its instances after the frame, so the
    fragment stages read the draws and the frame alike (`mesh.glsl`'s `CLUSTERS`).
  - **A device without compute or mesh shaders draws such a submesh by its levels**
    (`Limits.compute`, `Limits.mesh_shaders`).
  - **What it costs** (`bench-render`'s spheres, M4 Pro, 1920×1080, four samples: 2 025 of the
    fixtures' sphere of 8 192 triangles): 8.1 ms on the GPU whole, 1.23 at its levels and 0.82 by its
    clusters — the forward pass 0.61 against 0.42, the shadow 0.44 against 0.13, the two culls 0.07
    between them — and `render` on the CPU 0.29 ms against 0.16, a submesh recorded without choosing a
    level. A mesh no larger than this gains little over its levels; one spanning near and far — a
    terrain, a building walked through — is drawn fine where it is near, which no one level can be.
- **What the level of detail drew is shown by coloring** (`Renderer3D.setColoring`, `Coloring`): each
  triangle or each cluster a flat color of its own, scrambled from its index, and a submesh drawn by its
  levels a color for its level — the forward pass's fragment stage returning it in place of its light,
  after a masked material's cut. **The stage making the triangles names them**: a cluster's mesh shader
  writes each triangle's index in the cluster as a value of the triangle's own (`perprimitiveEXT`),
  which a cluster pipeline's fragment stages read (`cluster.frag`, `cluster_mask.frag`); an indexed
  draw's corner gives only its own vertex, as a flat output, so a triangle drawn by its levels takes
  the color of the corner its flat values come from, and two sharing it share a color. Not `gl_PrimitiveID`, which in a fragment
  stage needs Vulkan's geometry shader feature, which MoltenVK lacks. The level a submesh is
  drawn at rides in its draw's record (`Material.more_textures`), written when the level is chosen.
  **Shaded by how squarely the triangle faces along the view**, not toward the eye, so a triangle is
  one color however a perspective view meets it, which its golden tests compare.
- **Light is physically based** (`shaders/shading.glsl`): glTF's metallic-roughness model — Lambert's
  diffuse for what is not reflected and not a metal's, GGX's microfacets with Smith's height-correlated
  masking and Schlick's Fresnel, f0 0.04 for a dielectric and the base color for a metal, roughness
  squared — so a material looks as the tool that made it showed it. The ambient lights the base color,
  darkened by occlusion and nothing else; emissive is added. Not image-based light, which waits for a
  scene to need its reflections (README).
  - **The units are the ones the maths takes**: a directional light's intensity is the light on a
    surface square to it, a point light's `intensity / d²` at `d`, windowed to nothing at its range —
    `(1 − (d²/r²)²)²` — so a range is a bound to cull by. A white surface square to a sun of π is drawn
    at 0.97: Lambert spreads what it reflects over half a sphere. Not photometric units (lux, candela)
    with an exposure to match, which a scene would set by a camera's numbers no game has.
  - **The `Light` component is one with a kind**, as the 2D one is: `directional` — along its
    entity's +z, the sun — or `point`, its range scaled by its entity's larger axis. **One directional
    light to a group** (`error.DirectionalLightRepeated`): the forward pass shades by one sun, which the
    shadow pass maps, and a second would be ignored without saying so.
  - **Lights reach the shader through the frame record**: the sun in it, the point lights in a buffer
    of their own it holds the address of.
  - **Point lights are culled to clusters** (`LightClusters.zig`): the view cut into 16 × 9 tiles by 24
    slices of depth — evenly in the logarithm of depth through a perspective view, so a cluster is
    about as deep as it is wide, evenly in depth through an orthographic one — reaching as far as the
    farthest light does; each cluster lists, by index, the lights whose spheres touch its box, and a
    fragment finds its cluster from its pixel and its depth and shades those alone. **From the view and
    projection matrices alone**, as levels of detail are chosen, so any camera clusters alike.
    **Built on the CPU each frame**: each light's candidate clusters are the tiles under its sphere's
    box between the slices its depth reaches, each tested exactly, then a counting sort by cluster —
    no compute, which the GPU interface has not got yet; the shader reads the same records whoever
    builds them. A cluster's box is the box round its slice of a pyramid, so it pokes out past its tile:
    a light may be listed where it reaches none of the cluster, never left out where it does.
  - **What it bought** (`bench-render`, M4 Pro, 1920×1080, four samples): the city's forward pass from
    1.4 ms at 64 point lights, 5.4 at 256 and 21 at 1024 — every light at every fragment — to 0.20,
    0.24 and 0.42 ms; `render` on the CPU from 0.46 to 1.09 ms at 1024, the lists' making.
  - **Not a depth prepass**: on an Apple GPU, which shades only the nearest of what covers a pixel
    once its tile is sorted, a prepass changed the city's forward pass not at all (5.39 ms against
    5.41 at 256 lights) and added its own pass and 0.16 ms of the CPU's recording. A GPU that shades as
    it rasterizes would gain from one; measure there before adding it.
  - **Every address is read through the push constants' chain, never through a copy of a record
    holding it**: a buffer address copied out of a buffer within a struct — the frame record copied
    into a local, its light list's address read from the copy — reads nothing under MoltenVK, though
    the copy's other members arrive. The shader's comment protects it; the point light's golden probe
    is what catches it.
  - **Each probe's value is derived by hand beside it**: at roughness 1 GGX's distribution is 1/π and
    the masking term 0.5 / (n·l + n·v), and a light of π cancels Lambert's 1/π, so a sun square on, at
    60°, on a metal of (1, 0.5, 0), a point light 2 away, a normal texture's normal from either side
    against a flat quad, and occlusion each have a number that a wrong term misses.
- **A mesh may lay a detail map over its surface** (`mesh/DetailMap.zig`, `Mesh.detail_map`): a color
  and a normal texture repeated across it, for a large mesh seen up close — a scanned ground whose one
  texture spans tens of meters, a centimeter or more a texel. **On the component, not the mesh asset**:
  glTF's material has no place for one, and naming registered textures from the scene needs no new
  machinery in the mesh format, the baker or the loader — each entity lists the textures with its
  mesh (`Mesh.listAssets`), and an editor's inspector edits it as it does the rest of the component.
  - **Projected along the mesh's own three axes** and blended by how squarely the surface faces each,
    the weights its facing to the fourth power so a slope takes mostly one: no seam where the mesh's
    texture coordinates are cut into islands, as a scan's are, and a size in the mesh's own units that
    turns and stretches with its entity. Not the mesh's coordinates, whose islands differ in scale and
    turn. The axes are the placement's normalized columns, so under a non-uniform stretch the tilt is
    approximate.
  - **A projection weighed less than a fiftieth is not read** (`detail_faint`): each weight less a
    fiftieth, then the three made whole again, so a surface within about 20° of an axis reads one
    projection's textures, not three — the reads are most of what the detail costs. Not a cut at a
    fiftieth, which would jump by it where a weight crosses. Its reads are then in a branch that some
    pixels of a quad skip, so the fine ones are filtered by the derivatives `findDetail` takes before
    it, never their own.
  - **The facing is the triangle's own**, from the derivatives of its position in the mesh's space,
    not its interpolated vertex normal: a scan's normals are smoothed — on the examples' coast lines
    they put a third to a half as much of the ground past 45° as its triangles do — and a steep face
    read as level takes the projection from above, stretched down it into streaks. The weights then
    change at a triangle's edge, which the projections' agreeing there keeps from showing.
  - **It adds only what is finer than the mesh's texels**: each texture is taken against itself at the
    mip level one of the mesh's texels spans, or a pixel where that is larger — the color as a ratio, a
    normal as its slope less that level's — so what the mesh's own textures already show is theirs, and
    the detail's pebbles never sit over the scan's own at another place. Not over its average alone,
    which would lay the detail's larger shapes over the mesh's. A mesh with no texture takes each
    against its average, the last level. The level comes from the screen-space derivatives of the
    mesh's position and its texture coordinates (`findDetail`), the base color's texture, else the
    normal texture's, as the measure.
  - **The property this is built to: a mesh whose texture is its detail's own mip level is drawn as the
    detail's whole texture would be**, at every distance — the color over its average restores what
    the level averaged away, and once a pixel spans more than a mesh texel the detail is its own level
    over itself and adds nothing. So there is no fade and no distance to author. Not a fade by how
    large the mesh's texels are on the screen: against a mesh textured with the detail's own level it
    blurs the middle distance the whole texture keeps sharp. What a detail map then looks like on a
    mesh of another material is the detail texture's choice: one of another material's stones, or with
    dark gaps the mesh has not got, shows them as a crackle at the middle distance, which no weighting
    removes without blurring a matched one. The examples' `detail` scene holds the property up on screen.
  - **A normal's tilt is its slope**, `xy / z`, less the coarse level's, added along its projection's
    axes to the surface's normal: on a flat face it is the tangent-space normal a mesh's own normal
    texture of the same texels gives, which its golden probes derive alike. Not its lean, `xy`, the
    common detail blend, which under-tilts a steep texel: against the whole texture it leaves the
    surface lighter and of less contrast.
  - **The textures need their mip levels**: with none, a texture is its own average everywhere and the
    detail adds nothing. Not refused, since a loaded texture does not say whether it has them.
- **The sun casts one shadow map** (`ShadowPass`, `Light.Shadow`): every caster
  (`Mesh.cast_shadows`) drawn depth-only from the sun — a masked one through a fragment stage that
  discards its holes — into a D32 map the forward pass samples. Not cascades: one map over the shadow
  distance, which is the knob between reach and sharpness (README).
  - **Fitted to a sphere around the camera's view out to the shadow distance** (`fitSphere`, on
    `Camera.frustumCorners`): a sphere is the same whichever way the camera turns, so turning does not
    resize the map's texels and set the edges swimming. **Snapped to whole texels** (`fitLightView`), so
    an edge keeps to its texels as the camera moves rather than shimmering across them. The view reaches
    back toward the sun by the shadow distance again, for casters outside the sphere whose shadows fall
    in it. Its unit tests: the sphere holds every corner and touches the farthest; the view moves by
    whole texels however little the sphere does.
  - **Filtered by hand** (`shading.glsl`'s `findSunLight`): nine texels around the point, each compared
    with its depth through a nearest sampler — no comparison sampler, which the global tables have no
    way to say — so an edge goes in thirds over a texel either side. Lit where there is no map, past the
    shadow distance from the camera, and outside the map.
  - **Against acne, a slope-scaled depth bias and a normal offset**: the casters' pipelines push
    steeper surfaces back, and the forward pass looks the point up 1.5 texels out along its surface's
    normal. The offset moves a shadow by as much where the sun is low, which the golden test's
    derivation counts.
  - **The golden probes are derived by hand** (`tests/rendering/renderer3d.zig`): in a shadow the ambient
    alone, beside it the ambient and the sun at 45°, on its edge strictly between, the occluder itself
    lit; a mesh casting none, and a ground past the shadow distance, lit. A texel lies along the ground
    1/cos of the sun's angle wider than square to it, which is the edge's width.
- **Bloom is the shared chain** (`render_parts/BloomPass`), its first level the scene thresholded — a
  3D scene's color is lit as drawn, so it has no first downsample of its own as the 2D renderer's
  does — added by the post pass before exposure and the tonemap, as the `Environment` says.
- **Samplers are the textures'** (`Samplers`): one per filter and wrap a texture asks for — a mesh's
  as its layout says, a detail map's by its texture's filter, repeating — made the first time and kept,
  each with as much anisotropy as the device allows.
- **The golden test builds its meshes in code** (`tests/rendering/renderer3d.zig`): layouts, buffers
  and pages written into an artifact root of its own and loaded by the real asset manager, so every
  texel is known; probes derived by hand pin orientation and texture coordinates, a back culled and a
  double-sided one drawn, a mirrored instance drawn mirrored, a mask's hole, the nearer of two quads in
  either order through a perspective camera, both output encodings, and the light (above), and what is
  drawn for one frame — the same bytes as kept, gone the next frame and after a frame that failed, a
  frame's sun lighting, shadowing and refused beside the group's.

## renderer2d/Lines.zig

- **`renderer.lines(style)` draws lines, polylines and arrows as solid quads** stretched and turned
  (`lineQuad`, tested against its ends and `atan2`), so they are sorted, culled and blended with the
  frame's sprites. Not a line list with a pipeline of its own: thinner on the GPU, and a second
  renderer to keep.
- **Widths are world units**, right for what an app shows at its own zoom; an editor's hairline
  outlines, which stay one pixel at any zoom, are its UI's, drawn from the same shapes.
- **A value holding the renderer and a width and depth, the color per call**, because a color per
  call is what the physics view's drawer asks for (`physics2d.DebugDrawer`), and `Lines` fills it one
  call for one: the world adapts one to the other (`World2D.drawDebug`), with neither system importing
  the other.
- **The renderer's, not a loose helper beside the systems** (root `CLAUDE.md`, Structure: drawing is
  the renderer's, and subsystems do not import sideways). Admitted by the helpers rule: without it an
  app draws its contact view by hand — a white atlas texel stretched into a bar, sprites re-tinted —
  and every app with physics would.

## Sliced sprites: `renderer2d/sprite/slice.zig`

- **Cutting an atlas sprite into a border and a stretched middle is the sprite's, not the UI's**:
  it is quads made from an atlas sprite, which is the renderer's work, and a sign or a platform in the
  world is drawn the same way as a panel on the screen layer (`engine.ui` draws its panels and buttons
  with it). Pure — the quads in, nothing kept — as `makeQuad` is.
- **Not a draw mode of the `Sprite` component yet**: nothing authored asks for one. When a scene does,
  the component gains the slice and `SpriteSet` keeps the quads, as it keeps a sprite's one.

## Text: `renderer2d/text/`

- **A font is an asset baked at build time** (`asset.FontLayout`, `src/tools/asset_baker/`); text is
  its glyphs drawn as **distance-field quads** through the sprite pass (`Quad.Coverage`, above), so a
  word is sharp at any size and zoom, sorted, culled and blended with the frame's sprites — no pass of
  its own.
- **`layout.zig` is pure**: a loaded font and a string in, each glyph's box out, in em from the text's
  origin — the first line's baseline at the alignment's anchor, y up — with no device and no
  allocation. An iterator (`Layout`), each line's width measured as it starts, which per-line
  alignment needs, so nothing is buffered. Kerning by the font's pairs; `\n` a line's height down,
  unkerned against the last; `left`/`center`/`right` per line; a codepoint the font lacks drawn as
  `?`, counted (`missing`) and measured as drawn, so a centered line with one stays centered; bytes
  that are not UTF-8 refused. Each rule has a test on a font made by hand (`layout.testing`).
- **`quads.zig` places glyphs in the world**: `makeQuad` a glyph's quad at a `Placement` — the
  transform's turn, scale and mirror applied to where the glyph is as well as to its quad, the em's
  `size` in world units, sampled linearly since the edge is found between texels; `draw` writes a
  string straight to a renderer, immediate and allocating nothing, returning the missing count;
  `buildQuads` makes a `Text` component's quads to keep, as a tilemap's are, logging a missing
  codepoint once rather than every frame; `measureBounds` is the rectangle a text covers, turned and
  scaled with it as a tilemap's grid `bounds` is — what an editor picks and outlines by, and whose box
  `scene2d.measureDrawnBounds` counts.
- **`Text` is the component**: a font, a `BoundedString(128)` — inline, as every authored string is;
  long text belongs in an asset — a `size` (the em's height in world units), a `color` and an
  `alignment`. Placed by the transform, its position the first baseline.
- **Zoomed out, text fades rather than breaking up**: drawn smaller than baked, each pixel is covered
  by its share inside the glyph (the sprite pass's distance bullet), from a page mipped five levels
  deep (`src/tools/asset_baker/CLAUDE.md`). Below a few pixels to the em it is a gray line, which is
  all a pixel can hold.
- **The golden test writes "egg-9" in Inter**, baked by the fixture pipeline: white exactly inside the
  hyphen's bar, the clear exactly beside and above, and the reference (`references/text.png`) for the
  curves.
- **Screen-space text is the same text on the screen layer** (`Placement.layer = .screen`, the
  renderer's section): placed in the output's pixels, so a HUD needs nothing of its own.
- **A shadow is the text written again first, behind it** (`Text.shadow`: an offset in ems in the
  text's own frame, so it keeps its look at any size and turn, and a color). Drawn by `text.draw`
  and `buildQuads`, so every caller has it; the shadow's whole run before the text's, since at one
  depth the renderer keeps the order quads were handed over. The golden test `"a text's shadow is
  written under it, on the screen layer"` probes the bar's center, which a shadow drawn over it would
  darken. Not an outline or a glow: those are the README's (Text).
- **Not built**: the README's Roadmap lists it, once (Text).

## Shapes: `renderer2d/shape/`

- **The `Shape` component is a plain shape in one color**: a `kind` — a rectangle of a size or a
  circle of a radius — filled, or outlined by a stroke inside its edge (`outline`). One component with
  a kind, as a light is: an entity draws one shape, and a new kind is a variant and an arm of
  `placeAt`'s switch. Placed by its entity's world placement, a rectangle stretched per axis, a
  circle and a stroke by the larger axis — a circle stays round, as a collider's and a light's do.
- **Solid quads through the sprite pass, no pass of its own**, so shapes sort, cull and blend with the
  frame's sprites. `quads.zig` is the drawing: `Placement` — a unit square placed, a `form`, a color,
  a stroke — is what a game hands `draw` for a shape with no entity behind it, and `makeQuads` the
  pure half that the unit tests drive.
  - **A circle is one quad cut to its ellipse** (the sprite pass's `.ellipse` coverage), its stroke the
    ellipse's hole; on an ellipse the stroke is exact only at the ends of its shorter axis.
  - **An outlined rectangle is four quads**, its sides, tiling the band inside its edge: top and bottom
    across the whole width, the sides between, so nothing is drawn twice — what a translucent outline
    needs, and what the golden test `"an outlined rectangle is a band inside its edge…"` checks at
    half alpha. Not a rectangle cut by a coverage like the ellipse's: its band is exact on four quads,
    and a second coverage would take another flag and two more words of the record.
  - **The stroke is inside the edge**, so an outlined and a filled shape of one size cover the same
    rectangle: what bounds, picking and framing read is the placement's transform either way.

## Light: `renderer2d/light/`

- **The `Environment` says how a scene is lit and how its light reaches the screen**: an ambient level
  (`null` is unlit), exposure, a tonemap (`none`, `reinhard`, `aces` — Narkowicz's fit) and bloom. One
  per scene, in its settings (`scene2d.Settings.environment`), so an editor shows a scene as its game
  does; a world sets it on its renderer group (`Renderer2D.setEnvironment`). **Not a component**: a second one on another
  entity would compete, and one of them would silently lose.
- **Off is exact.** Every default draws as an unlit renderer does — the post pass's exposure is a
  multiply by 1 and `none` returns its input — and a scene with no environment is unlit. The golden
  references of unlit scenes are the check that lighting costs nothing when off.
- **Exposure and the tonemap are the post pass's**, ahead of the encode. The curves are
  `shaders/color.glsl`'s, beside the sRGB one. The golden test's probes are computed from each curve —
  Reinhard, ACES, exposure 2, and the defaults.
- **Lights draw into a light image the scene is multiplied by** (`LightPass`): an fp16 image the
  scene's size, cleared to the ambient, each light a quad over its radius added on top —
  `(1 - d / radius) ^ falloff` times its color and intensity — and the post pass multiplies the scene
  by it before exposure. The image exists only once a frame is lit; an unlit frame drops its lights.
  - **A light image rather than lights evaluated per sprite**: each light touches the pixels it
    reaches, once, however many sprites are under it, with no light list per quad. Normal maps keep
    that shape (below): the sprite pass writes what the light needs to know of each pixel, and the
    light pass reads it.
  - **The `Light` component** is a light at its entity: a color and an intensity every kind has,
    and a `kind` union holding what one kind has of its own — `point`, its radius, falloff and height,
    the only kind so far. Placed by `placeAt`, a point light's radius and height scaled by the larger
    axis of the entity's scale. `Renderer2D.addLight` keeps one in a group, and `drawLight` records
    one for a frame, as quads are; lights are culled against the camera by the box they reach.
    - **A kind in the data, not in the name.** A bare light with `radius` and `falloff` beside the
      color leaves nothing in the scene file or the inspector saying it is a point light. One
      component with a kind is Unity's `Light.type`, and an entity casts one light anyway (one of each
      component). Not a component per kind — Godot's `PointLight2D` beside `DirectionalLight2D` —
      which would let an entity hold two kinds, and put the shared fields in each. A spot or an area
      light is a variant, and `placeAt`'s exhaustive switch is where it must be drawn.
  - The golden test's probes are derived by hand: a light's center and edge, beyond its radius the
    ambient alone, the clear lit too, and unlit the scene untouched.
- **An unlit quad keeps its color in a lit scene** (`Quad.unlit`, and `unlit` on `Sprite` and
  `Text`): a glow, a lamp, a sign. The sprite pass writes a second attachment into the scene, an r8
  **unlit mask** (`SceneImages.mask`), under the same alpha blend as the color — an unlit quad writes
  1, a lit one 0 — so the mask follows coverage: an unlit quad covers what is beneath it, a lit quad in
  front uncovers it. The post pass mixes `scene × light` toward `scene` by it (`lit.glsl`'s `lit`).
  - **A mask and not a second pass for unlit quads after the light**: drawn after, an unlit quad
    behind a translucent lit one would land on top of it, and its depth would be rejected under the
    transparent texels of anything nearer, since every texel writes depth.
  - **Two fragment shaders sharing one body** (`shaders/sprite.glsl`): `batch_lit.frag` writes the
    color, the mask and the normals, `batch.frag` the color alone for the screen layer, which has no
    mask — a shader writing an output with no attachment is not something to rely on. The pipeline is
    chosen by whether the target has a mask, cached per format set like the rest.
  - The flag is a bit of the texture word (the sprite pass's section has the layout).
  - **Debug lines are unlit** (`Lines`): a debug view is read, not seen at dusk.
  - The golden test, in a black ambient: a lit quad black, an unlit one exactly its tint, a lit quad
    in front of it black again.
- **A normal-mapped sprite is lit by how squarely each pixel faces the light.** A quad may carry a
  normal map (`Quad.normal_map`), which sprite resolution takes from its atlas's normal page
  (`Assets.Atlas.normal_page`, `src/assets/CLAUDE.md`), so every sprite and tile of the atlas has its
  normals with no per-sprite data.
  - **A normal buffer, written like the mask**: the scene's fourth image (`SceneImages.normals`,
    `.r8g8b8a8_unorm`), the lit sprite pipeline's third attachment under the color's alpha blend — `rg`
    the pixel's normal in the world, `b` a weight, 1 for a normal-mapped quad and 0 for one lit flat,
    `a` the coverage that drives the blend. The top surface wins and a translucent edge mixes, as for
    the mask; a flat quad in front covers a normal-mapped one with weight 0. Text, solid quads, lines
    and the background are flat.
  - **The light pass shades by it**: each light fragment fetches its pixel's normal and scales its
    falloff by `mix(1, max(N·L, 0), weight)`, `L` toward the light at its `height` above the plane
    (`Light.Point.height`, world units, scaled by the entity as the radius is). **Weight 0 is the light
    alone, exactly**, so a sprite with no normal map is lit as if normal maps did not exist. Not every
    sprite facing the viewer, `(0, 0, 1)`, which would shade every lit sprite by its light's height —
    a different look for everything that did not ask for one.
  - **Into the world with the quad**: the page's normals are in its own frame, x right and y up in
    the image; a `source_rotated` sprite's are turned back counterclockwise with its texcoords, then
    mapped by the quad's two axes, unit length, so a turned or flipped sprite is lit from the right
    side. A non-uniform stretch is not applied to the normals — a stretched bump keeps its slope.
  - **A word of its own in the record**: the texture word has no bit to spare, so `GpuQuad` carries
    `normal_index` (no map is `no_normal_map`, which a test reads from `quad_flags.glsl`).
  - The golden test `"a normal-mapped quad is lit by how squarely it faces each light, turned and
    flipped with it"`, in the dark with one light: facing the light and facing away, a flat quad
    beside it and one in front of it, the quad turned 180°, flipped, and rotated in its page — each
    value derived by hand from `N·L` through the buffer's eight bits.
- **Bloom is a dual-filter chain** (`render_parts/BloomPass`, every renderer's): the lit scene downsampled into up to six half-size
  fp16 levels — the first keeping only what is above the threshold, read through the same lit formula
  the post pass uses (`lit.glsl`'s `lit`, one statement for both) — then each level, enlarged and
  blurred, added into the one above it; the post pass adds the top level at the bloom's intensity,
  before exposure and the tonemap. The chain is made the first time a frame blooms and remade with the
  scene's size. A chain rather than one wide blur: each halving doubles a tap's reach for the same
  cost, where one blur that wide samples hundreds of texels a pixel. The golden test checks its order
  — a neighbor lifted well above the clear, the far corner less and close to it, nothing without
  bloom — since its exact shape is the filter's.

## Helpers an app would otherwise write: `AssetSet`, `SpriteRef`, `background`, `PanZoom2D`, `Follow2D`

The examples are the check on these: their game is meant to be engine calls plus game logic, and
each of these is code that would otherwise be plumbing there (the examples' `CLAUDE.md`, in their
own repository). The rule that admits one: **it is the same code in every app, and
getting it wrong fails silently.** The rule that keeps one out: it decides something only the app
can — which is why the engine gives an entity no meaning. The common authored → live loop is the
engine's, opt-in (`engine.World2D`): what an entity draws and how it collides is the
same in every app, and an app writing it by hand missed a light or a body on an entity without a
sprite. What an entity *means* — roles, rules, input — stays the app's, in its own entities.

- **There is no window helper.** An app declares its canvases and its host makes each a window and
  a surface (`src/application/CLAUDE.md`); the renderer is handed its output each frame and sizes
  itself from it. What is left of "a window and the renderer that draws into it" is two values the
  app already holds.
- **`assets/AssetSet.zig` is asset *ownership*, for every kind, and nothing else.** `Assets` counts
  loads, so every load needs exactly one unload, and an extra one frees an asset another owner is
  using (`src/core/CLAUDE.md`). The set holds one reference per asset however often it is loaded
  through it, and `deinit` gives back exactly those. Each of its loads is start plus `wait`, so it
  blocks; a reference is recorded only once the load succeeded, and given back at once when the
  wait reports a failure — but never when `load*` itself refused, which took none: unloading then
  would release *another owner's* reference, the editor's while it hosts a game, and free an asset
  still in use. **Its getters (`texture`, `atlas`, `font`, `tilemap`, `sound`, …) answer for what the set holds, never
  for what is loaded**: what a hosted game loaded vanishes when the game stops, so "is it loaded?"
  says nothing about whether this owner may rely on it. Each rule has a headless test against a real
  manager (`tests/assets/asset_set.zig`, which crosses from the engine into the runtime).
  - **One set, not one per kind**: the rules are the count's, and the count knows no kinds, so a set
    per kind — atlases, tilemaps, background textures — is the same list written several times.
  - **`start` takes a reference without waiting**, for loading while the app runs (`SceneLoad`), and
    `status` says where the set's loads are together. A started reference is recorded at once — its
    failure is `status`'s to report, given back in `deinit` — and a blocking `load*` of it later waits
    for it, once: each entry remembers whether it was waited for, so a getter asked every frame never
    asks the device.
  - **Ownership only.** Turning a sprite's name into a quad is `renderer2d/sprite/sprites.zig`'s
    (`engine.renderer2d.sprite`), built on a set; a set that resolved sprites would import the
    renderer and do two jobs.
- **How art is drawn is the asset's: `pixels_per_unit` and `filter` in atlas and texture metadata**
  (defaults 100, Unity's import default, and `linear`; the platformer example's art says 16 and
  `nearest`). Not a world-per-pixel number every caller passes, which would make one property of the
  art a contract between programs — a game declaring it and an editor copying it to draw the scene as
  the game does. On the asset, a sprite (`makeQuad`), a tile (`buildQuads`) and a background tile
  (`background.makeLayer`, by `Texture.worldSize`) are sized the same in every program with nothing
  to restate, and sampled the same (the sprite pass's filter bullet).
- **`engine.renderer2d.sprite` turns a sprite's source into something drawable.** `lookup(set, ref)`
  loads an atlas through the set, finds the name and logs an unknown one (the error alone cannot say
  which); `resolve(set, source, placement)` is, for an atlas sprite, `lookup` plus `makeQuad`: size
  from the **untrimmed** bounds → `Atlas.Sprite.transform`; for a texture, its load plus
  `makeTextureQuad`: the whole image, sized by `Texture.worldSize` and sampled by its `filter`, as a
  backdrop's tile is. `lookup` alone is for what needs a sprite's rects without a quad — swapping a
  player's pose by source rect, without resolving whole quads to read `.source` off them.
  - **`resolve` returns a `Renderer2D.Quad`, not a drawable sprite type of its own.** A drawable
    sprite *is* a quad — the same fields — and a second struct with identical fields would be a
    mirror to keep in step. (`engine.renderer2d.sprite.Sprite` is the *authored* component, which
    names a sprite rather than drawing one.)
  - `makeQuad` and `makeTextureQuad` are the pure parts and are what the unit tests drive, with a
    hand-built `Atlas.Sprite` or `Assets.Texture`;
    `lookup` and `resolve` need a loaded atlas and so a device; an unknown name is bad input, logged
    at `.warn` and refused as `error.AtlasSpriteUnknown`.
- **`engine.renderer2d.background` turns a texture asset into a background layer**, as `sprite` does
  a named sprite into a quad: `resolve(set, texture, placement)` loads the texture through the set
  and is `makeLayer`, which takes the tile's size (`Texture.worldSize`) and its filter from the
  texture and the rest from a `Placement` — parallax, offset, `repeat_y`, tint. Admitted by the rule
  above: every game with a background copies a handle, a size and a filter out of the resident
  texture into each layer, and a tile sized by pixels or filtered by the layer's default draws a
  wrong background with no error.
  - **`Placement` is what the app decides, not a second layer type**: it holds none of what the
    texture decides, so a layer cannot be written with a size or filter its art disagrees with, and
    `resolve` returns `Renderer2D.BackgroundLayer` itself, as `sprite.resolve` returns a quad.
  - **A file beside the component directories, not one of them**: a background layer is a renderer value, not a
    component an entity holds, and the helper is one file. `makeLayer` is what the unit test drives,
    with a hand-built `Assets.Texture`; `resolve` composes it with the set's load.
- **`renderer2d/sprite/Sprite.zig` is the standard sprite component**: a source and a tint, its
  `placeAt(world)` the `Placement` that `sprite.resolve` takes.
  - **Its source is a union, `Sprite.Source`: an atlas sprite (`SpriteRef`) or a whole texture.** A
    plain image is a sprite of its own, as a texture is to Godot's `Sprite2D`, not an "atlas of one"
    that an app would have to register it as for the engine's sake. Not a texture field beside the
    reference, which would leave one of the two meaningless on every sprite. A texture sprite is one
    frame, untrimmed, with no normal map: an animator plays an atlas's frame tags, so `World2D` logs an
    animated one and leaves it standing, and `setFrame` leaves it as it is. A file whose sprite names a
    `ref` is refused at `components.sprite.source` (`MissingField`), never read as another sprite. **Tints are `math.Color` throughout**
  — quads, background layers, placements — not `Vec4f`, so a reflected editor knows a color by its
  type rather than guessing from a field called `tint` or `color`.
- **What animates a sprite is the animation system** (`animation/`, its section); `resolveFrame`
  draws one frame of an atlas, each its own size and trim, which is what the system's result — a
  frame — is drawn with.
- **`renderer2d/sprite/SpriteRef.zig` names a sprite in authored data**: atlas handle plus
  `BoundedString(32)` name, which serializes by reflection as a nested object with no code of its
  own. Named, not indexed, for the reason in the examples' `CLAUDE.md`.
- **`scene2d.load` is the one call from a scene handle to a `Scene2D`**: load, parse, the scene's rules
  (every entity tagged and placed, parents that name entities of the scene, the screen layer's),
  prefab instances resolved, every file unloaded on every path (`scene/`, below). What earns it its
  coupling of `engine.scene2d` to the asset service is turning a failure into a log line naming the
  field and the entity (`Diagnostics.format`) or the prefab, which every app would otherwise write.
  The pieces under it — the bytes parsed (`Scene2D.parse`), the instances resolved
  (`resolveInstances`) — stay public for a tool reading a scene file of its own.
- **`scene2d.SceneLoad` loads a scene without blocking**: started, then `poll`ed each update, it moves
  through what each step reveals — the scene's file; the prefabs its instances name, then those each
  nests once it is read; the scene made whole by the same `resolveFile` `scene2d.load` ends with; then
  everything its entities name (`findAssets`), and the atlases its drawn maps name once each map is
  read — starting each through an `AssetSet` as soon as it is known, so loads of one step run
  together. Once it answers, `World2D.init` on its scene waits for nothing: loads are counted, so the
  world's own loads are references to what is ready. `World2D.load` stays the blocking path.
  - **Polled, not a callback**: a callback would run from inside the runtime's loop at a point the
    app does not control, the reason `Assets.revision` is a number (`src/core/CLAUDE.md`); a load the
    app holds is asked when the app decides, and is the app's to drop.
  - **What a scene needs is listed by the component that names it** — `listAssets` on `Sprite`,
    `Text`, `Tilemap`, `TilemapCollider`, `Animation`, `audio.Source` and the scene's `Settings` (its backdrops), and
    `renderer2d.tilemap.listMapAssets` for what a read map names — beside the code that loads it,
    rather than a second copy of what each component loads kept in the loader. `findAssets` walks
    them, and a compile-time check makes every component of `scene2d.Components` either list its
    assets or be named in `names_none` (`scene2d/dependencies.zig`), so a component added later cannot
    be forgotten. `tests/world/world2d.zig` checks the lists against what `World2D.init` loads: no entry
    of the manager is added by a world made from a ready load.
  - **A scene's sounds are loaded with it only for a world that plays them**: `SceneLoad.start` takes
    the `?core.Audio` its world will be given, and with none starts no sound — as a world given none
    loads none — so a scene authored with sources loads silent for an app declaring no audio, never
    refused for want of it (`error.AssetNeedsAudio`).
  - **Not listed by the build into the manifest**: the build cannot import the engine, so it would
    hold a second copy of what each component loads, and the editor serves scenes from their sources,
    which no manifest lists. The steps that run one after another are small JSON reads.
- **`scene2d.measureDrawnBounds(scene, *const Hierarchy, *AssetSet)` is the box around what a scene
  draws** — each sprite's quad as the renderer draws it, each tilemap's whole grid, each text's
  glyphs, each shape's rectangle, each where its hierarchy places it — for a camera that frames a level or keeps to it. Built
  by hand, it is a guess (a sprite as a unit square around its position); asking each system how its
  own is drawn makes it exact. What cannot be resolved draws nothing and is left out. Tested against
  the real manager headless (`tests/assets/asset_set.zig`).
- **`math.Color.fromSrgb8(r, g, b, a)` names a color as a picker shows it**, converted at compile
  time, so no app works out linear values by hand.
- **There is no engine type for drawing an authored scene without its game.** That interprets the
  scene a second time, imitating the game, and its picking, outlining and caching are editor choices,
  so it is the editor's (`editor/src/scene_view2d/SceneDrawing2D.zig`), as is drawing an animated sprite
  at a time with no live state (`SceneDrawing2D.resolveSprite`). The pieces any host shares are here,
  per component — `sprite` resolution, `tilemap.buildQuads`, `physics2d.tilemap.describeBodies`,
  `math.Grid`, `BodyDesc.placeAt`, `Transform2D.contains`.
- **`camera/Follow2D.zig` follows a point, with a dead zone, smoothing and level bounds.** Every
  side-on game writes it and gets the same two things wrong: smoothing by `rate·dt` (frame-rate
  dependent, and overshooting once it passes 1) instead of `1 − exp(−rate·dt)`, and bounds that
  ignore the view's own extent. `"smoothing is the same at 60 and 120 Hz"` and `"bounds keep the
  view inside the level, and center a view wider than it"` pin each.
- **`camera/Fly3D.zig` flies a camera over a 3D world**: keys move it in its own frame, the cursor turns
  it while a button is held. Admitted by the helpers rule: every 3D app writes it and gets the same
  things wrong — a roll creeping in from composing turns, and a pitch past straight up flipping yaw.
  So each frame it reads yaw and pitch back from where the camera looks and sets the camera from those
  alone, pitch held short of a quarter turn. `"no roll builds up…"` pins it.
- **`camera/Orbit3D.zig` turns a camera round a point it looks at**, slides both across the view, and
  dollies along it — a model viewer's, a strategy game's, an editor's. Admitted by the same rule as
  `Fly3D`, with its traps: kept level the same way, a dolly a power of the notch count that never
  passes the pivot, and **the pivot moved onto the camera's view at its depth each frame**, so a camera
  something else turned orbits what is ahead of it rather than snapping back to face the old pivot.
  It keeps the pivot, so `apply` takes it by pointer; the distance is read back from the camera.
- **`camera/PanZoom2D.zig` is a controller beside the camera, not a mode of it.** A camera is a view;
  how it moves is a gameplay decision — a platformer follows the player, a strategy game pans at the
  screen edge — and this is the one a debug view, a map or an editor viewport wants. `update` reads
  `Input` and `apply` does the maths on an `Intent`, so the maths is tested without faking `Input`.
  It clamps every frame, not only after a zoom, so a range set while out of range takes hold at once.
  - **Zoom is a power of the notch count, not `1 + scroll·speed`**: scroll is summed over a frame,
    and the linear factor reaches zero at four notches out and goes negative past it.
  - **`Intent.pivot` zooms about a point** — what is under the cursor stays under it, as in every
    editor and map. The correction is applied *after* the clamp, so it follows the zoom that happened,
    not the one asked for; the test holds the zoom at the range's top. **`drag`** moves the camera so
    the world point under one pixel ends under another — the view follows the mouse — through
    `pixelToWorld`, so a turned or scaled camera drags right too.

## The renderer's drawables: `SpriteSet`, `TextSet`, `ShapeSet`, `LightSet`, `TilemapSet`

- **The renderer owns what it draws.** A drawable — a sprite, a text, a shape, a light, a tilemap — is
  added to it (`Renderer2D.addSprite`, …) and reached by a handle (`Renderer2D.SpriteHandle`, …, or
  any of them as a `Drawable`), and each kind is kept by a part of the renderer in its component's
  directory. Not stores above it that an app or a world holds and hands over each frame: a system
  owns its hot data and decides its layout, and what a frame needs of a drawable is the renderer's
  question alone.
  - **Kept ready to draw, resolved when it changes, never per frame.** A sprite keeps its frame's
    quad in its own frame — texture, rectangle, size, trim, flags — found in its atlas when it is
    added or shows another frame (`setFrame`), or a texture sprite the whole texture's, made once, and composed with its placement when it moves — its tint
    set on both quads in place (`setTint`, a hit's flash), nothing re-resolved; a text
    its glyphs laid out in its own frame, again when its string changes (`setString`), with the font
    it keeps — so a string is set with no assets; a shape its quads; a map its tiles in the map's
    own frame; a light the point light it casts. `render` copies them into the passes: no atlas
    lookup, no layout, no matrix built in a frame where nothing moved.
  - **Placed by a matrix** (`math.Mat4f`, what the entity's transform makes), so the renderer never
    knows whether its entity was 2D or 3D, and keeps whatever form of it it draws by — an `Affine`
    per quad. A shape and a light read their placement's turn and scale back
    (`Transform2D.fromMat4`), since a circle stays round and a light's reach is round however its
    entity is scaled; the rest compose with the matrix.
  - **Its layout is private.** The parts' entries are not public, and what an app can ask of a
    drawable is where it is (`transform`); the rest is calls on a handle.
  - **Groups**: a group (`createGroup`) is one world's drawables and how they look — its environment,
    clear color and backdrops — and `render` draws one group, its visible drawables
    (`setVisible`), culled to the camera. So a renderer can hold several worlds' drawables at once,
    and one world drawn never draws another's. `destroyGroup` takes everything in it. Rendering
    several groups into one frame waits for a need (the README's Roadmap).
  - **The immediate path stays beside it** — `draw`, `drawScreen`, `lines`, `drawLight`,
    `drawBackground` — for what exists for one frame: a debug view, an editor's view of an authored
    scene, an app's own quads.
  - **`*Set`, not the plural**: `sprites.zig` and the other namespace files are plural because the
    singular is the component's file, and `Sprites.zig` beside `sprites.zig` is one file on a
    case-insensitive disk. `AssetSet` is the precedent.
  - **Sprites, texts and shapes may be on the screen layer** (`screen.Space`), kept in points and
    placed on the output at each `render` (`screen.computeAffine`, what `screen.place` does as a
    matrix); lights and tiles are the world's.
  - **Draw order is slot order**: the order drawables were added, one added after a removal perhaps
    in the removed one's slot — the order equal depths tie by. `render` hands over tiles, shapes,
    texts, then sprites.
- **Animators and tilemap colliders are systems of their own**, beside the renderer and physics:
  `animation.AnimatorSet` keeps state machines and reports frame changes for the world to carry
  (`animation/`); `physics2d.tilemap.TilemapColliderSet` keeps a map's merged solid cells as static bodies in a
  `Simulation`, kept together under one handle so they go together — the bodies are the simulation's,
  and the set is handed the simulation on each call.

## ui/

- **`Ui` is a game's own UI: immediate-mode, on the screen layer, in the game's font and art.** Dear
  ImGui (`src/imgui/`) is right for tools and debug overlays and wrong for a game's look, so a game
  gets widgets of its own: each step it says what is on screen, and a button's call answers whether it
  was clicked. Not a retained widget tree: a tree is a second copy of the game's state to keep in step
  with it, and a HUD changes every step anyway.
- **Above `renderer2d/`, as the worlds are.** It measures text with `text/layout.zig`, makes glyph
  quads with `text/quads.zig`'s `makeQuad` and slices its panels with `sprite/slice.zig`; the renderer
  knows nothing of it.
- **It records quads and hands them over in `draw`, rather than holding the renderer.** What a step
  draws is plain data, so every rule — layout, a click, what input it takes — is tested headless on
  the text layout's hand-made font (`Ui.zig`'s tests), and `draw`'s error is the renderer's out of
  memory, carried. Widgets that run out of memory go without for the step, as the root `CLAUDE.md`
  allows a widget.
- **Points, y down, for the layout; the screen layer's terms for a window.** Boxes are laid out from
  the canvas's top-left, as the pointer is counted; a window's anchor and offset are the screen layer's
  (`screen.Anchor`, y up), so a HUD entity and a window keep to a corner alike. A point is a pixel over
  the content scale, as the screen layer's are, and pixels are made once, when a quad is written.
- **The pointer is found in the canvas's pixels, then put in points by the content scale** (`begin`,
  `Canvas.pixelAt`) — not the cursor's coordinates taken for points: those are points on macOS and
  pixels on Windows and X11, whose content scale of 1.25 or 1.5 is not their ratio to pixels
  (`src/core/CLAUDE.md`). Hence `begin` takes the canvas, which knows both.
- **The UI takes input first, by handing the game an `Input` with what it took held back**
  (`input()`): the presses and the wheel while the pointer is over a window or a press on the UI is
  held, and each button pressed on the UI — down, pressed and released — until it comes up. It follows
  `InputState.forwards`'s rule — only what starts something is held back; the cursor and releases of
  presses the game saw always pass — so a press that began in the game stays the game's when it is
  dragged over a window. Not a "taken" flag the game checks beside its input: whatever reads the
  filtered `Input` — `Input.Actions` among it — is right without knowing a UI exists.
- **Laid out in Clay's model, written here** (`Layout.zig`): each step a tree of boxes, each sized to
  fit, to grow, to a fixed size or to a share, with padding, a gap, a direction and an alignment;
  solved at `end`, x before y, so text is wrapped to its width before heights are worked out; a
  floating box out of the flow, kept to its parent, the canvas or a point, and drawn over what is
  beneath by its z. Every widget is a box, a window a floating one, and `open`/`close` a box of the
  game's own; what is opened outside any window is laid out down the canvas's own box. Not Clay itself,
  a C library: it would be the first C in the engine, shipped in every game, for an algorithm of a few
  hundred lines that here speaks the engine's own text layout and anchors. Its geometry is the layout's
  and what each box draws and takes is `Ui`'s, a declaration beside each box (`Decl`).
  - **A range's `min` yields to a parent too small; its `max` never does**: a bar's least width,
    `Style.bar_width`, is what it takes in a window fitting what it holds, and it fills a narrower
    window of a width rather than overflowing it. What a box holds at least — a text's longest word —
    never yields.
  - **A box may clip what it holds** (`Box.clip`): along an axis it clips, what it holds runs past its
    edge and is never shrunk to fit — a scroll area's lines keep their height — while the box itself
    may shrink to its padding, so it takes what its parent leaves; what it holds is moved back by the
    clip's offset, and each box records the rectangle its drawing is cut to (`Node.clip`) and what it
    holds (`Node.content`). A floating box attached to its parent is cut with it, one attached to the
    canvas or a point by nothing.
  - **Room is shared the smallest first, and taken the largest first** — boxes that grow even out
    before any grows past another, boxes that lack room shrink evenly from the top — as Clay does: what
    is left is never split in proportion to a box's size, which would leave a small box small.
- **A widget answers by where it was the step before**: its call answers whether it was clicked before
  the step's layout is solved, so the pointer is tested against the rectangle its id had in the last
  step (`boxes`), and a widget answers nothing on the step it appears. Not a window measured a step
  before it is drawn, nor drawing into a buffer and moving it once its size is known: with the place
  remembered for every box, a window is drawn on the step it appears, anchored by its true size.
- **What takes the pointer is a box drawn with a background** — a window's panel, a button, a slot, a
  bar, a box the game opens with one — under a root that takes it; the topmost of those under the
  pointer in the last step decides the root a widget must answer to (`hovered_root`), so a window drawn
  over another takes the pointer from it, and the empty canvas between windows takes none.
- **Any box the game opens may be interactive** (`Element.interact`): a button's or a slot's
  interaction — hovered, pressed, clicked, by where it was the step before — on a box of the game's
  design, in its shape, moving by its state as a slot does (`Element.motion`, eased by the same
  `moveWidget`). A level-up card is then a box holding what the game draws in it, not a widget of
  its own.
  - **An interactive box takes the pointer whether it draws a background or not** (`Decl.interactive`):
    a card may be all art its children draw, and what answers is the shape the game named, so it must
    decide the root a widget answers to as a background does — without it, the canvas beneath has no
    taker, nothing is hovered and a press on the card is the game's. Not a background demanded of it,
    which would draw a quad of nothing to say what the game already said.
  - **Its state is read after `close`** (`lastState`), computed when `open` opened it: a question about
    the element declared last, as `isHovered`, a tooltip, `animate` and `lastBounds` are. Not `open`
    returning it: Zig refuses an unused result, so every box opened — interactive or not — would be
    written `_ = ui.open(…)`.
- **A scroll area is a box that clips along y, its offset kept by id** (`scrollArea`): the wheel over
  it, found in the last step's places as a widget is — the innermost under the pointer that has more to
  show — moves its offset, clamped to what it held when it is next declared; an area not declared for a
  step is forgotten. What is cut off is neither drawn — a box wholly outside its clip writes no quads,
  so a long list costs what shows — nor pointed at: a box's remembered place is cut to its clip. Its
  quads carry the clip to the renderer (`Quad.clip`, the sprite pass's section). Its bar is a floating
  box sized from the last step, taking no input. A scroll area with no background takes the wheel over
  it but no press.
- **A label is a floating box at a point of the world** (`label`, `endLabel`): the camera puts the point
  in the canvas's pixels (`Camera.worldToPixel`), and the label is kept there by its anchor. It takes
  no input — its root is none — so the pointer passes through it to the game and a button in it is
  never clicked. Not a window anchored to the canvas, which would take the pointer from the game over
  every name and health bar.
- **A tooltip is a floating box declared where its widget is** (`beginTooltip`), attached to the
  pointer at the top z and kept on the canvas, its root none so nothing in it takes the pointer. Not
  a box written at `end` as the text-only one could be: what it holds is declared by the game's calls
  in the middle of the step, so it is opened there, and left out of its parent's place count, so a box
  after it is known by the same id whether it shows or not. It is known by its widget's id, which a
  popup holding a scroll area or a named box needs to keep their state while it shows.
- **A tooltip's delay is counted in the steps `begin` is handed** (`time_step`, `Style.tooltip_delay`),
  from the step the pointer first rests on its widget. Not a clock the UI reads: the step is the
  game's own time, so a host holding its game still holds its tooltips still with it, and a test
  steps it exactly.
- **What of a box the pointer meets is its shape** (`Style.Shape`: the box, a hexagon or an ellipse,
  fitted to it; `Decl.shape`, remembered with the box): a hexagonal slot answers inside its hexagon,
  so neighbors in a honeycomb, whose boxes overlap, never both answer, and a box's corners outside it
  pass to what is beneath — to the game on the canvas. Without art the shape is drawn as the shape
  that answers: an ellipse as one quad cut to it by the renderer (`Quad.Coverage.ellipse`), a hexagon
  as three rectangles across its pairs of opposite edges — the largest regular hexagon its box holds,
  which is the one that answers only in a box √3/2 as tall as it is wide, since a rectangle turned
  cannot be sheared to fit another and the renderer has no coverage left for a hexagon (its texture
  word's flag bits are spent); art draws any proportion exactly.
- **What a press is for is the topmost box that takes the pointer** (`hovered_taker`, found as
  `hovered_root` is): a widget answers only when it is that box, so a button inside an interactive
  box is pressed and the box is not — a card's reroll button, not the card. Not every box under the
  pointer answering, which would have the outer box take the press first and the button never see it.
- **A honeycomb is a grid of cell boxes with negative gaps** (`hexGrid`): each cell half a step
  taller than a slot, holding it at its top in even columns and its bottom in odd ones, its row and
  the rows overlapping by negative gaps (`Layout.Box.gap`) so each slot is the spacing from the six
  around it. Not floating cells placed by hand: the layout would then not size the window to them.
- **Motion is one thing: an element drawn in a `Pose`, eased toward a target** — moved, scaled and
  turned about its center and faded, by a spring (`Spring`, which carries its speed into a target that
  changes on the way) or a timed curve (`Easing`, started again from where it is when its target
  changes) — over the steps `begin` is handed, its `Animation` kept by its id while it is declared,
  forgotten as a scroll area is. Every case is a target and an easing: a widget's state's pose
  (`Style.Motion`: a slot's or a button's pop under the pointer, plain style data), the game's
  (`animate`, on top of the state's), a window or a box shown or hidden (`transition`), a follower
  easing from where it started to its point. Not a mode per case — a slot's lift, a window's slide —
  each a second copy of easing a value over time with its own fields to keep in step.
- **A pose is drawing only**: an element's quads, and its descendants', are posed about its center
  after layout (`Effect`) and drawn last in their root, so a popped slot is over its neighbors. Not its
  box moved in the layout, which would push the row about; and the pointer meets it where it rests,
  so a slot risen off the pointer does not drop back and rise again at its bottom edge. **Effects
  reach by subtree** (`start..end`), not by walking a root, because a floating box inside an element is
  a root of its own — a slot's count, a window's floating children — and they compose, the innermost
  first. **Nothing is kept for what never moves**: a still `Style.Motion`, an element always shown.
- **A hidden window or box is declared into no box once it is out** (`WindowOptions.shown`,
  `Element.shown`): opened with no layout node, as a box gone without for want of memory is, so the
  game declares what it holds the same whether it shows or not, and nothing of it is laid out, drawn
  or pointed at. While it goes it takes no input — its root is none. A window's out pose is toward its
  anchor's edge by its size, kept from when it was last laid out, so it stays out and comes back from
  where it went; a box's is the game's (`Element.out`). First declared, it is where it is asked to be:
  appearing is not an event the game asked to animate.
- **A follower is a floating box at a point** (`follower`: the pointer or any point), below a tooltip's
  z and taking no input, starting where another element was (`FollowerOptions.from`, from `lastBounds`)
  and easing to rest at its point — drawn there exactly once it has, so a building is put down where the
  pointer is, not where it was a moment before.
- **Ids are a label hashed with its window's title**; `##` hides the rest of a label, as Dear ImGui's
  do, slots are known by index, and a box with no name by its place in its parent. Two widgets of one
  label in one window share their state.

## animation/

**Animation is a system of its own**: an entity's atlas sprite animated by an animator — an asset of its
own (`Animator`: states, parameters, transitions), named by the entity's `Animation` component and
shared by every entity of a kind — run as a `StateMachine` per sprite and kept by an `AnimatorSet`.
Its one result is which frame a sprite shows; whoever owns both — `engine.World2D` — hands it to the
renderer (`setFrame`). It names no renderer: a sprite's handle is a `utils.SlotHandle(.sprite)` it
carries and never looks inside.

- **The animator is an asset, not a component's inline data.** Every enemy of a kind animates alike,
  so one file serves them all, editing it changes them all, and its parameters' ids are generated
  once per animator, not per entity. Its file is the engine's format, as a scene's is: `asset`
  holds the envelope and what the build reads — the parameters' names and kinds
  (`asset.animator.readParameters`) — and `engine.scene2d` reads and writes the rest by reflection
  (`loadAnimator`, `parseAnimator`, `saveAnimator`), the authored side's, which this system sits
  below.
- **The app sets parameters by typed ids the build generates** — `asset.BoolParameter`,
  `FloatParameter`, `Trigger`, each its animator and an index (`asset_names.<animator>_parameters`) —
  through `AnimatorSet.setBool`, `setFloat` and `fire`. Typed, so a float is never set on a bool, as an
  asset handle's kind keeps a texture from being taken for an atlas; carrying the animator, so one
  animator's id set on another's machine is refused (`error.ParameterOfAnotherAnimator`). Not names at run
  time, which would be strings compared each set and a typo found only when it ran; not a struct of
  the app's (`anytype`), whose signature says nothing.
- **A trigger is a one-shot**: set by `fire`, spent by the transition that reads it (`fired`) — a
  jump pressed once, an attack — where a bool would stay set until the app unset it.
- **Directions live inside a state** (`Animator.State.directions`): a directional state lists a frame
  tag per direction, each at an angle in degrees counterclockwise from the right and optionally
  `mirrored` — south-west drawn as south-east turned over, so the atlas holds one of the two. The
  animator's `facing`, a float parameter the app sets to an angle, picks the direction nearest it
  the short way round, every `advance`; a turn while a state plays keeps its clock, so a walk turning
  carries on in step rather than starting over. Unity's directional blend tree and Godot's
  BlendSpace2D, without the blend. So states and transitions count actions — idle, walk, attack —
  never actions times directions, which is what keeps the limits small (`max_states` 32,
  `max_transitions` 64, `max_directions` 8). A state with no directions plays its name's tag, as
  every state did before them; a file from then reads unchanged.
- **Mirroring is the renderer's, in the sprite's own frame**: a frame change carries `mirrored`
  (`AnimatorSet.FrameChange`, `Renderer2D.setFrame`), and the sprite set resolves the frame with its
  x scale turned over before the entity's placement — trim offset and all — so the entity's own
  transform stays the app's.
- **A running machine holds only what its animator uses**: the authored animator is fixed-size plain
  data for the editor's reflection, but `StateMachine` allocates its states, directions, transitions
  and values to its animator's counts, so an animated sprite's cost does not grow with the limits.
- **Transitions in order, first match wins, a transition to the state it is in never taken**; from
  a state or from any (`from = null`); conditions all holding, on bool (`set`, `unset`), float
  (`above`, `below`) or trigger (`fired`) parameters; `after_finish` for a once-only animation's end.
  Unity's and Godot's shape, without blends: a sprite shows one frame. Names are resolved once at
  `StateMachine.init`; a transition naming what is not there is logged and left out, so a typo does
  not stop a level, and a first state the atlas lacks leaves the sprite standing.
- **A state's clip is resolved once** (`Clip`): the atlas tag's steps — each frame and how long it
  shows — and its repeats, worked out when the machine is made, so an update reads nothing outside
  the system. **Which frame shows when is the atlas's rule** (`Assets.Atlas.Animation`,
  `src/core/CLAUDE.md`): the clip's steps are resolved from it and timed by its `findStep`, written once
  for both, so a clip shows the same frame at the same time to the last bit, which its test checks
  across every direction and repeat.
- **An editor previews without a machine**: `Animator.findStartFrame` is the frame its first state
  shows at a time, from the atlas, as nothing has been set.
- Tested on hand-made layouts: first match, any state, `after_finish`, kinds refused, a trigger spent
  once, a foreign id refused, a frame reported only when it changes (or turns over), a clip matching
  its atlas animation, a directional state facing the nearest direction and keeping its place as it
  turns, a direction the atlas lacks skipped, a machine freeing what it had at every allocation
  failure, and the file round-tripped — directional states and an older file included — with the
  build reading its parameters from the same bytes.

## rig2d/

**A rig is a system of its own: a 2D skeleton of bones with parts — atlas sprites or shapes — on them,
animated by clips** (`asset.Rig`, `asset.RigClip`, `src/assets/CLAUDE.md`). Cutout animation: Spine's,
DragonBones', Godot's Skeleton2D. `Skeleton` resolves a rig file into bones, slots and parts by index;
`Clip` resolves a clip against it; `Pose` is the bones and slots at a moment; `RigSet` runs rigs behind
handles. Its results — where each bone is, what each slot draws, the events playback passed — are handed
on by whoever owns a renderer, the world; the system names no renderer, and the renderer's figure of
parts (`Renderer2D.addRig`, `renderer2d/rig/PartSet.zig`) names no rig.

- **Bones are placed in the rig's own space, then the rig as a whole.** A bone's matrix is its
  parent's and its own, by what it inherits (`asset.Rig.Inherit`), computed in bone order, which the
  file's parents-first rule makes one pass; the rig's pixels are scaled to world units and placed by its
  entity after. So what a bone inherits is said within the rig — a cape upright as the rig stands — and
  turning the entity turns all of it. Not the entity's placement folded into the root bones, which would
  make `no_rotation` keep a cape upright against its own entity's turn.
- **A bone's local matrix is Spine's**: its x axis turned by rotation plus x shear and stretched by
  x scale, its y axis turned by rotation plus 90 plus y shear and stretched by y scale. Scale along and
  across the bone, and shear, are what fake a part turning toward or away from the camera.
- **A clip's values are relative to the rig's rest** (added, or multiplied for scale), so a clip plays
  on any rig of the same bones however each stands at rest; a channel it leaves out is not touched, so
  a clip moving only the arms leaves the legs to what is under it.
- **Sampling is pure — a time in, a value out** (`Clip.sample*`). A pose sampled twice at one time is the
  same, so playback is deterministic at any step, headless included, and a fade or a layer is clips
  applied in turn with an alpha (`Pose.apply`): from where the pose is toward the clip's value by how
  much it counts, a turn the short way round, attachments and draw order taken from half way.
- **Between keys a turn goes the short way**, as Spine's does: a swing of more than half a turn needs a
  key between.
- **Playback is stepped**: `RigSet.update` advances every rig by the step it is handed and reports each
  event in the step that passes it — from the time it was at, up to where it got, round a loop as many
  times as the step wraps, and at a clip's end when played once. A clip fading out reports nothing: the
  clip replacing it owns the moment.
- **Clips play on layers** (`RigSet.max_layers`, `PlayOptions.layer`), laid over the rest in turn from
  layer 0, the base — a walk on the base, an attack on the upper body over it, an aim and an additive
  breath above — Spine's tracks and Unity's layers. **A layer applies only what its clip keys**, as any
  clip does (`Pose.apply`), so a clip moving the arms leaves the legs to the layers below; a mask of the
  rig's (`asset.Rig.Mask`, `Skeleton.Mask`) limits it further, to the mask's bones, the slots on them,
  the constraints whose first moved bone it holds and the light of a group with a slot among them. Not
  a mask required on every layer: an upper-body clip that keys only the upper body needs none, and a
  full-body clip is what a mask is for.
  - **A layer counts for its weight** (`PlayOptions.weight`, `setLayerWeight`), kept on the layer rather
    than the clip, so a game turns an aim layer up and down whatever it plays. **Replacing** eases each
    value it keys toward the clip's by the weight; **adding** (`Pose.Blend.add`) moves each bone by the
    clip's own move from the rest scaled by the weight — a turn and a translation added, a shear added,
    **a scale multiplied by its factor eased from 1** (`1 + (s − 1)·w`), so a breath scaling by 1.1 over
    a walk scales what the walk scaled, and a flip at full weight stays a flip — and each deform's
    offsets added. Not `s^w`, which no negative scale has. What is no move from the rest — a color, a
    constraint's mixes, a group's light and tones — is eased as replacing eases it.
  - **What steps is the highest layer's that keys it and counts for half or more**: an attachment, a
    slot's place in the draw order, an ik bend, a group's switch — the layers laid over in order, each
    taking a stepped value from half way, as a fade does, which makes the last such layer the winner with
    no rule of its own.
  - **Draw order is partial per layer** (`asset.RigClip.DrawOrderKey`): a key places only the slots it
    names that the layer's mask holds, against the order the layers below left, and every other slot
    keeps its place there — anchored, they are drawn together directly after or before a slot the key
    does not name (`Pose.placeSlots`); unanchored, they take the places they held, in the key's order.
    So a legs layer swapping its legs around the torso and an upper layer bringing the weapon in front
    of it both show. A key naming every slot is the whole order: on the base with no mask, the order it
    names. **Not a whole order per layer, the highest winning**,
    as Spine's draw-order timelines do: two layers ordering different slots would hide one of them.
    **Not Spine's offsets from the setup order**: an offset counts places in an order the layers below
    may already have changed, and an anchor names what the slot is drawn beside.
  - **Each layer fades on its own** (`PlayOptions.fade`, `StopOptions.fade`): playing crosses from what
    the layer played to the new clip, or fades in over what is under the layer when it played nothing;
    stopping with a fade fades out to what is under it. **Each clip of a layer counts for its own
    alpha**: the clip playing for the layer's weight times how far it has faded in, each clip fading out
    for the alpha it had when its fade began times what is left of the fade. With one clip that is the
    clip laid over by its alpha; with several, each is laid whole over a copy of what is under the layer
    and its change of it added by its alpha (`Layer.apply`, `Pose.addChange`, into two poses the rig
    holds, so posing allocates nothing). So a value only the clip fading out keys goes from its value to
    what is under the layer by `w(1 − t)`, one only the clip fading in keys comes from it by `wt`, one
    both key moves straight from one to the other, and a crossfade between replacing and adding is the
    same straight line — every value continuous through the fade, whichever clip keys it. Not two clips
    laid over in turn with alphas chosen for the value both key, which is exact for that value alone:
    one only the clip fading out keyed held whole to the fade's end and dropped, and a crossfade into
    adding overshot.
    - **A transition starts from where the layer is**: playing or stopping with a fade before the last
      fade ended keeps each clip fading out at the alpha it has reached, the clip playing among them at
      its own — a stop during a fade in fades out from where it got — and a weight given with the play
      is the new clip's, the clips fading out keeping theirs. At most `max_fading` (4) clips fade at
      once; a fifth transition before the fades end drops the faintest, the one jump left. Playing or
      stopping with no fade drops what was fading.
  - **Each layer keeps its own clock** (`setSpeed`, `setTime`, `advance`, `playback` naming a layer): a
    walk advanced by distance on the base while an attack plays at its pace above. Events come from
    every layer and say which (`Event.layer`, `World2D.RigEvent.layer`), in rig, layer and time order.
    **A layer at no weight still plays**: its clock runs and its events are reported, so a game turns a
    layer down to nothing and back without its clip falling behind the others.
  - **Constraints run once, after every layer** — on the pose the layers made together — so a constraint
    reads its target where all the layers put it.
- **A clip fitted to a duration** (`PlayOptions.duration`) is a speed, the clip's length over it: what a
  game timing its own phases asks — an attack wound up in its phase's time, whatever the clip's own.
- **The game changes a playing clip where it is**, on its layer (`setSpeed`, `setTime`, `advance`;
  `World2D.setRigSpeed`, `rigTime`, `setRigTime`, `advanceRig`): what distance matching asks — a walk held at speed 0 and
  advanced each step by the distance moved over its stride — with no restart and any fade kept. During
  a fade each acts on the clip fading in: the one fading out is what the new one replaces, and the fade's
  time is the steps', never moved by them. A speed set takes the place of one fitted to a duration. A
  looped clip wraps a time set into its length; a one-shot refuses one outside it, as `play` refuses a
  start (`error.PlayStartOutOfRange`) — not clamped, since a time past the end asked of a one-shot is a
  caller's mistake a clamp would hide. **A jump passes nothing; an advance passes what it crosses**:
  its events are collected as a step's, by its amount of the clip's own time rather than its speed's,
  and reported by the next `update`, first — so `update`'s list stays the one place events come from,
  valid until the next, and a world hands them on as its step's. Whole or not at all, as a step is.
- **The game's own hold on a rig**: a bone overridden (`setOverride`) stands over every clip until set
  again; what a slot shows under clips is the game's to swap (`setAttachment`) — a part of the rig's, or
  one it adds to that rig alone (`addAttachment`), a weapon the rig file never named — and a clip keying
  that slot still shows its own while it says so; a part's named points are read in the world
  (`findPoint`), a blade's tip for an effect or a hit.
- **What a rig draws is listed in the rig's frame** (`listDraws`): scaled to world units, not placed, so
  the renderer places the whole figure by the entity's transform (`setTransform`) and a frame drawn
  between steps blends the entity's move without posing again.
- **A part may be a shape in one color** (`Skeleton.Attachment.Source.shape`, `asset.Rig.Shape`): a
  rounded box or an ellipse laid along its frame's x axis from its head, which the slot's bone and the
  part's placement place as they place a sprite's quad — so a bone stretched along or across stretches
  it, a mirrored one mirrors it. The rig system treats it as any part: shown by slots, keyed and
  swapped, its points read; it has no mesh and no deform. **A game adds one as it adds a sprite**
  (`World2D.addRigPart` takes a `Source`), checked whole as a rig file's shapes are
  (`asset.Rig.Shape.validate`) before anything is added.
- **A mesh part bends** (`Skeleton.Mesh`, `asset.Rig.Mesh`): its vertices placed in the part's own
  frame — the sprite's pixels from its center, +y up, where a quad's corners are, which is why a
  skeleton is made with its parts' sprite sizes — moved by its offsets there, then by its bones. **Linear
  blend skinning**: a mesh no bone weighs follows its slot's bone through its placement, as a quad
  does; a weighted one is placed at rest by its skin's bone and placement (`Skin.rest`) and each vertex
  then follows each of its bones by how far that bone has moved from its rest (`computeSkinning`, a
  bone's world times its rest's inverse), blended by its weights. A skin's weights are worked out once,
  at the rig's rest. Spine's model, so a weighted mesh moves with its bones wherever its slot is; its
  placement and its slot's bone say nothing once it is laid out.
  - **A deform is an attachment's, not a slot's**: a clip keys it under a slot, and the offsets go to
    the mesh it names (`Pose.deforms`, flat, each mesh's from `Skeleton.deform_starts`), whichever slot
    shows it. Spine keys a deform per slot and attachment; one mesh in two slots is rare enough that
    the second key is not worth a second set of offsets per slot. Offsets mix by alpha as every value
    does, and are added before any bone moves the vertex, in the frame its vertices are in.
  - **The set places each shown mesh in `update`** and owns the vertices until the next
    (`Draw.shape.vertices`), so `listDraws` stays a read. The room is made at the top of each rig's
    update for every slot showing the largest mesh, before anything moves, so a rig out of memory is
    left as it was — never posed with vertices from another pose. Not grown as meshes are shown, which
    would fail half way through placing them.
  - **A mesh's points are placed as a quad's**: by its frame — the slot's bone, or a weighted mesh's
    skin's bone — and its placement, not by how its vertices bend. A point that followed the skin would
    need weights of its own.
  - **A vertex outside its sprite, and a mesh weighted to a bone scaled to nothing at rest, are refused
    when the skeleton is made** (`Skeleton.InitError`): the first would sample its neighbors in the
    page, the second has no rest to move from. The format cannot check either: it knows neither the
    sprite's size nor the bones' rest matrices.
- **A slot in a group is drawn in its group's silhouette** (`asset.Rig.Group`): the skeleton resolves
  each grouped slot to its group, its place among the group's slots and its fades' bones
  (`Skeleton.GroupSlot`); `listDraws` names each part's slot, so whoever hands the figure its pose says
  which member each part is. The draw order stays the pose's: a clip reordering slots reorders the
  group's runs with them.
  - **A group's look is posed** (`Pose.lights`, `Pose.looks`): its light and each slot's tone and
    switches — edge, edge fade, shadow — start at the rig's and are laid over by clips (`Clip.GroupTracks`)
    in place of it, mixed by alpha as a constraint's mixes are — the light the short way round, a tone
    held to 0 or more where a curve overshoots, the switches from half a mix as attachments are — and
    handed out with each draw (`RigSet.Draw.look`, `RigSet.groupLight`). What a pose cannot change — a
    fade's distances, a shadow's offset, the outline — stays the rig's, read once.
- **The renderer resolves each part once, in pixels** — its sprite's untrimmed size, trimmed and
  flipped as its atlas says, or a shape's solid quad around its span and its wider end, cut to it
  (`.rounded`, or `.ellipse` tapered) and tinted its color made linear — and a pose hands each drawn
  part a matrix and a tint, in draw order at one depth, the tint multiplying the part's own (white for
  a sprite). A shape part is one quad in the sprite pass's stream, so it sorts, culls and blends as a
  region part does, draws into a silhouette as one — outlined round its own outline — and is lit flat,
  as every solid quad is. **The golden tests probe it by hand** (`tests/rendering/renderer2d.zig`): a
  capsule's round ends against the box it spans, a rounded corner, an egg's narrow end, a taper and
  both overlaps, a part turned, mirrored and stretched across, its order with a sprite part, and its
  outline in a silhouette. Rigs draw after sprites, so at one depth a rig is over a sprite, and two rigs keep the order they
  were added.
- **A mesh part is its sprite's image as triangles whose vertices the pose places**
  (`Renderer2D.RigMesh`, `RigPartPose.Shape.vertices`): its uvs, in the sprite's pixels, resolved once
  into its page's coordinates and kept with its triangles, both copied; each pose hands every vertex's
  place in the rig's frame, which the renderer copies, and the placement takes into the world as it
  takes a region's matrix — so a bent figure is re-placed without posing again, at the placement's
  depth, its triangles in the mesh's order within the part's place in the pose. Drawn through the
  sprite pass's triangles. **A mesh part's sprite may be neither trimmed nor rotated in its atlas**
  (`error.RigMeshSpriteTrimmed`, logged with the name): its uvs are on the whole upright image, which
  such a page rect does not hold. Packing a rig's atlas untrimmed for its meshes is the artist's
  setting, as Spine's export is. A matrix for a mesh part, vertices for a region, a count other than
  its uvs' or an index past them are caller faults, asserted: the rig format refuses such a file.
- **Skeletons and clips own copies of their files** (`asset.plain_data.copy`, the one deep copy the formats, the engine and the editor share): a reload replaces the asset — its
  memory freed — and a rig playing goes on with its copy until the world is made again. Not borrowed
  slices, which a reload would leave pointing at freed memory under a running rig.
- **Constraints move bones toward where another says** (`constraints.zig`, `asset.Rig.Constraint`):
  a transform constraint eases a bone toward another's transform, an ik constraint turns one bone or
  bends a parent and its child to reach a target — Spine's, DragonBones' and Godot's shape. **A pose is
  made in one order**: the rest, the clips and their fade, the game's overrides, then the constraints
  in the rig's order, each reading the bones' matrices as the ones before it left them and setting the
  transforms of what it moves, those bones and everything under them placed again before the next —
  every bone from the first it moves, since parents come first — then the meshes skinned. The clips are
  every layer's, in layer order, each with its fade. The order is
  the file's, checked by the format so a constraint's target is final when it reads it; not sorted at
  run time, which would make which constraint wins something no file says.
  - **Overrides come before constraints**: a constraint reads a target the game moved — a foot planted
    by a target bone the game places — and moves the bones it moves even where the game overrides them.
    A game wanting a bone of a chain held turns the chain's mix down.
  - **A clip eases a constraint's mixes** (`Pose.mixes`, reset to the rig's): each value toward the
    clip's — its values, not relative to the rig's, since a mix is a weight, not a pose — by how much the
    clip counts, a bend taken from half way as an attachment is. Each value is a track of the keys that
    name it (`Clip.ConstraintTracks`), as a bone's channels are tracks of their own: a key leaving a
    value out does not pull it back to the rig's, and a value no key names is not touched.
  - **A world-space transform constraint** takes each bone's matrix apart into a position, a rotation,
    scales — the y axis's negative when it mirrors — and the y axis's shear, eases those, and sets the
    bone's own transform from its parent's matrix so it lands there, its x axis's shear kept — taken
    apart nearest the bone's own transform, so a mirrored bone keeps its negative x scale and a rotation
    keeps on from where it was. Its offset is added in the rig's axes, not the target's. A parent scaled
    to nothing leaves the bone as it was.
  - **An ik chain** is solved in the frame its parent bone inherits (`Skeleton.composeInherited`), not
    by the law of cosines in the rig: under a parent or grandparent squashed, sheared or mirrored, the
    child's reach changes length as the elbow bends across the parent's own scale, which no closed form
    over two fixed lengths sees. So the chain's end is a function of the child's turn alone, in f64 —
    the parent's own scale and shear, the child's offset on it and its reach — the distances it spans
    sampled and refined, the turn reaching the target's distance found by bisection, of its roots the
    one putting the joint to the left of the line to the target in the rig for a positive bend, then the
    parent turned onto the line. Each bone's turn, and a stretch, eased by the mix from where it was
    posed, Spine's mix. **A chain's child inherits normal** (the format refuses less), so its turn is
    the parent's frame's. A target past the reach points the chain at its farthest, or stretches the
    parent's x scale — the child with it — until the straight chain reaches it, found by bisection too,
    when the chain stretches; a one-bone chain aims its x axis, half round when it is mirrored, and
    stretches or compresses by its x scale to land on a target past or short of its end. A softness, at most the reach, eases the
    distance toward the reach from that far short of it (`soften`, Spine's curve) and reaches it only
    that far past, so the chain never snaps straight. **Softness applies only to a chain that does not
    stretch**: Spine's softness ends at the reach, where a stretch would begin, so together they could
    only kink. A parent of no reach is left as posed; a target at the chain's start moves nothing.
  - **A compressing chain shortens rather than bending further** (`compress`): nearer than it reaches
    **at the bend it was posed with** — by the clip and the game, before the constraint — it keeps that
    bend and draws its joint and end toward its start by one factor, the parent turned onto the line.
    A 2D figure seen from in front bends its knee toward the camera, which on screen is a straight leg
    growing shorter; two-bone ik alone can only bend it sideways, knock-kneed. So a leg posed straight
    stays straight and shortens, one posed bent keeps its bend, and past the posed reach the chain bends
    as without, the two meeting at the posed bend. **Not only short of the chain's fully bent reach**
    (the nearest it can get), which would bend a straight leg sideways until it folded before
    shortening it — the look compress exists to avoid. Spine's compress is one bone's; this is the two-
    bone case built to that look. The parent's x scale carries the factor and the child's transform is
    set so it draws as it was posed with its offset and length that factor — its linear part `D⁻¹ L D`
    for the parent's `D = diag(factor, 1)` (`compressChild`) — so each bone is as thick as it was and
    square to itself, which the parent's x scale alone would shear when bent. A softness eases the
    distance first and the chain shortens to what it eased to, so the two never kink; with `stretch`
    too the end lands on every target. A chain posed bent against its `bend` keeps that side while it
    compresses and crosses to its bend's side past its posed reach.
  - **A target the game sets stands in place of the rig's target bone** (`RigSet.setIkTarget`): a point
    in the world, taken into the rig's space through its placement and scale as each update poses it,
    so it stays put in the world as the rig moves. **That is how a target in another rig, or on a part,
    works**: the game reads the other rig's bone (`boneTransform`) or the part's point (`findPoint`)
    and hands it over each step. Not constraints naming bones of other rigs, which would make one rig's
    pose wait on another's and order the rigs' updates by what they name.
    **A rig the game moves after its step is posed again at once** when it reaches for a target in the
    world (`RigSet.setPlacement` answers whether), and `World2D` hands its figure the pose, so the target
    is never a step stale where the game places the rig after `update`.
  - **The format orders by what each constraint reads**: a local-space transform constraint reads its
    target's own transform, which only setting that bone changes; every other reads the target's place
    in the rig, which moving any bone above it changes. A clip's mix is held to 0 to 1 where an
    overshooting curve would carry it past.
  - **Not built**: Spine's path and physics constraints, an ik chain of more than two bones, a
    one-bone ik's softness, a chain both stretching and soft (each refused by name,
    `RigConstraintIkOptionUnsupported`), a transform constraint's offset in its target's frame,
    `uniform` stretching, and constraints keyed by the game's code beyond a target — a mix is a clip's
    to key.
- **In `World2D`** (`world2d/RigAssets.zig`): a skeleton per rig asset and a clip per clip asset, made
  the first time an entity needs them, a rig's meshes' atlases loaded for their sprites' sizes; each step every rig stepped and posed after the animators, its
  events kept as `rig_events` with their entities and layers, as contacts are, and each figure handed its pose; the
  game's calls take the ids the build generates (`asset.RigBone`, `RigSlot`, `RigAttachment`,
  `RigConstraint`, `RigMask`) and refuse one of another rig by name (`error.RigIdOfAnotherRig`), as a parameter of
  another animator is refused, and one past what the rig has (`error.RigIdOutOfRange`) — a game rebuilt
  against a newer rig than the one the world made its skeleton from. `setRigIkTarget` sets an ik
  constraint's target in the world, refusing a transform constraint's id (`error.RigConstraintNotIk`).
  `playRig` takes the options `RigSet.play` does with its mask a generated id (`RigSet.PlayOptions` is a
  function of the mask's type for this: one set of fields, an index in the set and an id in the world).
  A clip whose file names another rig is refused by name (`error.RigClipOfAnotherRig`). **A rig's
  groups are its figure's silhouettes** (`Renderer2D.RigSilhouette`, `renderer2d/rig/`), made from the
  file when the rig spawns — lengths in the rig's pixels taken to the figure's world units by its
  scale, points left as points, the light's degrees a direction — and each pose names every drawn
  part's member by its slot (`Skeleton.Slot.group`, `RigSet.Draw.slot`) with its fades' bones where
  the pose put them (`RigSet.boneOrigin`), its look as posed (`RigSet.Draw.look`), and each group's light
  as posed (`RigSet.groupLight`, a `RigSilhouettePose`): a game draws its groups with no code of its own. **The hand-off
  is `RigFigure`'s** (`world2d/RigFigure.zig`, `engine.RigFigure`): a skeleton's parts and groups
  added to a renderer as a figure, and each pose handed on — written once, for `World2D` and for an
  app running a `RigSet` itself (the editor's rig document). Not inside either system, which name
  neither the other; above both, where the world is. Nothing of
  a group is set by the game at run time yet — a team's outline color would be the first call, with
  generated group ids. Poses are a
  step's, not blended between steps: the figure's placement is blended as every drawable's is, the
  bones' motion within it steps at the step's rate.

## audio/

**An entity's sound is a component of its own, `audio.Source`, played by the audio system
(`SourceSet`)** — a sound asset, its volume, pitch, looping, whether it plays at spawn (`autoplay`) and
how distance is heard (`core.Audio.Voice.Spatial`), placed by its entity's world placement
(`Source.placeAt`) with no position of its own. Both kinds of scene name it, as both name a camera:
**no 2D or 3D suffix**, since a position is a `math.Vec3f` either way (`src/core/CLAUDE.md`, audio).

- **The system owns the voices, behind handles** (root `CLAUDE.md`, systems own their data): a world
  keeps one `SourceSet` (`sources`), adds each entity's source as it spawns it, moves it as it places
  it (`setPosition`) and removes it — its voice stopped — with the entity. What else a game does with a
  source is the set's, reached as a field with the entity's `instance.source`: `play`, `stop`, and the
  voice for the mixer's other calls. An app with a layout of its own uses the set alike.
- **A world's sources play into the bus of the `Audio` view it is given** (`World*.init`'s `audio`,
  rooted where the app chose with `Audio.viewAt`): one bus per world, so a menu over a level, or a
  host over a game, pauses or silences one world whole. **One parameter, the view, not an `Audio`
  and a bus beside it**: a view already is the mixer rooted at a bus, the shape a host lends what it
  runs, and a second parameter would be a second way to say which bus. Per-entity buses are code's,
  not the scene's: no bus is named in a file.
- **The listener is the app's** (`Audio.setListener`, from its camera — a 2D world's
  `Transform3D.fromTransform2D`): a world does not follow its camera, since which camera is heard, and
  from where, is a game's choice (a camera behind a character, a listener at its head).
- **A 2D entity is heard at its x and y at z 0**: a 2D position's z is its draw depth, which would
  otherwise move a sprite's sound nearer or farther as it sorts. **An entity on the screen layer is
  heard unplaced** — its transform is points from a corner, no place in the world — as it is, panned
  to the center: a HUD's click.
- **Positions reach the mixer once a frame, at `render`** (`SourceSet.flush`): every source moved since
  the last frame, where it is now, in batches of `Audio.setPositions` — never a call per move, which
  would be a command per `place`. **Where things are, not blended**: drawing between steps is the eye's
  smoothing; the mixer ramps a move over its block, and a sound drawn a step behind would lag its
  picture's newest state for nothing. **Neither fails the frame**: a queue to the audio thread too
  full for a batch keeps its moves for the next frame, and a place that is no finite point — the app's
  bad data — is dropped, each warned of once, as the mixer warns of its own waits. A frame not drawn
  for a sound's place would be the wrong trade.
- **An autoplay with no voice to play it is a source added silent**, not a failed spawn: a voice pool
  or a queue full just now is the mixer's state, not the scene's fault, and a level that fails to load
  for a sound is the wrong trade — as an animator whose first state is missing leaves its sprite
  standing. Warned of once; the game's `play` tries again. Out of memory and the source's own refusals
  still fail.
- **A source's sound is resolved when it plays** (`play` through the `AssetSet` it was added through),
  **and again after a reload** (`refreshSounds`, from the world's `update`, the step after the runtime
  reloaded): a reload that replaced a sound destroyed it, stopping its voices, and each source that was
  playing it plays again from the new sound's start — music and ambience come back after a rebuild,
  with nothing of the game's. **"Was playing" is the set's own record**: the mixer's `isPlaying` is
  false alike for a voice the reload stopped and one that ran out, so each frame's `flush` forgets a
  voice that ended, and a source still holding one when the revision moves was playing — a one-shot
  that finished is not sounded again.
- **What a source says is held to the mixer's bounds by both scenes' loads** (`Source.check`: its
  volume, its pitch, its spatial range), each refused by name with the entity, as a turn that is no
  turn is: a value no voice takes is the file's fault, found when the scene is read rather than when
  its entity spawns. A 3D document refuses to save one, as it refuses whatever its load would; a 2D
  document saves its scene as its load's other rules leave it.
- **A world given no audio ignores its sources**: no instance, no sound loaded. Not an error: a scene
  authored with sound plays silent where nothing hears it — a tool, a test, an app that declares none.
- Tested in a real mixer rendered with no output (`tests/audio/sources.zig`, crossing the engine, the
  runtime's manager and the mixer), and in both worlds on a device (`tests/world/`).

## There is no game interface

- **A game is an app** (`application`, `src/application/CLAUDE.md`): it declares the canvases it
  draws to and is handed a `Context`, and the runtime and the editor both run it as an
  `application.Hosted`. The engine has no `game/`, and no second contract beside that one.
- **What a game is has not needed a contract of the engine's**: logic over a live world it builds
  from a scene, which never creates a window or quits the process — a declared canvas the host
  provides is not a window the app owns.
- **The engine never names the app contract**, and does not need to: nothing in the engine runs an
  app. An app imports `egg-9` for what it builds with and `application` for what it is.

## physics_parts/: what every physics system shares

- **What more than one physics system means alike sits in `physics_parts/`**, as `render_parts/` does
  for the renderers — never one system's file another imports sideways: `Kind`, who moves a body —
  static, kinematic or dynamic — `Layers`, the collision layers a body is on and collides with, and
  `QueryFilter(Handle)`, what a simulation's queries find bodies by,
  made for each simulation's own body handle (`physics2d.QueryFilter`). A body, a shape or a contact is
  each system's own: a 2D and a 3D one share a word, not what it holds.

## physics2d/

- **The debug view is physics' own, drawn through a drawer it declares** (`debug_draw.zig`,
  `Simulation.drawDebug(contacts, drawer, style)`). What to draw — the shapes the narrow phase tests, the
  contacts the step returned — is physics' knowledge; how to draw a line is a renderer's. So the view
  lives here and draws through `physics2d.DebugDrawer`, a real interface — a context and a table of
  `drawPolyline` and `drawArrow` — which the world fills from its renderer's `Lines` (`World2D.drawDebug`):
  physics names no renderer and the renderer no physics (root `CLAUDE.md`, How subsystems meet);
  Box2D's `b2DebugDraw` is the same shape. Not `anytype`: a type says what a drawer is. The outlines
  are `Placed.outline`, so a debug view and an editor trace what the narrow phase tests, and each
  normal is drawn at the points its contact meets at. It is tested
  headless with a recording drawer, and through a world on a device.
- **Detection first, then dynamics on exactly those contacts.** `findContacts` reports every
  overlapping pair with a unit normal (from `a` toward `b`), a depth and the points where they meet,
  and the solver consumes the same normal and depth.
  - **Points come from the narrow phase** (`narrow.Manifold.points`), each midway between the two
    surfaces with its own depth: one for a circle; for two boxes, the other box's face most against
    the reference face — the face of the axis the separating test chose — cut to the reference face's
    width, each end kept while it is within the margin, so a box flat on a box meets it at two
    points and one on its corner at one (Box2D's clipping). They cost `findContacts` about an eighth
    at 16k bodies. The casts and `moveAndSlide` read the normal and depth alone. What a contact *means* beyond a push — a trigger, damage, a pickup — is the
  app's call.
- **`step(dt)` is one call by default and two public phases when the caller needs a say:**
  `predictContacts`, then `solve`, with the caller clearing `Contact.enabled` between them. That is
  the flexibility point, not a per-pair callback: the rule is ordinary app code over an array with all
  of the app's state in reach, and the solver stays a plain loop. The rules every app wants are
  **data** instead — `Kind`, `sensor`, `one_way`, layer masks — so they cost a field, not a hook.
- **Three kinds: static, kinematic, dynamic.** A kinematic body has infinite mass *by kind*, not by a
  large density, so it pushes dynamic bodies and is never pushed. Its `velocity` means one thing:
  **what `step` moves it by** — a moving platform sets a velocity and the solver knows where it is
  going. A character moved by `moveAndSlide` has already moved, so `moveAndSlide` leaves its velocity
  at zero: a mover left with the speed it just moved at is, to the solver, an infinite mass still
  falling, and drives whatever it landed on — a crate on a crate — into what is beneath.
- **Bodies turn, about their center of mass.** A dynamic body's mass is its collider's area times its
  density, its inertia that mass times `Collider.inertiaPerMass` (`r²/2`, `(w² + h²)/12`), and its
  center of mass the collider's center, which it turns about and whose velocity `velocity` is. Contacts
  push at their points (`Contact.points`), so a push off the center turns it; `applyForce`,
  `applyTorque`, `applyLinearImpulse` and `applyAngularImpulse` are the app's pushes, a force lasting
  one step. `fixed_rotation` keeps a body upright — a character, a crate that must not tip — and
  `angular_damping` slows a spin as `linear_damping` slows a body. Rotation is on by default, as in
  Box2D, Godot and Unity: a body that should not turn says so.
  - **A kinematic body turns by its `angular_velocity`**, as it moves by its velocity: the app's
    instruction, applied each sub-step — a saw, a turning platform. A contact measures each body's
    velocity where they meet, spin included, so what stands on a turning platform is carried round
    with it (`"what stands on a turning platform is carried round by it"`). A static body never turns,
    so `addFromDesc` refuses one with an angular velocity (`error.StaticBodyTurning`); a dynamic one
    starts with its own.
  - **Contacts are still detected once per step.** Each point is kept as an anchor from each body's
    center of mass at detection, and each sub-step's separation there is the detected one plus how
    far the anchors have moved — the centers' displacement and the anchors turned by each body's turn
    since (Box2D v3). Exact while nothing turns; close while a step's turn is small. Not
    re-detection per sub-step, which would multiply the narrow phase's cost by the sub-step count.
    `"a bar spun while lying on the floor does not dig its end in within the step"` fails without the
    turn.
- **Speculative contacts: chains and fast bodies resolve within the step.** `predictContacts`
  reports every overlap plus every pair close enough to meet within the step (zero or negative
  `depth`, the gap; `Contact.isTouching` tells them apart), and the solver lets a speculative pair
  close exactly its gap and no further. A push reaches the end of a chain of touching crates in the
  same step, and a fast body does not pass a thin wall between steps (`"a push reaches the end of a
  touching chain in the same step"`, `"a fast dynamic ball does not tunnel through a thin wall"`).
  How far a body can reach within the step counts its spin too — its farthest point
  (`Collider.maxExtent`) times its angular speed (`Body.reachWithin`) — so a spinning bar meets a floor
  its speed alone would never reach (`"a bar spinning just above the floor meets it within the
  step"`).
  Sensors stay overlap-only: a coin is collected when touched, not a step early. This is Box2D v3's
  approach. Not event-ordered simulation (advance to each time of impact in turn), which is exact but
  needs special handling for resting contact and costs per *event*, so a busy pile's frame time is
  unpredictable.
- **Two accuracy knobs that multiply: `substeps` (default 4) and `solver_iterations` (default 2).**
  Each step is `substeps` sub-steps of: gravity and damping; warm start (re-apply the impulses the
  last sub-step settled on); `solver_iterations` passes of sequential impulses with a soft push-out;
  integrate positions; a relax pass without the push-out. Then restitution once, and static wins.
  `Simulation.solve`'s doc comment has the steps.
  - **Sub-steps** firm up stacks (`"more substeps hold a tall stack better"`); **warm starting** is
    what holds a ten-high stack within three slops at the default four.
  - **A face's two points are solved together** (Box2D's block solver, `SolverContact.solveBlock`):
    their normal impulses as one two-by-two problem, its four cases — both pushing, either alone,
    neither — tried in turn. Solved one after the other instead, the first point always has its say
    first, the face pushes unevenly, and a stack leans that way until it falls: a ten-high stack at
    one sub-step falls over, and at four leans 0.7 units. Two points so close that the problem tells
    them apart badly (`max_block_condition`) are solved in turn. Friction stays per point.
  - **Warm starting is within a step**: impulses are not carried from one step to the next.
    Points would need ids for that, matched across steps (Box2D keeps a contact cache); stacks hold
    without it, so it waits for a scene that needs it.
  - **Passes** carry an answer along a chain of contacts, about one link per pass, more with mass
    ratios: at one pass a heavy box landing on a light ball on the floor sinks into it, because the
    floor's answer never reaches the box. Two is the least that holds every seed of the invariant
    suite.
  - **The soft push-out** corrects `push_rate` of the penetration beyond `slop` per sub-step, capped at
    `max_push_speed`, so a deep overlap resolves over a few sub-steps instead of with one violent
    shove; **the relax pass** then removes that push-out speed, so correcting an overlap leaves no
    bounce in the velocity. Without the relax pass the momentum, no-pull and stack tests fail.
  - **Restitution** is applied after the sub-steps — bouncing inside them would re-bounce off the
    previous sub-step's bounce — against **the speed each point hit at**: the fastest it approached,
    read as each sub-step starts, before its gravity. Not the speed at detection, a whole step before
    the hit, which misses that step's gravity: at gravity 30 every bounce falls 9% short, and a
    restitution of 1 could not keep bouncing. Read before the sub-step's gravity, a body at rest —
    stopped by the last sub-step — reads nothing, however strong the gravity or coarse the sub-steps;
    read after, it gains `g·h` a sub-step, 0.5 at gravity 30 and one sub-step, and hops for ever.
    - **A point bounces if it pushed at any time in the step** (`max_normal_impulse`), not if its
      final impulse is above zero, which the relax pass can wind back: a box landing across a tile
      seam had one tile's points left out, and left spinning, a fifth as high
      (`"a box landing across a tile seam bounces as high as on a flat floor, without a spin"`).
    - **Several passes** (`restitution_passes`), as the contacts' are: in one, a face's first point
      spins the box and robs the rest, and it rises three quarters as high.
    - **`restitution_threshold`** (default 0.5) is the slowest approach that bounces, a setting
      because it scales with the speeds a world sees; Box2D's is 1 m/s.
  - Semi-implicit Euler (velocity, then position) per sub-step; `"free fall follows semi-implicit
    Euler exactly"` derives the numbers. Pair material is Box2D's: friction the geometric mean (ice
    stays ice), restitution the maximum (a ball bounces off any floor).
  - **Cost** (`zig build bench-physics --release=fast`, M4, moving simulation, every body dynamic and
    turning): 16k bodies step in about 4.1 ms at 1 sub-step, 7.4 at 4 and 11.8 at 8, against 2.1 ms for
    detection alone; 4k bodies in 0.75, 1.35 and 2.1 ms — about 1.7 times the cost before bodies
    turned, the second point of a face and the turn. Each contact's movement and turn are worked out
    once per pass over the contacts (`SolverContact.refresh`), not per point. The platformer's `[`/`]`
    change the sub-step count live.
- **Internal faces: no ghost collisions on tiled floors.** A crate whose corner sits exactly on the
  seam between two floor tiles touches the next tile's *side* as much as its top, and a horizontal
  normal there stops a sliding crate dead. Faces two static boxes share (same orientation, coplanar,
  covering the whole face) are marked internal from the broad phase's static pairs each query, and the
  narrow phase never reports a normal through one (`narrow.measureSeparationCulled`); if every
  candidate face is internal, the unculled answer stands, so a body buried in a block is still pushed
  out. No dirty tracking: a static body moved by hand is re-examined on the next query. The box
  version of Box2D's chain-shape ghost vertices; `"a crate sliding across tile seams does not snag on
  them"` covers it.
- **Static wins.** When infinite masses disagree about a dynamic body — a kinematic platform pressing
  a crate into a wall — there is no right answer, but through the level is the worst one. `solve`
  solves contacts with a static body after all others in every pass, so the static body's answer is
  the last word, and ends with a pass correcting static contacts' penetration *fully*, down to `slop`
  at the deepest point, by moving the bodies along the normal — a translation, not a turn.
  The crate holds at one slop from the wall from the first step of the squeeze — the touch before it
  is a speculative contact — and is eventually squeezed out *backwards*. Without either half, `"a
  crate squeezed between a moving kinematic body and a wall stays out of the wall"` sees the crate's
  face walk through the wall.
  - **Crush reporting is not built.** A dynamic body with opposing infinite-mass contacts is crushed;
    what that means — the player dies, the platform stops, the crate breaks — is the app's decision,
    so the engine would report it rather than act. It waits for a moving platform to test it with.
- **One-way bodies block only what arrives from above:** the other body on the top side (within about
  45° of the body's local +y), not rising, and penetrating no deeper than this step's fall plus four
  slops (a speculative contact's negative depth always qualifies). The depth bound is what stops a
  body that rose halfway through and started falling from being snapped up on top.
- **`moveAndSlide` is the character controller, and it is not the solver.** Sub-steps no longer than
  half the body's smallest width (so the center never crosses a surface within one, and nothing is
  tunneled through), push out along each contact normal, remove the motion and velocity into what
  cannot move. That is the slide; the returned velocity has the blocked part removed, so landing
  zeroes a player's fall for free. It reports floor, wall and ceiling by normal angle, and the floor's
  velocity.
  - **A kinematic mover influences dynamic bodies only through a velocity hand-off.** Dynamic bodies
    block it like anything else; walking or jumping into one from the side or below hands it the
    mover's speed along the normal, at its center — a player pushes a crate along, never tips it — and
    the next `step` moves it — where its own contacts, the floor
    under a crate, can refuse what goes into them. Standing on one never pushes it. Not moving the
    dynamic body's position and going on, which drives a crate the player lands on into the floor
    every frame, squeezed between two infinite masses, until past half a tile the narrow phase says
    the shortest way out is *down*; the off-center landing, hard landing and side-push tests cover it.
  - **Velocity is removed only by what cannot move.** Pushing a crate keeps the mover's speed into it;
    the mover is still held back by position, so it advances as fast as what it pushes. Removing that
    speed would have the player re-accelerate from zero each step and push at a crawl two crates'
    friction can stop. `"pushing two and three crates along tiled ground moves them every time"`
    covers ten start offsets with the platformer's own numbers.
  - **Not shape casts**, though the simulation has them (below). A cast stops exactly at first contact,
    but answers one motion against still bodies; the slide pushes out, removes what is blocked and
    goes on, handing speed to what it pushes, all of which step-and-push does with the narrow phase it
    already has. Rebuilt on casts, every number the platformer's motion depends on would change, for
    no behavior anyone has asked for. Linear in body count per sub-step; a spatial index is the change
    when a level is not cheap.
- **Two kinds of test.** `dynamics_test.zig` derives its expectations by hand — Euler's exact
  free-fall numbers, the friction stopping distance, momentum exchange at equal and 1000:1 masses,
  resting heights within slop, the spin an impulse off the center gives (`(r × J)/I`), a ball rolling
  down a slope at two thirds the frictionless acceleration, a box dropped on its corner coming to rest
  flat. `invariants_test.zig` covers what nobody thought of: 64 seeded scenes (tiled floor, walls,
  ledges, crates and balls, a randomly driven player, 1–8 sub-steps) checked after every frame for
  non-finite positions, velocities, angles and spins, nothing through the floor — a body's lowest point
  however it is turned — or a wall, no overlap deeper than 0.25, resting depth once settled, and a
  bit-identical replay, angles and spins included. A failure prints the seed, frame and pair,
  and replays exactly. The seed is `runScenario`'s only input, the shape Zig's `--fuzz` can drive.
- **A subsystem-local store**, per the root `CLAUDE.md`. The simulation keeps its own position and shape
  per body, and the app writes positions in with `setTransform` each frame. Reading an app's entity
  store directly would tie physics to one entity layout. `User` is what comes back with a contact —
  the platformer uses its entities' handles — so the app needs no reverse map. Bodies live in a
  `SlotMap(.body_2d, Body)` for the generational handles; `BodyHandle` is `SlotHandle(.body_2d)`, so a body
  handle and an entity handle cannot be swapped.
- **`BodyDesc` is the authored part of a body** — collider, kind, sensor, one-way, layer, mask,
  gravity scale, damping, spin and whether it turns — and an entity's `body` component, in a file of its own as a component is,
  apart from the `Simulation` that consumes it. Its own type rather than `Body` with fields left out,
  because `Body` is generic over the app's `User` and an authored component cannot be: the file is
  written before any live handle exists. `Simulation.addFromDesc(desc, position, rotation, scale, user)`
  copies every field by name, so each `BodyDesc` field is a `Body` field of the same name and type; its
  test sets each one away from its default. **`BodyDesc.placeAt(position, rotation, entity_scale)`** is the
  same collider placed — what an editor outlines, so the outline is where the body collides; its test
  compares it with the body `addFromDesc` made.
- **A collider has its own dimensions, never the art's; the entity's authored scale applies.** A
  sprite's drawn size is padded, trimmed, animated, and deriving a collider from it would let art
  changes move gameplay, which is why Box2D, Chipmunk and Godot give shapes their own dimensions. An
  authored scale is a deliberate choice about the entity, so `Collider.scaled` applies it when the body
  is made (`addFromDesc`): a box per axis, a circle by its larger axis — a non-uniformly scaled circle
  would be an ellipse, which is not a shape here, and the larger axis keeps it covering what it scaled
  — and the offset with sign, so a flipped entity's collider sits on the mirrored side. It is applied
  once: `setTransform` moves and turns a body, never rescales it, since a `Transform2D`'s scale is a
  sprite's drawn size. Rotation applies throughout. `Collider` is plain data (`shape` union plus a
  rotated `offset`), so it sits in an authored `BodyDesc` and serializes by reflection.
- **Three shapes: circle, box and convex polygon.** A box and a polygon turn with their body; there is
  no separate AABB shape, because one ignoring its body's rotation would disagree with the sprite drawn
  there. A polygon is 3 to `max_polygon_points` (8) corners around its center, convex and
  counterclockwise (`Collider.isValid`; `Simulation.add` refuses another with `error.PolygonInvalid`),
  and `regularPolygon` makes a hexagon or any regular one. It scales per axis with its entity, and a
  flip reverses its corners so they stay counterclockwise.
  - **Against a polygon, a box is a polygon of its corners** (`Placed.asPolygon`): polygon against box
    or polygon is the separating axis test over both shapes' edge normals, its points clipped as box
    against box are (`polygonPolygon`); a circle meets it at the closest point of its outline, or
    leaves through the nearest edge from inside. A tile box's internal faces carry over as edges, and a
    contact is passed over when either side's face there is internal. Box against box keeps its own
    path. Casts are the same split: a circle against a polygon is a ray against the polygon rounded by
    the radius (each edge pushed out, a circle at each corner), and polygons the slab test on every
    edge normal. A polygon's inertia is about its own origin, so a dynamic one wants its corners round
    it. Capsules slot in the same way when something needs them.
- **Touching is not a contact — for detection.** `findContacts` and the queries demand positive depth,
  so boxes resting edge to edge report nothing there — no flicker at exactly zero. The solver sees
  touches anyway, as speculative contacts with a depth of zero or less. The broad phase is inclusive
  on touching edges, so it never drops a pair the narrow phase would accept.
- **Box-box is SAT over all four face normals**, which for two rectangles is the exact test, not an
  approximation. One box's axes alone miss a diamond off a square's corner — overlapping bounds and
  overlapping projections on the square's axes, separated only by the diamond's 45° face (`"a diamond
  off a square's corner is separated by the diamond's own face"`).
- **The broad phase is sort-and-sweep on x, not a spatial hash.** No tuning knob: a hash needs a cell
  size that is wrong for any simulation mixing large and small bodies. It degrades when many bodies share
  an x-range: in a column four units wide, `findContacts` at 16k bodies takes about 25 ms static and
  14 ms moving, against 1.8 and 2.1 spread out — and under 12 µs at 256 (`bench-physics`, M4). A
  dynamic tree of fattened bounds (Box2D's) is the answer then, for queries too (casts, below); not a
  quadtree, which keeps a large body high in the tree, tested against everything beneath it. Tested
  against brute force on random boxes.
- **`broad.SweepAndPrune` carries its sort order between calls (temporal coherence)**, because the
  time is in sorting and memory traffic, not arithmetic. Bodies barely move between frames, so last
  call's order is nearly right: keys are recomputed from the current bounds and an insertion sort
  repairs the order, falling back to a full sort after `16 × n` moves so a teleporting simulation costs a
  sort, not a quadratic. Pairs are put in `(a, b)` order by a counting sort on `a` and an insertion
  pass over the tiny per-`a` buckets, not a comparison sort. `findContacts` at 16k bodies takes about
  1.8 ms on a static simulation and 2.1 ms on a moving one, contact points included (`zig build bench-physics --release=fast`, M4);
  the sweep is most of what remains.
  - **The carried order is a hint, so it cannot be wrong.** It is a permutation of `0..n-1` and every
    key is re-read, so after moves — or a remove and add that reshuffled slots — the sort still yields
    the true order; staleness costs moves, never pairs, and the simulation needs no `invalidate` on add or
    remove. A different body count rebuilds it. `"the carried sort order gives correct contacts
    through moves and through bodies coming and going"` compares against a freshly built simulation every
    frame.
  - **The sweep reads `bounds` through each entry's slot, and that is the fast layout.** Copying the
    bounds into sorted-order arrays first, so the sweep reads sequentially, is about 3× *slower* at 16k
    bodies, with or without slices hoisted into locals — so it is not aliasing. Why is not established;
    measure before "fixing" it.
- **Deterministic, and the order is part of the contract.** Contacts come out sorted by `(a, b)` handle
  index, independent of where bodies are in space (the sweep's own order is not). That makes the
  results reproducible, and makes "started touching" events a linear merge of two calls' results — the
  simulation tracks no begin/stay/end state of its own, which would go stale the moment an app moved a body
  by hand.
- **Layer masks are symmetric**: a pair collides only when each body's mask has a bit of the other's
  layer, so neither side's settings can force a contact on the other.
- **Layers and masks are `physics_parts.Layers`, not `u32`**, so a tool knows a bit set by its type — the
  inspector shows one in hex, where a mask of everything reads as bits rather than 4294967295 — as it
  knows a color by `math.Color`, never by what a field is called. Saved as the number it holds (its
  own `jsonStringify`/`jsonParseFromValue`), so a scene file holds plain integers.
- **Not SIMD: three vectorized shapes do not beat the scalar path**, because the time is in sorting
  and memory traffic, not arithmetic. A batched narrow phase (pairs bucketed by shape kind, gathered
  into lanes) pays more in gather and scatter than it saves, and the narrow phase is only about 7% of
  `findContacts` anyway; a fused sweep (bodies stored structure-of-arrays, each broadcast against the
  next lanes) runs every shape kernel for chunks where at realistic densities most lanes fail the
  bounds test; a SIMD bounds-and-layers filter in front of the scalar narrow phase is parity, since a
  candidate run that short is a few comparisons either way. Measured on an M4 (4 lanes) with
  `bench-physics`; try again only with new information.
- **Casts ask how far a point or a shape moves before meeting something** (`casts.zig`, pure geometry;
  `Simulation.castRay`, `castRayAll`, `castShape`, `castBody`): the hit's body and user, its fraction of the
  motion, the surface's normal pointing back at the caster, and the point (a ray) or where the shape's
  position stops (a shape). **A ray is a circle of radius zero**, so every cast is one sweep, exact for
  motion without turning; `casts.zig`'s file comment has each pair's sweep.
  - **Starting inside is a hit at 0, along the way out** (`narrow.collide`'s normal); touching is not
    inside, so a cast resting against a wall meets it at 0 moving in and not at all moving away — the
    same line detection draws. A ray grazing a box's edge exactly is not a hit, for the same reason.
  - **A one-way body is met only from above**: on its top face, within `moveAndSlide`'s 45° of its up,
    and never by a cast that starts inside it — a body on its way up through, as the slide lets it
    pass. `castBody` casts a body's own shape as that body collides: its layer and mask both ways, and
    never itself.
  - **Ties go to the lower handle**, and `castRayAll` is nearest first, a tie in handle order, so a
    result never depends on float noise between equal fractions.
  - **One `QueryFilter` for every question** — the casts, `queryPoint`, `queryAabb` — so "what is
    under the cursor" and "what is below the player" are asked the same way: a `mask` of layers a body
    must be on (one-sided, since a query has no layer of its own), `sensors` (off by default: a query
    nearly always asks what is in the way, and a coin is not ground — Godot's default too), and one
    `exclude`d body, usually the asker's.
  - **Every body is visited per cast**, behind a bounds check against the box the motion sweeps, which
    makes casts about three times faster: at 16k bodies a ray takes about 120 µs (`bench-physics`, M4),
    and one a unit long — a ground check — about the same, since its length does not change what is
    visited: a frame of 1024 of them takes 1.3 ms at 256 bodies, 20 ms at 4096 and 120 ms at 16k. A
    query through the broad phase is the change for a simulation where that shows; a level is a few
    hundred bodies.
  - Tested on hand-derived numbers per shape pair — a corner clipped and a corner just missed, a
    diamond meeting a square on its own face either way up — and against the narrow phase: 300 seeded
    scenes of turned boxes and circles, where the cast shape touches what it meets and a walk of 1500
    steps along its path finds no overlap before it (`casts_test.zig`).
- `queryPoint` returns every body containing a point, in handle order. Draw order is the caller's — the
  simulation has no notion of it — so an editor picking the topmost sprite sorts the hits itself.

## physics3d/

3D physics, our own, on the CPU: `physics2d`'s shape in three dimensions where the same thing is meant —
a `Simulation(User)` of bodies behind handles, a `BodyDesc` component, detection then dynamics, a
`moveAndSlide` character, casts under `physics_parts.QueryFilter`, a debug view through a drawer it
declares — and its own answers where 3D asks different questions.

- **Four shapes** (`shapes.zig`): a sphere, a capsule along its own +y, a box, and a mesh — the
  triangles of a baked collision mesh (`asset.CollisionMeshLayout`), a level's floors, walls and ramps.
  The three convex shapes are solid and may move; a mesh is a surface with no inside, so only a static
  body has one. Convex hulls and compounds wait for a game that needs them.
- **A collider has an offset and a turn of its own**, so a capsule can lie down and a box sit at an
  angle on its body. Its mass is its density times its volume, and its inertia per mass is given along
  its own axes — the principal ones, every shape being symmetric about them — so a body keeps three
  moments and the turn that points them, never a full tensor of a shape's.
- **An entity's scale applies once, when a body is made** (`Collider.scaled`): the offset with sign,
  each convex shape stretched along its own axes — a box per axis, a capsule's radius by the larger
  across it, a sphere by its largest — exact for a collider square to its body, the nearest a convex
  shape of its kind can be to one a stretch would shear. **A mesh is placed by the scale itself**, an
  affine map that carries each triangle exactly under any turn, stretch or mirror (`Placed.place`),
  with its inverse beside it to carry a query into the mesh's own frame, and whether it mirrors — which
  turns each triangle's outside in.
- **`Placed` is a collider in the world**, resolved once per body per step: each convex shape by its
  core and a radius — a sphere a point, a capsule a segment — and a box by its center, axes and half
  extents; what the narrow phase and every query work on.

- **Closest points are closed forms** (`narrow/closest.zig`): a point to a segment, two segments — parallel
  ones meeting at the middle of where they overlap, so a capsule lying along another touches it there —
  a point to a triangle with the feature it lands on (a corner, an edge, the face), a segment to a
  triangle, a point to a box. Ericson's (*Real-Time Collision Detection*, chapter 5).
- **GJK measures what has no closed form** (`narrow/gjk.zig`): the distance between two convex cores — a
  point, a segment, a triangle, a box — and whether they overlap, never how deep; depth is the separating
  axes'. Its simplex is reduced by the closed forms above; a flat tetrahedron holds nothing, so it is
  nearest whichever face is, never an overlap — the case two segments' difference, a parallelogram,
  makes. It stops when a step gains no ground, after 32 at most.

- **A manifold is one normal and up to four points** (`narrow/manifold.zig`), each midway between the
  two surfaces, its depth along the normal — negative for a speculative gap within the margin — and an
  id naming the features that made it, the same while they keep touching the same way. Four, because a
  face resting on a face touches at its corners; more are cut to the four that keep the deepest and
  cover the most area (`reduce`).
- **Rounded shapes meet by their cores** (`narrow/rounded.zig`): a sphere's point and a capsule's
  segment, their nearest points grown by the radii. Against a box, GJK's nearest points while the
  cores are apart; once a core is inside, the separating axes — the box's faces and, for a segment, its
  crossings with them. **Lying along something, a capsule touches at two points**: another capsule
  within 3°, at the ends of where they overlap; a box's face, at the ends of what of it is over the
  face, with the face's own normal — not GJK's, which a hair of rounding would tilt — so a capsule lying
  still stays still.
- **Boxes meet by separating axes** (`narrow/box_box.zig`): of the fifteen — each box's three face
  normals and the nine crossings of an edge of each — the one they overlap least along. **A face is
  preferred to a crossing** unless the crossing is shallower by 5 mm or a twentieth of the face's
  depth: a face's points hold a box still where an edge's one lets it rock, and two faces nearly flat
  on each other have crossings nearly along their normal. Along a face, the other box's face turned
  most against it is clipped to its four sides (`narrow/clip.zig`, Sutherland and Hodgman's), each
  vertex keeping the corner, or the edge and the side, it was made of — its id; along a crossing, the
  two edges' nearest points.

- **A mesh is met triangle by triangle** (`narrow/triangle.zig`, `mesh/contacts.zig`): the triangles
  whose leaves' boxes overlap the shape's, found through the baked tree on a stack of the format's
  `max_depth` (`mesh/tree.zig`, which casts rays through it too), each placed in the world by the
  mesh's affine placement — a mirror putting its corners and edges back round — and met from whichever
  side the shape's center is on: rounded shapes by their cores' nearest points, a capsule along the face
  at its two ends; a box by the thirteen separating axes, the face preferred as between two boxes.
- **An edge that is not real is read as the face**: a contact a triangle makes at such an edge, or at a
  corner between two, takes the triangle's normal, and a box's crossing with one is no axis — so a box
  slid over a floor's diagonal, or a capsule across a seam, meets a flat floor all the way. A real edge
  is met as itself: a sphere off a cube's edge is pushed along the line to its center.
- **One manifold per way a mesh pushes**, not one per mesh: triangles whose normals are within 2.6° of
  each other gather their points into one, cut to four, so a box over a seam keeps corners from both
  sides, and a box in the corner of a floor and a wall is pushed both ways — which one manifold of one
  normal could not say. At most six ways (`max_manifolds`), a room's corner being three. A point's id is
  its triangle's, mixed with what touched in it.

- **The broad phase is a dynamic tree, not 2D's sort and sweep** (`broad/DynamicTree.zig`,
  `broad/BroadPhase.zig`): a 3D level spreads over two axes, where sorting along one finds far too many
  candidates, and every query — a ray, a shape cast, a character's slide — wants a tree anyway. Box2D's:
  each leaf a body's box fattened by a margin, so a body moving within it costs nothing and one leaving it
  is re-placed where it adds least area; rotations keep it balanced. **Two trees**, the static bodies in
  one and the rest in the other, so a level's static bodies are never paired with each other. Pairs come
  out sorted by their bodies, the same whatever order the bodies were added in.
  - **Pairs are found by walking the trees against each other** (`DynamicTree.findOverlapsWithin`,
    `findOverlapsWith`): the moving tree against itself and against the static one, each subtree met
    with the subtrees it overlaps, the larger opened first — Bullet's tree-against-tree. Not a query from
    the root for each moving body, which visits a few hundred nodes each, scattered across memory: at
    16k bodies the walk takes a third of the time (`bench-physics`).
  - **Cost** (`zig build bench-physics --release=fast`, M4; spheres, capsules and turned boxes in a slab,
    their density constant): every body dynamic and drifting, a step at one sub-step takes 0.05 ms at
    256 bodies, 0.5 ms at 1k, 2.8 ms at 4k and 37 ms at 16k; asleep, 0.27 ms at 16k. Detection grows
    faster than the count from 4k up — at 16k the pairs take 7 ms still, and drifting bodies leaving
    their fat boxes 15 ms more to put back. What would change it when a game's scene needs it: the
    moving tree rebuilt by binned surface area each step rather than kept by insertion (Box2D v3), and
    pairs kept across steps with only the bodies that left their boxes looked for again (Box2D v2's move
    buffer). A ray costs 17 µs at 16k, a frame of 1024 ground rays 8.5 ms.

- **`Simulation(User)` is `physics2d`'s shape** (`simulation.zig`): bodies of a kind behind generational
  handles, each carrying the app's `User`; `addFromDesc` making an entity's `BodyDesc` a body under its
  world placement, the scale applied once, a mesh shape given its loaded triangles; `findContacts` and
  `predictContacts` — overlaps, and gaps the step's motion and the speculative margin reach — sorted by
  handle, sensors overlap only, layers both ways, a spinning body reaching as far as its farthest point
  turns; `step`, detection then `solve`. A static body that turns, a mesh on a body that moves or with
  no triangles, and a dynamic body with no mass are refused by name.
- **The solver is 2D's scheme in three dimensions** (`Simulation.solve`): sub-steps (4) of gravity,
  forces and damping, the last sub-step's impulses applied again, passes (2) of sequential impulses — a
  speculative point closing its gap and no more, a penetrating one pushed out softly at `push_rate`
  beyond `slop` — positions and turns integrated, kinematic bodies by their velocities too, and a relax
  pass without the push-out; then restitution against the speed each point hit at, in four passes, and
  static wins — contacts with a static body solved last in every pass, and what penetration is left in
  them removed at the end. Each point carried by its anchors as the bodies move and turn within the step,
  so contacts are detected once a step. 2D's `physics2d/` section has why each part is there.
  - **A body turns against its inertia in the world** (`Body.inverseInertia`): the collider's three
    principal moments turned by the body's and the collider's turn, `R·I⁻¹·Rᵀ`, worked out for each
    contact once a step. A turn is integrated as the quaternion of the spin (`Quat.integrate`). **No
    gyroscopic term**: a body spinning about anything but a principal axis keeps that spin rather than
    precessing — a thrown box tumbles a little too evenly — and the term, explicit, is a source of
    energy at large spins; a game that needs a spinning top waits for an implicit one.
  - **Friction is a contact's, at its patch, not its points'**: along two directions square to the
    normal at the middle of its points, their total held inside the circle the contact's whole normal
    impulse allows, and a twist about the normal held within it at the points' mean distance from the
    middle (PhysX's patch friction). Not each point's own friction, solved one after another: a face's
    corners then share the friction unevenly however many passes run, and a box dropped flat leaves the
    floor spinning about the vertical. A one-point contact — a ball — is friction at its point, and no
    twist.
  - **A face's normal impulses are solved point by point**, unlike 2D's block solver for its two — four
    points make a problem of four — and **each step starts from what the last ended with**
    (`Simulation.kept`): every point's push, keyed by its two bodies and the features that made it
    (`Manifold.Point.id`), its contact's friction as a vector in the world and its twist. Starting from
    nothing, the first point solved has its way each step and a stack leans that way: five boxes high,
    its top drifts two centimeters in ten seconds and settles twice as deep; started from the last
    step's answer, it holds within a few millimeters. Kept as a rate — newtons, not newton-seconds — so
    a step of another length or another count of sub-steps starts from the same push, and before
    restitution, the push that holds the contact rather than its bounce. Rebuilt from each step's
    contacts, so a contact that ended, or a body removed, keeps nothing. Unlike 2D, which keeps
    impulses within a step only: there two points solved together hold a stack, here they do not.
    A tall stack still wanders a centimeter or so over half a minute; solving a face's points together
    is the change if a game's stack needs it stiller.
- **Islands sleep** (`Simulation.fallAsleep`, `sleep_test.zig`): each step, the dynamic bodies the
  solved contacts join are an island, found by union and find, and one whose every body has moved slower
  than `sleep_linear_speed` and `sleep_angular_speed` for `sleep_after` — and that touches no moving
  kinematic body — falls asleep together: stopped, and moved into the broad phase's static tree, so a
  sleeping body pairs with nothing but what moves, and costs no detection, solving or integration; a
  settled pile's step finds no contact at all. Box2D's rule, its numbers too.
  - **What wakes an island**: a force, an impulse, `setTransform` putting a body somewhere else — the
    world writes each body's own place back every step, so a move to where it is wakes nothing — a
    velocity or push given a sleeping body by hand, `moveAndSlide`'s push, `wake`, a body removed from
    under it or beside it, and contact with something moving of itself: an awake dynamic body, or a
    kinematic one with a speed. Not a kinematic body standing still — a character on a crate — which
    `moveAndSlide` leaves at no velocity, and which with a sleeping body is no contact for the solver.
  - **Detection runs again the step something wakes**, so the woken island's own contacts, which no
    tree held while it slept, are met the same step: a stack woken by a ball does not drop a step's fall
    into the floor first — nearly 2 mm for a crate, against a few hundredths of one.
  - **Contacts kept across steps are not kept asleep**: a woken island starts its pushes from nothing,
    and its first step back settles a few hundredths of a millimeter.
- **Two kinds of test, as in 2D.** `dynamics_test.zig` derives its expectations by hand — Euler's
  free fall, friction's stopping distance, elastic exchange, an off-center impulse's spin through the
  inertia turned into the world, a ball rolling at five sevenths of g sin θ, a box tipped onto its
  corner coming to rest flat, a stack of five standing. `invariants_test.zig` covers what nobody thought
  of: seeded scenes — a floor of a collision mesh tiled into cells, four walls, a pile of boxes, balls
  and capsules at random turns, one to eight sub-steps, a kinematic player under random input — checked
  every frame for non-finite values, a body through the floor or a wall, an overlap deeper than a
  quarter meter, resting depth once settled, and a bit-identical replay. `zig build test` runs eight
  fixed seeds, since each is a few hundred frames of a pile in a debug build; the seed is the scene's
  only input, and its fuzz test lets `--fuzz` search the rest.
- **Every query goes through the broad phase's trees**: a ray down both, a nearer hit cutting the rest;
  a shape cast, a point and a box by what the trees find near them, then each body exactly. Results in
  handle order, a tie at one fraction to the lower handle, as in 2D.
- **A ray meets each shape exactly; a shape cast advances conservatively** (`casts.zig`): GJK's distance
  between the cores less their radii, divided by how fast the motion closes it, until within a tenth of
  a millimeter — one method for every pair of convex shapes, a mesh's triangles among them, never past
  the hit. Starting inside is a hit at 0, the narrow phase's way out its normal.

- **`moveAndSlide` is the character controller, push-out as 2D's is**: the motion cut into steps no
  longer than half the body's thinnest, the body pushed out of whatever it overlaps along the narrow
  phase's normal after each, and each surface's share of the motion left and of the velocity taken away
  — floor, wall or ceiling by its normal against `up`. Not built on casts, which would make the slide
  stop short of a surface by the casts' tolerance and catch on every seam the narrow phase's edge rule
  smooths. Its own velocity is left at zero, as in 2D. **A dynamic body blocks it and is pushed only by
  velocity**, as in 2D: walked or jumped into from the side or below, it is handed the mover's speed
  along the normal for the next step to move it by, and takes none of the mover's away; stood on, never.
- **Two things 3D walkers need that 2D's do not, both by casts**: **a step up** (`step_height`) — a
  wall met while walking is climbed when, lifted by the step height, the body can go forward until its
  middle is a quarter of its thinnest past the wall's face, then down onto something a ray straight
  down from its middle finds a floor; not the landing's normal, which a round bottom resting on a
  ledge's lip tilts enough to pass. A ledge lower than a capsule's radius it rides over by its own
  roundness. And **a snap down** (`snap_distance`) — not moving up and on no floor after the slide, it
  is put on a floor within the distance below, so it walks down a ramp or stairs rather than skipping
  off them. Both off at 0.
- **A cast touching something is met only moving into it** (`casts.zig`): so a body resting on a floor
  casts up and across off it freely, which the step up relies on; overlapping by more than the
  tolerance is a hit at 0 whatever the direction.

- **The debug view is physics' own, drawn through a drawer it declares** (`DebugDrawer`, `debug_draw.zig`),
  as 2D's is: batches of segments, a color each, so the indirect call is paid once an outline — every
  collider's wire outline, those touching outlined again, each touching point's normal. `World3D.drawDebug`
  fills it with its renderer's `drawLines`. The outlines are `Placed.outline`, so a debug view and an
  editor trace what the narrow phase tests — **but a mesh of more than `outline_mesh_triangles` by its
  bounds**, carried by its placement: a scanned level's every edge, built and drawn each frame, takes
  the frame, holds gigabytes of segments and lines, and draws a solid mass in which no edge reads.

## Tilemaps: `renderer2d/tilemap/` and `physics2d/tilemap/`

- **A tilemap is two components, one per system that consumes it** (root `CLAUDE.md`, Structure): the
  renderer's `renderer2d.tilemap.Tilemap` (which map an entity draws) and physics'
  `physics2d.tilemap.TilemapCollider` (which map's solid cells it collides as, on what layers, with what
  friction). Each lives under its system. What both need comes from below: the map from the `tilemap`
  asset, its cell size from the map's own file (`cell_size`), and where a cell is from `math.Grid`. The
  two name one map as a rule, which an editor sets together; an entity may have either alone — the
  platformer's foreground grass draws and has no collider — and they may name different maps, a
  simplified collision map behind a detailed drawn one.
- **A ground of many tiles is one entity**, whose cells live in a `tilemap` asset
  (`src/assets/format/Tilemap.zig`). One thing to select, move and delete; one place the tiles live,
  which a tile brush writes. Inline in the scene, hundreds of cells would bury every other change in a
  diff, and two scenes sharing a ground would hold two copies.
  - The entity's world placement puts the **center of the top-left cell**: its grid is
    `math.Grid{ .placement = world, .pitch = map.cell_size }`, cell `(x, y)` at `(x, -y) · cell_size`, scaled and turned with
    it — row 0 at the top, the file's order. The scale stretches the grid, its tiles (each palette
    entry is resolved at the map's scale) and its bodies alike. Both halves take that `math.Grid` rather
    than a transform, so physics names no scene type.
- **Where a cell is, is `math.Grid`'s**: `cellToWorld`, its inverse `worldToCell`, `cellAt` (the tile
  under the player, under a brush's cursor) and `bounds` (the rectangle the whole map covers, empty
  cells included, as a unit-quad transform), through a moved, turned, scaled or flipped map. Drawing,
  collision, a brush and an app all place cells, so the grid is the maths below them, answered once,
  not the tilemap file's.
- **`physics2d.tilemap.mergeSolidCells` merges solid cells into rectangles covering each exactly
  once**: the widest run along a row, extended down while the rows below match. Not minimal (that is
  hard in general), but exact, deterministic, and one box for a flat floor however long. Not a body
  per tile, which puts a seam between every pair for a sliding body to catch on; merging removes them
  at the source, and the narrow phase's internal-face culling still covers seams between separate bodies,
  such as two tilemaps side by side.
  - Tested by painting the rectangles and checking every solid cell is covered once and nothing else
    is — on fixed maps and 200 random ones — rather than by restating the algorithm.
- **Only cells that collide alike merge (`Tile.collidesLike`), and only along an axis their colliders
  fill.** A side inset leaves a gap between neighbors that one wide box would close; a top or bottom
  inset a gap between rows. One-way cells never merge downward even without an inset: stacked one-way
  rows are separate ledges, each passable from below, where one tall one-way box would let a body up
  through the lower and stand it on the upper. So a plank row is one box and two plank rows two. The
  whole-cell one-way case has a test of its own (`"whole one-way cells merge along a row but never
  down"`), since a plank's inset already stops it merging down.
- **`physics2d.tilemap.describeBodies` describes the boxes; `addBodies` adds them.** One static box per
  rectangle, inset and one-way as its tiles are, every body carrying the app's `user` so a contact
  names the tilemap's entity, its layer, mask and friction the collider component's.
  `describeBodies` is separate so an editor outlines exactly what physics collides with. Its
  collider is in the map's own frame and unscaled; `addFromDesc` applies the grid's scale and turn
  as for any entity.
- **`renderer2d.tilemap.buildQuads`** resolves each palette entry once through an `AssetSet` and places
  a copy per cell — one lookup per tile kind rather than per cell, and an unknown sprite name logged
  once. Tiles are drawn at their atlas's scale (`pixels_per_unit`), like every other sprite, and behind
  whatever stands at their depth (`backdrop_sort_order`, the sprite pass's sort key). The quads are
  live data: the app keeps them and draws them each frame. `tileQuads` is its device-free half, which
  the unit tests drive.
- **Helpers by the rule above**: every tiled game writes these, and getting them wrong fails quietly.
  What the tilemap *means* — that the ground kills nothing and stops everything — is still the app's.

## Authored storage: `scene/storage/`

**An authored entity is a uuid plus components, at most one of each type.**
`storage.Store(Components, Settings, format)` holds them for a component set given as a struct type — field name for the key on disk and in every
call (`get(id, .transform)`), field type for the component. **The set a scene asset holds is the
engine's, `scene2d.Components`** (`scene/`, below); `scene/storage/` is the storage and the format,
generic so its rules are tested on sets of their own (`store_test.zig`), and below the systems, none
of which imports it — `scene/` names the systems' components. "Entities" here are always
**authored** ones; there are two kinds, and `engine.scene.storage` knows only the first:

- **Authored** — the components: plain data, what a level file holds and what an editor edits.
- **Live** — whatever the app works with: a fat struct, pointers, handles into systems, caches, its
  own layout, and what each entity *means* to it. The engine never sees it. Live entities are
  `engine.World2D`'s, opt-in (`world2d/`, below), or the app's own.

- **Components, because an editor has to know what things *are*.** Gizmos, color pickers and tile
  brushes each need to recognize a *kind* of data — a transform to put a gizmo on, a color to pick,
  a tilemap to paint — and a component type is that kind, where a fat struct offers only field names
  to guess from. The editor knows each by type, and since the set is the engine's, by name too.
  - **It is not a runtime ECS**, deliberately: no systems, no archetypes, no iteration order anyone
    depends on beyond uuid order. `engine.World2D` builds its live entities from it; an app wanting
    an ECS at run time builds that from the components the same way.
  - **One of each type per entity.** Two sprites on one entity raise "which one does the gizmo move",
    and the answer is two entities. The case that looks like it needs many — a ground of hundreds of
    tiles — is one entity with a `Tilemap` and a `TilemapCollider` (below).
  - **A struct of components rather than a list of types**: the names on disk are chosen, not derived
    from type names a rename would change, and one comptime type drives storage, the file format and
    the editor.
- **Storage is an entity set plus one sparse `ArrayHashMap` per component type**, keyed by uuid:
  a hash lookup for a query or an editor, dense slices for walking one type (`all`). The entity set
  is separate because an entity with no components is still an entity — an editor creates one empty
  and adds to it.
- **`Store.Entity` is the whole entity as one value** — a generated struct with a `?T` per
  component. `entity(id)` reads it, `put` adds one, `replace` makes an existing entity exactly it. It
  is what an undo snapshot or a clipboard holds, and how tests build entities; copying it is a
  `memcpy`, because components are plain data.
- **`query(&.{ .transform, .sprite })`** yields the uuid and a pointer to each named component, for
  every entity that has all of them. It walks the first named component's map and looks the rest up —
  enough for authored data, which is walked at load and by an editor per frame.
  - **`constQuery` is the same walk through a `*const Store`**, yielding `*const` components — what an
    app builds its live world with, from a scene it loaded and keeps nothing pointing into. One
    implementation serves both, differing only in the pointer types, so the query tests cover it;
    single lookups need nothing extra, since `entity(uuid)` is already const and returns every
    component at once.
  - **A scene is kept in uuid order — the order `save` writes — however its entities and components
    were added.** Every insertion that lands out of order re-sorts that map (`keepSorted`); a file
    loads in order already, so loading never does, and authored scenes are small enough to afford a
    sort on an edit. The order matters because an app creating live entities as it walks inherits it,
    and the sprite pass's stable sort makes it the tie-break between quads equal in depth and
    `sort_order`. One order everywhere, rather than insertion order converted at some edge, means a
    scene in memory and the same scene saved and loaded walk alike — so an editor's view and its play
    session stack equal-depth sprites alike, and play needs no save→parse round trip for its order.
    The test adds out of order through `put`, `add` and `replace`, each checked on its own, since a
    later `replace` re-sorting a map would hide a missing re-sort in `add`.
- **`insertCopies` adds copies of a set of entities under fresh uuids** — a group copied by an app, a
  paste, a duplicate — and remaps references *within* the set to the copies, leaving references to
  anything outside it alone: a copied door still opens the switch it was wired to unless the switch
  was copied with it. All or nothing. The remap is `values.remapEntityUuids`, a walk over the same
  type vocabulary as the serializer.
- **`storage.makeDefault` is a walk over authored values, beside `eql`**: a starting value for a
  component added at run time or a union variant switched to (each field's own default, the first
  variant — `std.mem.zeroes` refuses a tagged union).
- **Editor-only walks stay in the editor**, by the shared-library rule (root `CLAUDE.md`): handing play
  only a scene that can be saved, and carrying one edit across a multi-selection leaf by leaf, are
  editor behavior, however much they look like "a walk over authored values".
- **`storage.eql` compares authored values; `std.meta.eql` cannot.** It compares every byte, and a
  `BoundedString`'s unused tail is `undefined`, so two names reading the same text could compare
  unequal — a change check, an editor's undo among them, would see an edit where there was none.
  `eql` compares live contents only and walks into containers, since `BoundedArray.eql` compares its
  items byte-wise too.
- **The engine's standard components each belong to the system that consumes them** (root
  `CLAUDE.md`, Structure); `scene/` holds the one no system consumes, the tag. They are: the
  `transform`, a `math.Transform2D` (`position` with `z` as depth, `rotation`, and `scale` per axis —
  applied to what the entity draws and collides with, negative to flip; a file without it loads at
  `{1, 1}`), `scene.Tag` (what code finds the entity by — see `scene/`), `renderer2d.sprite.Sprite` (a
  source — an atlas sprite by `SpriteRef`, or a whole texture — and a `Color` tint, placed by the
  transform: the art's size is its asset's `pixels_per_unit`, the entity's `scale` on top of it), `animation.Animation` (its animator asset),
  `physics2d.BodyDesc` (physics' section), a tilemap's two — `renderer2d.tilemap.Tilemap` and
  `physics2d.tilemap.TilemapCollider` (below) — `renderer2d.text.Text`, `renderer2d.shape.Shape` and the
  light's two,
  `renderer2d.light.Light` and `Environment`.
  - **Scale is the entity's own, beside two sizes that are not.** A sprite's size is its art (an
    atlas's `pixels_per_unit`) and a collider's its own `size` or `radius`; scale is a third thing, an authored
    choice about one entity, which an editor's scale handle has to land in. It flips with sign: a
    sprite mirrors, its trim offset with it (`Atlas.Sprite.transform` scales the offset by the base's
    signed scale), and a tilemap mirrors its grid.
- **Components are placed by their entity's world placement, never by its own `transform`.** An
  entity's `transform` is relative to its parent, or to the world when it has none; where that puts it
  in the world is computed (`scene.Hierarchy.world`) and never stored. Both are `math.Transform2D`:
  every component's `placeAt(world)` — `Sprite`, `Text`, `Shape`, `Light`, `SceneCamera` — and a
  tilemap's `math.Grid` take the world one, and the parameter's name and doc say so.
  - **One type, not one per meaning.** A `WorldTransform` beside the authored one would make handing a
    child's own transform to `placeAt` a compile error — but the mistake shows itself the first time
    it runs, a child drawn at its offset from the world's origin, and the type costs a copied struct
    and a conversion at every boundary. What a value is relative to is said by whoever holds it, as
    Godot's `transform` and `global_transform`, both `Transform2D`, do (root `CLAUDE.md`, Design
    principles: the engine exposes few types).
  - **Physics keeps its own vocabulary.** `BodyDesc.placeAt` and `Simulation.addFromDesc` take a position,
    a turn and a scale, because a body is placed anywhere: a merged rectangle of tiles, a projectile.
    Physics knows nothing of entities. Whoever adds an entity's body reads them from its world
    placement.
- **A scene reaches the app as an asset, as bytes.** Registered with
  `egg9 build . asset-reg -- add --scene=scenes/level.json`, loaded with `assets.loadScene(handle)`, and
  turned into components with `scene2d.Scene2D.parse(gpa, assets.sceneBytes(handle).?, &diag)` —
  `parse` is `load` over a fixed reader, and the result borrows nothing from the bytes. As bytes
  because `core.Assets` sits below the engine and cannot name its types (`src/core/CLAUDE.md`,
  `assets/`). `engine.scene2d.load` is the one call on top (the helpers section above, and `scene/`
  below).
- **A store is of one kind of scene** (`Store(Components, Settings, format)`, `asset.scene.Format`): it
  writes its kind's `"format"` and refuses the other kind's file by name (`error.SceneOfAnotherKind`).
- **Format version 2**: `{"uuid": …, "components": {"transform": {…}, "sprite": {…}}}`. A file of
  another version is rejected with `SceneVersionUnsupported`; it is not read as components.
- **Entities are written sorted by uuid, and each entity's components in `Components`' declaration
  order**, so an unchanged scene saves to the same bytes whatever order things were added in, and a
  diff shows only what an edit touched.
- **Authored and live are two types, not one with transient fields.** One struct that is both the
  file and the live entity needs a handle↔uuid translation threaded through the serializer, a uuid
  side table in the store and a two-pass load to keep in-play state in it. Two types are Handmade
  Hero's stored/sim entity design: compact stored entities, unpacked into the form the frame works
  on, references remapped on the way.
- **Authored references are `EntityUuid`, in memory as well as on disk.** A uuid serializes as
  itself, so the serializer translates nothing, and it is what an editor needs anyway: stable across
  save, load, copy-paste, undo and prefab overrides. Live references are handles
  (`SlotHandle(.entity)`), and the two being different types is what makes mixing them a compile
  error.
- **A live handle in authored data is a compile error, by the handle's own declaration.** A type with
  `pub const live_only` — the sentence saying why — is refused wherever it sits, JSON hooks or not:
  `SlotHandle` declares it (live entities, physics bodies), `DistinctInt` too (every GPU and window
  handle), and an app may mark its own types. `components.aim.owner:
  slot_map.SlotHandle(.entity) cannot be saved in a scene — a handle into one process's
  SlotMap(.entity, …); authored data refers to entities by EntityUuid…`. Without it a handle would
  serialize silently as `{ index, generation }`. A declaration on the type, not a list of handle
  types the serializer compares against: a list would let every unlisted handle through and have the
  serializer importing whatever defines them.
- **Building the live world is the app's choice, and the engine spawns nothing behind its back.**
  The common case is `engine.World2D` (`world2d/`, below), which an app opts into: it spawns a scene's
  entities into the systems. The one subtle part — reserve a live slot for every entity before
  building any, so a reference may point at an entity later in the file — is what `World2D.init` does.
  The `src/runtime/` module plays no part either way.
- **A uuid reference that names nothing is found by whoever resolves it**: the app while building its
  live world, or an editor when an entity is deleted. `save` and `load` do not check, and cannot: a
  reference may legitimately point outside the file once scenes link to each other.
- **`load` returns a new `Store`**, so a failed load returns an error and nothing else; the testing
  allocator's leak check is what proves the partly built scene is freed.
- **Fields and components are matched by name, so the components can evolve under existing
  files.** A field the file lacks takes its default, or fails with `error.MissingField`; a field or a
  whole component the set does not have is ignored, because refusing it would turn every removal into
  a migration. A union variant the type does not have is an error — there is nothing to fall back to.
- **Numbers are parsed in the field's own type.** `load` asks `std.json` to keep numbers as text
  (`parse_numbers = false`), so an `f32` is parsed as an `f32` and a `u64` as a `u64`, never through
  an `f64`. Floats are *written* with `{d}` in their own width for the same reason.
- **`Diagnostics` exists because a Zig error carries no payload.** It records the innermost failing
  path (`components.door.opens`) and the entity's uuid. Not a log line at the failure, because an
  `.err` log fails the very tests that check those errors.
- **Unsupported types are compile errors naming the field path, raised where `Store(Components, Settings, format)` is
  made**, not silent skips and not at the first `save`: live handles, pointers and slices, untagged
  unions, non-exhaustive enums, tuples, and a type with only one of `jsonStringify` and
  `jsonParseFromValue` (the writer keys on one, the reader on the other). **One comptime walk,
  `serialize.findUnsupportedReason`, returns the sentence or `null`**, rather than compile errors spread
  through the writer and the reader: a test cannot expect a compile error, but it can check a
  returned sentence, so each rule has a unit test. The writer and the reader raise the same sentence
  for a type that skipped the walk.
- **Pointers and slices are rejected for good, and the error says what to use instead:**
  `components.owner: *u32 cannot be saved in a scene — for owned data use BoundedString(N) or
  BoundedArray(T, N); to refer to an entity use EntityUuid, to an asset an asset handle; in-play
  state belongs in the app's live entity type`.
  - **A pointer is an address, meaningless on disk**, and every legitimate reference already has a
    type that serializes: `EntityUuid` for entities, asset handles for assets.
  - **Not an owned slice for strings**, though it is the convenient answer: it gives a component
    ownership semantics — copying it makes two owners of the same bytes, every edit has to go through
    an allocator, and every destroy path has to remember a free.
  - **Strings and short lists are `BoundedString(N)` / `BoundedArray(T, N)`** (`src/utils/bounded.zig`,
    `engine.utils.BoundedString`/`engine.utils.BoundedArray`), stored inline so a component stays a
    plain value. Overflow is `error.CapacityExceeded`, never truncation: cutting text at a byte limit
    can split a UTF-8 character.
  - The serializer recognizes both by **type identity**, ahead of the `jsonStringify` check, and the
    containers deliberately have no `jsonStringify` of their own: their elements are walked by the
    scene code, so every rule — the live-handle guard included — applies inside one too. A
    `BoundedString` must be valid UTF-8 to save (`error.InvalidUtf8`).
  - **Their unused tail is `undefined`, so compare with `eql`, not `==`.**
  - **Long text — dialogue, anything translated — belongs in assets**, referenced by handle, not in
    components; so does bulk data, which is why a tilemap's cells are an asset.

## scene/ and scene2d/

**`scene/` is what every kind of scene shares, generic over a kind's components**: the storage
(above), the `Tag`, the tag rules (`findTagConflicts`, `findTagOwner`, `findUntagged`, and
`checkTagComponent`, which each kind states for its set, since the build reads every scene file's
tags under one key) and the hierarchy (`Hierarchy(Authored)`, over the set's transform, by its
`compose`). Each takes its set's type: `scene.Hierarchy(scene2d.Scene2D)`. **`scene2d/` is everything
only a 2D scene has**: its components and settings, its loading, prefabs and overrides — prefabs are
2D-only until another kind needs them — the screen layer's rules, its drawn bounds and the animator
file.
- **Not a 2D type every kind reuses**, because the transform differs by kind, and a component set
  naming the 2D systems would put them under a 3D scene; nor each kind's own copy of the hierarchy and
  the tag rules, which would drift.

**`scene3d/` is a 3D scene**: its set (`Components` — `tag`, `parent`, `transform` a
`math.Transform3D`, `mesh`, `light`, `camera`, `body` 3D physics' `BodyDesc`), its settings
(`Settings` — the environment, the clear color, gravity, the starting camera), `Scene3D =
Store(Components, Settings, .scene3d)`, and its load with the rules a 3D scene keeps (`check`):
every entity tagged and placed, parents naming entities with no cycle, a starting camera that is one,
one directional light at most — the renderer shades by one sun — every rotation unit length, since a
quaternion that is not stretches what it turns, and no body the simulation would refuse, asked of
physics itself (`physics3d.BodyDesc.check`): a mesh shape that moves, a static body that turns, a dynamic
one with no mass. A tag two
entities share is the build's to refuse, as for a 2D scene. **No prefabs yet**: 2D's are a resolution
over 2D's components, and a 3D one waits for a scene to need it.
- **What a scene needs loaded is listed once for every kind** (`scene/dependencies.zig`): each kind
  names the components that load nothing, a compile-time check holds every other to its `listAssets`,
  and one walk finds them — `scene2d.findAssets`, `scene3d.findAssets`.

**A scene holds the engine's components and nothing else** (`scene2d/Components.zig`: `tag`, `parent`,
`prefab`, `override_entry`, `transform`, `sprite`, `animation`, `body`, `tilemap`, `tilemap_collider`,
`text`, `shape`, `light`, `camera`, `screen_anchor`, and `game`, which holds the game's), **and its settings** (`scene2d/Settings.zig`), and
`scene2d.Scene2D` is `storage.Store` of exactly those: a scene asset deserialized, what its file holds,
and what `scene2d.load` returns — checked, its prefab instances made whole. **`scene2d/` is the
authored side, and only that**: it names the systems' component types, the vocabulary its file is written in,
and never a running system. What runs is `engine.World2D` (`world2d/`, below), or an app's own.

- **The scene is the asset, the world is what runs.** One type holding both the deserialized file and
  the systems it is spawned into would be two roles — the authored side importing every system — and
  the app would reach the systems through the asset. So the word "scene" means the asset, everywhere:
  a `scene2d.Scene2D` is loaded, edited, saved, and spawned into an `engine.World2D`.

- **Settings are what a scene has exactly one of; entities what is placed in the world.** The
  environment, the clear color, the backdrops (background layers, farthest first), gravity and the
  starting camera are the file's `settings` block, written before the entities and only when not all
  default; each part is the system's that uses it, as a component is. One by construction, so two
  cannot compete — as two `environment` components did, the first in uuid order silently winning. A
  prefab is entities, not a scene: it holds none (`error.PrefabWithSettings`).
  - **Cameras are entities** (`camera`, `camera.SceneCamera`): placed by their transform, as many as a
    scene wants, the settings naming the one it starts with (`Settings.camera`, `Settings.check`,
    `error.CameraUnknown` at load). How a camera moves is the app's, through the camera API, never
    scene data.
  - **No format version marks the block** while the engine is in development: a file older than it
    reads with default settings, and a component key the set does not have is
    dropped as any unknown key is.

- **Not a set each app declares**, because then no tool could read a scene without the game's code,
  an editor would need a per-game contract to find the engine's components among the game's, and a
  file's `"role": "coin"` would mean nothing on its own. A scene says what is there and the app says
  what it means: a coin is a transform, a sprite and a body, and what touching it does is game code —
  like an ECS, where the engine's data is general and the logic is the app's.
- **A game's own components ride in one engine component, `game`** (`scene/GameComponents.zig`):
  JSON keyed by each component's name, opaque to the engine, every tool and the editor, which are built
  without the game. That keeps the rule above: a scene is read, copied, checked and saved with no
  game's code, and the game reads its components typed in its live world (`World2D.With`, its
  section).
  - **Kept as read**: each component's JSON — its key order, its numbers' text — stored and written
    back unchanged, so a field the game added since the engine last saw the file, or one the editor
    has no widget for, survives every load and save.
  - **Inline, compact, at most `capacity` bytes** (1024), past which a change is
    `error.CapacityExceeded`, never cut short: the bounded-string rule (`storage/`'s), so the component
    stays plain data — copied by a `memcpy` into an undo snapshot, a clipboard or an instance — and
    equal byte for byte when it holds the same text. Bulk data is an asset's, as a map's cells are.
  - **A prefab's instance overrides it one game component at a time** (`GameComponents.merge`, in
    `putOver`): an instance's `health` replaces the prefab's `health` whole and leaves its `node` the
    prefab's, as each engine component is replaced whole. One `game` overridden whole would freeze
    every game component of the instance for one changed. So `resolve`, `override` and `putOver`
    return `GameComponents.Error`: the merge can outgrow the capacity.
  - **A reference to another entity is its `EntityUuid`, a string in the JSON**, and copies under
    fresh uuids (`insertCopies`) remap every such string naming a copied entity, as the engine's own
    references are (`values.remapEntityUuids` asks a leaf with a `remapEntityUuids` of its own). The
    live world hands the game the uuid; `findByUuid` is its `Id`.
- **The set names every system's components, so it sits above them**, a directory of its own — not
  in `storage/`, generic over any set and below the systems, nor at the root, which re-exports and does
  not define. Each component still lives with the system that consumes it.
- **An entity's tag is what the app finds it by**, as it finds assets, and what an editor lists it
  by: unique within its scene, never empty, and on every entity of a scene (`scene.Tag`). The build
  generates `asset_names.<scene>_entities.<tag>`, each an `asset.EntityUuid`
  (`src/tools/asset_registry/CLAUDE.md`), so retagging an entity breaks the build of the code that
  named it rather than losing it at run time.
  - **`findTagConflicts` applies the rule to a scene in memory** — what a tool checks before writing a
    scene the build would refuse — through `asset.scene.findTagConflicts`, the one statement of it,
    which the build applies to the file; **`findTagOwner`** is whose a tag is, for a tool about to give
    it to another entity. An empty tag is refused where text becomes a tag and back: `storage.Store`
    reads and writes the tag key (`asset.scene.tag_component`) and fails with `error.TagEmpty` there.
    A compile-time check in `scene/tags.zig` pins that key to the `Tag` component, so the
    build reads tags under the right key.
  - **Every entity has one, and the tag is its name.** Not a separate display name beside it: that is
    two names for one entity, one of which code cannot find it by. A scene with an untagged entity
    fails the build (`asset.scene.readEntityTags`, `error.EntityUntagged`) and `scene2d.load`, and
    `findUntagged` is what a tool checks before saving. A prefab's root has none — its instances have
    their own — and an override entry, being no entity of its own, none either.
- **Every entity of a scene has a transform**, as it has a tag: every entity is somewhere, and an
  entity without one draws nothing while a sprite or a light on it can say only that it has no
  transform. `findUntransformed` is the rule; `scene2d.load` refuses a scene breaking it
  (`error.EntityUntransformed`) and a tool checks before saving. A prefab's root has none — each
  instance supplies its place — and `Hierarchy` still places a transformless entity at its parent's
  origin rather than failing, for a scene not yet checked.
- **An entity may have a parent (`parent`, an `EntityUuid`), and its `transform` is then relative to
  the parent's world placement** — position, turn, scale and depth, so a child keeps its depth
  relative to its parent. Without one, the transform is relative to the world.
  - **A relation, not a scene graph.** The root `CLAUDE.md`'s "avoid scene-graph complexity" is kept:
    nothing owns an entity, nothing traverses the scene each frame on the engine's behalf, and a
    scene holds only each child's one uuid. `scene.Hierarchy` is computed from it by whoever needs
    world placements: each entity's, its children, a parent-first order (each
    entity's descendants the run after it), `isAncestor`. An app builds one when it builds its live
    world, an editor each frame.
  - **The parent is on the child — one uuid, and the children derived.** A children list on the
    parent would be a second statement of the same relation: a reparent would edit three entities,
    and a child copied without its parent would leave a stale entry in another. With the uuid on the
    child, `insertCopies` keeps a copied group's structure by its existing remap, and an editor's
    undo, diffing the scene, sees a reparent as one entity's edit.
  - **Composition is `math.Transform2D.compose`**, exact whenever the result has no skew: a uniform
    parent, or a child turned by a multiple of a quarter. Otherwise the skew is dropped, the same
    limit a quad's `Transform2D` has. Turns add, so a child turned past a circle stays so.
  - **A parent naming nothing, or a cycle, is `BrokenParent`'s to decide**: `.fail` for a load
    (`error.ParentUnknown`, `error.ParentCycle`), `.as_root` for an editor drawing a scene whatever
    else is wrong, with each such entity listed in `broken`. `scene2d.load` checks it, so a game's load
    fails on a bad file rather than placing it wrongly.
  - **Bodies: a body is placed at its entity's world placement when it is added.** A dynamic body is
    physics' from then on; only a kinematic or a static body follows a moving parent, moved by the
    app. Following is the live world's, as building it is: `World2D.place` keeps each child's own transform and places it again on its parent's after whatever moves the
    parent, and leaves a child with a dynamic body where physics put it.
  - **A prefab's root has no parent**, and `resolve` never takes one: where an instance is placed is
    the instance's own, as its tag is.
- **App data that differs per entity is app code keyed by tag** — the saw's spin speed in the
  platformer example. A kind of entity the app knows without naming each one is a prefab's
  instances, below.
- **A prefab is a tree of entities without a place, as an asset** (`src/assets/CLAUDE.md`: a scene
  file, `parsePrefab`, `checkPrefab`): a **root** — no tag, transform, parent or prefab — and the
  **prefab's entities** under it, each with a parent in the file and a tag, its name in the prefab.
  **An instance is an entity of a scene naming it** (`prefab: asset.PrefabHandle`), with its place and
  its overrides, and resolving it puts an entity of the scene under it for each of the prefab's.
  - **A prefab's entity and a scene's are typed apart.** In its file a prefab's entity is keyed by an
    `EntityUuid`, as any file's is; named from outside — an override entry's path, the generated
    `<prefab>_entities` — it is a `PrefabEntityUuid`, and with its prefab an `asset.PrefabEntity`. No
    scene holds an entity under that uuid, so handing one to a scene lookup is a compile error rather
    than a miss; `Uuid.as` is where a file's key is read as the prefab's, and back.
  - **An instance's entities are made, never stored**: the one a prefab entity `e` makes in an instance
    `i` has the uuid `Uuid.derive(i, e)` (`deriveInstanceEntity`; through nested instances, once per
    prefab, `deriveNestedInstanceEntity`) — the same on every load and every frame, distinct per
    instance — its parent mapped the same way, and no tag, since the prefab
    entity's name repeats in every instance. A game finds one through its instance:
    `Hierarchy.children`, or `findInstanceEntity` with the generated name, which refuses an instance of
    another prefab (`error.InstanceOfAnotherPrefab`). The prefab's handle is not in the hash: the
    entity's uuid is unique already, and leaving it out keeps every derived uuid stable. Not a uuid
    stored per instance entity, which would put every prefab edit's new entities into every scene
    file.
  - **Nesting: one of a prefab's entities may be an instance of another prefab**, resolved in turn beneath it, its
    own components overriding that prefab's root — so a torch edited once changes every lamp's torch.
    A prefab that includes itself is `error.PrefabCycle`, deeper than `OverrideEntry.max_depth` is
    `error.PrefabTooDeep`, and a root naming a prefab would be a variant, not built
    (`error.PrefabVariant`).
  - **Overrides of an instance's entities are override entries** (`scene2d/OverrideEntry.zig`): an
    authored entity of the file holding the instance — a scene, or a prefab nesting one — naming the
    instance and the prefab entities down to the entity, with the components it overrides, whole. They
    refer only to authored uuids, so `insertCopies` copies them with their instance and nothing
    special; they hold only what an override may replace (`isOverridable`, `checkOverrides`) — no tag,
    parent or prefab, since an entity's place in the tree is its prefab's — and so there are no
    structural overrides: no entity added, removed or reparented in one instance. Each file's entries
    are applied after everything its prefabs made, so a scene's beats a prefab's, which beats the one
    it nests. One that names nothing — a prefab changed under it — is skipped and reported
    (`Resolution.stale`), a warning at load, never an error: a prefab edit does not break a level.
    **`OverrideEntry`, not "instance entity"**: that names the entity an instance makes
    (`deriveInstanceEntity`, `findInstanceEntity`), which an entry overrides and is not.
  - **Overrides are whole components.** Each component is the instance's own if it has one, else the
    prefab's root's — except what is not overridable (`isOverridable`): `tag`, being one entity's,
    `parent`, being where the instance is, `prefab` itself and `override_entry`. `isOverridable` is the
    one statement of which; `resolve` and an entry's application share one merge over it. Not per-field overrides (one tint on one coin, the rest following the
    prefab), which is what Unity does at the cost of diffing against the prefab on save and field
    paths in the file. Whole components are simple to save and to explain; a changed sprite field
    freezes the sprite, which the editor's "Revert to prefab" undoes.
  - **The engine resolves at load** (`scene2d.load`): each instance handed over whole, still naming its
    prefab, so the game finds every coin by `entity.prefab`/`findInstances` without naming one.
    Nothing is spawned: `resolve` completes authored data, and what an entity becomes is the app's
    world-building. Named `resolve`, not `instantiate`, because nothing live is made. The alternative
    — the app merging instances itself — would have every app write the same merge.
  - **What is on the screen layer** — an entity with a `ScreenAnchor`, and what is under it
    (`findSpace`) — is placed in points from an output's corner and drawn by the renderer on the screen
    layer. It may have a sprite, text and shape; a body, light, tilemap or camera there, or an anchor
    under a parent, fails the load (`findScreenConflict`), and `measureDrawnBounds` leaves it out.
  - The screen layer's rules are tested headless on scenes that load nothing (`space.zig`).
  - **One resolution, `resolveInstances(into, from, *Prefabs, missing, resolution)`, for a scene loaded
    once and a scene redrawn every frame**, so a load and an editor's view cannot differ over a prefab
    that fails. `Prefabs` is the cache: each prefab loaded, parsed and unloaded once — one allocation
    each, so a prefab stays put while a nested one is asked for — and a failure kept as its error and
    logged once; `forget` drops one whose file changed, and `forgetAll` every one after a
    reload, so the next ask loads it again. `missing` says what a prefab that cannot be had means —
    `.fail` for a load, `.keep_own` for an editor drawing a scene whatever else is wrong.
  - **Not built**: variants (a prefab whose root is another's instance), structural overrides and
    per-field overrides (the README's Roadmap).
  - End to end against the real manager in `tests/assets/asset_set.zig`: two instances, one
    overriding, every file unloaded after; and a nested prefab's entities under its instance, a
    prefab's override and the scene's applied.

## world2d/

**`engine.World2D` is the engine's live world, opt-in: a scene's entities, the systems they move in,
their drawables in a renderer it borrows, and their sources in the `Audio` view it is given (`audio/`).** It loads a scene (`load`, or `init` on a
`scene2d.Scene2D` the app has), applies its settings — gravity, the starting camera, the bounds, and its
environment, clear color and backdrops on a renderer group of its own — and spawns every entity into
the systems. It owns physics (`Simulation`), the animators (`AnimatorSet`) and physics'
`TilemapColliderSet`, and borrows a `Renderer2D`. An entity is its tag, transform, local transform
and parent (an `Id`), and its `Instance` — a handle into each system it is in — kept as
`world_parts.Entities` keeps both worlds' (its section). A step is `update`, which begins it, then the app's logic; a frame is the
steps its time owes, then `render`.

- **The world, not the scene, is what runs.** `scene/` is the asset (its section); the world reads a
  scene at `init` and keeps nothing of it. So the authored side imports no running system, and the
  app holds one thing to update and render.
- **The world owns what is per world and borrows what is per device.** A level and a menu over it
  are two worlds: each steps its own physics and its own animators, and both draw through one
  renderer, whose pipelines and scene images are the device's — each world a group in it. So the
  renderer is a pointer, which must outlive the world and stay where it is: an app makes it in place
  (`self.renderer = …`, then `&self.renderer`), never in a local it then copies.
- **Systems never call each other; the world carries every result between them.** Physics reports
  where its bodies went and the world places their entities; an animator reports which frame its
  sprite shows and the world hands it to the renderer (`setFrame`). The order is fixed in `update` —
  step, carry what moved, advance the animators, carry what changed — so a step without its carry
  cannot be written.
- **The entity owns its transform; each system holds what it needs of it**, written by `place`:
  physics a body's position and turn, the renderer a matrix (`Transform2D.mat4`) per drawable, a
  screen-layer drawable's in points. **Physics is the one system that moves things itself**, so its
  output comes back: `update` places every entity whose body moved or turned where its body is, with
  what is under it. An app moves an entity through the world, never its body: `place` to put it
  somewhere, and **`moveAndSlide` for a character**, which slides the body
  (`Simulation.moveAndSlide`) and places the entity where it went at once. Moving the body directly
  would leave the entity's transform behind it until `update`, and the next `place` built from that
  transform would put the body back. `get` hands an entity back read-only for the same reason.
- **An app spawns a prefab while the world runs** (`spawn(prefab, transform)`, its root's `Id`
  back): a scene of the one instance is resolved as a loaded scene's would be (`resolveInstances`,
  through the world's `Prefabs`, each prefab loaded once), placed, and spawned by the same path `init`
  spawns a scene by (`spawnScene`), so a spawned enemy is the authored one exactly. Its uuid is
  derived from a fixed base and the count of spawns before it, so the same spawns make the same
  uuids and its entities are found as any instance's (`deriveInstanceEntity`); a failure leaves
  nothing and spends no count. No tag (a prefab's root has none) and `bounds` stays the scene's.
  Removed with `remove`. Not a way to spawn a scene's entity again or a bare entity: what a game makes
  at run time is authored once, as a prefab, and edited in the editor.
- **What an entity means is the app's.** The world finds the entities an app names
  (`findByUuid`, by the build's generated constants) and keeps the game's own components on them as
  authored, typed (below), and nothing else of the app's: a game's live state beyond them is its own
  data, keyed by `Id`.
- **A game's own components are the world's to keep, typed** (`World2D.With(GameComponents)`, the
  `game` field, `world_parts/game_components.zig`): the game declares them as a struct whose fields
  are the components — the field's name the key its scene file holds it under, as the engine's set is
  declared — and the world reads each entity's authored `game` component into them as it spawns it,
  from a scene or a prefab alike, and drops them with it. `engine.World2D` is the world of a game
  declaring none, so a game with none, the editor's tools and every test name it as before.
  - **Generic over the components, not a store beside the world**: a store the game kept would have
    to hear of every entity the world spawns and removes — a prefab's instance at `spawn`, a child
    taken with its parent — which is a hook into the world, and the store's own ids would drift from
    the world's. A type parameter makes them one world's data, spawned and removed by the same calls;
    `Id` is the same type in every `With`, so what names an entity is shared.
  - **One store per component, sparse**: its values packed beside the ids holding them, a slot per
    entity index pointing into them, so a lookup is two reads, a walk of one component is a slice, and
    `query(&.{ .mob, .health })` walks the first named and looks up the rest, as the authored store's
    query does. Not the engine's components' shape — those are each a system's — and not an ECS: the
    world runs no systems over them; the game's logic does.
  - **A write checks the entity is live** (`put`, `error.EntityHandleStale`): the store keeps each
    index's live generation, set at spawn and cleared at removal, so a removed entity is never given a
    value another entity in its slot would then find missing.
  - **Read as the authored store reads a component** (`serialize.readValue`, numbers kept as text until
    the field's type reads them): a field the file lacks takes its default, a value the type refuses
    fails the spawn naming the field — a world or a spawned prefab not made, as for any component — and
    a component the game does not declare is logged and skipped, as an unknown key is, since a game may
    drop a component its levels still name. A component type an authored file could not hold is a
    compile error naming it (`findUnsupportedReason`).
  - **An entity a component refers to is its `EntityUuid`, at run time too**: the game asks
    `findByUuid` for its `Id`, as it finds any entity it names. An `Id` cannot be authored, and a
    second, live copy of each component with its references resolved would be two types per component
    for the game to keep in step.
- **What one system does stays that system's**, reached as a field: physics queries and settings
  (`physics`), the camera, an animator's parameters (`animators.setBool`), and for anything drawn the
  renderer (`renderer.setString`, `renderer.lines`). Not a facade forwarding every system's API,
  because that is the fat entity struct again — every system's operations on one type — and each
  forward one more spelling of a system's call. `moveAndSlide` is not one: it spans the simulation
  and every instance of the entity, as `place` and `update` do.
- **`pick` finds the entity drawn at a world point**, nearest first: it walks the world's entities and
  asks the renderer, which holds what each draws, whether it covers the point and at what depth
  (`Renderer2D.findDepthAt`). An entity has several drawables, so which wins at one depth is the
  world's to say — a sprite over a text over a shape, the renderer's order. **By what is drawn, not by
  bodies**: what a click selects is what the player sees, and a decoration has no body;
  `physics.queryPoint` stays the question for what collides. **A sprite covers its whole frame
  rectangle**, transparent texels too: the renderer keeps no pixels, and reading the texture back would
  be a device round trip a click. Not an index — a walk of every entity costs microseconds at the
  hundreds a level holds, and a spatial structure is the renderer's the day one is measured to matter.
- **Not the engine's entities fixed for every app, and not a query layer.** The systems are usable on
  their own, and an app with a layout of its own — an ECS in arrays, entities kept by kind — adds
  into them itself, keeping the handles its way; the world is that, written once.
- **`Id` is a generational handle, and the simulation's bodies name it**, because physics is the one
  system that names an entity back — a contact says which entities touched (`contacts`, the last
  step's). Nothing else names an entity: an animator carries the renderer's sprite handle, which it
  never looks inside. The uuid is the authored identity, used to find the generated names.
- **`place` moves an entity and what is under it** (each child's local transform composed on its
  parent's) — **except a child with a dynamic body**, which is physics' to move: it stays where it is,
  its local transform taken anew against the moved parent, and what is under it stays with it,
  following when physics moves it (`syncBodies`). Following its parent instead, a crate tipping on a
  moving platform would snap back each time the platform moved. `remove` takes descendants and their
  drawables, `false` for one already gone. A
  tilemap collider's bodies stay where they were made: `place` moves a map's tiles, not its merged
  rectangles.
- **A frame is drawn between steps** (`render`'s `step_fraction`, the host's, `src/application/CLAUDE.md`):
  each entity that moved in the last step, and the camera, drawn that far from where it was when the
  step began to where it is (`math.Transform2D.lerp`, `camera.Camera.lerp`), so motion is smooth on a
  display faster than the step, a step behind the newest state.
  - **`update` begins the step**: it counts it and keeps the camera as it was. An entity keeps where it
    was the first time it moves in a step (`Entity.previous`, `moved_in`), so what the app's logic
    places after `update` — a character slid, the camera following it — is drawn from where it was
    as the step began. Not a boundary the world cannot see: the step's start must be marked, and the
    app's own logic sits on both sides of `update` otherwise, so the rule is that it comes first.
  - **`teleport` arrives at once**: a respawn drawn sweeping across the level between two steps is the
    blend's one way of being wrong, so a move that is no motion says so. A flip is not blended either:
    `lerp` takes a scale whose sign changes at once.
  - **Drawables are placed eagerly and drawn between at `render`**: `place` writes the renderer as
    before, so the renderer holds where an entity is between frames; `render` writes the blend for what
    moved in the last step, and puts back what it blended the frame before and is still since
    (`unsettled`, a list with room for every entity kept at `init`, so `place` never allocates). A
    still entity's drawables are never touched.
  - **A draw offset is blended as a move is** (below): its value as the step began is kept beside
    `previous`, and `teleport` takes it at once. One set after a teleport in the same step blends from
    its value as the entity arrived, as a `place` after it does from where it arrived: one rule for
    both, so a respawn clears a jump's offset before it teleports.
  - **What is drawn for one frame is not blended**: the physics view (`drawDebug`) and an app's own
    draws are where things are, up to a step ahead of what the world draws. An app wanting them
    blended has the fraction.
- **`setDrawOffset` draws what an entity draws itself apart from where it is** — a jump, a hit's
  shake, a bob — as a `math.Transform2D` in the entity's own frame, composed after its transform, so
  its position follows the entity's turn and scale, its rotation turns the drawables and its scale
  squashes them. Its body, its children and its transform are placed by the transform alone: a
  player's shadow, a child, stays on the ground while its sprite rises, and its body neither leaves
  the floor nor collides where it is drawn.
  - **A transform in the entity's frame, not a vector**: a hop, a squash and a wobble are one value,
    and one with no meaning for an axis is that axis at identity.
  - **Not on the sprite or any drawable component**: an entity draws several things — a sprite, its
    light, its text — and they move together; an offset per component would be several values to keep
    in step, and the authored component would carry a run-time state the scene never holds.
  - **Its depth is the entity's**: `compose` adds depth, so `setDrawOffset` writes the offset's `z` as
    zero and a jumping sprite never sorts behind what it rises past.
  - **`.identity` draws the entity by its transform itself, not by an identity composed**, which
    rounds a turned and stretched transform in the last bit: no offset draws exactly as a world
    without the feature, including between steps, where a blend of two identities is one to the bit
    (`Transform2D.lerp`, `Quat.slerp`) — a `slerp` that stopped being so fails
    `tests/world/world3d.zig`.
- **`render` is the world's group through its camera, onto a canvas**, whose size and content scale
  the screen layer is placed by. The app's own one-frame draws — a debug view (`drawDebug`) — go
  into the renderer first, and are drawn over the world's at an equal depth.
- **Not policy**: how the camera moves (`camera.Follow2D` on `&world.camera`, within `world.bounds`),
  what a contact means, what input does — the app's.
- **Tested on a real headless device** (`tests/world/world2d.zig`, `zig build test-gpu`), since a world
  draws through a renderer: the settings taken, parents as ids — one later in uuid order — bodies
  naming their ids, a step moving a dynamic body and turning a kinematic one with their drawables, a
  turning body turning a child light about it and a bodied grandchild moving once through `update`
  alone, an entity slid placed where its body went before any step, removal with descendants and
  their drawables, a world's drawables going with it while another's in the same renderer stay, and a
  scene's prefab instances spawned over the real asset manager, the map their colliders came from
  held until the world goes; a nested prefab spawned twice at run time, placed, moved and removed
  whole, and a missing one refused leaving the world as it was; and a game's own components read typed
  from a scene, an instance overriding one and a prefab spawned, queried, and gone with their entity;
  and a draw offset moving the entity's own sprite alone, not its body, its shadow child or its
  depth, drawn halfway between steps and at once by a teleport.

## world_parts/: what both worlds are built from

- **One algorithm for an entity's place, whatever the world's kind** (`world_parts/entities.zig`,
  `Entities(Scene, tag, World, Instance, systems)`): the entities spawned from a scene — every id
  reserved before any is filled, so a parent later in uuid order is an id — found by uuid, placed with
  what is under them, a dynamic child left where physics put it, removed with their descendants, and
  drawn between steps. Generic over the scene's kind, whose transform it composes, and handed the
  world's four answers about an instance — place it, draw it, remove it (with the entity's id, whose
  game components a 2D world drops), whether physics moves it — as
  functions known at compile time, so each is a direct call. Not a copy in each world, which drifts:
  the next fix lands in one. Not exported: an app reaches entities through its world.
- **An entity's draw offset is kept here, beside its transform** (`Entity.offset`, `setDrawOffset`),
  so both worlds have it written once: a placement hands the world's `place` the entity's transform,
  for its body, and the transform with the offset composed after it, for its drawables, in one call —
  never a second write of the drawables after the first — and `drawBetweenSteps` blends the offset
  beside the transform. Children compose on the parent's transform, never its drawn one. Its
  blending is unit-tested in the file against a world of one recording system, since `Entities`'
  logic needs no device.
- **A parent's children are a list through them** (`first_child`, `next_sibling`, in uuid order), so a
  move walks an entity's own children and a removal its own descendants, never every entity of the
  world per node. Parents are fixed at spawn — a live entity is never reparented — so the links are
  made once and only a removal edits them.

## world3d/

**`engine.World3D` is the live 3D world, `World2D`'s shape without what 3D does not have yet**: a 3D
scene's entities, their drawables — a mesh, a light — in a `Renderer3D` it borrows as a group, and their
bodies in a `physics3d.Simulation(Id)` it owns (`physics`), the scene's starting camera, environment,
clear color and gravity applied. `load`, `init`, `deinit`, `get`, `findByUuid`, `place` (what is under
it follows, a body with it), `remove` (what is under it goes), `update` (the step, then each body that
moved carried back to its entity), `moveAndSlide` (the entity put where its body went at once),
`render` — drawn between steps as `World2D`'s is, `update` beginning the step, `teleport` arriving at
once (`math.Transform3D.lerp`, `Quat.slerp`), its sources' moves then handed to the mixer (`audio/`) — `setDrawOffset` (`World2D`'s, a `math.Transform3D`, with
no depth to keep) and its `camera` for the app to move (`camera.Fly3D`). A
body with a mesh shape has its
collision mesh loaded through the world's `AssetSet`, held while the body is. Its rules are `World2D`'s —
the world carries every result, the entity owns its transform, an app moves an entity through the world
and never its body, a dynamic child stays where physics put it when its parent moves, what an entity
means is the app's. An animator is a sprite's. Tested on a real device (`tests/world/world3d.zig`):
drawables placed at their hierarchy's matrices, a parent moved carrying what is under it, a removal
taking descendants and their drawables, two worlds in one renderer, the settings taken, a 2D scene
refused by name, a kinematic platform carrying its child, a walker slid onto a collision mesh, a
dynamic crate landing on one, staying where it landed when its parent moves, and a draw offset moving
the entity's own mesh alone, drawn halfway between steps and at once by a teleport, none drawing the
blend of its transforms to the bit.

## Live entities: `SlotMap`

- **An app's live entities go in a `SlotMap(.entity, Live)` if it likes** — `utils`' generational
  container, re-exported as `engine.utils.SlotMap`. Optional, opted into by using it, like
  `Renderer2D`, and never in `src/runtime/`: the runtime runs the loop and knows no entity type.
- **One container for every generational store**: live entities, the physics simulation's bodies and
  the GPU backend's writes (`gpu_parts`' write store). A tag on the handle type (`SlotHandle(.entity)`, `.body`,
  `.gpu_write`) gives each its own handle type with one implementation, so a body handle and an
  entity handle cannot be swapped. Its free slots are threaded through themselves, so removing never
  allocates and has no out-of-memory path to leak a slot on.
- **Generational handles**: a lookup is an array index plus a generation check, with no hashing, and
  a handle to a destroyed entity misses instead of reaching whichever entity reused its slot.
  `SlotHandle` is generic over the tag alone, never the value type, so a live type can hold
  `?SlotHandle(.entity)` fields without defining itself in terms of itself. `validate` says whether a
  handle is stale (its value was removed) or was never issued; `take` removes a value and hands it
  back.
- **It knows nothing about uuids or scene files.** With authored data in its own scene (`scene2d.Scene2D`), an app that
  builds its world from one keeps its own uuid → handle map for exactly as long as it needs it —
  usually the length of the load. `engine.World2D` is that, ready-made.
- `create(undefined)` is legitimate, and is how the live-world recipe reserves a slot before filling
  it. `clear` keeps capacity and stales every handle, which is what unloading a level wants.
