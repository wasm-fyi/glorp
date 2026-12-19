const arena_mod = @import("arena.zig");
const objects = @import("objects.zig");

pub const PyVal = arena_mod.PyVal;
pub const PyStr = objects.PyStr;
pub const PyCode = objects.PyCode;
pub const Arena = arena_mod.Arena;

pub const Op = enum(u8) {
    nop = 0,
    load_const = 1,
    load_fast = 2,
    store_fast = 3,
    load_global = 4,
    store_global = 5,
    load_attr = 6,
    store_attr = 7,
    binary_add = 8,
    binary_sub = 9,
    binary_mul = 10,
    binary_floor_div = 11,
    binary_mod = 12,
    binary_pow = 13,
    binary_and = 14,
    binary_or = 15,
    binary_xor = 16,
    binary_lshift = 17,
    binary_rshift = 18,
    unary_neg = 19,
    unary_not = 20,
    unary_invert = 21,
    compare_op = 22,
    pop_top = 23,
    dup_top = 24,
    rot_two = 25,
    jump_abs = 26,
    pop_jump_if_false = 27,
    pop_jump_if_true = 28,
    jump_if_false_or_pop = 29,
    jump_if_true_or_pop = 30,
    get_iter = 31,
    for_iter = 32,
    build_list = 33,
    build_tuple = 34,
    build_map = 35,
    binary_subscr = 36,
    store_subscr = 37,
    slice_op = 38,
    call_function = 39,
    call_method = 40,
    make_function = 41,
    load_deref = 42,
    store_deref = 43,
    build_class = 44,
    setup_except = 45,
    pop_except = 46,
    raise_exc = 47,
    return_value = 48,
    unpack_sequence = 49,
    halt = 50,
};

pub const OP_COUNT: usize = 51;

pub const CmpKind = enum(u24) {
    eq = 0,
    ne = 1,
    lt = 2,
    le = 3,
    gt = 4,
    ge = 5,
    in_op = 6,
    not_in = 7,
    is_op = 8,
};

pub const Instr = packed struct(u32) {
    op: u8,
    arg: u24,

    pub inline fn make(op: Op, arg: u24) Instr {
        return .{ .op = @intFromEnum(op), .arg = arg };
    }
};

pub const BuiltinId = enum(u64) {
    len = 0,
    range = 1,
    abs = 2,
    min = 3,
    max = 4,
    sum = 5,
    sorted = 6,
    hash = 7,
    int_fn = 8,
    str_fn = 9,
    list_fn = 10,
    dict_fn = 11,
    isinstance = 12,
    enumerate = 13,
    zip = 14,
    ord = 15,
    chr = 16,
    gc_collect = 17,
};
