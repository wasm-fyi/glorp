const std = @import("std");
const corpus_mod = @import("corpus.zig");
const bp = @import("bitpack.zig");

pub const BlockMeta = struct {
    min_doc: u32,
    max_doc: u32,
    bit_offset: u32,
    count: u16,
    max_score: u16,
    mode: bp.BlockEncoding,
    doc_bits: u6,
    score_bits: u6,
};

pub const TermIndex = struct {
    blocks_start: u32,
    blocks_len: u32,
    max_score: u16,
    doc_freq: u32,
};

pub const PisaIndex = struct {
    terms: []TermIndex,
    blocks: []BlockMeta,
    bitstream: []u64,
    total_bits: usize,
    ef_blocks: u32,
    delta_blocks: u32,
    total_blocks: u32,

    pub inline fn termBlocks(self: *const PisaIndex, term_id: usize) []const BlockMeta {
        const ti = self.terms[term_id];
        return self.blocks[ti.blocks_start .. ti.blocks_start + ti.blocks_len];
    }
};

/// Candidate variable-block lengths considered by the DP partitioner.
/// Mirrors Ottaviano-Venturini (SIGIR 2014) / Mallia et al. (SIGIR 2017) epsilon-approximate
/// shortest-path DP over geometrically spaced block sizes + fine granularity for short blocks.
const CANDIDATE_SIZES = [_]usize{ 8, 12, 16, 24, 32, 48, 64, 96, 128, 160, 192 };

const DpNode = struct {
    cost: f32,
    prev: u32,
    mode: bp.BlockEncoding,
    doc_bits: u6,
    score_bits: u6,
    max_score: u16,
};

const BlockRange = struct {
    lo: usize,
    hi: usize,
    mode: bp.BlockEncoding,
    doc_bits: u6,
    score_bits: u6,
    max_score: u16,
};

/// Partition a single posting list into cost-optimal variable-sized blocks via Dynamic Programming,
/// minimizing total compressed bit cost + WAND block-max upper-bound tightness waste.
fn partitionListDp(
    docs: []const u32,
    scores: []const u16,
    dp: []DpNode,
    out_ranges: []BlockRange,
    wand_penalty: f32,
) usize {
    const n = docs.len;
    if (n == 0) return 0;

    if (n <= 16) {
        const est = bp.estimateBlockCost(docs, scores, 0, n, wand_penalty);
        out_ranges[0] = .{
            .lo = 0,
            .hi = n,
            .mode = est.mode,
            .doc_bits = est.doc_bits,
            .score_bits = est.score_bits,
            .max_score = est.max_score,
        };
        return 1;
    }

    // Initialize DP table
    dp[0] = .{
        .cost = 0.0,
        .prev = 0,
        .mode = .elias_fano,
        .doc_bits = 0,
        .score_bits = 0,
        .max_score = 0,
    };
    for (1..n + 1) |i| {
        dp[i].cost = std.math.inf(f32);
        dp[i].prev = 0;
    }

    // Forward shortest-path DP over candidate variable block lengths.
    // To keep runtime linear O(n * |CANDIDATE_SIZES|), step origins by 4 for long lists
    // while always relaxing the exact endpoint n.
    const stride: usize = if (n > 256) 4 else 1;

    var i: usize = 0;
    while (i < n) : (i += stride) {
        if (std.math.isInf(dp[i].cost)) {
            // Ensure continuity if stride skipped an unreachable slot
            continue;
        }
        const base_cost = dp[i].cost;

        for (CANDIDATE_SIZES) |sz| {
            const j = @min(i + sz, n);
            if (j <= i) continue;
            // Align interior transitions to stride so every reachable node can continue
            const aligned_j = if (j < n and stride > 1) (j & ~@as(usize, 3)) else j;
            if (aligned_j <= i) continue;

            const est = bp.estimateBlockCost(docs, scores, i, aligned_j, wand_penalty);
            const cand_cost = base_cost + est.total_bits;
            if (cand_cost < dp[aligned_j].cost) {
                dp[aligned_j] = .{
                    .cost = cand_cost,
                    .prev = @intCast(i),
                    .mode = est.mode,
                    .doc_bits = est.doc_bits,
                    .score_bits = est.score_bits,
                    .max_score = est.max_score,
                };
            }
            if (aligned_j == n) break;
        }
    }

    // Backtrack optimal block sequence from n -> 0
    var count: usize = 0;
    var cur: usize = n;
    while (cur > 0) {
        const node = dp[cur];
        const prev: usize = node.prev;
        out_ranges[count] = .{
            .lo = prev,
            .hi = cur,
            .mode = node.mode,
            .doc_bits = node.doc_bits,
            .score_bits = node.score_bits,
            .max_score = node.max_score,
        };
        count += 1;
        cur = prev;
    }

    // Reverse in-place to ascending docID order
    var l: usize = 0;
    var r: usize = count - 1;
    while (l < r) {
        const tmp = out_ranges[l];
        out_ranges[l] = out_ranges[r];
        out_ranges[r] = tmp;
        l += 1;
        r -= 1;
    }

    return count;
}

/// Build the complete PISA Variable-Block compressed inverted index using DP block partitioning.
pub fn buildPisaIndex(
    allocator: std.mem.Allocator,
    corpus: *const corpus_mod.Corpus,
    wand_penalty: f32,
) !PisaIndex {
    const vocab_size = corpus.lists.len;

    // Worst-case upper bounds for static-arena preallocation
    const max_blocks: usize = corpus.total_postings / 4 + vocab_size * 2;
    const max_words: usize = (corpus.total_postings * 28) / 64 + vocab_size * 16 + 1024;

    const terms = try allocator.alloc(TermIndex, vocab_size);
    const blocks = try allocator.alloc(BlockMeta, max_blocks);
    const bitstream = try allocator.alloc(u64, max_words);
    var bw = bp.BitWriter.init(bitstream);

    // Reusable DP scratch buffers sized to longest posting list
    var max_list_len: usize = 0;
    for (corpus.lists) |lst| {
        if (lst.docs.len > max_list_len) max_list_len = lst.docs.len;
    }
    const dp_buf = try allocator.alloc(DpNode, max_list_len + 1);
    defer allocator.free(dp_buf);

    const ranges_buf = try allocator.alloc(BlockRange, max_list_len + 1);
    defer allocator.free(ranges_buf);

    var block_cursor: usize = 0;
    var ef_blocks: u32 = 0;
    var delta_blocks: u32 = 0;

    for (0..vocab_size) |t| {
        const lst = corpus.lists[t];
        const b_start: u32 = @intCast(block_cursor);

        if (lst.docs.len == 0) {
            terms[t] = .{
                .blocks_start = b_start,
                .blocks_len = 0,
                .max_score = 0,
                .doc_freq = 0,
            };
            continue;
        }

        const n_blocks = partitionListDp(lst.docs, lst.scores, dp_buf, ranges_buf, wand_penalty);
        for (0..n_blocks) |bi| {
            const r = ranges_buf[bi];
            const b_docs = lst.docs[r.lo..r.hi];
            const b_scores = lst.scores[r.lo..r.hi];

            const bit_off: u32 = @intCast(bw.bit_pos);
            _ = bp.encodeBlock(&bw, b_docs, b_scores, r.mode, r.doc_bits, r.score_bits);

            blocks[block_cursor] = .{
                .min_doc = b_docs[0],
                .max_doc = b_docs[b_docs.len - 1],
                .bit_offset = bit_off,
                .count = @intCast(b_docs.len),
                .max_score = r.max_score,
                .mode = r.mode,
                .doc_bits = r.doc_bits,
                .score_bits = r.score_bits,
            };
            block_cursor += 1;

            if (r.mode == .elias_fano) {
                ef_blocks += 1;
            } else {
                delta_blocks += 1;
            }
        }

        terms[t] = .{
            .blocks_start = b_start,
            .blocks_len = @intCast(n_blocks),
            .max_score = lst.max_score,
            .doc_freq = @intCast(lst.docs.len),
        };
    }

    return .{
        .terms = terms,
        .blocks = blocks[0..block_cursor],
        .bitstream = bitstream,
        .total_bits = bw.bit_pos,
        .ef_blocks = ef_blocks,
        .delta_blocks = delta_blocks,
        .total_blocks = @intCast(block_cursor),
    };
}
