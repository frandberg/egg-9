const math = @import("math");
const std = @import("std");
const utils = @import("utils");

pub fn Store(comptime dimension: math.Dimension) type {
    const TransformT = TransformType(dimension);
    const MatrixT = MatrixType(dimension);

    const Payload = struct {
        transform: TransformT,
        matrix: MatrixT,
    };

    const BackingStore = utils.GenerationalStore(.transform, Payload);

    return struct {
        const Self = @This();

        pub const Handle = BackingStore.Handle;
        pub const Error = BackingStore.Error;
        pub const Transform = TransformT;
        pub const Matrix = MatrixT;

        backing: BackingStore,

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{
                .backing = BackingStore.init(allocator),
            };
        }

        pub fn deinit(self: *Self) void {
            self.backing.deinit();
        }

        pub fn add(self: *Self, transform: TransformT) !Handle {
            return try self.backing.add(.{
                .transform = transform,
                .matrix = matrixFromTransform(dimension, transform),
            });
        }

        pub fn remove(self: *Self, handle: Handle) void {
            self.backing.remove(handle);
        }

        pub fn set(self: *Self, handle: Handle, transform: TransformT) Error!void {
            const payload = try self.backing.getPtr(handle);
            payload.* = .{
                .transform = transform,
                .matrix = matrixFromTransform(dimension, transform),
            };
        }

        pub fn get(self: *const Self, handle: Handle) Error!TransformT {
            return (try self.backing.getConstPtr(handle)).transform;
        }

        pub fn getMatrix(self: *const Self, handle: Handle) Error!MatrixT {
            return (try self.backing.getConstPtr(handle)).matrix;
        }
    };
}

fn TransformType(comptime dimension: math.Dimension) type {
    return switch (dimension) {
        .@"2d" => math.Transform2D,
        .@"3d" => @compileError("Transform.Store(.\"3d\") is not implemented yet"),
    };
}

fn MatrixType(comptime dimension: math.Dimension) type {
    return switch (dimension) {
        .@"2d" => math.Mat4f,
        .@"3d" => @compileError("Transform.Store(.\"3d\") is not implemented yet"),
    };
}

fn matrixFromTransform(comptime dimension: math.Dimension, transform: TransformType(dimension)) MatrixType(dimension) {
    return switch (dimension) {
        .@"2d" => transform.mat4(),
        .@"3d" => unreachable,
    };
}

test "2d transform store caches matrices" {
    const TransformStore = Store(.@"2d");

    var transforms = TransformStore.init(std.testing.allocator);
    defer transforms.deinit();

    const transform = math.Transform2D{
        .translation = .{ .x = 4.0, .y = 5.0, .z = 6.0 },
        .scale = .{ .x = 2.0, .y = 3.0 },
        .rotation = 0.0,
    };
    const handle = try transforms.add(transform);

    try std.testing.expectEqual(transform, try transforms.get(handle));
    try std.testing.expectEqual(transform.mat4(), try transforms.getMatrix(handle));

    const updated = math.Transform2D{
        .translation = .{ .x = 6.0, .y = 7.0, .z = 8.0 },
        .scale = .{ .x = 8.0, .y = 9.0 },
        .rotation = 0.0,
    };
    try transforms.set(handle, updated);

    try std.testing.expectEqual(updated, try transforms.get(handle));
    try std.testing.expectEqual(updated.mat4(), try transforms.getMatrix(handle));
}

test "2d transform store invalidates removed handles" {
    const TransformStore = Store(.@"2d");

    var transforms = TransformStore.init(std.testing.allocator);
    defer transforms.deinit();

    const transform = math.Transform2D{
        .translation = .{ .x = 1.0, .y = 2.0, .z = 3.0 },
        .scale = .{ .x = 1.0, .y = 1.0 },
        .rotation = 0.0,
    };
    const removed = try transforms.add(transform);
    transforms.remove(removed);

    try std.testing.expectError(error.StaleHandle, transforms.get(removed));

    const reused = try transforms.add(transform);
    try std.testing.expectEqual(removed.index, reused.index);
    try std.testing.expect(!removed.eql(reused));
}
