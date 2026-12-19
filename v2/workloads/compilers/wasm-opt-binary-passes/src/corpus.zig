const std = @import("std");
const ir = @import("ir.zig");
const encoder = @import("encoder.zig");

pub const NUM_MODULES: usize = 8;

fn makeV128(a: i32, b: i32, c: i32, d: i32) [16]u8 {
    const v: @Vector(4, i32) = .{ a, b, c, d };
    return @bitCast(v);
}

fn makeF128(a: f32, b: f32, c: f32, d: f32) [16]u8 {
    const v: @Vector(4, f32) = .{ a, b, c, d };
    return @bitCast(v);
}

/// Synthesizes one of 8 realistic unoptimized Wasm 2.0 `.wasm` modules containing
/// redundant locals, foldable SIMD128 vector expressions, CSE-able pipelines,
/// dead branches, pure drops, zero-len bulk-memory ops, and memory copy/fill blocks.
pub fn synthesizeModuleBytes(alloc: std.mem.Allocator, idx: usize) ![]u8 {
    var mod = ir.Module{
        .has_memory = true,
        .mem_min_pages = 1,
    };

    // Type 0: (i32, i32) -> i32
    var ft = ir.FuncType{};
    try ft.params.append(alloc, .i32);
    try ft.params.append(alloc, .i32);
    try ft.results.append(alloc, .i32);
    try mod.types.append(alloc, ft);

    try mod.globals.append(alloc, .{ .ty = .i32, .mutable = true, .init_i32 = 1024 });
    try mod.exports.append(alloc, .{ .name = "run", .kind = 0, .idx = 0 });

    // Seed linear memory with deterministic data segment
    var data_buf = try alloc.alloc(u8, 64);
    for (0..64) |i| {
        data_buf[i] = @truncate((i * 37 +% idx * 13 +% 7) & 0xff);
    }
    try mod.data_segs.append(alloc, .{ .offset = 0, .bytes = data_buf });

    var f = ir.Function{ .type_idx = 0 };
    // Locals: 2=i32, 3=i32, 4=i32 (dead), 5=v128, 6=v128, 7=i32 (unused), 8=v128 (unused)
    try f.locals.appendSlice(alloc, &[_]ir.ValType{ .i32, .i32, .i32, .v128, .v128, .i32, .v128 });

    var stmts: std.ArrayListUnmanaged(ir.ExprId) = .empty;
    const seed: i32 = @intCast(idx * 17 + 5);

    // Common dead/foldable preamble: nops, pure drops, zero-len bulk-memory ops
    try stmts.append(alloc, try f.addExpr(alloc, .nop));
    const dead_calc = try f.addExpr(alloc, .{ .binary = .{
        .op = .i32_mul,
        .lhs = try f.addExpr(alloc, .{ .const_i32 = 123 + seed }),
        .rhs = try f.addExpr(alloc, .{ .const_i32 = 456 }),
    } });
    try stmts.append(alloc, try f.addExpr(alloc, .{ .drop = dead_calc }));
    try stmts.append(alloc, try f.addExpr(alloc, .{ .memory_fill = .{
        .dst = try f.addExpr(alloc, .{ .const_i32 = 128 }),
        .val = try f.addExpr(alloc, .{ .const_i32 = 0xaa }),
        .len = try f.addExpr(alloc, .{ .const_i32 = 0 }), // zero-length -> vacuumed!
    } }));

    if (idx % 4 == 0) {
        // Module pattern A: Heavy SIMD128 constant folding + algebraic identities + local.tee fusion
        const vc1 = try f.addExpr(alloc, .{ .const_v128 = makeV128(10 + seed, 20, 30, 40) });
        const vc2 = try f.addExpr(alloc, .{ .simd_unary = .{
            .op = .i32x4_splat,
            .val = try f.addExpr(alloc, .{ .const_i32 = 3 + seed }),
        } });
        const vmul = try f.addExpr(alloc, .{ .simd_binary = .{ .op = .i32x4_mul, .lhs = vc1, .rhs = vc2 } });
        const vnot = try f.addExpr(alloc, .{ .simd_unary = .{
            .op = .v128_not,
            .val = try f.addExpr(alloc, .{ .simd_unary = .{ .op = .v128_not, .val = vmul } }),
        } });
        const vzero = try f.addExpr(alloc, .{ .const_v128 = makeV128(0, 0, 0, 0) });
        const vadd0 = try f.addExpr(alloc, .{ .simd_binary = .{ .op = .i32x4_add, .lhs = vnot, .rhs = vzero } });
        const vp0 = try f.addExpr(alloc, .{ .simd_unary = .{
            .op = .i32x4_splat,
            .val = try f.addExpr(alloc, .{ .local_get = .{ .idx = 0, .ty = .i32 } }),
        } });
        const vp1 = try f.addExpr(alloc, .{ .simd_unary = .{
            .op = .i32x4_splat,
            .val = try f.addExpr(alloc, .{ .local_get = .{ .idx = 1, .ty = .i32 } }),
        } });
        const vsum = try f.addExpr(alloc, .{ .simd_binary = .{ .op = .i32x4_add, .lhs = vp0, .rhs = vadd0 } });
        const vxor = try f.addExpr(alloc, .{ .simd_binary = .{ .op = .v128_xor, .lhs = vsum, .rhs = vp1 } });
        try stmts.append(alloc, try f.addExpr(alloc, .{ .local_set = .{ .idx = 5, .val = vxor } }));

        // Dead local write to local 4
        try stmts.append(alloc, try f.addExpr(alloc, .{ .local_set = .{
            .idx = 4,
            .val = try f.addExpr(alloc, .{ .binary = .{
                .op = .i32_add,
                .lhs = try f.addExpr(alloc, .{ .local_get = .{ .idx = 0, .ty = .i32 } }),
                .rhs = try f.addExpr(alloc, .{ .const_i32 = 99 }),
            } }),
        } }));

        // Extract lane 0 and lane 2, combine with algebraic redundant ops
        const e0 = try f.addExpr(alloc, .{ .simd_extract_i32 = .{
            .lane = 0,
            .val = try f.addExpr(alloc, .{ .local_get = .{ .idx = 5, .ty = .v128 } }),
        } });
        const e2 = try f.addExpr(alloc, .{ .simd_extract_i32 = .{
            .lane = 2,
            .val = try f.addExpr(alloc, .{ .local_get = .{ .idx = 5, .ty = .v128 } }),
        } });
        const comb = try f.addExpr(alloc, .{ .binary = .{
            .op = .i32_add,
            .lhs = try f.addExpr(alloc, .{ .binary = .{
                .op = .i32_mul,
                .lhs = e0,
                .rhs = try f.addExpr(alloc, .{ .const_i32 = 1 }),
            } }),
            .rhs = try f.addExpr(alloc, .{ .binary = .{
                .op = .i32_xor,
                .lhs = e2,
                .rhs = try f.addExpr(alloc, .{ .const_i32 = 0 }),
            } }),
        } });
        try stmts.append(alloc, try f.addExpr(alloc, .{ .local_set = .{ .idx = 2, .val = comb } }));
        try stmts.append(alloc, try f.addExpr(alloc, .{ .local_get = .{ .idx = 2, .ty = .i32 } }));
    } else if (idx % 4 == 1) {
        // Module pattern B: Local CSE over repeated scalar & SIMD128 subexpressions + bulk memory.copy
        try stmts.append(alloc, try f.addExpr(alloc, .{ .memory_copy = .{
            .dst = try f.addExpr(alloc, .{ .const_i32 = 256 }),
            .src = try f.addExpr(alloc, .{ .const_i32 = 0 }),
            .len = try f.addExpr(alloc, .{ .const_i32 = 32 }),
        } }));
        // Repeated pure scalar expression: ((p0 * 7) ^ (p1 + 13)) used 3 times!
        var terms: [3]ir.ExprId = undefined;
        for (0..3) |t| {
            const p0 = try f.addExpr(alloc, .{ .local_get = .{ .idx = 0, .ty = .i32 } });
            const p1 = try f.addExpr(alloc, .{ .local_get = .{ .idx = 1, .ty = .i32 } });
            const m = try f.addExpr(alloc, .{ .binary = .{
                .op = .i32_mul,
                .lhs = p0,
                .rhs = try f.addExpr(alloc, .{ .const_i32 = 7 }),
            } });
            const a = try f.addExpr(alloc, .{ .binary = .{
                .op = .i32_add,
                .lhs = p1,
                .rhs = try f.addExpr(alloc, .{ .const_i32 = 13 }),
            } });
            const x = try f.addExpr(alloc, .{ .binary = .{ .op = .i32_xor, .lhs = m, .rhs = a } });
            terms[t] = try f.addExpr(alloc, .{ .binary = .{
                .op = .i32_add,
                .lhs = x,
                .rhs = try f.addExpr(alloc, .{ .const_i32 = @intCast(t * 5 + 1) }),
            } });
        }
        // Repeated SIMD128 subexpression: i32x4.add(splat(p0), const_vec) used twice!
        const cvec = makeV128(11, 22, 33, 44);
        var vterms: [2]ir.ExprId = undefined;
        for (0..2) |t| {
            const sp = try f.addExpr(alloc, .{ .simd_unary = .{
                .op = .i32x4_splat,
                .val = try f.addExpr(alloc, .{ .local_get = .{ .idx = 0, .ty = .i32 } }),
            } });
            const cv = try f.addExpr(alloc, .{ .const_v128 = cvec });
            const va = try f.addExpr(alloc, .{ .simd_binary = .{ .op = .i32x4_add, .lhs = sp, .rhs = cv } });
            vterms[t] = try f.addExpr(alloc, .{ .simd_extract_i32 = .{ .lane = @intCast(t), .val = va } });
        }
        const loaded = try f.addExpr(alloc, .{ .load = .{
            .ty = .i32,
            .align_log2 = 2,
            .offset = 0,
            .addr = try f.addExpr(alloc, .{ .const_i32 = 256 }),
        } });
        const s1 = try f.addExpr(alloc, .{ .binary = .{ .op = .i32_add, .lhs = terms[0], .rhs = terms[1] } });
        const s2 = try f.addExpr(alloc, .{ .binary = .{ .op = .i32_add, .lhs = s1, .rhs = terms[2] } });
        const s3 = try f.addExpr(alloc, .{ .binary = .{ .op = .i32_xor, .lhs = s2, .rhs = vterms[0] } });
        const s4 = try f.addExpr(alloc, .{ .binary = .{ .op = .i32_add, .lhs = s3, .rhs = vterms[1] } });
        const final = try f.addExpr(alloc, .{ .binary = .{ .op = .i32_add, .lhs = s4, .rhs = loaded } });
        try stmts.append(alloc, final);
    } else if (idx % 4 == 2) {
        // Module pattern C: Constant-condition dead branch pruning, unreachable tail vacuum, SIMD shuffle/swizzle fold
        const cond = try f.addExpr(alloc, .{ .binary = .{
            .op = .i32_eq,
            .lhs = try f.addExpr(alloc, .{ .const_i32 = 42 }),
            .rhs = try f.addExpr(alloc, .{ .const_i32 = 42 }),
        } });
        // Then branch: active SIMD128 swizzle + shuffle fold + store/load
        var then_items: std.ArrayListUnmanaged(ir.ExprId) = .empty;
        const tbl = try f.addExpr(alloc, .{ .const_v128 = makeV128(0x04030201, 0x08070605, 0x0c0b0a09, 0x100f0e0d) });
        const idxs = try f.addExpr(alloc, .{ .const_v128 = .{ 15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0 } });
        const swz = try f.addExpr(alloc, .{ .simd_binary = .{ .op = .i8x16_swizzle, .lhs = tbl, .rhs = idxs } });
        const shuf = try f.addExpr(alloc, .{ .simd_shuffle = .{
            .lanes = .{ 0, 1, 2, 3, 20, 21, 22, 23, 8, 9, 10, 11, 28, 29, 30, 31 },
            .lhs = swz,
            .rhs = tbl,
        } });
        try then_items.append(alloc, try f.addExpr(alloc, .{ .store = .{
            .ty = .v128,
            .align_log2 = 4,
            .offset = 0,
            .addr = try f.addExpr(alloc, .{ .const_i32 = 320 }),
            .val = shuf,
        } }));
        const vloaded = try f.addExpr(alloc, .{ .load = .{
            .ty = .v128,
            .align_log2 = 4,
            .offset = 0,
            .addr = try f.addExpr(alloc, .{ .const_i32 = 320 }),
        } });
        const ex = try f.addExpr(alloc, .{ .simd_extract_i32 = .{ .lane = 1, .val = vloaded } });
        try then_items.append(alloc, try f.addExpr(alloc, .{ .local_set = .{
            .idx = 2,
            .val = try f.addExpr(alloc, .{ .binary = .{
                .op = .i32_add,
                .lhs = ex,
                .rhs = try f.addExpr(alloc, .{ .local_get = .{ .idx = 0, .ty = .i32 } }),
            } }),
        } }));
        const then_blk = try f.addExpr(alloc, .{ .block = .{ .block_type = .void_t, .items = then_items } });

        // Dead else branch with unreachable & dead tail
        var else_items: std.ArrayListUnmanaged(ir.ExprId) = .empty;
        try else_items.append(alloc, try f.addExpr(alloc, .unreachable_op));
        try else_items.append(alloc, try f.addExpr(alloc, .{ .local_set = .{
            .idx = 2,
            .val = try f.addExpr(alloc, .{ .const_i32 = 999999 }),
        } }));
        const else_blk = try f.addExpr(alloc, .{ .block = .{ .block_type = .void_t, .items = else_items } });

        try stmts.append(alloc, try f.addExpr(alloc, .{ .if_op = .{
            .block_type = .void_t,
            .cond = cond,
            .then_body = then_blk,
            .else_body = else_blk,
        } }));

        // Return + unreachable dead tail after return (vacuumed!)
        const ret_val = try f.addExpr(alloc, .{ .binary = .{
            .op = .i32_xor,
            .lhs = try f.addExpr(alloc, .{ .local_get = .{ .idx = 2, .ty = .i32 } }),
            .rhs = try f.addExpr(alloc, .{ .local_get = .{ .idx = 1, .ty = .i32 } }),
        } });
        try stmts.append(alloc, try f.addExpr(alloc, .{ .return_op = ret_val }));
        try stmts.append(alloc, try f.addExpr(alloc, .{ .const_i32 = 777 }));
    } else {
        // Module pattern D: Loop + f32x4 SIMD constant fold + select folding + memory.fill
        try stmts.append(alloc, try f.addExpr(alloc, .{ .memory_fill = .{
            .dst = try f.addExpr(alloc, .{ .const_i32 = 400 }),
            .val = try f.addExpr(alloc, .{ .const_i32 = 0x5a }),
            .len = try f.addExpr(alloc, .{ .const_i32 = 16 }),
        } }));
        const fa = try f.addExpr(alloc, .{ .const_v128 = makeF128(1.5, 2.5, 3.5, 4.5) });
        const fb = try f.addExpr(alloc, .{ .simd_unary = .{
            .op = .f32x4_splat,
            .val = try f.addExpr(alloc, .{ .const_f32 = 2.0 }),
        } });
        const fm = try f.addExpr(alloc, .{ .simd_binary = .{ .op = .f32x4_mul, .lhs = fa, .rhs = fb } });
        const fadd = try f.addExpr(alloc, .{ .simd_binary = .{ .op = .f32x4_add, .lhs = fm, .rhs = fa } });
        const fbits = try f.addExpr(alloc, .{ .simd_extract_i32 = .{ .lane = 3, .val = fadd } });

        // Initialize loop counter local 2 = 0, acc local 3 = fbits
        try stmts.append(alloc, try f.addExpr(alloc, .{ .local_set = .{
            .idx = 2,
            .val = try f.addExpr(alloc, .{ .const_i32 = 0 }),
        } }));
        try stmts.append(alloc, try f.addExpr(alloc, .{ .local_set = .{ .idx = 3, .val = fbits } }));

        var loop_items: std.ArrayListUnmanaged(ir.ExprId) = .empty;
        // acc = acc + (local 0 ^ local 2) + select(1, p1, 999)
        const sel = try f.addExpr(alloc, .{ .select = .{
            .cond = try f.addExpr(alloc, .{ .const_i32 = 1 }),
            .if_true = try f.addExpr(alloc, .{ .local_get = .{ .idx = 1, .ty = .i32 } }),
            .if_false = try f.addExpr(alloc, .{ .const_i32 = 999 }),
        } });
        const step = try f.addExpr(alloc, .{ .binary = .{
            .op = .i32_xor,
            .lhs = try f.addExpr(alloc, .{ .local_get = .{ .idx = 0, .ty = .i32 } }),
            .rhs = try f.addExpr(alloc, .{ .local_get = .{ .idx = 2, .ty = .i32 } }),
        } });
        const new_acc = try f.addExpr(alloc, .{ .binary = .{
            .op = .i32_add,
            .lhs = try f.addExpr(alloc, .{ .local_get = .{ .idx = 3, .ty = .i32 } }),
            .rhs = try f.addExpr(alloc, .{ .binary = .{ .op = .i32_add, .lhs = step, .rhs = sel } }),
        } });
        try loop_items.append(alloc, try f.addExpr(alloc, .{ .local_set = .{ .idx = 3, .val = new_acc } }));
        try loop_items.append(alloc, try f.addExpr(alloc, .{ .local_set = .{
            .idx = 2,
            .val = try f.addExpr(alloc, .{ .binary = .{
                .op = .i32_add,
                .lhs = try f.addExpr(alloc, .{ .local_get = .{ .idx = 2, .ty = .i32 } }),
                .rhs = try f.addExpr(alloc, .{ .const_i32 = 1 }),
            } }),
        } }));
        const cmp = try f.addExpr(alloc, .{ .binary = .{
            .op = .i32_lt_s,
            .lhs = try f.addExpr(alloc, .{ .local_get = .{ .idx = 2, .ty = .i32 } }),
            .rhs = try f.addExpr(alloc, .{ .const_i32 = 6 }),
        } });
        try loop_items.append(alloc, try f.addExpr(alloc, .{ .br_if = .{ .depth = 0, .cond = cmp } }));
        try stmts.append(alloc, try f.addExpr(alloc, .{ .loop = .{ .block_type = .void_t, .items = loop_items } }));

        const mval = try f.addExpr(alloc, .{ .load = .{
            .ty = .i32,
            .align_log2 = 2,
            .offset = 0,
            .addr = try f.addExpr(alloc, .{ .const_i32 = 400 }),
        } });
        try stmts.append(alloc, try f.addExpr(alloc, .{ .binary = .{
            .op = .i32_xor,
            .lhs = try f.addExpr(alloc, .{ .local_get = .{ .idx = 3, .ty = .i32 } }),
            .rhs = mval,
        } }));
    }

    f.body = try f.addExpr(alloc, .{ .block = .{ .block_type = .i32, .items = stmts } });
    try mod.funcs.append(alloc, f);

    return try encoder.encodeModule(alloc, &mod);
}

// ============================================================================
// Structured IR Evaluator (verifies exact semantic preservation pre-opt vs post-opt!)
// ============================================================================
const Val = union(enum) {
    none: void,
    i32: i32,
    i64: i64,
    f32: f32,
    v128: [16]u8,
};

const EvalSignal = union(enum) {
    normal: Val,
    branch: u32,
    ret: Val,
};

const EvalState = struct {
    locals: []Val,
    globals: []i32,
    mem: [1024]u8,
};

pub fn evalModuleFunc0(alloc: std.mem.Allocator, mod: *const ir.Module, arg0: i32, arg1: i32) !i32 {
    const f = &mod.funcs.items[0];
    const total = f.totalLocals(mod);
    const locals = try alloc.alloc(Val, total);
    for (0..total) |i| {
        locals[i] = switch (f.localType(mod, @intCast(i))) {
            .i32 => .{ .i32 = 0 },
            .i64 => .{ .i64 = 0 },
            .f32 => .{ .f32 = 0.0 },
            .v128 => .{ .v128 = @splat(0) },
            else => .none,
        };
    }
    locals[0] = .{ .i32 = arg0 };
    locals[1] = .{ .i32 = arg1 };

    const globals = try alloc.alloc(i32, mod.globals.items.len);
    for (mod.globals.items, 0..) |g, i| globals[i] = g.init_i32;

    var st = EvalState{
        .locals = locals,
        .globals = globals,
        .mem = @splat(0),
    };
    for (mod.data_segs.items) |d| {
        if (d.offset + d.bytes.len <= st.mem.len) {
            @memcpy(st.mem[d.offset .. d.offset + d.bytes.len], d.bytes);
        }
    }

    const sig = evalExpr(f, f.body, &st);
    const res = switch (sig) {
        .normal => |v| v,
        .ret => |v| v,
        .branch => Val.none,
    };
    return switch (res) {
        .i32 => |v| v,
        else => 0,
    };
}

fn evalExpr(f: *const ir.Function, id: ir.ExprId, st: *EvalState) EvalSignal {
    if (id == ir.INVALID_EXPR) return .{ .normal = .none };
    switch (f.arena.items[id]) {
        .nop => return .{ .normal = .none },
        .unreachable_op => @trap(),
        .const_i32 => |c| return .{ .normal = .{ .i32 = c } },
        .const_i64 => |c| return .{ .normal = .{ .i64 = c } },
        .const_f32 => |c| return .{ .normal = .{ .f32 = c } },
        .const_v128 => |c| return .{ .normal = .{ .v128 = c } },
        .local_get => |g| return .{ .normal = st.locals[g.idx] },
        .local_set => |s| {
            const sig = evalExpr(f, s.val, st);
            switch (sig) {
                .normal => |v| {
                    st.locals[s.idx] = v;
                    return .{ .normal = .none };
                },
                else => return sig,
            }
        },
        .local_tee => |t| {
            const sig = evalExpr(f, t.val, st);
            switch (sig) {
                .normal => |v| {
                    st.locals[t.idx] = v;
                    return .{ .normal = v };
                },
                else => return sig,
            }
        },
        .global_get => |g| return .{ .normal = .{ .i32 = st.globals[g.idx] } },
        .global_set => |s| {
            const sig = evalExpr(f, s.val, st);
            switch (sig) {
                .normal => |v| {
                    st.globals[s.idx] = v.i32;
                    return .{ .normal = .none };
                },
                else => return sig,
            }
        },
        .drop => |v| {
            const sig = evalExpr(f, v, st);
            return switch (sig) {
                .normal => .{ .normal = .none },
                else => sig,
            };
        },
        .select => |s| {
            const st_t = evalExpr(f, s.if_true, st);
            if (st_t != .normal) return st_t;
            const st_f = evalExpr(f, s.if_false, st);
            if (st_f != .normal) return st_f;
            const st_c = evalExpr(f, s.cond, st);
            if (st_c != .normal) return st_c;
            return .{ .normal = if (st_c.normal.i32 != 0) st_t.normal else st_f.normal };
        },
        .br => |d| return .{ .branch = d },
        .br_if => |b| {
            const sc = evalExpr(f, b.cond, st);
            if (sc != .normal) return sc;
            if (sc.normal.i32 != 0) return .{ .branch = b.depth };
            return .{ .normal = .none };
        },
        .return_op => |v| {
            if (v == ir.INVALID_EXPR) return .{ .ret = .none };
            const sv = evalExpr(f, v, st);
            return switch (sv) {
                .normal => |val| .{ .ret = val },
                else => sv,
            };
        },
        .block => |b| {
            var last: Val = .none;
            for (b.items.items) |it| {
                const sig = evalExpr(f, it, st);
                switch (sig) {
                    .normal => |v| last = v,
                    .branch => |d| {
                        if (d == 0) return .{ .normal = .none };
                        return .{ .branch = d - 1 };
                    },
                    .ret => return sig,
                }
            }
            return .{ .normal = last };
        },
        .loop => |l| {
            var guard: u32 = 0;
            outer: while (guard < 256) : (guard += 1) {
                var last: Val = .none;
                for (l.items.items) |it| {
                    const sig = evalExpr(f, it, st);
                    switch (sig) {
                        .normal => |v| last = v,
                        .branch => |d| {
                            if (d == 0) continue :outer;
                            return .{ .branch = d - 1 };
                        },
                        .ret => return sig,
                    }
                }
                return .{ .normal = last };
            }
            return .{ .normal = .none };
        },
        .if_op => |inf| {
            const sc = evalExpr(f, inf.cond, st);
            if (sc != .normal) return sc;
            const target = if (sc.normal.i32 != 0) inf.then_body else inf.else_body;
            if (target == ir.INVALID_EXPR) return .{ .normal = .none };
            const sig = evalExpr(f, target, st);
            return switch (sig) {
                .branch => |d| if (d == 0) .{ .normal = .none } else .{ .branch = d - 1 },
                else => sig,
            };
        },
        .load => |l| {
            const sa = evalExpr(f, l.addr, st);
            if (sa != .normal) return sa;
            const idx: usize = @as(u32, @bitCast(sa.normal.i32)) + l.offset;
            return switch (l.ty) {
                .i32 => .{ .normal = .{ .i32 = std.mem.readInt(i32, st.mem[idx..][0..4], .little) } },
                .f32 => .{ .normal = .{ .f32 = @bitCast(std.mem.readInt(u32, st.mem[idx..][0..4], .little)) } },
                .v128 => blk: {
                    var b: [16]u8 = undefined;
                    @memcpy(&b, st.mem[idx .. idx + 16]);
                    break :blk .{ .normal = .{ .v128 = b } };
                },
                else => .{ .normal = .none },
            };
        },
        .store => |s| {
            const sa = evalExpr(f, s.addr, st);
            if (sa != .normal) return sa;
            const sv = evalExpr(f, s.val, st);
            if (sv != .normal) return sv;
            const idx: usize = @as(u32, @bitCast(sa.normal.i32)) + s.offset;
            switch (s.ty) {
                .i32 => std.mem.writeInt(i32, st.mem[idx..][0..4], sv.normal.i32, .little),
                .f32 => std.mem.writeInt(u32, st.mem[idx..][0..4], @bitCast(sv.normal.f32), .little),
                .v128 => @memcpy(st.mem[idx .. idx + 16], &sv.normal.v128),
                else => {},
            }
            return .{ .normal = .none };
        },
        .memory_copy => |m| {
            const sd = evalExpr(f, m.dst, st);
            if (sd != .normal) return sd;
            const ss = evalExpr(f, m.src, st);
            if (ss != .normal) return ss;
            const sl = evalExpr(f, m.len, st);
            if (sl != .normal) return sl;
            const d: usize = @intCast(@as(u32, @bitCast(sd.normal.i32)));
            const s: usize = @intCast(@as(u32, @bitCast(ss.normal.i32)));
            const n: usize = @intCast(@as(u32, @bitCast(sl.normal.i32)));
            // Uses Zig @memmove (lowers to Wasm bulk-memory `memory.copy`!)
            std.mem.copyForwards(u8, st.mem[d .. d + n], st.mem[s .. s + n]);
            return .{ .normal = .none };
        },
        .memory_fill => |m| {
            const sd = evalExpr(f, m.dst, st);
            if (sd != .normal) return sd;
            const sv = evalExpr(f, m.val, st);
            if (sv != .normal) return sv;
            const sl = evalExpr(f, m.len, st);
            if (sl != .normal) return sl;
            const d: usize = @intCast(@as(u32, @bitCast(sd.normal.i32)));
            const v: u8 = @truncate(@as(u32, @bitCast(sv.normal.i32)));
            const n: usize = @intCast(@as(u32, @bitCast(sl.normal.i32)));
            @memset(st.mem[d .. d + n], v);
            return .{ .normal = .none };
        },
        .unary => |u| {
            const sv = evalExpr(f, u.val, st);
            if (sv != .normal) return sv;
            return switch (u.op) {
                .i32_eqz => .{ .normal = .{ .i32 = if (sv.normal.i32 == 0) 1 else 0 } },
                .i32_clz => .{ .normal = .{ .i32 = @intCast(@clz(@as(u32, @bitCast(sv.normal.i32)))) } },
                .i32_ctz => .{ .normal = .{ .i32 = @intCast(@ctz(@as(u32, @bitCast(sv.normal.i32)))) } },
                .i32_popcnt => .{ .normal = .{ .i32 = @intCast(@popCount(@as(u32, @bitCast(sv.normal.i32)))) } },
                .i32_extend8_s => .{ .normal = .{ .i32 = @as(i32, @as(i8, @truncate(sv.normal.i32))) } },
                .i32_extend16_s => .{ .normal = .{ .i32 = @as(i32, @as(i16, @truncate(sv.normal.i32))) } },
                .f32_abs => .{ .normal = .{ .f32 = @abs(sv.normal.f32) } },
                .f32_neg => .{ .normal = .{ .f32 = -sv.normal.f32 } },
            };
        },
        .binary => |b| {
            const sl = evalExpr(f, b.lhs, st);
            if (sl != .normal) return sl;
            const sr = evalExpr(f, b.rhs, st);
            if (sr != .normal) return sr;
            return switch (b.op) {
                .i32_eq => .{ .normal = .{ .i32 = if (sl.normal.i32 == sr.normal.i32) 1 else 0 } },
                .i32_ne => .{ .normal = .{ .i32 = if (sl.normal.i32 != sr.normal.i32) 1 else 0 } },
                .i32_lt_s => .{ .normal = .{ .i32 = if (sl.normal.i32 < sr.normal.i32) 1 else 0 } },
                .i32_gt_s => .{ .normal = .{ .i32 = if (sl.normal.i32 > sr.normal.i32) 1 else 0 } },
                .i32_add => .{ .normal = .{ .i32 = sl.normal.i32 +% sr.normal.i32 } },
                .i32_sub => .{ .normal = .{ .i32 = sl.normal.i32 -% sr.normal.i32 } },
                .i32_mul => .{ .normal = .{ .i32 = sl.normal.i32 *% sr.normal.i32 } },
                .i32_div_u => .{ .normal = .{ .i32 = @bitCast(@as(u32, @bitCast(sl.normal.i32)) / @as(u32, @bitCast(sr.normal.i32))) } },
                .i32_and => .{ .normal = .{ .i32 = sl.normal.i32 & sr.normal.i32 } },
                .i32_or => .{ .normal = .{ .i32 = sl.normal.i32 | sr.normal.i32 } },
                .i32_xor => .{ .normal = .{ .i32 = sl.normal.i32 ^ sr.normal.i32 } },
                .i32_shl => .{ .normal = .{ .i32 = @bitCast(@as(u32, @bitCast(sl.normal.i32)) << @as(u5, @truncate(@as(u32, @bitCast(sr.normal.i32))))) } },
                .i32_shr_u => .{ .normal = .{ .i32 = @bitCast(@as(u32, @bitCast(sl.normal.i32)) >> @as(u5, @truncate(@as(u32, @bitCast(sr.normal.i32))))) } },
                .f32_add => .{ .normal = .{ .f32 = sl.normal.f32 + sr.normal.f32 } },
                .f32_sub => .{ .normal = .{ .f32 = sl.normal.f32 - sr.normal.f32 } },
                .f32_mul => .{ .normal = .{ .f32 = sl.normal.f32 * sr.normal.f32 } },
            };
        },
        .simd_unary => |u| {
            const sv = evalExpr(f, u.val, st);
            if (sv != .normal) return sv;
            return switch (u.op) {
                .i32x4_splat => .{ .normal = .{ .v128 = @bitCast(@as(@Vector(4, i32), @splat(sv.normal.i32))) } },
                .f32x4_splat => .{ .normal = .{ .v128 = @bitCast(@as(@Vector(4, f32), @splat(sv.normal.f32))) } },
                .v128_not => .{ .normal = .{ .v128 = @bitCast(~@as(@Vector(4, i32), @bitCast(sv.normal.v128))) } },
            };
        },
        .simd_binary => |b| {
            const sl = evalExpr(f, b.lhs, st);
            if (sl != .normal) return sl;
            const sr = evalExpr(f, b.rhs, st);
            if (sr != .normal) return sr;
            const lv: @Vector(4, i32) = @bitCast(sl.normal.v128);
            const rv: @Vector(4, i32) = @bitCast(sr.normal.v128);
            const lf: @Vector(4, f32) = @bitCast(sl.normal.v128);
            const rf: @Vector(4, f32) = @bitCast(sr.normal.v128);
            const out: [16]u8 = switch (b.op) {
                .v128_and => @bitCast(lv & rv),
                .v128_or => @bitCast(lv | rv),
                .v128_xor => @bitCast(lv ^ rv),
                .i32x4_add => @bitCast(lv +% rv),
                .i32x4_sub => @bitCast(lv -% rv),
                .i32x4_mul => @bitCast(lv *% rv),
                .f32x4_add => @bitCast(lf + rf),
                .f32x4_sub => @bitCast(lf - rf),
                .f32x4_mul => @bitCast(lf * rf),
                .i8x16_swizzle => blk: {
                    var res: [16]u8 = @splat(0);
                    for (0..16) |k| {
                        const sel = sr.normal.v128[k];
                        res[k] = if (sel < 16) sl.normal.v128[sel] else 0;
                    }
                    break :blk res;
                },
            };
            return .{ .normal = .{ .v128 = out } };
        },
        .simd_shuffle => |s| {
            const sl = evalExpr(f, s.lhs, st);
            if (sl != .normal) return sl;
            const sr = evalExpr(f, s.rhs, st);
            if (sr != .normal) return sr;
            var out: [16]u8 = undefined;
            for (0..16) |k| {
                const l = s.lanes[k];
                out[k] = if (l < 16) sl.normal.v128[l] else sr.normal.v128[l - 16];
            }
            return .{ .normal = .{ .v128 = out } };
        },
        .simd_extract_i32 => |e| {
            const sv = evalExpr(f, e.val, st);
            if (sv != .normal) return sv;
            const v: @Vector(4, i32) = @bitCast(sv.normal.v128);
            const lane_val: i32 = switch (e.lane & 3) {
                0 => v[0],
                1 => v[1],
                2 => v[2],
                else => v[3],
            };
            return .{ .normal = .{ .i32 = lane_val } };
        },
        else => return .{ .normal = .none },
    }
}
