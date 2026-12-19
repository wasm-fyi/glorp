const std = @import("std");

pub const Instr = union(enum) {
    nop,
    unreachable_op,
    drop,
    select,

    i32_const: i32,
    i64_const: i64,

    local_get: u32,
    local_set: u32,
    local_tee: u32,

    i32_eqz,
    i64_eqz,
    i32_clz,
    i32_ctz,
    i32_popcnt,
    i64_extend_i32_s,
    i64_extend_i32_u,
    i32_wrap_i64,

    i32_add,
    i32_sub,
    i32_mul,
    i32_div_s,
    i32_div_u,
    i32_rem_s,
    i32_rem_u,
    i32_and,
    i32_or,
    i32_xor,
    i32_shl,
    i32_shr_s,
    i32_shr_u,
    i32_rotl,
    i32_rotr,

    i32_eq,
    i32_ne,
    i32_lt_s,
    i32_lt_u,
    i32_gt_s,
    i32_gt_u,
    i32_le_s,
    i32_le_u,
    i32_ge_s,
    i32_ge_u,

    i64_add,
    i64_sub,
    i64_mul,
    i64_and,
    i64_or,
    i64_xor,
    i64_shl,
    i64_shr_u,
    i64_eq,
    i64_ne,
    i64_lt_s,
    i64_lt_u,

    block_start,
    loop_start,
    if_start,
    else_mid,
    end_blk,
    br: u32,
    br_if: u32,

    pub fn hashBytes(self: Instr, h_in: u64) u64 {
        var h = (h_in ^ @intFromEnum(self)) *% 1099511628211;
        switch (self) {
            .i32_const => |v| h = (h ^ @as(u64, @as(u32, @bitCast(v)))) *% 1099511628211,
            .i64_const => |v| h = (h ^ @as(u64, @bitCast(v))) *% 1099511628211,
            .local_get, .local_set, .local_tee, .br, .br_if => |idx| {
                h = (h ^ @as(u64, idx)) *% 1099511628211;
            },
            else => {},
        }
        return h;
    }
};

pub const EvalResult = struct {
    value: i64,
    trapped: bool,
    steps: u32,
};

const CtrlEntry = struct {
    kind: enum { func, block, loop, if_blk },
    start_pc: usize,
    else_pc: usize,
    end_pc: usize,
};

const StackSlot = union(enum) {
    v32: i32,
    v64: i64,
};

pub fn evalIr(instrs: []const Instr, init_locals: []const i64) EvalResult {
    var stack: [256]StackSlot = undefined;
    var sp: usize = 0;

    var locals: [32]i64 = @splat(0);
    for (init_locals, 0..) |v, i| {
        if (i < locals.len) locals[i] = v;
    }

    var match_end: [1024]usize = undefined;
    var match_else: [1024]usize = undefined;
    var cstack: [64]usize = undefined;
    var ctop: usize = 0;

    const len = @min(instrs.len, 1024);
    for (0..len) |i| {
        match_end[i] = len;
        match_else[i] = len;
        switch (instrs[i]) {
            .block_start, .loop_start, .if_start => {
                if (ctop < cstack.len) {
                    cstack[ctop] = i;
                    ctop += 1;
                }
            },
            .else_mid => {
                if (ctop > 0) match_else[cstack[ctop - 1]] = i;
            },
            .end_blk => {
                if (ctop > 0) {
                    ctop -= 1;
                    match_end[cstack[ctop]] = i;
                }
            },
            else => {},
        }
    }

    var ctrl: [64]CtrlEntry = undefined;
    var ctrl_top: usize = 1;
    ctrl[0] = .{ .kind = .func, .start_pc = 0, .else_pc = len, .end_pc = len };

    var pc: usize = 0;
    var steps: u32 = 0;

    while (pc < len and steps < 50000) {
        steps += 1;
        switch (instrs[pc]) {
            .nop => pc += 1,
            .unreachable_op => return .{ .value = 0, .trapped = true, .steps = steps },
            .drop => {
                if (sp == 0) return .{ .value = 0, .trapped = true, .steps = steps };
                sp -= 1;
                pc += 1;
            },
            .select => {
                if (sp < 3) return .{ .value = 0, .trapped = true, .steps = steps };
                const cond = stack[sp - 1].v32;
                const v2 = stack[sp - 2];
                const v1 = stack[sp - 3];
                sp -= 2;
                stack[sp - 1] = if (cond != 0) v1 else v2;
                pc += 1;
            },
            .i32_const => |v| {
                stack[sp] = .{ .v32 = v };
                sp += 1;
                pc += 1;
            },
            .i64_const => |v| {
                stack[sp] = .{ .v64 = v };
                sp += 1;
                pc += 1;
            },
            .local_get => |idx| {
                stack[sp] = .{ .v32 = @truncate(locals[idx & 31]) };
                sp += 1;
                pc += 1;
            },
            .local_set => |idx| {
                sp -= 1;
                locals[idx & 31] = switch (stack[sp]) {
                    .v32 => |v| @as(i64, v),
                    .v64 => |v| v,
                };
                pc += 1;
            },
            .local_tee => |idx| {
                locals[idx & 31] = switch (stack[sp - 1]) {
                    .v32 => |v| @as(i64, v),
                    .v64 => |v| v,
                };
                pc += 1;
            },
            .i32_eqz => {
                const a = stack[sp - 1].v32;
                stack[sp - 1] = .{ .v32 = if (a == 0) 1 else 0 };
                pc += 1;
            },
            .i64_eqz => {
                const a = stack[sp - 1].v64;
                stack[sp - 1] = .{ .v32 = if (a == 0) 1 else 0 };
                pc += 1;
            },
            .i32_clz => {
                const a: u32 = @bitCast(stack[sp - 1].v32);
                stack[sp - 1] = .{ .v32 = @intCast(@clz(a)) };
                pc += 1;
            },
            .i32_ctz => {
                const a: u32 = @bitCast(stack[sp - 1].v32);
                stack[sp - 1] = .{ .v32 = @intCast(@ctz(a)) };
                pc += 1;
            },
            .i32_popcnt => {
                const a: u32 = @bitCast(stack[sp - 1].v32);
                stack[sp - 1] = .{ .v32 = @intCast(@popCount(a)) };
                pc += 1;
            },
            .i64_extend_i32_s => {
                const a = stack[sp - 1].v32;
                stack[sp - 1] = .{ .v64 = @as(i64, a) };
                pc += 1;
            },
            .i64_extend_i32_u => {
                const a: u32 = @bitCast(stack[sp - 1].v32);
                stack[sp - 1] = .{ .v64 = @intCast(a) };
                pc += 1;
            },
            .i32_wrap_i64 => {
                const a = stack[sp - 1].v64;
                stack[sp - 1] = .{ .v32 = @truncate(a) };
                pc += 1;
            },
            .i32_add,
            .i32_sub,
            .i32_mul,
            .i32_div_s,
            .i32_div_u,
            .i32_rem_s,
            .i32_rem_u,
            .i32_and,
            .i32_or,
            .i32_xor,
            .i32_shl,
            .i32_shr_s,
            .i32_shr_u,
            .i32_rotl,
            .i32_rotr,
            .i32_eq,
            .i32_ne,
            .i32_lt_s,
            .i32_lt_u,
            .i32_gt_s,
            .i32_gt_u,
            .i32_le_s,
            .i32_le_u,
            .i32_ge_s,
            .i32_ge_u,
            => {
                sp -= 1;
                const b = stack[sp].v32;
                const a = stack[sp - 1].v32;
                const ua: u32 = @bitCast(a);
                const ub: u32 = @bitCast(b);
                const sh: u5 = @truncate(ub);
                const res: i32 = switch (std.meta.activeTag(instrs[pc])) {
                    .i32_add => a +% b,
                    .i32_sub => a -% b,
                    .i32_mul => a *% b,
                    .i32_div_s => blk: {
                        if (b == 0 or (a == std.math.minInt(i32) and b == -1)) {
                            return .{ .value = 0, .trapped = true, .steps = steps };
                        }
                        break :blk @divTrunc(a, b);
                    },
                    .i32_div_u => blk: {
                        if (ub == 0) return .{ .value = 0, .trapped = true, .steps = steps };
                        break :blk @bitCast(ua / ub);
                    },
                    .i32_rem_s => blk: {
                        if (b == 0) return .{ .value = 0, .trapped = true, .steps = steps };
                        if (a == std.math.minInt(i32) and b == -1) break :blk 0;
                        break :blk @rem(a, b);
                    },
                    .i32_rem_u => blk: {
                        if (ub == 0) return .{ .value = 0, .trapped = true, .steps = steps };
                        break :blk @bitCast(ua % ub);
                    },
                    .i32_and => a & b,
                    .i32_or => a | b,
                    .i32_xor => a ^ b,
                    .i32_shl => a << sh,
                    .i32_shr_s => a >> sh,
                    .i32_shr_u => @bitCast(ua >> sh),
                    .i32_rotl => @bitCast(std.math.rotl(u32, ua, sh)),
                    .i32_rotr => @bitCast(std.math.rotr(u32, ua, sh)),
                    .i32_eq => if (a == b) 1 else 0,
                    .i32_ne => if (a != b) 1 else 0,
                    .i32_lt_s => if (a < b) 1 else 0,
                    .i32_lt_u => if (ua < ub) 1 else 0,
                    .i32_gt_s => if (a > b) 1 else 0,
                    .i32_gt_u => if (ua > ub) 1 else 0,
                    .i32_le_s => if (a <= b) 1 else 0,
                    .i32_le_u => if (ua <= ub) 1 else 0,
                    .i32_ge_s => if (a >= b) 1 else 0,
                    .i32_ge_u => if (ua >= ub) 1 else 0,
                    else => 0,
                };
                stack[sp - 1] = .{ .v32 = res };
                pc += 1;
            },
            .i64_add,
            .i64_sub,
            .i64_mul,
            .i64_and,
            .i64_or,
            .i64_xor,
            .i64_shl,
            .i64_shr_u,
            => {
                sp -= 1;
                const b = stack[sp].v64;
                const a = stack[sp - 1].v64;
                const ua: u64 = @bitCast(a);
                const ub: u64 = @bitCast(b);
                const sh: u6 = @truncate(ub);
                const res: i64 = switch (std.meta.activeTag(instrs[pc])) {
                    .i64_add => a +% b,
                    .i64_sub => a -% b,
                    .i64_mul => a *% b,
                    .i64_and => a & b,
                    .i64_or => a | b,
                    .i64_xor => a ^ b,
                    .i64_shl => a << sh,
                    .i64_shr_u => @bitCast(ua >> sh),
                    else => 0,
                };
                stack[sp - 1] = .{ .v64 = res };
                pc += 1;
            },
            .i64_eq, .i64_ne, .i64_lt_s, .i64_lt_u => {
                sp -= 1;
                const b = stack[sp].v64;
                const a = stack[sp - 1].v64;
                const ua: u64 = @bitCast(a);
                const ub: u64 = @bitCast(b);
                const res: i32 = switch (std.meta.activeTag(instrs[pc])) {
                    .i64_eq => if (a == b) 1 else 0,
                    .i64_ne => if (a != b) 1 else 0,
                    .i64_lt_s => if (a < b) 1 else 0,
                    .i64_lt_u => if (ua < ub) 1 else 0,
                    else => 0,
                };
                stack[sp - 1] = .{ .v32 = res };
                pc += 1;
            },
            .block_start => {
                ctrl[ctrl_top] = .{
                    .kind = .block,
                    .start_pc = pc,
                    .else_pc = len,
                    .end_pc = match_end[pc],
                };
                ctrl_top += 1;
                pc += 1;
            },
            .loop_start => {
                ctrl[ctrl_top] = .{
                    .kind = .loop,
                    .start_pc = pc,
                    .else_pc = len,
                    .end_pc = match_end[pc],
                };
                ctrl_top += 1;
                pc += 1;
            },
            .if_start => {
                sp -= 1;
                const cond = stack[sp].v32;
                if (cond != 0) {
                    ctrl[ctrl_top] = .{
                        .kind = .if_blk,
                        .start_pc = pc,
                        .else_pc = match_else[pc],
                        .end_pc = match_end[pc],
                    };
                    ctrl_top += 1;
                    pc += 1;
                } else if (match_else[pc] < len) {
                    ctrl[ctrl_top] = .{
                        .kind = .if_blk,
                        .start_pc = pc,
                        .else_pc = match_else[pc],
                        .end_pc = match_end[pc],
                    };
                    ctrl_top += 1;
                    pc = match_else[pc] + 1;
                } else {
                    pc = match_end[pc] + 1;
                }
            },
            .else_mid => {
                ctrl_top -= 1;
                pc = ctrl[ctrl_top].end_pc + 1;
            },
            .end_blk => {
                ctrl_top -= 1;
                if (ctrl_top == 0) break;
                pc += 1;
            },
            .br, .br_if => |depth| {
                var take = true;
                if (instrs[pc] == .br_if) {
                    sp -= 1;
                    take = stack[sp].v32 != 0;
                }
                if (!take) {
                    pc += 1;
                } else {
                    const tgt = ctrl_top - 1 - @as(usize, depth);
                    if (ctrl[tgt].kind == .loop) {
                        ctrl_top = tgt + 1;
                        pc = ctrl[tgt].start_pc + 1;
                    } else {
                        const epc = ctrl[tgt].end_pc;
                        ctrl_top = tgt;
                        if (ctrl_top == 0) break;
                        pc = epc + 1;
                    }
                }
            },
        }
    }

    const val: i64 = if (sp > 0) switch (stack[sp - 1]) {
        .v32 => |v| @as(i64, v),
        .v64 => |v| v,
    } else locals[0];

    return .{ .value = val, .trapped = false, .steps = steps };
}
