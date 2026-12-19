const std = @import("std");
const codec = @import("wasm_codec.zig");

pub const EdgeKind = enum(u8) {
    entry = 0,
    fallthrough = 1,
    branch_taken = 2,
    if_then = 3,
    if_else = 4,
    loop_header = 5,
    br_table_arm = 6,
};

pub const BasicBlock = struct {
    id: u32,
    start_insn: usize,
    end_insn: usize,
};

pub const CfgEdge = struct {
    edge_id: u32,
    func_idx: u32,
    src_bb: u32,
    dst_bb: u32,
    kind: EdgeKind,
    insert_at_insn: usize,
};

pub const FuncCfg = struct {
    blocks: []BasicBlock,
    edges: []CfgEdge,
};

pub fn buildFuncCfg(
    alloc: std.mem.Allocator,
    func_idx: u32,
    insns: []const codec.Insn,
    next_edge_id: *u32,
) !FuncCfg {
    var blocks: std.ArrayListUnmanaged(BasicBlock) = .empty;
    var edges: std.ArrayListUnmanaged(CfgEdge) = .empty;

    var cur_bb_start: usize = 0;
    var cur_bb_id: u32 = 0;

    // Entry edge at start of function body
    const entry_eid = next_edge_id.*;
    next_edge_id.* += 1;
    try edges.append(alloc, .{
        .edge_id = entry_eid,
        .func_idx = func_idx,
        .src_bb = 0,
        .dst_bb = 0,
        .kind = .entry,
        .insert_at_insn = 0,
    });

    for (insns, 0..) |insn, idx| {
        const is_leader_after = switch (insn.opcode) {
            0x02, 0x03, 0x04, 0x05, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F => true,
            else => false,
        };
        if (!is_leader_after) continue;

        try blocks.append(alloc, .{
            .id = cur_bb_id,
            .start_insn = cur_bb_start,
            .end_insn = idx + 1,
        });
        const next_bb_id = cur_bb_id + 1;

        const kind: ?EdgeKind = switch (insn.opcode) {
            0x03 => .loop_header,
            0x04 => .if_then,
            0x05 => .if_else,
            0x0D => .branch_taken,
            0x0E => .br_table_arm,
            0x02, 0x0B => .fallthrough,
            else => null,
        };

        if (kind) |ek| {
            if (idx + 1 < insns.len) {
                const eid = next_edge_id.*;
                next_edge_id.* += 1;
                try edges.append(alloc, .{
                    .edge_id = eid,
                    .func_idx = func_idx,
                    .src_bb = cur_bb_id,
                    .dst_bb = next_bb_id,
                    .kind = ek,
                    .insert_at_insn = idx + 1,
                });
            }
        }

        cur_bb_id = next_bb_id;
        cur_bb_start = idx + 1;
    }

    if (cur_bb_start < insns.len) {
        try blocks.append(alloc, .{
            .id = cur_bb_id,
            .start_insn = cur_bb_start,
            .end_insn = insns.len,
        });
    }

    return .{
        .blocks = try blocks.toOwnedSlice(alloc),
        .edges = try edges.toOwnedSlice(alloc),
    };
}
