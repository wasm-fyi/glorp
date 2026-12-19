const std = @import("std");

pub const Vec4u = @Vector(4, u32);
pub const MAX_BLOCK_LEN: usize = 192;

pub const BlockEncoding = enum(u8) {
    elias_fano = 0,
    delta_simd_pack = 1,
};

/// Dynamic-size bitstream writer over a pre-allocated u64 word buffer.
pub const BitWriter = struct {
    words: []u64,
    bit_pos: usize,

    pub fn init(words: []u64) BitWriter {
        @memset(words, 0);
        return .{ .words = words, .bit_pos = 0 };
    }

    pub inline fn writeBits(self: *BitWriter, val: u64, width: u6) void {
        if (width == 0) return;
        const word_idx = self.bit_pos >> 6;
        const bit_off: u6 = @truncate(self.bit_pos & 63);
        const mask: u64 = if (width == 64) ~@as(u64, 0) else (@as(u64, 1) << width) - 1;
        const v = val & mask;

        self.words[word_idx] |= (v << bit_off);
        const rem: usize = 64 - @as(usize, bit_off);
        if (@as(usize, width) > rem) {
            const shift_r: u6 = @intCast(rem);
            self.words[word_idx + 1] |= (v >> shift_r);
        }
        self.bit_pos += width;
    }

    pub inline fn writeBit(self: *BitWriter, bit: u1) void {
        if (bit == 1) {
            const word_idx = self.bit_pos >> 6;
            const bit_off: u6 = @truncate(self.bit_pos & 63);
            self.words[word_idx] |= (@as(u64, 1) << bit_off);
        }
        self.bit_pos += 1;
    }
};

/// Fast bitstream reader over a u64 word buffer.
pub const BitReader = struct {
    words: []const u64,
    bit_pos: usize,

    pub fn init(words: []const u64, bit_pos: usize) BitReader {
        return .{ .words = words, .bit_pos = bit_pos };
    }

    pub inline fn readBits(self: *BitReader, width: u6) u64 {
        if (width == 0) return 0;
        const word_idx = self.bit_pos >> 6;
        const bit_off: u6 = @truncate(self.bit_pos & 63);
        var v = self.words[word_idx] >> bit_off;
        const rem: usize = 64 - @as(usize, bit_off);
        if (@as(usize, width) > rem) {
            const shift_l: u6 = @intCast(rem);
            v |= self.words[word_idx + 1] << shift_l;
        }
        self.bit_pos += width;
        if (width == 64) return v;
        return v & ((@as(u64, 1) << width) - 1);
    }

    /// Read unary code: counts consecutive 0-bits until the terminating 1-bit.
    pub inline fn readUnary(self: *BitReader) u32 {
        var zeros: u32 = 0;
        while (true) {
            const word_idx = self.bit_pos >> 6;
            const bit_off: u6 = @truncate(self.bit_pos & 63);
            const w = self.words[word_idx] >> bit_off;
            if (w != 0) {
                const tz: u32 = @ctz(w);
                self.bit_pos += @as(usize, tz) + 1;
                return zeros + tz;
            }
            const rem: u32 = 64 - @as(u32, bit_off);
            zeros += rem;
            self.bit_pos += rem;
        }
    }
};

pub inline fn bitWidth32(max_val: u32) u6 {
    if (max_val == 0) return 0;
    return @intCast(32 - @clz(max_val));
}

/// Optimal Elias-Fano lower-bit width l = floor(log2(universe / n)).
pub inline fn eliasFanoLowBits(universe: u32, count: usize) u6 {
    if (count == 0 or universe <= count) return 0;
    const ratio: u32 = universe / @as(u32, @intCast(count));
    if (ratio <= 1) return 0;
    return @intCast(31 - @clz(ratio));
}

pub const BlockCostEstimate = struct {
    total_bits: f32,
    mode: BlockEncoding,
    doc_bits: u6,
    score_bits: u6,
    max_score: u16,
};

/// Estimate exact compressed bit cost + WAND block-max tightness penalty for block [lo..hi).
/// Compares Partitioned Elias-Fano vs SIMD Delta-Bitpacking and selects the tighter encoding.
pub fn estimateBlockCost(
    docs: []const u32,
    scores: []const u16,
    lo: usize,
    hi: usize,
    wand_penalty_weight: f32,
) BlockCostEstimate {
    const count = hi - lo;
    const base_doc = docs[lo];
    const last_doc = docs[hi - 1];
    const universe = last_doc - base_doc;

    // 1. Elias-Fano cost for relative monotone sequence doc[i] - base_doc
    const ef_l = eliasFanoLowBits(universe + 1, count);
    const ef_high_max = universe >> @intCast(ef_l);
    const ef_doc_bits: usize = count * @as(usize, ef_l) + count + @as(usize, ef_high_max);

    // 2. Delta-gap bitpacking cost
    var max_gap: u32 = 0;
    var max_score: u16 = 0;
    var min_score: u16 = 65535;
    var sum_score: u32 = 0;

    for (lo..hi) |i| {
        if (i > lo) {
            const gap = docs[i] - docs[i - 1] - 1;
            if (gap > max_gap) max_gap = gap;
        }
        const s = scores[i];
        if (s > max_score) max_score = s;
        if (s < min_score) min_score = s;
        sum_score += s;
    }
    const delta_w = bitWidth32(max_gap);
    const delta_doc_bits: usize = (count - 1) * @as(usize, delta_w);

    // Choose cheaper docID representation for this variable block
    const mode: BlockEncoding = if (ef_doc_bits <= delta_doc_bits) .elias_fano else .delta_simd_pack;
    const chosen_doc_bits: usize = @min(ef_doc_bits, delta_doc_bits);
    const chosen_w: u6 = if (mode == .elias_fano) ef_l else delta_w;

    // 3. Score encoding cost (relative to min_score, or uniform 0-bit if constant)
    const score_range: u32 = max_score - min_score;
    const score_w: u6 = bitWidth32(score_range);
    const score_bits: usize = count * @as(usize, score_w);

    // 4. Fixed per-block metadata overhead (12 bytes = 96 bits) + WAND upper-bound tightness penalty:
    //    Excess upper bound = count * max_score - sum(scores) penalizes lumping rare high-BM25
    //    spikes together with many low-BM25 postings (VBP-BMW objective, Mallia et al. SIGIR 2017).
    const waste: f32 = @floatFromInt(@as(u32, @intCast(count)) * @as(u32, max_score) - sum_score);
    const total_cost = 96.0 + @as(f32, @floatFromInt(chosen_doc_bits + score_bits)) + wand_penalty_weight * waste;

    return .{
        .total_bits = total_cost,
        .mode = mode,
        .doc_bits = chosen_w,
        .score_bits = score_w,
        .max_score = max_score,
    };
}

/// Encode a variable-size posting block (docIDs + quantized BM25 scores) into the bitstream.
pub fn encodeBlock(
    bw: *BitWriter,
    docs: []const u32,
    scores: []const u16,
    mode: BlockEncoding,
    doc_bits: u6,
    score_bits: u6,
) u16 {
    const count = docs.len;
    const base_doc = docs[0];

    var min_score: u16 = 65535;
    for (scores) |s| {
        if (s < min_score) min_score = s;
    }

    // Store block min_score (8 bits) so scores pack as (score - min_score)
    bw.writeBits(min_score, 8);

    switch (mode) {
        .elias_fano => {
            // Lower l bits for each relative docID
            if (doc_bits > 0) {
                for (docs) |d| {
                    bw.writeBits(d - base_doc, doc_bits);
                }
            }
            // Unary-encoded gaps between upper bits (high[i] - high[i-1])
            var prev_hi: u32 = 0;
            for (docs) |d| {
                const hi = (d - base_doc) >> @intCast(doc_bits);
                const diff = hi - prev_hi;
                for (0..diff) |_| {
                    bw.writeBit(0);
                }
                bw.writeBit(1);
                prev_hi = hi;
            }
        },
        .delta_simd_pack => {
            // Store (count - 1) delta gaps (doc[i] - doc[i-1] - 1) at fixed doc_bits width
            var i: usize = 1;
            while (i < count) : (i += 1) {
                const gap = docs[i] - docs[i - 1] - 1;
                bw.writeBits(gap, doc_bits);
            }
        },
    }

    // Pack quantized BM25 scores relative to min_score
    if (score_bits > 0) {
        for (scores) |s| {
            bw.writeBits(s - min_score, score_bits);
        }
    }

    return min_score;
}

/// Decode a variable-size posting block into caller-supplied doc & score scratch buffers.
/// Uses SIMD128 (`@Vector(4, u32)`) parallel prefix-sum reconstruction for delta-packed blocks.
pub fn decodeBlock(
    words: []const u64,
    bit_offset: usize,
    base_doc: u32,
    count: usize,
    mode: BlockEncoding,
    doc_bits: u6,
    score_bits: u6,
    out_docs: []u32,
    out_scores: []u16,
) void {
    var br = BitReader.init(words, bit_offset);
    const min_score: u16 = @intCast(br.readBits(8));

    switch (mode) {
        .elias_fano => {
            if (doc_bits > 0) {
                for (0..count) |i| {
                    out_docs[i] = @intCast(br.readBits(doc_bits));
                }
            } else {
                @memset(out_docs[0..count], 0);
            }
            var hi: u32 = 0;
            for (0..count) |i| {
                hi += br.readUnary();
                out_docs[i] = base_doc + (hi << @intCast(doc_bits)) + out_docs[i];
            }
        },
        .delta_simd_pack => {
            out_docs[0] = base_doc;
            var prev = base_doc;
            var i: usize = 1;
            const zero: Vec4u = @splat(0);
            const ones: Vec4u = @splat(1);

            // SIMD128 4-wide prefix sum reconstruction of delta-encoded docIDs
            while (i + 4 <= count) : (i += 4) {
                const raw = Vec4u{
                    @intCast(br.readBits(doc_bits)),
                    @intCast(br.readBits(doc_bits)),
                    @intCast(br.readBits(doc_bits)),
                    @intCast(br.readBits(doc_bits)),
                };
                const deltas = raw + ones;
                const s1 = deltas + @shuffle(u32, zero, deltas, @Vector(4, i32){ 0, -1, -2, -3 });
                const s2 = s1 + @shuffle(u32, zero, s1, @Vector(4, i32){ 0, 0, -1, -2 });
                const vals = s2 + @as(Vec4u, @splat(prev));
                out_docs[i..][0..4].* = vals;
                prev = vals[3];
            }
            while (i < count) : (i += 1) {
                const gap: u32 = @intCast(br.readBits(doc_bits));
                prev = prev + gap + 1;
                out_docs[i] = prev;
            }
        },
    }

    if (score_bits > 0) {
        for (0..count) |i| {
            out_scores[i] = min_score + @as(u16, @intCast(br.readBits(score_bits)));
        }
    } else {
        @memset(out_scores[0..count], min_score);
    }
}
