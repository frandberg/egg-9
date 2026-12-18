const std = @import("std");
const Vector = @import("vector.zig");

const testing = std.testing;
const expectEql = testing.expectEqual;

/// A column-major matrix: `column_count` columns, each a `@Vector(row_count, T)`. Every operation in
/// this file takes that layout, from 2 to 4 rows and columns.
pub fn Mat(comptime row_count: comptime_int, column_count: comptime_int, comptime T: type) type {
    return [column_count]@Vector(row_count, T);
}

pub fn identity(comptime N: comptime_int, comptime T: type) Mat(N, N, T) {
    var result: Mat(N, N, T) = undefined;
    inline for (0..N) |i| {
        inline for (0..N) |j| {
            result[i][j] = if (i == j) @as(T, 1) else @as(T, 0);
        }
    }
    return result;
}

test identity {
    const I3f = identity(3, f32);
    try expectEql(I3f[0], @Vector(3, f32){ 1, 0, 0 });
    try expectEql(I3f[1], @Vector(3, f32){ 0, 1, 0 });
    try expectEql(I3f[2], @Vector(3, f32){ 0, 0, 1 });
}

/// `m` with its rows and columns swapped. For a rotation, its inverse.
pub fn transpose(m: anytype) Mat(columnCount(@TypeOf(m)), rowCount(@TypeOf(m)), ElemT(@TypeOf(m))) {
    validateMatrix(@TypeOf(m));
    var result: Mat(columnCount(@TypeOf(m)), rowCount(@TypeOf(m)), ElemT(@TypeOf(m))) = undefined;
    inline for (0..columnCount(@TypeOf(m))) |column| inline for (0..rowCount(@TypeOf(m))) |row| {
        result[row][column] = m[column][row];
    };
    return result;
}

test transpose {
    // A 2-row, 3-column matrix [1 3 5; 2 4 6] becomes the 3-row, 2-column [1 2; 3 4; 5 6].
    const m = Mat(2, 3, f32){ .{ 1, 2 }, .{ 3, 4 }, .{ 5, 6 } };
    try expectEql(Mat(3, 2, f32){ .{ 1, 3, 5 }, .{ 2, 4, 6 } }, transpose(m));
    try expectEql(m, transpose(transpose(m)));
}

pub fn mulMat(a: anytype, b: anytype) MulMatRetType(@TypeOf(a), @TypeOf(b)) {
    const A = @TypeOf(a);
    const B = @TypeOf(b);
    const ElementT = ElemT(A);

    const result_simd = mulMatSimd(
        rowCount(A),
        columnCount(A),
        columnCount(B),
        ElementT,
        a,
        b,
    );

    return result_simd;
}

test mulMat {
    const A = Mat(2, 3, f32){
        .{ 1, 2 },
        .{ 3, 4 },
        .{ 5, 6 },
    };
    const B = Mat(3, 2, f32){
        .{ 7, 8, 9 },
        .{ 10, 11, 12 },
    };

    const C = mulMat(A, B);
    const expected = Mat(2, 2, f32){
        .{ 76, 100 },
        .{ 103, 136 },
    };

    try expectEql(C, expected);
}

test "a non-square product needs A's columns to match B's rows, not A's rows B's columns" {
    // [1 2; 3 4] times [1 0 1; 0 1 1] is 2x2 by 2x3, which a check of A's rows against B's columns
    // rejects at compile time. The 2x3-by-3x2 test above passes either check.
    const A = Mat(2, 2, f32){ .{ 1, 3 }, .{ 2, 4 } };
    const B = Mat(2, 3, f32){ .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 } };
    try expectEql(Mat(2, 3, f32){ .{ 1, 3 }, .{ 2, 4 }, .{ 3, 7 } }, mulMat(A, B));
}

pub fn MulMatRetType(comptime A: type, comptime B: type) type {
    validateMatrix(A);
    validateMatrix(B);

    const a_row_count = rowCount(A);
    const a_column_count = columnCount(A);
    const b_row_count = rowCount(B);
    const b_column_count = columnCount(B);

    if (ElemT(A) != ElemT(B)) {
        @compileError("Matrix multiplication requires both matrices to have the same element type");
    }

    if (a_column_count != b_row_count) {
        @compileError("Matrix A column count must match Matrix B row count for multiplication");
    }
    return Mat(a_row_count, b_column_count, ElemT(A));
}

pub fn mulMatSimd(
    comptime RowsA: comptime_int,
    comptime ColumnsA: comptime_int,
    comptime ColumnsB: comptime_int,
    comptime ElementT: type,
    mat_a_simd: [ColumnsA]@Vector(RowsA, ElementT),
    mat_b_simd: [ColumnsB]@Vector(ColumnsA, ElementT),
) [ColumnsB]@Vector(RowsA, ElementT) {
    const ColumnT = @Vector(RowsA, ElementT);
    const ResultT = [ColumnsB]ColumnT;
    var result: ResultT = undefined;

    inline for (0..ColumnsB) |i| {
        var col_result: ColumnT = @splat(0);
        inline for (0..ColumnsA) |j| {
            col_result += mat_a_simd[j] * @as(ColumnT, @splat(mat_b_simd[i][j]));
        }
        result[i] = col_result;
    }

    return result;
}

pub fn mulVec(mat: anytype, vec: anytype) MulVecRetT(@TypeOf(mat)) {
    const MatT = @TypeOf(mat);
    const VecT = @TypeOf(vec);

    validateMatrix(MatT);
    Vector.validateVector(VecT);

    comptime {
        if (Vector.ElemT(VecT) != ElemT(MatT)) {
            @compileError("Matrix and vector element types must match for multiplication");
        }
        if (Vector.elementCount(VecT) != columnCount(MatT)) {
            @compileError("Matrix column count must match vector length for multiplication");
        }
    }

    const simd_vec = Vector.simd(vec);
    const result: @Vector(rowCount(MatT), ElemT(MatT)) = mulVecSimd(
        Vector.ElemT(VecT),
        rowCount(MatT),
        columnCount(MatT),
        mat,
        simd_vec,
    );

    return Vector.fromSimd(result);
}

test mulVec {
    const M = Mat(2, 3, f32){
        .{ 1, 2 },
        .{ 3, 4 },
        .{ 5, 6 },
    };
    const v = Vector.Vec3(f32){ .x = 7, .y = 8, .z = 9 };

    const result = mulVec(M, v);
    const expected = Vector.Vec2(f32){ .x = 76, .y = 100 };

    try expectEql(result, expected);
}

pub fn MulVecRetT(comptime MatT: type) type {
    return Vector.Vec(rowCount(MatT), ElemT(MatT));
}

/// The most the affine `m` stretches a length along one of its axes: the longest of its first columns
/// but the last, each the image of a unit axis, measured without the last row. A placement's largest
/// scale — what a radius or a deviation in its own space is at most, once it is turned and stretched
/// along its own axes.
pub fn measureLargestScale(m: anytype) ElemT(@TypeOf(m)) {
    const MatT = @TypeOf(m);
    validateMatrix(MatT);
    comptime if (!isSquare(MatT)) @compileError("An affine matrix is square");
    const n = columnCount(MatT) - 1;
    var largest: ElemT(MatT) = 0;
    inline for (0..n) |index| {
        var squared: ElemT(MatT) = 0;
        inline for (0..n) |row| squared += m[index][row] * m[index][row];
        largest = @max(largest, @sqrt(squared));
    }
    return largest;
}

test "the largest scale is the longest axis, turned, stretched or mirrored, the translation ignored" {
    // A quarter turn about z, stretched 2, 3 and -4 along its own axes, moved far off.
    const m: Mat(4, 4, f32) = .{ .{ 0, 2, 0, 0 }, .{ -3, 0, 0, 0 }, .{ 0, 0, -4, 0 }, .{ 100, 200, 300, 1 } };
    try testing.expectApproxEqAbs(@as(f32, 4), measureLargestScale(m), 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 1), measureLargestScale(identity(4, f32)), 1e-6);
    // An axis not along a world axis is measured whole: (3, 4, 0) is 5 long.
    const leaning: Mat(4, 4, f32) = .{ .{ 3, 4, 0, 0 }, .{ 0, 1, 0, 0 }, .{ 0, 0, 1, 0 }, .{ 0, 0, 0, 1 } };
    try testing.expectApproxEqAbs(@as(f32, 5), measureLargestScale(leaning), 1e-6);
}

pub fn mulVecAffine(mat: anytype, vec: anytype) @TypeOf(vec) {
    const MatT = @TypeOf(mat);
    const VecT = @TypeOf(vec);

    validateMatrix(MatT);
    Vector.validateVector(VecT);

    const affine_element_count = Vector.elementCount(VecT) + 1;
    const ElementT = ElemT(MatT);

    comptime {
        if (Vector.ElemT(VecT) != ElementT) {
            @compileError("Matrix and vector element types must match for multiplication");
        }
        if (!isSquare(MatT)) {
            @compileError("Affine multiplication requires a square matrix");
        }
        if (affine_element_count != columnCount(MatT)) {
            @compileError("Matrix column count must be vector length + 1 for affine multiplication");
        }

        if (affine_element_count > 4) {
            @compileError("Affine multiplication supports up to 4D vectors");
        }
    }

    var affine_vec: @Vector(affine_element_count, ElementT) = undefined;
    inline for (comptime std.meta.fieldNames(VecT), 0..) |name, i| {
        affine_vec[i] = @field(vec, name);
    }
    affine_vec[affine_element_count - 1] = 1;

    const result_simd = mulVecSimd(
        ElementT,
        rowCount(MatT),
        columnCount(MatT),
        mat,
        affine_vec,
    );

    var result: VecT = undefined;
    inline for (comptime std.meta.fieldNames(VecT), 0..) |name, i| {
        @field(result, name) = result_simd[i];
    }

    return result;
}

test mulVecAffine {
    const M = Mat(4, 4, f32){
        .{ 1, 0, 0, 0 },
        .{ 0, 1, 0, 0 },
        .{ 0, 0, 1, 0 },
        .{ 10, 20, 30, 1 },
    };
    const v = Vector.Vec3(f32){ .x = 1, .y = 2, .z = 3 };

    const result = mulVecAffine(M, v);
    const expected = Vector.Vec3(f32){ .x = 11, .y = 22, .z = 33 };

    try expectEql(result, expected);
}

fn mulVecSimd(
    comptime ElementT: type,
    comptime Rows: comptime_int,
    comptime Columns: comptime_int,
    mat_simd: [Columns]@Vector(Rows, ElementT),
    vec_simd: @Vector(Columns, ElementT),
) @Vector(Rows, ElementT) {
    const ResultT = @Vector(Rows, ElementT);

    var result: ResultT = @splat(0);
    inline for (0..Columns) |i| {
        result += mat_simd[i] * @as(ResultT, @splat(vec_simd[i]));
    }
    return result;
}

pub fn isSquare(comptime T: type) bool {
    return rowCount(T) == columnCount(T);
}

pub fn rowCount(comptime T: type) comptime_int {
    return @typeInfo(@typeInfo(T).array.child).vector.len;
}
pub fn columnCount(comptime T: type) comptime_int {
    validateMatrix(T);
    return @typeInfo(T).array.len;
}

pub fn ElemT(comptime T: type) type {
    return @typeInfo(@typeInfo(T).array.child).vector.child;
}
pub fn isMatrix(comptime T: type) bool {
    if (@typeInfo(T) != .array) return false;
    const ColArray = @typeInfo(T).array;
    if (@typeInfo(ColArray.child) != .vector) return false;

    const col_count = ColArray.len;
    const row_count = @typeInfo(ColArray.child).vector.len;
    if (col_count < 2 or col_count > 4) return false;
    if (row_count < 2 or row_count > 4) return false;
    return true;
}

pub fn validateMatrix(comptime T: type) void {
    if (!comptime isMatrix(T)) {
        @compileError(std.fmt.comptimePrint("Type {} is not a valid matrix type\n", .{T}));
    }
}
