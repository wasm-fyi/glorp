const std = @import("std");
const codec = @import("wasm_codec.zig");
const cfg = @import("cfg.zig");

pub const COUNTER_BASE: i32 = 0x4000;
pub const BITMAP_BASE: i32 = 0x6000;

pub const InstrumentationPlan = struct {
    total_edges: u32,
    counter_bytes: u32,
    bitmap_bytes: u32,
    func_cfgs: []cfg.FuncCfg,
    instrumented_wasm: []u8,
};

fn emitEdgeProbe(list: *std.ArrayListUnmanaged(codec.Insn), alloc: std.mem.Allocator, edge_id: u32) !void {
    const cnt_addr: i32 = COUNTER_BASE + @as(i32, @intCast(edge_id * 4));
    const byte_addr: i32 = BITMAP_BASE + @as(i32, @intCast(edge_id >> 3));
    const bit_mask: i32 = @as(i32, 1) << @intCast(edge_id & 7);

    // Counter increment: *(cnt_addr) += 1
    try list.append(alloc, .{ .opcode = 0x41, .imm_i32 = cnt_addr }); // i32.const
    try list.append(alloc, .{ .opcode = 0x41, .imm_i32 = cnt_addr }); // i32.const
    try list.append(alloc, .{ .opcode = 0x28, .mem = .{ .align_log2 = 2, .offset = 0 } }); // i32.load
    try list.append(alloc, .{ .opcode = 0x41, .imm_i32 = 1 }); // i32.const 1
    try list.append(alloc, .{ .opcode = 0x6A }); // i32.add
    try list.append(alloc, .{ .opcode = 0x36, .mem = .{ .align_log2 = 2, .offset = 0 } }); // i32.store

    // Bitmap bit set: *(byte_addr) |= bit_mask
    try list.append(alloc, .{ .opcode = 0x41, .imm_i32 = byte_addr }); // i32.const
    try list.append(alloc, .{ .opcode = 0x41, .imm_i32 = byte_addr }); // i32.const
    try list.append(alloc, .{ .opcode = 0x2D, .mem = .{ .align_log2 = 0, .offset = 0 } }); // i32.load8_u
    try list.append(alloc, .{ .opcode = 0x41, .imm_i32 = bit_mask }); // i32.const
    try list.append(alloc, .{ .opcode = 0x72 }); // i32.or
    try list.append(alloc, .{ .opcode = 0x3A, .mem = .{ .align_log2 = 0, .offset = 0 } }); // i32.store8
}

fn emitBulkZeroInit(list: *std.ArrayListUnmanaged(codec.Insn), alloc: std.mem.Allocator, total_edges: u32) !void {
    const cnt_len: i32 = @intCast(total_edges * 4);
    const bmp_len: i32 = @intCast((total_edges + 7) >> 3);

    // memory.fill(COUNTER_BASE, 0, cnt_len)
    try list.append(alloc, .{ .opcode = 0x41, .imm_i32 = COUNTER_BASE });
    try list.append(alloc, .{ .opcode = 0x41, .imm_i32 = 0 });
    try list.append(alloc, .{ .opcode = 0x41, .imm_i32 = cnt_len });
    try list.append(alloc, .{ .opcode = 0xFC, .sub_opcode = 11, .mem_idx0 = 0 });

    // memory.fill(BITMAP_BASE, 0, bmp_len)
    try list.append(alloc, .{ .opcode = 0x41, .imm_i32 = BITMAP_BASE });
    try list.append(alloc, .{ .opcode = 0x41, .imm_i32 = 0 });
    try list.append(alloc, .{ .opcode = 0x41, .imm_i32 = bmp_len });
    try list.append(alloc, .{ .opcode = 0xFC, .sub_opcode = 11, .mem_idx0 = 0 });
}

pub fn instrumentModule(alloc: std.mem.Allocator, raw_wasm: []const u8) !InstrumentationPlan {
    var mod = try codec.decodeModule(alloc, raw_wasm);
    const func_cfgs = try alloc.alloc(cfg.FuncCfg, mod.funcs.len);

    var next_edge_id: u32 = 0;
    for (mod.funcs, 0..) |f, fi| {
        func_cfgs[fi] = try cfg.buildFuncCfg(alloc, @intCast(fi), f.insns, &next_edge_id);
    }

    const new_funcs = try alloc.alloc(codec.FuncBody, mod.funcs.len + 1);

    for (mod.funcs, 0..) |f, fi| {
        const fcfg = func_cfgs[fi];
        var out_insns: std.ArrayListUnmanaged(codec.Insn) = .empty;
        var edge_cursor: usize = 0;

        for (f.insns, 0..) |insn, idx| {
            while (edge_cursor < fcfg.edges.len and fcfg.edges[edge_cursor].insert_at_insn == idx) {
                try emitEdgeProbe(&out_insns, alloc, fcfg.edges[edge_cursor].edge_id);
                edge_cursor += 1;
            }
            try out_insns.append(alloc, insn);
        }

        new_funcs[fi] = .{
            .type_idx = f.type_idx,
            .locals = f.locals,
            .insns = try out_insns.toOwnedSlice(alloc),
        };
    }

    // Append dedicated __cov_init() helper function using bulk-memory memory.fill
    var init_type_idx: u32 = 0;
    var found_void_type = false;
    for (mod.types, 0..) |ft, ti| {
        if (ft.params.len == 0 and ft.results.len == 0) {
            init_type_idx = @intCast(ti);
            found_void_type = true;
            break;
        }
    }
    if (!found_void_type) {
        const new_types = try alloc.alloc(codec.FuncType, mod.types.len + 1);
        @memcpy(new_types[0..mod.types.len], mod.types);
        new_types[mod.types.len] = .{ .params = &.{}, .results = &.{} };
        init_type_idx = @intCast(mod.types.len);
        mod.types = new_types;
    }

    var init_insns: std.ArrayListUnmanaged(codec.Insn) = .empty;
    try emitBulkZeroInit(&init_insns, alloc, next_edge_id);
    try init_insns.append(alloc, .{ .opcode = 0x0B });

    new_funcs[mod.funcs.len] = .{
        .type_idx = init_type_idx,
        .locals = &.{},
        .insns = try init_insns.toOwnedSlice(alloc),
    };
    mod.funcs = new_funcs;

    const new_exports = try alloc.alloc(codec.ExportEntry, mod.exports.len + 1);
    @memcpy(new_exports[0..mod.exports.len], mod.exports);
    new_exports[mod.exports.len] = .{
        .name = "__cov_init",
        .kind = 0,
        .index = @intCast(mod.funcs.len - 1),
    };
    mod.exports = new_exports;
    if (mod.mem_initial_pages < 2) mod.mem_initial_pages = 2;

    const out_bytes = try codec.encodeModule(alloc, mod);

    return .{
        .total_edges = next_edge_id,
        .counter_bytes = next_edge_id * 4,
        .bitmap_bytes = (next_edge_id + 7) >> 3,
        .func_cfgs = func_cfgs,
        .instrumented_wasm = out_bytes,
    };
}
