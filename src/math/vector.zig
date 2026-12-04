const std = @import("std");
/// A struct's field types, in declaration order.
fn fieldTypes(comptime T: type) []const type {
    return @typeInfo(T).@"struct".field_types;
}
const fieldNames = std.meta.fieldNames;
const testing = std.testing;
const expectEql = testing.expectEqual;
const expectApproxEql = testing.expectApproxEqRel;

pub fn Vec(comptime element_count: comptime_int, comptime T: type) type {
    const VecT = switch (element_count) {
        2 => Vec2(T),
        3 => Vec3(T),
        4 => Vec4(T),
        else => @compileError(std.fmt.comptimePrint("Only vectors of length 2, 3 and 4 are supported but got : {}\n", .{element_count})),
    };
    validateVector(VecT);
    return VecT;
}

pub fn Vec2(comptime T: type) type {
    return extern struct {
        x: T,
        y: T,

        pub fn fromVec3(vec3: Vec3(T)) Vec2(T) {
            return Vec2(T){ .x = vec3.x, .y = vec3.y };
        }

        pub fn fromVec4(vec4: Vec4(T)) Vec2(T) {
            return Vec2(T){ .x = vec4.x, .y = vec4.y };
        }
    };
}

pub fn Vec3(comptime T: type) type {
    return extern struct {
        x: T,
        y: T,
        z: T,

        pub fn fromVec2(vec2: Vec2(T), z: T) Vec3(T) {
            return Vec3(T){ .x = vec2.x, .y = vec2.y, .z = z };
        }

        pub fn fromVec4(vec4: Vec4(T)) Vec3(T) {
            return Vec3(T){ .x = vec4.x, .y = vec4.y, .z = vec4.z };
        }
    };
}

pub fn Vec4(comptime T: type) type {
    return extern struct {
        x: T,
        y: T,
        z: T,
        w: T,

        pub fn fromVec2(vec2: Vec2(T), z: T, w: T) Vec4(T) {
            return Vec4(T){ .x = vec2.x, .y = vec2.y, .z = z, .w = w };
        }

        pub fn fromVec3(vec3: Vec3(T), w: T) Vec4(T) {
            return Vec4(T){ .x = vec3.x, .y = vec3.y, .z = vec3.z, .w = w };
        }
    };
}

pub fn add(a: anytype, b: @TypeOf(a)) @TypeOf(a) {
    const T = @TypeOf(a);
    validateVector(T);

    var result: T = undefined;
    inline for (comptime fieldNames(T)) |name| {
        @field(result, name) = @field(a, name) + @field(b, name);
    }
    return result;
}

test add {
    const a = Vec3(u32){ .x = 1, .y = 2, .z = 3 };
    const b = Vec3(u32){ .x = 4, .y = 5, .z = 6 };

    const result = add(a, b);
    const expected: Vec3(u32) = .{ .x = 5, .y = 7, .z = 9 };
    try expectEql(expected, result);
}

pub fn addScalar(vec: anytype, scalar: ElemT(@TypeOf(vec))) @TypeOf(vec) {
    const T = @TypeOf(vec);
    validateVector(T);

    var result: T = undefined;
    inline for (comptime fieldNames(T)) |name| {
        @field(result, name) = @field(vec, name) + scalar;
    }
    return result;
}

test addScalar {
    const v = Vec2(u32){ .x = 3, .y = 4 };
    const scalar: u32 = 5;

    const result: Vec2(u32) = addScalar(v, scalar);
    const expected: Vec2(u32) = .{ .x = 8, .y = 9 };
    try expectEql(expected, result);
}

pub fn sub(a: anytype, b: @TypeOf(a)) @TypeOf(a) {
    const T = @TypeOf(a);
    validateVector(T);

    var result: T = undefined;
    inline for (comptime fieldNames(T)) |name| {
        @field(result, name) = @field(a, name) - @field(b, name);
    }
    return result;
}

test sub {
    const a = Vec2(u32){ .x = 5, .y = 7 };
    const b = Vec2(u32){ .x = 2, .y = 3 };

    const result = sub(a, b);
    const expected: Vec2(u32) = .{ .x = 3, .y = 4 };
    try expectEql(expected, result);
}

pub fn subScalar(v: anytype, scalar: ElemT(@TypeOf(v))) @TypeOf(v) {
    return addScalar(v, -scalar);
}

test subScalar {
    const v = Vec3(i32){ .x = 10, .y = 20, .z = 30 };
    const scalar: i32 = 5;

    const result: Vec3(i32) = subScalar(v, scalar);
    const expected: Vec3(i32) = .{ .x = 5, .y = 15, .z = 25 };
    try expectEql(expected, result);
}

pub fn mulScalar(v: anytype, scalar: ElemT(@TypeOf(v))) @TypeOf(v) {
    const T = @TypeOf(v);
    validateVector(T);

    var result: T = undefined;
    inline for (comptime fieldNames(T)) |name| {
        @field(result, name) = @field(v, name) * scalar;
    }
    return result;
}

test mulScalar {
    const v = Vec4(u32){ .x = 1, .y = 2, .z = 3, .w = 4 };
    const scalar: u32 = 2;

    const result: Vec4(u32) = mulScalar(v, scalar);
    const expected: Vec4(u32) = .{ .x = 2, .y = 4, .z = 6, .w = 8 };
    try expectEql(expected, result);
}

pub fn dot(a: anytype, b: @TypeOf(a)) ElemT(@TypeOf(a)) {
    const T = @TypeOf(a);
    validateVector(T);
    var result: ElemT(T) = 0;
    inline for (comptime fieldNames(T)) |name| {
        result += @field(a, name) * @field(b, name);
    }
    return result;
}

test dot {
    const a = Vec3(u32){ .x = 1, .y = 2, .z = 3 };
    const b = Vec3(u32){ .x = 4, .y = 5, .z = 6 };

    const result = dot(a, b);
    const expected: u32 = 32; // 1*4 + 2*5 + 3*6
    try expectEql(expected, result);
}

/// The 2D cross product of two-element vectors, `a.x·b.y − a.y·b.x`: the z of their 3D cross product,
/// positive when `b` turns counterclockwise from `a`. A lever arm crossed with a force is the torque it
/// gives.
pub fn cross(a: anytype, b: @TypeOf(a)) ElemT(@TypeOf(a)) {
    const T = @TypeOf(a);
    validateVector(T);
    if (comptime elementCount(T) != 2) @compileError("Vector.cross is the 2D cross product, of two-element vectors");
    return a.x * b.y - a.y * b.x;
}

test cross {
    // b a quarter turn counterclockwise from a: positive, the product of their lengths.
    try expectEql(@as(f32, 6), cross(Vec2(f32){ .x = 2, .y = 0 }, Vec2(f32){ .x = 0, .y = 3 }));
    // Clockwise, negative; parallel, zero.
    try expectEql(@as(f32, -6), cross(Vec2(f32){ .x = 0, .y = 3 }, Vec2(f32){ .x = 2, .y = 0 }));
    try expectEql(@as(f32, 0), cross(Vec2(f32){ .x = 1, .y = 2 }, Vec2(f32){ .x = 2, .y = 4 }));
}

/// The 3D cross product of three-element vectors: perpendicular to both, as long as the area of the
/// parallelogram they span, turning from `a` toward `b` about it by the right-hand rule's arithmetic —
/// in egg-9's left-handed space, +x crossed with +y is +z, forward.
pub fn cross3(a: anytype, b: @TypeOf(a)) @TypeOf(a) {
    const T = @TypeOf(a);
    validateVector(T);
    if (comptime elementCount(T) != 3) @compileError("Vector.cross3 is the 3D cross product, of three-element vectors");
    return .{ .x = a.y * b.z - a.z * b.y, .y = a.z * b.x - a.x * b.z, .z = a.x * b.y - a.y * b.x };
}

test cross3 {
    const x = Vec3(f32){ .x = 1, .y = 0, .z = 0 };
    const y = Vec3(f32){ .x = 0, .y = 1, .z = 0 };
    const z = Vec3(f32){ .x = 0, .y = 0, .z = 1 };
    try expectEql(z, cross3(x, y));
    try expectEql(x, cross3(y, z));
    try expectEql(y, cross3(z, x));
    // Anticommutative, as long as the parallelogram's area, and zero for parallel vectors.
    try expectEql(Vec3(f32){ .x = 0, .y = 0, .z = -1 }, cross3(y, x));
    try expectEql(Vec3(f32){ .x = 0, .y = 0, .z = 6 }, cross3(Vec3(f32){ .x = 2, .y = 0, .z = 0 }, Vec3(f32){ .x = 1, .y = 3, .z = 0 }));
    try expectEql(Vec3(f32){ .x = 0, .y = 0, .z = 0 }, cross3(Vec3(f32){ .x = 1, .y = 2, .z = 3 }, Vec3(f32){ .x = 2, .y = 4, .z = 6 }));
}

pub fn length(v: anytype) ElemT(@TypeOf(v)) {
    const T = @TypeOf(v);
    validateVector(T);

    var sum: ElemT(T) = 0;
    inline for (comptime fieldNames(T)) |name| {
        const element = @field(v, name);
        sum += @as(ElemT(T), element) * @as(ElemT(T), element);
    }
    return std.math.sqrt(sum);
}

test length {
    const v = Vec3(f32){ .x = 1, .y = 2, .z = 2 };

    const result = length(v);
    const expected: f32 = 3.0; // sqrt(1^2 + 2^2 + 2^2) = sqrt(9) = 3
    try expectApproxEql(expected, result, std.math.floatEps(f32));
}

/// `v` scaled to length 1. A zero vector comes back as it is. Floats only.
pub fn normalize(v: anytype) @TypeOf(v) {
    const T = @TypeOf(v);
    validateVector(T);

    if (@typeInfo(ElemT(T)) != .float) {
        @compileError("Cannot normalize vector with non-floating point elements");
    }

    const len = length(v);
    if (len == 0) {
        return v;
    }

    var result: T = undefined;
    inline for (comptime fieldNames(T)) |name| {
        @field(result, name) = @field(v, name) / len;
    }
    return result;
}

test normalize {
    const v = Vec2(f32){ .x = 3, .y = 4 };

    const result = normalize(v);
    const expected: Vec2(f32) = .{ .x = 0.6, .y = 0.8 };
    try expectApproxEql(expected.x, result.x, std.math.floatEps(f32));
}

pub fn lerp(a: anytype, b: @TypeOf(a), t: ElemT(@TypeOf(a))) @TypeOf(a) {
    const T = @TypeOf(a);
    validateVector(T);

    var result: T = undefined;
    inline for (comptime fieldNames(T)) |name| {
        const a_elem = @field(a, name);
        const b_elem = @field(b, name);
        @field(result, name) = a_elem + (b_elem - a_elem) * t;
    }
    return result;
}

test lerp {
    const a = Vec2(f32){ .x = 0.0, .y = 0.0 };
    const b = Vec2(f32){ .x = 10.0, .y = 20.0 };
    const t: f32 = 0.5;

    const result = lerp(a, b, t);
    const expected: Vec2(f32) = .{ .x = 5.0, .y = 10.0 };
    try expectApproxEql(expected.x, result.x, std.math.floatEps(f32));
    try expectApproxEql(expected.y, result.y, std.math.floatEps(f32));
}

pub fn eql(a: anytype, b: @TypeOf(a)) bool {
    const T = @TypeOf(a);
    validateVector(T);

    inline for (comptime fieldNames(T)) |name| {
        if (@field(a, name) != @field(b, name)) {
            return false;
        }
    }
    return true;
}

pub fn simd(v: anytype) SimdT(@TypeOf(v)) {
    const T = @TypeOf(v);
    var result: SimdT(@TypeOf(v)) = undefined;
    inline for (comptime fieldNames(T), 0..) |name, idx| {
        const element = @field(v, name);
        result[idx] = element;
    }
    return result;
}

pub fn fromSimd(simd_vec: anytype) StructVecT(@TypeOf(simd_vec)) {
    const T = StructVecT(@TypeOf(simd_vec));
    var result: T = undefined;
    inline for (comptime fieldNames(T), 0..) |name, idx| {
        const element = simd_vec[idx];
        @field(result, name) = element;
    }
    return result;
}

pub fn SimdT(comptime T: type) type {
    validateVector(T);
    const element_count = fieldNames(T).len;
    const ElementT = ElemT(T);
    return @Vector(element_count, ElementT);
}

pub fn StructVecT(comptime T: type) type {
    const type_info = @typeInfo(T);
    if (type_info != .vector) {
        @compileError("Type is not a Simd Vector");
    }
    const len = type_info.vector.len;
    const ElementT = type_info.vector.child;
    return Vec(len, ElementT);
}

pub fn ElemT(comptime T: type) type {
    return fieldTypes(T)[0];
}

pub fn elementCount(comptime T: type) comptime_int {
    return fieldNames(T).len;
}

pub fn isVector(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct") {
        return false;
    }

    const ElementT = ElemT(T);
    const element_count = elementCount(T);
    switch (@typeInfo(ElementT)) {
        .int, .float => {},
        else => return false,
    }
    if (@sizeOf(T) != @sizeOf(ElementT) * element_count) {
        return false;
    }
    if (element_count < 2) {
        return false;
    }
    for (fieldTypes(T)) |FieldType| {
        if (FieldType != ElementT) {
            return false;
        }
    }
    return true;
}
pub fn validateVector(comptime T: type) void {
    if (!comptime isVector(T)) {
        @compileError(std.fmt.comptimePrint("Type {} is not a valid vector type\n", .{T}));
    }
}
