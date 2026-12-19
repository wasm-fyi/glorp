const std = @import("std");
const dec = @import("wasm_dec.zig");
const ssa = @import("ssa_ir.zig");
const lifter = @import("lifter.zig");

const ValType = dec.ValType;
const FuncType = dec.FuncType;
const BytecodeEmitter = dec.BytecodeEmitter;

var heap_buf: [512 * 1024]u8 align(16) = undefined;

fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn hashSsaFunc(f: *const ssa.SsaFunction) u64 {
    var h: u64 = 14695981039346656037;
    h = fnvMix(h, f.blocks.items.len);
    h = fnvMix(h, f.values.items.len);
    for (f.blocks.items) |b| {
        h = fnvMix(h, b.id);
        h = fnvMix(h, b.params.items.len);
        for (b.params.items) |p| h = fnvMix(h, p);
        for (b.insts.items) |inst| {
            if (inst.dead) continue;
            h = fnvMix(h, @intFromEnum(inst.op));
            h = fnvMix(h, inst.dst orelse 0xFFFFFFFF);
            h = fnvMix(h, inst.arg0);
            h = fnvMix(h, inst.arg1);
            h = fnvMix(h, @as(u64, @bitCast(inst.imm64)));
        }
        switch (b.term) {
            .Jump => |e| {
                h = fnvMix(h, 0x1000 | e.target);
                h = fnvMix(h, e.args.items.len);
            },
            .BrIf => |bi| {
                h = fnvMix(h, 0x2000 | bi.cond);
                h = fnvMix(h, bi.true_edge.target);
                h = fnvMix(h, bi.false_edge.target);
            },
            .BrTable => |bt| {
                h = fnvMix(h, 0x3000 | bt.edges.items.len);
                h = fnvMix(h, bt.default_edge.target);
            },
            .Return => |r| {
                h = fnvMix(h, 0x4000 | r.items.len);
            },
            .Unreachable => h = fnvMix(h, 0x5000),
            .None => h = fnvMix(h, 0x6000),
        }
    }
    return h;
}

// 1. Multi-value Fibonacci loop: block/loop with (i32, i64, i64) block params
fn emitFibMultiValue(alloc: std.mem.Allocator) ![]const u8 {
    var em = BytecodeEmitter{};
    // block (type 2: () -> (i64, i64))
    try em.emitOp(alloc, .block);
    try em.emitSleb32(alloc, 2);
    // push initial (n, a=0, b=1) onto stack
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .i64_const);
    try em.emitSleb64(alloc, 0);
    try em.emitOp(alloc, .i64_const);
    try em.emitSleb64(alloc, 1);
    // loop (type 1: (i32, i64, i64) -> (i64, i64))
    try em.emitOp(alloc, .loop);
    try em.emitSleb32(alloc, 1);
    // stack: [n, a, b]; pop into locals 0, 1, 2
    try em.emitOp(alloc, .local_set);
    try em.emitUleb(alloc, 2);
    try em.emitOp(alloc, .local_set);
    try em.emitUleb(alloc, 1);
    try em.emitOp(alloc, .local_tee);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .i32_eqz);
    try em.emitOp(alloc, .@"if");
    try em.emitByte(alloc, 0x40);
    // exit block with (a, b)
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 1);
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 2);
    try em.emitOp(alloc, .br);
    try em.emitUleb(alloc, 2); // break to outer block
    try em.emitOp(alloc, .end);
    // prepare next (n-1, b, a+b)
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .i32_const);
    try em.emitSleb32(alloc, 1);
    try em.emitOp(alloc, .i32_sub);
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 2);
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 1);
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 2);
    try em.emitOp(alloc, .i64_add);
    try em.emitOp(alloc, .br);
    try em.emitUleb(alloc, 0); // continue loop
    try em.emitOp(alloc, .end); // end loop
    try em.emitOp(alloc, .end); // end block
    // sum (a + b) -> return i64
    try em.emitOp(alloc, .i64_add);
    try em.emitOp(alloc, .end);
    return em.buf.items;
}

// 2. br_table state-machine dispatch with multi-value if/else and early return
fn emitBrTableMachine(alloc: std.mem.Allocator) ![]const u8 {
    var em = BytecodeEmitter{};
    try em.emitOp(alloc, .block);
    try em.emitByte(alloc, 0x7F); // result i32
    try em.emitOp(alloc, .block);
    try em.emitByte(alloc, 0x40);
    try em.emitOp(alloc, .block);
    try em.emitByte(alloc, 0x40);
    try em.emitOp(alloc, .block);
    try em.emitByte(alloc, 0x40);

    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .br_table);
    try em.emitUleb(alloc, 2);
    try em.emitUleb(alloc, 0);
    try em.emitUleb(alloc, 1);
    try em.emitUleb(alloc, 2);
    try em.emitOp(alloc, .end); // case 0
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 1);
    try em.emitOp(alloc, .i32_const);
    try em.emitSleb32(alloc, 17);
    try em.emitOp(alloc, .i32_add);
    try em.emitOp(alloc, .br);
    try em.emitUleb(alloc, 2);
    try em.emitOp(alloc, .end); // case 1
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 1);
    try em.emitOp(alloc, .i32_const);
    try em.emitSleb32(alloc, 5);
    try em.emitOp(alloc, .i32_mul);
    try em.emitOp(alloc, .@"return");
    try em.emitOp(alloc, .end); // default
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 1);
    try em.emitOp(alloc, .i32_const);
    try em.emitSleb32(alloc, 0x5A5A);
    try em.emitOp(alloc, .i32_xor);
    try em.emitOp(alloc, .end); // outer block
    try em.emitOp(alloc, .end); // func
    return em.buf.items;
}

// 3. Nested if/else returning multi-value tuple + polymorphic unreachable dead-stack pruning
fn emitNestedTupleIf(alloc: std.mem.Allocator) ![]const u8 {
    var em = BytecodeEmitter{};
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .i32_const);
    try em.emitSleb32(alloc, 10);
    try em.emitOp(alloc, .i32_lt_s);
    try em.emitOp(alloc, .@"if");
    try em.emitSleb32(alloc, 2); // () -> (i64, i64)
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .i64_extend_i32_s);
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 1);
    try em.emitOp(alloc, .i64_extend_i32_s);
    try em.emitOp(alloc, .@"else");
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .i32_const);
    try em.emitSleb32(alloc, 999);
    try em.emitOp(alloc, .i32_gt_s);
    try em.emitOp(alloc, .@"if");
    try em.emitByte(alloc, 0x40);
    try em.emitOp(alloc, .i64_const);
    try em.emitSleb64(alloc, 42);
    try em.emitOp(alloc, .@"return");
    // unreachable dead stack instructions after return!
    try em.emitOp(alloc, .i32_const);
    try em.emitSleb32(alloc, 123);
    try em.emitOp(alloc, .drop);
    try em.emitOp(alloc, .end);
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 1);
    try em.emitOp(alloc, .i64_extend_i32_s);
    try em.emitOp(alloc, .i64_const);
    try em.emitSleb64(alloc, 7);
    try em.emitOp(alloc, .i64_mul);
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .i64_extend_i32_s);
    try em.emitOp(alloc, .end);
    try em.emitOp(alloc, .i64_add);
    try em.emitOp(alloc, .end);
    return em.buf.items;
}

// 4. Memory load/store + select + call + br_if loop
fn emitMemSumLoop(alloc: std.mem.Allocator) ![]const u8 {
    var em = BytecodeEmitter{};
    try em.emitOp(alloc, .i32_const);
    try em.emitSleb32(alloc, 0);
    try em.emitOp(alloc, .local_set);
    try em.emitUleb(alloc, 2); // acc = 0

    try em.emitOp(alloc, .block);
    try em.emitByte(alloc, 0x40);
    try em.emitOp(alloc, .loop);
    try em.emitByte(alloc, 0x40);
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 1); // len
    try em.emitOp(alloc, .i32_eqz);
    try em.emitOp(alloc, .br_if);
    try em.emitUleb(alloc, 1);

    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .i32_load);
    try em.emitUleb(alloc, 2);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 2);
    try em.emitOp(alloc, .i32_add);
    try em.emitOp(alloc, .i32_const);
    try em.emitSleb32(alloc, 0);
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 1);
    try em.emitOp(alloc, .i32_const);
    try em.emitSleb32(alloc, 1);
    try em.emitOp(alloc, .i32_and);
    try em.emitOp(alloc, .select);
    try em.emitOp(alloc, .local_set);
    try em.emitUleb(alloc, 2);

    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .i32_const);
    try em.emitSleb32(alloc, 4);
    try em.emitOp(alloc, .i32_add);
    try em.emitOp(alloc, .local_set);
    try em.emitUleb(alloc, 0);

    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 1);
    try em.emitOp(alloc, .i32_const);
    try em.emitSleb32(alloc, 1);
    try em.emitOp(alloc, .i32_sub);
    try em.emitOp(alloc, .local_set);
    try em.emitUleb(alloc, 1);

    try em.emitOp(alloc, .br);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .end);
    try em.emitOp(alloc, .end);

    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 2);
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .call);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .i32_wrap_i64);
    try em.emitOp(alloc, .i32_or);
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 0);
    try em.emitOp(alloc, .local_get);
    try em.emitUleb(alloc, 2);
    try em.emitOp(alloc, .i32_store);
    try em.emitUleb(alloc, 2);
    try em.emitUleb(alloc, 4);
    try em.emitOp(alloc, .end);
    return em.buf.items;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    const types = [_]FuncType{
        .{ .params = &.{.i32}, .results = &.{.i64} }, // type 0
        .{ .params = &.{ .i32, .i64, .i64 }, .results = &.{ .i64, .i64 } }, // type 1
        .{ .params = &.{}, .results = &.{ .i64, .i64 } }, // type 2
        .{ .params = &.{ .i32, .i32 }, .results = &.{.i32} }, // type 3
        .{ .params = &.{ .i32, .i32 }, .results = &.{.i64} }, // type 4
    };

    const code1 = emitFibMultiValue(alloc) catch return 0;
    const code2 = emitBrTableMachine(alloc) catch return 0;
    const code3 = emitNestedTupleIf(alloc) catch return 0;
    const code4 = emitMemSumLoop(alloc) catch return 0;

    // Copy synthesized bytecode with @memcpy (bulk-memory) and verify SIMD vector hashing
    var h: u64 = 14695981039346656037;

    const Job = struct {
        sig: FuncType,
        extra: []const ValType,
        code: []const u8,
    };
    const jobs = [_]Job{
        .{ .sig = types[0], .extra = &.{ .i64, .i64 }, .code = code1 },
        .{ .sig = types[3], .extra = &.{}, .code = code2 },
        .{ .sig = types[4], .extra = &.{}, .code = code3 },
        .{ .sig = types[3], .extra = &.{.i32}, .code = code4 },
    };

    for (jobs) |job| {
        var func = lifter.LiftContext.liftFunction(alloc, &types, job.sig, job.extra, job.code) catch return 0;
        const ok_pre = func.verify();
        h = fnvMix(h, if (ok_pre) 1 else 0);
        h = fnvMix(h, hashSsaFunc(&func));
        const pruned = func.optimize(alloc) catch return 0;
        const ok_post = func.verify();
        h = fnvMix(h, pruned);
        h = fnvMix(h, if (ok_post) 1 else 0);
        h = fnvMix(h, hashSsaFunc(&func));
    }

    // Exercise SIMD128 summary over lifted metrics
    const v: @Vector(4, u32) = .{ @truncate(code1.len), @truncate(code2.len), @truncate(code3.len), @truncate(code4.len) };
    const s = v * @Vector(4, u32){ 17, 31, 61, 127 };
    h = fnvMix(h, @as(u64, s[0] +% s[1] +% s[2] +% s[3]));
    return h;
}
