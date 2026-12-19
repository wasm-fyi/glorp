const std = @import("std");
const parser = @import("parser.zig");
const corpus = @import("corpus.zig");

var arena_buf: [256 * 1024]u8 = undefined;

fn mix64(h_in: u64, v: u64) u64 {
    var h = h_in ^ v;
    h *%= 0x100000001b3;
    h ^= h >> 33;
    h *%= 0xff51afd7ed558ccd;
    h ^= h >> 33;
    return h;
}

fn hashModule(mod: *const parser.WatModule) u64 {
    var h: u64 = 0xcbf29ce484222325;
    h = mix64(h, mod.types.items.len);
    h = mix64(h, mod.funcs.items.len);
    h = mix64(h, mod.globals.items.len);
    h = mix64(h, mod.exports.items.len);
    h = mix64(h, mod.data_segs.items.len);
    h = mix64(h, mod.elem_segs.items.len);
    h = mix64(h, mod.instrs.items.len);
    h = mix64(h, mod.folded_nodes_unfolded);
    h = mix64(h, mod.table_count);
    h = mix64(h, mod.mem_pages_min);
    if (mod.start_func) |sf| h = mix64(h, sf + 1);

    for (mod.types.items) |t| {
        h = mix64(h, (@as(u64, t.param_count) << 8) | t.result_count);
        for (0..t.param_count) |i| h = mix64(h, @intFromEnum(t.params[i]));
        for (0..t.result_count) |i| h = mix64(h, @intFromEnum(t.results[i]));
    }
    for (mod.funcs.items) |f| {
        h = mix64(h, f.type_idx);
        h = mix64(h, f.local_count);
        h = mix64(h, f.instr_len);
    }
    for (mod.instrs.items) |ins| {
        h = mix64(h, @intFromEnum(ins.op));
        h = mix64(h, ins.imm_u32);
        h = mix64(h, @as(u64, @bitCast(ins.imm_i64)));
        h = mix64(h, (@as(u64, ins.block_result_count) << 8) | @intFromEnum(ins.block_result0));
    }
    for (mod.data_segs.items) |ds| {
        h = mix64(h, ds.offset);
        h = mix64(h, ds.decoded_len);
        h = mix64(h, ds.hash);
    }
    for (mod.elem_segs.items) |es| {
        h = mix64(h, es.offset);
        h = mix64(h, es.func_count);
        for (0..es.func_count) |i| h = mix64(h, es.func_indices[i]);
    }
    return h;
}

fn verifyKat(alloc: std.mem.Allocator) u64 {
    // 1. Folded fib: verify unfolded instruction order (post-order) & $label resolution
    var p1 = parser.Parser.init(alloc, corpus.WAT_FIB_FOLDED);
    const m1 = p1.parseModule() catch return 0xDEAD0001;
    if (m1.funcs.items.len != 1 or m1.folded_nodes_unfolded < 10) return 0xDEAD0002;
    // Check `br $next` resolved to depth 0 and `br_if $done` resolved to depth 1
    var saw_br0 = false;
    var saw_brif1 = false;
    for (m1.instrs.items) |ins| {
        if (ins.op == .br and ins.imm_u32 == 0) saw_br0 = true;
        if (ins.op == .br_if and ins.imm_u32 == 1) saw_brif1 = true;
    }
    if (!saw_br0 or !saw_brif1) return 0xDEAD0003;

    // 2. Multi-value + reference-types + elem segment
    var p2 = parser.Parser.init(alloc, corpus.WAT_MULTIVALUE_DISPATCH);
    const m2 = p2.parseModule() catch return 0xDEAD0004;
    if (m2.types.items.len < 1 or m2.types.items[0].result_count != 2) return 0xDEAD0005;
    if (m2.elem_segs.items.len != 1 or m2.elem_segs.items[0].func_count != 2) return 0xDEAD0006;

    // 3. Data segment hex escape decoding ("glorp-wasm2\00\01\02\ff\n\t\"\\" = 19 bytes)
    var p3 = parser.Parser.init(alloc, corpus.WAT_DATA_MEMORY);
    const m3 = p3.parseModule() catch return 0xDEAD0007;
    if (m3.data_segs.items.len != 2 or m3.data_segs.items[0].decoded_len != 19) return 0xDEAD0008;
    if (m3.start_func == null) return 0xDEAD0009;

    // 4. Malformed missing label must fail cleanly with UnknownSymbol
    var p4 = parser.Parser.init(alloc, corpus.WAT_MALFORMED_LABEL);
    if (p4.parseModule()) |_| {
        return 0xDEAD000A;
    } else |err| {
        if (err != error.UnknownSymbol) return 0xDEAD000B;
    }

    return 0;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    const kat_err = verifyKat(alloc);
    if (kat_err != 0) return kat_err;

    const sources = [_][]const u8{
        corpus.WAT_FIB_FOLDED,
        corpus.WAT_MULTIVALUE_DISPATCH,
        corpus.WAT_DATA_MEMORY,
        corpus.WAT_NESTED_COMMENTS_AND_LINEAR,
    };

    var h: u64 = 0xcbf29ce484222325;
    // Parse all modules across 8 iterations resetting FixedBufferAllocator each pass
    for (0..8) |_| {
        fba.reset();
        for (sources) |src| {
            var p = parser.Parser.init(alloc, src);
            const m = p.parseModule() catch return 0xDEAD0100;
            h = mix64(h, hashModule(&m));
        }
    }
    return h;
}
