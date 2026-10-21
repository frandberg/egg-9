# src/vulkan/

The concrete Vulkan backend implementation of `core`'s GPU interfaces. The root
`CLAUDE.md` holds the build commands, the layering diagram and the project-wide design
principles; `src/core/CLAUDE.md` holds the contract this implements, and `src/glfw/CLAUDE.md`
the window-system side.

## Layout

The root holds the backend and nothing else (root `CLAUDE.md`, Structure): `root.zig` and
`backend.zig` (`Backend`, the `Gpu.Context` implementation). Its parts:

- **`device/`** — bringing a device up: `Loader` (opening the Vulkan library, through
  `utils.DynamicLibrary`, which moved down when the editor came to load game libraries too),
  `device` (instance, device, VMA — it was `core.zig`, which read as the engine's `core`; files import
  it as `device` and the engine's module as `core`, where they once named them `core` and
  `engine_core`), `Queue`
  (queue families — chosen by `TransferQueuePreference` — queues, timelines and tickets), and `Wsi`
  (what a window system hands the device to present, which sat at the root).
- **`recording/`** — the frame side: `RenderContext`, `FrameContext`, `RenderPass`, and the per-frame
  `CommandPool` only they use. It was `renderer/`, which holds no renderer: it records.
- **`transfer/`** — the upload side, apart from frames: `TransferContext`.
- **`resources/`** — what the resource manager creates and tracks, the global tables, and `format`,
  the core ↔ Vulkan conversions: each Vulkan format question answered once there — an image's
  aspects — where the render pass and images each kept a copy of their own. A texel's size is not a
  Vulkan question, and is `core`'s (`Format.Color.texelSize`), which readback sizes its rows by too.
- **`tests/`** — the device tests and their harness.

**A move from a flat root.** Eight files sat beside `backend.zig` — the device's bring-up, the upload
path, the format conversions — and `common.zig` held a constant only `Swapchain` read beside the
transfer-queue preference `Queue` chooses families by; each is where its users are now.

`vulkan/backend.zig` exposes `Backend(config: config.GpuConfig)`, which implements
`core.Gpu.Context` and owns real GPU resources; `vulkan/resources/` owns lifetime/tracking
for buffers, images, pipelines, swapchains, etc. `vulkan/device/Loader.zig` dlopens `libvulkan`/MoltenVK
and resolves
`vkGetInstanceProcAddr` at *runtime* (constructed via `gpu_backend.Bootstrap.init` in
`src/runtime/platform/gpu_backend.zig`) — this used to be a build-time concern
(`build/vulkan_loader.zig`, now deleted); Vulkan library loading moved to the runtime as part of the
runtime taking over process startup. `Loader.has_loader` records whether a Khronos loader was
opened or an ICD directly (a macOS dist build bundles only MoltenVK): layers and
`VK_KHR_portability_enumeration` are *loader* features, so both are dropped when it is false —
requesting either against a bare ICD fails instance creation outright.
`vulkan/device/device.zig` heap-allocates the `vki`/`vkd` dispatch tables on purpose: `instance`/`device`
are proxies holding a pointer to their table, and `VulkanCore` is returned by value then copied
into `VulkanBackend` and again into `Runtime.gpu` — inline tables would leave those proxies
pointing at a dead stack slot, which Debug survives on stale memory and Release does not.

**This backend names no window system.** What presenting needs from one arrives as `Wsi` (the
instance extensions and a presentation-support query) and surfaces arrive made (`adoptSurface`); the
`vulkan_glfw_integration` module builds both from GLFW (`src/vulkan_glfw/CLAUDE.md`). Modules named
`*_integration` bridge two concrete backends across what would otherwise be a subsystem boundary.

- **Frame pacing is `VulkanConfig.max_frames_in_flight`, comptime, default 3.** The program declares
  it in its platform (`application.Desc.platform`, under `gpu.backend.vulkan`) — the Vulkan tuning, apart from the backend-neutral `rendering` and
  `presentation` flags on `GpuConfig` — `Backend(gpu_config)` binds `const frames =
  cfg.max_frames_in_flight`, and
  every per-frame type takes it as `comptime frames: u32` and sizes its arrays `[frames]` exactly.
  There is **no ceiling and no `slot_count`** — both are gone, along with the
  `EGG9_MAX_FRAMES_IN_FLIGHT` reader and `core.Handles.max_frames_in_flight`. `Handles` carries no
  pacing policy at all now; a resource that needs the depth is parameterized on it.
  - **It is a plain field, not a `comptime` field.** The value is comptime-*known* because
    `Backend` takes its `GpuConfig` at comptime — that is what lets it be an array length.
    Writing `comptime max_frames_in_flight: u32 = 3` would pin it to the default and no app could
    choose 1, 2 or 4, which is the whole point of the field. Do not "tidy" the keyword in.
  - Parameterized on `comptime frames: u32`, not on `VulkanConfig`: one number is all any of them
    needs, and it matches `Queue.Queues(comptime cfg: Queue.Config)` taking a subsystem-local
    config translated by `queueConfig`. Seven types carry it —
    `Buffer.Slots`, `CommandPool.PerFrameCommandPool`, `Target.OffscreenTarget`, `Swapchain`,
    `ResourceManager`, `RenderContext` and `RenderPass`. The last three are generic only because they
    *hold* the others — `RenderPass` purely for its `*const ResourceManager` field. `FrameContext`
    is not generic: it has no per-frame arrays.
  - **A `frame_index` parameter is a *slot*, already reduced to `0..frames`.** `RenderContext` is the
    only thing that holds the frame counter and it reduces once; `Buffer.Slots.forFrame` and
    `Target.OffscreenTarget.imageForFrame` both assert the range rather than one of them applying a
    second `% frames`. They used to disagree — `forFrame` wrapped, `imageForFrame` indexed raw — so a
    caller handing one a raw counter would have silently aliased a slot and overrun the other.
  - **An out-of-range depth is a `@compileError`** in `Backend(cfg)`, range 1..8. The bound is no
    longer about array waste (there is none): the arrays are exact, so a typo'd `30` creates 30
    `VkCommandPool`s, 30 images per offscreen target and 30 whole allocations per dynamic buffer.
    Depths above 4 are also already pathological for input latency.
  - `max_swapchain_images` is a **separate ceiling and deliberately stays** — the driver chooses the
    image count, so `attachments` and `render_finished` semaphores are per swapchain *image* with a
    live `image_count` behind them, while `image_available` and submission trackers are per frame
    slot. That asymmetry is why `Swapchain` keeps one of each.
- **`Buffer.Slots` is a union, not an array plus a count.** `static: Buffer` versus
  `dynamic: [frames]Buffer`, so "a static buffer keeps a single allocation" is a property of the
  type rather than a `slot_count == 1` check, and `forFrame`'s
  `error.DynamicBufferNeedsFrameScopedWrite` falls out of the tag instead of being a guard. The old
  shape sized *every* buffer to the ceiling and distinguished the two at runtime.
- **Dynamic buffers are the one per-frame resource whose per-slot payload is not handle-sized**,
  which is why the depth has an upper bound at all. `Buffer.Slots.dynamic` gives one
  `createDynamicBuffer` handle `max_frames_in_flight` whole `VkBuffer`s, because "dynamic" means the
  CPU rewrites it every frame through a persistent mapping — a single allocation has frame N
  overwriting bytes frames N-1 and N-2 are still reading, with no copy to order against. So their
  GPU memory multiplies by the depth (the sprite pass's quad buffer: 64 KB → 192 KB at the
  default 3). Sizing one for a worst-case batch pays that price once per frame slot.
  `Buffer.Slots.static` keeps a single allocation — nothing rewrites it per frame.
  - Writing one needs the frame's slot, so `beginBufferWrite`/`endBufferWrite`/`cancelBufferWrite`
    exist on **`CommandBuffer`**, for exactly the reason `writeShaderData` does. The `Context`
    forms remain because `uploadBufferSlice` is built on them for static buffers, but they reject a
    per-frame buffer with `error.DynamicBufferNeedsFrameScopedWrite` rather than silently writing
    slot 0. Descriptor writes naming a dynamic uniform or storage buffer are frame-scoped for the
    same reason, mirroring offscreen targets, and are rejected.
  - **A shader reaches a dynamic buffer through its address instead.** Every `.storage` buffer is
    created with `shader_device_address_bit` and its address is read once, at creation, into
    `Buffer.device_address` — one per slot for a dynamic buffer, since each slot is its own
    `VkBuffer`. `CommandBuffer.gpuAddress` returns the recording slot's, so the caller pushes it as a
    constant and no descriptor is involved. Three things have to agree for this to be legal, and
    missing any one is a validation error rather than a compile error: the device feature
    (`Features.buffer_device_address`, required unconditionally), VMA's
    `AllocatorCreateFlags.buffer_device_address` (so the memory is allocated with
    `VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT`), and the buffer usage bit. Pinned by
    `tests/buffer_address.zig`, whose per-slot test fails when the recorder hands out slot 0.
- **Uploads are not tied to frames.** Staged copies go to a *transfer queue* on their own
  timeline, submitted by `TransferContext.submit` whenever a batch is ready — never as part of a
  frame. `Backend.submit` is therefore just render work plus presentation sync. This is the
  documented pattern for streaming engines, not an invention; see Khronos's "Non-Blocking Data
  Uploads" and "Synchronization and Streaming" tutorial chapters.
  - **Residency is per-resource, not per-frame.** `AssetManager` records the upload ticket on each
    entry, and `Assets.texture()` returns `null` until the transfer queue has passed it. *Resident*
    means "the GPU finished the copy", not "`loadTexture` returned". Callers substitute a
    placeholder of their own — see `src/core/CLAUDE.md`, there is no engine-provided one;
    `Assets.waitUntilResident` blocks, and is for startup paths only.
  - The frame submission still carries a timeline wait on the transfer queue's **already
    completed** value. That is for *memory visibility* — a semaphore signal alone does not make
    another queue's writes visible — and it costs nothing, because the residency gate guarantees a
    frame only touches resources whose transfers already finished. Do not mistake it for a
    scheduling dependency and do not remove it.
  - `Queue` is deliberately thin: `submit(allocator, SubmitDesc) !SubmissionTicket`. There is no
    submission builder and no tracker state machine — those existed to let transfer, render and
    swapchain feed one submission, and the two-phase registration is what forced the
    `recording/queued/cancelled` states. Each system now composes its own `SubmitDesc` and stores a
    plain `?SubmissionTicket`, so a failed submit simply leaves every slot untouched.
  - `EGG9_TRANSFER_QUEUE=dedicated|graphics` (default `dedicated`) picks the family. A
    transfer-only family is separate DMA hardware; the graphics family always *supports* transfer,
    so capability is never the question. Forcing `graphics` on hardware that has a dedicated family
    is the only way to exercise the shared path there — and conversely, a machine with no dedicated
    family (MoltenVK, most integrated GPUs) never exercises concurrent sharing at all.
    **The runtime reads it; the backend is handed it** (`Backend.init`'s `transfer_preference`,
    parsed by `readTransferQueuePreference`). The backend took the whole process environment to read
    this one variable, while the runtime already read `VULKAN_SDK` and passed the result — the
    application contract says what is decided from the environment is the runtime's, and now it is.
    The device-test harness reads it the same way.
  - **A texture's mip levels go up in one copy, with a region per level**, after one transition of
    the whole image (`Image.mip_levels`; every barrier covers all its levels, so one `last_usage`
    describes them). The levels are made on the CPU by the loader, not by `vkCmdBlitImage`, which a
    transfer-only family cannot run — the plan said "a blit chain on the transfer queue", and would
    have worked only where the transfer queue is the graphics one, as on this Mac.
  - **Staging offsets are aligned as a copy region requires**: a buffer-to-image copy's
    `bufferOffset` must be a multiple of the texel size, and of 4 on a queue without graphics or
    compute. Staging is shared with buffer writes of any size, so a texture written after a 3-byte
    buffer write landed on an offset no region may name — latent until mip levels made small writes
    common. `"a texture's rows start aligned in staging, whatever a buffer write before it took"`
    fails without it; the validation layer catches a misplaced region too.
  - Resources written on transfer and read on graphics use **concurrent sharing** when the families
    differ (`core.Handles.sharingWithTransfer`), not ownership transfers. An acquire barrier would
    have to be recorded into a *graphics* command buffer, coupling uploads back into the frame they
    were separated from. The cost is possibly losing image compression; `Swapchain` already makes
    the same trade for graphics/present.
- **Memory goes through VMA** (`zigsel/vma`, which compiles VulkanMemoryAllocator and links
  libc++ inside its own static library). The allocator is created in `VulkanCore.init` after the
  device, destroyed before it, and carried on `core.Handles`, so `createBuffer`/`createImage`
  allocate and bind in one call. `resources/Memory.zig` is gone — `findMemoryTypeIndex` was
  exactly the heuristic VMA replaces. `resources/memory_usage.zig` holds the only remaining
  decision: `.device_local` → `usage = .auto`, `.host_visible` → `.auto` plus `mapped` and
  `host_access_sequential_write`. That last flag permits write-combined memory, so **host-visible
  mappings are write-only — never read back through one**.
  - **Readback is a third kind, `.host_readback`, not a relaxed `.host_visible`.** It asks for
    `host_access_random`, which gets memory the CPU can read at normal speed — cached where the device
    has it, so `readbackBytes` calls `vmaInvalidateAllocation` before handing out the mapping (a no-op
    on coherent memory, required on non-coherent). Relaxing `.host_visible` instead would have cost
    every staging page and dynamic quad buffer their write-combined memory for the sake of one
    screenshot path. `Buffer.host_readable` is what lets `readbackBytes` refuse any other mapping.
  - **The copy is a `CommandBuffer` call because only the recorder knows the frame slot.** An
    offscreen target is one image per slot; a copy issued through `Context` after the fact would read
    whichever image it guessed, which at depth 1 is always right and at depth 3 is usually an earlier
    frame. The device test that pins it clears each frame to its own colour and reads every one back.
  - **`readbackBytes` waits for device idle**, like the seven stalling `destroy*` calls: there is no
    per-copy ticket to wait on, and a readback is a screenshot or a test, not a per-frame operation.
    The copy also ends with a transfer → host barrier, because a fence or idle wait does not on its own
    make device writes visible to the host.
- **Loader resolution is platform-shaped, and the shape is not obvious.** macOS is the only
  platform that resolves the library from `$VULKAN_SDK` or an app bundle, because it is the only
  one with no system Vulkan. On Windows `vulkan-1.dll` lives in System32 courtesy of the driver's
  Vulkan Runtime, and on Linux `libvulkan.so.1` comes from the distro — both are opened by bare
  name and `VULKAN_SDK` is deliberately ignored. The SDK ships no loader on Windows (only the
  `vulkan-1.lib` import library), so there is nothing to point at. Layers are unaffected: the
  loader finds those via the registry or `*_layer.d`. This matches `installPortableAppWindowsLinux`,
  which bundles no Vulkan library at all. `utils.DynamicLibrary` exists because Zig 0.16 dropped
  Windows from `std.DynLib`; it delegates to std everywhere else.
- **How much the backend logs is `VulkanConfig.log_level`, default `.warn`**, declared beside the rest
  of the Vulkan tuning (`gpu.backend.vulkan` in the program's platform). Below it was a running
  commentary — the loader's layer callstack a line at a time, every device and swapchain made and
  destroyed — 26 lines in a three-second sandbox run, a program's own log lost among them.
  - **One scope, `vulkan` (`log_scope`), for every line** — the backend's own and the driver's
    through the debug messenger. It was a scope per file, ten of them, and a level set for each
    would miss the next file's.
  - **The level is applied twice, each where only it can be.** The debug messenger is created
    asking only for the severities at the level and above (`findMessageSeverities`, errors always),
    so the driver never sends the rest. The backend's own lines are filtered by Zig's per-scope level,
    which only an executable's root can set: the runtime's `main.zig` adds the configured level
    for this scope to the app's `std_options` (`listLogScopeLevels`, `src/runtime/CLAUDE.md`). A test
    root keeps Zig's defaults; the harness's messenger asks for `.warn` and above, so every
    validation error still fails a device test.
  - Checked on the installed sandbox: nothing logged at the default, the 26 lines again at `.info`.
    The severity mapping's test fails with info always asked for, or errors dropped.
- **The backend is tested against a real device, headless — `zig build test-gpu`.** The root
  `CLAUDE.md`'s `### Testing` holds the tiers; these are the facts that make this module's half work,
  each of which looked like a blocker:
  - **Headless is a config, not a mode.** `presentation = false` with `wsi = null` gives a
    real instance, device, VMA allocator and frame loop: the loader knows nothing of WSI,
    `VulkanCore.init` adds no surface extensions or present queue, and `submit` collects swapchain
    sync only when presenting. Only a `.surface` attachment ever acquires a swapchain image.
  - **Vulkan itself is never linked.** Entry points come from `dlopen` + `vkGetInstanceProcAddr`, VMA
    uses dynamic functions, so a test binary needs only `VULKAN_SDK` on macOS to find the loader, and
    nothing on Windows or Linux.
  - **One harness, `tests/harness.zig`, and one device per config, process-wide**
    (`harness.device(cfg)`). The golden test uses the same one as `vulkan.testing`, which `root.zig`
    exports only when `builtin.is_test` — anything else naming it is a compile error, so it cannot
    reach an app. It used to keep a private copy; two copies of device setup drift. Never torn down,
    and allocated from `page_allocator` so `std.testing.allocator`'s per-test leak check does not see it. Generic
    over the config because `max_frames_in_flight` changes the `Backend` type, and the frame-slot
    tests need several depths. Tests share it, so each destroys what it creates, and every frame loop
    `errdefer`s `harness.abandonFrame` — without it one failure mid-frame turns every later test on
    that device into `error.FrameAlreadyActive`.
  - **The frame counter is shared too.** A test cannot assume its first frame is slot 0; the readback
    and bindless tests are written to hold whatever slot they start on.
- The app never learns how many frames are in flight *at runtime*: a per-frame resource is **one
  object whose N-fold multiplication is backend-internal** (`RenderContext`'s one
  `PerFrameCommandPool` → N `VkCommandPool`s; one `createDynamicBuffer` handle → N `VkBuffer`s; one
  sampled offscreen target → a run of N global table elements). The program declares the depth in its
  platform, and the app never indexes a slot; the backend picks.
  - A live `setMaxFramesInFlight` is now **impossible by construction**, and that is the trade the
    comptime field makes: the depth is part of every per-frame type, so changing it means different
    types. Changing it back would mean reintroducing a ceiling and runtime slot counts — see the
    frame-pacing bullet for why that machinery was not worth keeping for a build-time decision.
- **The global tables (`resources/GlobalTables.zig`) are one descriptor set for the device's life**:
  a sampler array at binding 0 and a texture array at binding 1, both partially bound,
  update-after-bind and update-unused-while-pending, at set 0 of every pipeline layout
  (`Manager.createPipelineLayout` prepends the layout; `RenderPass.bindPipeline` binds the set).
  Sized by `VulkanConfig.max_textures`/`max_samplers`, checked against the update-after-bind limits at
  `Backend.init`.
  - **Allocation is reserve, write, commit.** `createTexture`/`createSampler` buy the map slot and the
    table element first, write the descriptor, then record — the ordering the old per-set offscreen
    runs learned the hard way (a failure in between used to lose a run or alias two targets).
  - **Single indices and runs share one allocator** (`GlobalTables.Indices`): first-fit over a sorted,
    coalesced free list before the high-water mark moves. A sampled offscreen target takes a run of
    `frames` elements at creation and gives it back at destruction, so a window dragged through many
    sizes keeps reusing the same run instead of walking off the end of the table —
    `"a destroyed offscreen target's run is reclaimed, and the index tracks the frame slot"` runs 20
    resizes at depths 1/3/4 in a table with room for two runs, and fails both without reclamation and
    without the slot term.
  - **An element is given back only after the destroy's device-idle wait**, so no frame in flight can
    still sample it when it is handed out again; its descriptor is left naming the destroyed view,
    harmless because the binding is partially bound and nothing samples an element it was not given.
  - **Update-after-bind for the *sampler* binding** is covered by the sampled-image update-after-bind
    feature (VUID-VkDescriptorSetLayoutBindingFlagsCreateInfo-descriptorBindingSampledImageUpdateAfterBind-03002
    names `SAMPLER`), which device selection already requires; validation is clean with it set.
