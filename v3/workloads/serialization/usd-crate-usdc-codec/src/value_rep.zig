const std = @import("std");

/// OpenUSD Crate ValueTypeEnum (official pxr/usd/usd/crateDataTypes.h numbering)
pub const ValueType = enum(u8) {
    invalid = 0,
    bool_t = 1,
    uchar_t = 2,
    int_t = 3,
    uint_t = 4,
    int64_t = 5,
    uint64_t = 6,
    half_t = 7,
    float_t = 8,
    double_t = 9,
    string_t = 10,
    token_t = 11,
    asset_path_t = 12,
    matrix4d_t = 15,
    quatf_t = 19,
    vec2f_t = 23,
    vec3f_t = 27,
    vec4f_t = 31,
    token_vector_t = 34,
    specifier_t = 37,
    variability_t = 39,
    path_list_op_t = 41,
    time_samples_t = 46,
};

/// OpenUSD SdfSpecifier
pub const Specifier = enum(u32) {
    def = 0,
    over = 1,
    class = 2,
};

/// OpenUSD SdfSpecType
pub const SpecType = enum(i32) {
    unknown = 0,
    attribute = 1,
    connection = 2,
    expression = 3,
    mapper = 4,
    mapper_arg = 5,
    prim = 6,
    pseudo_root = 7,
    relationship = 8,
    relationship_target = 9,
    variant = 10,
    variant_set = 11,
};

/// OpenUSD 64-bit ValueRep bitfield (exact OpenUSD layout):
///   bit 63:     is_array
///   bit 62:     is_inlined
///   bit 61:     is_compressed
///   bits 55..48: ValueType (8 bits)
///   bits 47..0: 48-bit payload (inline value OR 48-bit file offset in memory64)
pub const ValueRep = struct {
    bits: u64,

    pub const IS_ARRAY_BIT: u64 = 1 << 63;
    pub const IS_INLINED_BIT: u64 = 1 << 62;
    pub const IS_COMPRESSED_BIT: u64 = 1 << 61;
    pub const PAYLOAD_MASK: u64 = (1 << 48) - 1;

    pub fn make(
        vtype: ValueType,
        is_inlined: bool,
        is_array: bool,
        is_compressed: bool,
        payload_val: u64,
    ) ValueRep {
        var b: u64 = payload_val & PAYLOAD_MASK;
        b |= @as(u64, @intFromEnum(vtype)) << 48;
        if (is_array) b |= IS_ARRAY_BIT;
        if (is_inlined) b |= IS_INLINED_BIT;
        if (is_compressed) b |= IS_COMPRESSED_BIT;
        return .{ .bits = b };
    }

    pub fn inlineBool(v: bool) ValueRep {
        return make(.bool_t, true, false, false, if (v) 1 else 0);
    }

    pub fn inlineInt(v: i32) ValueRep {
        return make(.int_t, true, false, false, @as(u32, @bitCast(v)));
    }

    pub fn inlineFloat(v: f32) ValueRep {
        return make(.float_t, true, false, false, @as(u32, @bitCast(v)));
    }

    pub fn inlineToken(token_idx: u32) ValueRep {
        return make(.token_t, true, false, false, token_idx);
    }

    pub fn inlineString(str_idx: u32) ValueRep {
        return make(.string_t, true, false, false, str_idx);
    }

    pub fn inlineAssetPath(token_idx: u32) ValueRep {
        return make(.asset_path_t, true, false, false, token_idx);
    }

    pub fn inlineSpecifier(spec: Specifier) ValueRep {
        return make(.specifier_t, true, false, false, @intFromEnum(spec));
    }

    pub fn inlineVariability(is_uniform: bool) ValueRep {
        return make(.variability_t, true, false, false, if (is_uniform) 1 else 0);
    }

    pub fn outOfLine(vtype: ValueType, is_array: bool, is_compressed: bool, file_offset: u64) ValueRep {
        return make(vtype, false, is_array, is_compressed, file_offset);
    }

    pub inline fn isArray(self: ValueRep) bool {
        return (self.bits & IS_ARRAY_BIT) != 0;
    }

    pub inline fn isInlined(self: ValueRep) bool {
        return (self.bits & IS_INLINED_BIT) != 0;
    }

    pub inline fn isCompressed(self: ValueRep) bool {
        return (self.bits & IS_COMPRESSED_BIT) != 0;
    }

    pub inline fn valueType(self: ValueRep) ValueType {
        const raw: u8 = @truncate((self.bits >> 48) & 0xff);
        return @enumFromInt(raw);
    }

    pub inline fn payload(self: ValueRep) u64 {
        return self.bits & PAYLOAD_MASK;
    }
};

pub const Vec3f = struct {
    x: f32,
    y: f32,
    z: f32,
};

pub const Matrix4d = struct {
    m: [16]f64,

    pub fn identity() Matrix4d {
        return .{ .m = .{
            1, 0, 0, 0,
            0, 1, 0, 0,
            0, 0, 1, 0,
            0, 0, 0, 1,
        } };
    }

    pub fn fromTRS(tx: f64, ty: f64, tz: f64, rx: f64, ry: f64, sx: f64, sy: f64, sz: f64) Matrix4d {
        const cx = @cos(rx);
        const snx = @sin(rx);
        const cy = @cos(ry);
        const sny = @sin(ry);
        return .{ .m = .{
            cy * sx,        0.0,      -sny * sx, 0.0,
            snx * sny * sy, cx * sy,  snx * cy * sy, 0.0,
            cx * sny * sz,  -snx * sz, cx * cy * sz, 0.0,
            tx,             ty,       tz,        1.0,
        } };
    }

    pub fn mul(a: Matrix4d, b: Matrix4d) Matrix4d {
        var out: Matrix4d = .{ .m = @splat(0.0) };
        for (0..4) |r| {
            for (0..4) |c| {
                var sum: f64 = 0.0;
                for (0..4) |k| {
                    sum += a.m[r * 4 + k] * b.m[k * 4 + c];
                }
                out.m[r * 4 + c] = sum;
            }
        }
        return out;
    }

    pub fn transformPoint(self: Matrix4d, p: Vec3f) Vec3f {
        const x: f64 = p.x;
        const y: f64 = p.y;
        const z: f64 = p.z;
        return .{
            .x = @floatCast(x * self.m[0] + y * self.m[4] + z * self.m[8] + self.m[12]),
            .y = @floatCast(x * self.m[1] + y * self.m[5] + z * self.m[9] + self.m[13]),
            .z = @floatCast(x * self.m[2] + y * self.m[6] + z * self.m[10] + self.m[14]),
        };
    }
};
