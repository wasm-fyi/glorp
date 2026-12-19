const std = @import("std");

pub const ValType = enum(u8) {
    i32 = 0x7F,
    i64 = 0x7E,
    f32 = 0x7D,
    f64 = 0x7C,
    v128 = 0x7B,
    funcref = 0x70,
    externref = 0x6F,
    void_type = 0x40,
};

pub const Opcode = enum(u16) {
    @"unreachable" = 0x00,
    nop = 0x01,
    block = 0x02,
    loop = 0x03,
    @"if" = 0x04,
    @"else" = 0x05,
    end = 0x0B,
    br = 0x0C,
    br_if = 0x0D,
    @"return" = 0x0F,
    call = 0x10,
    call_indirect = 0x11,
    drop = 0x1A,
    select = 0x1B,
    local_get = 0x20,
    local_set = 0x21,
    local_tee = 0x22,
    global_get = 0x23,
    global_set = 0x24,
    table_get = 0x25,
    table_set = 0x26,
    i32_load = 0x28,
    i64_load = 0x29,
    i32_load8_u = 0x2D,
    i32_store = 0x36,
    memory_size = 0x3F,
    memory_grow = 0x40,
    i32_const = 0x41,
    i64_const = 0x42,
    f32_const = 0x43,
    f64_const = 0x44,
    i32_eqz = 0x45,
    i32_eq = 0x46,
    i32_ne = 0x47,
    i32_lt_s = 0x48,
    i32_lt_u = 0x49,
    i32_gt_s = 0x4A,
    i32_le_s = 0x4C,
    i32_ge_s = 0x4E,
    i32_ge_u = 0x4F,
    i64_add = 0x7C,
    i64_sub = 0x7D,
    i64_mul = 0x7E,
    i32_add = 0x6A,
    i32_sub = 0x6B,
    i32_mul = 0x6C,
    i32_div_s = 0x6D,
    i32_div_u = 0x6E,
    i32_rem_s = 0x6F,
    i32_rem_u = 0x70,
    i32_and = 0x71,
    i32_or = 0x72,
    i32_xor = 0x73,
    i32_shl = 0x74,
    i32_shr_u = 0x76,
    ref_null = 0xD0,
    ref_is_null = 0xD1,
    ref_func = 0xD2,
    memory_copy = 0xFC0A,
};

const MnemonicEntry = struct {
    name: []const u8,
    op: Opcode,
};

pub const MNEMONIC_LUT = [_]MnemonicEntry{
    .{ .name = "unreachable", .op = .@"unreachable" },
    .{ .name = "nop", .op = .nop },
    .{ .name = "block", .op = .block },
    .{ .name = "loop", .op = .loop },
    .{ .name = "if", .op = .@"if" },
    .{ .name = "else", .op = .@"else" },
    .{ .name = "end", .op = .end },
    .{ .name = "br", .op = .br },
    .{ .name = "br_if", .op = .br_if },
    .{ .name = "return", .op = .@"return" },
    .{ .name = "call", .op = .call },
    .{ .name = "call_indirect", .op = .call_indirect },
    .{ .name = "drop", .op = .drop },
    .{ .name = "select", .op = .select },
    .{ .name = "local.get", .op = .local_get },
    .{ .name = "local.set", .op = .local_set },
    .{ .name = "local.tee", .op = .local_tee },
    .{ .name = "global.get", .op = .global_get },
    .{ .name = "global.set", .op = .global_set },
    .{ .name = "table.get", .op = .table_get },
    .{ .name = "table.set", .op = .table_set },
    .{ .name = "i32.load", .op = .i32_load },
    .{ .name = "i64.load", .op = .i64_load },
    .{ .name = "i32.load8_u", .op = .i32_load8_u },
    .{ .name = "i32.store", .op = .i32_store },
    .{ .name = "memory.size", .op = .memory_size },
    .{ .name = "memory.grow", .op = .memory_grow },
    .{ .name = "i32.const", .op = .i32_const },
    .{ .name = "i64.const", .op = .i64_const },
    .{ .name = "f32.const", .op = .f32_const },
    .{ .name = "f64.const", .op = .f64_const },
    .{ .name = "i32.eqz", .op = .i32_eqz },
    .{ .name = "i32.eq", .op = .i32_eq },
    .{ .name = "i32.ne", .op = .i32_ne },
    .{ .name = "i32.lt_s", .op = .i32_lt_s },
    .{ .name = "i32.lt_u", .op = .i32_lt_u },
    .{ .name = "i32.gt_s", .op = .i32_gt_s },
    .{ .name = "i32.le_s", .op = .i32_le_s },
    .{ .name = "i32.ge_s", .op = .i32_ge_s },
    .{ .name = "i32.ge_u", .op = .i32_ge_u },
    .{ .name = "i64.add", .op = .i64_add },
    .{ .name = "i64.sub", .op = .i64_sub },
    .{ .name = "i64.mul", .op = .i64_mul },
    .{ .name = "i32.add", .op = .i32_add },
    .{ .name = "i32.sub", .op = .i32_sub },
    .{ .name = "i32.mul", .op = .i32_mul },
    .{ .name = "i32.div_s", .op = .i32_div_s },
    .{ .name = "i32.div_u", .op = .i32_div_u },
    .{ .name = "i32.rem_s", .op = .i32_rem_s },
    .{ .name = "i32.rem_u", .op = .i32_rem_u },
    .{ .name = "i32.and", .op = .i32_and },
    .{ .name = "i32.or", .op = .i32_or },
    .{ .name = "i32.xor", .op = .i32_xor },
    .{ .name = "i32.shl", .op = .i32_shl },
    .{ .name = "i32.shr_u", .op = .i32_shr_u },
    .{ .name = "ref.null", .op = .ref_null },
    .{ .name = "ref.is_null", .op = .ref_is_null },
    .{ .name = "ref.func", .op = .ref_func },
    .{ .name = "memory.copy", .op = .memory_copy },
};

pub fn lookupOpcode(name: []const u8) ?Opcode {
    for (MNEMONIC_LUT) |entry| {
        if (std.mem.eql(u8, entry.name, name)) return entry.op;
    }
    return null;
}

pub fn lookupValType(name: []const u8) ?ValType {
    if (std.mem.eql(u8, name, "i32")) return .i32;
    if (std.mem.eql(u8, name, "i64")) return .i64;
    if (std.mem.eql(u8, name, "f32")) return .f32;
    if (std.mem.eql(u8, name, "f64")) return .f64;
    if (std.mem.eql(u8, name, "v128")) return .v128;
    if (std.mem.eql(u8, name, "funcref")) return .funcref;
    if (std.mem.eql(u8, name, "externref")) return .externref;
    return null;
}
