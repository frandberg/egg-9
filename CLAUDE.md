# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

egg-9 is a small Zig game/graphics engine for macOS, on Metal and Cocoa — Windows and Linux, on
Vulkan and GLFW, are the `vulkan-glfw` branch's (`### How work is done`) — built around explicit
rendering control rather than a scene-graph engine, with a scene editor. Its
examples are a project of their own, `egg9-examples` (github.com/frandberg/egg9-examples), cloned
beside this checkout (`../egg9-examples`): one game whose scenes are `level`, a small platformer, the
one the engine and editor are exercised on, and `courtyard`, a 3D scene to walk around, the 3D
renderer and 3D physics. Zig `0.17.0` is required (see `build.zig.zon`).

## Build & run

**The root build is the engine's.** `zig build` at the repo root builds the engine, its tools and its
tests — no game. A game is a **project**: a directory of its own that declares egg-9 in its
`build.zig.zon` **by path** and whose `build.zig` is one call, `egg9.project.add`
(`build/project/project.zig`), which gives it `run`, `install`, `export`, `asset-reg` and
`game-library`. By path because making a project already needs egg-9 on disk: the generator is run
from it, so a URL dependency would be inconsistent. When egg-9 is a dependency, its `build()`
configures the engine alone — no tests, and no tools. **A project's build runs the editor's build
tools**, which the editor installs beside itself and passes to every build it runs, as does `egg9`,
its command line (`egg9 build <project> <steps…>`); plain `zig build` in a project refuses, saying
where they come from.

**The examples are a project like any other**, but on egg-9 by URL, a commit of it, rather than by
path: egg-9's `test-project` clones them into its cache (`build.zig`'s `examples_commit`), where no
path reaches this checkout. Whatever builds them — the editor, `egg9`, `test-project` through `egg9`
— builds them against its own egg-9 instead (`--fork`, `editor/CLAUDE.md`), so a change here is seen
there at once. A change that breaks them is a commit there, then `examples_commit` moved to it.
**egg-9's `build.zig.zon` never names them**: they name egg-9, and Zig resolves a lazy dependency
that is in its cache, so the two would make a cycle — two egg-9s in their tree, both forked onto one
checkout, which Zig refuses. If something they need isn't
reachable through `build.zig`'s `pub` declarations, that's a gap in the public surface. **The editor
is one program for every project**: `zig build editor` at the root builds it and opens the project
named after `--` (`zig build editor -- ../egg9-examples`), else the one opened last, else its
welcome. A project has no editor of its own.

At the root:

- `zig build test` — every test that needs no device, by module, `zig fmt --check` over every
  source egg-9 owns, and every program of
  ours — the editor, on the GPU backend and window system its target has, `egg9`, the asset tools,
  the generator, the benchmark — compiled whole, its `main` and everything it reaches, with no binary made (`build.zig`'s
  `addProgramCheck`). **A test binary
  analyzes only what its tests call**, so without the last a rename could pass every test and leave
  the editor unbuildable. The examples' games are `test-project`'s:
  - **`asset`, `asset_registry`/`registry_ops`, `asset_baker`**: the registry, manifest, atlas-layout,
    tilemap, rig — its meshes, weights and skins, its constraints, their order and each option the solver lacks refused by name, its groups — a slot in one at most, at most 256 of them, each setting out of its range refused by name, its light in the world or the rig's frame and a slot drawing no inner edge, an ik compressing and one bone stretching, its masks — the bones each names and, with children, every bone under one, each refusal by name — its shape parts, their defaults and sRGB colors, a part neither a sprite nor a shape or both and each refusal of a shape by name — versions 1 to 7 read as 8, written and read back to the same bytes with its defaults left out, and cloned out of its memory — rig-clip — its deforms, constraint keys and group keys checked against their rig, a shape's deform refused, a group slot's edge, fade or shadow switched where it has none, and a group's light keyed where nothing falls away from it, refused by name, a draw-order key naming some slots, anchored or not, its anchor checked against the rig, and one anchored both ways or on a slot it names refused by name — font-layout, mesh-layout, collision-mesh-layout, baked-texture, baked-sound and collections formats round-tripped, each refusal by the error it names — the tilemap fuzzed, any map it
    accepts written and read back to the byte, a sprite name not UTF-8 refused — the page rules both pages share, the
    scene envelope and tag rule, a scene's collections path kept out of the manifest, uuid parsing, the artifact-path scheme, the default asset name, `add`'s reflective
    flags and their optionals, an atlas's normal map named and left out, each kind of scene refusing the
    other's file by name and the tags read from either, the generated entity constants — a scene's entities and a prefab's, each prefab entity with its prefab, override entries skipped — and a scene's collections as arrays in order, each problem named, an animator's parameters as ids typed by kind, a rig's bones, slots, parts, constraints and masks and a rig clip's events as ids, a clip's rig found by its uuid — a rig, another kind or none, the sentence the build fails a clip with for each thing it names that its rig lacks,
    the registry's operations failing with an error and a sentence and writing nothing; a game's components described, each field's default written as the JSON the game reads;
    the baker's image baked as a texture — its texels, as many levels as asked, an atlas page's as its
    frames' padding allows, each the alpha-weighted average of four, sRGB through tables that are the
    curve, an eight-bit image's bytes copied, a progressive JPEG with subsampled color and a part block
    decoded to its pixels, color compressed to BC7 after its levels — each level its own texels where
    the format puts it, partial blocks included, a gradient close to its texels, the same bytes twice
    — and a BC7 texture's levels whole blocks; the baker's face refused by name when its bytes are no font or more than stb_truetype addresses,
    its packer and its GPOS kerning reader — any table, edited at random, kerned or refused,
    never a crash, and a coverage index past 65535 refused — and the table directory, any table it
    gives inside the font where its record says; the baker's WAV reader — each encoding, plain and
    extensible, to hand-derived samples, each refusal by name, fuzzed: any edited WAV refused or read to
    frames inside its data chunk — and a sound baked from a WAV to its samples, more than two channels, a rate the
    mixer lacks and no frame refused by name, an Ogg Vorbis fixture decoded to every frame and refused cut inside its page, a corrupt comment header or codebook refused by name, never as out of memory, a 31-bit codeword and a sample far out of range decoded without overflow, fuzzed: any edited stream refused by name or decoded to the frames its last page counts; the mesh format round-tripped, each refusal by name,
    a buffer whose index names no vertex refused, a cluster whose vertices are past the indices or triangles past its triangles, a corner naming none of its vertices, a cluster larger than one holds or straying more than its parent refused, any edited layout parsed or refused, and the files a
    glTF reaches named as the build reads them; a model baked — z mirrored with winding kept, a mirrored
    node turned round, normals square to a stretched surface, the normal texture's green up the image
    for tangents from the file and from MikkTSpace, flat normals, a hierarchy flattened, color spaces
    by role, a `.glb` read wherever its bytes sit, ordered for the GPU — every triangle kept, the
    vertices as the indices first use them, an unused one dropped — simpler levels each with fewer
    triangles and straying no less, its open edge in every level, none when none is asked for, the same bytes twice, each refusal by name — and any
    model the fuzzer chooses and edits refused or baked to what the format accepts; a closed sphere's clusters covering it with no crack at a cut through each deviation they carry, each listing the vertices its triangles use once, and a small submesh or one asked for none given none; the cluster builder's structs declared as it lays them out;
  - **`project_init`**: a name made a package and a bundle identifier, and refused where no package
    could have it; the fingerprint Zig checks; placeholders filled or refused; egg-9's path from the
    project; a new project's sources parsed, its scene and its registry read back;
  - **`math`, `utils`**: vectors, matrices, transforms and their composition and their blends — the
    turn the short way, a flip at once, a quaternion's arc at an even speed — the one rotation, the
    grid, boxes, an affine matrix's largest scale, color from sRGB; the bounded containers, the slot map, uuids, a step in seconds, the log ring,
    an atomic write, the tracking allocator's count and its free of what was left, and a PNG's chunks,
    its pixels stored uncompressed in deflate's blocks, and out of memory while writing one — and, in
    `tests/png/`, the PNG read back by a decoder, compressed and stored, every pixel as it was written;
  - **`cocoa_api`**: a key by its code — each where its code puts it, no two codes one key —
    the modifiers, which characters are text, a pad's family from its product category, and an event
    there is no memory for reported by the next poll;
  - **`mixer`**: the real mixer, rendered as the audio thread renders it, from commands applied — a
    voice's samples exactly at its own rate, ending and saying so; volume by bus by root, a chain of
    loud buses held at the loudest volume; a mute silencing what plays on down a straight ramp from
    the gain its block starts at, a bus's volume ramp moving a block at a time, a pause holding it
    where it was; a fade-in, a volume ramp and a stop's fade each landing on its target exactly, a
    stop while paused or under a paused bus ending; a loop wrapping at the sample, at pitch 2 too;
    pitch 2 and half the rate each read at their speed, a pitch set while playing stepping at its
    sound's rate and a pan set moving it over a block; a stale generation's command dropped; an end
    the full event ring could not take reported later, a released sound handed back after its voices
    and held while there is no room for their ends and itself; a bus destroyed taking its voices; a
    render of any length the frames of one in whole blocks, a bus's volume and a pan changed between
    its pieces heard from the next block; a sound longer than a u32 counts; the ring in order across
    its end and full by name; the Hermite curve within its bound of a sine and through the frames
    round a loop's seam, and the pan laws; a placed voice heard by the nearest listener above it, a
    placed stereo sound mixed to mono and moved, an unplaced one placed by a position; attenuation
    whole within its near distance, held at its far one and falling between for each rolloff, and
    whole by each at a range of one distance; a voice on the side of the listener it is on however the
    listener turns; a 2D placement heard as the same layout on a 3D world's ground; and the mixer
    through `core.Audio` — a sound played reaching `render`, a slot played into again only once its
    end is collected and its old handle missing, a stopped voice no longer playing at once and ending
    after its fade, a paused one giving its slot back, a full queue refusing each call and a batch
    whole, changing nothing, a release the event ring has no room for waiting at the head of the queue
    with what is behind it, a destroyed sound stopping its voices and freed only once the audio thread
    lets it go, a bus destroyed taking what is under it and freeing its slots, a view making, playing
    and listening under its root and refused the destruction of its root and every bus above it, each
    value out of its range by name, a volume taken at its bound and refused past it, durations in
    frames, each allocation failed in turn, and the audio thread rendering on a thread of its own
    while the app's plays, stops and destroys, every voice ending once; the ring through two threads
    in order;
  - **`coreaudio_api`**: compiled, every test of it run by `test-audio` (below), which starts the
    real default output — the module is one test binary, as the Metal backend's is `test-gpu`'s;
  - **`gpu_parts`**: a destroyed resource held until both timelines pass what it waits for, oldest
    first, a recording frame's until it is submitted or canceled, the global tables' elements and runs
    reused and coalesced, a push of shader constants reaching every stage it overlaps, each
    covering all of it, a write's range and the writes open on a buffer or texture, a texture
    write's levels each at a multiple of its texel and its copy's — a BC format's in rows of whole
    blocks, a level's edge rounded up, and a region of part of a block refused — a pass refusing mixed samples and a
    target both sampled and drawn or resolved into, and a frame slot's readings a finished frame's —
    none while it runs or once it was canceled — the newest read, a slot's or the one kept;
  - **`core`, `application`**: the atlas's pixels-to-texcoords and its animations' play order, a ray
    against a mesh's triangles — the nearest from either side — texel
    sizes and mip chain sizes, errors translated by name across a binary boundary and narrowed onto an
    interface's set, the
    input fold's edges and focus rules — a gamepad's too: a pad's buttons apart from another's, one gone
    releasing what it held once and found no more the next frame, a pad connected twice held once and
    past the most held none, a pad's press passed only with the gamepads and its sticks always — a
    stick's dead zone radial and tight, two pad states' changes, actions bound to a pad's buttons and a
    stick, the longer of a stick and the keys winning, a player's view reading only its pad and the
    keyboard when it is its own, the motors' strength refused before any host is asked; an app initialized
    where it lives, at its fields' defaults, its declaration checked —
    `onInit` against its start scene, a program's start scene against its app — and started on the
    scene its host names, the settings directory in Application Support, a game behind its library api — the description of its own components carried — started
    in the host's memory, on the scene and the audio lent or refused without either, and with a canvas
    refused without its clipboard or the gamepads' motors, a capture's path
    crossing as the game's own memory,
    its state carried on under rebuilt code of the same layout, and the layout hash seeing a change
    anywhere the state reaches; a capture's paths copied from the app's, each written the next frame
    read back — a BGRA readback as the PNG of its pixels in RGBA order — a format with no 8-bit RGBA
    form refused by name, a path not writable a warning and the rest written, and out of memory a
    capture not taken; an 8-bit format's channel order;
  - **`engine`**: what a scene needs loaded, listed by each component that names an asset; the sprite pass's draw order — triangles among quads, ties kept across both kinds — quad and triangle packing, a rounded box's corners and its distance derived by hand — tapered, square and shorter than it is tall, a short steep one to its nearest edge, one nearly no length long finite — and a placed one and an egg covering only their outlines, a rig's shape part resolved into its quad and tint and one not whole refused by name, a triangle's image axes the quad's it was cut from, and view culling — in clip space,
    through a perspective matrix too, a triangle by its corners — the camera and its controllers, a camera's answers through its
    union, a camera blended between two, a perspective camera's frustum corners on clip space's, a pixel through its focus plane and
    back, its zoom by field of view, the quaternion, the 3D placement against the 2D one and the
    product of matrices, and the projections, a rig's bones placed by their parents by what each
    inherits, stretched along and across and sheared, its clips' keys eased — a turn the short way
    round, attachments and draw orders stepping — laid over its rest and mixed by an alpha, playback
    stepped and fitted to a duration, events once each in the step that passes them round a loop and at
    an end, a playing clip's speed and time changed where it is with its fade kept — a looped one's time
    wrapped, a one-shot's outside it refused by name — and advanced by an amount, each event it passes
    reported once by the next step, round a loop and at an end, out of memory moving nothing, a fade, clips on layers — a
    layer replacing by its weight or adding its moves from the rest, a scale's factor eased from 1, a
    deform's offsets added, what it does not key left to the layers below, limited to a mask's bones,
    slots and draw-order places, a stepped value the highest layer's at half or more, its weight changed
    live, each layer fading in over the ones below, across to its next clip and out when stopped, every
    value continuous through a fade — one only the clip fading out keys going to what is under the layer,
    a crossfade from replacing to adding straight, a fade begun over a fade or stopped mid-fade going on
    from where it was, a weight given with a crossfade the incoming clip's — each on its own clock, at no
    weight too, with its events reporting its layer, constraints after every layer, out of memory on
    every layer whole or not at all — draw orders placing only their own slots, anchored or in their
    places, a legs layer swapping its legs around the body and an upper layer bringing the weapon in
    front of it both shown, a mask's bones, slots and groups, the game's overrides, swapped and added parts and their points, the figure posed and
    placed as a whole, a clip of another rig or naming what its rig lacks refused by name, a mesh part's
    grid and vertices placed from its sprite's center, a skin's weights by distance, a weighted vertex
    following its bones from their rest and blended between two, a deform's offsets mixed by an alpha
    onto the mesh it names, a mesh drawn as its vertices in the rig's frame, placed whole or not at all
    when out of memory, a vertex outside its sprite, a bone scaled to nothing and a sprite its atlas
    lacks refused by name, its constraints derived by hand — a local transform eased channel by channel
    the short way round, a world one landing a sheared bone under a turned parent and leaving it under a
    parent of no size, keeping a mirrored bone's scale and its rotation's run, a bone aimed under a
    turned parent by its mix and a mirrored one aimed at its target, a two-bone chain reaching exactly
    bent either way, off its parent's axis, under a parent or grandparent squashed, sheared or mirrored
    and under one it inherits less of, straight or stretched past its reach, off its axis too, a
    softness easing it never straight before the reach and with no jump, zero reach and zero length
    without NaN, a target at its start moving nothing, one bone compressed and stretched onto its target
    by its x scale under a squashed, sheared or mirrored parent, a compressing chain posed straight
    shortened straight by its mix, one posed bent keeping its angle with each bone as thick and square
    as it was, compress and stretch together landing on every target, a softness eased before it
    shortens, under parents squashed, sheared or mirrored, and no NaN at no reach, the order each reads, three in turn, overrides
    before them, a mix an overshooting curve keys held to 0 to 1, a game's target taken through the rig's placement and
    cleared, mixes and a bend keyed by a clip, a group's light and its slots' tones and switches keyed by a clip in place of the rig's — the light the short way round, a tone held to 0 or more, switches from half a mix — a clip keying a constraint's other kind refused by name,
    out of memory everywhere it allocates, a grouped slot resolved to its group, its place and its fades' bones; a pose's group
    members split into runs — another group's member ending one — the map from the world to the
    output's pixels and back, a group's lengths in pixels — in the figure's units, in points, held to
    eight — its regions packed in rows and its slots' records, a silhouette's light and its members' tones and switches its pose's, a mesh member's triangles drawn flat by its rank and record, a figure's group drawn flat by rank and its slot's record into
    its region and composited where its outline and each run are drawn, none wholly off the output and
    its parts as themselves where the images have no room, logged once; collision and where it meets — a face cut to the face it meets, a corner alone, a circle's
    one point — dynamics and rotation — an impulse's spin, a corner landing flat, a ball rolling, a
    face's two points solved together, a turning platform carrying what stands on it — bouncing — a box
    as high as a ball, across a tile seam as on a flat floor, the threshold the app's — `moveAndSlide`
    and randomized invariants, rays and shape casts —
    against the narrow phase stepped along the path, at random — and the query filter, tilemap quads and
    merged colliders, debug lines and the physics view through a recording drawer, entities saved and
    loaded — a value of the wrong shape and a float no JSON holds refused by name — game components kept as read, overridden one at a time and remapped with their copies, more than fit refused by name, described from the game's types and the default described read back as the type's own — and every rule of what a scene may hold — its settings written only when set, read back to
    the same bytes, refused in a prefab, its starting camera one — tags, prefab resolution and its cache — a prefab's
    rules, an instance's entities under derived uuids and found through a prefab's entity, an instance of another prefab refused, nesting and its cycles, each file's override
    entries and the stale ones — a
    hierarchy's world placements, order and broken parents; a live world's game components read typed — a field left out its default, a component the game lacks skipped, a value its type refuses failing the read and keeping nothing — found, queried, given only to a live entity and dropped with it; an entity's draw offset composed after its transform for its drawables alone — its body and what is under it placed by the transform, identity drawing it where it is to the bit — blended between steps from its value as the step began, and taken at once by a teleport; text laid
    out — kerning, lines, alignment, the fallback — and its glyphs' quads; a clip matching its atlas
    animation to the last bit, an animator's transitions — first match, from any state, after a finish —
    a trigger spent once, a parameter of the wrong kind or another animator refused, a first state the atlas lacks refused by name, a frame reported
    only when it changes, the animator file round-tripped with its parameters read by the build;
    a 3D scene's rules — an entity untagged or placed nowhere, a parent naming nothing or a cycle, a
    starting camera that is none, two suns, a rotation not unit length, a mesh body that moves, a static
    one that turns, a dynamic one with no mass, a source the mixer would not play — each refused by name, every 3D
    component written and read back to the byte, a 2D file refused, and its assets its meshes and their detail maps' textures
    and its sources' sounds; an audio source's values each refused by name past the mixer's bounds and passed at them, its voice its sound at its entity's place, or heard unplaced
    with none, as loud, as high and as heard by distance as it says, and saved and read back in a 2D
    scene, a file naming its sound alone read at its defaults, its sound among a 2D scene's assets;
    the renderer's drawables kept ready to draw — a sprite's frame quad where it is placed and again
    for a new frame or place, a texture sprite the whole texture at its own size and filter, with no
    frames to show, a sprite of either source saved and one naming a `ref` refused, one hidden or another group's not handed over, a text laid out again for
    a new string with no assets, a moved map's tiles and a moved shape's quads, a rig's mesh part's
    triangles where its pose put their vertices, sampling its sprite's rect in the page, copied and
    re-placed with the figure, a trimmed or rotated sprite refused by name — what it keeps drawn
    under the frame's own at one depth, a quad's affine its transform's matrix and bounds; the screen
    layer — an entity on it by its anchor or an ancestor's, what it refuses, a placement in points put
    in pixels and back, and the matrix that does it; a kinematic body
    turning by its angular velocity, a dynamic one refused, a contact's other side; a text's shadow
    first and offset; a shape placed by its entity — a circle round however it is scaled — and an outlined rectangle's sides covering its band once, a shape saved and read back, a light placed by its entity, bloom's level count, the screen layer's anchors,
    and the texture word's bits against the shaders' header; the 3D renderer's normal matrix under a
    stretch and a mirror, a submesh culled by its box as its placement carries it, a sphere culled by
    the view's planes and a sphere inside another never spanning more pixels for a deviation, and the shadow's
    sphere tight around the view and its view moved by whole texels; 3D physics — each shape's mass and
    inertia against its closed form and every outline on its shape — a mesh of more triangles than an outline draws by its bounds, as it is
    placed — closest points and GJK against a
    search, manifolds' properties at random, boxes against boxes and triangles by hand, a mesh met
    triangle by triangle with its flat edges read as the face, the tree's pairs and queries against
    brute force through churn, casts against the narrow phase stepped along the path, `moveAndSlide`'s
    walls, slopes, steps, ramps and thin walls, the solver's cases derived by hand — free fall, a stack
    of five standing on the pushes kept across steps, a bounce to e² leaving without a spin, friction's
    stopping distance, an off-center impulse's spin through the inertia in the world, a ball rolling at
    five sevenths of g sin θ — islands sleeping and each thing that wakes them, and seeded scenes
    keeping every invariant, the seed fuzzed;
  - **the asset manager** (`src/runtime/tests.zig`): loading scenes, tilemaps, rigs, rig clips, prefabs and animators headless
    from a real artifact root, counted, reloaded after a build — what changed, in place, counts kept,
    nothing changed by a reload that runs out of memory — a failed load reported to every owner and
    held until its last unload, out of memory refused at the load or reported by it, leaving nothing,
    a load's work run inline on a single-threaded `Io` and on a threaded one's pool, abandoned by its
    last unload at any stage, finished before a reload compares, and without a GPU a texture, atlas,
    font or mesh load refused by name and a collision mesh read in place, a broken one refused by name, a
    mesh's triangles read into memory — counted apart from the mesh, holding another root back, a
    clustered one's its own, a broken one refused by name, out of memory leaving nothing, read again when
    a build changed only their buffer; a sound made in a real mixer rendered with no output — played as
    its file holds it, counted, destroyed with its last unload and its voice stopped, refused by name
    without audio and by the format's name when broken, replaced by a reload that changed it with the
    old one's voice stopped and kept by one that only moved it, each allocation failed in turn leaving
    nothing in the manager or the mixer; and the frame's fixed step — the steps a frame owes, the rest carried, a hitch past
    100 ms dropped, the fraction of a step a frame is past the last, frames at a display's pace each at
    their own, and a time before the latest owing nothing — and the loop driver's waits: a frame shown
    followed no sooner than nine tenths of the display's period, one no window showed once a step is owed,
    and on the simulated clock n frames running exactly n steps with no wait, the last told it is, and stopping after them; a
    headless run read from the environment — `1` and `fast` with their frame count, any other value or a
    count alone none and a warning, a count that is no whole number from 1 no limit; every frame drawn
    or only the captured with `EGG9_HEADLESS_DRAW`, any other value every frame and a warning; the memory
    clipboard holding its own copy and, out of memory, what it held; and the captures' schedule — a run asked by `EGG9_CAPTURE_DIR` and `EGG9_CAPTURE_EVERY` together,
    its directory made, none and a warning for one alone or a count that is no whole number from 1, a
    frame due every Nth presented or when the app asked, written to each, its files numbered from 1; a
    run drawing only its captures drawing the frames due and the last and counting the rest; captures
    compressed unless `EGG9_CAPTURE_COMPRESSION` is `none`, any other value compressed and a warning;
    and the silent output rendering a real mixer by the time passed — a one-shot ending and its slot
    coming back, exactly a step's frames a frame on a clock a step a frame, fractions of a frame added
    up, a time before the latest rendering nothing and a gap past a second rendering a second;
  - **`tests/assets/`**: the asset pipeline end to end on its own fixtures (the real
    `createArtifacts` and `createManifest`, every entry opened and its bytes checked — a font baked
    from Inter, its glyphs, a kerning pair, its page five mip levels deep and its field read back; each texture baked from its image, every
    level deep, uncompressed to its texels or compressed to BC7; a hand-made atlas installed with its page and its normal map baked, as deep as its
    padding allows; two hand-made models baked — a `.gltf` quad whose buffer and images
    sit beside it, its pages baked in their roles' color spaces and its tangents MikkTSpace's, and a
    `.glb` cube placed by its nodes — each triangle facing its normal — and the cube baked as a
    collision mesh, its corners welded to eight, its twelve edges real and no diagonal; and a `.glb`
    sphere of 8192 triangles, the smallest cut into clusters, baked with them; a WAV baked to its samples
    exactly and an Ogg Vorbis tone to within a bound of its sine, each at its own rate), and the
    engine's `AssetSet` — a failed wait giving back its own reference alone, a rig and a clip of it loaded headless, a sound refused by name without audio, the
    pipeline's baked WAV and Ogg loaded into a real mixer at their channels and lengths and the Ogg
    played with its channels apart — scene loading, a 2D scene's source the mixer would not play refused by name, a scene's kind
    read from its file, a 3D scene's file refused by it by name, a scene
    requested without blocking — its prefabs, nested ones, a missing prefab or asset failing the
    poll by name, and its sources' sounds loaded for a world with audio and none for one without — and drawn bounds against the real manager;
  - **`tests/audio/`**: the engine's audio sources (`engine.audio.SourceSet`) in a real mixer rendered
    with no output, their sounds through the real asset manager — a source heard from where it is
    placed and moved only once flushed, every source moved flushed however many batches it takes, one
    not autoplayed played when asked, again from the start, and stopped, a removed one's voice stopped
    and every voice stopped with the set, one heard unplaced staying so, the set's voices in the root
    of the view it was made with, a sound that cannot be loaded refused leaving nothing, moves a full
    queue cannot take kept for the next frame and a place no finite point dropped, an autoplay with no
    voice free added silent, and after a reload the source that was playing the replaced sound playing
    the new one, a one-shot that had ended and one never played left silent;
  - **`tests/shaders/`**: the engine's committed shaders, SPIR-V and MSL, each mode's variant, byte
    for byte what their sources compile and convert to;
  - **`imgui_integration`**: the inspector's walk through a headless ImGui frame, key and cursor
    mapping, the style scaled only by what a window's coordinates do not carry, viewports' mapping, drag payloads, a texture's thumbnail fit, the gizmo's matrices, a color split into a picker's
    sRGB color and its intensity in stops and joined back, a body drawn with its collider read-only,
    a viewport's canvas with no target yet, a second `Gui` and font bytes ImGui cannot read refused by name;
  - **the editor** (`editor/src/tests.zig`): selection, history — a settings change undone and
    redone — the clipboard, tags, prefab
    overrides, parents — copied and deleted with their children, reparented in place — the gizmo
    written back relative to a parent, the commands' four rules and their keys — a 2D scene's own not
    offered on a 3D one — an override applied to its prefab's file — at each level of a nested one — a prefab document drawn at the origin and saved by a prefab's rules, its entities under its root, an instance's entities overridden, moved, picked and carried through override entries, a subtree saved as a prefab, the palette's matching,
    the panels' titles and the settings kept between runs — never read as none for want of memory — the Hierarchy's natural order and its rows drawn when the top level is scrolled out of view, scenes and
    prefabs served from source, the unregistered files found — a WAV or an Ogg file suggested as a sound, a JSON file as a rig or a rig clip by its format — and the registration form, the grid, framing, picking's ranking, lights' handles and a scene lit by a white ambient with the rest of its environment kept, a source picked by its handle in either view — where its entity shows, over what is drawn — and its reach where its hierarchy places it, unscaled, level rings or whole spheres in 3D and none on the 2D screen layer, shapes picked and bounded by their rectangle, a screen entity shown at the viewport's corner, picked over the world and dragged in points, and the tile caches, tile edits and the overlays
    that serve them, the animators edited — read, undone, saved to their files and reverted, one left
    alone left as it was, served as edited, read from source — the play session — a game started on the scene being edited, refused one the
    registry lacks, its audio a bus of a real mixer paused with it, left paused by a step and taken
    whole with what it forgot when it stops, a pause the mixer has no room for refused and a bus it has
    no room to destroy destroyed once it has, a capture it asks for kept as the session's own copy of
    its path and dropped with play, the pads the editor holds the game's from its start and what it
    rumbled stilled when paused and when play stops, one from a game drawing no canvas not kept — carrying an edit across a selection, a scene's collections — opened with it, what
    they list that it lacks dropped, a deleted entity leaving them and undo bringing it back, a
    duplicate joining after its original and a paste joining none, the first save writing them and
    recording their file — what the editor returns itself refused by name: a game needing a device, audio or a canvas
    its host cannot lend or failing to start, an entity lacking what drawing it needs and a screen
    entity with no screen, an entity with nothing to make a prefab of, a map or an animator the
    registry lacks, a new file where one is, a game library never built, a second program while one
    runs, a model's buffers and images never offered as unregistered — a 3D scene's document opened,
    edited, undone, duplicated beside itself, saved to the same bytes unchanged, refused a save its
    load would refuse and failing each allocation cleanly, each kind's document refusing the other's
    file; the helpers every kind shares on a 3D scene — undo, a reparent kept in place, a copy offset
    in every axis under a turned parent, a paste, a tag, a collection; a 3D scene's rows; the 3D view's
    segments cut at the near plane, a box framed tight from any turn, the grid's gap, picking by
    triangles — handles first, the nearest mesh, a stretched and turned one where it is drawn, one not
    built passed over, each mesh's triangles loaded through the assets once and given back — a drop landing where its ray does, the 3D gizmo's snap, carry and write-back,
    meshes listed by name — bodies fitted to a shape or a sprite — its trimmed content, or the whole of a texture sprite, colliding where
    each draws at any turn, stretch and flip, refitted in the edit's undo step, dropped with what they
    fit and kept in the editor's file beside the scene or prefab, in uuid order — or a mesh, a box
    holding its corners at any turn and stretch, a sphere and a capsule kept, undone, saved and copied
    in a 3D document, colliders offered on a 3D scene, a turn carried whole across a selection — the registry index, text's
    drawing cache, a backdrop refused once until the assets reload, a texture dropped as a sprite of it, drawn whole and left standing by an animator, the Assets panel's texture refused once until a reload, a sound previewed through a real mixer with no output on a bus of its own — silenced with it alone, left playing when a game's bus is destroyed, stopped, played again from the sound held and taken with its bus — a sprite added naming the registry's first atlas or texture through its source and a source its first sound, the registry index naming sounds, an image suggested as sRGB, the commands the Game and File menus run on a project and the level of a build's line; a game's own components added to each selected entity lacking one at its default, an edit carried as the one field it changed, the last removed taking the game component with it, and drawn by the game's description, by their JSON without one, and as JSON where the game describes none; the rig document — a rig opened and saved unchanged to the bytes it was read from, a bone added, renamed through every reference, reparented where it rests, moved and removed with what names it, each one step undone and redone, a linked side following its other side's place, turn, length and shape and keeping its tone, a shape and the bones at a bone's end kept with its length, a save the engine refuses refused by name with its file left as it was, test poses and reference images kept in the editor's file beside a rig file left the engine's and read back, a pose's overrides, an autosave two seconds after the last change and none of a refused rig, each allocation failed in turn leaving a rig the engine reads, its history recording a whole command or none, each edit failing each allocation in turn leaving the document as it was or the edit whole; a bone a kept mesh is weighted to refused removal by the part's name, a reparent breaking an ik chain refused naming it and one between stretched parents refused, renames reaching saved poses and a clip keying the old slot refused by the build's check, removals clearing turns and reaches from every pose, a new shape keeping a sprite part, a free name for any stem, an index held across frames stale once bones change, an editor file that cannot be read never written over unless chosen, a file changed on disk read again when saved and holding every save while not; the document in front following the panel of a document that took the focus and nothing else; world angles turned into rotations to the parent and back under turned, stretched, mirrored and sheared parents, a start point into a place in the parent; sides found by suffix; the starter a rig the engine reads standing on the ground, its arms 20° forward; and picking every bone under the cursor frontmost first, the frontmost kept past the most it lists, a click again in one place taking the next.

  What it leaves out needs a device or a window: the next two steps, `test-audio` and the smoke
  tests. Add roots to `Modules` in `build/internal/modules.zig` and their steps to `addTests` in `build.zig` as
  they gain tests. **A module needs a `test { _ = @import(...); }` block in its `root.zig`** naming
  the files with tests — without it the test binary builds, reports success and runs nothing.
  - **Both halves are required, and the failure is silent twice over.** A module with no test step
    runs none of its tests, and a step whose root only re-exports files as `pub const` imports
    collects **zero**: Zig collects tests only from files the root pulls in *for analysis*. The step
    reports "success" either way. If a new test step shows no count in `--summary all`, that is this.
  - **Every test root names every file of its module**, tests or not, directly or through a
    namespace file's own block — so a test written later runs the day it is written. A file is left
    out only when the test root's build module cannot compile it: the runtime's program (`main`,
    `runtime.zig`, `platform/`'s backends), which needs the backends and an app; and `asset_registry`'s
    `ops.zig`, a module of its own with its own test step.
  - **The count includes one per collection block.** Zig counts each `test { _ = @import(...); }` as
    a test, so `71/71` can be 64 named tests plus seven blocks. Compare against named tests plus one
    per block when checking that a file is collected.
- `zig build test --fuzz[=<n>] --release=safe` — the same tests, with every fuzz test's input searched
  for a failure by Zig's coverage-guided fuzzer: until stopped, or for `n` runs (`1M`). Only the test
  binaries holding a fuzz test are rebuilt for it, instrumented; what it learned stays in
  `.zig-cache` for the next run, per optimize mode. A failure prints its panic and trace. Never part
  of `test`. See `### Testing`.
  - **`--release=safe`, not the debug default.** The fuzzer gives each run a fresh testing allocator,
    which in a debug build unwinds a stack trace for every allocation: the tilemap's round trip,
    a JSON write and parse, then spends most of its time unwinding.
    ReleaseSafe records no traces and keeps every safety check — overflow, bounds, leaks — which is
    what the fuzzer is looking for.
  - **Every test binary is run again, uncached, and each that logs prints a `run test w` block
    ending in `failed command`.** That is the build runner showing a passing binary's stderr — the
    warnings tests provoke on purpose — not a failure; the build's exit status and a `failed` or
    `terminated` line are what say one is.
  - **One fuzzer per test at a time.** A second `--fuzz` run while one is going panics with
    *"corpus of '…' is in use by another fuzzer"*.
- `zig build test-gpu` — the Metal backend against a **real headless device**: the global bindless
  tables (index assignment and reuse, a destroyed texture's element held while a recording frame may
  name it and not for a canceled one, a full table waiting for what was destroyed, offscreen runs reclaimed across resizes with the
  frame-slot index at depths 1/3/4), per-slot buffer GPU addresses, readback, the device's limits —
  its sampler table, anisotropy and constants — texture uploads (a mip chain in one write, staging
  offsets aligned, a BC7 chain in rows of blocks and a region of part of a block refused, a chain
  the texture cannot hold refused, a second write refused), the
  frame-scoped-write rejections, a surface on a layer no window shows read back as its frame presents
  it — in its own order, sRGB-encoded, every pixel — and each refusal by name, offscreen frames headless with every slot reused, a canceled frame
  and a refused render pass leaving their targets as the last submitted frame left them, a depth target written by a pass with no color and sampled by the next at frame depths 1
  and 3, a static index buffer written and bound with 32-bit indices, a sampler asking more anisotropy than
  the device allows held to it, stencil targets refused at creation, a target of four samples resolved
  into one — its color and its depth, the depth then attached — and refused a read, a pass mixing
  sample counts and a resolve that cannot take its samples, a pass's time on the GPU read once its
  frame finished — the newest such frame's, longer for more work, none for a slot no pass named or a
  canceled frame — counters read once their frame finished,
  what its shaders added from zero, the newest frame that asked, kept when its slot is asked for again
  and not a canceled frame's — mesh shaders: a mesh
  pipeline drawing as many threadgroups as a dispatch counted, each its own vertices and the triangles
  over them, its constants reaching the mesh stage, and each refusal by name — compute: a dispatch writing each
  thread's value once in groups of its shader's size, a pass reading what the one before it wrote frame
  after frame at depths 1 and 3, a draw taking the instance count a dispatch wrote, cleared each frame,
  indexed or not, and each refusal by name — and
  a shader that does not compile refused with the compiler's message logged; each error the backend returns itself, by name — a handle it never issued, a description it
  refuses, a second frame or pass, a full table, a staging budget exceeded, a device that
  cannot start as configured; and the engine's live world on that device (`tests/world/`), since it draws through a
  renderer — its scene's settings taken, its entities spawned into its systems with their ids, a
  turning body turning what is under it and a bodied grandchild moving once, a dynamic body under a
  moved parent left where physics put it, an entity slid placed
  where its body went at once, a removal taking descendants and their drawables, a child removed leaving
  its siblings under their parent, a world's drawables
  going with it and another's staying, a frame between steps drawing what the last step moved between
  where it was and where it is — two steps in a frame from where the last began, a teleport where it
  went at once, a removal drawn no more, the camera kept as each step began — an entity's draw offset
  moving its own sprite alone, never its body, its child's sprite and body or its depth, carried by a
  move, drawn halfway between steps and taken at once by a teleport, identity drawing it where it
  is — a scene's prefab
  instances spawned over the real asset
  manager, a game's own components read typed from its scene and a prefab spawned and dropped with their entity, one the game's type refuses failing the world by name, its physics view drawn through its renderer's lines, its sources in a real mixer — heard at their world placement's x and y at z 0, on the screen layer unplaced, moved with their parent — heard on the other side once a frame hands a move across the listener over — and stopped with it, into the bus the world was given, and with no audio no instance and no sound loaded, and after a reload the next step playing a source again from the sound it replaced; a rig spawned from a scene and posed by its clip each step, its event reported once, its parts' points where they are drawn, its figure placed with its entity, parts swapped and added by the game and bones overridden, a rig of shape parts drawn round and tapered where its bones pose it and a shape swapped in by the game, one not whole refused by name, an id of another rig refused by name and one past what the rig has, a mesh part skinned by its bones each step and drawn where they bend it, moved with its entity, an ik target set in the world turning its bone, kept where it was put as the entity moves — posed again at once when moved after its step — and cleared, its groups drawn as silhouettes made from its file, each pose naming its slots' members, their bones and their looks and the groups' light as its clip keys them, its clip advanced, sped and moved by the game while it plays, its event reported once in the step after and each refusal by name, clips on its layers through the world's calls — added and weighted, the weight changed live, limited to a mask by its id, each layer's clock its own and its events reporting their layer, stopped by a fade, a mask of another rig or past its own and a layer past the rig's refused by name; and on the pipeline's fixtures loaded
  by the device's asset manager, a texture sprite spawned and one an animator names left standing, a
  sprite its atlas lacks refused, an atlas or a font whose layout cannot be read or used, a texture
  no baked texture or baked from other metadata and a normal map not its page's size each refused by name; and the live 3D world (`tests/world/world3d.zig`) — its
  drawables placed at their hierarchy's matrices, a parent moved carrying what is under it, a frame
  between steps drawing a moved and turned entity and what is under it halfway — with no draw offset
  at the blend of its transforms to the bit — a teleport at once, a draw offset moving its own mesh
  alone, never its body or its child's mesh and body, carried by a move, drawn halfway between steps
  and taken at once by a teleport, a removal
  taking descendants and their drawables, two worlds in one renderer, its scene's settings taken, a 2D
  scene refused by name, its bodies — a kinematic platform carrying its child, a walker slid onto a
  collision mesh, a dynamic crate landing on one and left where it landed when its parent moves, the
  physics drawn into its renderer's lines — its sources in a real mixer heard at their entity's place
  under a turned parent, moved with it — heard on the other side once a frame hands a move across the
  listener over — and stopped with it, none with no audio, after a reload the next step playing it
  again from the new sound — and a mesh ready once waited for — its vertices
  addressable, a texture per page — and freed by its unload, a mesh's clusters loaded into a buffer of their own beside the vertices
  they name and their triangles, a mesh whose layout cannot be read or used, whose buffer is short, long or indexes past
  its vertices, or whose cluster strays more than its parent each refused by name, a wait on an
  asset nothing loaded refused, and a world made from a scene requested without blocking loading
  nothing the load did not list; and the runtime's headless canvas (`src/runtime/device_tests.zig`) —
  its window's size at a content scale — its points times the scale in pixels, the scale answered —
  its offscreen target in a window's format, drawn into, and a capture run
  writing the frame it is due on as the PNG of what was drawn, every headless frame counted as
  presented — a run drawing only its captures drawing the frames due, the one after an ask and the
  last and nothing between, its files numbered as a run drawing every frame numbers them, stored
  uncompressed when the environment asks — and on the
  backend, what is destroyed and staged between frames freed with no frame begun. Always run, never cached: the device and its driver are inputs the
  cache cannot see. Never part of `test`. See `### Testing`
  below.
- `zig build test-audio` — the audio output (`coreaudio_api`) on this Mac's **real default output**,
  rendering silence, so nothing is heard: the unit taking the format it was made for — 48 kHz stereo
  f32, interleaved — its render called with whole frames once started, never once stopped and again
  once started again, a format the unit cannot take refused by name; and a buffer handed to the
  callback rendered only in whole frames, the rest silenced, nothing rendered into memory no `f32`
  can be read from. With no output device it prints why and reports *skipped*. Always run, never
  cached: the device is an input the cache cannot see. Never part of `test`.
- `zig build bench-physics --release=fast` — times `Simulation.findContacts` at 256 to 16k bodies on
  a static and a moving simulation, `Simulation.step` with every body dynamic at 1, 4 and 8 sub-steps, and one
  `castRay` and one `castShape`; then what a tree in the broad phase would change — the bodies in a
  narrow column, sort-and-sweep's worst case, and a frame of 1024 short rays; and `physics3d` the same
  way — detection still and drifting, a step at 1, 4 and 8 sub-steps and asleep, rays, box casts and a
  frame of ground rays (`bench/physics.zig`). Refuses to run in a debug build. Benchmarks live
  in `bench/`, beside `tests/`; never part of `test`.
- `zig build bench-render --release=fast` — times `Renderer3D` on Metal (`bench/render3d.zig`): a city
  of 4096 boxes, one in eight masked, under a shadowed sun and bloom, at 0, 64, 256 and 1024 point
  lights, a small scene of 64 boxes, 256 spheres of 65 536 triangles drawn whole and at their
  levels of detail, and 2 025 of the fixtures' clustered sphere drawn whole, at its levels and by its
  clusters, at 1920×1080 and four samples one frame at a time —
  each pass's time on the GPU (median and 95th percentile), the clusters' culls among them, `render`'s
  on the CPU, and what was drawn, clustered — the clusters' triangles as the GPU counted them — and culled. Refuses a debug build.
- `zig build test-golden` — on the Metal backend, against a set of references: one fixed scene
  through `Renderer2D` → readback, compared against `tests/rendering/references/scene.png` and against hand-derived probe pixels; background layers
  through `Renderer2D.drawBackground` against `background.png` and their own probes; nearest and linear quads, and nearest and linear background layers, in one frame each, probed at a texel boundary; a quad with no texture drawn as exactly its tint; a hand-made BC7 texture drawn as its blocks say, its last row of blocks past its edge included; quads clipped to rectangles of the output, one the output cuts, one wholly off it, and an unclipped quad after them; a distance-field quad as its tint inside a hand-made disc's edge, the clear outside it and between on it, and drawn smaller than its texels, each pixel covered by its share inside a straight edge; a quad cut to its ellipse — a disc, a ring, and a textured quad drawn from part of its texture — its tint inside, the clear outside and between on the edge; a rig's shape parts — a capsule round at each end where the box it spans is not, its edge between, a rounded corner, an egg narrower at its tail than an ellipse, a taper and the overlaps past its head and tail, parts turned, mirrored and stretched across, a shape and a sprite part each over the other in the pose's order, and a shape outlined in a silhouette round its own outline, and its edge between pixels spread a pixel either side past its quad's edge, straight and turned; an outlined rectangle drawn as a band inside its edge, each pixel once; text in the fixtures' baked Inter against `references/text.png` and its own probes; a text's shadow under it on the screen layer; a screen-layer quad on exact output pixels whatever the camera does, encoded once on an sRGB and a unorm output; the environment's tonemaps and exposure, lights over an ambient, unlit quads in the dark, a normal-mapped quad lit from either side, turned, flipped and rotated in its page, each case as two triangles too, and bloom's spread; a texture drawn as two triangles matching it drawn as a quad pixel for pixel, nearest and linear, a mesh bent by moving its center vertex sampling the texels it took along, a triangle sorted and blended between two quads by depth, and one covering the view with every corner off it drawn beside culled ones; a quad and a background layer at half size sampling
  their first mip level; and one fixed ImGui frame through `imgui_integration.Renderer`, against
  `references/imgui_{srgb,unorm}.png` and its own probes, plus an offscreen target shown as an ImGui
  image at depth 3 and an app image's filter, nearest and linear, and an output of another format, a
  user callback and an ImGui texture it cannot upload refused by name; and a frame that fails drawing
  nothing it recorded in the next; a rig posed by a real rig set and handed on by `RigFigure`, drawn as
  posed and tinted by the figure; and the 3D renderer on meshes made in code and loaded by the real
  asset manager, against `references/scene3d.png` and its own probes — a quad upright, its texels times
  the ambient, through an sRGB and a unorm output, a back culled and a double-sided quad drawn, a mirrored
  instance drawn mirrored, a mask's hole, the nearer of two quads in either order through a perspective
  camera, and its light — a sun square on and at 60°, a metal, a point light at a distance and past its
  range, a normal texture's normal from either side, occlusion — each derived by hand, a group's
  second sun refused by name, a detail map — its color over its average, only what is finer than the
  mesh's texels and nothing at no strength, a mesh textured with the detail's own mip level drawn as the detail's whole texture, nothing added where a pixel spans more than a mesh texel — both through each of its projections — its normals by their slope less their average, projected by how its triangles face rather than their vertices' normals, laid across
  the mesh's own space as it turns, and one repeating at no size refused by name — and the sun's shadow — the ambient alone in it, lit beside it, between
  on its edge, the occluder lit, a mesh casting none and a ground past the shadow distance lit — and
  bloom spreading a bright quad's light, less with distance, and none without it; a measured frame
  timed in each pass it ran and in none it did not, counting what it drew, culled and bound; an edge inside a
  pixel covering its share of the pixel's four samples and the pixel whole at one, a mesh near the camera
  drawn whole and far away at its simpler level, its shadow at the same, the fixtures' clustered sphere
  — at a bound of no pixels its clusters drawing the full surface and its shadow as its levels do, both
  culls timed, and at bounds mixing depths of its hierarchy, near, far and turned, no crack inside its
  outline and a coarser one far away, and what the GPU chose read back — the full surface in the scene
  and its shadow, a coarser cut far away, none hidden — the coloring of what the level of detail drew — each triangle
  one flat color, not its neighbor's, a submesh drawn by its levels one color at a level and another
  at the next, the clustered sphere changing color only where its clusters meet — point lights by cluster —
  sixty-four at one place drawing as one of their whole intensity, one round a corner of four tiles on
  a slice boundary lighting all four quarters, a fragment finding its own slice's lights however far
  the slices reach — and a masked
  material's cut edge between at four and cut whole at one; a rig's group as one silhouette — an
  outline at its width in figure units at two zooms and in points, a later run covering a slot drawn
  before it and a slot drawn after covering the group and its outline, against
  `references/silhouettes.png` and its own probes, the shade away from its light, a tone and its fade
  from a bone, a slot's soft edge over an earlier one the two mixed as each would draw toned by itself, a fringe too faint to be half its pixel leaving the inner edge and a shadow on the slot under it, a slot drawing no inner edge, a slot faded past covering any pixel drawing none either, a light in the figure's frame shading a mirrored figure on its mirrored side, an inner edge far from its bone and none near it, a shadow on earlier slots alone, a
  group crossing the output's edge shaded only where it is, and a mesh member drawn frame after frame
  on one renderer as the images grow for a taller pose and shrink back; and lines for one
  frame — as wide as asked and their color exact through either output, an edge inside a pixel
  covering its share of it, hidden behind a quad and shown
  before it, drawn from where they come into view from behind the eye. `EGG9_UPDATE_GOLDEN=1` rewrites the reference. Never part of `test`.
- `zig build editor -- [<project dir>]` — build and run the editor (`editor/`) on a project, else the
  one opened last; it opens, makes and switches projects itself, in place (`editor/CLAUDE.md`).
- `zig build new-project -- <dir> --name=<Name>` — make a project in a new or empty directory
  (`--bundle-identifier=` too, or `com.example.<name>`): a `build.zig` on egg-9 by path, a game with
  empty callbacks, a registry and a first scene, ready for `zig build editor -- <dir>` here and
  `egg9 build <dir> run` (`src/tools/project_init/`). Root-only.
- `zig build test-project` — a project generated into the cache on this checkout by path, and the
  examples cloned into it at `examples_commit` (needs `git` 2.49 or later and the network once per
  commit), each built by the installed editor's `egg9 build .
  install export game-library` against this checkout: their games, exports and game libraries; and
  plain `zig build` in the generated one refused. About a minute from cold; never part of `test`.
- `zig build docs` — the API reference, generated by Zig's autodoc from the doc comments of the
  engine (with what it forwards: `math`, `utils`, the `asset` vocabulary, `core`'s interfaces) and
  `application`, into `zig-out/docs/`. Autodoc loads wasm, so serve it to read it:
  `python3 -m http.server -d zig-out/docs`. Never part of the default build.
- `zig build engine-shaders` — recompile the engine's own shaders (the renderer's and
  `imgui_integration`'s) into the SPIR-V committed beside them and convert that to the MSL committed
  beside it, each mode's variant; what an edit to
  one needs, since a build embeds the committed files and `test` fails on a stale one
  (`build/CLAUDE.md`). Writes committed sources; never part of the default build.
- `zig build imgui-bindings` — regenerate Dear ImGui's C wrapper and its description from the pinned
  ImGui and dear_bindings; needs a `python3` with `ply`. What moving ImGui to a new version starts with
  (`src/tools/imgui_bindings/CLAUDE.md`). Writes committed sources; never part of the default build.
- `zig build --fetch` — fetch all `build.zig.zon` dependencies (needed once for offline builds).
- `zig build system-install -Deditor-kind=portable` — install the editor as an app in `/Applications`
  (`-Dapp-dir=<dir>` elsewhere), from a checkout with every change committed (`-Dallow-dirty` to
  install anyway). Run it again to update the installed editor (`editor/CLAUDE.md`, "Installed on
  the system").

In a project (an example, or one `new-project` made), each step run by the editor or through
`egg9 build <project> <step…>`, which runs `zig build <step…>` there with the editor's tools — `egg9`
is installed beside the editor, `zig-out/bin/egg9` at egg-9's root:

- `run` — build and run the game; `install` installs it and its assets, into
  `<install-root>/Resources/<app>/Assets/` for a `.default` build (per app, so two apps in one
  `zig-out` do not overwrite each other's manifest) and `Resources/Assets/` inside a packaged one. For
  a `.default` build that is `manifest.json` alone in that directory; the artifacts stay in the
  build cache and the manifest names them absolutely. For `portable` the artifacts are installed
  beside it. Asset *sources* are not installed for any kind, and there is no separate "build the
  assets" step — installing is what produces them.
- `-Dkind=default|portable` — how the game is installed: for development, or packaged as a `.app`
  to run on any Mac. `-Deditor-kind=` is the same choice for the editor, at egg-9's root.
- **The GPU backend and the window system are the target's**, never an option: Metal on Cocoa, the
  one target the build accepts — it refuses any other at configure time, naming the `vulkan-glfw`
  branch (`build/CLAUDE.md`). A program names neither (`.window_system = .{}`). Cocoa is driven by
  AppKit's run loop (`src/cocoa/CLAUDE.md`).
- `export --prefix <dir>` — the game packaged to ship, installed `portable`, compiled into the runtime.
- `game-library` — the game as a dynamic library, which the editor loads and reloads.
- `asset-reg -- <command>` — edit the project's `assets/registry.json` through `asset_registry`:

  ```sh
  egg9 build . asset-reg -- add --texture=textures/hero.png --color-space=srgb
  egg9 build . asset-reg -- add --shader=shaders/post.frag --stage=fragment
  egg9 build . asset-reg -- add --tilemap=tilemaps/ground.json
  egg9 build . asset-reg -- set --name=hero --color-space=srgb
  egg9 build . asset-reg -- remove --name=hero
  egg9 build . asset-reg -- list
  ```

  **Opt-in and never part of the default build**: it writes a committed source file, and the
  artifact graph is built from `registry.json` at *configure* time, so an asset you add is visible
  to the *next* `zig build`. The `--` is forced rather than chosen — see `build/CLAUDE.md`. The
  binary is installed with egg-9's tools too, and `--registry` is optional — it falls back to the
  nearest `registry.json` at or above the working directory.

Formatting is the only lint: `zig fmt --check`, run by `zig build test`. Window, surface, drawable
and input have no automated coverage; those are verified by building and smoke-testing the platformer
(see below).

### Testing

**Pick the tier by one question: does the thing under test need a device?**

- **No → a unit test in `zig build test`**, in the same file as the code, never `pub`-ified for the
  test's sake. Formats and parsers, maths, draw order, culling, path schemes, flag generation.
- **Yes, and the API conversation *is* the subject → a device test in `zig build test-gpu`**, in
  the backend's `tests/` (`src/metal/tests/`), one file per subject, on the shared device from its
  `harness.zig`. Resource lifetime, table bookkeeping, frame-slot logic, limits queries, and error
  paths only a real driver produces.
- **Yes, and the subject is what reaches the screen → `zig build test-golden`**, in
  `tests/rendering/`. Orientation, blending order, color encoding, sub-rects: everything whose
  failure is a wrong picture rather than a wrong return value.
- **Yes, and it needs an audio output → `zig build test-audio`**, in the output's `tests/`
  (`src/coreaudio/tests/`), rendering silence: the format the unit takes, when its render is called
  and when it is not. What is heard — a device change, a sound — is checked by hand.
- **Yes, and it needs a window → the platformer's smoke test** below. Nothing else covers presentation.

**Where a test file goes follows from what it tests, not from which tier it is in:**

- **A test of a file's own logic sits in that file**, usually because it needs the file's private
  declarations — `computeDrawOrder`, `packQuad`, `tileQuads`. Most unit tests are this kind; the
  exceptions are whole-format round trips that reach nothing private, which get a `*_test.zig` beside
  the code (`scene/storage/store_test.zig`, `asset_manager/manager_test.zig`).
- **A test that sets up real resources and checks behavior through the public API gets its own
  file, inside the module it tests** — `src/metal/tests/`. These reach nothing private, so sitting
  beside the code buys nothing, and each one exercises several files at once.
- **A test that crosses modules lives under `tests/` at the repo root**, named for its subject. The
  golden test is the engine's render systems running on the GPU backend, imported as `gpu_backend`
  and built once per backend (`modules.zig`'s `DeviceRoots`): it cannot live in `src/engine/`, whose
  module is backend-agnostic and cannot import a backend — a file there that
  its own module cannot compile is a trap for whoever next tidies the engine's test block. `src/`
  stays modules only.
  - **Recorded exception: a test of one module on an artifact the build makes** lives there too —
    `tests/shaders/committed.zig`, the engine's committed shaders against their sources compiled. Its
    input is a build step's output, which only a test root of the build's (`TestRoots`) can be handed.

The rules that come with it:

- **Don't fake `Gpu.Context` or `CommandBuffer`.** They are 39 and 23 non-optional vtable
  entries, so a fake is a compile error after every interface change; a fake must mint and keep
  handles the way the backend does before a second call means anything; and the subtle parts — when a destroyed resource may be freed, which writes need a frame slot — are
  invisible to a fake by construction. A fake verifies agreement with the fake. The real device is
  reachable headless (`presentation = false`), so there is no reason to.
  - **The exception: fake an interface of about one method when the subject is the *caller's*
    control flow.** `Frame` is one method, and `renderer2d/SpritePass.zig`'s `testFrame` is what lets
    `"draws do not survive a frame that failed"` drive `render`'s error path with no device.
- **A logged error fails a device test for free.** Zig's test runner fails any test that logs at
  `.err` — no `std_options` needed (and none is possible: the runner is the root and declares its
  own) — so a device test fails on a fault the backend logs on its way, not only on what it asserts.
  One caveat: warnings do not fail.
- **An error-path test must not hit a `log.err` on the way.** The same runner rule fails it. The
  error returns in `ResourceManager` do not log; a `void` cleanup path does (`src/core/CLAUDE.md`), so
  a test that destroys something twice will fail for the log, not the behavior.
- **Skips must be loud.** Without a Metal device the backend can drive, both GPU steps print why and
  report *skipped*, never passed; without an output device, so does `test-audio`. A skip that reads as a pass is "a test that passes is not a test that works" again.
- **A golden test needs probes, not just a reference.** The reference is generated by the code under
  test, so on its own it pins whatever the code did the day it was written. `tests/rendering/renderer2d.zig`
  also asserts a handful of pixels whose values are derived by hand in the comments beside them —
  the clear color's encode, which corner of the texture lands where, the blend of the overlap.
  Those are what fail on a wrong first render; the reference is what catches the drift no probe
  names — quads shrunk by a fraction of a pixel pass every probe and fail the reference.
- **One reference serves every backend**, compared within `reference.zig`'s tolerance, and the probes
  are the same: a backend drawing a different picture is a bug in it, not a second reference. Only
  the first backend's run rewrites a reference (`writes_references`), so two runs never write one
  file; a mismatch is written as `<name>.<backend>.actual.png`.
- **A test run prints nothing.** A test that provokes a warning on purpose raises
  `std.testing.log_level` to `.err` around the call that provokes it, and puts it back with `defer` —
  under `zig build test` the runner does not reset it between tests, so a level left raised hides the
  next test's warnings. Any warning that prints is then one nobody expected, and a `--fuzz` run, where
  every test binary runs uncached, prints its report alone. Zig's build runner shows a passing binary
  that wrote to stderr as a `run test w` block ending in `failed command`, which is why this matters.
- **A test is written where a bug could come back unnoticed** — data loss, a swallowed error, a
  plausible wrong result — and for each error a module returns itself (`### Code practices`). A fix
  that is plainly right on reading needs no test of its own.
- **Look at a regenerated reference before committing it.** `EGG9_UPDATE_GOLDEN=1` writes whatever
  rendered.
- **A fuzz test is a unit test whose input the fuzzer chooses** (`std.testing.fuzz`), for code that
  reads what a user hands it — a font's tables, a glTF model, an authored file. It sits in the file
  it tests, as any unit test does, named for the property it asserts.
  - **Its input is the file's own hand-made one, edited by `std.testing.Smith`**: a few bytes
    overwritten where `Smith` says, then the input cut where it says (`gpos.zig`'s `readEditedTable`).
    From a valid input the search starts deep — from random bytes a fuzzer rarely builds a `kern`
    feature — and with no input every `Smith` value is its least, no edit and no cut, so the corpus is
    `&.{""}` and `zig build test` runs the test once on the valid input. No corpus is encoded by hand:
    `Smith`'s encoding is std's.
  - **It asserts a property, not only that nothing crashes**: what every result must be — a value or
    the reader's own error, a table inside the font where its record says.
  - **A failure it finds becomes a named unit test** of the smallest input that shows it, beside the
    fix; the fuzz test stays as it is.
  - **It is checked by inversion too**: a planted bug the unit tests miss, found within
    `--fuzz=200K`.
  - **Nothing in C is compiled into a fuzzed test's module.** `--fuzz` instruments the module's C as
    well as its Zig, and the fuzzer defines no hooks for C's instrumentation, so the link fails with
    undefined `__sanitizer_cov_*` symbols. C a fuzzed module calls is a library of its own
    (`build/CLAUDE.md`), which `--fuzz` leaves uninstrumented.

### Verifying changes

- For changes that affect engine runtime behavior, prefer a build plus a short smoke test of the
  platformer over trusting the build alone.
- Run the *installed* binary directly so an interrupt signal targets the actual process, not the
  build runner:
  ```sh
  zig build install && ./zig-out/bin/egg9 build ../egg9-examples install && ../egg9-examples/zig-out/bin/Examples & pid=$!; sleep 3; kill -INT "$pid"; wait "$pid"
  ```
- Do not rely on interrupting `zig build run` — that can signal the build runner instead of the
  spawned app and leave the window open.
- Never run a game or the editor without sending an interrupt within a few seconds.
- If a build fails, confirm the failure is caused by your own changes before fixing it. If unrelated
  errors are blocking the build, ask before refactoring other parts of the code to make it pass.

### Plans

- **A plan that touches more than one part of the tree says where each change lands.** Tag every
  item with its part — **[engine]**, **[core]**, **[application]**, **[runtime]**, **[metal]**,
  **[mixer]**, **[coreaudio]**, **[config]**, **[assets]**, **[tools]** (`asset_registry`,
  `asset_baker`, the build), **[imgui]**, **[editor]**, **[examples]**, **[tests]**, **[docs]** — and an item spanning several with each of them. The reader can then see at
  a glance what moves in the engine, what is editor behavior and what is only an example, and
  check each against the rule for its part: engine code an app other than the editor would call,
  editor code nothing else would, an example that only uses the engine.

### How work is done

- **Straight to main, one commit per logical change**, however many a task takes.
- **`main` is macOS's; the `vulkan-glfw` branch is Windows' and Linux's.** The branch holds what
  only another platform needs — the Vulkan backend, the GLFW window system, where they meet, their
  parts of the runtime, the build and the editor, and their dependencies — on top of main. When
  another platform is worked on, main is merged into the branch, so the branch keeps its backends
  and follows main; the branch is never merged into main. Work that is not another platform's lands
  on main as above.
- **A task fixes what it uncovers.** A related problem found along the way is fixed in the same task,
  and the report says what grew beyond what was agreed.
- **The right shape over the smaller diff.** A fix that changes a function's signature changes it
  through every caller, however far that reaches; a local workaround to avoid the ripple is not one.
- **A design decision this file gives no basis for is asked, not guessed.** Where what the owner would
  want is unclear — a new kind of code, a convention not written here — ask before writing it.

### Sessions

- **egg-9 has one Claude session, the engine session**, and it is the only one that edits this
  repository. A game built on egg-9 has a session of its own, which never edits egg-9, as the engine
  session never edits the game.
- **Requests come from game sessions by message.** The engine session works out the API — asking the
  owner where these files give no basis — builds and tests it here, ships it and replies.
- **`main` is pushed once `zig build test`, `test-gpu`, `test-golden`, `test-project` and
  `test-audio` all pass**, with no further ask.
- **After each push** the editor app is reinstalled from the clean checkout
  (`zig build system-install -Deditor-kind=portable`), and the game session is sent the commit, its
  package hash (`zig fetch "git+https://github.com/frandberg/egg-9#<full sha>"`) and what it offers,
  so the game can move its pin at once.
- **Independent requests run in parallel as agents in git worktrees** inside the engine session, each
  merged into `main` when it is green — never as more sessions.

## Architecture

The codebase is layered strictly bottom-up; each layer only depends on the ones below it, and higher
layers depend on interfaces, not concrete backend types.

```
math, utils                     leaf modules — no engine dependencies
  └─ asset                      asset vocabulary and file formats (utils, for `Uuid`)
  └─ core                       backend-agnostic interfaces (src/core/)
       └─ engine ("egg-9")      camera/rendering/scenes/physics, built on core interfaces
            └─ imgui_integration Dear ImGui on core + engine (src/imgui/)
       └─ application           the app contract: Declaration, Context, Request, Hosted (src/application/)
            └─ a project's game an app (engine + application) — egg9-examples'
                 └─ its program the game on the window system and GPU backend its target has
            └─ editor           scene editor app, on imgui_integration and file_dialog; plays a project's game

file_dialog                     the platform's own file dialogs, nativefiledialog-extended inside (src/file_dialog/)
gpu_parts                       what every GPU backend is built from, on core: destruction queue, table indices, constants rules, SPIR-V's group size, what writes, passes and targets may ask
mixer                           core's audio interface in portable Zig, on core, math, utils and config: voices, buses, fades, pitch, placement (src/mixer/)
coreaudio_api                   the audio output on darwin-zig, no mixer: AudioToolbox's default output unit calling a render function (src/coreaudio/)
cocoa_api, metal_api            concrete backend implementations of core interfaces (Metal's on gpu_parts;
                                GLFW's and Vulkan's, and where they meet, are the vulkan-glfw branch's)
  └─ metal_cocoa_integration    where Metal and Cocoa meet: a layer on a window's view, the display link
       └─ runtime                glues backends + core + an application into one executable, and the mixer to coreaudio_api
```

The engine never names `application`, and the runtime never names the engine. An app — a game, the
editor — imports both: the engine for what it builds with, the contract for what it is
(`src/application/CLAUDE.md`).

**Audio is one implementation and one output.** `core.Audio` is implemented once, by the `mixer`, in
portable Zig — only the output is per platform, `coreaudio_api` on macOS. The output knows no mixer:
it calls a render function it is handed on the platform's audio thread (`Mixer.render`), and the
mixer knows no output. The runtime wires the two for an app declaring audio, as it wires a window
system to a GPU backend — no `*_integration` module, since neither side names the other
(`src/runtime/CLAUDE.md`).

### Structure

**This section is the source of truth for where code lives.** A module's `CLAUDE.md` that disagrees
with it is wrong, and so is the code it describes. An exception is recorded here, with its reason,
before it is written.

The tree is the map of the system: reading the directory listing alone should tell anyone where any
piece of work is done and where new work goes. Every rule below protects that.

**Where code goes**

- **A file lives in the subsystem whose work it does.** Drawing is the renderer's; a physics
  simulation's debug view is physics'; a format conversion is the format file's; a unit conversion is
  a utility. Name the subsystem before creating the file, and put it there. If none fits, that is a design
  decision: make the subsystem deliberately — a directory, a line in its `CLAUDE.md` — never a file
  dropped at the nearest root.
- **A module's root holds its facade and its principal type, nothing else** (`root.zig`,
  `backend.zig`). The root is for everything, so nothing specific may live there.
  - **Recorded exception: a test root sits at its module's root** — `runtime/tests.zig`,
    `runtime/device_tests.zig`, `editor/src/tests.zig`. It is the root of a build module of its own (the
    runtime's is a per-app template a test cannot instantiate, its device tests a module with the GPU
    backend beside it; the editor's tests need no window), so it is an entry point
    beside the facade, as `main.zig` is, not something specific living there. It names the files
    whose tests it collects and defines nothing.
  - **Recorded exception: a second program of a module sits at its root as well** —
    `editor/src/cli.zig`, `egg9`, the editor's command line. It is the root of an executable of its
    own beside the editor's, and Zig refuses an import outside a module's root directory, so the
    files it shares with the editor (`project/tools.zig`) are reachable only from there.
- **Each level of the tree holds one level of abstraction.** `src/engine/` holds systems only —
  `renderer2d/`, `renderer3d/`, `physics2d/`, `camera/`, `assets/`, `audio/` (the sound an entity
  plays from where it is, in either kind of world, as `camera/` serves both), `animation/` (an atlas sprite animated
  by an animator asset, as a state machine), `rig2d/` (a 2D skeleton of bones with sprite parts on them,
  animated by clips — cutout animation), `scene/` (what every kind of scene shares: how
  authored entities are stored and saved, the tag and its rules, and the hierarchy parents make,
  generic over a kind's components), `scene2d/` (the 2D authored side: what a 2D scene holds — the
  engine's 2D components, named together above the systems that own them — its prefabs, and a scene
  asset loaded and checked), `physics3d/` (3D physics, as `physics2d/` is 2D's), `scene3d/` (the 3D authored side: what a 3D scene holds — the engine's 3D
  components — its rules, and a 3D scene asset loaded and checked), `world2d/` (the engine's live 2D world, opt-in, above the scene and the
  systems: a scene's entities, the systems they move in — it owns physics and the animators — and
  their drawables in a renderer it borrows, updated and rendered as one), `world3d/` (the engine's live
  3D world, opt-in: a 3D scene's entities and their drawables in a `Renderer3D` it borrows), `ui/` (a game's own UI,
immediate-mode, drawn on `renderer2d`'s screen layer and above it as the worlds are). A system for one kind of
  world says so in its name — `renderer2d`, `physics2d`, `scene2d`, `world2d` — so its kind's
  counterpart sits beside it; `render_parts/` holds what more than one renderer is built from — the
  full-screen triangle, the pipeline cache, the per-frame record buffer, clip-space culling, the
  color encodes and tonemaps — never one renderer's internals another imports; `physics_parts/` the
  same for the physics systems — a body's kind, the collision layers and the query filter; `world_parts/` for the live
  worlds — their entities, placed with what is under them, removed with it and drawn between steps. A system's directory holds its
  parts and the components it consumes, each component in a file of its own, or a directory when it
  has parts (`renderer2d/sprite/`, `physics2d/BodyDesc.zig`). Nothing moves up a level because it is
  awkward to place.
- **A directory holds one concern, named for it.** A subsystem of more than one file gets a directory;
  a part's helpers live with the part.
- **Recorded exception: a module that is one small concern keeps its files at its root.** `math`,
  `utils` and `asset`'s identity and indexes are vocabularies — each file one leaf type or helper,
  none a subsystem of the others; `application` (the
  contract), `file_dialog` (the dialogs and the C library's entry points), `gpu_parts` (what every
  GPU backend is built from: the destruction queue, the global tables' allocator, the constants' rules, what a write, a pass and a target may ask, and which frame a slot's readings are),
  `mixer` (the mixer and its parts: what runs on the audio thread, the rings between the threads, the
  resampler and the placement's math), `coreaudio_api` (the output unit, its device tests beside it
  in `tests/`), `asset_registry`,
  `project_init` and `imgui_bindings` (each a tool and its parts — the last its generator beside the
  generated wrapper it reads, its templates and its config) are one concern of a few files — not
  `asset_baker`, which bakes one kind of asset per directory (`font/`, `mesh/`, `collision_mesh/`, and sounds
  to come), the glTF reading the last two share in `model/`. A directory per
  file there would say nothing its file name does not. The rule above is for modules of several
  concerns — the engine, the backend, the runtime, the editor — whose root is for everything.
- **Avoid grab-bags.** A file of unrelated helpers is a set of things that each belong somewhere
  specific. A subsystem may keep a shared-definitions file (`common.zig`) when several of its files
  need the same definitions and should not import each other; it holds that subsystem's shared
  vocabulary only, and a definition only one file uses goes back to that file.
- **Functions follow the same rule, one level down.** A function lives in the file of the concern it
  answers: the camera's NDC-to-world map is the camera's, not the background pass's; which formats
  carry stencil is `format.zig`'s, not the render pass's. A function written into the file that first
  needed it is the loose-file mistake again.

**Components**

- **A component belongs to the system that consumes it.** The sprite and the tilemap are the
  renderer's (`renderer2d/sprite/`, `renderer2d/tilemap/`); the body description is physics'.
  `scene/` holds the one no system consumes and the engine names itself — `Tag`; the transform
  every system places by is the math vocabulary's, a `math.Transform2D`.
- **A component two systems consume is two components**, one per system, each holding what its system
  needs — as an entity has a `Sprite` for the renderer and a `BodyDesc` for physics, both placed by its
  transform. What both need comes from a lower layer (the transform, the asset), never from each
  other, and the component never moves up a level.

**How subsystems meet**

- **Subsystems do not import sideways.** The renderer knows nothing of physics, physics nothing of the
  renderer. When work needs both, one side declares an interface the other fills — physics drawing its
  own debug view through a drawer it declares (`physics2d.DebugDrawer`), which the world fills from the
  renderer's line drawing.
- **Each system owns its hot data and decides its layout**, behind handles: the renderer its
  drawables, physics its bodies. Never a store outside a system holding what it works on, and never a
  central store of every system's data (an ECS): a system that lays its own data out can make it fast
  without anything outside noticing, so its public API is calls on a handle, never its entries.
- **Systems meet in three ways, and only three:**
  1. **Results flow through the world** (`engine.World2D`): a system reports what changed — bodies
     moved, frames changed — and the world carries each change to the systems that need it. No
     system calls another.
  2. **A question goes through an interface the asking system declares**, in its own namespace and
     its own terms, which the world fills from the system that knows the answer and passes to the
     call that needs it — never the answering system itself. A real type — a context pointer and
     function pointers, as `core`'s interfaces are — never `anytype` (design principles). A method
     called many times a frame takes a batch (a slice), so the indirect call is paid once per batch.
  3. **Game code may call any system directly** (`world.physics.castRay`): the game sits above
     everything.
- **Layering is enforced by the module graph, not by convention.** What needs two modules neither may
  see sits above both (the `*_integration` modules; an app, above the engine and the contract). A test that crosses modules lives under
  `tests/`; no module's test root imports a module its own code may not.
  - **Recorded exception: the editor's test root imports `mixer`** (`editor/build.zig`), which the
    editor's own code never names. The play session's bus — made, paused, destroyed with what the
    game left under it, kept when the mixer has no room — is tested on the real mixer rather than a
    fake `core.Audio`, for the reason the GPU's interfaces are not faked (`### Testing`): a fake agrees
    with itself, not with the mixer. A root under `tests/` cannot reach the session's state —
    `PlaySession` is the editor's, and its tests read the play's bus and its kept bus. So
    `@import("mixer")` is written inside those tests alone, never at a file's top level, and the
    editor's own module still cannot name it.

**Namespaces**

- **A namespace mirrors the tree**: one root entry per directory — its namespace, or the one type it
  exists for — plus the lower modules it forwards. A component sits in its system's namespace, as
  `physics2d.BodyDesc` does.
- **One spelling per thing.** Two names for one declaration means nothing has to choose, and callers
  split between them.
- **A facade re-exports; it does not define.** Types and functions go in files.

**One answer per question**

- Knowledge is written once, where its concern lives, and everything asks there — one rotation, one
  generational container, one place that knows each format. A second copy is a structural defect,
  not a matter of style: copies drift, and the next person extends whichever one they find first.

**Placement is structure, not naming**

- Moving code to where it belongs is never deferred to a naming pass. A rename — casing, spelling —
  can wait; a misplaced piece cannot, because whatever is added next copies its placement.

**Before writing code**

1. Which subsystem does this work? Put it there — file and function alike.
2. Is it a component? It goes under the system that consumes it; if two consume it, it is two
   components.
3. Does it need a module this one cannot see? It sits above both, or behind an interface.
4. Does the answer already exist? Use it; if it is in the wrong place, move it first.
5. Would an app other than the editor call it? If only the editor would, it lives in `editor/` (design
   principles, below).
6. Is its name the only spelling of it?

### Where the rules live

Each module's rationale lives in a `CLAUDE.md` beside the code it constrains — within the Structure
section above, which no module file overrides. Those files load only
when something in their tree enters context, so a change planned from the repo root sees this file
and nothing else — **read the ones your change touches before you edit anything.**

- `src/core/CLAUDE.md` — the backend-agnostic contract: `Gpu.Context`, the `Assets` service, the
  `Frame`/`CommandBuffer` recording API, the window-system and input vocabulary, and `Audio`. Read it before
  changing any interface a game, an app or a backend sees.
- `src/application/CLAUDE.md` — the app contract: what an app declares (`Declaration`), what it is
  handed (`Context`), what it may ask (`Request`), how something runs one (`Hosted`), what a program
  says of its windows (`Desc`), and why apps declare their canvases rather than make windows. Read it before changing what an app sees.
- `src/engine/CLAUDE.md` — `Renderer2D` and its private passes in `renderer2d/` (immediate sprite
  submission, the depth sort, capacity growth, view culling, background layers, the light, bloom and
  post passes, the screen layer, the scene images it owns and sizes from its output), the components
  it draws (sprites and their animation, tilemaps, text, lights), `Renderer3D` and its passes in
  `renderer3d/` (the forward and shadow passes on one draw list, meshes, 3D lights, the physically
  based shading), the cameras and controllers, scenes of either kind and both live worlds, entities,
  physics and its casts, a scene's audio sources, and what the engine facade exports. The largest of these; read it before touching any render path.
- `src/metal/CLAUDE.md` — the Metal backend: its two queues and their timelines, a frame's command
  buffers and drawables, uploads and residency, the global tables, darwin-zig's bindings, the macOS
  and device it needs, its limits. Read it before changing anything per-frame, any resource lifetime
  or anything in `src/metal/`.
- `src/cocoa/CLAUDE.md` — the Cocoa window system: AppKit's run loop calling the program, the view
  that takes the input, text through the input method, the cursor. Read it before changing anything
  in `src/cocoa/`.
- `src/coreaudio/CLAUDE.md` — the audio output: AudioToolbox's default output unit, the format it
  is made for, its render callback and the real-time rules it keeps, and why Core Audio's unit rather
  than AVAudioEngine. Read it before changing anything in `src/coreaudio/`.
- `src/metal_cocoa/CLAUDE.md` — where Metal and Cocoa meet: a layer on a window's view, and the
  display link that hands each frame its drawable.
- `src/mixer/CLAUDE.md` — the mixer: one rate, the resampler, gains moved a block at a time, the pan
  laws, and the real-time rules of the audio thread it renders on. Read it before changing anything in
  `src/mixer/`.
- `src/runtime/CLAUDE.md` — the frame and the drivers that call it, `init`'s errdefer discipline, the
  asset loader and the color-space trap. Read it before changing startup, shutdown or asset loading.
- `src/assets/CLAUDE.md` — the asset vocabulary, the registry, manifest, atlas, tilemap, scene, prefab
  and font formats and the page rules atlases and fonts share, and the pure-`std` invariant on
  `format/`. Read it before adding or removing a metadata field.
- `src/tools/asset_baker/CLAUDE.md` — the baker: fonts into distance-field pages, stb_truetype
  behind a shim, packing, and the kerning it reads itself; glTF models into meshes and collision
  meshes, cgltf and MikkTSpace behind a shim, meshoptimizer's ordering, the conversion into egg-9's space, a collision mesh's
  welding, real edges and tree, and what C would do with bad input.
- `src/tools/asset_registry/CLAUDE.md` — the registry tool: reflective flags, the one write path, the
  host-targeted module instances.
- `src/tools/project_init/CLAUDE.md` — the project generator: what a new project is, its templates,
  the names and the fingerprint, the path to egg-9.
- `src/tools/imgui_bindings/CLAUDE.md` — Dear ImGui's Zig bindings, owned: dear_bindings' wrapper
  committed for one ImGui version, the generator, the config, and why they are not a package's.
- `build/CLAUDE.md` — the build graph, `App` and `install.zig` packaging, the asset build graph and
  its host tools, shader includes, ImGui's and ImGuizmo's C builds, and the hazards that are not
  compile errors.
- `../egg9-examples/CLAUDE.md`, in the examples' own repository — the examples: a project like any
  other on egg-9 by URL, how to work on the engine and editor from it, its game choosing by a scene's
  kind, and its asset tree, including which assets are chosen rather than arbitrary.
- `editor/CLAUDE.md` — the scene editor app: its parts and what each owns, its project — built, run,
  exported, opened — the game played from its library and reloaded when rebuilt, playing it on unsaved
  edits, undo by diffing, tags and prefab instances,
  saving to the scene source, picking, the tile brush, text, animators edited and playing, and the scene lit as
  its game lights it.
- `src/imgui/CLAUDE.md` — `imgui_integration`: ImGui on the engine's interfaces, its renderer and
  texture protocol, the reflected inspector, the gizmo, viewports that are canvases, and fonts.
- `src/file_dialog/CLAUDE.md` — `file_dialog`: the platform's own dialogs through
  nativefiledialog-extended, why that library, and why it is called between frames.

`src/math/`, `src/utils/`, `src/config/` and `src/tools/fingerprint/` (the build's fingerprint, a
tool of one file, `build/CLAUDE.md`) have no file of their own: nothing has been decided
about them that needed recording. Don't write one to fill the gap — add a file when a decision is
made, and add a line here with it.

### Root build files

- **`build.zig`** (root) — the package's build-time API. A downstream `build.zig` doing
  `@import("egg_9")` sees this namespace and **nothing else**, so anything a consumer needs must be
  re-exported here: currently `App`, `project` (a project and everything built from it —
  `build/CLAUDE.md`), and an `assets` namespace holding exactly three things — `Tools`,
  `registryCommand`, `assetNames`.
  - **`assets` is declared member by member, not forwarded as a file.** `build/assets/assets.zig`
    also holds `createArtifacts`, `createManifest`, `artifact_names` and `manifest_file_name`, which
    are `pub` only because `install.zig` and `internal/modules.zig` import it by relative path and
    Zig has no friend visibility. A consumer never calls those: `App.install` is what produces
    artifacts, and there is deliberately no separate asset step. Naming three keeps the header's claim
    true, and the compiler enforces it — `assets.createArtifacts` is *"struct 'build.assets' has no
    member named 'createArtifacts'"*.
  - **Each pipeline helper takes only the tools it uses**, not the `Tools` bundle: `registryCommand`,
    `createManifest` and `assetNames` take the `asset_registry` executable, `createArtifacts` takes
    the shader compiler's, the shader converter's and the baker's — not the bundle, which would declare a dependency on every
    binary in every signature. `Tools` is what `project.add` reads from the editor and what `AssetInfo` carries. Modules
    and artifacts travel the other route — `dep.module("egg-9")`, `dep.module("asset")`,
    `dep.artifact("mr_glsl")`.
  - **The `b` you are handed is the caller's.** An exported function that does `b.path("src/…")` or
    `b.dependency("…")` resolves against the *consumer's* tree and `build.zig.zon`. Engine-owned
    packages and paths must be resolved through the engine's own builder instead — which is why `App`
    carries an `engine_builder: *std.Build` (`dep.builder` for a consumer), whose modules `App.create`
    clones the runtime from, and why `makeFingerprint` hashes that builder's `src/`, not the caller's.
    It is also why `createModules` stays in
    `internal/`: its `b.path("src/…")` calls make it uncallable cross-package by construction.

- **Shader compilation** — `mr_glsl` (a pinned URL dep) is the one GLSL→SPIR-V compiler, used by
  the asset pipeline, the engine's internal shaders and `imgui_integration`'s. It builds glslang and
  SPIRV-Tools from source, so `zig build` needs no Vulkan SDK installed. It has no runtime role in a
  game; the editor carries it, with the other build tools, beside itself (`build/CLAUDE.md`).
  - `build/internal/shaders.zig:compileShader` is the **single** place shader flags are decided
    (`--target Vulkan-1.3`, SPIR-V 1.6 — 1.5 for a mesh shader, `build/CLAUDE.md`), and every caller goes through it — the engine's shaders, the
    assets' and ImGui's — so no shader silently gets a compiler's Vulkan 1.0 default.
  - **SPIRV-Cross** (a pinned URL dep, built from source as `spirv_cross`) is the one converter from
    SPIR-V to the Metal Shading Language, a build tool carried beside the editor as `mr_glsl` is;
    `shaders.zig:convertShader` is the single place its options are decided. GLSL stays every
    shader's one source.
  - It has to stay a separate executable. build.zig's own binary is linked before `build()` runs,
    so no restructuring lets a linked-in compiler be called from a build script or from a custom
    `Step`'s `make`.

### Design principles

- **The engine is a library shared by games and the editor; nothing in it is editor-specific.** A
  helper the editor motivated belongs in the engine only if another app would plausibly call it too —
  `math.Grid.cellAt` (the tile under the player), `PanZoom2D`'s pivot (a map view's zoom),
  `Store.insertCopies` (copies of a group under fresh uuids). Editor behavior stays in `editor/` even when it looks
  generic: drawing an authored scene without its game, picking rules, carrying an edit across a
  selection, pausing and stepping a hosted game, serving a hosted game edited assets. Engine docs
  describe the general use, never "what an editor does with this". The test is one question: would an
  app other than the editor call it? A reason that merely sounds general is not enough — drawing a
  scene without its game, the editor's asset overlays, a scene's canonical copy, carrying an edit
  across a selection and pausing a hosted game all live in `editor/`.
  - **The platformer is a use case of the engine, nothing more.** Nothing is written for it alone: no
    tools of its own, no engine API shaped to its level. A feature it needs scaffolding for is a
    missing engine API (`../egg9-examples/CLAUDE.md`).
- **The engine exposes few types.** A value whose meaning is the using system's is the math
  vocabulary — a `math.Transform2D` is an entity's transform, its world placement and a quad's
  rectangle alike — and the parameter's name and doc say which; never a wrapper type that exists only
  to carry a meaning. Every type a user meets is one more to learn, convert to and from, and keep in
  step: a type earns its place by holding something no existing one does.
- Ownership stays explicit; no hidden global state, no engine-wide scene graph.
  - **The exceptions are named, and each is forced.** Handle minting (`utils.DistinctInt`) keeps one
    counter per handle type: identity, not state anyone reads, and atomic, since handles are minted on
    whatever thread calls an interface. **They are minted by whoever implements the interface**, not
    by its wrappers in the caller's binary: a game loaded into the editor as a library is a second
    binary with counters of its own, whose handles would collide with the editor's in the one
    backend's maps (`src/core/CLAUDE.md`). A `logFn` has no context, so a log sink is global (the
    editor's `log_sink.zig`); a signal handler has none either (`runtime/platform/shutdown.zig`); and ImGui's
    context is ImGui's (one `Gui` per process).
- `Runtime` owns the frame and the canvases the app declares: it makes their windows and surfaces,
  calls the app's `on*` callbacks and knows no game types. Scene and game data belong to whoever uses
  them — the game, or the host running it — never the runtime or engine core. An app declares what it
  needs rather than making windows itself, which is what lets another host provide the same things
  its own way (`src/application/CLAUDE.md`).
- **Composition is explicit; there is no layer stack.** A host calls what it hosts (`application.Hosted`)
  and decides when it updates, which events reach it and where it draws — the editor's pause, step
  and input routing are exactly those decisions. A stack of peer layers hands every layer every frame
  and every event in order, so each of them becomes a special case on the stack, and its usual
  "handled" flag stops a key release reaching what is beneath, leaving the key held there
  (`InputState.forwards` lets releases through for that reason). A stack would earn a place for
  several independent overlays that nothing controls — a console, a profiler — and then as an opt-in
  engine helper, not in the runtime.
- Subsystems may keep their own subsystem-local data stores instead of a central ECS.
- **`anytype` stays out of a system's interface.** What a caller from outside meets — a module's
  public API, an interface between systems — has a signature that says how to call it, and an
  `anytype` says nothing: the compiler catches a wrong use, but the type teaches nothing. Variants
  there are a tagged union (`Renderer2D.Drawable`), interfaces a real type; a performance cost is taken
  over it.
  - **It is fine where its signature has nothing to teach**: code generic over a type (the math
    vectors, reflection over a value — a settings file written, a drag payload offered), a protocol
    `std` defines (format arguments, `jsonStringify(jws: anytype)`), and a private helper that
    keeps a file's own code from repeating itself, every caller in sight (`backend.zig`'s
    `destroyAfterUploads`). Not discouraged there: spelling the type out would buy nothing.
- It's fine to shape an API for future expansion, but unsupported cases must stay explicit (prefer a
  compile-time failure over an API that implies support the implementation doesn't have yet).
- **A test that passes is not a test that works. Check it fails when inverted** — break the behavior
  it names and watch it fail, before trusting it. The shapes to watch for:
  - **An assertion that restates the implementation in different arithmetic**, which passes forever.
  - **A test that reaches past the function its name promises** to the helper underneath: a test
    named for `render` dropping its draws must drive `render` (through its error path, with a `Frame`
    that refuses to vend a command buffer), not call `discard` itself.
  - **A one-sided property**: a bound tested only for containing what it bounds is satisfied by one
    returning ±1e9; test that it is tight as well.

  `src/assets/format/AtlasLayout.zig`'s rotation tests are the standard: written to fail when
  inverted, not merely to pass.
- **"No callers" is not the test for dead code.** This is a game engine: it uses one corner of each
  vocabulary today and says nothing about the rest. `Format.Color`'s 220 variants, `BlendFactor`,
  `CompareOp`, `IndexType.u16`, `Filter.nearest`, `BlendState.additive`, the uniform/storage buffer
  bindings, the integer clear values — the backend implements every one, and `.nearest` is what pixel
  art needs the day someone draws some. A switch arm that works is an arm nobody has needed yet.
  Before deleting, ask the three questions that actually separate the cases:
  - Would a consumer of this interface plausibly reach for it, and does the backend honor it? **Keep.**
    Deleting makes the engine narrower, not cleaner.
  - Is it residue of a shape that was removed, or a second way to say something the interface already
    says? **Delete** — a data-type enum duplicating another, a usage tag duplicating `Format`'s own,
    a second write path that skips the validation the live one does.
  - Does it have no caller because its *shape* is wrong, or because it is unreachable by accident?
    **Fix** — a missing check, a latent bug, a path nobody has run on its platform yet.

  Two further traps: `Gpu.Write` looks dead and backs the write store, which is generic over buffers
  and textures, so the kind-neutral name is the right one; and a symmetric pair of conversions is
  worth keeping whole even when one half is unused — Metal's `fromMetalColor`, the inverse of
  `toMetalColor`, which only their round trip's test calls.
- Naming: `Gpu` for the backend-neutral device interface (`Gpu.Context`, `ctx.gpu()`, `Config.gpu`),
  `Frame`/`CommandBuffer` for frame-scoped recording, concrete backend names only where a concept is
  genuinely backend-specific, `*_integration` for modules bridging two concrete implementations.
  `root.zig` is reserved for the root of an actual build module, not just a directory's re-export file.
  - **`Gpu`, not `Graphics`, because the interface is the device, not its rendering.** Buffers,
    textures, samplers, pipelines, uploads, limits and readback are device-wide, and compute goes
    through the same context, because it shares those resources. Vulkan, Metal and WebGPU all draw
    the line the same way: one device, several kinds of work.
  - **"Graphics" means one thing: the graphics *kind* of pipeline or queue**, as opposed to compute
    or transfer — `createGraphicsPipeline`, `Pipeline.GraphicsDesc`, the backend's `graphics` queue —
    which is what tells a `GraphicsDesc` from a `ComputeDesc`.
- **`on*` is the callback convention, not a synonym for "render-ish".** It is reserved for the
  methods a host invokes on an app (`application.Hosted`) — `onInit`/`onUpdate`/`onEvent`/`onRender`
  — where the prefix is the signal that something *else* drives the call. A method the app calls
  itself is named for what it does: `Renderer2D.render`, and its passes' `render`s, so `onRender`
  means one thing whatever the receiver.
- **Don't spend a word twice.** `submit` means *queue* submission in this engine (a frame's
  `submit`, `TransferContext.submit`, the work a destroyed resource waits for), so the sprite pass's per-frame quad
  records are `Draw`/`draws` and the verb is `draw` — which is also the established immediate-mode
  verb (LÖVE, Raylib, Dear ImGui all defer rather than drawing at the call). The grouped per-quad
  payload is `QuadData`, not a name like "appearance": it holds `transform`, and is not only about
  looks.
- **American English, in names and prose alike**: color, center, meter, behavior, gray, canceled,
  normalize, toward. One spelling per word is "one spelling per thing" again, and it is the spelling
  of what the engine calls — Metal, ImGui, glTF, Zig's `std`.
- File and struct casing: **PascalCase** for types and for files whose struct has fields/members
  (`App.zig`, `Collections.zig`); **snake_case** for files and structs that act as namespaces
  (`modules.zig`, `install.zig`, `assets.zig`, `shaders.zig`). A quick check: if the file has
  top-level fields, it is a type.
- **Functions are named as verbs**: what they do — `findTagConflicts`, `loadTexture`,
  `resolveInstances`, `countMipLevels`. A noun-named function reads as a type or an enum tag even in
  camelCase: `tagConflict(tags)` beside a `TagConflict` type would leave unclear which is the function
  and what it returns. A plural verb returns every match; a singular one, one. The exceptions, each
  forced:
  - **`on*` callbacks**, whose prefix says something else drives the call (below);
  - **functions returning a type**, which are PascalCase like the type (`Store(…)`, `Context(…)`);
  - **plain accessors** reading what a value holds, where the receiver makes them read as a property —
    `ctx.gpu()`, `assets.texture(handle)`, `ctx.canvas(.main)`. A function that computes or searches is
    never an accessor, receiver or not;
  - **a value's other form**, computed from it alone with nothing to search, cache or allocate, which
    reads as a property of the receiver — `Transform2D.bounds`, `corners`, `mat4`, the camera's
    `viewProjectionMatrix` and `worldBounds`, `Atlas.Sprite.pageCorners`, `Body.placed`. A function
    placing a component by its entity's transform is a verb, `placeAt` on every component that has one;
  - **a `bool` result is named as a question** — `isSrgb`, `isTouching`, `contains`.
- **Types are named as nouns**: what one value of the type is — `Canvas`, `Declaration`,
  `TagConflict`, `Request`. The two rules keep a function and its result apart:
  `findTagConflicts` returns `[]TagConflict`, and neither could be mistaken for the other.
  - **A type holding many of a thing is named for them**: the plural (`Prefabs`, a cache of prefabs)
    or a collection noun (`Store`, `SlotMap`). Never a verb (`Resolve`), and never a word for a role
    with no content (`Helper`, `Util`, `Data` or `Info` alone — `QuadData` says whose).
  - **An enum is named for the choice it makes, and its tags read as values** where they are written:
    `on_close: OnClose = .ask`, `filter: Filter = .nearest`, `return .quit`.
  - **An error names what is wrong, as a state**: `error.TagEmpty`, `error.PrefabCycle`,
    `error.UploadOutOfBounds` — not the step that noticed it (`error.CheckFailed`). **Its subject
    comes first, then the state**: `AtlasLayoutInvalid`, `TagEmpty`, `HandleStale`,
    `SceneVersionUnsupported`, `SpriteMissing`, `AssetNameTaken`, `SceneFileUnrecognized` — so a
    subject's errors read and sort together, as `FileNotFound` does. One failure has one state word:
    `Invalid`, `Empty`, `Missing`, `Unknown`, `Unsupported`, `Taken` (a name or uuid one thing may
    hold), `Repeated` (a list naming one thing twice), `OutOfRange` (an index), `OutOfBounds` (a
    region), `NotBeside` (a path leaving its layout's directory). std's and a binding's own names
    (`OutOfMemory`) are kept as they come.
  - **A function returning a type is named for the type it makes**, PascalCase like it:
    `Store(Components, Settings, format)`, `Context(declaration)`, `CanvasName(declaration)`.
- **Avoid scene-graph complexity in the core.** Entities may have parents, and a parent is a
  relation, not a graph the engine keeps: each child holds its parent's uuid (`parent`, a component),
  nothing owns an entity, and nothing walks the scene each frame on the engine's behalf. Where each
  entity is in the world is computed from the scene by whoever needs it (`scene.Hierarchy`) — an app
  when it builds its live world, an editor when it draws — and a component is placed by that
  computed world placement, never the authored transform (both a `math.Transform2D`; the parameter
  says which). What a node tree would add — ownership, a per-frame update order, transforms kept
  in step behind the app's back — is what this keeps out (`src/engine/CLAUDE.md`, `scene/`).
- **An app's step is `application.hertz(60)`**, never `fromSeconds(1 / 60)`, which is `0`
  (`src/application/CLAUDE.md`).
- **A module logs under one scope, named for it** — `metal`, `cocoa`, `runtime`, `engine`, `core`,
  `utils`, `editor`. A program's own lines use the default scope (the platformer's game); lines relayed
  from elsewhere are scoped by their source (the editor's `build` and `game`). A scope is what a
  program filters by, and a program tunes modules — "quiet the GPU backend" — not files.
  - **Not a scope per file or per system**: a scope per file leaves the next file's lines out of
    whatever level was set, and the engine's warnings are all about authored data, each naming its
    subject ("atlas … has no sprite named", "scene …:"), so splitting them buys nothing. No module
    logs in the default scope, which nothing can tune and which prints with no origin.
  - **Levels are `std.log`'s, set in the program's root** — `std_options.log_level` for everything,
    `log_scope_levels` per module — which the runtime forwards from the app's root
    (`src/runtime/CLAUDE.md`). No module has a logging option of its own: a Zig program already knows
    where its levels live.
  - **The Metal backend defaults to `warn`** (`src/metal/CLAUDE.md`), listed after the app's own
    scope levels, so `.log_scope_levels = &.{.{ .scope = .metal, .level = .info }}` shows more.
    **Raising the global `log_level` alone does not**: a scope's entry beats it, so the scope must be
    named.
  - **A level says whose fault it is.** `.err` is a fault in the program itself — an interface misused,
    a broken invariant, an app's callback that failed — which no input should cause, so a test that
    fails on `.err` (the runner's rule) fails on a bug. `.warn` is bad input or an operation that
    failed: a file that will not parse, an asset missing, a fallback taken. Bad input is never
    logged at `.err`.
  - **A message is written once, where its detail is known.** The module that knows which file,
    field or name logs it, under its scope; whoever gets the error back adds its own decision — the
    editor's status line — and does not log it again. A fallback taken is always logged, once per
    thing rather than every frame: nobody else knows it was taken.

### Code practices

How code is written, beside where it goes (`### Structure`) and what it is shaped like (`### Design
principles`).

- **Zig's conventions apply wherever this file says nothing**: the language reference's style guide,
  `zig fmt`, and std's idioms.
- **Nothing is added for one case.** Before adding a type, a helper, a module import or a build
  change, solve the problem where it arises, with what is there: std, the module's own code, the
  test itself. A test works around its tools' limits inside the test, never through a new utility in
  a library module; a module's public surface grows only by what its users would call. Every
  addition is one more thing the next reader learns and keeps in step, so shared machinery that does
  seem needed is proposed first, not written.
- **What std or a pinned dependency provides is used, not rewritten** — a container, an allocator, a
  parser, a test tool. egg-9 writes its own generic piece only when nothing provides it *and* several
  places need it, as `utils`' `SlotMap` and `BoundedArray`; a limit of std's met in one place is
  worked around in that place.
- **A public function names its error set.** Every `pub` function returns a named set — a constant
  (`pub const LoadError = …`) or `error{…}`, composed with `||` from the sets it passes on — as std
  names its sets where they are a contract (`Allocator.Error`, `File.ReadError`). It is what callers
  switch on, what autodoc shows and what tests assert, and an error added to it breaks each caller
  that switches exhaustively, which then decides what it means. A private function infers its set,
  unless a test names one of its errors: then the set is a contract too.
  - **The set is exactly what the function can return**: every member reachable, none missing. A
    member that cannot happen sends every caller to handle it; the compiler refuses a set too small
    but never one too large, so a set is written from what the compiler infers for the function
    (`@typeInfo` of its inferred set), not from what it seems to return, and shrunk with the body
    when an error stops being reachable. A set shared by several functions — a format's
    `ValidateError` — is shared only by functions that each return all of it.
  - **A named set catches what passes unnoticed.** An error a callee starts returning is a compile
    error at the `try` that would pass it on — `error.WriteFailed` from an allocating writer standing
    in for out of memory.
  - **A set that depends on a type or a configuration is derived from it**, as std's are
    (`std.json.ParseError(Source)`): `Manager(config).LoadError`, `Hosted(App).StartError` from the
    app's callback, `Runtime(desc).InitError` from what the platform configures.
  - **The exceptions**: `main`, Zig's entry point; code compiled only into tests — fixtures, test
    apps, fakes; an implementation behind a `core` interface, which keeps its own inferred set inside
    the narrowing thunk that wraps it (`src/core/CLAUDE.md`); and std's protocol hooks
    (`jsonStringify`).
  - **Each error a module returns itself is provoked by a test that names it** (`expectError`), on
    the public function that returns it. Errors passed through from std or a lower module — a file
    system error, out of memory — are that module's to test; out of memory is tested where a swallow
    would lose data (below). An error a module catches itself and never returns — a transition left
    out, a sprite left standing — is tested by what it does instead.
    - **An error only the platform causes is untested**, and its doc says so and when it happens: a
      machine with no suitable device, a stalled timeline, a picker the system refuses —
      `MetalDeviceMissing`, `TimelineWaitTimeout`, `FolderPickerUnavailable`.
- **Out of memory is never an absence.** A catch that goes on without something — a file, an asset,
  a value — passes `error.OutOfMemory` on wherever its function can return an error, and logs only
  the rest: the failure is the process's, not the file's, and the top of the program decides — the
  runtime logs a failed update or render and runs on, the editor fails the action whole and keeps
  its edits. Never renamed into the file's own error (`catch error.AssetManifestInvalid`); an
  allocating writer's `error.WriteFailed` is out of memory too. Where the signature cannot carry it —
  an `Assets` entry answering `?T`, a widget drawing — the code goes without for that frame but
  records nothing: no failure cached, no source marked unreadable, no default that a later save
  writes over the file. Not a panic: a library leaves the decision to its app, and an editor would
  lose its unsaved edits with it.
  - **Tested by failing each allocation in turn** (`std.testing.FailingAllocator`): the call fails
    with `error.OutOfMemory` or succeeds with no failure induced. It fails every allocation after its
    index as well, so a failure swallowed and followed by another allocation still comes back as out
    of memory: the test calls the function that catches, not one far above it (`document.zig`'s
    collections, `manager_test.zig`'s reload, `Settings.zig`).
- **Code stays inline until it is long or used twice.** A few lines used once are written where
  they are used; a function is extracted to keep its caller readable, or at its second use — not only
  to give lines a name.
- **What cannot happen is `unreachable`** — `catch unreachable`, `orelse unreachable`,
  `std.debug.assert` — a panic in Debug and ReleaseSafe if the reasoning is wrong, with no error path
  carried for it. An error is for what input, the platform or memory can cause.

### Comments and documentation

Two readers, two places. **The code's comments are for whoever uses or changes that code, and they
read as API documentation; a module's `CLAUDE.md` holds why the module is shaped the way it is.**
Each piece of knowledge is in exactly one of them.

- **The present tense, everywhere.** A comment or a `CLAUDE.md` says what is, never how it came to
  be: no "it was", "used to", "a reversal", "a move", "a rename", "a merge", "found when", "checked by
  a temporary patch", "measured on", "before this". That is the commit message's, and `git log` keeps
  it. A name or a design that no longer exists is not mentioned at all.
- **`//!` and `///` on what a module exposes are its API documentation**, read in autodoc (`zig build
  docs`) by someone writing a game: what it is or does, how to call it, units and coordinate spaces,
  who owns what and for how long, what each error means, what it does not support. Written for that
  reader — not about the editor, a test or another module's internals, unless the caller needs it.
- **Design reasoning lives in the module's `CLAUDE.md` only** — why this shape, why not the obvious
  alternative, what a boundary protects — and never also in the code. The code's comment may point
  there (`src/engine/CLAUDE.md`, the sprite pass) when a reader would otherwise "simplify" it. A
  rejected alternative is recorded only where someone would plausibly try it again, as "not X,
  because Y".
- **A short `//` note stays beside the line it protects** when the reason is that line's alone and
  would be undone by someone who never opens the `CLAUDE.md`: sample before discard, since the
  derivatives need every pixel of the quad; a destroy that waits for the device. One or two lines.
- **A test's comment says what failure it catches**, in the present tense, and a golden test's
  hand-derived values keep their derivation beside them — those are what make the test worth anything.
  How the test was checked (by inversion, by a probe) is the commit message's.
- **A `CLAUDE.md` points into the code rather than restating it.** It holds what spans files: the
  module's layout, its boundaries, its decisions and the hazards that are not compile errors. A
  sentence that only repeats a doc comment is deleted from one of them — from the `CLAUDE.md` when it
  describes one declaration, from the code when it argues a design.

A decision about one module goes in that module's file, not here: this file holds only what is true
repo-wide, plus the root `build.zig`'s own rules, because there is nowhere lower to put those. A new
module file means a new line in `### Where the rules live`. Read the files a change touches before
changing renderer/GPU boundaries, resource ownership, or the app loop/threading model, and add to them
when a decision is made rather than leaving the reasoning in a commit message: a rule without its
reason gets "simplified" away by the next person who cannot see what it was protecting against.

## What exists

One or two lines per subsystem; the decisions are in the `CLAUDE.md` beside it (`### Where the rules
live`).

- **Assets** (`src/assets/CLAUDE.md`, `src/tools/asset_registry/CLAUDE.md`, `build/CLAUDE.md`): a
  committed `registry.json` edited through `asset-reg` (`egg9 build . asset-reg -- …`), a generated manifest, artifacts
  built per entry; kinds are textures, shaders, atlases, scenes, tilemaps, rigs and rig clips, prefabs, animators, fonts, meshes,
  collision meshes and sounds (textures and the last four baked by `asset_baker`, a mesh and a collision
  mesh from glTF, a sound from a WAV or an Ogg Vorbis file). The formats are
  pure `std` (`format/`), shared with the build graph. `asset_names.zig` names every asset, sprite and
  tagged entity, so a rename breaks the build; the build checks a rig clip against its rig.
- **Loading** (`src/runtime/CLAUDE.md`, `src/core/CLAUDE.md`): `core.Assets`, the runtime's asset
  manager behind it — counted loads, started and then waited for or polled, their work run through
  the program's `std.Io` and finished on the manager's thread, a failed load's error kept until its
  last unload, residency per resource, every image a texture baked at build time with its mip chain,
  color compressed to BC7 unless its metadata says not, uploaded as it is read, every sound made in
  the program's mixer on the manager's thread. A
  host may hand what it runs an `Assets` over the runtime's (the editor's overlays). An app declaring
  `reload_assets` has what a build changed read again while it runs, seen as `Assets.revision`.
- **The GPU** (`src/core/CLAUDE.md`, `src/metal/CLAUDE.md`): `Gpu.Context` and
  the frame-scoped `Frame`/`CommandBuffer`, implemented on Metal (Vulkan, with VMA, is the
  `vulkan-glfw` branch's), each shader's SPIR-V converted to MSL at build time: offscreen and depth targets, a transfer
  queue apart from frames, resources freed once no submission names them, never with a stall, per-frame dynamic buffers reached by GPU address, one global bindless table
  of textures and samplers, mip chains, readback, compute, mesh shaders, and pass times and counters read a frame late.
- **Rendering** (`src/engine/CLAUDE.md`, `renderer2d/`): `Renderer2D` — its drawables kept in groups,
  each ready to draw and reached by a handle, plus what is drawn for one frame alone: tiled parallax
  background layers, then depth-sorted sprites (per-quad filter and `sort_order`, view culling,
  growing capacity, solid quads, lines, distance-field quads, quads cut to an ellipse, an egg or a tapering rounded box, quads clipped to
  a rectangle by the scissor, textured triangles in the same depth-sorted stream), into scene
  images it owns, drawn by a post pass onto whatever output it is handed, then a screen layer over it in the output's
  pixels (a HUD). A sprite is a named sprite of an atlas or a whole texture (`Sprite.Source`);
  atlas sprites animate by their atlas's Aseprite frame tags through the animation system (below); plain shapes — a rectangle or a circle, filled or outlined — are a
  `Shape` component. `Renderer3D` (`renderer3d/`) the same way for 3D — meshes in groups, each submesh
  culled by its box and drawn at the coarsest level of detail within a pixel, by its index buffer alone, its vertices and draws read by address —
  a large one, on a device with compute and mesh shaders, cluster by cluster, its cut and what of it is in view chosen
  on the GPU each frame and drawn by one indirect mesh draw a pipeline, each vertex a cluster's triangles share placed once, each triangle or cluster shown in a
  color of its own on request — lit
  physically — a sun with one shadow map and point lights, glTF's metallic-roughness, normal and
  occlusion maps, and a detail map laid over a mesh up close, finer than its own textures — drawn at four samples and resolved, a masked edge by its coverage, and lines for one
  frame over it, a constant number of pixels wide, smooth at their edges and hidden behind what is
  nearer. Cameras in `camera/`: `Camera`, a tagged union of its kinds, `Orthographic` and
  `Perspective`, placed by a `math.Transform3D` whether the world is 2D or 3D, and the `PanZoom2D` and
  `Follow2D` controllers.
- **Light** (`src/engine/CLAUDE.md`, `renderer2d/light/`): a scene's `Environment` — ambient,
  exposure, a Reinhard or ACES tonemap, bloom — and point `Light`s added into a light image the scene
  is multiplied by; unlit quads kept at their color by a mask; normal-mapped sprites, an atlas's
  normal page shading each pixel by the direction its light comes from; bloom as a dual-filter chain.
  Off is exact: an unlit scene, and a sprite with no normal map, draw exactly as an unlit renderer does, byte for byte.
- **Text** (`src/engine/CLAUDE.md`, `renderer2d/text/`; `src/tools/asset_baker/CLAUDE.md`): fonts baked
  at build time from TrueType into a distance-field page with kerning; a pure layout (lines, alignment,
  a fallback glyph); each glyph a distance-field quad through the sprite pass, sharp at any size; a
  `Text` component the editor draws, picks and edits.
- **Rigs** (`src/engine/CLAUDE.md`, `rig2d/`; `src/assets/CLAUDE.md`, Rigs): 2D cutout animation — a
  rig asset of bones, slots and parts (atlas sprites, meshes over them, or shapes in one color —
  capsules, rounded boxes and eggs, tapering and reaching past their joints — a figure built before its
  art and drawn as it is), and clip assets of their own
  naming it, eased keys per bone and slot, deform keys and events, the build checking a clip against its
  rig; mesh parts skinned by up to four bones a vertex, weights given or worked out from a skin at rest,
  bent further by deform keys; played by `rig2d.RigSet` — looped or once, fitted to a duration, faded,
  on layers each limited to a mask of the rig's bones, weighted, replacing or adding, on its own clock,
  each placing only its own slots in the draw order — events reported per step with their layer, bones overridden, parts swapped or added by the game and their points read,
  then transform and ik constraints applied in the rig's order, their mixes keyed by clips and an ik
  target set by the game; slots grouped into one silhouette, drawn flat into images of their own,
  outlined, shaded, edged, toned and shadowed, and composited back in the draw order;
  drawn by `Renderer2D` as a figure of quads and triangles, handed its parts and poses by
  `engine.RigFigure`; a `rig` component in 2D scenes, driven through `World2D`'s rig calls by the ids
  the build generates; built in the editor's rig document.
- **Entities and scenes** (`src/engine/CLAUDE.md`, `scene/`, `world2d/`): authored entities as
  components in a uuid-keyed `scene.storage.Store`, saved as JSON by reflection; a scene holds the engine's
  components only, and settings it has exactly one of — its environment, clear color, backdrops,
  gravity and starting camera, a camera being an entity. Every entity has a tag, which names it for code and in the editor, and a transform;
  a scene's collections — named, ordered lists of its entities — are a file of their own beside it,
  build and editor data the runtime never reads, generated as arrays (`asset.Collections`);
  prefabs are trees of entities, nested in each other, an instance's entities made under it at
  load — found by the prefab's, typed apart (`asset.PrefabEntity`) — and overridden, whole component by component, by override entries. An entity may have a parent, its
  transform then relative to the parent's; `scene.Hierarchy` computes each world placement, which
  is what components are placed by. `scene2d.load` hands an app the asset deserialized, a
  `scene2d.Scene2D`, and `scene2d.SceneLoad` without blocking, once everything spawning it loads is ready; what runs is `engine.World2D`, opt-in: the scene's entities, the physics simulation
  and the animators it owns, and the entities' drawables in a `Renderer2D` it borrows as a group —
  each entity owning its transform, which every system is placed by, the world carrying each system's
  results to the others, updated and rendered as one — and a game's own components on its entities, authored in a scene's
  `game` component and read typed (`World2D.With`); an app with a layout of its own uses the
  systems itself. A 3D scene (`scene3d.Scene3D`) is the same store of the engine's 3D components —
  a transform, a mesh, a light, a camera, a body — run as `engine.World3D`, which owns its physics. Sprites animate by an animator (`animation/`): an asset of its own — states,
  parameters and transitions — shared by every entity of a kind, run as a state machine per sprite,
  its clips resolved once, its parameters set by ids the build generates typed by kind; an entity with
  a screen anchor is on the screen layer, a HUD in the scene.
- **Tilemaps**: a `tilemap` asset drawn by the renderer's `Tilemap` and collided by physics'
  `TilemapCollider`, solid cells merged into exact rectangles, one-way and inset tiles.
- **Physics** (`src/engine/CLAUDE.md`, `physics2d/`, `physics3d/`, `physics_parts/`): in 2D a `Simulation` of circles and boxes that turn about
  their center of mass, sort-and-sweep and SAT with contact points, a sequential-impulse solver with
  sub-steps, speculative contacts and a block solver for a face's two points, forces, torques and
  impulses, `fixed_rotation`, sensors, one-way bodies, `moveAndSlide`, rays and shape casts under one query filter, and its own debug view through
  a drawer it declares. In 3D the same shape: spheres, capsules, boxes and a level's baked collision
  meshes, a dynamic tree walked against itself for pairs, GJK and separating axes into manifolds of
  four points with feature ids, the 2D solver's scheme with the inertia turned into the world, friction
  at each contact's patch and the pushes kept across steps, islands that sleep, a `moveAndSlide` that
  steps up and snaps down, rays and shape casts, and its debug view through the 3D renderer's lines.
  The collision layers and the query filter are both systems' (`physics_parts/`).
- **Audio** (`src/core/CLAUDE.md`, `src/mixer/CLAUDE.md`): `core.Audio` — sounds, the voices playing
  them, a tree of buses made at run time and a listener placed voices are heard by — implemented once
  by the `mixer` in portable Zig: every voice resampled to 48 kHz stereo, gains moved a block at a
  time, fades and pitch, placed voices attenuated and panned in the listener's frame, the app's calls
  queued on a lock-free ring to the audio thread and its ends collected by `pump`. Rendered headless
  by its tests. The output is `coreaudio_api` (`src/coreaudio/CLAUDE.md`): AudioToolbox's default
  output unit, taking the f32 format it is made for — the mixer's is 48 kHz stereo — and following the
  system's device, calling a render function on Core Audio's real-time thread. An app declaring audio
  (`Declaration.audio`) is handed the mixer's `core.Audio` by the runtime, which renders it through
  the output (`src/runtime/CLAUDE.md`); with no device, or headless, a silent output renders it by the
  time passed. Sound assets are baked from WAV or Ogg Vorbis, loaded through `Assets` and made in it,
  and replaced by a reload. In a scene, an entity's `engine.audio.Source` — sound, volume, pitch,
  looping, autoplay, how it is heard by distance — plays a sound from where it is, in either kind of
  world, each world's sources into the bus of the `Audio` view the app gives it, the listener the app's
  to place (`src/engine/CLAUDE.md`, `audio/`). The editor lends a game it plays a bus of its own mixer,
  paused and destroyed with play, shows a source in either view by a handle and its reach, and previews
  a sound from the Assets panel on a bus of its own (`editor/CLAUDE.md`).
- **Input** (`src/core/CLAUDE.md`, `src/cocoa/CLAUDE.md`): a fold over the window system's events —
  keys by place, the mouse, and gamepads, each connected pad by a `Gamepad.Handle` minted per connection,
  several at once, its buttons by place on the standard layout, while keys and the mouse carry no
  device; `Input.Actions` binds a game's actions to keys, buttons and sticks as data, read for every
  device or one player's pad; a pad's motors are a window-system service (`WindowSystem.Gamepads`)
  handed with a canvas. Pads on Cocoa through GameController, rumbled through CoreHaptics; the editor
  routes a played game its pads and stills what it rumbled when paused or stopped.
- **Windows** (`src/core/CLAUDE.md`, `src/cocoa/CLAUDE.md`): `core.WindowSystem` on Cocoa — AppKit's
  run loop calling the program's frames from a display link, its input through the input method (GLFW
  is the `vulkan-glfw` branch's); the runtime drives a program as its window system does
  (`src/runtime/CLAUDE.md`).
- **The app contract** (`src/application/CLAUDE.md`): an app declares its canvases, the device,
  audio, its step, what closing means and whether it starts on a scene its host names; any host provides them
  through `Context` and `onInit` and runs it as a `Hosted`, stepping it at its step and drawing it at
  the display's pace, each frame at the fraction of a step it is past the last — which the engine's
  worlds draw what moved by, blended (`src/engine/CLAUDE.md`, `world2d/`). An app asks its host to quit
  or to write its next frame as a PNG (`Request.capture`); the runtime also captures every Nth frame
  when its environment says so (`EGG9_CAPTURE_DIR`, `EGG9_CAPTURE_EVERY`), uncompressed when it
  asks, for a debug build's speed (`EGG9_CAPTURE_COMPRESSION`), and runs any program
  headless when it says that — no window system, each canvas an offscreen target, at the app's pace or
  one step a frame on a simulated clock, for a count of frames, drawing every frame or only those it
  captures and its last (`EGG9_HEADLESS`, `EGG9_HEADLESS_FRAMES`, `EGG9_HEADLESS_DRAW`). The runtime is one host (`src/runtime/CLAUDE.md`), the editor another.
- **Game UI** (`src/engine/CLAUDE.md`, `ui/`): `engine.ui.Ui`, immediate-mode on the screen layer in
  the game's font and sliced art — windows anchored to the canvas, labels kept at points of the world,
  text wrapped at its words and colored as asked, buttons, icons, progress bars, item slots — square, round or hexagonal, in grids or a honeycomb — tooltips holding any widgets, any element eased toward a pose — a slot's pop under the pointer, a window sliding in and away, a follower in hand — scroll areas
  clipped to their edges, and boxes of the game's own, interactive in a shape, their state read and moving by it as a slot does — laid out in Clay's model (`engine.ui.Layout`:
  boxes that fit, grow, take a fixed size or a share, float and clip), taking the clicks and the wheel
  it uses before the game's input sees them. `World2D.pick` finds the entity drawn under a world point.
- **ImGui** (`src/imgui/CLAUDE.md`): on the engine's own interfaces, no stock backends — a reflected
  inspector, ImGuizmo's handles, viewports that are canvases.
- **The editor** (`editor/CLAUDE.md`): a project's scenes, 2D or 3D — one document type per kind, what
  every kind has written once — in a dockable viewport, played unsaved; a 3D scene drawn as its game
  draws it, flown, orbited and framed, picked by its triangles, moved by a 3D gizmo, meshes dropped in
  where they land;
  undo by diffing, multi-selection, a clipboard of scene fragments, the gizmo and the grid, an Assets
  panel — textures among its assets, placed as sprites — a tile brush, prefab placement and overrides, an override applied to its prefab and a prefab
  edited over its scene, text placed in a font, animators edited in the inspector and playing, bodies
  fitted to their shape, sprite or mesh, colliders outlined in either view, the scene lit as its game lights it, with lights outlined and picked by a handle, sources so too by their reach, sounds named in the inspector and heard from the Assets panel; children dragged in
  the world and reparented in place, copied and deleted with their parents. Every action a command,
  defined once, with a palette; panels declared once and closable; a Hierarchy tree with icons, a
  filter, drag-to-reparent and retagging in place; a scene's settings edited with nothing selected,
  its backdrops and cameras' views shown; scenes opened, made and remembered; a prefab made
  new or from a selection; unregistered files registered from the Assets panel; scenes and prefabs served
  from their source files, so what the editor makes needs no build; one editor for every project,
  opening, making and switching projects in place, folders picked with the platform's own picker,
  each project built, run as its own program and
  exported, each build's lines in the Log; the game played from its library, heard on a bus of the editor's mixer, and its code swapped
  under it when it is rebuilt, its state kept while its layout is the same, the editor and its unsaved
  edits left open; and rigs built in a Rig tab of their own — bones added, dragged by joint and end,
  typed in world and parent angles, mirrored by `_l` and `_r`, shapes on them, picked through what
  overlaps, posed through their ik chains, test poses and reference images kept in an editor file
  beside the rig, a ruler in heads and a game-size and silhouette preview — drawn as the game draws
  them, undone by diffing and autosaved in the engine's own form.
- **Projects** (`build/CLAUDE.md`, `src/tools/project_init/CLAUDE.md`): a game is a directory on
  egg-9 by path — `project.zon` and one `egg9.project.add` call, which builds its game, export,
  `asset-reg` and its game as a library with the editor's build tools, passed by the editor or its
  command line, `egg9`; `zig build new-project` makes one. A project on egg-9 by URL is built against
  the egg-9 of whoever builds it (`--fork`), as the examples are.
- **The game as a library** (`src/application/CLAUDE.md`, `src/core/CLAUDE.md`): `application.library`
  exports a game behind a `GameApi`; each interface it calls has one error set, translated by name
  across the boundary (`core.boundary`); handles are minted by the backend; a fingerprint of the
  compiler, target, mode and engine sources guards the layouts both binaries share.
- **The examples** (`../egg9-examples/CLAUDE.md`, a repository of their own): one game, its scenes
  the platformer — engine calls plus game logic, the check that a feature needs no scaffolding — and
  the courtyard, glTF models walked in first person, the check that 3D needs none either.
- **Tests**: the four tiers under `### Testing`; a benchmark of the physics simulation in `bench/`.
- **Documentation**: the API reference from doc comments (`zig build docs`); `README.md` for users.

## Next

The roadmap is the README's (`README.md`, Roadmap): per area, what waits for a need, and — when
pieces must come in an order — that order. Plan from it, and keep it current when work lands or a
decision changes it.

**Residue**, for a later pass. What a pass leaves undone goes here, with why.

- **Two of `GameLibrary`'s refusals have no test**: a library that is no game library
  (`error.GameLibraryUnrecognized`) and one built with another fingerprint (`error.FingerprintMismatch`).
  Each needs a dynamic library on disk, built for the test — one without the entry symbol, one
  under another fingerprint — which no test root has yet: a dynamic library a build step makes,
  handed to a test root of the build's (`TestRoots`).
- **A played game's sounds made in code stay in the editor's mixer until the editor exits.** A sound
  belongs to no bus: Stop destroys the game's bus with every voice and bus under it, but a sound the
  game made from frames (`Audio.createSound`) and never destroyed keeps its frames in the mixer, play
  after play. A sound asset is the asset manager's, destroyed with its last unload like any asset, so
  a game that balances its loads leaves none behind; one that forgets to unload leaves its load
  counted, as it would a texture's — the editor gives back no load of a game's it did not see made.
  Giving a sound to the view it was made through is a change to `core.Audio` and the mixer.
- **A code swap keeping the game's bus and its voices has no test.** `PlaySession.swap` names nothing
  of the play's audio, so the bus outlives a swap by absence, and a test of it — a sounding game
  swapped for a copy of the same layout, its voice still heard and its bus still found — pins only
  that nothing was added. It is written with the first change that makes `swap` touch what play lent.
