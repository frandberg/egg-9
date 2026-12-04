//! The transfer context's staging budget against a real device, on a context of its own made with a
//! budget small enough to reach: the backend's own is 256 MiB.

const std = @import("std");
const harness = @import("harness.zig");
const TransferContext = @import("../transfer/TransferContext.zig");

const kib = 1024;

test "a write larger than the staging budget, or than what it has left, is refused" {
    const backend = try harness.device(harness.headless(3));
    var transfer: TransferContext = .init(std.testing.allocator, backend.device.device, .{ .max_resident_bytes = 128 * kib });
    defer transfer.deinit();

    try std.testing.expectError(error.UploadTooLarge, transfer.allocateStaging(&backend.transfer, 128 * kib + 1));

    const first = try transfer.allocateStaging(&backend.transfer, 64 * kib);
    defer transfer.cancelWrite(first);
    const second = try transfer.allocateStaging(&backend.transfer, 64 * kib);
    defer transfer.cancelWrite(second);
    // Both open: a third would take the budget past its end.
    try std.testing.expectError(error.StagingMemoryBudgetExceeded, transfer.allocateStaging(&backend.transfer, 1));
}
