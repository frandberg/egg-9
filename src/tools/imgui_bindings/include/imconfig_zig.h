// The config every ImGui source is compiled with (`imgui_flags` in `build/internal/modules.zig`):
// ImGui's asserts and log routed to Zig's, through functions the generated bindings export.

#pragma once
#include <stdio.h>

extern "C" void __imgui_zig_assert(bool);
extern "C" void __imgui_zig_log(const char *);

#define IMGUI_DEBUG_PRINTF(_FMT,...) do {\
  char buf[4096];\
  int len = snprintf(buf, sizeof(buf), _FMT, __VA_ARGS__);\
  if (len >= sizeof(buf)) buf[sizeof(buf) - 1] = 0;\
  __imgui_zig_log(buf);\
} while (0)

// Checked wherever Zig checks: Zig defines NDEBUG for ReleaseFast and ReleaseSmall only, where
// `std.debug.assert` would make a failed check undefined behaviour rather than a panic.
#ifndef NDEBUG
  #define IM_ASSERT(_EXPR) __imgui_zig_assert(_EXPR)
#else
  #define IM_ASSERT(_EXPR) ((void)0)
#endif
