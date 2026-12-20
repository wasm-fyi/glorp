const std = @import("std");
const leb = @import("leb128.zig");
const ir = @import("ir.zig");

const ControlKind = enum {
    func_root,
    block,
    loop,
    if_then,
    if_else,
};

const ControlFrame = struct {
    kind: ControlKind,
    block_type: ir.ValType,
    stack_base: usize,
    stmts: std.ArrayListUnmanaged(ir.ExprId) = .empty,
    if_cond: ir.ExprId = ir.INVALID_EXPR,
    then_body: ir.ExprId = ir.INVALID_EXPR,
};

fn popStack(stack: *std.ArrayListUnmanaged(ir.ExprId)) !ir.ExprId {
    if (stack.items.len == 0) return error.StackUnderflow;
    return stack.pop().?;
}

fn flushStackToStmts(
    alloc: std.mem.Allocator,
    stack: *std.ArrayListUnmanaged(ir.ExprId),
    frame: *ControlFrame,
    keep_top: usize,
) !void {
    if (stack.items.len > frame.stack_base + keep_top) {
        const end = stack.items.len - keep_top;
        for (stack.items[frame.stack_base..end]) |eid| {
            try frame.stmts.append(alloc, eid);
        }
        // Shift kept top values down to stack_base
        var k: usize = 0;
        while (k < keep_top) : (k += 1) {
            stack.items[frame.stack_base + k] = stack.items[end + k];
        }
        stack.items.len = frame.stack_base + keep_top;
    }
}

pub fn decodeModule(alloc: std.mem.Allocator, bytes: []const u8) !ir.Module {
    var r = leb.Reader.init(bytes);
    const magic = try r.readBytes(4);
    if (!std.mem.eql(u8, magic, "\x00asm")) return error.BadMagic;
    const ver = try r.readBytes(4);
    if (!std.mem.eql(u8, ver, "\x01\x00\x00\x00")) return error.BadVersion;

    var mod = ir.Module{};
    var func_type_indices: std.ArrayListUnmanaged(u32) = .empty;

    while (r.remaining() > 0) {
        const sec_id = try r.readByte();
        const sec_len = try r.readU32();
        const sec_bytes = try r.readBytes(sec_len);
        var sr = leb.Reader.init(sec_bytes);

        switch (sec_id) {
            1 => { // Type section
                const count = try sr.readU32();
                var i: u32 = 0;
                while (i < count) : (i += 1) {
                    const form = try sr.readByte();
                    if (form != 0x60) return error.BadFuncType;
                    var ft = ir.FuncType{};
                    const np = try sr.readU32();
                    var p: u32 = 0;
                    while (p < np) : (p += 1) {
                        try ft.params.append(alloc, try ir.ValType.fromByte(try sr.readByte()));
                    }
                    const nr = try sr.readU32();
                    var res: u32 = 0;
                    while (res < nr) : (res += 1) {
                        try ft.results.append(alloc, try ir.ValType.fromByte(try sr.readByte()));
                    }
                    try mod.types.append(alloc, ft);
                }
            },
            3 => { // Function section
                const count = try sr.readU32();
                var i: u32 = 0;
                while (i < count) : (i += 1) {
                    try func_type_indices.append(alloc, try sr.readU32());
                }
            },
            5 => { // Memory section
                const count = try sr.readU32();
                if (count > 0) {
                    mod.has_memory = true;
                    const flags = try sr.readByte();
                    mod.mem_min_pages = try sr.readU32();
                    if ((flags & 1) != 0) _ = try sr.readU32();
                }
            },
            6 => { // Global section
                const count = try sr.readU32();
                var i: u32 = 0;
                while (i < count) : (i += 1) {
                    const ty = try ir.ValType.fromByte(try sr.readByte());
                    const mut = (try sr.readByte()) != 0;
                    const init_op = try sr.readByte();
                    var init_val: i32 = 0;
                    if (init_op == 0x41) {
                        init_val = try sr.readI32();
                    }
                    const end_op = try sr.readByte();
                    if (end_op != 0x0b) return error.BadGlobalInit;
                    try mod.globals.append(alloc, .{ .ty = ty, .mutable = mut, .init_i32 = init_val });
                }
            },
            7 => { // Export section
                const count = try sr.readU32();
                var i: u32 = 0;
                while (i < count) : (i += 1) {
                    const nlen = try sr.readU32();
                    const name = try sr.readBytes(nlen);
                    const kind = try sr.readByte();
                    const idx = try sr.readU32();
                    try mod.exports.append(alloc, .{ .name = name, .kind = kind, .idx = idx });
                }
            },
            10 => { // Code section
                const count = try sr.readU32();
                var fi: u32 = 0;
                while (fi < count) : (fi += 1) {
                    const body_size = try sr.readU32();
                    const body_bytes = try sr.readBytes(body_size);
                    var func = ir.Function{
                        .type_idx = func_type_indices.items[fi],
                    };
                    try decodeFuncBody(alloc, &mod, &func, body_bytes);
                    try mod.funcs.append(alloc, func);
                }
            },
            11 => { // Data section
                const count = try sr.readU32();
                var i: u32 = 0;
                while (i < count) : (i += 1) {
                    const mode = try sr.readU32();
                    if (mode == 0) {
                        const op = try sr.readByte();
                        var off: u32 = 0;
                        if (op == 0x41) off = @bitCast(try sr.readI32());
                        _ = try sr.readByte(); // 0x0b
                        const dlen = try sr.readU32();
                        const dbytes = try sr.readBytes(dlen);
                        try mod.data_segs.append(alloc, .{ .offset = off, .bytes = dbytes });
                    }
                }
            },
            else => {}, // ignore custom/unknown sections
        }
    }

    return mod;
}

fn decodeFuncBody(
    alloc: std.mem.Allocator,
    mod: *const ir.Module,
    func: *ir.Function,
    body_bytes: []const u8,
) !void {
    var r = leb.Reader.init(body_bytes);
    const local_groups = try r.readU32();
    var g: u32 = 0;
    while (g < local_groups) : (g += 1) {
        const cnt = try r.readU32();
        const vt = try ir.ValType.fromByte(try r.readByte());
        var c: u32 = 0;
        while (c < cnt) : (c += 1) {
            try func.locals.append(alloc, vt);
        }
    }

    const ft = &mod.types.items[func.type_idx];
    const ret_ty: ir.ValType = if (ft.results.items.len > 0) ft.results.items[0] else .void_t;

    var stack: std.ArrayListUnmanaged(ir.ExprId) = .empty;
    var frames: std.ArrayListUnmanaged(ControlFrame) = .empty;
    try frames.append(alloc, .{
        .kind = .func_root,
        .block_type = ret_ty,
        .stack_base = 0,
    });

    while (r.remaining() > 0) {
        const op = try r.readByte();
        const cur = &frames.items[frames.items.len - 1];

        switch (op) {
            0x00 => { // unreachable
                try flushStackToStmts(alloc, &stack, cur, 0);
                try cur.stmts.append(alloc, try func.addExpr(alloc, .unreachable_op));
            },
            0x01 => { // nop
                try cur.stmts.append(alloc, try func.addExpr(alloc, .nop));
            },
            0x02 => { // block
                const bt = try ir.ValType.fromByte(try r.readByte());
                try frames.append(alloc, .{
                    .kind = .block,
                    .block_type = bt,
                    .stack_base = stack.items.len,
                });
            },
            0x03 => { // loop
                const bt = try ir.ValType.fromByte(try r.readByte());
                try frames.append(alloc, .{
                    .kind = .loop,
                    .block_type = bt,
                    .stack_base = stack.items.len,
                });
            },
            0x04 => { // if
                const bt = try ir.ValType.fromByte(try r.readByte());
                const cond = try popStack(&stack);
                try frames.append(alloc, .{
                    .kind = .if_then,
                    .block_type = bt,
                    .stack_base = stack.items.len,
                    .if_cond = cond,
                });
            },
            0x05 => { // else
                if (cur.kind != .if_then) return error.UnexpectedElse;
                if (cur.block_type != .void_t and stack.items.len > cur.stack_base) {
                    const res = try popStack(&stack);
                    try flushStackToStmts(alloc, &stack, cur, 0);
                    try cur.stmts.append(alloc, res);
                } else {
                    try flushStackToStmts(alloc, &stack, cur, 0);
                }
                cur.then_body = try func.addExpr(alloc, .{ .block = .{
                    .block_type = cur.block_type,
                    .items = cur.stmts,
                } });
                cur.stmts = .empty;
                cur.kind = .if_else;
                stack.items.len = cur.stack_base;
            },
            0x0b => { // end
                var done = frames.pop().?;
                const produces = done.block_type != .void_t;
                if (produces and stack.items.len > done.stack_base) {
                    const val = try popStack(&stack);
                    try flushStackToStmts(alloc, &stack, &done, 0);
                    try done.stmts.append(alloc, val);
                } else {
                    try flushStackToStmts(alloc, &stack, &done, 0);
                }
                stack.items.len = done.stack_base;

                const expr_id = switch (done.kind) {
                    .func_root => blk: {
                        const root = try func.addExpr(alloc, .{ .block = .{
                            .block_type = done.block_type,
                            .items = done.stmts,
                        } });
                        func.body = root;
                        break :blk root;
                    },
                    .block => try func.addExpr(alloc, .{ .block = .{
                        .block_type = done.block_type,
                        .items = done.stmts,
                    } }),
                    .loop => try func.addExpr(alloc, .{ .loop = .{
                        .block_type = done.block_type,
                        .items = done.stmts,
                    } }),
                    .if_then => blk: {
                        const tb = try func.addExpr(alloc, .{ .block = .{
                            .block_type = done.block_type,
                            .items = done.stmts,
                        } });
                        break :blk try func.addExpr(alloc, .{ .if_op = .{
                            .block_type = done.block_type,
                            .cond = done.if_cond,
                            .then_body = tb,
                            .else_body = ir.INVALID_EXPR,
                        } });
                    },
                    .if_else => blk: {
                        const eb = try func.addExpr(alloc, .{ .block = .{
                            .block_type = done.block_type,
                            .items = done.stmts,
                        } });
                        break :blk try func.addExpr(alloc, .{ .if_op = .{
                            .block_type = done.block_type,
                            .cond = done.if_cond,
                            .then_body = done.then_body,
                            .else_body = eb,
                        } });
                    },
                };

                if (frames.items.len == 0) break;
                const parent = &frames.items[frames.items.len - 1];
                if (produces) {
                    try stack.append(alloc, expr_id);
                } else {
                    try flushStackToStmts(alloc, &stack, parent, 0);
                    try parent.stmts.append(alloc, expr_id);
                }
            },
            0x0c => { // br
                const depth = try r.readU32();
                try flushStackToStmts(alloc, &stack, cur, 0);
                try cur.stmts.append(alloc, try func.addExpr(alloc, .{ .br = depth }));
            },
            0x0d => { // br_if
                const depth = try r.readU32();
                const cond = try popStack(&stack);
                try flushStackToStmts(alloc, &stack, cur, 0);
                try cur.stmts.append(alloc, try func.addExpr(alloc, .{ .br_if = .{ .depth = depth, .cond = cond } }));
            },
            0x0f => { // return
                const val = if (ret_ty != .void_t and stack.items.len > cur.stack_base)
                    try popStack(&stack)
                else
                    ir.INVALID_EXPR;
                try flushStackToStmts(alloc, &stack, cur, 0);
                try cur.stmts.append(alloc, try func.addExpr(alloc, .{ .return_op = val }));
            },
            0x10 => { // call
                const fidx = try r.readU32();
                const callee_ty_idx = if (fidx < mod.funcs.items.len) mod.funcs.items[fidx].type_idx else 0;
                const cft = &mod.types.items[callee_ty_idx];
                var args: std.ArrayListUnmanaged(ir.ExprId) = .empty;
                try args.resize(alloc, cft.params.items.len);
                var k: usize = cft.params.items.len;
                while (k > 0) {
                    k -= 1;
                    args.items[k] = try popStack(&stack);
                }
                const c_res: ir.ValType = if (cft.results.items.len > 0) cft.results.items[0] else .void_t;
                const call_id = try func.addExpr(alloc, .{ .call = .{
                    .func_idx = fidx,
                    .args = args,
                    .result_ty = c_res,
                } });
                if (c_res == .void_t) {
                    try cur.stmts.append(alloc, call_id);
                } else {
                    try stack.append(alloc, call_id);
                }
            },
            0x1a => { // drop
                const v = try popStack(&stack);
                try cur.stmts.append(alloc, try func.addExpr(alloc, .{ .drop = v }));
            },
            0x1b => { // select
                const cond = try popStack(&stack);
                const if_false = try popStack(&stack);
                const if_true = try popStack(&stack);
                try stack.append(alloc, try func.addExpr(alloc, .{ .select = .{
                    .cond = cond,
                    .if_true = if_true,
                    .if_false = if_false,
                } }));
            },
            0x20 => { // local.get
                const idx = try r.readU32();
                const ty = func.localType(mod, idx);
                try stack.append(alloc, try func.addExpr(alloc, .{ .local_get = .{ .idx = idx, .ty = ty } }));
            },
            0x21 => { // local.set
                const idx = try r.readU32();
                const val = try popStack(&stack);
                try flushStackToStmts(alloc, &stack, cur, 0);
                try cur.stmts.append(alloc, try func.addExpr(alloc, .{ .local_set = .{ .idx = idx, .val = val } }));
            },
            0x22 => { // local.tee
                const idx = try r.readU32();
                const val = try popStack(&stack);
                const ty = func.localType(mod, idx);
                try stack.append(alloc, try func.addExpr(alloc, .{ .local_tee = .{ .idx = idx, .val = val, .ty = ty } }));
            },
            0x23 => { // global.get
                const idx = try r.readU32();
                const ty = if (idx < mod.globals.items.len) mod.globals.items[idx].ty else .i32;
                try stack.append(alloc, try func.addExpr(alloc, .{ .global_get = .{ .idx = idx, .ty = ty } }));
            },
            0x24 => { // global.set
                const idx = try r.readU32();
                const val = try popStack(&stack);
                try flushStackToStmts(alloc, &stack, cur, 0);
                try cur.stmts.append(alloc, try func.addExpr(alloc, .{ .global_set = .{ .idx = idx, .val = val } }));
            },
            0x28, 0x2a => { // i32.load / f32.load
                const al = try r.readU32();
                const off = try r.readU32();
                const addr = try popStack(&stack);
                const ty: ir.ValType = if (op == 0x28) .i32 else .f32;
                try stack.append(alloc, try func.addExpr(alloc, .{ .load = .{
                    .ty = ty,
                    .align_log2 = al,
                    .offset = off,
                    .addr = addr,
                } }));
            },
            0x36, 0x38 => { // i32.store / f32.store
                const al = try r.readU32();
                const off = try r.readU32();
                const val = try popStack(&stack);
                const addr = try popStack(&stack);
                const ty: ir.ValType = if (op == 0x36) .i32 else .f32;
                try flushStackToStmts(alloc, &stack, cur, 0);
                try cur.stmts.append(alloc, try func.addExpr(alloc, .{ .store = .{
                    .ty = ty,
                    .align_log2 = al,
                    .offset = off,
                    .addr = addr,
                    .val = val,
                } }));
            },
            0x41 => try stack.append(alloc, try func.addExpr(alloc, .{ .const_i32 = try r.readI32() })),
            0x42 => try stack.append(alloc, try func.addExpr(alloc, .{ .const_i64 = try r.readI64() })),
            0x43 => try stack.append(alloc, try func.addExpr(alloc, .{ .const_f32 = try r.readF32() })),
            // Scalar Unary
            0x45, 0x67, 0x68, 0x69, 0x8b, 0x8c, 0xc0, 0xc1 => {
                const v = try popStack(&stack);
                try stack.append(alloc, try func.addExpr(alloc, .{ .unary = .{
                    .op = @enumFromInt(op),
                    .val = v,
                } }));
            },
            // Scalar Binary
            0x46, 0x47, 0x48, 0x4a, 0x6a, 0x6b, 0x6c, 0x6e, 0x71, 0x72, 0x73, 0x74, 0x76, 0x92, 0x93, 0x94 => {
                const rhs = try popStack(&stack);
                const lhs = try popStack(&stack);
                try stack.append(alloc, try func.addExpr(alloc, .{ .binary = .{
                    .op = @enumFromInt(op),
                    .lhs = lhs,
                    .rhs = rhs,
                } }));
            },
            0xfc => { // Bulk memory prefix
                const sub = try r.readU32();
                if (sub == 0x0a) { // memory.copy
                    _ = try r.readByte();
                    _ = try r.readByte();
                    const len = try popStack(&stack);
                    const src = try popStack(&stack);
                    const dst = try popStack(&stack);
                    try flushStackToStmts(alloc, &stack, cur, 0);
                    try cur.stmts.append(alloc, try func.addExpr(alloc, .{ .memory_copy = .{
                        .dst = dst,
                        .src = src,
                        .len = len,
                    } }));
                } else if (sub == 0x0b) { // memory.fill
                    _ = try r.readByte();
                    const len = try popStack(&stack);
                    const val = try popStack(&stack);
                    const dst = try popStack(&stack);
                    try flushStackToStmts(alloc, &stack, cur, 0);
                    try cur.stmts.append(alloc, try func.addExpr(alloc, .{ .memory_fill = .{
                        .dst = dst,
                        .val = val,
                        .len = len,
                    } }));
                } else {
                    return error.UnsupportedFcOpcode;
                }
            },
            0xfd => { // SIMD128 prefix
                const sub = try r.readU32();
                switch (sub) {
                    0x00 => { // v128.load
                        const al = try r.readU32();
                        const off = try r.readU32();
                        const addr = try popStack(&stack);
                        try stack.append(alloc, try func.addExpr(alloc, .{ .load = .{
                            .ty = .v128,
                            .align_log2 = al,
                            .offset = off,
                            .addr = addr,
                        } }));
                    },
                    0x0b => { // v128.store
                        const al = try r.readU32();
                        const off = try r.readU32();
                        const val = try popStack(&stack);
                        const addr = try popStack(&stack);
                        try flushStackToStmts(alloc, &stack, cur, 0);
                        try cur.stmts.append(alloc, try func.addExpr(alloc, .{ .store = .{
                            .ty = .v128,
                            .align_log2 = al,
                            .offset = off,
                            .addr = addr,
                            .val = val,
                        } }));
                    },
                    0x0c => { // v128.const
                        const imm = try r.readV128();
                        try stack.append(alloc, try func.addExpr(alloc, .{ .const_v128 = imm }));
                    },
                    0x0d => { // i8x16.shuffle
                        const lanes = try r.readV128();
                        const rhs = try popStack(&stack);
                        const lhs = try popStack(&stack);
                        try stack.append(alloc, try func.addExpr(alloc, .{ .simd_shuffle = .{
                            .lanes = lanes,
                            .lhs = lhs,
                            .rhs = rhs,
                        } }));
                    },
                    0x1b => { // i32x4.extract_lane
                        const lane = try r.readByte();
                        const val = try popStack(&stack);
                        try stack.append(alloc, try func.addExpr(alloc, .{ .simd_extract_i32 = .{
                            .lane = lane,
                            .val = val,
                        } }));
                    },
                    0x11, 0x13, 0x4d => { // splat / v128.not
                        const val = try popStack(&stack);
                        try stack.append(alloc, try func.addExpr(alloc, .{ .simd_unary = .{
                            .op = @enumFromInt(sub),
                            .val = val,
                        } }));
                    },
                    0x0e, 0x4e, 0x50, 0x51, 0xae, 0xb1, 0xb5, 0xe4, 0xe5, 0xe6 => {
                        const rhs = try popStack(&stack);
                        const lhs = try popStack(&stack);
                        try stack.append(alloc, try func.addExpr(alloc, .{ .simd_binary = .{
                            .op = @enumFromInt(sub),
                            .lhs = lhs,
                            .rhs = rhs,
                        } }));
                    },
                    else => return error.UnsupportedSimdOpcode,
                }
            },
            else => return error.UnsupportedOpcode,
        }
    }
}
