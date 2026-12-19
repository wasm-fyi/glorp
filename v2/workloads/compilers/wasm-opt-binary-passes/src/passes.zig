const std = @import("std");
const ir = @import("ir.zig");

pub const PassStats = struct {
    folded_scalar: u32 = 0,
    folded_simd: u32 = 0,
    vacuumed_nodes: u32 = 0,
    cse_hits: u32 = 0,
    locals_tees: u32 = 0,
    locals_removed: u32 = 0,
};

const I32x4 = @Vector(4, i32);
const F32x4 = @Vector(4, f32);
const U8x16 = @Vector(16, u8);

inline fn bytesToI32x4(b: [16]u8) I32x4 {
    return @bitCast(b);
}
inline fn i32x4ToBytes(v: I32x4) [16]u8 {
    return @bitCast(v);
}
inline fn bytesToF32x4(b: [16]u8) F32x4 {
    return @bitCast(b);
}
inline fn f32x4ToBytes(v: F32x4) [16]u8 {
    return @bitCast(v);
}
inline fn bytesToU8x16(b: [16]u8) U8x16 {
    return @bitCast(b);
}
inline fn u8x16ToBytes(v: U8x16) [16]u8 {
    return @bitCast(v);
}

inline fn isZeroV128(b: [16]u8) bool {
    const v = bytesToI32x4(b);
    return @reduce(.Or, v) == 0;
}

inline fn isAllOnesV128(b: [16]u8) bool {
    const v = bytesToI32x4(b);
    return @reduce(.And, v) == -1;
}

fn exprEquals(f: *const ir.Function, a: ir.ExprId, b: ir.ExprId) bool {
    if (a == b) return true;
    if (a == ir.INVALID_EXPR or b == ir.INVALID_EXPR) return false;
    const ea = f.arena.items[a];
    const eb = f.arena.items[b];
    if (@intFromEnum(ea) != @intFromEnum(eb)) return false;
    return switch (ea) {
        .const_i32 => |va| va == eb.const_i32,
        .const_i64 => |va| va == eb.const_i64,
        .const_f32 => |va| @as(u32, @bitCast(va)) == @as(u32, @bitCast(eb.const_f32)),
        .const_v128 => |va| std.mem.eql(u8, &va, &eb.const_v128),
        .local_get => |ga| ga.idx == eb.local_get.idx,
        .global_get => |ga| ga.idx == eb.global_get.idx,
        .unary => |ua| ua.op == eb.unary.op and exprEquals(f, ua.val, eb.unary.val),
        .binary => |ba| ba.op == eb.binary.op and exprEquals(f, ba.lhs, eb.binary.lhs) and exprEquals(f, ba.rhs, eb.binary.rhs),
        .simd_unary => |ua| ua.op == eb.simd_unary.op and exprEquals(f, ua.val, eb.simd_unary.val),
        .simd_binary => |ba| ba.op == eb.simd_binary.op and exprEquals(f, ba.lhs, eb.simd_binary.lhs) and exprEquals(f, ba.rhs, eb.simd_binary.rhs),
        .simd_extract_i32 => |xa| xa.lane == eb.simd_extract_i32.lane and exprEquals(f, xa.val, eb.simd_extract_i32.val),
        .simd_shuffle => |sa| std.mem.eql(u8, &sa.lanes, &eb.simd_shuffle.lanes) and exprEquals(f, sa.lhs, eb.simd_shuffle.lhs) and exprEquals(f, sa.rhs, eb.simd_shuffle.rhs),
        else => false,
    };
}

// ============================================================================
// Pass 1: Precompute, Algebraic Simplification & Native SIMD128 Constant Folding
// ============================================================================
pub fn precomputeAndSimdFold(alloc: std.mem.Allocator, f: *ir.Function, stats: *PassStats) !bool {
    if (f.body == ir.INVALID_EXPR) return false;
    var changed = false;
    f.body = try foldExpr(alloc, f, f.body, stats, &changed);
    return changed;
}

fn foldExpr(
    alloc: std.mem.Allocator,
    f: *ir.Function,
    id: ir.ExprId,
    stats: *PassStats,
    changed: *bool,
) anyerror!ir.ExprId {
    if (id == ir.INVALID_EXPR) return id;
    switch (f.arena.items[id]) {
        .block => |*b| {
            var i: usize = 0;
            while (i < b.items.items.len) : (i += 1) {
                const c = f.arena.items[id].block.items.items[i];
                const nc = try foldExpr(alloc, f, c, stats, changed);
                f.arena.items[id].block.items.items[i] = nc;
            }
            return id;
        },
        .loop => |*l| {
            var i: usize = 0;
            while (i < l.items.items.len) : (i += 1) {
                const c = f.arena.items[id].loop.items.items[i];
                const nc = try foldExpr(alloc, f, c, stats, changed);
                f.arena.items[id].loop.items.items[i] = nc;
            }
            return id;
        },
        .if_op => |inf| {
            const cond = try foldExpr(alloc, f, inf.cond, stats, changed);
            const tb = try foldExpr(alloc, f, inf.then_body, stats, changed);
            const eb = try foldExpr(alloc, f, inf.else_body, stats, changed);
            f.arena.items[id].if_op.cond = cond;
            f.arena.items[id].if_op.then_body = tb;
            f.arena.items[id].if_op.else_body = eb;
            if (f.arena.items[cond] == .const_i32) {
                const cval = f.arena.items[cond].const_i32;
                stats.folded_scalar += 1;
                changed.* = true;
                if (cval != 0) {
                    return tb;
                } else if (eb != ir.INVALID_EXPR) {
                    return eb;
                } else {
                    return try f.addExpr(alloc, .nop);
                }
            }
            return id;
        },
        .br_if => |b| {
            const cond = try foldExpr(alloc, f, b.cond, stats, changed);
            f.arena.items[id].br_if.cond = cond;
            if (f.arena.items[cond] == .const_i32) {
                stats.folded_scalar += 1;
                changed.* = true;
                if (f.arena.items[cond].const_i32 != 0) {
                    return try f.addExpr(alloc, .{ .br = b.depth });
                } else {
                    return try f.addExpr(alloc, .nop);
                }
            }
            return id;
        },
        .return_op => |v| {
            if (v != ir.INVALID_EXPR) {
                f.arena.items[id].return_op = try foldExpr(alloc, f, v, stats, changed);
            }
            return id;
        },
        .call => |*c| {
            var i: usize = 0;
            while (i < c.args.items.len) : (i += 1) {
                const a = f.arena.items[id].call.args.items[i];
                f.arena.items[id].call.args.items[i] = try foldExpr(alloc, f, a, stats, changed);
            }
            return id;
        },
        .drop => |v| {
            f.arena.items[id].drop = try foldExpr(alloc, f, v, stats, changed);
            return id;
        },
        .select => |s| {
            const cond = try foldExpr(alloc, f, s.cond, stats, changed);
            const t = try foldExpr(alloc, f, s.if_true, stats, changed);
            const fl = try foldExpr(alloc, f, s.if_false, stats, changed);
            f.arena.items[id].select = .{ .cond = cond, .if_true = t, .if_false = fl };
            if (f.arena.items[cond] == .const_i32) {
                const keep = if (f.arena.items[cond].const_i32 != 0) t else fl;
                const disc = if (f.arena.items[cond].const_i32 != 0) fl else t;
                if (f.isPure(disc)) {
                    stats.folded_scalar += 1;
                    changed.* = true;
                    return keep;
                }
            }
            if (exprEquals(f, t, fl) and f.isPure(cond) and f.isPure(fl)) {
                stats.folded_scalar += 1;
                changed.* = true;
                return t;
            }
            return id;
        },
        .local_set => |s| {
            f.arena.items[id].local_set.val = try foldExpr(alloc, f, s.val, stats, changed);
            return id;
        },
        .local_tee => |t| {
            f.arena.items[id].local_tee.val = try foldExpr(alloc, f, t.val, stats, changed);
            return id;
        },
        .global_set => |s| {
            f.arena.items[id].global_set.val = try foldExpr(alloc, f, s.val, stats, changed);
            return id;
        },
        .load => |l| {
            f.arena.items[id].load.addr = try foldExpr(alloc, f, l.addr, stats, changed);
            return id;
        },
        .store => |s| {
            f.arena.items[id].store.addr = try foldExpr(alloc, f, s.addr, stats, changed);
            f.arena.items[id].store.val = try foldExpr(alloc, f, s.val, stats, changed);
            return id;
        },
        .memory_copy => |m| {
            f.arena.items[id].memory_copy.dst = try foldExpr(alloc, f, m.dst, stats, changed);
            f.arena.items[id].memory_copy.src = try foldExpr(alloc, f, m.src, stats, changed);
            f.arena.items[id].memory_copy.len = try foldExpr(alloc, f, m.len, stats, changed);
            return id;
        },
        .memory_fill => |m| {
            f.arena.items[id].memory_fill.dst = try foldExpr(alloc, f, m.dst, stats, changed);
            f.arena.items[id].memory_fill.val = try foldExpr(alloc, f, m.val, stats, changed);
            f.arena.items[id].memory_fill.len = try foldExpr(alloc, f, m.len, stats, changed);
            return id;
        },
        .unary => |u| {
            const v = try foldExpr(alloc, f, u.val, stats, changed);
            f.arena.items[id].unary.val = v;
            if (f.arena.items[v] == .const_i32) {
                const c = f.arena.items[v].const_i32;
                const uc: u32 = @bitCast(c);
                const folded: ?i32 = switch (u.op) {
                    .i32_eqz => if (c == 0) 1 else 0,
                    .i32_clz => @intCast(@clz(uc)),
                    .i32_ctz => @intCast(@ctz(uc)),
                    .i32_popcnt => @intCast(@popCount(uc)),
                    .i32_extend8_s => @as(i32, @as(i8, @truncate(c))),
                    .i32_extend16_s => @as(i32, @as(i16, @truncate(c))),
                    else => null,
                };
                if (folded) |res| {
                    stats.folded_scalar += 1;
                    changed.* = true;
                    return try f.addExpr(alloc, .{ .const_i32 = res });
                }
            } else if (f.arena.items[v] == .const_f32) {
                const cf = f.arena.items[v].const_f32;
                const folded_f: ?f32 = switch (u.op) {
                    .f32_abs => @abs(cf),
                    .f32_neg => -cf,
                    else => null,
                };
                if (folded_f) |res| {
                    stats.folded_scalar += 1;
                    changed.* = true;
                    return try f.addExpr(alloc, .{ .const_f32 = res });
                }
            }
            return id;
        },
        .binary => |b| {
            const lhs = try foldExpr(alloc, f, b.lhs, stats, changed);
            const rhs = try foldExpr(alloc, f, b.rhs, stats, changed);
            f.arena.items[id].binary.lhs = lhs;
            f.arena.items[id].binary.rhs = rhs;

            // Constant folding i32
            if (f.arena.items[lhs] == .const_i32 and f.arena.items[rhs] == .const_i32) {
                const a = f.arena.items[lhs].const_i32;
                const c = f.arena.items[rhs].const_i32;
                const ua: u32 = @bitCast(a);
                const uc: u32 = @bitCast(c);
                const res: ?i32 = switch (b.op) {
                    .i32_eq => if (a == c) 1 else 0,
                    .i32_ne => if (a != c) 1 else 0,
                    .i32_lt_s => if (a < c) 1 else 0,
                    .i32_gt_s => if (a > c) 1 else 0,
                    .i32_add => a +% c,
                    .i32_sub => a -% c,
                    .i32_mul => a *% c,
                    .i32_div_u => if (uc != 0) @bitCast(ua / uc) else null,
                    .i32_and => a & c,
                    .i32_or => a | c,
                    .i32_xor => a ^ c,
                    .i32_shl => @bitCast(ua << @as(u5, @truncate(uc))),
                    .i32_shr_u => @bitCast(ua >> @as(u5, @truncate(uc))),
                    else => null,
                };
                if (res) |rv| {
                    stats.folded_scalar += 1;
                    changed.* = true;
                    return try f.addExpr(alloc, .{ .const_i32 = rv });
                }
            }

            // Constant folding f32
            if (f.arena.items[lhs] == .const_f32 and f.arena.items[rhs] == .const_f32) {
                const a = f.arena.items[lhs].const_f32;
                const c = f.arena.items[rhs].const_f32;
                const res_f: ?f32 = switch (b.op) {
                    .f32_add => a + c,
                    .f32_sub => a - c,
                    .f32_mul => a * c,
                    else => null,
                };
                if (res_f) |rv| {
                    stats.folded_scalar += 1;
                    changed.* = true;
                    return try f.addExpr(alloc, .{ .const_f32 = rv });
                }
            }

            // Algebraic identities
            if (f.arena.items[rhs] == .const_i32) {
                const rc = f.arena.items[rhs].const_i32;
                switch (b.op) {
                    .i32_add, .i32_sub, .i32_or, .i32_xor, .i32_shl, .i32_shr_u => {
                        if (rc == 0) {
                            stats.folded_scalar += 1;
                            changed.* = true;
                            return lhs;
                        }
                    },
                    .i32_mul => {
                        if (rc == 1) {
                            stats.folded_scalar += 1;
                            changed.* = true;
                            return lhs;
                        }
                        if (rc == 0 and f.isPure(lhs)) {
                            stats.folded_scalar += 1;
                            changed.* = true;
                            return try f.addExpr(alloc, .{ .const_i32 = 0 });
                        }
                    },
                    .i32_and => {
                        if (rc == -1) {
                            stats.folded_scalar += 1;
                            changed.* = true;
                            return lhs;
                        }
                        if (rc == 0 and f.isPure(lhs)) {
                            stats.folded_scalar += 1;
                            changed.* = true;
                            return try f.addExpr(alloc, .{ .const_i32 = 0 });
                        }
                    },
                    else => {},
                }
            }
            if (f.arena.items[lhs] == .const_i32) {
                const lc = f.arena.items[lhs].const_i32;
                if ((b.op == .i32_add or b.op == .i32_or or b.op == .i32_xor) and lc == 0) {
                    stats.folded_scalar += 1;
                    changed.* = true;
                    return rhs;
                }
                if (b.op == .i32_mul and lc == 1) {
                    stats.folded_scalar += 1;
                    changed.* = true;
                    return rhs;
                }
            }
            if ((b.op == .i32_xor or b.op == .i32_sub) and exprEquals(f, lhs, rhs) and f.isPure(lhs)) {
                stats.folded_scalar += 1;
                changed.* = true;
                return try f.addExpr(alloc, .{ .const_i32 = 0 });
            }
            return id;
        },
        .simd_unary => |u| {
            const v = try foldExpr(alloc, f, u.val, stats, changed);
            f.arena.items[id].simd_unary.val = v;
            switch (u.op) {
                .i32x4_splat => {
                    if (f.arena.items[v] == .const_i32) {
                        const vec: I32x4 = @splat(f.arena.items[v].const_i32);
                        stats.folded_simd += 1;
                        changed.* = true;
                        return try f.addExpr(alloc, .{ .const_v128 = i32x4ToBytes(vec) });
                    }
                },
                .f32x4_splat => {
                    if (f.arena.items[v] == .const_f32) {
                        const vec: F32x4 = @splat(f.arena.items[v].const_f32);
                        stats.folded_simd += 1;
                        changed.* = true;
                        return try f.addExpr(alloc, .{ .const_v128 = f32x4ToBytes(vec) });
                    }
                },
                .v128_not => {
                    if (f.arena.items[v] == .const_v128) {
                        const vec = ~bytesToI32x4(f.arena.items[v].const_v128);
                        stats.folded_simd += 1;
                        changed.* = true;
                        return try f.addExpr(alloc, .{ .const_v128 = i32x4ToBytes(vec) });
                    }
                    // Double v128.not elimination
                    if (f.arena.items[v] == .simd_unary and f.arena.items[v].simd_unary.op == .v128_not) {
                        stats.folded_simd += 1;
                        changed.* = true;
                        return f.arena.items[v].simd_unary.val;
                    }
                },
            }
            return id;
        },
        .simd_binary => |b| {
            const lhs = try foldExpr(alloc, f, b.lhs, stats, changed);
            const rhs = try foldExpr(alloc, f, b.rhs, stats, changed);
            f.arena.items[id].simd_binary.lhs = lhs;
            f.arena.items[id].simd_binary.rhs = rhs;

            // Native SIMD128 constant folding using @Vector(4, i32) / @Vector(4, f32) / @Vector(16, u8)
            if (f.arena.items[lhs] == .const_v128 and f.arena.items[rhs] == .const_v128) {
                const lb = f.arena.items[lhs].const_v128;
                const rb = f.arena.items[rhs].const_v128;
                const out: [16]u8 = switch (b.op) {
                    .v128_and => i32x4ToBytes(bytesToI32x4(lb) & bytesToI32x4(rb)),
                    .v128_or => i32x4ToBytes(bytesToI32x4(lb) | bytesToI32x4(rb)),
                    .v128_xor => i32x4ToBytes(bytesToI32x4(lb) ^ bytesToI32x4(rb)),
                    .i32x4_add => i32x4ToBytes(bytesToI32x4(lb) +% bytesToI32x4(rb)),
                    .i32x4_sub => i32x4ToBytes(bytesToI32x4(lb) -% bytesToI32x4(rb)),
                    .i32x4_mul => i32x4ToBytes(bytesToI32x4(lb) *% bytesToI32x4(rb)),
                    .f32x4_add => f32x4ToBytes(bytesToF32x4(lb) + bytesToF32x4(rb)),
                    .f32x4_sub => f32x4ToBytes(bytesToF32x4(lb) - bytesToF32x4(rb)),
                    .f32x4_mul => f32x4ToBytes(bytesToF32x4(lb) * bytesToF32x4(rb)),
                    .i8x16_swizzle => blk: {
                        var res: U8x16 = @splat(0);
                        inline for (0..16) |k| {
                            const sel = rb[k];
                            res[k] = if (sel < 16) lb[sel] else 0;
                        }
                        break :blk u8x16ToBytes(res);
                    },
                };
                stats.folded_simd += 1;
                changed.* = true;
                return try f.addExpr(alloc, .{ .const_v128 = out });
            }

            // SIMD128 algebraic identities
            if (f.arena.items[rhs] == .const_v128) {
                const rb = f.arena.items[rhs].const_v128;
                if (isZeroV128(rb)) {
                    switch (b.op) {
                        .i32x4_add, .i32x4_sub, .v128_or, .v128_xor => {
                            stats.folded_simd += 1;
                            changed.* = true;
                            return lhs;
                        },
                        .v128_and, .i32x4_mul => {
                            if (f.isPure(lhs)) {
                                stats.folded_simd += 1;
                                changed.* = true;
                                return try f.addExpr(alloc, .{ .const_v128 = @splat(0) });
                            }
                        },
                        else => {},
                    }
                } else if (isAllOnesV128(rb) and b.op == .v128_and) {
                    stats.folded_simd += 1;
                    changed.* = true;
                    return lhs;
                }
            }
            if ((b.op == .v128_xor or b.op == .i32x4_sub) and exprEquals(f, lhs, rhs) and f.isPure(lhs)) {
                stats.folded_simd += 1;
                changed.* = true;
                return try f.addExpr(alloc, .{ .const_v128 = @splat(0) });
            }
            return id;
        },
        .simd_shuffle => |s| {
            const lhs = try foldExpr(alloc, f, s.lhs, stats, changed);
            const rhs = try foldExpr(alloc, f, s.rhs, stats, changed);
            f.arena.items[id].simd_shuffle.lhs = lhs;
            f.arena.items[id].simd_shuffle.rhs = rhs;
            if (f.arena.items[lhs] == .const_v128 and f.arena.items[rhs] == .const_v128) {
                const lb = f.arena.items[lhs].const_v128;
                const rb = f.arena.items[rhs].const_v128;
                var out: [16]u8 = undefined;
                for (0..16) |k| {
                    const lane = s.lanes[k];
                    out[k] = if (lane < 16) lb[lane] else rb[lane - 16];
                }
                stats.folded_simd += 1;
                changed.* = true;
                return try f.addExpr(alloc, .{ .const_v128 = out });
            }
            return id;
        },
        .simd_extract_i32 => |e| {
            const v = try foldExpr(alloc, f, e.val, stats, changed);
            f.arena.items[id].simd_extract_i32.val = v;
            if (f.arena.items[v] == .const_v128) {
                const vec = bytesToI32x4(f.arena.items[v].const_v128);
                const lane_val: i32 = switch (e.lane & 3) {
                    0 => vec[0],
                    1 => vec[1],
                    2 => vec[2],
                    else => vec[3],
                };
                stats.folded_simd += 1;
                changed.* = true;
                return try f.addExpr(alloc, .{ .const_i32 = lane_val });
            }
            if (f.arena.items[v] == .simd_unary and f.arena.items[v].simd_unary.op == .i32x4_splat) {
                stats.folded_simd += 1;
                changed.* = true;
                return f.arena.items[v].simd_unary.val;
            }
            return id;
        },
        else => return id,
    }
}

// ============================================================================
// Pass 2: Dead-Code Vacuum (Nops, Pure Drops, Unreachable Tails, Zero-Len Bulk)
// ============================================================================
pub fn vacuum(alloc: std.mem.Allocator, f: *ir.Function, stats: *PassStats) !bool {
    if (f.body == ir.INVALID_EXPR) return false;
    var changed = false;
    f.body = try vacuumExpr(alloc, f, f.body, stats, &changed);
    return changed;
}

fn containsBranch(f: *const ir.Function, id: ir.ExprId) bool {
    if (id == ir.INVALID_EXPR) return false;
    return switch (f.arena.items[id]) {
        .br, .br_if => true,
        .block => |b| blk: {
            for (b.items.items) |it| if (containsBranch(f, it)) break :blk true;
            break :blk false;
        },
        .loop => |l| blk: {
            for (l.items.items) |it| if (containsBranch(f, it)) break :blk true;
            break :blk false;
        },
        .if_op => |i| containsBranch(f, i.cond) or containsBranch(f, i.then_body) or containsBranch(f, i.else_body),
        else => false,
    };
}

fn vacuumExpr(
    alloc: std.mem.Allocator,
    f: *ir.Function,
    id: ir.ExprId,
    stats: *PassStats,
    changed: *bool,
) anyerror!ir.ExprId {
    if (id == ir.INVALID_EXPR) return id;
    switch (f.arena.items[id]) {
        .drop => |v| {
            const nv = try vacuumExpr(alloc, f, v, stats, changed);
            f.arena.items[id].drop = nv;
            if (f.isPure(nv)) {
                stats.vacuumed_nodes += 1;
                changed.* = true;
                return try f.addExpr(alloc, .nop);
            }
            return id;
        },
        .memory_copy => |m| {
            if (f.arena.items[m.len] == .const_i32 and f.arena.items[m.len].const_i32 == 0 and
                f.isPure(m.dst) and f.isPure(m.src))
            {
                stats.vacuumed_nodes += 1;
                changed.* = true;
                return try f.addExpr(alloc, .nop);
            }
            return id;
        },
        .memory_fill => |m| {
            if (f.arena.items[m.len] == .const_i32 and f.arena.items[m.len].const_i32 == 0 and
                f.isPure(m.dst) and f.isPure(m.val))
            {
                stats.vacuumed_nodes += 1;
                changed.* = true;
                return try f.addExpr(alloc, .nop);
            }
            return id;
        },
        .block => |b| {
            var new_items: std.ArrayListUnmanaged(ir.ExprId) = .empty;
            const n = b.items.items.len;
            var i: usize = 0;
            while (i < n) : (i += 1) {
                const orig = f.arena.items[id].block.items.items[i];
                const child = try vacuumExpr(alloc, f, orig, stats, changed);
                const is_last = (i + 1 == n);

                if (f.arena.items[child] == .nop and !(is_last and b.block_type != .void_t)) {
                    stats.vacuumed_nodes += 1;
                    changed.* = true;
                    continue;
                }
                // Flatten nested void block if it contains no branches
                if (f.arena.items[child] == .block and f.arena.items[child].block.block_type == .void_t and !containsBranch(f, child)) {
                    for (f.arena.items[child].block.items.items) |sub| {
                        try new_items.append(alloc, sub);
                    }
                    stats.vacuumed_nodes += 1;
                    changed.* = true;
                    continue;
                }
                try new_items.append(alloc, child);
                // Truncate dead code after unconditional transfer
                if (f.arena.items[child] == .unreachable_op or f.arena.items[child] == .br or f.arena.items[child] == .return_op) {
                    if (!is_last) {
                        stats.vacuumed_nodes += @intCast(n - 1 - i);
                        changed.* = true;
                    }
                    break;
                }
            }
            f.arena.items[id].block.items = new_items;
            return id;
        },
        .loop => |l| {
            var new_items: std.ArrayListUnmanaged(ir.ExprId) = .empty;
            const n = l.items.items.len;
            var i: usize = 0;
            while (i < n) : (i += 1) {
                const orig = f.arena.items[id].loop.items.items[i];
                const child = try vacuumExpr(alloc, f, orig, stats, changed);
                if (f.arena.items[child] == .nop) {
                    stats.vacuumed_nodes += 1;
                    changed.* = true;
                    continue;
                }
                try new_items.append(alloc, child);
                if (f.arena.items[child] == .unreachable_op or f.arena.items[child] == .br or f.arena.items[child] == .return_op) {
                    if (i + 1 < n) {
                        stats.vacuumed_nodes += @intCast(n - 1 - i);
                        changed.* = true;
                    }
                    break;
                }
            }
            f.arena.items[id].loop.items = new_items;
            return id;
        },
        .if_op => |inf| {
            f.arena.items[id].if_op.then_body = try vacuumExpr(alloc, f, inf.then_body, stats, changed);
            if (inf.else_body != ir.INVALID_EXPR) {
                f.arena.items[id].if_op.else_body = try vacuumExpr(alloc, f, inf.else_body, stats, changed);
            }
            return id;
        },
        else => return id,
    }
}

// ============================================================================
// Pass 3: Simplify Locals (local.tee fusion, dead local elimination, compaction)
// ============================================================================
fn countLocalUsage(f: *const ir.Function, id: ir.ExprId, gets: []u32, sets: []u32) void {
    if (id == ir.INVALID_EXPR) return;
    switch (f.arena.items[id]) {
        .local_get => |g| {
            if (g.idx < gets.len) gets[g.idx] += 1;
        },
        .local_set => |s| {
            if (s.idx < sets.len) sets[s.idx] += 1;
            countLocalUsage(f, s.val, gets, sets);
        },
        .local_tee => |t| {
            if (t.idx < sets.len) sets[t.idx] += 1;
            countLocalUsage(f, t.val, gets, sets);
        },
        .block => |b| for (b.items.items) |it| countLocalUsage(f, it, gets, sets),
        .loop => |l| for (l.items.items) |it| countLocalUsage(f, it, gets, sets),
        .if_op => |i| {
            countLocalUsage(f, i.cond, gets, sets);
            countLocalUsage(f, i.then_body, gets, sets);
            countLocalUsage(f, i.else_body, gets, sets);
        },
        .br_if => |b| countLocalUsage(f, b.cond, gets, sets),
        .return_op => |v| countLocalUsage(f, v, gets, sets),
        .call => |c| for (c.args.items) |a| countLocalUsage(f, a, gets, sets),
        .drop => |v| countLocalUsage(f, v, gets, sets),
        .select => |s| {
            countLocalUsage(f, s.cond, gets, sets);
            countLocalUsage(f, s.if_true, gets, sets);
            countLocalUsage(f, s.if_false, gets, sets);
        },
        .global_set => |s| countLocalUsage(f, s.val, gets, sets),
        .load => |l| countLocalUsage(f, l.addr, gets, sets),
        .store => |s| {
            countLocalUsage(f, s.addr, gets, sets);
            countLocalUsage(f, s.val, gets, sets);
        },
        .memory_copy => |m| {
            countLocalUsage(f, m.dst, gets, sets);
            countLocalUsage(f, m.src, gets, sets);
            countLocalUsage(f, m.len, gets, sets);
        },
        .memory_fill => |m| {
            countLocalUsage(f, m.dst, gets, sets);
            countLocalUsage(f, m.val, gets, sets);
            countLocalUsage(f, m.len, gets, sets);
        },
        .unary => |u| countLocalUsage(f, u.val, gets, sets),
        .binary => |b| {
            countLocalUsage(f, b.lhs, gets, sets);
            countLocalUsage(f, b.rhs, gets, sets);
        },
        .simd_unary => |u| countLocalUsage(f, u.val, gets, sets),
        .simd_binary => |b| {
            countLocalUsage(f, b.lhs, gets, sets);
            countLocalUsage(f, b.rhs, gets, sets);
        },
        .simd_shuffle => |s| {
            countLocalUsage(f, s.lhs, gets, sets);
            countLocalUsage(f, s.rhs, gets, sets);
        },
        .simd_extract_i32 => |e| countLocalUsage(f, e.val, gets, sets),
        else => {},
    }
}

/// Attempts to replace the leftmost evaluated `local.get $target` inside `id` with `replacement`
/// (only walking pure left-edge children so evaluation order and side effects are strictly preserved).
fn substituteLeftmostGet(f: *ir.Function, id: ir.ExprId, target: u32, replacement: ir.ExprId) bool {
    if (id == ir.INVALID_EXPR) return false;
    switch (f.arena.items[id]) {
        .local_get => |g| return g.idx == target,
        .unary => |*u| {
            if (f.arena.items[u.val] == .local_get and f.arena.items[u.val].local_get.idx == target) {
                u.val = replacement;
                return true;
            }
            return substituteLeftmostGet(f, u.val, target, replacement);
        },
        .binary => |*b| {
            if (f.arena.items[b.lhs] == .local_get and f.arena.items[b.lhs].local_get.idx == target) {
                b.lhs = replacement;
                return true;
            }
            return substituteLeftmostGet(f, b.lhs, target, replacement);
        },
        .simd_unary => |*u| {
            if (f.arena.items[u.val] == .local_get and f.arena.items[u.val].local_get.idx == target) {
                u.val = replacement;
                return true;
            }
            return substituteLeftmostGet(f, u.val, target, replacement);
        },
        .simd_binary => |*b| {
            if (f.arena.items[b.lhs] == .local_get and f.arena.items[b.lhs].local_get.idx == target) {
                b.lhs = replacement;
                return true;
            }
            return substituteLeftmostGet(f, b.lhs, target, replacement);
        },
        .simd_extract_i32 => |*e| {
            if (f.arena.items[e.val] == .local_get and f.arena.items[e.val].local_get.idx == target) {
                e.val = replacement;
                return true;
            }
            return substituteLeftmostGet(f, e.val, target, replacement);
        },
        .local_set => |*s| {
            if (f.arena.items[s.val] == .local_get and f.arena.items[s.val].local_get.idx == target) {
                s.val = replacement;
                return true;
            }
            return substituteLeftmostGet(f, s.val, target, replacement);
        },
        .store => |*s| {
            if (f.arena.items[s.addr] == .local_get and f.arena.items[s.addr].local_get.idx == target) {
                s.addr = replacement;
                return true;
            }
            return substituteLeftmostGet(f, s.addr, target, replacement);
        },
        .return_op => |*v| {
            if (v.* != ir.INVALID_EXPR and f.arena.items[v.*] == .local_get and f.arena.items[v.*].local_get.idx == target) {
                v.* = replacement;
                return true;
            }
            return substituteLeftmostGet(f, v.*, target, replacement);
        },
        else => return false,
    }
}

fn fuseLocalTees(
    alloc: std.mem.Allocator,
    mod: *const ir.Module,
    f: *ir.Function,
    id: ir.ExprId,
    gets: []const u32,
    stats: *PassStats,
    changed: *bool,
) anyerror!void {
    if (id == ir.INVALID_EXPR) return;
    switch (f.arena.items[id]) {
        .block => |b| {
            var i: usize = 0;
            while (i < b.items.items.len) : (i += 1) {
                const cur = f.arena.items[id].block.items.items[i];
                try fuseLocalTees(alloc, mod, f, cur, gets, stats, changed);
                if (i + 1 < b.items.items.len and f.arena.items[cur] == .local_set) {
                    const ls = f.arena.items[cur].local_set;
                    const next = f.arena.items[id].block.items.items[i + 1];
                    const ltype = f.localType(mod, ls.idx);
                    // If next is directly `local.get $x`, replace pair with tee (or raw val if single read!)
                    if (f.arena.items[next] == .local_get and f.arena.items[next].local_get.idx == ls.idx) {
                        const repl = if (ls.idx < gets.len and gets[ls.idx] == 1)
                            ls.val
                        else
                            try f.addExpr(alloc, .{ .local_tee = .{ .idx = ls.idx, .val = ls.val, .ty = ltype } });
                        f.arena.items[id].block.items.items[i] = try f.addExpr(alloc, .nop);
                        f.arena.items[id].block.items.items[i + 1] = repl;
                        stats.locals_tees += 1;
                        changed.* = true;
                    } else if (ls.idx < gets.len and gets[ls.idx] >= 1) {
                        const repl = if (gets[ls.idx] == 1)
                            ls.val
                        else
                            try f.addExpr(alloc, .{ .local_tee = .{ .idx = ls.idx, .val = ls.val, .ty = ltype } });
                        if (substituteLeftmostGet(f, next, ls.idx, repl)) {
                            f.arena.items[id].block.items.items[i] = try f.addExpr(alloc, .nop);
                            stats.locals_tees += 1;
                            changed.* = true;
                        }
                    }
                }
            }
        },
        .loop => |l| {
            for (l.items.items) |it| try fuseLocalTees(alloc, mod, f, it, gets, stats, changed);
        },
        .if_op => |inf| {
            try fuseLocalTees(alloc, mod, f, inf.then_body, gets, stats, changed);
            try fuseLocalTees(alloc, mod, f, inf.else_body, gets, stats, changed);
        },
        else => {},
    }
}

fn dropDeadLocalSets(
    alloc: std.mem.Allocator,
    f: *ir.Function,
    id: ir.ExprId,
    gets: []const u32,
    stats: *PassStats,
    changed: *bool,
) anyerror!ir.ExprId {
    if (id == ir.INVALID_EXPR) return id;
    switch (f.arena.items[id]) {
        .local_set => |s| {
            const nv = try dropDeadLocalSets(alloc, f, s.val, gets, stats, changed);
            f.arena.items[id].local_set.val = nv;
            if (s.idx < gets.len and gets[s.idx] == 0) {
                stats.locals_removed += 1;
                changed.* = true;
                return try f.addExpr(alloc, .{ .drop = nv });
            }
            return id;
        },
        .local_tee => |t| {
            const nv = try dropDeadLocalSets(alloc, f, t.val, gets, stats, changed);
            f.arena.items[id].local_tee.val = nv;
            if (t.idx < gets.len and gets[t.idx] == 0) {
                stats.locals_removed += 1;
                changed.* = true;
                return nv;
            }
            return id;
        },
        .block => |b| {
            var i: usize = 0;
            while (i < b.items.items.len) : (i += 1) {
                const c = f.arena.items[id].block.items.items[i];
                f.arena.items[id].block.items.items[i] = try dropDeadLocalSets(alloc, f, c, gets, stats, changed);
            }
            return id;
        },
        .loop => |l| {
            var i: usize = 0;
            while (i < l.items.items.len) : (i += 1) {
                const c = f.arena.items[id].loop.items.items[i];
                f.arena.items[id].loop.items.items[i] = try dropDeadLocalSets(alloc, f, c, gets, stats, changed);
            }
            return id;
        },
        .if_op => |inf| {
            f.arena.items[id].if_op.cond = try dropDeadLocalSets(alloc, f, inf.cond, gets, stats, changed);
            f.arena.items[id].if_op.then_body = try dropDeadLocalSets(alloc, f, inf.then_body, gets, stats, changed);
            f.arena.items[id].if_op.else_body = try dropDeadLocalSets(alloc, f, inf.else_body, gets, stats, changed);
            return id;
        },
        .drop => |v| {
            f.arena.items[id].drop = try dropDeadLocalSets(alloc, f, v, gets, stats, changed);
            return id;
        },
        .unary => |u| {
            f.arena.items[id].unary.val = try dropDeadLocalSets(alloc, f, u.val, gets, stats, changed);
            return id;
        },
        .binary => |b| {
            f.arena.items[id].binary.lhs = try dropDeadLocalSets(alloc, f, b.lhs, gets, stats, changed);
            f.arena.items[id].binary.rhs = try dropDeadLocalSets(alloc, f, b.rhs, gets, stats, changed);
            return id;
        },
        .simd_unary => |u| {
            f.arena.items[id].simd_unary.val = try dropDeadLocalSets(alloc, f, u.val, gets, stats, changed);
            return id;
        },
        .simd_binary => |b| {
            f.arena.items[id].simd_binary.lhs = try dropDeadLocalSets(alloc, f, b.lhs, gets, stats, changed);
            f.arena.items[id].simd_binary.rhs = try dropDeadLocalSets(alloc, f, b.rhs, gets, stats, changed);
            return id;
        },
        .simd_extract_i32 => |e| {
            f.arena.items[id].simd_extract_i32.val = try dropDeadLocalSets(alloc, f, e.val, gets, stats, changed);
            return id;
        },
        .store => |s| {
            f.arena.items[id].store.addr = try dropDeadLocalSets(alloc, f, s.addr, gets, stats, changed);
            f.arena.items[id].store.val = try dropDeadLocalSets(alloc, f, s.val, gets, stats, changed);
            return id;
        },
        else => return id,
    }
}

fn remapLocals(f: *ir.Function, id: ir.ExprId, remap: []const u32) void {
    if (id == ir.INVALID_EXPR) return;
    switch (f.arena.items[id]) {
        .local_get => |*g| g.idx = remap[g.idx],
        .local_set => |*s| {
            s.idx = remap[s.idx];
            remapLocals(f, s.val, remap);
        },
        .local_tee => |*t| {
            t.idx = remap[t.idx];
            remapLocals(f, t.val, remap);
        },
        .block => |b| for (b.items.items) |it| remapLocals(f, it, remap),
        .loop => |l| for (l.items.items) |it| remapLocals(f, it, remap),
        .if_op => |i| {
            remapLocals(f, i.cond, remap);
            remapLocals(f, i.then_body, remap);
            remapLocals(f, i.else_body, remap);
        },
        .br_if => |b| remapLocals(f, b.cond, remap),
        .return_op => |v| remapLocals(f, v, remap),
        .call => |c| for (c.args.items) |a| remapLocals(f, a, remap),
        .drop => |v| remapLocals(f, v, remap),
        .select => |s| {
            remapLocals(f, s.cond, remap);
            remapLocals(f, s.if_true, remap);
            remapLocals(f, s.if_false, remap);
        },
        .global_set => |s| remapLocals(f, s.val, remap),
        .load => |l| remapLocals(f, l.addr, remap),
        .store => |s| {
            remapLocals(f, s.addr, remap);
            remapLocals(f, s.val, remap);
        },
        .memory_copy => |m| {
            remapLocals(f, m.dst, remap);
            remapLocals(f, m.src, remap);
            remapLocals(f, m.len, remap);
        },
        .memory_fill => |m| {
            remapLocals(f, m.dst, remap);
            remapLocals(f, m.val, remap);
            remapLocals(f, m.len, remap);
        },
        .unary => |u| remapLocals(f, u.val, remap),
        .binary => |b| {
            remapLocals(f, b.lhs, remap);
            remapLocals(f, b.rhs, remap);
        },
        .simd_unary => |u| remapLocals(f, u.val, remap),
        .simd_binary => |b| {
            remapLocals(f, b.lhs, remap);
            remapLocals(f, b.rhs, remap);
        },
        .simd_shuffle => |s| {
            remapLocals(f, s.lhs, remap);
            remapLocals(f, s.rhs, remap);
        },
        .simd_extract_i32 => |e| remapLocals(f, e.val, remap),
        else => {},
    }
}

pub fn simplifyLocals(
    alloc: std.mem.Allocator,
    mod: *const ir.Module,
    f: *ir.Function,
    stats: *PassStats,
) !bool {
    if (f.body == ir.INVALID_EXPR) return false;
    var changed = false;
    const total = f.totalLocals(mod);
    const nparams = f.numParams(mod);

    const gets = try alloc.alloc(u32, total);
    const sets = try alloc.alloc(u32, total);
    @memset(gets, 0);
    @memset(sets, 0);
    countLocalUsage(f, f.body, gets, sets);

    try fuseLocalTees(alloc, mod, f, f.body, gets, stats, &changed);

    @memset(gets, 0);
    @memset(sets, 0);
    countLocalUsage(f, f.body, gets, sets);
    f.body = try dropDeadLocalSets(alloc, f, f.body, gets, stats, &changed);

    // Compact completely unused non-parameter locals
    @memset(gets, 0);
    @memset(sets, 0);
    countLocalUsage(f, f.body, gets, sets);

    const remap = try alloc.alloc(u32, total);
    var new_locals: std.ArrayListUnmanaged(ir.ValType) = .empty;
    var p: u32 = 0;
    while (p < nparams) : (p += 1) remap[p] = p;

    var next_idx: u32 = nparams;
    var li: u32 = nparams;
    var removed_any = false;
    while (li < total) : (li += 1) {
        if (gets[li] > 0 or sets[li] > 0) {
            remap[li] = next_idx;
            try new_locals.append(alloc, f.locals.items[li - nparams]);
            next_idx += 1;
        } else {
            remap[li] = 0;
            removed_any = true;
            stats.locals_removed += 1;
        }
    }
    if (removed_any) {
        remapLocals(f, f.body, remap);
        f.locals = new_locals;
        changed = true;
    }

    return changed;
}

// ============================================================================
// Pass 4: Local Common Subexpression Elimination (Hash-Consed Basic-Block CSE)
// ============================================================================
const CseRecord = struct {
    first_expr_id: ir.ExprId,
    temp_local: u32, // std.math.maxInt(u32) until 2nd hit promotes it to local.tee
};

fn hashSubexpr(f: *const ir.Function, id: ir.ExprId, local_gen: []const u32) ?u64 {
    if (id == ir.INVALID_EXPR) return null;
    var h = std.hash.Wyhash.init(0x517cc1b727220a95);
    switch (f.arena.items[id]) {
        .const_i32 => |v| {
            h.update(&[_]u8{1});
            h.update(std.mem.asBytes(&v));
            return h.final();
        },
        .const_f32 => |v| {
            h.update(&[_]u8{2});
            const bits: u32 = @bitCast(v);
            h.update(std.mem.asBytes(&bits));
            return h.final();
        },
        .const_v128 => |v| {
            h.update(&[_]u8{3});
            h.update(&v);
            return h.final();
        },
        .local_get => |g| {
            h.update(&[_]u8{4});
            h.update(std.mem.asBytes(&g.idx));
            const gen: u32 = if (g.idx < local_gen.len) local_gen[g.idx] else 0;
            h.update(std.mem.asBytes(&gen));
            return h.final();
        },
        .unary => |u| {
            const ch = hashSubexpr(f, u.val, local_gen) orelse return null;
            h.update(&[_]u8{ 5, @intFromEnum(u.op) });
            h.update(std.mem.asBytes(&ch));
            return h.final();
        },
        .binary => |b| {
            if (b.op == .i32_div_u) return null;
            const lh = hashSubexpr(f, b.lhs, local_gen) orelse return null;
            const rh = hashSubexpr(f, b.rhs, local_gen) orelse return null;
            h.update(&[_]u8{ 6, @intFromEnum(b.op) });
            h.update(std.mem.asBytes(&lh));
            h.update(std.mem.asBytes(&rh));
            return h.final();
        },
        .simd_unary => |u| {
            const ch = hashSubexpr(f, u.val, local_gen) orelse return null;
            const op_u: u32 = @intFromEnum(u.op);
            h.update(&[_]u8{7});
            h.update(std.mem.asBytes(&op_u));
            h.update(std.mem.asBytes(&ch));
            return h.final();
        },
        .simd_binary => |b| {
            const lh = hashSubexpr(f, b.lhs, local_gen) orelse return null;
            const rh = hashSubexpr(f, b.rhs, local_gen) orelse return null;
            const op_u: u32 = @intFromEnum(b.op);
            h.update(&[_]u8{8});
            h.update(std.mem.asBytes(&op_u));
            h.update(std.mem.asBytes(&lh));
            h.update(std.mem.asBytes(&rh));
            return h.final();
        },
        else => return null,
    }
}

fn isCseCandidate(f: *const ir.Function, id: ir.ExprId) bool {
    return switch (f.arena.items[id]) {
        .binary, .simd_binary, .simd_unary => true,
        else => false,
    };
}

pub fn localCse(
    alloc: std.mem.Allocator,
    mod: *const ir.Module,
    f: *ir.Function,
    stats: *PassStats,
) !bool {
    if (f.body == ir.INVALID_EXPR) return false;
    var changed = false;
    const total = f.totalLocals(mod);
    var local_gen: std.ArrayListUnmanaged(u32) = .empty;
    try local_gen.appendNTimes(alloc, 0, total);
    try cseBlock(alloc, mod, f, f.body, &local_gen, stats, &changed);
    return changed;
}

fn cseVisitExpr(
    alloc: std.mem.Allocator,
    mod: *const ir.Module,
    f: *ir.Function,
    id: ir.ExprId,
    table: *std.AutoHashMapUnmanaged(u64, CseRecord),
    local_gen: *std.ArrayListUnmanaged(u32),
    stats: *PassStats,
    changed: *bool,
) anyerror!ir.ExprId {
    if (id == ir.INVALID_EXPR) return id;
    switch (f.arena.items[id]) {
        .unary => |u| {
            f.arena.items[id].unary.val = try cseVisitExpr(alloc, mod, f, u.val, table, local_gen, stats, changed);
        },
        .binary => |b| {
            f.arena.items[id].binary.lhs = try cseVisitExpr(alloc, mod, f, b.lhs, table, local_gen, stats, changed);
            f.arena.items[id].binary.rhs = try cseVisitExpr(alloc, mod, f, b.rhs, table, local_gen, stats, changed);
        },
        .simd_unary => |u| {
            f.arena.items[id].simd_unary.val = try cseVisitExpr(alloc, mod, f, u.val, table, local_gen, stats, changed);
        },
        .simd_binary => |b| {
            f.arena.items[id].simd_binary.lhs = try cseVisitExpr(alloc, mod, f, b.lhs, table, local_gen, stats, changed);
            f.arena.items[id].simd_binary.rhs = try cseVisitExpr(alloc, mod, f, b.rhs, table, local_gen, stats, changed);
        },
        .simd_extract_i32 => |e| {
            f.arena.items[id].simd_extract_i32.val = try cseVisitExpr(alloc, mod, f, e.val, table, local_gen, stats, changed);
        },
        .local_set => |s| {
            f.arena.items[id].local_set.val = try cseVisitExpr(alloc, mod, f, s.val, table, local_gen, stats, changed);
            if (s.idx < local_gen.items.len) local_gen.items[s.idx] += 1;
            return id;
        },
        .local_tee => |t| {
            f.arena.items[id].local_tee.val = try cseVisitExpr(alloc, mod, f, t.val, table, local_gen, stats, changed);
            if (t.idx < local_gen.items.len) local_gen.items[t.idx] += 1;
            return id;
        },
        .store => |s| {
            f.arena.items[id].store.addr = try cseVisitExpr(alloc, mod, f, s.addr, table, local_gen, stats, changed);
            f.arena.items[id].store.val = try cseVisitExpr(alloc, mod, f, s.val, table, local_gen, stats, changed);
            return id;
        },
        .load => |l| {
            f.arena.items[id].load.addr = try cseVisitExpr(alloc, mod, f, l.addr, table, local_gen, stats, changed);
            return id;
        },
        .drop => |v| {
            f.arena.items[id].drop = try cseVisitExpr(alloc, mod, f, v, table, local_gen, stats, changed);
            return id;
        },
        .return_op => |v| {
            if (v != ir.INVALID_EXPR) {
                f.arena.items[id].return_op = try cseVisitExpr(alloc, mod, f, v, table, local_gen, stats, changed);
            }
            return id;
        },
        .block, .loop, .if_op => {
            // Control flow resets linear basic-block CSE table
            table.clearRetainingCapacity();
            try cseBlock(alloc, mod, f, id, local_gen, stats, changed);
            table.clearRetainingCapacity();
            return id;
        },
        else => return id,
    }

    if (isCseCandidate(f, id)) {
        if (hashSubexpr(f, id, local_gen.items)) |key| {
            if (table.getPtr(key)) |rec| {
                // Verify structural equality (no hash collision false match)
                const orig_target = if (rec.temp_local != std.math.maxInt(u32))
                    f.arena.items[rec.first_expr_id].local_tee.val
                else
                    rec.first_expr_id;
                if (exprEquals(f, orig_target, id)) {
                    const ty = f.exprType(id);
                    if (rec.temp_local == std.math.maxInt(u32)) {
                        // Allocate fresh temp local and wrap first occurrence in-place with local.tee!
                        const new_local_idx = f.totalLocals(mod);
                        try f.locals.append(alloc, ty);
                        try local_gen.append(alloc, 0);
                        const cloned = try f.addExpr(alloc, f.arena.items[rec.first_expr_id]);
                        f.arena.items[rec.first_expr_id] = .{ .local_tee = .{
                            .idx = new_local_idx,
                            .val = cloned,
                            .ty = ty,
                        } };
                        rec.temp_local = new_local_idx;
                    }
                    stats.cse_hits += 1;
                    changed.* = true;
                    return try f.addExpr(alloc, .{ .local_get = .{
                        .idx = rec.temp_local,
                        .ty = ty,
                    } });
                }
            } else {
                try table.put(alloc, key, .{
                    .first_expr_id = id,
                    .temp_local = std.math.maxInt(u32),
                });
            }
        }
    }
    return id;
}

fn cseBlock(
    alloc: std.mem.Allocator,
    mod: *const ir.Module,
    f: *ir.Function,
    id: ir.ExprId,
    local_gen: *std.ArrayListUnmanaged(u32),
    stats: *PassStats,
    changed: *bool,
) anyerror!void {
    if (id == ir.INVALID_EXPR) return;
    switch (f.arena.items[id]) {
        .block => |b| {
            var table: std.AutoHashMapUnmanaged(u64, CseRecord) = .{};
            var i: usize = 0;
            while (i < b.items.items.len) : (i += 1) {
                const c = f.arena.items[id].block.items.items[i];
                f.arena.items[id].block.items.items[i] = try cseVisitExpr(alloc, mod, f, c, &table, local_gen, stats, changed);
            }
        },
        .loop => |l| {
            var table: std.AutoHashMapUnmanaged(u64, CseRecord) = .{};
            var i: usize = 0;
            while (i < l.items.items.len) : (i += 1) {
                const c = f.arena.items[id].loop.items.items[i];
                f.arena.items[id].loop.items.items[i] = try cseVisitExpr(alloc, mod, f, c, &table, local_gen, stats, changed);
            }
        },
        .if_op => |inf| {
            try cseBlock(alloc, mod, f, inf.then_body, local_gen, stats, changed);
            try cseBlock(alloc, mod, f, inf.else_body, local_gen, stats, changed);
        },
        else => {},
    }
}

pub fn optimizeModule(alloc: std.mem.Allocator, mod: *ir.Module, stats: *PassStats) !void {
    for (mod.funcs.items) |*f| {
        var iter: u32 = 0;
        while (iter < 4) : (iter += 1) {
            var any = false;
            if (try precomputeAndSimdFold(alloc, f, stats)) any = true;
            if (try vacuum(alloc, f, stats)) any = true;
            if (try localCse(alloc, mod, f, stats)) any = true;
            if (try simplifyLocals(alloc, mod, f, stats)) any = true;
            if (try vacuum(alloc, f, stats)) any = true;
            if (!any) break;
        }
    }
}
