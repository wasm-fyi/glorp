const std = @import("std");
const dec = @import("wasm_dec.zig");
const ssa = @import("ssa_ir.zig");

const ValType = dec.ValType;
const FuncType = dec.FuncType;
const Opcode = dec.Opcode;
const SsaFunction = ssa.SsaFunction;
const BranchEdge = ssa.BranchEdge;

const FrameKind = enum {
    Function,
    Block,
    Loop,
    If,
};

const ControlFrame = struct {
    kind: FrameKind,
    start_types: []const ValType,
    end_types: []const ValType,
    stack_height: usize,
    unreachable_state: bool,
    // For Block/If: branch target is cont_bb; for Loop: branch target is header_bb.
    header_bb: u32,
    cont_bb: u32,
    else_bb: u32,
    has_else: bool = false,
    // Snapshot of local SSA values on entry (for If/Else branching).
    entry_locals: []u32,
    // Branch target arity & merge locals if needed
    br_reached: bool = false,
};

pub const LiftContext = struct {
    alloc: std.mem.Allocator,
    types: []const FuncType,
    func: SsaFunction,
    op_stack: std.ArrayListUnmanaged(u32) = .empty,
    ctrl_stack: std.ArrayListUnmanaged(ControlFrame) = .empty,
    locals: []u32,
    local_types: []const ValType,
    cur_bb: u32,

    fn resolveBlockTypes(self: *const LiftContext, bt: dec.BlockType) struct { start: []const ValType, end: []const ValType } {
        return switch (bt) {
            .empty => .{ .start = &.{}, .end = &.{} },
            .val => |v| switch (v) {
                .i32 => .{ .start = &.{}, .end = &.{.i32} },
                .i64 => .{ .start = &.{}, .end = &.{.i64} },
                .f32 => .{ .start = &.{}, .end = &.{.f32} },
                .f64 => .{ .start = &.{}, .end = &.{.f64} },
            },
            .type_idx => |idx| .{ .start = self.types[idx].params, .end = self.types[idx].results },
        };
    }

    fn isUnreachable(self: *const LiftContext) bool {
        if (self.ctrl_stack.items.len == 0) return false;
        return self.ctrl_stack.items[self.ctrl_stack.items.len - 1].unreachable_state;
    }

    fn markUnreachable(self: *LiftContext) void {
        if (self.ctrl_stack.items.len == 0) return;
        const top = &self.ctrl_stack.items[self.ctrl_stack.items.len - 1];
        top.unreachable_state = true;
        self.op_stack.items.len = top.stack_height;
    }

    fn pushVal(self: *LiftContext, vid: u32) !void {
        try self.op_stack.append(self.alloc, vid);
    }

    fn popVal(self: *LiftContext, expected: ValType) !u32 {
        const top = &self.ctrl_stack.items[self.ctrl_stack.items.len - 1];
        if (self.op_stack.items.len == top.stack_height and top.unreachable_state) {
            return try self.func.newValue(self.alloc, expected, self.cur_bb);
        }
        if (self.op_stack.items.len <= top.stack_height) return error.StackUnderflow;
        const v = self.op_stack.items[self.op_stack.items.len - 1];
        self.op_stack.items.len -= 1;
        return v;
    }

    fn popAny(self: *LiftContext) !u32 {
        const top = &self.ctrl_stack.items[self.ctrl_stack.items.len - 1];
        if (self.op_stack.items.len == top.stack_height and top.unreachable_state) {
            return try self.func.newValue(self.alloc, .i32, self.cur_bb);
        }
        if (self.op_stack.items.len <= top.stack_height) return error.StackUnderflow;
        const v = self.op_stack.items[self.op_stack.items.len - 1];
        self.op_stack.items.len -= 1;
        return v;
    }

    fn popSlice(self: *LiftContext, types: []const ValType) ![]u32 {
        const out = try self.alloc.alloc(u32, types.len);
        var i: usize = types.len;
        while (i > 0) {
            i -= 1;
            out[i] = try self.popVal(types[i]);
        }
        return out;
    }

    fn pushSlice(self: *LiftContext, vals: []const u32) !void {
        for (vals) |v| try self.pushVal(v);
    }

    fn labelTypes(frame: *const ControlFrame) []const ValType {
        return if (frame.kind == .Loop) frame.start_types else frame.end_types;
    }

    fn labelTargetBb(frame: *const ControlFrame) u32 {
        return if (frame.kind == .Loop) frame.header_bb else frame.cont_bb;
    }

    fn buildBranchEdge(self: *LiftContext, frame_idx: usize) !BranchEdge {
        const frame = &self.ctrl_stack.items[frame_idx];
        const ltypes = labelTypes(frame);
        const target = labelTargetBb(frame);
        var edge = BranchEdge{ .target = target };

        // Peek top ltypes.len values from operand stack (if unreachable, synthesize placeholders)
        const base = self.op_stack.items.len;
        const top = &self.ctrl_stack.items[self.ctrl_stack.items.len - 1];
        if (base >= top.stack_height + ltypes.len) {
            const start = base - ltypes.len;
            for (0..ltypes.len) |i| {
                try edge.args.append(self.alloc, self.op_stack.items[start + i]);
            }
        } else if (top.unreachable_state) {
            for (ltypes) |ty| {
                const ph = try self.func.newValue(self.alloc, ty, self.cur_bb);
                try edge.args.append(self.alloc, ph);
            }
        } else {
            return error.StackUnderflow;
        }
        // Thread locals into block params on target block (params after label values)
        const expected_total = ltypes.len + self.locals.len;
        while (self.func.blocks.items[target].params.items.len < expected_total) {
            const loc_idx = self.func.blocks.items[target].params.items.len - ltypes.len;
            _ = try self.func.addBlockParam(self.alloc, target, self.local_types[loc_idx]);
        }
        for (self.locals) |lv| {
            try edge.args.append(self.alloc, lv);
        }
        return edge;
    }

    pub fn liftFunction(
        alloc: std.mem.Allocator,
        types: []const FuncType,
        sig: FuncType,
        extra_locals: []const ValType,
        code: []const u8,
    ) !SsaFunction {
        const total_locals = sig.params.len + extra_locals.len;
        const ltypes = try alloc.alloc(ValType, total_locals);
        @memcpy(ltypes[0..sig.params.len], sig.params);
        @memcpy(ltypes[sig.params.len..], extra_locals);

        var ctx = LiftContext{
            .alloc = alloc,
            .types = types,
            .func = SsaFunction{ .results = sig.results },
            .locals = try alloc.alloc(u32, total_locals),
            .local_types = ltypes,
            .cur_bb = 0,
        };

        const entry_bb = try ctx.func.newBlock(alloc);
        const exit_bb = try ctx.func.newBlock(alloc);
        ctx.cur_bb = entry_bb;

        for (sig.params, 0..) |ty, i| {
            ctx.locals[i] = try ctx.func.addBlockParam(alloc, entry_bb, ty);
        }
        for (extra_locals, 0..) |ty, i| {
            const z = try ctx.func.newValue(alloc, ty, entry_bb);
            const op: ssa.SsaOp = if (ty == .i64) .ConstI64 else .ConstI32;
            try ctx.func.emitInst(alloc, entry_bb, .{ .op = op, .dst = z, .imm64 = 0 });
            ctx.locals[sig.params.len + i] = z;
        }

        // Exit block receives function results + locals
        for (sig.results) |ty| {
            _ = try ctx.func.addBlockParam(alloc, exit_bb, ty);
        }
        for (ltypes) |ty| {
            _ = try ctx.func.addBlockParam(alloc, exit_bb, ty);
        }

        const entry_snap = try alloc.dupe(u32, ctx.locals);
        try ctx.ctrl_stack.append(alloc, .{
            .kind = .Function,
            .start_types = &.{},
            .end_types = sig.results,
            .stack_height = 0,
            .unreachable_state = false,
            .header_bb = entry_bb,
            .cont_bb = exit_bb,
            .else_bb = 0,
            .entry_locals = entry_snap,
        });

        var reader = dec.Reader{ .bytes = code };
        while (!reader.eof()) {
            const raw_op = try reader.readByte();
            const op: Opcode = @enumFromInt(raw_op);
            switch (op) {
                .nop => {},
                .@"unreachable" => {
                    if (!ctx.isUnreachable()) {
                        ctx.func.blocks.items[ctx.cur_bb].term = .Unreachable;
                        ctx.markUnreachable();
                    }
                },
                .block => {
                    const bt = try reader.readBlockType();
                    const btypes = ctx.resolveBlockTypes(bt);
                    const start_vals = try ctx.popSlice(btypes.start);
                    const body_bb = try ctx.func.newBlock(alloc);
                    const cont_bb = try ctx.func.newBlock(alloc);

                    // Create block params on cont_bb for end_types + locals
                    for (btypes.end) |ty| _ = try ctx.func.addBlockParam(alloc, cont_bb, ty);
                    for (ctx.local_types) |ty| _ = try ctx.func.addBlockParam(alloc, cont_bb, ty);

                    // Jump current block into body_bb (if reachable)
                    if (!ctx.isUnreachable()) {
                        ctx.func.blocks.items[ctx.cur_bb].term = .{ .Jump = .{ .target = body_bb } };
                    }
                    ctx.cur_bb = body_bb;
                    const snap = try alloc.dupe(u32, ctx.locals);
                    try ctx.ctrl_stack.append(alloc, .{
                        .kind = .Block,
                        .start_types = btypes.start,
                        .end_types = btypes.end,
                        .stack_height = ctx.op_stack.items.len,
                        .unreachable_state = ctx.isUnreachable(),
                        .header_bb = body_bb,
                        .cont_bb = cont_bb,
                        .else_bb = 0,
                        .entry_locals = snap,
                    });
                    try ctx.pushSlice(start_vals);
                },
                .loop => {
                    const bt = try reader.readBlockType();
                    const btypes = ctx.resolveBlockTypes(bt);
                    const start_vals = try ctx.popSlice(btypes.start);
                    const header_bb = try ctx.func.newBlock(alloc);
                    const cont_bb = try ctx.func.newBlock(alloc);

                    // Loop header receives start_types + locals as block params!
                    var init_edge = BranchEdge{ .target = header_bb };
                    var loop_params = try alloc.alloc(u32, btypes.start.len);
                    for (btypes.start, 0..) |ty, i| {
                        loop_params[i] = try ctx.func.addBlockParam(alloc, header_bb, ty);
                        try init_edge.args.append(alloc, start_vals[i]);
                    }
                    for (ctx.local_types, 0..) |ty, li| {
                        const lp = try ctx.func.addBlockParam(alloc, header_bb, ty);
                        try init_edge.args.append(alloc, ctx.locals[li]);
                        ctx.locals[li] = lp;
                    }
                    for (btypes.end) |ty| _ = try ctx.func.addBlockParam(alloc, cont_bb, ty);
                    for (ctx.local_types) |ty| _ = try ctx.func.addBlockParam(alloc, cont_bb, ty);

                    if (!ctx.isUnreachable()) {
                        ctx.func.blocks.items[ctx.cur_bb].term = .{ .Jump = init_edge };
                    }
                    ctx.cur_bb = header_bb;
                    const snap = try alloc.dupe(u32, ctx.locals);
                    try ctx.ctrl_stack.append(alloc, .{
                        .kind = .Loop,
                        .start_types = btypes.start,
                        .end_types = btypes.end,
                        .stack_height = ctx.op_stack.items.len,
                        .unreachable_state = ctx.isUnreachable(),
                        .header_bb = header_bb,
                        .cont_bb = cont_bb,
                        .else_bb = 0,
                        .entry_locals = snap,
                    });
                    try ctx.pushSlice(loop_params);
                },
                .@"if" => {
                    const bt = try reader.readBlockType();
                    const btypes = ctx.resolveBlockTypes(bt);
                    const cond = try ctx.popVal(.i32);
                    const start_vals = try ctx.popSlice(btypes.start);

                    const then_bb = try ctx.func.newBlock(alloc);
                    const else_bb = try ctx.func.newBlock(alloc);
                    const cont_bb = try ctx.func.newBlock(alloc);

                    for (btypes.end) |ty| _ = try ctx.func.addBlockParam(alloc, cont_bb, ty);
                    for (ctx.local_types) |ty| _ = try ctx.func.addBlockParam(alloc, cont_bb, ty);

                    if (!ctx.isUnreachable()) {
                        ctx.func.blocks.items[ctx.cur_bb].term = .{
                            .BrIf = .{
                                .cond = cond,
                                .true_edge = .{ .target = then_bb },
                                .false_edge = .{ .target = else_bb },
                            },
                        };
                    }
                    ctx.cur_bb = then_bb;
                    const snap = try alloc.dupe(u32, ctx.locals);
                    try ctx.ctrl_stack.append(alloc, .{
                        .kind = .If,
                        .start_types = btypes.start,
                        .end_types = btypes.end,
                        .stack_height = ctx.op_stack.items.len,
                        .unreachable_state = ctx.isUnreachable(),
                        .header_bb = then_bb,
                        .cont_bb = cont_bb,
                        .else_bb = else_bb,
                        .entry_locals = snap,
                    });
                    try ctx.pushSlice(start_vals);
                },
                .@"else" => {
                    const frame = &ctx.ctrl_stack.items[ctx.ctrl_stack.items.len - 1];
                    if (frame.kind != .If) return error.InvalidElse;

                    // Connect end of then-branch to cont_bb
                    if (!frame.unreachable_state) {
                        const res_vals = try ctx.popSlice(frame.end_types);
                        var edge = BranchEdge{ .target = frame.cont_bb };
                        for (res_vals) |v| try edge.args.append(alloc, v);
                        for (ctx.locals) |lv| try edge.args.append(alloc, lv);
                        ctx.func.blocks.items[ctx.cur_bb].term = .{ .Jump = edge };
                    }

                    // Switch to else_bb with entry locals & start_types
                    frame.has_else = true;
                    ctx.op_stack.items.len = frame.stack_height;
                    @memcpy(ctx.locals, frame.entry_locals);
                    const outer_unreach = if (ctx.ctrl_stack.items.len >= 2)
                        ctx.ctrl_stack.items[ctx.ctrl_stack.items.len - 2].unreachable_state
                    else
                        false;
                    frame.unreachable_state = outer_unreach;
                    ctx.cur_bb = frame.else_bb;

                    // Reconstruct start_types values if any from entry locals/params (for void/0-arg ifs, empty)
                    for (frame.start_types) |ty| {
                        const pv = try ctx.func.addBlockParam(alloc, frame.else_bb, ty);
                        try ctx.pushVal(pv);
                    }
                },
                .end => {
                    const frame = ctx.ctrl_stack.items[ctx.ctrl_stack.items.len - 1];
                    // If If without Else, emit fallthrough jump from else_bb -> cont_bb
                    if (frame.kind == .If and !frame.has_else) {
                        var else_edge = BranchEdge{ .target = frame.cont_bb };
                        for (frame.end_types) |ty| {
                            const ph = try ctx.func.newValue(alloc, ty, frame.else_bb);
                            try else_edge.args.append(alloc, ph);
                        }
                        for (frame.entry_locals) |lv| try else_edge.args.append(alloc, lv);
                        ctx.func.blocks.items[frame.else_bb].term = .{ .Jump = else_edge };
                    }

                    if (!frame.unreachable_state) {
                        const res_vals = try ctx.popSlice(frame.end_types);
                        var fall_edge = BranchEdge{ .target = frame.cont_bb };
                        for (res_vals) |v| try fall_edge.args.append(alloc, v);
                        for (ctx.locals) |lv| try fall_edge.args.append(alloc, lv);
                        ctx.func.blocks.items[ctx.cur_bb].term = .{ .Jump = fall_edge };
                    }

                    ctx.ctrl_stack.items.len -= 1;
                    ctx.op_stack.items.len = frame.stack_height;

                    // Continuation block becomes active; push its block params onto stack and update locals
                    const cont_params = ctx.func.blocks.items[frame.cont_bb].params.items;
                    for (0..frame.end_types.len) |i| {
                        try ctx.pushVal(cont_params[i]);
                    }
                    for (0..ctx.locals.len) |li| {
                        ctx.locals[li] = cont_params[frame.end_types.len + li];
                    }
                    ctx.cur_bb = frame.cont_bb;

                    if (ctx.ctrl_stack.items.len == 0) {
                        var ret_list: std.ArrayListUnmanaged(u32) = .empty;
                        const rvals = try ctx.popSlice(sig.results);
                        for (rvals) |rv| try ret_list.append(alloc, rv);
                        ctx.func.blocks.items[exit_bb].term = .{ .Return = ret_list };
                        break;
                    }
                },
                .br => {
                    const depth = try reader.readUleb();
                    const target_idx = ctx.ctrl_stack.items.len - 1 - depth;
                    if (!ctx.isUnreachable()) {
                        const edge = try ctx.buildBranchEdge(target_idx);
                        ctx.func.blocks.items[ctx.cur_bb].term = .{ .Jump = edge };
                        ctx.markUnreachable();
                    }
                },
                .br_if => {
                    const depth = try reader.readUleb();
                    const target_idx = ctx.ctrl_stack.items.len - 1 - depth;
                    const cond = try ctx.popVal(.i32);
                    if (!ctx.isUnreachable()) {
                        const true_edge = try ctx.buildBranchEdge(target_idx);
                        const fall_bb = try ctx.func.newBlock(alloc);
                        ctx.func.blocks.items[ctx.cur_bb].term = .{
                            .BrIf = .{
                                .cond = cond,
                                .true_edge = true_edge,
                                .false_edge = .{ .target = fall_bb },
                            },
                        };
                        ctx.cur_bb = fall_bb;
                    }
                },
                .br_table => {
                    const count = try reader.readUleb();
                    var edges: std.ArrayListUnmanaged(BranchEdge) = .empty;
                    for (0..count) |_| {
                        const d = try reader.readUleb();
                        if (!ctx.isUnreachable()) {
                            const tidx = ctx.ctrl_stack.items.len - 1 - d;
                            try edges.append(alloc, try ctx.buildBranchEdge(tidx));
                        }
                    }
                    const def_d = try reader.readUleb();
                    const idx_val = try ctx.popVal(.i32);
                    if (!ctx.isUnreachable()) {
                        const tidx = ctx.ctrl_stack.items.len - 1 - def_d;
                        const def_edge = try ctx.buildBranchEdge(tidx);
                        ctx.func.blocks.items[ctx.cur_bb].term = .{
                            .BrTable = .{
                                .index = idx_val,
                                .edges = edges,
                                .default_edge = def_edge,
                            },
                        };
                        ctx.markUnreachable();
                    }
                },
                .@"return" => {
                    if (!ctx.isUnreachable()) {
                        const edge = try ctx.buildBranchEdge(0);
                        ctx.func.blocks.items[ctx.cur_bb].term = .{ .Jump = edge };
                        ctx.markUnreachable();
                    }
                },
                .call => {
                    const fn_idx = try reader.readUleb();
                    const callee_sig = types[fn_idx % types.len];
                    const args = try ctx.popSlice(callee_sig.params);
                    const a0: u32 = if (args.len > 0) args[0] else 0;
                    const a1: u32 = if (args.len > 1) args[1] else 0;
                    if (!ctx.isUnreachable()) {
                        for (callee_sig.results) |rty| {
                            const dst = try ctx.func.newValue(alloc, rty, ctx.cur_bb);
                            try ctx.func.emitInst(alloc, ctx.cur_bb, .{
                                .op = .Call,
                                .dst = dst,
                                .arg0 = a0,
                                .arg1 = a1,
                                .imm64 = @intCast(fn_idx),
                            });
                            try ctx.pushVal(dst);
                        }
                    }
                },
                .drop => {
                    _ = try ctx.popAny();
                },
                .select => {
                    const cond = try ctx.popVal(.i32);
                    const v2 = try ctx.popAny();
                    const v1 = try ctx.popAny();
                    if (!ctx.isUnreachable()) {
                        const dst = try ctx.func.newValue(alloc, ctx.func.values.items[v1].ty, ctx.cur_bb);
                        try ctx.func.emitInst(alloc, ctx.cur_bb, .{
                            .op = .Select,
                            .dst = dst,
                            .arg0 = v1,
                            .arg1 = v2,
                            .arg2 = cond,
                        });
                        try ctx.pushVal(dst);
                    }
                },
                .local_get => {
                    const idx = try reader.readUleb();
                    if (!ctx.isUnreachable()) {
                        try ctx.pushVal(ctx.locals[idx]);
                    } else {
                        try ctx.pushVal(try ctx.func.newValue(alloc, ctx.local_types[idx], ctx.cur_bb));
                    }
                },
                .local_set => {
                    const idx = try reader.readUleb();
                    const v = try ctx.popVal(ctx.local_types[idx]);
                    if (!ctx.isUnreachable()) {
                        const cpy = try ctx.func.newValue(alloc, ctx.local_types[idx], ctx.cur_bb);
                        try ctx.func.emitInst(alloc, ctx.cur_bb, .{ .op = .Copy, .dst = cpy, .arg0 = v });
                        ctx.locals[idx] = cpy;
                    }
                },
                .local_tee => {
                    const idx = try reader.readUleb();
                    const v = try ctx.popVal(ctx.local_types[idx]);
                    if (!ctx.isUnreachable()) {
                        const cpy = try ctx.func.newValue(alloc, ctx.local_types[idx], ctx.cur_bb);
                        try ctx.func.emitInst(alloc, ctx.cur_bb, .{ .op = .Copy, .dst = cpy, .arg0 = v });
                        ctx.locals[idx] = cpy;
                        try ctx.pushVal(cpy);
                    } else {
                        try ctx.pushVal(v);
                    }
                },
                .i32_load => {
                    _ = try reader.readUleb(); // align
                    const off = try reader.readUleb();
                    const addr = try ctx.popVal(.i32);
                    if (!ctx.isUnreachable()) {
                        const dst = try ctx.func.newValue(alloc, .i32, ctx.cur_bb);
                        try ctx.func.emitInst(alloc, ctx.cur_bb, .{ .op = .LoadI32, .dst = dst, .arg0 = addr, .imm64 = @intCast(off) });
                        try ctx.pushVal(dst);
                    }
                },
                .i32_store => {
                    _ = try reader.readUleb(); // align
                    const off = try reader.readUleb();
                    const val = try ctx.popVal(.i32);
                    const addr = try ctx.popVal(.i32);
                    if (!ctx.isUnreachable()) {
                        try ctx.func.emitInst(alloc, ctx.cur_bb, .{ .op = .StoreI32, .dst = null, .arg0 = addr, .arg1 = val, .imm64 = @intCast(off) });
                    }
                },
                .i32_const => {
                    const val = try reader.readSleb32();
                    if (!ctx.isUnreachable()) {
                        const dst = try ctx.func.newValue(alloc, .i32, ctx.cur_bb);
                        try ctx.func.emitInst(alloc, ctx.cur_bb, .{ .op = .ConstI32, .dst = dst, .imm64 = val });
                        try ctx.pushVal(dst);
                    }
                },
                .i64_const => {
                    const val = try reader.readSleb64();
                    if (!ctx.isUnreachable()) {
                        const dst = try ctx.func.newValue(alloc, .i64, ctx.cur_bb);
                        try ctx.func.emitInst(alloc, ctx.cur_bb, .{ .op = .ConstI64, .dst = dst, .imm64 = val });
                        try ctx.pushVal(dst);
                    }
                },
                .i32_eqz => {
                    const v = try ctx.popVal(.i32);
                    if (!ctx.isUnreachable()) {
                        const dst = try ctx.func.newValue(alloc, .i32, ctx.cur_bb);
                        try ctx.func.emitInst(alloc, ctx.cur_bb, .{ .op = .EqzI32, .dst = dst, .arg0 = v });
                        try ctx.pushVal(dst);
                    }
                },
                .i32_eq, .i32_lt_s, .i32_gt_s, .i32_add, .i32_sub, .i32_mul, .i32_and, .i32_or, .i32_xor => {
                    const rhs = try ctx.popVal(.i32);
                    const lhs = try ctx.popVal(.i32);
                    if (!ctx.isUnreachable()) {
                        const sop: ssa.SsaOp = switch (op) {
                            .i32_eq => .EqI32,
                            .i32_lt_s => .LtSI32,
                            .i32_gt_s => .GtSI32,
                            .i32_add => .AddI32,
                            .i32_sub => .SubI32,
                            .i32_mul => .MulI32,
                            .i32_and => .AndI32,
                            .i32_or => .OrI32,
                            .i32_xor => .XorI32,
                            else => unreachable,
                        };
                        const dst = try ctx.func.newValue(alloc, .i32, ctx.cur_bb);
                        try ctx.func.emitInst(alloc, ctx.cur_bb, .{ .op = sop, .dst = dst, .arg0 = lhs, .arg1 = rhs });
                        try ctx.pushVal(dst);
                    }
                },
                .i64_add, .i64_mul => {
                    const rhs = try ctx.popVal(.i64);
                    const lhs = try ctx.popVal(.i64);
                    if (!ctx.isUnreachable()) {
                        const sop: ssa.SsaOp = if (op == .i64_add) .AddI64 else .MulI64;
                        const dst = try ctx.func.newValue(alloc, .i64, ctx.cur_bb);
                        try ctx.func.emitInst(alloc, ctx.cur_bb, .{ .op = sop, .dst = dst, .arg0 = lhs, .arg1 = rhs });
                        try ctx.pushVal(dst);
                    }
                },
                .i32_wrap_i64 => {
                    const v = try ctx.popVal(.i64);
                    if (!ctx.isUnreachable()) {
                        const dst = try ctx.func.newValue(alloc, .i32, ctx.cur_bb);
                        try ctx.func.emitInst(alloc, ctx.cur_bb, .{ .op = .WrapI64, .dst = dst, .arg0 = v });
                        try ctx.pushVal(dst);
                    }
                },
                .i64_extend_i32_s => {
                    const v = try ctx.popVal(.i32);
                    if (!ctx.isUnreachable()) {
                        const dst = try ctx.func.newValue(alloc, .i64, ctx.cur_bb);
                        try ctx.func.emitInst(alloc, ctx.cur_bb, .{ .op = .ExtendI32S, .dst = dst, .arg0 = v });
                        try ctx.pushVal(dst);
                    }
                },
            }
        }
        return ctx.func;
    }
};
