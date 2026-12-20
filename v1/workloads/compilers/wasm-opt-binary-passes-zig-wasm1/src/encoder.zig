const std = @import("std");
const leb = @import("leb128.zig");
const ir = @import("ir.zig");

pub fn encodeModule(alloc: std.mem.Allocator, mod: *const ir.Module) ![]u8 {
    var out = leb.Writer.init(alloc);
    try out.writeBytes("\x00asm\x01\x00\x00\x00");

    // Section 1: Type
    if (mod.types.items.len > 0) {
        var sec = leb.Writer.init(alloc);
        try sec.writeU32(@intCast(mod.types.items.len));
        for (mod.types.items) |ft| {
            try sec.writeByte(0x60);
            try sec.writeU32(@intCast(ft.params.items.len));
            for (ft.params.items) |p| try sec.writeByte(@intFromEnum(p));
            try sec.writeU32(@intCast(ft.results.items.len));
            for (ft.results.items) |res| try sec.writeByte(@intFromEnum(res));
        }
        try out.writeSection(1, sec.buf.items);
    }

    // Section 3: Function
    if (mod.funcs.items.len > 0) {
        var sec = leb.Writer.init(alloc);
        try sec.writeU32(@intCast(mod.funcs.items.len));
        for (mod.funcs.items) |f| {
            try sec.writeU32(f.type_idx);
        }
        try out.writeSection(3, sec.buf.items);
    }

    // Section 5: Memory
    if (mod.has_memory) {
        var sec = leb.Writer.init(alloc);
        try sec.writeU32(1);
        try sec.writeByte(0x00);
        try sec.writeU32(mod.mem_min_pages);
        try out.writeSection(5, sec.buf.items);
    }

    // Section 6: Global
    if (mod.globals.items.len > 0) {
        var sec = leb.Writer.init(alloc);
        try sec.writeU32(@intCast(mod.globals.items.len));
        for (mod.globals.items) |g| {
            try sec.writeByte(@intFromEnum(g.ty));
            try sec.writeByte(if (g.mutable) 1 else 0);
            try sec.writeByte(0x41);
            try sec.writeI32(g.init_i32);
            try sec.writeByte(0x0b);
        }
        try out.writeSection(6, sec.buf.items);
    }

    // Section 7: Export
    if (mod.exports.items.len > 0) {
        var sec = leb.Writer.init(alloc);
        try sec.writeU32(@intCast(mod.exports.items.len));
        for (mod.exports.items) |e| {
            try sec.writeU32(@intCast(e.name.len));
            try sec.writeBytes(e.name);
            try sec.writeByte(e.kind);
            try sec.writeU32(e.idx);
        }
        try out.writeSection(7, sec.buf.items);
    }

    // Section 10: Code
    if (mod.funcs.items.len > 0) {
        var sec = leb.Writer.init(alloc);
        try sec.writeU32(@intCast(mod.funcs.items.len));
        for (mod.funcs.items) |*f| {
            var body = leb.Writer.init(alloc);
            // Run-length encode locals
            var run_counts: std.ArrayListUnmanaged(u32) = .empty;
            var run_types: std.ArrayListUnmanaged(ir.ValType) = .empty;
            for (f.locals.items) |lt| {
                if (run_types.items.len > 0 and run_types.items[run_types.items.len - 1] == lt) {
                    run_counts.items[run_counts.items.len - 1] += 1;
                } else {
                    try run_counts.append(alloc, 1);
                    try run_types.append(alloc, lt);
                }
            }
            try body.writeU32(@intCast(run_counts.items.len));
            for (run_counts.items, run_types.items) |cnt, lt| {
                try body.writeU32(cnt);
                try body.writeByte(@intFromEnum(lt));
            }
            if (f.body != ir.INVALID_EXPR) {
                try emitRootExpr(&body, f, f.body);
            }
            try body.writeByte(0x0b); // end function
            try sec.writeU32(@intCast(body.buf.items.len));
            try sec.writeBytes(body.buf.items);
        }
        try out.writeSection(10, sec.buf.items);
    }

    // Section 11: Data
    if (mod.data_segs.items.len > 0) {
        var sec = leb.Writer.init(alloc);
        try sec.writeU32(@intCast(mod.data_segs.items.len));
        for (mod.data_segs.items) |d| {
            try sec.writeU32(0);
            try sec.writeByte(0x41);
            try sec.writeI32(@bitCast(d.offset));
            try sec.writeByte(0x0b);
            try sec.writeU32(@intCast(d.bytes.len));
            try sec.writeBytes(d.bytes);
        }
        try out.writeSection(11, sec.buf.items);
    }

    return out.buf.items;
}

fn emitRootExpr(w: *leb.Writer, f: *const ir.Function, id: ir.ExprId) !void {
    switch (f.arena.items[id]) {
        .block => |b| {
            for (b.items.items) |child| {
                try emitExpr(w, f, child);
            }
        },
        else => try emitExpr(w, f, id),
    }
}

fn emitExpr(w: *leb.Writer, f: *const ir.Function, id: ir.ExprId) anyerror!void {
    if (id == ir.INVALID_EXPR) return;
    switch (f.arena.items[id]) {
        .nop => try w.writeByte(0x01),
        .unreachable_op => try w.writeByte(0x00),
        .block => |b| {
            try w.writeByte(0x02);
            try w.writeByte(@intFromEnum(b.block_type));
            for (b.items.items) |child| try emitExpr(w, f, child);
            try w.writeByte(0x0b);
        },
        .loop => |l| {
            try w.writeByte(0x03);
            try w.writeByte(@intFromEnum(l.block_type));
            for (l.items.items) |child| try emitExpr(w, f, child);
            try w.writeByte(0x0b);
        },
        .if_op => |i| {
            try emitExpr(w, f, i.cond);
            try w.writeByte(0x04);
            try w.writeByte(@intFromEnum(i.block_type));
            try emitRootExpr(w, f, i.then_body);
            if (i.else_body != ir.INVALID_EXPR) {
                try w.writeByte(0x05);
                try emitRootExpr(w, f, i.else_body);
            }
            try w.writeByte(0x0b);
        },
        .br => |d| {
            try w.writeByte(0x0c);
            try w.writeU32(d);
        },
        .br_if => |b| {
            try emitExpr(w, f, b.cond);
            try w.writeByte(0x0d);
            try w.writeU32(b.depth);
        },
        .return_op => |v| {
            if (v != ir.INVALID_EXPR) try emitExpr(w, f, v);
            try w.writeByte(0x0f);
        },
        .call => |c| {
            for (c.args.items) |a| try emitExpr(w, f, a);
            try w.writeByte(0x10);
            try w.writeU32(c.func_idx);
        },
        .drop => |v| {
            try emitExpr(w, f, v);
            try w.writeByte(0x1a);
        },
        .select => |s| {
            try emitExpr(w, f, s.if_true);
            try emitExpr(w, f, s.if_false);
            try emitExpr(w, f, s.cond);
            try w.writeByte(0x1b);
        },
        .local_get => |g| {
            try w.writeByte(0x20);
            try w.writeU32(g.idx);
        },
        .local_set => |s| {
            try emitExpr(w, f, s.val);
            try w.writeByte(0x21);
            try w.writeU32(s.idx);
        },
        .local_tee => |t| {
            try emitExpr(w, f, t.val);
            try w.writeByte(0x22);
            try w.writeU32(t.idx);
        },
        .global_get => |g| {
            try w.writeByte(0x23);
            try w.writeU32(g.idx);
        },
        .global_set => |s| {
            try emitExpr(w, f, s.val);
            try w.writeByte(0x24);
            try w.writeU32(s.idx);
        },
        .load => |l| {
            try emitExpr(w, f, l.addr);
            switch (l.ty) {
                .i32 => try w.writeByte(0x28),
                .f32 => try w.writeByte(0x2a),
                .v128 => {
                    try w.writeByte(0xfd);
                    try w.writeU32(0x00);
                },
                else => try w.writeByte(0x28),
            }
            try w.writeU32(l.align_log2);
            try w.writeU32(l.offset);
        },
        .store => |s| {
            try emitExpr(w, f, s.addr);
            try emitExpr(w, f, s.val);
            switch (s.ty) {
                .i32 => try w.writeByte(0x36),
                .f32 => try w.writeByte(0x38),
                .v128 => {
                    try w.writeByte(0xfd);
                    try w.writeU32(0x0b);
                },
                else => try w.writeByte(0x36),
            }
            try w.writeU32(s.align_log2);
            try w.writeU32(s.offset);
        },
        .memory_copy => |m| {
            try emitExpr(w, f, m.dst);
            try emitExpr(w, f, m.src);
            try emitExpr(w, f, m.len);
            try w.writeByte(0xfc);
            try w.writeU32(0x0a);
            try w.writeByte(0x00);
            try w.writeByte(0x00);
        },
        .memory_fill => |m| {
            try emitExpr(w, f, m.dst);
            try emitExpr(w, f, m.val);
            try emitExpr(w, f, m.len);
            try w.writeByte(0xfc);
            try w.writeU32(0x0b);
            try w.writeByte(0x00);
        },
        .const_i32 => |c| {
            try w.writeByte(0x41);
            try w.writeI32(c);
        },
        .const_i64 => |c| {
            try w.writeByte(0x42);
            try w.writeI64(c);
        },
        .const_f32 => |c| {
            try w.writeByte(0x43);
            try w.writeF32(c);
        },
        .const_v128 => |c| {
            try w.writeByte(0xfd);
            try w.writeU32(0x0c);
            try w.writeV128(c);
        },
        .unary => |u| {
            try emitExpr(w, f, u.val);
            try w.writeByte(@intFromEnum(u.op));
        },
        .binary => |b| {
            try emitExpr(w, f, b.lhs);
            try emitExpr(w, f, b.rhs);
            try w.writeByte(@intFromEnum(b.op));
        },
        .simd_unary => |u| {
            try emitExpr(w, f, u.val);
            try w.writeByte(0xfd);
            try w.writeU32(@intFromEnum(u.op));
        },
        .simd_binary => |b| {
            try emitExpr(w, f, b.lhs);
            try emitExpr(w, f, b.rhs);
            try w.writeByte(0xfd);
            try w.writeU32(@intFromEnum(b.op));
        },
        .simd_shuffle => |s| {
            try emitExpr(w, f, s.lhs);
            try emitExpr(w, f, s.rhs);
            try w.writeByte(0xfd);
            try w.writeU32(0x0d);
            try w.writeV128(s.lanes);
        },
        .simd_extract_i32 => |e| {
            try emitExpr(w, f, e.val);
            try w.writeByte(0xfd);
            try w.writeU32(0x1b);
            try w.writeByte(e.lane);
        },
    }
}
