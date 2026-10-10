const vma = @import("vma");

/// What the caller intends to do with a resource's memory. VMA picks the actual memory type; this
/// only says whether the CPU needs to write to it.
pub const Kind = enum {
    /// GPU-only. No CPU access.
    device_local,
    /// CPU-writable and kept mapped for the resource's lifetime.
    ///
    /// `host_access_sequential_write` is accurate here rather than merely permitted: every
    /// host-visible buffer in this backend is write-only from the CPU — staging copies and
    /// `BatchRenderer`'s `@memcpy` into the vertex buffer. It lets VMA hand back write-combined
    /// memory, which is faster to write and slow to read. Do not read through these mappings.
    host_visible,
    /// GPU-written, CPU-read: the destination of a readback copy, kept mapped for its lifetime.
    ///
    /// A kind of its own because `host_visible` may be write-combined and must never be read through.
    /// `host_access_random` asks VMA for memory the CPU can read at normal speed — cached where the
    /// device has it, which is why reading one needs `vmaInvalidateAllocation` first (a no-op on
    /// coherent memory, required on non-coherent).
    host_readback,
};

pub fn allocationInfo(kind: Kind) vma.AllocationCreateInfo {
    return switch (kind) {
        .device_local => .{ .usage = .auto },
        .host_visible => .{
            .usage = .auto,
            .flags = .{ .mapped = true, .host_access_sequential_write = true },
        },
        .host_readback => .{
            .usage = .auto,
            .flags = .{ .mapped = true, .host_access_random = true },
        },
    };
}
