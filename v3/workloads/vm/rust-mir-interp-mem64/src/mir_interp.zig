const std = @import("std");
const sb = @import("stacked_borrows.zig");

pub const Val = union(enum) {
    int: u64,
    ptr: sb.MirPtr,
};

pub const MirOp = enum {
    Alloc,      // dst_local = alloc(imm bytes)
    AssignInt,  // dst_local = imm
    OffsetPtr,  // dst_local = ptr_offset(src_local, imm bytes)
    Retag,      // dst_local = retag(src_local, perm, protect)
    Store,      // *dst_ptr_local = src_val_local
    Load,       // dst_local = *src_ptr_local
    AddInt,     // dst_local = lhs + rhs
    Dealloc,    // dealloc(src_local)
    EnterCall,  // call_depth += 1
    ExitCall,   // releaseProtectors(call_depth); call_depth -= 1
    BranchIf,   // if local != 0 goto target_bb
    Goto,       // goto target_bb
    Return,     // return local[0]
};

pub const MirInsn = struct {
    op: MirOp,
    dst: u8 = 0,
    lhs: u8 = 0,
    rhs: u8 = 0,
    imm: u64 = 0,
    perm: sb.Permission = .Unique,
    protect: bool = false,
};

pub const MAX_BB: usize = 16;
pub const MAX_INSNS_PER_BB: usize = 32;

pub const BasicBlock = struct {
    insns: [MAX_INSNS_PER_BB]MirInsn = undefined,
    len: usize = 0,

    pub fn push(self: *BasicBlock, insn: MirInsn) void {
        self.insns[self.len] = insn;
        self.len += 1;
    }
};

pub const MirProgram = struct {
    bbs: [MAX_BB]BasicBlock = @splat(.{}),
    bb_count: usize = 0,
};

pub fn runMirProgram(state: *sb.SBState, prog: *const MirProgram) u64 {
    var locals: [32]Val = @splat(.{ .int = 0 });
    var bb_idx: usize = 0;
    var steps: u64 = 0;

    while (bb_idx < prog.bb_count and steps < 2048) {
        const bb = &prog.bbs[bb_idx];
        var branched = false;
        for (0..bb.len) |ii| {
            steps += 1;
            const ins = bb.insns[ii];
            switch (ins.op) {
                .Alloc => {
                    locals[ins.dst] = .{ .ptr = state.alloc(ins.imm) };
                },
                .AssignInt => {
                    locals[ins.dst] = .{ .int = ins.imm };
                },
                .OffsetPtr => {
                    var p = locals[ins.lhs].ptr;
                    p.offset +%= ins.imm;
                    p.addr +%= ins.imm;
                    locals[ins.dst] = .{ .ptr = p };
                },
                .Retag => {
                    const p = locals[ins.lhs].ptr;
                    locals[ins.dst] = .{ .ptr = state.retag(p, ins.perm, ins.protect) };
                },
                .Store => {
                    const p = locals[ins.dst].ptr;
                    const v = switch (locals[ins.lhs]) {
                        .int => |x| x,
                        .ptr => |q| q.addr,
                    };
                    state.writeU64(p, v);
                },
                .Load => {
                    const p = locals[ins.lhs].ptr;
                    locals[ins.dst] = .{ .int = state.readU64(p) };
                },
                .AddInt => {
                    locals[ins.dst] = .{ .int = locals[ins.lhs].int +% locals[ins.rhs].int };
                },
                .Dealloc => {
                    state.dealloc(locals[ins.lhs].ptr);
                },
                .EnterCall => {
                    state.call_depth += 1;
                },
                .ExitCall => {
                    state.releaseProtectors(state.call_depth);
                    if (state.call_depth > 0) state.call_depth -= 1;
                },
                .BranchIf => {
                    if (locals[ins.lhs].int != 0) {
                        bb_idx = @intCast(ins.imm);
                        branched = true;
                        break;
                    }
                },
                .Goto => {
                    bb_idx = @intCast(ins.imm);
                    branched = true;
                    break;
                },
                .Return => {
                    return locals[ins.lhs].int ^ (steps << 32);
                },
            }
        }
        if (!branched) bb_idx += 1;
    }
    return locals[0].int;
}

// Program 0: Valid Stacked Borrows loop + interior SharedReadWrite + call protectors
pub fn buildValidMirProgram() MirProgram {
    var p = MirProgram{};
    p.bb_count = 3;
    // BB0: alloc 8-element u64 array (64 bytes), loop counter & acc
    p.bbs[0].push(.{ .op = .Alloc, .dst = 1, .imm = 64 }); // local 1 = box ptr
    p.bbs[0].push(.{ .op = .AssignInt, .dst = 2, .imm = 8 }); // idx = 8
    p.bbs[0].push(.{ .op = .AssignInt, .dst = 3, .imm = 1 }); // dec = 1 (subtracted via loop)
    p.bbs[0].push(.{ .op = .AssignInt, .dst = 0, .imm = 0 }); // acc = 0

    // BB1: retag SharedReadWrite, store & read via protected Unique retag
    p.bbs[1].push(.{ .op = .Retag, .dst = 4, .lhs = 1, .perm = .SharedReadWrite, .protect = false });
    p.bbs[1].push(.{ .op = .EnterCall });
    p.bbs[1].push(.{ .op = .Retag, .dst = 5, .lhs = 4, .perm = .Unique, .protect = true });
    p.bbs[1].push(.{ .op = .AddInt, .dst = 6, .lhs = 2, .rhs = 0 });
    p.bbs[1].push(.{ .op = .Store, .dst = 5, .lhs = 6 });
    p.bbs[1].push(.{ .op = .Load, .dst = 7, .lhs = 5 });
    p.bbs[1].push(.{ .op = .AddInt, .dst = 0, .lhs = 0, .rhs = 7 });
    p.bbs[1].push(.{ .op = .ExitCall });
    p.bbs[1].push(.{ .op = .Retag, .dst = 8, .lhs = 4, .perm = .SharedReadOnly, .protect = false });
    p.bbs[1].push(.{ .op = .Load, .dst = 9, .lhs = 8 });
    p.bbs[1].push(.{ .op = .AddInt, .dst = 0, .lhs = 0, .rhs = 9 });
    p.bbs[1].push(.{ .op = .OffsetPtr, .dst = 1, .lhs = 1, .imm = 8 });
    p.bbs[1].push(.{ .op = .AssignInt, .dst = 10, .imm = @bitCast(@as(i64, -1)) });
    p.bbs[1].push(.{ .op = .AddInt, .dst = 2, .lhs = 2, .rhs = 10 });
    p.bbs[1].push(.{ .op = .BranchIf, .lhs = 2, .imm = 1 });

    // BB2: return acc
    p.bbs[2].push(.{ .op = .Return, .lhs = 0 });
    return p;
}

// Program 1: Stacked Borrows aliasing UB (&mut r1 invalidated by &mut r2 -> deref r1 throws)
pub fn buildAliasingUbProgram() MirProgram {
    var p = MirProgram{};
    p.bb_count = 1;
    p.bbs[0].push(.{ .op = .Alloc, .dst = 1, .imm = 16 });
    p.bbs[0].push(.{ .op = .Retag, .dst = 2, .lhs = 1, .perm = .Unique, .protect = false });
    p.bbs[0].push(.{ .op = .Retag, .dst = 3, .lhs = 1, .perm = .Unique, .protect = false }); // pops local 2!
    p.bbs[0].push(.{ .op = .AssignInt, .dst = 4, .imm = 99 });
    p.bbs[0].push(.{ .op = .Store, .dst = 3, .lhs = 4 });
    p.bbs[0].push(.{ .op = .Load, .dst = 0, .lhs = 2 }); // UB_ALIASING -> throws Wasm exn!
    p.bbs[0].push(.{ .op = .Return, .lhs = 0 });
    return p;
}

// Program 2: Write through SharedReadOnly (&T) -> throws UB_WRITE_TO_RO
pub fn buildWriteRoUbProgram() MirProgram {
    var p = MirProgram{};
    p.bb_count = 1;
    p.bbs[0].push(.{ .op = .Alloc, .dst = 1, .imm = 16 });
    p.bbs[0].push(.{ .op = .Retag, .dst = 2, .lhs = 1, .perm = .SharedReadOnly, .protect = false });
    p.bbs[0].push(.{ .op = .AssignInt, .dst = 3, .imm = 42 });
    p.bbs[0].push(.{ .op = .Store, .dst = 2, .lhs = 3 }); // UB_WRITE_TO_RO!
    p.bbs[0].push(.{ .op = .Return, .lhs = 0 });
    return p;
}

// Program 3: Use-After-Free -> throws UB_USE_AFTER_FREE
pub fn buildUafUbProgram() MirProgram {
    var p = MirProgram{};
    p.bb_count = 1;
    p.bbs[0].push(.{ .op = .Alloc, .dst = 1, .imm = 16 });
    p.bbs[0].push(.{ .op = .Dealloc, .lhs = 1 });
    p.bbs[0].push(.{ .op = .Load, .dst = 0, .lhs = 1 }); // UB_USE_AFTER_FREE!
    p.bbs[0].push(.{ .op = .Return, .lhs = 0 });
    return p;
}

// Program 4: Protected &mut popped during call -> throws UB_PROTECTED_POP
pub fn buildProtectedPopUbProgram() MirProgram {
    var p = MirProgram{};
    p.bb_count = 1;
    p.bbs[0].push(.{ .op = .Alloc, .dst = 1, .imm = 16 });
    p.bbs[0].push(.{ .op = .EnterCall });
    p.bbs[0].push(.{ .op = .Retag, .dst = 2, .lhs = 1, .perm = .Unique, .protect = true });
    p.bbs[0].push(.{ .op = .AssignInt, .dst = 3, .imm = 7 });
    p.bbs[0].push(.{ .op = .Store, .dst = 1, .lhs = 3 }); // invalidates protected local 2!
    p.bbs[0].push(.{ .op = .ExitCall });
    p.bbs[0].push(.{ .op = .Return, .lhs = 0 });
    return p;
}

// Program 5: Out-of-bounds provenance offset -> throws UB_OUT_OF_BOUNDS
pub fn buildOobUbProgram() MirProgram {
    var p = MirProgram{};
    p.bb_count = 1;
    p.bbs[0].push(.{ .op = .Alloc, .dst = 1, .imm = 16 });
    p.bbs[0].push(.{ .op = .OffsetPtr, .dst = 2, .lhs = 1, .imm = 24 });
    p.bbs[0].push(.{ .op = .Load, .dst = 0, .lhs = 2 }); // UB_OUT_OF_BOUNDS!
    p.bbs[0].push(.{ .op = .Return, .lhs = 0 });
    return p;
}
