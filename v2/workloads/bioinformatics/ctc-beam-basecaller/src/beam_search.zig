const std = @import("std");
const softmax = @import("softmax.zig");
const trie = @import("trie.zig");

pub const BEAM_WIDTH: usize = 16;

pub const BeamEntry = struct {
    node_id: u32,
    log_pb: f32,
    log_pnb: f32,
    total: f32,
};

pub const DecodeResult = struct {
    seq_len: usize,
    top_log_prob: f32,
    mean_q: f32,
    calls: [256]u8,
    phred_q: [256]i32,
};

/// Open-addressed hash table mapping `node_id -> index in next_beam` for O(1) beam merge.
const BeamMergeMap = struct {
    keys: []u32,
    vals: []u32,
    mask: usize,

    pub fn init(allocator: std.mem.Allocator, cap_pow2: usize) !BeamMergeMap {
        const keys = try allocator.alloc(u32, cap_pow2);
        const vals = try allocator.alloc(u32, cap_pow2);
        @memset(keys, std.math.maxInt(u32));
        return .{ .keys = keys, .vals = vals, .mask = cap_pow2 - 1 };
    }

    pub fn reset(self: *BeamMergeMap) void {
        @memset(self.keys, std.math.maxInt(u32));
    }

    pub fn upsert(
        self: *BeamMergeMap,
        beam: *std.ArrayList(BeamEntry),
        allocator: std.mem.Allocator,
        node_id: u32,
    ) !*BeamEntry {
        var idx = (@as(usize, node_id) *% 2654435761) & self.mask;
        while (true) {
            const k = self.keys[idx];
            if (k == node_id) {
                return &beam.items[self.vals[idx]];
            }
            if (k == std.math.maxInt(u32)) {
                const pos: u32 = @intCast(beam.items.len);
                try beam.append(allocator, .{
                    .node_id = node_id,
                    .log_pb = softmax.NEG_INF,
                    .log_pnb = softmax.NEG_INF,
                    .total = softmax.NEG_INF,
                });
                self.keys[idx] = node_id;
                self.vals[idx] = pos;
                return &beam.items[pos];
            }
            idx = (idx + 1) & self.mask;
        }
    }
};

fn beamDescCmp(_: void, a: BeamEntry, b: BeamEntry) bool {
    if (a.total != b.total) return a.total > b.total;
    return a.node_id < b.node_id;
}

/// Runs Graves/Hannun CTC Prefix Beam Search over `logits[0..T][0..5]`.
pub fn decodeCtcBeam(
    allocator: std.mem.Allocator,
    logits: []const [softmax.NUM_CLASSES]f32,
) !DecodeResult {
    var prefix_trie = try trie.PrefixTrie.init(allocator, 2048);
    var cur_beam = try std.ArrayList(BeamEntry).initCapacity(allocator, BEAM_WIDTH * 2);
    var next_beam = try std.ArrayList(BeamEntry).initCapacity(allocator, BEAM_WIDTH * 6);
    var merge_map = try BeamMergeMap.init(allocator, 256);

    try cur_beam.append(allocator, .{
        .node_id = 0,
        .log_pb = 0.0,
        .log_pnb = softmax.NEG_INF,
        .total = 0.0,
    });

    // Track per-frame winning class posterior for Phred Q-score estimation
    var frame_max_prob = try allocator.alloc(f32, logits.len);
    var frame_cls = try allocator.alloc(u8, logits.len);

    for (logits, 0..) |raw_frame, t| {
        const lp = softmax.logSoftmax5Simd(raw_frame);

        // Record frame max non-blank posterior for base Phred Q-score
        var best_c: u8 = 0;
        var best_lp: f32 = lp[0];
        for (1..softmax.NUM_CLASSES) |c| {
            if (lp[c] > best_lp) {
                best_lp = lp[c];
                best_c = @intCast(c);
            }
        }
        frame_cls[t] = best_c;
        frame_max_prob[t] = @floatCast(@exp(@as(f64, best_lp)));

        next_beam.clearRetainingCapacity();
        merge_map.reset();

        for (cur_beam.items) |hyp| {
            const p_tot = softmax.logSumExp2(hyp.log_pb, hyp.log_pnb);
            const last_base = prefix_trie.nodes.items[hyp.node_id].base;

            // 1. Blank transition: stays on hyp.node_id
            {
                const dst = try merge_map.upsert(&next_beam, allocator, hyp.node_id);
                dst.log_pb = softmax.logSumExp2(dst.log_pb, p_tot + lp[0]);
            }

            // 2. Nucleotide transitions c in {1:A, 2:C, 3:G, 4:T}
            for (1..softmax.NUM_CLASSES) |cu| {
                const c: u8 = @intCast(cu);
                if (c == last_base) {
                    // Repeat without intervening blank collapses onto hyp.node_id
                    const stay = try merge_map.upsert(&next_beam, allocator, hyp.node_id);
                    stay.log_pnb = softmax.logSumExp2(stay.log_pnb, hyp.log_pnb + lp[cu]);

                    // Repeat separated by blank extends prefix with c
                    const child = try prefix_trie.getOrInsertChild(hyp.node_id, c);
                    const ext = try merge_map.upsert(&next_beam, allocator, child);
                    ext.log_pnb = softmax.logSumExp2(ext.log_pnb, hyp.log_pb + lp[cu]);
                } else {
                    const child = try prefix_trie.getOrInsertChild(hyp.node_id, c);
                    const ext = try merge_map.upsert(&next_beam, allocator, child);
                    ext.log_pnb = softmax.logSumExp2(ext.log_pnb, p_tot + lp[cu]);
                }
            }
        }

        for (next_beam.items) |*e| {
            e.total = softmax.logSumExp2(e.log_pb, e.log_pnb);
        }

        std.sort.pdq(BeamEntry, next_beam.items, {}, beamDescCmp);
        if (next_beam.items.len > BEAM_WIDTH) {
            next_beam.shrinkRetainingCapacity(BEAM_WIDTH);
        }

        cur_beam.clearRetainingCapacity();
        try cur_beam.appendSlice(allocator, next_beam.items);
    }

    const best = cur_beam.items[0];
    var res: DecodeResult = undefined;
    res.top_log_prob = best.total;
    res.seq_len = prefix_trie.reconstructBases(best.node_id, &res.calls);

    // Map frame posteriors to called bases & compute Phred Q = -10 * log10(1 - p)
    var q_sum: f32 = 0.0;
    var frame_cursor: usize = 0;
    for (0..res.seq_len) |bi| {
        const target_base = res.calls[bi];
        var best_p: f32 = 0.65;
        while (frame_cursor < frame_cls.len) : (frame_cursor += 1) {
            if (frame_cls[frame_cursor] == target_base) {
                best_p = frame_max_prob[frame_cursor];
                frame_cursor += 1;
                break;
            }
        }
        const err_p = @max(1.0e-5, 1.0 - @min(best_p, 0.99999));
        const q_f = @min(@max(-10.0 * @as(f32, @floatCast(@log10(@as(f64, err_p)))), 2.0), 50.0);
        q_sum += q_f;

        // Quantize via Wasm2 saturating float-to-int
        const qv = softmax.quantizeQuadI32(.{ q_f, q_f * 10.0, best_p * 1000.0, 0.0 });
        res.phred_q[bi] = qv[0];
    }
    res.mean_q = if (res.seq_len > 0) q_sum / @as(f32, @floatFromInt(res.seq_len)) else 0.0;
    return res;
}
