const std = @import("std");
const val = @import("value.zig");
const obj = @import("object.zig");
const iseq = @import("iseq.zig");
const vm_mod = @import("vm.zig");

const Value = val.Value;
const ClassId = obj.ClassId;
const SymId = obj.SymId;
const ISeq = iseq.ISeq;
const Insn = iseq.Insn;
const YarvVM = vm_mod.YarvVM;

// Native Array#map: iterates items, calls block via executeLoop, collects results
fn nativeArrayMap(vm: *YarvVM, self_val: Value, _: []const Value, blk_iseq: i32, blk_ep: i32) Value {
    if (self_val.tag != .array or blk_iseq < 0) return self_val;

    const src_len = vm.arrays.items[self_val.asU32()].items.items.len;
    const out = vm.allocArray(&.{}) catch return Value.NIL;
    const blk_id: u16 = @intCast(blk_iseq);
    const blk_self = vm.frames[@intCast(blk_ep)].self_val;

    for (0..src_len) |i| {
        const el = vm.arrays.items[self_val.asU32()].items.items[i];
        vm.block_invokes += 1;
        const save_fp = vm.fp;
        vm.pushFrame(blk_id, blk_self, &.{el}, blk_ep, -1, -1);
        const mapped = vm.executeLoop(save_fp) catch Value.NIL;
        vm.arrays.items[out.asU32()].items.append(vm.alloc, mapped) catch {};
    }
    return out;
}

// Native Array#select: filters elements where block returns truthy
fn nativeArraySelect(vm: *YarvVM, self_val: Value, _: []const Value, blk_iseq: i32, blk_ep: i32) Value {
    if (self_val.tag != .array or blk_iseq < 0) return self_val;

    const src_len = vm.arrays.items[self_val.asU32()].items.items.len;
    const out = vm.allocArray(&.{}) catch return Value.NIL;
    const blk_id: u16 = @intCast(blk_iseq);
    const blk_self = vm.frames[@intCast(blk_ep)].self_val;

    for (0..src_len) |i| {
        const el = vm.arrays.items[self_val.asU32()].items.items[i];
        vm.block_invokes += 1;
        const save_fp = vm.fp;
        vm.pushFrame(blk_id, blk_self, &.{el}, blk_ep, -1, -1);
        const keep = vm.executeLoop(save_fp) catch Value.FALSE;
        if (keep.isTruthy()) {
            vm.arrays.items[out.asU32()].items.append(vm.alloc, el) catch {};
        }
    }
    return out;
}

// Native Array#reduce(init): folds array via block(acc, el)
fn nativeArrayReduce(vm: *YarvVM, self_val: Value, args: []const Value, blk_iseq: i32, blk_ep: i32) Value {
    if (self_val.tag != .array) return Value.NIL;
    var acc = if (args.len > 0) args[0] else Value.fixnum(0);
    if (blk_iseq < 0) return acc;

    const src_len = vm.arrays.items[self_val.asU32()].items.items.len;
    const blk_id: u16 = @intCast(blk_iseq);
    const blk_self = vm.frames[@intCast(blk_ep)].self_val;

    for (0..src_len) |i| {
        const el = vm.arrays.items[self_val.asU32()].items.items[i];
        vm.block_invokes += 1;
        const save_fp = vm.fp;
        vm.pushFrame(blk_id, blk_self, &.{ acc, el }, blk_ep, -1, -1);
        acc = vm.executeLoop(save_fp) catch acc;
    }
    return acc;
}

// Native Range#each: yields integers in range to block
fn nativeRangeEach(vm: *YarvVM, self_val: Value, _: []const Value, blk_iseq: i32, blk_ep: i32) Value {
    if (self_val.tag != .range or blk_iseq < 0) return self_val;

    const rg = vm.ranges.items[self_val.asU32()];
    const blk_id: u16 = @intCast(blk_iseq);
    const blk_self = vm.frames[@intCast(blk_ep)].self_val;

    const end_excl = if (rg.exclusive) rg.end else rg.end + 1;
    var k = rg.begin;
    while (k < end_excl) : (k += 1) {
        vm.block_invokes += 1;
        const save_fp = vm.fp;
        vm.pushFrame(blk_id, blk_self, &.{Value.fixnum(k)}, blk_ep, -1, -1);
        _ = vm.executeLoop(save_fp) catch Value.NIL;
    }
    return self_val;
}

pub const NATIVE_FNS = [_]vm_mod.NativeFn{
    nativeArrayMap,
    nativeArraySelect,
    nativeArrayReduce,
    nativeRangeEach,
};

// ISeq IDs:
const IQ_MAIN: u16 = 0;
const IQ_BLK_MAP: u16 = 1;
const IQ_BLK_SELECT: u16 = 2;
const IQ_BLK_REDUCE: u16 = 3;
const IQ_BLK_RANGE_EACH: u16 = 4;
const IQ_COUNTER_SCORE_V1: u16 = 5;
const IQ_COUNTER_SCORE_V2: u16 = 6;
const IQ_ACCOUNT_SCORE: u16 = 7;
const IQ_VECTOR_SCORE: u16 = 8;
const IQ_SUM_TRIPLE: u16 = 9;
const IQ_CUSTOM_YIELD: u16 = 10;
const IQ_BLK_CUSTOM: u16 = 11;

// ISeq 1: block { |x| (x * 3 + outer_bias) } -> reads outer local 0 (ep hop 1)
const insns_blk_map = [_]Insn{
    .{ .op = .getlocal, .a = 0, .b = 0 }, // x
    .{ .op = .putobject, .val_imm = Value.fixnum(3) },
    .{ .op = .opt_mult },
    .{ .op = .getlocal, .a = 0, .b = 1 }, // outer local[0] = bias
    .{ .op = .opt_plus },
    .{ .op = .leave },
};

// ISeq 2: block { |x| (x % 5) != 0 }
const insns_blk_select = [_]Insn{
    .{ .op = .getlocal, .a = 0, .b = 0 },
    .{ .op = .putobject, .val_imm = Value.fixnum(5) },
    .{ .op = .opt_mod },
    .{ .op = .putobject, .val_imm = Value.fixnum(0) },
    .{ .op = .opt_neq },
    .{ .op = .leave },
};

// ISeq 3: block { |acc, x| acc + x; also increments outer local[1] counter! }
const insns_blk_reduce = [_]Insn{
    .{ .op = .getlocal, .a = 1, .b = 1 }, // outer count
    .{ .op = .opt_succ },
    .{ .op = .setlocal, .a = 1, .b = 1 }, // mutate outer local[1]!
    .{ .op = .getlocal, .a = 0, .b = 0 }, // acc
    .{ .op = .getlocal, .a = 1, .b = 0 }, // x
    .{ .op = .opt_plus },
    .{ .op = .leave },
};

// ISeq 4: range each block { |i| outer_sum += i * i }
const insns_blk_range = [_]Insn{
    .{ .op = .getlocal, .a = 2, .b = 1 }, // outer local[2] = range_sum
    .{ .op = .getlocal, .a = 0, .b = 0 },
    .{ .op = .dup },
    .{ .op = .opt_mult },
    .{ .op = .opt_plus },
    .{ .op = .setlocal, .a = 2, .b = 1 },
    .{ .op = .putnil },
    .{ .op = .leave },
};

// ISeq 5: Counter#score v1: ivar[0] * 7 + ivar[1]
const insns_counter_v1 = [_]Insn{
    .{ .op = .getivar, .a = 0 },
    .{ .op = .putobject, .val_imm = Value.fixnum(7) },
    .{ .op = .opt_mult },
    .{ .op = .getivar, .a = 1 },
    .{ .op = .opt_plus },
    .{ .op = .leave },
};

// ISeq 6: Counter#score v2 (post-redefine_method monkey patch!): ivar[0] * 13 - ivar[1]
const insns_counter_v2 = [_]Insn{
    .{ .op = .getivar, .a = 0 },
    .{ .op = .putobject, .val_imm = Value.fixnum(13) },
    .{ .op = .opt_mult },
    .{ .op = .getivar, .a = 1 },
    .{ .op = .opt_minus },
    .{ .op = .leave },
};

// ISeq 7: Account#score: ivar[0] - ivar[1]
const insns_account = [_]Insn{
    .{ .op = .getivar, .a = 0 },
    .{ .op = .getivar, .a = 1 },
    .{ .op = .opt_minus },
    .{ .op = .leave },
};

// ISeq 8: Vector2#score: ivar[0]^2 + ivar[1]^2
const insns_vector = [_]Insn{
    .{ .op = .getivar, .a = 0 },
    .{ .op = .dup },
    .{ .op = .opt_mult },
    .{ .op = .getivar, .a = 1 },
    .{ .op = .dup },
    .{ .op = .opt_mult },
    .{ .op = .opt_plus },
    .{ .op = .leave },
};

// ISeq 9: Object#sum_triple(arr_splat): splats + expands 3 args -> a + b*2 + c*3
const insns_sum_triple = [_]Insn{
    .{ .op = .getlocal, .a = 0, .b = 0 },
    .{ .op = .splatarray },
    .{ .op = .expandarray, .a = 3 }, // pushes [2], [1], [0] -> top is [0]
    .{ .op = .swap },
    .{ .op = .putobject, .val_imm = Value.fixnum(2) },
    .{ .op = .opt_mult },
    .{ .op = .opt_plus },
    .{ .op = .swap },
    .{ .op = .putobject, .val_imm = Value.fixnum(3) },
    .{ .op = .opt_mult },
    .{ .op = .opt_plus },
    .{ .op = .leave },
};

// ISeq 10: Object#custom_yield(x): yields x and x+1 via invokeblock, sums results
const insns_custom_yield = [_]Insn{
    .{ .op = .getlocal, .a = 0, .b = 0 },
    .{ .op = .invokeblock, .a = 1 },
    .{ .op = .getlocal, .a = 0, .b = 0 },
    .{ .op = .opt_succ },
    .{ .op = .invokeblock, .a = 1 },
    .{ .op = .opt_plus },
    .{ .op = .leave },
};

// ISeq 11: custom yield block { |v| v * 11 + outer_bias }
const insns_blk_custom = [_]Insn{
    .{ .op = .getlocal, .a = 0, .b = 0 },
    .{ .op = .putobject, .val_imm = Value.fixnum(11) },
    .{ .op = .opt_mult },
    .{ .op = .getlocal, .a = 0, .b = 1 },
    .{ .op = .opt_plus },
    .{ .op = .leave },
};

// ISeq 0: Main driver
// locals: 0=bias, 1=reduce_count (initially arg1=poly_arr, moved to 4), 2=range_sum, 3=range_obj, 4=poly_arr, 5=i, 6=acc, 7=tmp
const insns_main = [_]Insn{
    // pc=0..5: copy arg1 (poly_arr) -> local[4], init local[1]=0, local[2]=0
    .{ .op = .getlocal, .a = 1, .b = 0 },
    .{ .op = .setlocal, .a = 4, .b = 0 },
    .{ .op = .putobject, .val_imm = Value.fixnum(0) },
    .{ .op = .setlocal, .a = 1, .b = 0 },
    .{ .op = .putobject, .val_imm = Value.fixnum(0) },
    .{ .op = .setlocal, .a = 2, .b = 0 },

    // pc=6..12: (1..24).each { |i| range_sum += i*i }
    .{ .op = .putobject, .val_imm = Value.fixnum(1) },
    .{ .op = .putobject, .val_imm = Value.fixnum(24) },
    .{ .op = .newrange, .a = 0 },
    .{ .op = .dup },
    .{ .op = .setlocal, .a = 3, .b = 0 },
    .{ .op = .send, .a = 0, .b = @intFromEnum(SymId.sym_each), .c = 0, .val_imm = Value.fixnum(IQ_BLK_RANGE_EACH) },
    .{ .op = .pop },

    // pc=13..21: arr = splatarray(1..16).map { |x| x*3 + bias }.select { |x| x%5 != 0 }.reduce(0) { ... }
    .{ .op = .putobject, .val_imm = Value.fixnum(1) },
    .{ .op = .putobject, .val_imm = Value.fixnum(16) },
    .{ .op = .newrange, .a = 0 },
    .{ .op = .splatarray },
    .{ .op = .send, .a = 0, .b = @intFromEnum(SymId.sym_map), .c = 1, .val_imm = Value.fixnum(IQ_BLK_MAP) },
    .{ .op = .send, .a = 0, .b = @intFromEnum(SymId.sym_select), .c = 2, .val_imm = Value.fixnum(IQ_BLK_SELECT) },
    .{ .op = .putobject, .val_imm = Value.fixnum(0) },
    .{ .op = .send, .a = 1, .b = @intFromEnum(SymId.sym_reduce), .c = 3, .val_imm = Value.fixnum(IQ_BLK_REDUCE) },
    .{ .op = .setlocal, .a = 6, .b = 0 },

    // pc=22..23: i = 0
    .{ .op = .putobject, .val_imm = Value.fixnum(0) },
    .{ .op = .setlocal, .a = 5, .b = 0 },
    // pc=24..28: loop head
    .{ .op = .getlocal, .a = 5, .b = 0 },
    .{ .op = .getlocal, .a = 4, .b = 0 },
    .{ .op = .opt_length },
    .{ .op = .opt_lt },
    .{ .op = .branchunless, .a = 45 },

    // pc=29..33: At i == 18, monkey-patch Counter#score -> v2 (invalidates IC!)
    .{ .op = .getlocal, .a = 5, .b = 0 },
    .{ .op = .putobject, .val_imm = Value.fixnum(18) },
    .{ .op = .opt_eq },
    .{ .op = .branchunless, .a = 34 },
    .{ .op = .redefine_method, .a = @intFromEnum(ClassId.c_counter), .b = @intFromEnum(SymId.sym_score), .c = IQ_COUNTER_SCORE_V2 },

    // pc=34..44: acc += poly_arr[i].score; i += 1; jump 24
    .{ .op = .getlocal, .a = 6, .b = 0 },
    .{ .op = .getlocal, .a = 4, .b = 0 },
    .{ .op = .getlocal, .a = 5, .b = 0 },
    .{ .op = .opt_aref },
    .{ .op = .opt_send_without_block, .a = 0, .b = @intFromEnum(SymId.sym_score), .c = 4 },
    .{ .op = .opt_plus },
    .{ .op = .setlocal, .a = 6, .b = 0 },

    .{ .op = .getlocal, .a = 5, .b = 0 },
    .{ .op = .opt_succ },
    .{ .op = .setlocal, .a = 5, .b = 0 },
    .{ .op = .jump, .a = 24 },

    // pc=45: test concatarray + sum_triple(splat) + invokeblock custom_yield
    .{ .op = .putself },
    .{ .op = .putobject, .val_imm = Value.fixnum(10) },
    .{ .op = .putobject, .val_imm = Value.fixnum(20) },
    .{ .op = .newarray, .a = 2 },
    .{ .op = .putobject, .val_imm = Value.fixnum(30) },
    .{ .op = .newarray, .a = 1 },
    .{ .op = .concatarray },
    .{ .op = .opt_send_without_block, .a = 1, .b = @intFromEnum(SymId.sym_sum_triple), .c = 5 },
    .{ .op = .getlocal, .a = 6, .b = 0 },
    .{ .op = .opt_plus },
    .{ .op = .setlocal, .a = 6, .b = 0 },

    .{ .op = .putself },
    .{ .op = .getlocal, .a = 1, .b = 0 }, // reduce_count
    .{ .op = .send, .a = 1, .b = @intFromEnum(SymId.sym_combine), .c = 6, .val_imm = Value.fixnum(IQ_BLK_CUSTOM) },
    .{ .op = .getlocal, .a = 6, .b = 0 },
    .{ .op = .opt_plus },
    .{ .op = .getlocal, .a = 2, .b = 0 }, // range_sum
    .{ .op = .opt_plus },
    .{ .op = .leave },
};

pub const ALL_ISEQS = [_]ISeq{
    .{ .id = IQ_MAIN, .num_params = 2, .num_locals = 8, .insns = &insns_main, .ic_count = 7 },
    .{ .id = IQ_BLK_MAP, .num_params = 1, .num_locals = 1, .insns = &insns_blk_map, .ic_count = 0 },
    .{ .id = IQ_BLK_SELECT, .num_params = 1, .num_locals = 1, .insns = &insns_blk_select, .ic_count = 0 },
    .{ .id = IQ_BLK_REDUCE, .num_params = 2, .num_locals = 2, .insns = &insns_blk_reduce, .ic_count = 0 },
    .{ .id = IQ_BLK_RANGE_EACH, .num_params = 1, .num_locals = 1, .insns = &insns_blk_range, .ic_count = 0 },
    .{ .id = IQ_COUNTER_SCORE_V1, .num_params = 0, .num_locals = 0, .insns = &insns_counter_v1, .ic_count = 0 },
    .{ .id = IQ_COUNTER_SCORE_V2, .num_params = 0, .num_locals = 0, .insns = &insns_counter_v2, .ic_count = 0 },
    .{ .id = IQ_ACCOUNT_SCORE, .num_params = 0, .num_locals = 0, .insns = &insns_account, .ic_count = 0 },
    .{ .id = IQ_VECTOR_SCORE, .num_params = 0, .num_locals = 0, .insns = &insns_vector, .ic_count = 0 },
    .{ .id = IQ_SUM_TRIPLE, .num_params = 1, .num_locals = 1, .insns = &insns_sum_triple, .ic_count = 0 },
    .{ .id = IQ_CUSTOM_YIELD, .num_params = 1, .num_locals = 1, .insns = &insns_custom_yield, .ic_count = 0 },
    .{ .id = IQ_BLK_CUSTOM, .num_params = 1, .num_locals = 1, .insns = &insns_blk_custom, .ic_count = 0 },
};

pub fn setupClasses(vm: *YarvVM) !void {
    try vm.defineMethod(.c_array, .sym_map, .native, 0);
    try vm.defineMethod(.c_array, .sym_select, .native, 1);
    try vm.defineMethod(.c_array, .sym_reduce, .native, 2);
    try vm.defineMethod(.c_range, .sym_each, .native, 3);

    try vm.defineMethod(.c_counter, .sym_score, .iseq, IQ_COUNTER_SCORE_V1);
    try vm.defineMethod(.c_account, .sym_score, .iseq, IQ_ACCOUNT_SCORE);
    try vm.defineMethod(.c_vector2, .sym_score, .iseq, IQ_VECTOR_SCORE);

    try vm.defineMethod(.c_object, .sym_sum_triple, .iseq, IQ_SUM_TRIPLE);
    try vm.defineMethod(.c_object, .sym_combine, .iseq, IQ_CUSTOM_YIELD);
}

pub fn buildPolyReceivers(vm: *YarvVM, seed: i64) !Value {
    var items: [36]Value = undefined;
    for (0..36) |i| {
        const ii: i64 = @intCast(i);
        // First 12 are Counters (monomorphic streak), then mixed Counter/Account/Vector2
        const cid: ClassId = if (i < 12) .c_counter else switch (i % 3) {
            0 => .c_counter,
            1 => .c_account,
            else => .c_vector2,
        };
        const o = try vm.allocObject(cid);
        const obj_ptr = &vm.objects.items[o.asU32()];
        obj_ptr.ivars[0] = Value.fixnum((ii + 3) * (seed + 5));
        obj_ptr.ivars[1] = Value.fixnum((ii * 7) + 11);
        items[i] = o;
    }
    return vm.allocArray(&items);
}
