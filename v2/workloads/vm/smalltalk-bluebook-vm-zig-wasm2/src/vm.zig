const std = @import("std");
const oop = @import("oop.zig");
const classes = @import("classes.zig");
const cache = @import("cache.zig");

const Oop = oop.Oop;
const Image = classes.Image;

pub const VM = struct {
    img: *Image,
    mcache: cache.MethodCache = .{},
    active_ctx: Oop = oop.NIL_OOP,
    steps: u64 = 0,
    sends: u64 = 0,
    non_local_returns: u64 = 0,
    gc_threshold: u32 = 4096,

    pub fn init(img: *Image) VM {
        return .{ .img = img };
    }

    fn ctxPush(self: *VM, ctx: Oop, val: Oop) void {
        const sp = oop.oopInt(self.img.mem.fetchPointer(ctx, classes.CTX_STACKP));
        const base: usize = if (self.isBlock(ctx)) classes.BLK_BASE else classes.CTX_BASE;
        self.img.mem.storePointer(ctx, base + @as(usize, @intCast(sp)), val);
        self.img.mem.storePointer(ctx, classes.CTX_STACKP, oop.intOop(sp + 1));
    }

    fn ctxPop(self: *VM, ctx: Oop) Oop {
        const sp = oop.oopInt(self.img.mem.fetchPointer(ctx, classes.CTX_STACKP)) - 1;
        const base: usize = if (self.isBlock(ctx)) classes.BLK_BASE else classes.CTX_BASE;
        const val = self.img.mem.fetchPointer(ctx, base + @as(usize, @intCast(sp)));
        self.img.mem.storePointer(ctx, classes.CTX_STACKP, oop.intOop(sp));
        return val;
    }

    fn ctxTop(self: *VM, ctx: Oop) Oop {
        const sp = oop.oopInt(self.img.mem.fetchPointer(ctx, classes.CTX_STACKP)) - 1;
        const base: usize = if (self.isBlock(ctx)) classes.BLK_BASE else classes.CTX_BASE;
        return self.img.mem.fetchPointer(ctx, base + @as(usize, @intCast(sp)));
    }

    fn isBlock(self: *const VM, ctx: Oop) bool {
        return self.img.mem.classOf(ctx) == self.img.cls_block_ctx;
    }

    fn homeOf(self: *const VM, ctx: Oop) Oop {
        if (self.isBlock(ctx)) {
            return self.img.mem.fetchPointer(ctx, classes.BLK_HOME);
        }
        return ctx;
    }

    fn maybeGC(self: *VM) void {
        if (self.img.mem.live_objs >= self.gc_threshold or self.img.mem.word_top >= (oop.HEAP_WORDS * 3) / 4) {
            self.img.mem.collectGarbage(&[_]Oop{self.active_ctx});
        }
    }

    fn tryPrimitive(self: *VM, prim: u16, rcvr: Oop, args: []const Oop) ?Oop {
        const mem = self.img.mem;
        switch (prim) {
            classes.PRIM_ADD => {
                if (oop.isInt(rcvr) and oop.isInt(args[0])) return oop.intOop(oop.oopInt(rcvr) +% oop.oopInt(args[0]));
            },
            classes.PRIM_SUB => {
                if (oop.isInt(rcvr) and oop.isInt(args[0])) return oop.intOop(oop.oopInt(rcvr) -% oop.oopInt(args[0]));
            },
            classes.PRIM_MUL => {
                if (oop.isInt(rcvr) and oop.isInt(args[0])) return oop.intOop(oop.oopInt(rcvr) *% oop.oopInt(args[0]));
            },
            classes.PRIM_DIV, classes.PRIM_QUO => {
                if (oop.isInt(rcvr) and oop.isInt(args[0])) {
                    const d = oop.oopInt(args[0]);
                    if (d != 0) return oop.intOop(@divTrunc(oop.oopInt(rcvr), d));
                }
            },
            classes.PRIM_MOD => {
                if (oop.isInt(rcvr) and oop.isInt(args[0])) {
                    const d = oop.oopInt(args[0]);
                    if (d != 0) return oop.intOop(@mod(oop.oopInt(rcvr), d));
                }
            },
            classes.PRIM_LT => {
                if (oop.isInt(rcvr) and oop.isInt(args[0])) return if (oop.oopInt(rcvr) < oop.oopInt(args[0])) oop.TRUE_OOP else oop.FALSE_OOP;
            },
            classes.PRIM_GT => {
                if (oop.isInt(rcvr) and oop.isInt(args[0])) return if (oop.oopInt(rcvr) > oop.oopInt(args[0])) oop.TRUE_OOP else oop.FALSE_OOP;
            },
            classes.PRIM_LE => {
                if (oop.isInt(rcvr) and oop.isInt(args[0])) return if (oop.oopInt(rcvr) <= oop.oopInt(args[0])) oop.TRUE_OOP else oop.FALSE_OOP;
            },
            classes.PRIM_GE => {
                if (oop.isInt(rcvr) and oop.isInt(args[0])) return if (oop.oopInt(rcvr) >= oop.oopInt(args[0])) oop.TRUE_OOP else oop.FALSE_OOP;
            },
            classes.PRIM_EQ => {
                if (oop.isInt(rcvr) and oop.isInt(args[0])) return if (rcvr == args[0]) oop.TRUE_OOP else oop.FALSE_OOP;
                return if (rcvr == args[0]) oop.TRUE_OOP else oop.FALSE_OOP;
            },
            classes.PRIM_NE => {
                if (oop.isInt(rcvr) and oop.isInt(args[0])) return if (rcvr != args[0]) oop.TRUE_OOP else oop.FALSE_OOP;
                return if (rcvr != args[0]) oop.TRUE_OOP else oop.FALSE_OOP;
            },
            classes.PRIM_BIT_AND => {
                if (oop.isInt(rcvr) and oop.isInt(args[0])) return oop.intOop(oop.oopInt(rcvr) & oop.oopInt(args[0]));
            },
            classes.PRIM_BIT_OR => {
                if (oop.isInt(rcvr) and oop.isInt(args[0])) return oop.intOop(oop.oopInt(rcvr) | oop.oopInt(args[0]));
            },
            classes.PRIM_BIT_SHIFT => {
                if (oop.isInt(rcvr) and oop.isInt(args[0])) {
                    const a = oop.oopInt(rcvr);
                    const s = oop.oopInt(args[0]);
                    if (s >= 0 and s < 30) return oop.intOop(a << @intCast(s));
                    if (s < 0 and s > -30) return oop.intOop(a >> @intCast(-s));
                }
            },
            classes.PRIM_MAKE_POINT => {
                const pt = mem.allocWords(self.img.cls_point, 2, false) catch return null;
                mem.storePointer(pt, 0, rcvr);
                mem.storePointer(pt, 1, args[0]);
                return pt;
            },
            classes.PRIM_AT => {
                if (oop.isInt(args[0])) {
                    const idx1 = oop.oopInt(args[0]);
                    if (idx1 >= 1 and idx1 <= mem.wordLen(rcvr)) {
                        return mem.fetchPointer(rcvr, @intCast(idx1 - 1));
                    }
                }
            },
            classes.PRIM_AT_PUT => {
                if (oop.isInt(args[0])) {
                    const idx1 = oop.oopInt(args[0]);
                    if (idx1 >= 1 and idx1 <= mem.wordLen(rcvr)) {
                        mem.storePointer(rcvr, @intCast(idx1 - 1), args[1]);
                        return args[1];
                    }
                }
            },
            classes.PRIM_SIZE => {
                return oop.intOop(@intCast(mem.wordLen(rcvr)));
            },
            classes.PRIM_NEW => {
                const sz: u16 = @intCast(oop.oopInt(mem.fetchPointer(rcvr, classes.CLS_INST_SIZE)));
                return mem.allocWords(rcvr, sz, false) catch return null;
            },
            classes.PRIM_NEW_SIZE => {
                if (oop.isInt(args[0])) {
                    const sz: u16 = @intCast(@max(0, oop.oopInt(args[0])));
                    return mem.allocWords(rcvr, sz, false) catch return null;
                }
            },
            classes.PRIM_IDENT_EQ => {
                return if (rcvr == args[0]) oop.TRUE_OOP else oop.FALSE_OOP;
            },
            classes.PRIM_CLASS => {
                return mem.classOf(rcvr);
            },
            else => {},
        }
        return null;
    }

    fn sendMessage(self: *VM, selector: Oop, num_args: usize, super_cls_opt: ?Oop) !void {
        self.sends += 1;
        var args: [8]Oop = undefined;
        var i: usize = num_args;
        while (i > 0) {
            i -= 1;
            args[i] = self.ctxPop(self.active_ctx);
        }
        const rcvr = self.ctxPop(self.active_ctx);
        const mem = self.img.mem;

        // Fast-path BlockContext #value / #value:
        if (mem.classOf(rcvr) == self.img.cls_block_ctx and
            (selector == self.img.special_selectors[25] or selector == self.img.special_selectors[26]))
        {
            const init_ip = mem.fetchPointer(rcvr, classes.BLK_INITIAL_IP);
            const blk_nargs: usize = @intCast(oop.oopInt(mem.fetchPointer(rcvr, classes.BLK_NARGS)));
            mem.storePointer(rcvr, classes.BLK_SENDER, self.active_ctx);
            mem.storePointer(rcvr, classes.BLK_PC, init_ip);
            mem.storePointer(rcvr, classes.BLK_STACKP, oop.intOop(@intCast(@max(blk_nargs, num_args))));
            for (0..num_args) |ai| {
                mem.storePointer(rcvr, classes.BLK_BASE + ai, args[ai]);
            }
            self.active_ctx = rcvr;
            return;
        }

        const start_cls = super_cls_opt orelse mem.classOf(rcvr);
        const res = self.mcache.lookup(self.img, start_cls, selector);

        if (res.is_dnu) {
            if (res.method == oop.NIL_OOP) return error.MessageNotUnderstood;
            // Construct Message object: [selector, argsArray]
            const arg_arr = try mem.allocWords(self.img.cls_array, @intCast(num_args), false);
            for (0..num_args) |ai| mem.storePointer(arg_arr, ai, args[ai]);
            const msg_obj = try mem.allocWords(self.img.cls_message, 2, false);
            mem.storePointer(msg_obj, 0, selector);
            mem.storePointer(msg_obj, 1, arg_arr);
            try self.activateMethod(res.method, rcvr, &[_]Oop{msg_obj});
            return;
        }

        if (res.prim != classes.PRIM_NONE) {
            if (self.tryPrimitive(res.prim, rcvr, args[0..num_args])) |val| {
                self.ctxPush(self.active_ctx, val);
                return;
            }
        }
        try self.activateMethod(res.method, rcvr, args[0..num_args]);
    }

    fn activateMethod(self: *VM, method: Oop, rcvr: Oop, args: []const Oop) !void {
        const mem = self.img.mem;
        const hdr = oop.oopInt(mem.fetchPointer(method, classes.CM_HEADER));
        const num_temps: usize = @intCast((hdr >> 6) & 0x3f);
        const new_ctx = try mem.allocWords(self.img.cls_method_ctx, classes.CTX_TOTAL_WORDS, false);
        mem.storePointer(new_ctx, classes.CTX_SENDER, self.active_ctx);
        mem.storePointer(new_ctx, classes.CTX_PC, oop.intOop(0));
        mem.storePointer(new_ctx, classes.CTX_STACKP, oop.intOop(@intCast(args.len + num_temps)));
        mem.storePointer(new_ctx, classes.CTX_METHOD, method);
        mem.storePointer(new_ctx, classes.CTX_RECEIVER, rcvr);
        for (args, 0..) |a, ai| {
            mem.storePointer(new_ctx, classes.CTX_BASE + ai, a);
        }
        self.active_ctx = new_ctx;
    }

    pub fn runMethod(self: *VM, method: Oop, rcvr: Oop, args: []const Oop, max_steps: u64) !Oop {
        const mem = self.img.mem;
        self.active_ctx = oop.NIL_OOP;
        try self.activateMethod(method, rcvr, args);

        const start_steps = self.steps;
        while (self.steps - start_steps < max_steps) {
            self.steps += 1;
            const ctx = self.active_ctx;
            const home = self.homeOf(ctx);
            const cur_method = mem.fetchPointer(home, classes.CTX_METHOD);
            const cur_rcvr = mem.fetchPointer(home, classes.CTX_RECEIVER);
            const lits = mem.fetchPointer(cur_method, classes.CM_LITERALS);
            const bc = mem.fetchPointer(cur_method, classes.CM_BYTES);

            const pc: usize = @intCast(oop.oopInt(mem.fetchPointer(ctx, classes.CTX_PC)));
            const op = mem.fetchByte(bc, pc);
            mem.storePointer(ctx, classes.CTX_PC, oop.intOop(@intCast(pc + 1)));

            const home_base: usize = classes.CTX_BASE;

            switch (op) {
                0...15 => { // Push Receiver Variable
                    self.ctxPush(ctx, mem.fetchPointer(cur_rcvr, op));
                },
                16...31 => { // Push Temporary Location (in home or block)
                    const ti = op - 16;
                    if (self.isBlock(ctx) and ti == 0) {
                        // Block arg 0 stored in BLK_BASE + 0
                        self.ctxPush(ctx, mem.fetchPointer(ctx, classes.BLK_BASE));
                    } else {
                        self.ctxPush(ctx, mem.fetchPointer(home, home_base + ti));
                    }
                },
                32...63 => { // Push Literal Constant
                    self.ctxPush(ctx, mem.fetchPointer(lits, op - 32));
                },
                64...95 => { // Push Literal Variable
                    self.ctxPush(ctx, mem.fetchPointer(lits, op - 64));
                },
                96...103 => { // Pop & Store Receiver Variable
                    const v = self.ctxPop(ctx);
                    mem.storePointer(cur_rcvr, op - 96, v);
                },
                104...111 => { // Pop & Store Temporary Location
                    const v = self.ctxPop(ctx);
                    mem.storePointer(home, home_base + (op - 104), v);
                },
                112 => self.ctxPush(ctx, cur_rcvr),
                113 => self.ctxPush(ctx, oop.TRUE_OOP),
                114 => self.ctxPush(ctx, oop.FALSE_OOP),
                115 => self.ctxPush(ctx, oop.NIL_OOP),
                116 => self.ctxPush(ctx, oop.intOop(-1)),
                117 => self.ctxPush(ctx, oop.intOop(0)),
                118 => self.ctxPush(ctx, oop.intOop(1)),
                119 => self.ctxPush(ctx, oop.intOop(2)),
                120...124 => { // Return from Method (if inside BlockContext, non-local ^ return!)
                    const ret_val = switch (op) {
                        120 => cur_rcvr,
                        121 => oop.TRUE_OOP,
                        122 => oop.FALSE_OOP,
                        123 => oop.NIL_OOP,
                        else => self.ctxPop(ctx),
                    };
                    if (ctx != home) self.non_local_returns += 1;
                    const caller = mem.fetchPointer(home, classes.CTX_SENDER);
                    if (caller == oop.NIL_OOP) return ret_val;
                    self.active_ctx = caller;
                    self.ctxPush(caller, ret_val);
                    self.maybeGC();
                },
                125 => { // Return Top from Block
                    const ret_val = self.ctxPop(ctx);
                    const caller = mem.fetchPointer(ctx, classes.BLK_SENDER);
                    if (caller == oop.NIL_OOP) return ret_val;
                    self.active_ctx = caller;
                    self.ctxPush(caller, ret_val);
                },
                128 => { // Extended Push
                    const b = mem.fetchByte(bc, pc + 1);
                    mem.storePointer(ctx, classes.CTX_PC, oop.intOop(@intCast(pc + 2)));
                    const kind = b >> 6;
                    const idx = b & 63;
                    const v = switch (kind) {
                        0 => mem.fetchPointer(cur_rcvr, idx),
                        1 => mem.fetchPointer(home, home_base + idx),
                        else => mem.fetchPointer(lits, idx),
                    };
                    self.ctxPush(ctx, v);
                },
                129, 130 => { // Extended Store (129=keep, 130=pop)
                    const b = mem.fetchByte(bc, pc + 1);
                    mem.storePointer(ctx, classes.CTX_PC, oop.intOop(@intCast(pc + 2)));
                    const kind = b >> 6;
                    const idx = b & 63;
                    const v = if (op == 130) self.ctxPop(ctx) else self.ctxTop(ctx);
                    if (kind == 0) mem.storePointer(cur_rcvr, idx, v) else mem.storePointer(home, home_base + idx, v);
                },
                131 => { // Single Extended Send
                    const b = mem.fetchByte(bc, pc + 1);
                    mem.storePointer(ctx, classes.CTX_PC, oop.intOop(@intCast(pc + 2)));
                    const nargs: usize = b >> 5;
                    const sel = mem.fetchPointer(lits, b & 31);
                    try self.sendMessage(sel, nargs, null);
                },
                133 => { // Single Extended Super Send
                    const b = mem.fetchByte(bc, pc + 1);
                    mem.storePointer(ctx, classes.CTX_PC, oop.intOop(@intCast(pc + 2)));
                    const nargs: usize = b >> 5;
                    const sel = mem.fetchPointer(lits, b & 31);
                    const m_cls = self.img.cls_proxy; // super of ProxyObject -> Object
                    const sup = mem.fetchPointer(m_cls, classes.CLS_SUPERCLASS);
                    try self.sendMessage(sel, nargs, sup);
                },
                135 => _ = self.ctxPop(ctx),
                136 => self.ctxPush(ctx, self.ctxTop(ctx)),
                144...151 => { // Short Unconditional Jump
                    const dist = (op - 144) + 1;
                    mem.storePointer(ctx, classes.CTX_PC, oop.intOop(@intCast(pc + 1 + dist)));
                },
                152...159 => { // Short Jump on False
                    const cond = self.ctxPop(ctx);
                    if (cond == oop.FALSE_OOP) {
                        const dist = (op - 152) + 1;
                        mem.storePointer(ctx, classes.CTX_PC, oop.intOop(@intCast(pc + 1 + dist)));
                    }
                },
                160...167 => { // Long Unconditional Jump
                    const b = mem.fetchByte(bc, pc + 1);
                    const hi: i32 = @as(i32, op & 7) - 4;
                    const off: i32 = hi * 256 + @as(i32, b);
                    const new_pc: i32 = @as(i32, @intCast(pc + 2)) + off;
                    mem.storePointer(ctx, classes.CTX_PC, oop.intOop(new_pc));
                },
                168...171 => { // Long Jump on True
                    const b = mem.fetchByte(bc, pc + 1);
                    const cond = self.ctxPop(ctx);
                    if (cond == oop.TRUE_OOP) {
                        const off: usize = @as(usize, op & 3) * 256 + b;
                        mem.storePointer(ctx, classes.CTX_PC, oop.intOop(@intCast(pc + 2 + off)));
                    } else {
                        mem.storePointer(ctx, classes.CTX_PC, oop.intOop(@intCast(pc + 2)));
                    }
                },
                172...175 => { // Long Jump on False
                    const b = mem.fetchByte(bc, pc + 1);
                    const cond = self.ctxPop(ctx);
                    if (cond == oop.FALSE_OOP) {
                        const off: usize = @as(usize, op & 3) * 256 + b;
                        mem.storePointer(ctx, classes.CTX_PC, oop.intOop(@intCast(pc + 2 + off)));
                    } else {
                        mem.storePointer(ctx, classes.CTX_PC, oop.intOop(@intCast(pc + 2)));
                    }
                },
                176...207 => { // Send Special Selector
                    const sidx = op - 176;
                    if (sidx == 24) { // blockCopy: nargs
                        const nargs = self.ctxPop(ctx);
                        _ = self.ctxPop(ctx);
                        const blk = try mem.allocWords(self.img.cls_block_ctx, classes.BLK_TOTAL_WORDS, false);
                        mem.storePointer(blk, classes.BLK_NARGS, nargs);
                        // Next instruction after blockCopy: +2 skip (long jump over block body!)
                        mem.storePointer(blk, classes.BLK_INITIAL_IP, oop.intOop(@intCast(pc + 3)));
                        mem.storePointer(blk, classes.BLK_HOME, self.homeOf(ctx));
                        self.ctxPush(ctx, blk);
                    } else {
                        const sel = self.img.special_selectors[sidx];
                        const nargs = self.img.special_arg_counts[sidx];
                        try self.sendMessage(sel, nargs, null);
                    }
                },
                208...223 => { // Send Literal Selector 0..15 with 0 args
                    try self.sendMessage(mem.fetchPointer(lits, op - 208), 0, null);
                },
                224...239 => { // Send Literal Selector 0..15 with 1 arg
                    try self.sendMessage(mem.fetchPointer(lits, op - 224), 1, null);
                },
                240...255 => { // Send Literal Selector 0..15 with 2 args
                    try self.sendMessage(mem.fetchPointer(lits, op - 240), 2, null);
                },
                else => return error.IllegalBytecode,
            }
        }
        return error.StepLimitExceeded;
    }
};
