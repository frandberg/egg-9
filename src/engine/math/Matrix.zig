const std = @import("std");
const assert = std.debug.assert;
const Vector = @import("Vector.zig");

const testing = std.testing;
const expectEql = testing.expectEqual;
const expectAproxEql = testing.expectApproxEqRel;

///Column Major Matrix implementation
///Note that all matrix operation expects a matrices with layout: [coumn_count]Vector.Vec(row_count, T)
pub fn Mat(comptime row_count: comptime_int, column_count: comptime_int, comptime T: type) type {
    return [column_count]Vector.Vec(row_count, T);
}

pub fn identity(comptime N: comptime_int, comptime T: type) Mat(N, N, T) {
    var result: Mat(N, N, T) = undefined;
    const vec_field_names = comptime std.meta.fieldNames(Vector.Vec(N, T));
    inline for (0..N) |i| {
        inline for (vec_field_names, 0..) |name, j| {
            if (i == j) {
                @field(result[i], name) = @as(T, 1);
            } else {
                @field(result[i], name) = @as(T, 0);
            }
        }
    }
    return result;
}

test identity {
    const I3f = identity(3, f32);
    try expectEql(I3f[0], Vector.Vec3(f32){ .x = 1, .y = 0, .z = 0 });
    try expectEql(I3f[1], Vector.Vec3(f32){ .x = 0, .y = 1, .z = 0 });
    try expectEql(I3f[2], Vector.Vec3(f32){ .x = 0, .y = 0, .z = 1 });
}

pub fn mulMat(a: anytype, b: anytype) MulMatRetType(@TypeOf(a), @TypeOf(b)) {
    const A = @TypeOf(a);
    const B = @TypeOf(b);
    const ElementT = ElemT(A);

    const simd_a = simd(a);
    const simd_b = simd(b);

    const result_simd = mulMatSimd(
        rowCount(A),
        columnCount(A),
        columnCount(B),
        ElementT,
        simd_a,
        simd_b,
    );

    return fromSimd(result_simd);
}

test mulMat {
    const A = Mat(2, 3, f32){
        Vector.Vec2(f32){ .x = 1, .y = 2 },
        Vector.Vec2(f32){ .x = 3, .y = 4 },
        Vector.Vec2(f32){ .x = 5, .y = 6 },
    };
    const B = Mat(3, 2, f32){
        Vector.Vec3(f32){ .x = 7, .y = 8, .z = 9 },
        Vector.Vec3(f32){ .x = 10, .y = 11, .z = 12 },
    };

    const C = mulMat(A, B);
    const expected = Mat(2, 2, f32){
        Vector.Vec2(f32){ .x = 76, .y = 100 },
        Vector.Vec2(f32){ .x = 103, .y = 136 },
    };

    try expectEql(C, expected);
}

pub fn MulMatRetType(comptime A: type, comptime B: type) type {
    validateMatrix(A);
    validateMatrix(B);

    const a_row_count = rowCount(A);
    const b_column_count = columnCount(B);

    if (ElemT(A) != ElemT(B)) {
        @compileError("Matrix multiplication requires both matrices to have the same element type");
    }

    if (a_row_count != b_column_count) {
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
    const simd_mat = simd(mat);

    const result: @Vector(rowCount(MatT), ElemT(MatT)) = mulVecSimd(
        Vector.ElemT(VecT),
        rowCount(MatT),
        columnCount(MatT),
        simd_mat,
        simd_vec,
    );

    return Vector.fromSimd(result);
}

test mulVec {
    const M = Mat(2, 3, f32){
        Vector.Vec2(f32){ .x = 1, .y = 2 },
        Vector.Vec2(f32){ .x = 3, .y = 4 },
        Vector.Vec2(f32){ .x = 5, .y = 6 },
    };
    const v = Vector.Vec3(f32){ .x = 7, .y = 8, .z = 9 };

    const result = mulVec(M, v);
    const expected = Vector.Vec2(f32){ .x = 76, .y = 100 };

    try expectEql(result, expected);
}

pub fn MulVecRetT(comptime MatT: type) type {
    return Vector.Vec(rowCount(MatT), ElemT(MatT));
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
        simd(mat),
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
        Vector.Vec4(f32){ .x = 1, .y = 0, .z = 0, .w = 0 },
        Vector.Vec4(f32){ .x = 0, .y = 1, .z = 0, .w = 0 },
        Vector.Vec4(f32){ .x = 0, .y = 0, .z = 1, .w = 0 },
        Vector.Vec4(f32){ .x = 10, .y = 20, .z = 30, .w = 1 },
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

pub fn simd(mat: anytype) SimdT(@TypeOf(mat)) {
    const MatT = @TypeOf(mat);
    validateMatrix(MatT);
    const T: type = SimdT(@TypeOf(mat));

    const column_count = columnCount(MatT);

    var result: T = undefined;

    inline for (0..column_count) |j| {
        const col_simd = Vector.simd(mat[j]);
        result[j] = col_simd;
    }

    return result;
}

pub fn fromSimd(mat_simd: anytype) StructVecMatT(@TypeOf(mat_simd)) {
    const T: type = StructVecMatT(@TypeOf(mat_simd));

    const column_count = columnCount(T);

    var result: T = undefined;

    inline for (0..column_count) |j| {
        const col = Vector.fromSimd(mat_simd[j]);
        result[j] = col;
    }

    return result;
}

pub fn StructVecMatT(comptime T: type) type {
    const info = @typeInfo(T);
    return [info.array.len]Vector.StructVecT(info.array.child);
}

pub fn SimdT(comptime T: type) type {
    const column_count = columnCount(T);
    return [column_count]Vector.SimdT(@typeInfo(T).array.child);
}

pub fn isSquare(comptime T: type) bool {
    return rowCount(T) == columnCount(T);
}

pub fn rowCount(comptime T: type) comptime_int {
    return Vector.elementCount(@typeInfo(T).array.child);
}
pub fn columnCount(comptime T: type) comptime_int {
    validateMatrix(T);
    return @typeInfo(T).array.len;
}

pub fn ElemT(comptime T: type) type {
    return Vector.ElemT(@typeInfo(T).array.child);
}
pub fn isMatrix(comptime T: type) bool {
    if (@typeInfo(T) != .array) return false;
    const ColArray = @typeInfo(T).array;
    if (!Vector.isVector(ColArray.child)) return false;

    const col_count = ColArray.len;
    const row_count = Vector.elementCount(ColArray.child);
    if (col_count < 2 or col_count > 4) return false;
    if (row_count < 2 or row_count > 4) return false;
    return true;
}

pub fn validateMatrix(comptime T: type) void {
    if (!comptime isMatrix(T)) {
        @compileError(std.fmt.comptimePrint("Type {} is not a valid matrix type\n", .{T}));
    }
}
