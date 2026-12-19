const std = @import("std");

pub const ValType = enum(u8) {
    i32 = 0x7F,
    i64 = 0x7E,
    f32 = 0x7D,
    f64 = 0x7C,
    v128 = 0x7B,
    funcref = 0x70,
    externref = 0x6F,
};

pub const FuncType = struct {
    params: []ValType,
    results: []ValType,
};

pub const BlockType = union(enum) {
    empty,
    val: ValType,
    type_idx: u32,
};

pub const MemArg = struct {
    align_log2: u32,
    offset: u32,
};

pub const Insn = struct {
    opcode: u8,
    sub_opcode: u32 = 0,
    imm_i32: i32 = 0,
    imm_u32: u32 = 0,
    mem: MemArg = .{ .align_log2 = 0, .offset = 0 },
    block_type: BlockType = .empty,
    br_targets: []u32 = &.{},
    mem_idx0: u8 = 0,
    mem_idx1: u8 = 0,
};

pub const LocalDecl = struct {
    count: u32,
    val_type: ValType,
};

pub const FuncBody = struct {
    type_idx: u32,
    locals: []LocalDecl,
    insns: []Insn,
};

pub const ExportEntry = struct {
    name: []const u8,
    kind: u8,
    index: u32,
};

pub const DataSeg = struct {
    passive: bool,
    mem_idx: u32,
    offset_i32: i32,
    bytes: []const u8,
};

pub const Module = struct {
    types: []FuncType,
    funcs: []FuncBody,
    mem_initial_pages: u32,
    mem_max_pages: ?u32,
    exports: []ExportEntry,
    data_segs: []DataSeg,
};

pub const Reader = struct {
    data: []const u8,
    pos: usize = 0,

    pub fn readByte(self: *Reader) !u8 {
        if (self.pos >= self.data.len) return error.UnexpectedEof;
        const b = self.data[self.pos];
        self.pos += 1;
        return b;
    }

    pub fn readBytes(self: *Reader, n: usize) ![]const u8 {
        if (self.pos + n > self.data.len) return error.UnexpectedEof;
        const s = self.data[self.pos .. self.pos + n];
        self.pos += n;
        return s;
    }

    pub fn readUleb(self: *Reader) !u32 {
        var res: u32 = 0;
        var shift: u5 = 0;
        while (true) {
            const b = try self.readByte();
            res |= @as(u32, b & 0x7F) << shift;
            if ((b & 0x80) == 0) break;
            if (shift >= 28) return error.LebOverflow;
            shift += 7;
        }
        return res;
    }

    pub fn readSleb32(self: *Reader) !i32 {
        var res: i32 = 0;
        var shift: u6 = 0;
        var b: u8 = 0;
        while (true) {
            b = try self.readByte();
            res |= @as(i32, @intCast(b & 0x7F)) << @intCast(shift);
            shift += 7;
            if ((b & 0x80) == 0) break;
            if (shift >= 35) return error.LebOverflow;
        }
        if (shift < 32 and (b & 0x40) != 0) {
            res |= @as(i32, -1) << @intCast(shift);
        }
        return res;
    }

    pub fn readSleb64(self: *Reader) !i64 {
        var res: i64 = 0;
        var shift: u7 = 0;
        var b: u8 = 0;
        while (true) {
            b = try self.readByte();
            res |= @as(i64, @intCast(b & 0x7F)) << @intCast(shift);
            shift += 7;
            if ((b & 0x80) == 0) break;
            if (shift >= 70) return error.LebOverflow;
        }
        if (shift < 64 and (b & 0x40) != 0) {
            res |= @as(i64, -1) << @intCast(shift);
        }
        return res;
    }
};

pub const Writer = struct {
    list: std.ArrayListUnmanaged(u8) = .empty,
    alloc: std.mem.Allocator,

    pub fn init(alloc: std.mem.Allocator) Writer {
        return .{ .list = .empty, .alloc = alloc };
    }

    pub fn writeByte(self: *Writer, b: u8) !void {
        try self.list.append(self.alloc, b);
    }

    pub fn writeBytes(self: *Writer, bytes: []const u8) !void {
        try self.list.appendSlice(self.alloc, bytes);
    }

    pub fn writeUleb(self: *Writer, val: u32) !void {
        var v = val;
        while (true) {
            var b: u8 = @intCast(v & 0x7F);
            v >>= 7;
            if (v != 0) b |= 0x80;
            try self.writeByte(b);
            if (v == 0) break;
        }
    }

    pub fn writeSleb32(self: *Writer, val: i32) !void {
        var v = val;
        while (true) {
            var b: u8 = @intCast(v & 0x7F);
            v >>= 7;
            const sign = (b & 0x40) != 0;
            const done = (v == 0 and !sign) or (v == -1 and sign);
            if (!done) b |= 0x80;
            try self.writeByte(b);
            if (done) break;
        }
    }

    pub fn toOwnedSlice(self: *Writer) ![]u8 {
        return self.list.toOwnedSlice(self.alloc);
    }
};

fn decodeBlockType(r: *Reader) !BlockType {
    const peek = r.data[r.pos];
    if (peek == 0x40) {
        r.pos += 1;
        return .empty;
    }
    if (peek >= 0x6F and peek <= 0x7F) {
        r.pos += 1;
        return .{ .val = @enumFromInt(peek) };
    }
    const idx = try r.readSleb64();
    return .{ .type_idx = @intCast(idx) };
}

fn decodeInsns(alloc: std.mem.Allocator, r: *Reader, end_pos: usize) ![]Insn {
    var insns: std.ArrayListUnmanaged(Insn) = .empty;
    var depth: i32 = 1;
    while (r.pos < end_pos and depth > 0) {
        const op = try r.readByte();
        var insn = Insn{ .opcode = op };
        switch (op) {
            0x02, 0x03, 0x04 => { // block, loop, if
                insn.block_type = try decodeBlockType(r);
                depth += 1;
            },
            0x05 => {}, // else
            0x0B => { // end
                depth -= 1;
            },
            0x0C, 0x0D, 0x10, 0x20, 0x21, 0x22, 0x23, 0x24 => {
                insn.imm_u32 = try r.readUleb();
            },
            0x0E => { // br_table
                const cnt = try r.readUleb();
                const targets = try alloc.alloc(u32, cnt + 1);
                var i: usize = 0;
                while (i <= cnt) : (i += 1) {
                    targets[i] = try r.readUleb();
                }
                insn.br_targets = targets;
            },
            0x41 => {
                insn.imm_i32 = try r.readSleb32();
            },
            0x28, 0x2C, 0x2D, 0x2E, 0x2F, 0x36, 0x3A, 0x3B => {
                insn.mem.align_log2 = try r.readUleb();
                insn.mem.offset = try r.readUleb();
            },
            0x3F, 0x40 => {
                insn.mem_idx0 = try r.readByte();
            },
            0xFC => {
                const sub = try r.readUleb();
                insn.sub_opcode = sub;
                switch (sub) {
                    8 => { // memory.init
                        insn.imm_u32 = try r.readUleb();
                        insn.mem_idx0 = try r.readByte();
                    },
                    9 => { // data.drop
                        insn.imm_u32 = try r.readUleb();
                    },
                    10 => { // memory.copy
                        insn.mem_idx0 = try r.readByte();
                        insn.mem_idx1 = try r.readByte();
                    },
                    11 => { // memory.fill
                        insn.mem_idx0 = try r.readByte();
                    },
                    else => {},
                }
            },
            else => {},
        }
        try insns.append(alloc, insn);
    }
    return insns.toOwnedSlice(alloc);
}

pub fn decodeModule(alloc: std.mem.Allocator, bytes: []const u8) !Module {
    var r = Reader{ .data = bytes };
    const magic = try r.readBytes(8);
    if (!std.mem.eql(u8, magic[0..4], "\x00asm")) return error.BadMagic;

    var types: []FuncType = &.{};
    var type_idxs: []u32 = &.{};
    var funcs: std.ArrayListUnmanaged(FuncBody) = .empty;
    var mem_initial: u32 = 1;
    var mem_max: ?u32 = null;
    var exports: []ExportEntry = &.{};
    var data_segs: []DataSeg = &.{};

    while (r.pos < r.data.len) {
        const sec_id = try r.readByte();
        const sec_len = try r.readUleb();
        const sec_end = r.pos + sec_len;

        switch (sec_id) {
            1 => { // Type
                const cnt = try r.readUleb();
                types = try alloc.alloc(FuncType, cnt);
                for (types) |*ft| {
                    const form = try r.readByte();
                    if (form != 0x60) return error.BadFuncType;
                    const np = try r.readUleb();
                    const params = try alloc.alloc(ValType, np);
                    for (params) |*p| p.* = @enumFromInt(try r.readByte());
                    const nr = try r.readUleb();
                    const results = try alloc.alloc(ValType, nr);
                    for (results) |*res| res.* = @enumFromInt(try r.readByte());
                    ft.* = .{ .params = params, .results = results };
                }
            },
            3 => { // Function
                const cnt = try r.readUleb();
                type_idxs = try alloc.alloc(u32, cnt);
                for (type_idxs) |*ti| ti.* = try r.readUleb();
            },
            5 => { // Memory
                const cnt = try r.readUleb();
                if (cnt > 0) {
                    const flags = try r.readByte();
                    mem_initial = try r.readUleb();
                    if ((flags & 1) != 0) mem_max = try r.readUleb();
                }
            },
            7 => { // Export
                const cnt = try r.readUleb();
                exports = try alloc.alloc(ExportEntry, cnt);
                for (exports) |*ex| {
                    const nlen = try r.readUleb();
                    ex.name = try r.readBytes(nlen);
                    ex.kind = try r.readByte();
                    ex.index = try r.readUleb();
                }
            },
            10 => { // Code
                const cnt = try r.readUleb();
                var fi: usize = 0;
                while (fi < cnt) : (fi += 1) {
                    const body_size = try r.readUleb();
                    const body_end = r.pos + body_size;
                    const lcnt = try r.readUleb();
                    const locals = try alloc.alloc(LocalDecl, lcnt);
                    for (locals) |*ld| {
                        ld.count = try r.readUleb();
                        ld.val_type = @enumFromInt(try r.readByte());
                    }
                    const insns = try decodeInsns(alloc, &r, body_end);
                    r.pos = body_end;
                    try funcs.append(alloc, .{
                        .type_idx = if (fi < type_idxs.len) type_idxs[fi] else 0,
                        .locals = locals,
                        .insns = insns,
                    });
                }
            },
            11 => { // Data
                const cnt = try r.readUleb();
                data_segs = try alloc.alloc(DataSeg, cnt);
                for (data_segs) |*ds| {
                    const mode = try r.readUleb();
                    if (mode == 0) {
                        const op = try r.readByte();
                        const off = if (op == 0x41) try r.readSleb32() else 0;
                        _ = try r.readByte(); // 0x0B end
                        const dlen = try r.readUleb();
                        ds.* = .{
                            .passive = false,
                            .mem_idx = 0,
                            .offset_i32 = off,
                            .bytes = try r.readBytes(dlen),
                        };
                    } else {
                        const dlen = try r.readUleb();
                        ds.* = .{
                            .passive = true,
                            .mem_idx = 0,
                            .offset_i32 = 0,
                            .bytes = try r.readBytes(dlen),
                        };
                    }
                }
            },
            else => {
                r.pos = sec_end;
            },
        }
        r.pos = sec_end;
    }

    return .{
        .types = types,
        .funcs = try funcs.toOwnedSlice(alloc),
        .mem_initial_pages = mem_initial,
        .mem_max_pages = mem_max,
        .exports = exports,
        .data_segs = data_segs,
    };
}

fn encodeBlockType(w: *Writer, bt: BlockType) !void {
    switch (bt) {
        .empty => try w.writeByte(0x40),
        .val => |v| try w.writeByte(@intFromEnum(v)),
        .type_idx => |ti| try w.writeSleb32(@intCast(ti)),
    }
}

pub fn encodeInsns(w: *Writer, insns: []const Insn) !void {
    for (insns) |insn| {
        try w.writeByte(insn.opcode);
        switch (insn.opcode) {
            0x02, 0x03, 0x04 => try encodeBlockType(w, insn.block_type),
            0x0C, 0x0D, 0x10, 0x20, 0x21, 0x22, 0x23, 0x24 => try w.writeUleb(insn.imm_u32),
            0x0E => {
                try w.writeUleb(@intCast(insn.br_targets.len - 1));
                for (insn.br_targets) |t| try w.writeUleb(t);
            },
            0x41 => try w.writeSleb32(insn.imm_i32),
            0x28, 0x2C, 0x2D, 0x2E, 0x2F, 0x36, 0x3A, 0x3B => {
                try w.writeUleb(insn.mem.align_log2);
                try w.writeUleb(insn.mem.offset);
            },
            0x3F, 0x40 => try w.writeByte(insn.mem_idx0),
            0xFC => {
                try w.writeUleb(insn.sub_opcode);
                switch (insn.sub_opcode) {
                    8 => {
                        try w.writeUleb(insn.imm_u32);
                        try w.writeByte(insn.mem_idx0);
                    },
                    9 => try w.writeUleb(insn.imm_u32),
                    10 => {
                        try w.writeByte(insn.mem_idx0);
                        try w.writeByte(insn.mem_idx1);
                    },
                    11 => try w.writeByte(insn.mem_idx0),
                    else => {},
                }
            },
            else => {},
        }
    }
}

fn writeSection(out: *Writer, sec_id: u8, payload: []const u8) !void {
    try out.writeByte(sec_id);
    try out.writeUleb(@intCast(payload.len));
    try out.writeBytes(payload);
}

pub fn encodeModule(alloc: std.mem.Allocator, mod: Module) ![]u8 {
    var out = Writer.init(alloc);
    try out.writeBytes("\x00asm\x01\x00\x00\x00");

    // 1. Type section
    {
        var sec = Writer.init(alloc);
        try sec.writeUleb(@intCast(mod.types.len));
        for (mod.types) |ft| {
            try sec.writeByte(0x60);
            try sec.writeUleb(@intCast(ft.params.len));
            for (ft.params) |p| try sec.writeByte(@intFromEnum(p));
            try sec.writeUleb(@intCast(ft.results.len));
            for (ft.results) |res| try sec.writeByte(@intFromEnum(res));
        }
        try writeSection(&out, 1, sec.list.items);
    }

    // 3. Function section
    {
        var sec = Writer.init(alloc);
        try sec.writeUleb(@intCast(mod.funcs.len));
        for (mod.funcs) |f| try sec.writeUleb(f.type_idx);
        try writeSection(&out, 3, sec.list.items);
    }

    // 5. Memory section
    {
        var sec = Writer.init(alloc);
        try sec.writeUleb(1);
        if (mod.mem_max_pages) |mx| {
            try sec.writeByte(1);
            try sec.writeUleb(mod.mem_initial_pages);
            try sec.writeUleb(mx);
        } else {
            try sec.writeByte(0);
            try sec.writeUleb(mod.mem_initial_pages);
        }
        try writeSection(&out, 5, sec.list.items);
    }

    // 7. Export section
    {
        var sec = Writer.init(alloc);
        try sec.writeUleb(@intCast(mod.exports.len));
        for (mod.exports) |ex| {
            try sec.writeUleb(@intCast(ex.name.len));
            try sec.writeBytes(ex.name);
            try sec.writeByte(ex.kind);
            try sec.writeUleb(ex.index);
        }
        try writeSection(&out, 7, sec.list.items);
    }

    // 12. DataCount section (required if passive segments or memory.init exist)
    if (mod.data_segs.len > 0) {
        var sec = Writer.init(alloc);
        try sec.writeUleb(@intCast(mod.data_segs.len));
        try writeSection(&out, 12, sec.list.items);
    }

    // 10. Code section
    {
        var sec = Writer.init(alloc);
        try sec.writeUleb(@intCast(mod.funcs.len));
        for (mod.funcs) |f| {
            var body = Writer.init(alloc);
            try body.writeUleb(@intCast(f.locals.len));
            for (f.locals) |ld| {
                try body.writeUleb(ld.count);
                try body.writeByte(@intFromEnum(ld.val_type));
            }
            try encodeInsns(&body, f.insns);
            try sec.writeUleb(@intCast(body.list.items.len));
            try sec.writeBytes(body.list.items);
        }
        try writeSection(&out, 10, sec.list.items);
    }

    // 11. Data section
    if (mod.data_segs.len > 0) {
        var sec = Writer.init(alloc);
        try sec.writeUleb(@intCast(mod.data_segs.len));
        for (mod.data_segs) |ds| {
            if (ds.passive) {
                try sec.writeByte(1);
                try sec.writeUleb(@intCast(ds.bytes.len));
                try sec.writeBytes(ds.bytes);
            } else {
                try sec.writeByte(0);
                try sec.writeByte(0x41);
                try sec.writeSleb32(ds.offset_i32);
                try sec.writeByte(0x0B);
                try sec.writeUleb(@intCast(ds.bytes.len));
                try sec.writeBytes(ds.bytes);
            }
        }
        try writeSection(&out, 11, sec.list.items);
    }

    return out.toOwnedSlice();
}
