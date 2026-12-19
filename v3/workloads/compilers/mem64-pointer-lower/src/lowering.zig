const std = @import("std");
const ir = @import("ir.zig");

pub const PtrFact = struct {
    is_ptr: bool = false,
    region_id: u16 = 0,
    min_off: u64 = 0,
    max_off: u64 = 0,
    align_log2: u6 = 0,
    wraps_u64: bool = false,
    // Base-plus-offset decomposition for memory64 addressing mode matching
    addr_base_ssa: u32 = ir.INVALID_VAL,
    const_offset: u64 = 0,
    const_valid: bool = false,
};

pub const LoweredMemOpKind = enum(u8) {
    load_i64,
    store_i64,
    load_i32,
    store_i32,
    load_i16,
    store_i16,
    load_i8,
    store_i8,
    bounds_trap,
    memcpy_bulk,
};

pub const LoweredMemOp = struct {
    src_insn: u32,
    kind: LoweredMemOpKind,
    base_ssa: u32,
    val_ssa: u32,
    memarg_offset: u64,
    align_log2: u3,
    region_id: u16,
    proven_aligned: bool,
};

pub const LoweringResult = struct {
    facts: [ir.MAX_INSNS]PtrFact = undefined,
    mem_ops: [ir.MAX_INSNS]LoweredMemOp = undefined,
    mem_op_count: usize = 0,
    checks_elided: u32 = 0,
    checks_retained: u32 = 0,
    folded_offsets: u32 = 0,
    proven_aligned_ops: u32 = 0,
    dead_insns_eliminated: u32 = 0,
};

fn addChecked(a: u64, b: u64) struct { val: u64, overflow: bool } {
    const res = @addWithOverflow(a, b);
    return .{ .val = res[0], .overflow = res[1] != 0 };
}

fn mulChecked(a: u64, b: u64) struct { val: u64, overflow: bool } {
    const res = @mulWithOverflow(a, b);
    return .{ .val = res[0], .overflow = res[1] != 0 };
}

fn alignOfOffset(off: u64) u6 {
    if (off == 0) return 63;
    return @intCast(@ctz(off));
}

fn combineAlign(a: u6, b: u6) u6 {
    return if (a < b) a else b;
}

fn clampAlignForWidth(proven: u6, w: ir.Width) struct { log2: u3, full: bool } {
    const nat = w.naturalAlignLog2();
    if (proven >= nat) {
        return .{ .log2 = nat, .full = true };
    }
    return .{ .log2 = @intCast(proven), .full = false };
}

pub fn analyzeAndLower(prog: *ir.KernelProgram) LoweringResult {
    var res = LoweringResult{};

    for (0..prog.insn_count) |i| {
        const insn = &prog.insns[i];
        var f = PtrFact{};

        switch (insn.op) {
            .base_ptr => {
                const reg = prog.regions[insn.region_id];
                f = .{
                    .is_ptr = true,
                    .region_id = insn.region_id,
                    .min_off = 0,
                    .max_off = 0,
                    .align_log2 = reg.base_align_log2,
                    .wraps_u64 = false,
                    .addr_base_ssa = insn.id,
                    .const_offset = 0,
                    .const_valid = true,
                };
            },
            .const_i64 => {
                f = .{
                    .is_ptr = false,
                    .min_off = insn.imm,
                    .max_off = insn.imm,
                    .align_log2 = alignOfOffset(insn.imm),
                    .wraps_u64 = false,
                    .addr_base_ssa = insn.id,
                    .const_offset = insn.imm,
                    .const_valid = true,
                };
            },
            .bounded_idx => {
                f = .{
                    .is_ptr = false,
                    .min_off = insn.min_val,
                    .max_off = insn.max_val,
                    .align_log2 = 0,
                    .wraps_u64 = false,
                    .addr_base_ssa = insn.id,
                    .const_offset = 0,
                    .const_valid = false,
                };
            },
            .shl_i64 => {
                const lf = res.facts[insn.lhs];
                const sh: u6 = @intCast(insn.imm & 63);
                const max_sh = @shlWithOverflow(lf.max_off, sh);
                const min_sh = @shlWithOverflow(lf.min_off, sh);
                const new_align: u6 = @intCast(@min(@as(u7, 63), @as(u7, lf.align_log2) + @as(u7, sh)));
                f = .{
                    .is_ptr = false,
                    .min_off = min_sh[0],
                    .max_off = max_sh[0],
                    .align_log2 = new_align,
                    .wraps_u64 = lf.wraps_u64 or (max_sh[1] != 0) or (min_sh[1] != 0),
                    .addr_base_ssa = insn.id,
                    .const_valid = false,
                };
            },
            .mul_i64 => {
                const lf = res.facts[insn.lhs];
                const rf = res.facts[insn.rhs];
                const min_m = mulChecked(lf.min_off, rf.min_off);
                const max_m = mulChecked(lf.max_off, rf.max_off);
                const new_align: u6 = @intCast(@min(@as(u7, 63), @as(u7, lf.align_log2) + @as(u7, rf.align_log2)));
                f = .{
                    .is_ptr = false,
                    .min_off = min_m.val,
                    .max_off = max_m.val,
                    .align_log2 = new_align,
                    .wraps_u64 = lf.wraps_u64 or rf.wraps_u64 or min_m.overflow or max_m.overflow,
                    .addr_base_ssa = insn.id,
                    .const_valid = false,
                };
            },
            .add_i64 => {
                const lf = res.facts[insn.lhs];
                const rf = res.facts[insn.rhs];
                const min_a = addChecked(lf.min_off, rf.min_off);
                const max_a = addChecked(lf.max_off, rf.max_off);
                const wraps = lf.wraps_u64 or rf.wraps_u64 or min_a.overflow or max_a.overflow;

                if (lf.is_ptr and !rf.is_ptr) {
                    const is_const_rhs = prog.insns[insn.rhs].op == .const_i64;
                    var addr_base = insn.id;
                    var const_off: u64 = 0;
                    var cvalid = false;
                    if (is_const_rhs and lf.const_valid and !wraps) {
                        const fold = addChecked(lf.const_offset, rf.min_off);
                        if (!fold.overflow) {
                            addr_base = lf.addr_base_ssa;
                            const_off = fold.val;
                            cvalid = true;
                            res.folded_offsets += 1;
                        }
                    } else if (!is_const_rhs and !wraps) {
                        // Dynamic pointer addition: base = this add_i64, const_off = 0 (can absorb future field_addr)
                        addr_base = insn.id;
                        const_off = 0;
                        cvalid = true;
                    }
                    f = .{
                        .is_ptr = true,
                        .region_id = lf.region_id,
                        .min_off = min_a.val,
                        .max_off = max_a.val,
                        .align_log2 = combineAlign(lf.align_log2, rf.align_log2),
                        .wraps_u64 = wraps,
                        .addr_base_ssa = addr_base,
                        .const_offset = const_off,
                        .const_valid = cvalid,
                    };
                } else {
                    f = .{
                        .is_ptr = false,
                        .min_off = min_a.val,
                        .max_off = max_a.val,
                        .align_log2 = combineAlign(lf.align_log2, rf.align_log2),
                        .wraps_u64 = wraps,
                        .addr_base_ssa = insn.id,
                        .const_valid = false,
                    };
                }
            },
            .field_addr => {
                const lf = res.facts[insn.lhs];
                const min_a = addChecked(lf.min_off, insn.imm);
                const max_a = addChecked(lf.max_off, insn.imm);
                const wraps = lf.wraps_u64 or min_a.overflow or max_a.overflow;

                var addr_base = insn.id;
                var const_off: u64 = 0;
                var cvalid = false;
                if (lf.is_ptr and lf.const_valid and !wraps) {
                    const fold = addChecked(lf.const_offset, insn.imm);
                    if (!fold.overflow) {
                        addr_base = lf.addr_base_ssa;
                        const_off = fold.val;
                        cvalid = true;
                        res.folded_offsets += 1;
                    }
                }
                f = .{
                    .is_ptr = lf.is_ptr,
                    .region_id = lf.region_id,
                    .min_off = min_a.val,
                    .max_off = max_a.val,
                    .align_log2 = combineAlign(lf.align_log2, alignOfOffset(insn.imm)),
                    .wraps_u64 = wraps,
                    .addr_base_ssa = addr_base,
                    .const_offset = const_off,
                    .const_valid = cvalid,
                };
            },
            .bounds_check => {
                const pf = res.facts[insn.lhs];
                const reg = prog.regions[insn.region_id];
                const end_check = addChecked(pf.max_off, insn.width.bytes());
                const safe = pf.is_ptr and
                    pf.region_id == insn.region_id and
                    !pf.wraps_u64 and
                    !end_check.overflow and
                    end_check.val <= reg.byte_size;

                if (safe) {
                    insn.elided = true;
                    res.checks_elided += 1;
                } else {
                    insn.elided = false;
                    res.checks_retained += 1;
                    res.mem_ops[res.mem_op_count] = .{
                        .src_insn = insn.id,
                        .kind = .bounds_trap,
                        .base_ssa = insn.lhs,
                        .val_ssa = ir.INVALID_VAL,
                        .memarg_offset = insn.width.bytes(),
                        .align_log2 = 0,
                        .region_id = insn.region_id,
                        .proven_aligned = false,
                    };
                    res.mem_op_count += 1;
                }
            },
            .load => {
                const pf = res.facts[insn.lhs];
                const algn = clampAlignForWidth(pf.align_log2, insn.width);
                if (algn.full) res.proven_aligned_ops += 1;
                const kind: LoweredMemOpKind = switch (insn.width) {
                    .w8 => .load_i8,
                    .w16 => .load_i16,
                    .w32 => .load_i32,
                    .w64 => .load_i64,
                };
                res.mem_ops[res.mem_op_count] = .{
                    .src_insn = insn.id,
                    .kind = kind,
                    .base_ssa = if (pf.const_valid) pf.addr_base_ssa else insn.lhs,
                    .val_ssa = insn.id,
                    .memarg_offset = if (pf.const_valid) pf.const_offset else 0,
                    .align_log2 = algn.log2,
                    .region_id = pf.region_id,
                    .proven_aligned = algn.full,
                };
                res.mem_op_count += 1;
                f = .{ .is_ptr = false, .min_off = 0, .max_off = std.math.maxInt(u64), .align_log2 = 0 };
            },
            .store => {
                const pf = res.facts[insn.lhs];
                const algn = clampAlignForWidth(pf.align_log2, insn.width);
                if (algn.full) res.proven_aligned_ops += 1;
                const kind: LoweredMemOpKind = switch (insn.width) {
                    .w8 => .store_i8,
                    .w16 => .store_i16,
                    .w32 => .store_i32,
                    .w64 => .store_i64,
                };
                res.mem_ops[res.mem_op_count] = .{
                    .src_insn = insn.id,
                    .kind = kind,
                    .base_ssa = if (pf.const_valid) pf.addr_base_ssa else insn.lhs,
                    .val_ssa = insn.rhs,
                    .memarg_offset = if (pf.const_valid) pf.const_offset else 0,
                    .align_log2 = algn.log2,
                    .region_id = pf.region_id,
                    .proven_aligned = algn.full,
                };
                res.mem_op_count += 1;
            },
            .memcpy_bulk => {
                const df = res.facts[insn.lhs];
                res.mem_ops[res.mem_op_count] = .{
                    .src_insn = insn.id,
                    .kind = .memcpy_bulk,
                    .base_ssa = if (df.const_valid) df.addr_base_ssa else insn.lhs,
                    .val_ssa = insn.rhs,
                    .memarg_offset = if (df.const_valid) df.const_offset else 0,
                    .align_log2 = 3,
                    .region_id = df.region_id,
                    .proven_aligned = df.align_log2 >= 3,
                };
                res.mem_op_count += 1;
            },
        }
        res.facts[i] = f;
    }

    // Mark dead address computations whose only consumers were folded into memarg offsets
    var used: [ir.MAX_INSNS]bool = @splat(false);
    for (0..res.mem_op_count) |m| {
        const op = res.mem_ops[m];
        if (op.base_ssa != ir.INVALID_VAL) used[op.base_ssa] = true;
        if (op.val_ssa != ir.INVALID_VAL) used[op.val_ssa] = true;
    }
    var idx_rev: usize = prog.insn_count;
    while (idx_rev > 0) {
        idx_rev -= 1;
        const insn = &prog.insns[idx_rev];
        const pure_addr = switch (insn.op) {
            .const_i64, .field_addr, .add_i64, .shl_i64, .mul_i64 => true,
            else => false,
        };
        if (pure_addr and !used[idx_rev]) {
            insn.dead = true;
            res.dead_insns_eliminated += 1;
        } else {
            if (insn.lhs != ir.INVALID_VAL) used[insn.lhs] = true;
            if (insn.rhs != ir.INVALID_VAL) used[insn.rhs] = true;
        }
    }

    return res;
}
