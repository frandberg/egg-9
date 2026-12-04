# src/metal/

Module name `metal_api` — `core`'s GPU interface on Metal, the backend a program built with
`-Dgpu=metal` runs on. Made for a macOS target alone (`build/internal/modules.zig`). The interface's
own rules are `src/core/CLAUDE.md`'s; this file holds what is Metal's.

- **Layout**, as `src/vulkan/` is: `backend.zig` (the backend), `device/` (the device and what it can
  do), `tests/` (the device tests, on the shared device of `tests/harness.zig`, `metal.testing` to
  code outside the module).
- **The bindings are darwin-zig's** (a pinned URL package): Apple's frameworks as Zig, generated at
  build time from the SDK installed where it builds, through Xcode's libclang — Foundation, Metal and
  QuartzCore — so every call is checked against the SDK's own declarations and nothing of Apple's is
  committed. Not hand-written `extern`s and `objc_msgSend` casts, which would be a second, unchecked
  copy of the SDK. A fix the bindings need goes to darwin-zig (or apple-api-registry, which it
  generates from) as a commit of its own, and the pin moves after.
- **macOS 15 and a Metal 3 device with tier-2 argument buffers** (`device/Device.zig`), refused by name
  at start otherwise: macOS 15 for residency sets — one holding every live resource, made resident
  for each command buffer — Metal 3 for resource ids and GPU addresses written straight into argument
  buffers, and tier 2 for the global tables' arrays of textures and samplers. Every Apple-silicon Mac
  has the device; an Intel Mac's GPU does not, and runs on Vulkan.
- **`Gpu.Limits` is mostly Metal's feature tables**, the same for every Metal 3 device, since Metal
  reports few limits; what the device does report — its sampler count, its largest buffer — is read
  from it.
- **The backend logs under `metal`**, at `warn` unless a program's root says otherwise
  (`default_log_scope_level`), as Vulkan's does under `vulkan`.
