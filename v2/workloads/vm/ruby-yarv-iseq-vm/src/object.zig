const std = @import("std");
const val = @import("value.zig");
const Value = val.Value;

pub const ClassId = enum(u16) {
    c_object = 0,
    c_nil = 1,
    c_true = 2,
    c_false = 3,
    c_integer = 4,
    c_symbol = 5,
    c_array = 6,
    c_range = 7,
    c_proc = 8,
    c_counter = 9,
    c_account = 10,
    c_vector2 = 11,
    c_node = 12,
};

pub const SymId = enum(u16) {
    sym_score = 0,
    sym_value = 1,
    sym_inc = 2,
    sym_map = 3,
    sym_select = 4,
    sym_reduce = 5,
    sym_each = 6,
    sym_length = 7,
    sym_sum_triple = 8,
    sym_magnitude_sq = 9,
    sym_combine = 10,
    sym_call = 11,
};

pub const IvarIdx = enum(u8) {
    iv_a = 0,
    iv_b = 1,
    iv_c = 2,
    iv_d = 3,
};

pub const MethodKind = enum(u8) {
    none = 0,
    native = 1,
    iseq = 2,
};

pub const InlineCache = struct {
    class_id: u16 = 0xFFFF,
    serial: u32 = 0,
    kind: MethodKind = .none,
    method_idx: u16 = 0,
};

pub const RubyObject = struct {
    class_id: ClassId,
    ivars: [4]Value = .{ Value.NIL, Value.NIL, Value.NIL, Value.NIL },
};

pub const RubyArray = struct {
    items: std.ArrayListUnmanaged(Value) = .empty,
};

pub const RubyRange = struct {
    begin: i64,
    end: i64,
    exclusive: bool,
};

pub const RubyProc = struct {
    iseq_id: u16,
    ep_frame: i32,
};

pub const MethodDef = struct {
    sym: SymId,
    kind: MethodKind,
    index: u16,
};

pub const ClassDef = struct {
    id: ClassId,
    super: ?ClassId,
    methods: std.ArrayListUnmanaged(MethodDef) = .empty,
};

pub fn classOf(v: Value, objs: []const RubyObject) ClassId {
    return switch (v.tag) {
        .nil => .c_nil,
        .false_val => .c_false,
        .true_val => .c_true,
        .fixnum => .c_integer,
        .symbol => .c_symbol,
        .array => .c_array,
        .range => .c_range,
        .proc_val => .c_proc,
        .object => objs[v.asU32()].class_id,
    };
}
