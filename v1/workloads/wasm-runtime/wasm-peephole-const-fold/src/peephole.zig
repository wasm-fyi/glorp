const std = @import("std");
const ir = @import("ir.zig");
const Instr = ir.Instr;

pub const OptStats = struct {
    passes: u32 = 0,
    folds: u32 = 0,
    algebraic: u32 = 0,
    local_elims: u32 = 0,
    eqz_elims: u32 = 0,
    nops_removed: u32 = 0,
    orig_len: u32 = 0,
    opt_len: u32 = 0,
};

const AbsSlot = union(enum) {
    unknown,
    c32: i32,
    c64: i64,
};

fn isPowerOfTwoPositive(v: i32) ?u5 {
    if (v <= 1) return null;
    const u: u32 = @bitCast(v);
    if ((u & (u - 1)) != 0) return null;
    return @intCast(@ctz(u));
}

fn evalConstUnop(op: Instr, a: AbsSlot) ?Instr {
    return switch (op) {
        .i32_eqz => switch (a) {
            .c32 => |v| .{ .i32_const = if (v == 0) 1 else 0 },
            else => null,
        },
        .i64_eqz => switch (a) {
            .c64 => |v| .{ .i32_const = if (v == 0) 1 else 0 },
            else => null,
        },
        .i32_clz => switch (a) {
            .c32 => |v| .{ .i32_const = @intCast(@clz(@as(u32, @bitCast(v)))) },
            else => null,
        },
        .i32_ctz => switch (a) {
            .c32 => |v| .{ .i32_const = @intCast(@ctz(@as(u32, @bitCast(v)))) },
            else => null,
        },
        .i32_popcnt => switch (a) {
            .c32 => |v| .{ .i32_const = @intCast(@popCount(@as(u32, @bitCast(v)))) },
            else => null,
        },
        .i64_extend_i32_s => switch (a) {
            .c32 => |v| .{ .i64_const = @as(i64, v) },
            else => null,
        },
        .i64_extend_i32_u => switch (a) {
            .c32 => |v| .{ .i64_const = @as(i64, @as(u32, @bitCast(v))) },
            else => null,
        },
        .i32_wrap_i64 => switch (a) {
            .c64 => |v| .{ .i32_const = @truncate(v) },
            else => null,
        },
        else => null,
    };
}

fn evalConstBinop(op: Instr, sa: AbsSlot, sb: AbsSlot) ?Instr {
    switch (sa) {
        .c32 => |a| switch (sb) {
            .c32 => |b| {
                const ua: u32 = @bitCast(a);
                const ub: u32 = @bitCast(b);
                const sh: u5 = @truncate(ub);
                const out: i32 = switch (op) {
                    .i32_add => a +% b,
                    .i32_sub => a -% b,
                    .i32_mul => a *% b,
                    .i32_div_s => blk: {
                        if (b == 0 or (a == std.math.minInt(i32) and b == -1)) return null;
                        break :blk @divTrunc(a, b);
                    },
                    .i32_div_u => blk: {
                        if (ub == 0) return null;
                        break :blk @bitCast(ua / ub);
                    },
                    .i32_rem_s => blk: {
                        if (b == 0) return null;
                        if (a == std.math.minInt(i32) and b == -1) break :blk 0;
                        break :blk @rem(a, b);
                    },
                    .i32_rem_u => blk: {
                        if (ub == 0) return null;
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
                    else => return null,
                };
                return .{ .i32_const = out };
            },
            else => return null,
        },
        .c64 => |a| switch (sb) {
            .c64 => |b| {
                const ua: u64 = @bitCast(a);
                const ub: u64 = @bitCast(b);
                const sh: u6 = @truncate(ub);
                switch (op) {
                    .i64_add => return .{ .i64_const = a +% b },
                    .i64_sub => return .{ .i64_const = a -% b },
                    .i64_mul => return .{ .i64_const = a *% b },
                    .i64_and => return .{ .i64_const = a & b },
                    .i64_or => return .{ .i64_const = a | b },
                    .i64_xor => return .{ .i64_const = a ^ b },
                    .i64_shl => return .{ .i64_const = a << sh },
                    .i64_shr_u => return .{ .i64_const = @bitCast(ua >> sh) },
                    .i64_eq => return .{ .i32_const = if (a == b) 1 else 0 },
                    .i64_ne => return .{ .i32_const = if (a != b) 1 else 0 },
                    .i64_lt_s => return .{ .i32_const = if (a < b) 1 else 0 },
                    .i64_lt_u => return .{ .i32_const = if (ua < ub) 1 else 0 },
                    else => return null,
                }
            },
            else => return null,
        },
        .unknown => return null,
    }
}

fn isBoundary(ins: Instr) bool {
    return switch (ins) {
        .block_start, .loop_start, .if_start, .else_mid, .end_blk, .br, .br_if, .unreachable_op => true,
        else => false,
    };
}

fn isPurePush(ins: Instr) bool {
    return switch (ins) {
        .i32_const, .i64_const, .local_get => true,
        else => false,
    };
}

pub fn optimizePeephole(
    alloc: std.mem.Allocator,
    src: []const Instr,
    out_buf: []Instr,
) !struct { len: usize, stats: OptStats } {
    var work = try alloc.alloc(Instr, src.len);
    @memcpy(work, src);
    var cur_len: usize = src.len;

    var stats = OptStats{ .orig_len = @intCast(src.len) };

    var pass: u32 = 0;
    while (pass < 12) : (pass += 1) {
        var changed = false;
        stats.passes += 1;

        // 1. Abstract-stack constant folding & constant-propagation within basic blocks
        var abs_vals: [256]AbsSlot = undefined;
        var abs_producer: [256]usize = undefined;
        var sp: usize = 0;

        var i: usize = 0;
        while (i < cur_len) : (i += 1) {
            const ins = work[i];
            if (isBoundary(ins)) {
                sp = 0;
                continue;
            }
            switch (ins) {
                .nop => {},
                .i32_const => |v| {
                    if (sp < 256) {
                        abs_vals[sp] = .{ .c32 = v };
                        abs_producer[sp] = i;
                        sp += 1;
                    }
                },
                .i64_const => |v| {
                    if (sp < 256) {
                        abs_vals[sp] = .{ .c64 = v };
                        abs_producer[sp] = i;
                        sp += 1;
                    }
                },
                .local_get => {
                    if (sp < 256) {
                        abs_vals[sp] = .unknown;
                        abs_producer[sp] = i;
                        sp += 1;
                    }
                },
                .local_set => {
                    if (sp > 0) sp -= 1;
                },
                .local_tee => {
                    if (sp > 0) abs_vals[sp - 1] = .unknown;
                },
                .drop => {
                    if (sp > 0) sp -= 1;
                },
                .select => {
                    if (sp >= 3) {
                        const cond = abs_vals[sp - 1];
                        const v2 = abs_vals[sp - 2];
                        const v1 = abs_vals[sp - 3];
                        const p1 = abs_producer[sp - 3];
                        const p2 = abs_producer[sp - 2];
                        const p3 = abs_producer[sp - 1];
                        if (cond == .c32 and isPurePush(work[p1]) and isPurePush(work[p2]) and work[p3] == .i32_const) {
                            const chosen = if (cond.c32 != 0) v1 else v2;
                            switch (chosen) {
                                .c32 => |cv| {
                                    work[p1] = .nop;
                                    work[p2] = .nop;
                                    work[p3] = .nop;
                                    work[i] = .{ .i32_const = cv };
                                    sp -= 2;
                                    abs_vals[sp - 1] = .{ .c32 = cv };
                                    abs_producer[sp - 1] = i;
                                    stats.folds += 1;
                                    changed = true;
                                    continue;
                                },
                                else => {},
                            }
                        }
                        sp -= 2;
                        abs_vals[sp - 1] = .unknown;
                        abs_producer[sp - 1] = i;
                    } else {
                        sp = 0;
                    }
                },
                .i32_eqz, .i64_eqz, .i32_clz, .i32_ctz, .i32_popcnt, .i64_extend_i32_s, .i64_extend_i32_u, .i32_wrap_i64 => {
                    if (sp >= 1) {
                        const p0 = abs_producer[sp - 1];
                        if (evalConstUnop(ins, abs_vals[sp - 1])) |folded| {
                            if (work[p0] == .i32_const or work[p0] == .i64_const) {
                                work[p0] = .nop;
                                work[i] = folded;
                                abs_vals[sp - 1] = switch (folded) {
                                    .i32_const => |v| .{ .c32 = v },
                                    .i64_const => |v| .{ .c64 = v },
                                    else => .unknown,
                                };
                                abs_producer[sp - 1] = i;
                                stats.folds += 1;
                                changed = true;
                                continue;
                            }
                        }
                        abs_vals[sp - 1] = .unknown;
                        abs_producer[sp - 1] = i;
                    } else {
                        sp = 0;
                    }
                },
                else => {
                    // Binary ops
                    if (sp >= 2) {
                        const p0 = abs_producer[sp - 2];
                        const p1 = abs_producer[sp - 1];
                        if (evalConstBinop(ins, abs_vals[sp - 2], abs_vals[sp - 1])) |folded| {
                            if ((work[p0] == .i32_const or work[p0] == .i64_const) and
                                (work[p1] == .i32_const or work[p1] == .i64_const))
                            {
                                work[p0] = .nop;
                                work[p1] = .nop;
                                work[i] = folded;
                                sp -= 1;
                                abs_vals[sp - 1] = switch (folded) {
                                    .i32_const => |v| .{ .c32 = v },
                                    .i64_const => |v| .{ .c64 = v },
                                    else => .unknown,
                                };
                                abs_producer[sp - 1] = i;
                                stats.folds += 1;
                                changed = true;
                                continue;
                            }
                        }
                        sp -= 1;
                        abs_vals[sp - 1] = .unknown;
                        abs_producer[sp - 1] = i;
                    } else {
                        sp = 0;
                    }
                },
            }
        }

        // 2. Local window algebraic identities, eqz simplifications, and local.set/get elimination
        var j: usize = 0;
        while (j + 1 < cur_len) : (j += 1) {
            const a = work[j];
            const b = work[j + 1];

            // Pure push + drop -> nop, nop
            if (isPurePush(a) and b == .drop) {
                work[j] = .nop;
                work[j + 1] = .nop;
                stats.local_elims += 1;
                changed = true;
                continue;
            }
            // local.set X; local.get X -> local.tee X
            if (a == .local_set and b == .local_get and a.local_set == b.local_get) {
                work[j] = .{ .local_tee = a.local_set };
                work[j + 1] = .nop;
                stats.local_elims += 1;
                changed = true;
                continue;
            }
            // local.get X; local.set X -> nop, nop
            if (a == .local_get and b == .local_set and a.local_get == b.local_set) {
                work[j] = .nop;
                work[j + 1] = .nop;
                stats.local_elims += 1;
                changed = true;
                continue;
            }
            // local.tee X; drop -> local.set X
            if (a == .local_tee and b == .drop) {
                work[j] = .{ .local_set = a.local_tee };
                work[j + 1] = .nop;
                stats.local_elims += 1;
                changed = true;
                continue;
            }
            // Algebraic identities with i32.const
            if (a == .i32_const) {
                const c = a.i32_const;
                const elim_id = (c == 0 and (b == .i32_add or b == .i32_sub or b == .i32_or or b == .i32_xor or
                    b == .i32_shl or b == .i32_shr_s or b == .i32_shr_u or b == .i32_rotl or b == .i32_rotr)) or
                    (c == 1 and (b == .i32_mul or b == .i32_div_s or b == .i32_div_u)) or
                    (c == -1 and b == .i32_and);
                if (elim_id) {
                    work[j] = .nop;
                    work[j + 1] = .nop;
                    stats.algebraic += 1;
                    changed = true;
                    continue;
                }
                if (c == 0 and b == .i32_eq) {
                    work[j] = .i32_eqz;
                    work[j + 1] = .nop;
                    stats.eqz_elims += 1;
                    changed = true;
                    continue;
                }
                if (b == .i32_mul) {
                    if (isPowerOfTwoPositive(c)) |sh| {
                        work[j] = .{ .i32_const = @intCast(sh) };
                        work[j + 1] = .i32_shl;
                        stats.algebraic += 1;
                        changed = true;
                        continue;
                    }
                }
            }
            // Algebraic identities with i64.const
            if (a == .i64_const) {
                const c = a.i64_const;
                const elim_id64 = (c == 0 and (b == .i64_add or b == .i64_sub or b == .i64_or or b == .i64_xor or
                    b == .i64_shl or b == .i64_shr_u)) or
                    (c == 1 and b == .i64_mul);
                if (elim_id64) {
                    work[j] = .nop;
                    work[j + 1] = .nop;
                    stats.algebraic += 1;
                    changed = true;
                    continue;
                }
                if (c == 0 and b == .i64_eq) {
                    work[j] = .i64_eqz;
                    work[j + 1] = .nop;
                    stats.eqz_elims += 1;
                    changed = true;
                    continue;
                }
            }
            // Triple eqz simplification: i32.eqz; i32.eqz; i32.eqz -> i32.eqz
            if (j + 2 < cur_len and a == .i32_eqz and b == .i32_eqz and work[j + 2] == .i32_eqz) {
                work[j + 1] = .nop;
                work[j + 2] = .nop;
                stats.eqz_elims += 1;
                changed = true;
                continue;
            }
            // i32.ne(x, 0); i32.eqz -> i32.eqz(x)
            if (j + 2 < cur_len and a == .i32_const and a.i32_const == 0 and b == .i32_ne and work[j + 2] == .i32_eqz) {
                work[j] = .i32_eqz;
                work[j + 1] = .nop;
                work[j + 2] = .nop;
                stats.eqz_elims += 1;
                changed = true;
                continue;
            }
        }

        // 3. Compact out .nop instructions
        var wpos: usize = 0;
        for (0..cur_len) |k| {
            if (work[k] != .nop) {
                work[wpos] = work[k];
                wpos += 1;
            } else {
                stats.nops_removed += 1;
            }
        }
        cur_len = wpos;

        if (!changed) break;
    }

    @memcpy(out_buf[0..cur_len], work[0..cur_len]);
    stats.opt_len = @intCast(cur_len);
    return .{ .len = cur_len, .stats = stats };
}
