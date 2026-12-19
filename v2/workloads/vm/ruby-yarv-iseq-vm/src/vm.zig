const std = @import("std");
const val = @import("value.zig");
const obj = @import("object.zig");
const iseq = @import("iseq.zig");

const Value = val.Value;
const ClassId = obj.ClassId;
const SymId = obj.SymId;
const MethodKind = obj.MethodKind;
const InlineCache = obj.InlineCache;
const ISeq = iseq.ISeq;
const ControlFrame = iseq.ControlFrame;

pub const NativeFn = *const fn (vm: *YarvVM, self_val: Value, args: []const Value, blk_iseq: i32, blk_ep: i32) Value;

pub const YarvVM = struct {
    alloc: std.mem.Allocator,
    iseqs: []const ISeq,
    ic_table: []InlineCache,
    ic_offsets: []usize,
    classes: [13]obj.ClassDef,
    native_fns: []const NativeFn,

    objects: std.ArrayListUnmanaged(obj.RubyObject) = .empty,
    arrays: std.ArrayListUnmanaged(obj.RubyArray) = .empty,
    ranges: std.ArrayListUnmanaged(obj.RubyRange) = .empty,
    procs: std.ArrayListUnmanaged(obj.RubyProc) = .empty,

    stack: [2048]Value = undefined,
    sp: usize = 0,
    frames: [128]ControlFrame = undefined,
    fp: usize = 0,

    global_method_state: u32 = 1,
    ic_hits: u64 = 0,
    ic_misses: u64 = 0,
    ic_invalidations: u64 = 0,
    block_invokes: u64 = 0,
    splats: u64 = 0,
    insns_executed: u64 = 0,

    pub fn init(
        alloc: std.mem.Allocator,
        iseqs: []const ISeq,
        native_fns: []const NativeFn,
    ) !YarvVM {
        var total_ics: usize = 0;
        const offsets = try alloc.alloc(usize, iseqs.len);
        for (iseqs, 0..) |iq, i| {
            offsets[i] = total_ics;
            total_ics += iq.ic_count;
        }
        const ics = try alloc.alloc(InlineCache, total_ics);
        @memset(ics, InlineCache{});

        var vm = YarvVM{
            .alloc = alloc,
            .iseqs = iseqs,
            .ic_table = ics,
            .ic_offsets = offsets,
            .classes = undefined,
            .native_fns = native_fns,
        };
        for (&vm.classes, 0..) |*cd, idx| {
            cd.* = .{
                .id = @enumFromInt(idx),
                .super = if (idx == 0) null else .c_object,
                .methods = .empty,
            };
        }
        return vm;
    }

    pub fn defineMethod(self: *YarvVM, cid: ClassId, sym: SymId, kind: MethodKind, index: u16) !void {
        const cd = &self.classes[@intFromEnum(cid)];
        for (cd.methods.items) |*m| {
            if (m.sym == sym) {
                m.kind = kind;
                m.index = index;
                self.global_method_state +%= 1;
                self.ic_invalidations += 1;
                return;
            }
        }
        try cd.methods.append(self.alloc, .{ .sym = sym, .kind = kind, .index = index });
        self.global_method_state +%= 1;
    }

    pub fn allocObject(self: *YarvVM, cid: ClassId) !Value {
        const idx: u32 = @intCast(self.objects.items.len);
        try self.objects.append(self.alloc, .{ .class_id = cid });
        return Value.object(idx);
    }

    pub fn allocArray(self: *YarvVM, items: []const Value) !Value {
        const idx: u32 = @intCast(self.arrays.items.len);
        var arr = obj.RubyArray{};
        try arr.items.appendSlice(self.alloc, items);
        try self.arrays.append(self.alloc, arr);
        return Value.array(idx);
    }

    pub fn allocRange(self: *YarvVM, begin: i64, end: i64, exclusive: bool) !Value {
        const idx: u32 = @intCast(self.ranges.items.len);
        try self.ranges.append(self.alloc, .{ .begin = begin, .end = end, .exclusive = exclusive });
        return Value.range(idx);
    }

    inline fn push(self: *YarvVM, v: Value) void {
        self.stack[self.sp] = v;
        self.sp += 1;
    }

    inline fn pop(self: *YarvVM) Value {
        self.sp -= 1;
        return self.stack[self.sp];
    }

    const MethodLookup = struct {
        kind: MethodKind,
        index: u16,
    };

    fn lookupMethod(self: *const YarvVM, cid: ClassId, sym: SymId) MethodLookup {
        var cur: ?ClassId = cid;
        while (cur) |c| {
            const cd = &self.classes[@intFromEnum(c)];
            for (cd.methods.items) |m| {
                if (m.sym == sym) return .{ .kind = m.kind, .index = m.index };
            }
            cur = cd.super;
        }
        return .{ .kind = .none, .index = 0 };
    }

    fn resolveInlineCache(self: *YarvVM, iseq_id: u16, ic_slot: u16, cid: ClassId, sym: SymId) MethodLookup {
        const idx = self.ic_offsets[iseq_id] + ic_slot;
        const ic = &self.ic_table[idx];
        if (ic.serial == self.global_method_state and ic.class_id == @intFromEnum(cid) and ic.kind != .none) {
            self.ic_hits += 1;
            return .{ .kind = ic.kind, .index = ic.method_idx };
        }
        self.ic_misses += 1;
        const found = self.lookupMethod(cid, sym);
        if (found.kind != .none) {
            ic.class_id = @intFromEnum(cid);
            ic.serial = self.global_method_state;
            ic.kind = found.kind;
            ic.method_idx = found.index;
        }
        return found;
    }

    inline fn resolveEpFrame(self: *const YarvVM, start_frame: i32, level: i32) usize {
        var f: i32 = start_frame;
        var hops: i32 = level;
        while (hops > 0 and f > 0) : (hops -= 1) {
            f = self.frames[@intCast(f)].ep_frame;
        }
        return @intCast(f);
    }

    pub fn pushFrame(
        self: *YarvVM,
        iseq_id: u16,
        self_val: Value,
        args: []const Value,
        ep_frame: i32,
        block_iseq: i32,
        block_ep: i32,
    ) void {
        const iq = &self.iseqs[iseq_id];
        const bp = self.sp;
        for (0..iq.num_locals) |li| {
            if (li < args.len) {
                self.push(args[li]);
            } else {
                self.push(Value.NIL);
            }
        }
        const new_fp = self.fp;
        self.frames[new_fp] = .{
            .pc = 0,
            .iseq_id = iseq_id,
            .self_val = self_val,
            .bp = bp,
            .ep_frame = ep_frame,
            .block_iseq = block_iseq,
            .block_ep = block_ep,
        };
        self.fp += 1;
    }

    pub fn runEntry(self: *YarvVM, iseq_id: u16, self_val: Value, args: []const Value) !Value {
        self.sp = 0;
        self.fp = 0;
        self.pushFrame(iseq_id, self_val, args, -1, -1, -1);
        return self.executeLoop(0);
    }

    pub fn executeLoop(self: *YarvVM, stop_fp: usize) !Value {
        while (self.fp > stop_fp) {
            const cur_fp = self.fp - 1;
            const cf = &self.frames[cur_fp];
            const iq = &self.iseqs[cf.iseq_id];
            if (cf.pc >= iq.insns.len) {
                const rv = if (self.sp > cf.bp + iq.num_locals) self.pop() else Value.NIL;
                self.sp = cf.bp;
                self.fp -= 1;
                if (self.fp == stop_fp) return rv;
                self.push(rv);
                continue;
            }
            const ins = iq.insns[cf.pc];
            cf.pc += 1;
            self.insns_executed += 1;

            switch (ins.op) {
                .putnil => self.push(Value.NIL),
                .putself => self.push(cf.self_val),
                .putobject => self.push(ins.val_imm),
                .dup => {
                    const v = self.stack[self.sp - 1];
                    self.push(v);
                },
                .pop => _ = self.pop(),
                .swap => {
                    const a = self.stack[self.sp - 1];
                    self.stack[self.sp - 1] = self.stack[self.sp - 2];
                    self.stack[self.sp - 2] = a;
                },
                .getlocal => {
                    const f_idx = self.resolveEpFrame(@intCast(cur_fp), ins.b);
                    const slot = self.frames[f_idx].bp + @as(usize, @intCast(ins.a));
                    self.push(self.stack[slot]);
                },
                .setlocal => {
                    const v = self.pop();
                    const f_idx = self.resolveEpFrame(@intCast(cur_fp), ins.b);
                    const slot = self.frames[f_idx].bp + @as(usize, @intCast(ins.a));
                    self.stack[slot] = v;
                },
                .getivar => {
                    if (cf.self_val.tag == .object) {
                        const o = &self.objects.items[cf.self_val.asU32()];
                        self.push(o.ivars[@intCast(ins.a & 3)]);
                    } else {
                        self.push(Value.NIL);
                    }
                },
                .setivar => {
                    const v = self.pop();
                    if (cf.self_val.tag == .object) {
                        const o = &self.objects.items[cf.self_val.asU32()];
                        o.ivars[@intCast(ins.a & 3)] = v;
                    }
                },
                .newobject => {
                    const o = try self.allocObject(@enumFromInt(@as(u16, @intCast(ins.a))));
                    self.push(o);
                },
                .newarray => {
                    const n: usize = @intCast(ins.a);
                    const base = self.sp - n;
                    const arr = try self.allocArray(self.stack[base..self.sp]);
                    self.sp = base;
                    self.push(arr);
                },
                .duparray => {
                    const src = self.arrays.items[ins.val_imm.asU32()].items.items;
                    const arr = try self.allocArray(src);
                    self.push(arr);
                },
                .splatarray => {
                    self.splats += 1;
                    const v = self.pop();
                    if (v.tag == .array) {
                        const items = self.arrays.items[v.asU32()].items.items;
                        const arr = try self.allocArray(items);
                        self.push(arr);
                    } else if (v.tag == .range) {
                        const rg = self.ranges.items[v.asU32()];
                        var tmp = try self.allocArray(&.{});
                        const arr_ptr = &self.arrays.items[tmp.asU32()].items;
                        const end_excl = if (rg.exclusive) rg.end else rg.end + 1;
                        var k = rg.begin;
                        while (k < end_excl) : (k += 1) {
                            try arr_ptr.append(self.alloc, Value.fixnum(k));
                        }
                        self.push(tmp);
                    } else {
                        const arr = try self.allocArray(&.{v});
                        self.push(arr);
                    }
                },
                .expandarray => {
                    const v = self.pop();
                    const n: usize = @intCast(ins.a);
                    if (v.tag == .array) {
                        const items = self.arrays.items[v.asU32()].items.items;
                        var i: usize = n;
                        while (i > 0) {
                            i -= 1;
                            if (i < items.len) self.push(items[i]) else self.push(Value.NIL);
                        }
                    } else {
                        var i: usize = 0;
                        while (i < n) : (i += 1) {
                            if (i == n - 1) self.push(v) else self.push(Value.NIL);
                        }
                    }
                },
                .concatarray => {
                    const rhs = self.pop();
                    const lhs = self.pop();
                    const out = try self.allocArray(&.{});
                    const out_items = &self.arrays.items[out.asU32()].items;
                    if (lhs.tag == .array) {
                        try out_items.appendSlice(self.alloc, self.arrays.items[lhs.asU32()].items.items);
                    } else {
                        try out_items.append(self.alloc, lhs);
                    }
                    if (rhs.tag == .array) {
                        try out_items.appendSlice(self.alloc, self.arrays.items[rhs.asU32()].items.items);
                    } else {
                        try out_items.append(self.alloc, rhs);
                    }
                    self.push(out);
                },
                .newrange => {
                    const e = self.pop();
                    const b = self.pop();
                    const rg = try self.allocRange(b.asInt(), e.asInt(), ins.a != 0);
                    self.push(rg);
                },
                .opt_plus => {
                    const b = self.pop();
                    const a = self.pop();
                    self.push(Value.fixnum(a.asInt() +% b.asInt()));
                },
                .opt_minus => {
                    const b = self.pop();
                    const a = self.pop();
                    self.push(Value.fixnum(a.asInt() -% b.asInt()));
                },
                .opt_mult => {
                    const b = self.pop();
                    const a = self.pop();
                    self.push(Value.fixnum(a.asInt() *% b.asInt()));
                },
                .opt_div => {
                    const b = self.pop();
                    const a = self.pop();
                    const d = b.asInt();
                    self.push(Value.fixnum(if (d != 0) @divTrunc(a.asInt(), d) else 0));
                },
                .opt_mod => {
                    const b = self.pop();
                    const a = self.pop();
                    const d = b.asInt();
                    self.push(Value.fixnum(if (d != 0) @rem(a.asInt(), d) else 0));
                },
                .opt_lt => {
                    const b = self.pop();
                    const a = self.pop();
                    self.push(Value.boolean(a.asInt() < b.asInt()));
                },
                .opt_le => {
                    const b = self.pop();
                    const a = self.pop();
                    self.push(Value.boolean(a.asInt() <= b.asInt()));
                },
                .opt_eq => {
                    const b = self.pop();
                    const a = self.pop();
                    self.push(Value.boolean(a.equals(b)));
                },
                .opt_neq => {
                    const b = self.pop();
                    const a = self.pop();
                    self.push(Value.boolean(!a.equals(b)));
                },
                .opt_succ => {
                    const a = self.pop();
                    self.push(Value.fixnum(a.asInt() +% 1));
                },
                .opt_length => {
                    const a = self.pop();
                    if (a.tag == .array) {
                        self.push(Value.fixnum(@intCast(self.arrays.items[a.asU32()].items.items.len)));
                    } else {
                        self.push(Value.fixnum(0));
                    }
                },
                .opt_aref => {
                    const k = self.pop();
                    const recv = self.pop();
                    if (recv.tag == .array) {
                        const items = self.arrays.items[recv.asU32()].items.items;
                        const idx = k.asInt();
                        if (idx >= 0 and idx < @as(i64, @intCast(items.len))) {
                            self.push(items[@intCast(idx)]);
                        } else {
                            self.push(Value.NIL);
                        }
                    } else {
                        self.push(Value.NIL);
                    }
                },
                .opt_aset => {
                    const v = self.pop();
                    const k = self.pop();
                    const recv = self.pop();
                    if (recv.tag == .array) {
                        const list = &self.arrays.items[recv.asU32()].items;
                        const idx = k.asInt();
                        if (idx >= 0) {
                            const uidx: usize = @intCast(idx);
                            while (list.items.len <= uidx) {
                                try list.append(self.alloc, Value.NIL);
                            }
                            list.items[uidx] = v;
                        }
                    }
                    self.push(v);
                },
                .branchif => {
                    const cond = self.pop();
                    if (cond.isTruthy()) cf.pc = @intCast(ins.a);
                },
                .branchunless => {
                    const cond = self.pop();
                    if (!cond.isTruthy()) cf.pc = @intCast(ins.a);
                },
                .jump => cf.pc = @intCast(ins.a),
                .opt_send_without_block, .send => {
                    // a = argc, b = sym_id, c = ic_slot (or packed: c & 0xFFFF = ic_slot, ins.val_imm = block_iseq if .send)
                    const argc: usize = @intCast(ins.a);
                    const sym: SymId = @enumFromInt(@as(u16, @intCast(ins.b)));
                    const ic_slot: u16 = @intCast(ins.c);
                    const recv_pos = self.sp - argc - 1;
                    const recv = self.stack[recv_pos];
                    var args_buf: [16]Value = undefined;
                    for (0..argc) |ai| {
                        args_buf[ai] = self.stack[recv_pos + 1 + ai];
                    }
                    self.sp = recv_pos;

                    const cid = obj.classOf(recv, self.objects.items);
                    const found = self.resolveInlineCache(cf.iseq_id, ic_slot, cid, sym);
                    const blk_id: i32 = if (ins.op == .send) @intCast(ins.val_imm.asInt()) else -1;
                    const blk_ep: i32 = if (ins.op == .send) @intCast(cur_fp) else -1;
                    switch (found.kind) {
                        .native => {
                            const rv = self.native_fns[found.index](self, recv, args_buf[0..argc], blk_id, blk_ep);
                            self.push(rv);
                        },
                        .iseq => {
                            self.pushFrame(found.index, recv, args_buf[0..argc], -1, blk_id, blk_ep);
                        },
                        .none => self.push(Value.NIL),
                    }
                },
                .invokeblock => {
                    self.block_invokes += 1;
                    const argc: usize = @intCast(ins.a);
                    const base = self.sp - argc;
                    var args_buf: [16]Value = undefined;
                    for (0..argc) |ai| {
                        args_buf[ai] = self.stack[base + ai];
                    }
                    self.sp = base;
                    if (cf.block_iseq >= 0) {
                        const b_id: u16 = @intCast(cf.block_iseq);
                        const parent_ep = cf.block_ep;
                        const parent_self = self.frames[@intCast(parent_ep)].self_val;
                        self.pushFrame(b_id, parent_self, args_buf[0..argc], parent_ep, -1, -1);
                    } else {
                        self.push(Value.NIL);
                    }
                },
                .redefine_method => {
                    // a = class_id, b = sym_id, c = new_iseq_id
                    try self.defineMethod(
                        @enumFromInt(@as(u16, @intCast(ins.a))),
                        @enumFromInt(@as(u16, @intCast(ins.b))),
                        .iseq,
                        @intCast(ins.c),
                    );
                },
                .leave => {
                    const rv = self.pop();
                    self.sp = cf.bp;
                    self.fp -= 1;
                    if (self.fp == stop_fp) return rv;
                    self.push(rv);
                },
            }
        }
        return Value.NIL;
    }
};
