//! The transfer context's staging budget against a real device, on a context of its own made with a
//! budget small enough to reach: the backend's own is 256 MiB.

const std = @import("std");
const harness = @import("harness.zig");
const TransferContext = @import("../transfer/TransferContext.zig");

const kib = 1024;

test "a staging configuration that cannot keep a page is refused" {
    const backend = try harness.device(harness.headless(3));
    const handles = backend.core.handles();

    try std.testing.expectError(error.InvalidTransferConfig, TransferContext.init(std.testing.allocator, handles, .{ .default_page_size = 0 }));
    try std.testing.expectError(error.InvalidTransferConfig, TransferContext.init(std.testing.allocator, handles, .{ .min_resident_pages = 0 }));
    try std.testing.expectError(error.InvalidTransferConfig, TransferContext.init(std.testing.allocator, handles, .{ .default_page_size = 64 * kib, .max_resident_bytes = 32 * kib }));
    try std.testing.expectError(error.InvalidTransferConfig, TransferContext.init(std.testing.allocator, handles, .{ .default_page_size = 64 * kib, .min_resident_pages = 3, .max_resident_bytes = 128 * kib }));
}

test "a write larger than the staging budget, or than what it has left, is refused" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    // Two pages' worth: the one made at init, and one more on demand.
    var transfer = try TransferContext.init(std.testing.allocator, backend.core.handles(), .{ .default_page_size = 64 * kib, .max_resident_bytes = 128 * kib });
    defer transfer.deinit();

    const handle = try gpu.createStaticBuffer(.vertex, 256 * kib);
    defer gpu.destroyBuffer(handle);
    const buffer = (try backend.resource_manager.getBuffer(handle, null)).?;

    try std.testing.expectError(error.UploadTooLarge, transfer.beginBufferWrite(buffer, 0, 128 * kib + 1));

    const first = try transfer.beginBufferWrite(buffer, 0, 64 * kib);
    defer transfer.cancelWrite(first);
    const second = try transfer.beginBufferWrite(buffer, 64 * kib, 64 * kib);
    defer transfer.cancelWrite(second);
    // Both pages are full and open: a third would take the budget past its end.
    try std.testing.expectError(error.StagingMemoryBudgetExceeded, transfer.beginBufferWrite(buffer, 128 * kib, 1));
}
