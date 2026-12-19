const barcodes = @import("barcodes.zig");

pub const Vec16u8 = @Vector(16, u8);
pub const Vec16i8 = @Vector(16, i8);
pub const Vec16i16 = @Vector(16, i16);

pub const DemuxResult = struct {
    min_dists: [16]i16,
    best_end_pos: [16]i16,
    best_lane: i8, // -1 if ambiguous tie or > max_edits
    best_dist: i16,
};

/// 16-lane parallel 2-word Myers bit-parallel semi-global edit distance.
/// Evaluates all 16 barcodes (length 9..16) against `read` simultaneously in SIMD128.
pub fn myersSimd16(
    panel: *const barcodes.BarcodePanel,
    read: []const u8,
    max_edits: i16,
) DemuxResult {
    const m: u8 = panel.barcode_len;
    const high_bit_shift: u3 = @intCast(m - 9);
    const word1_mask: u8 = @intCast((@as(u16, 1) << @intCast(m - 8)) - 1);

    var pv0: Vec16u8 = @splat(0xFF);
    var pv1: Vec16u8 = @splat(word1_mask);
    var mv0: Vec16u8 = @splat(0);
    var mv1: Vec16u8 = @splat(0);

    var score: Vec16i16 = @splat(@as(i16, m));
    var min_score: Vec16i16 = score;
    var best_pos: Vec16i16 = @splat(-1);

    const Vec16u3 = @Vector(16, u3);
    const ones_u8: Vec16u8 = @splat(1);
    const zeros_u8: Vec16u8 = @splat(0);
    const shift7: Vec16u3 = @splat(7);
    const shift1: Vec16u3 = @splat(1);
    const shift_msb: Vec16u3 = @splat(high_bit_shift);

    for (read, 0..) |ch, pos| {
        const eq0 = panel.peq0[ch];
        const eq1 = panel.peq1[ch];

        const xv0 = eq0 | mv0;
        const xv1 = eq1 | mv1;

        // Word 0 bit-parallel addition with carry detection
        const t0 = eq0 & pv0;
        const sum0 = t0 +% pv0;
        const carry0 = @select(u8, sum0 < pv0, ones_u8, zeros_u8);
        const xh0 = (sum0 ^ pv0) | eq0;

        // Word 1 bit-parallel addition with carry-in from word 0
        const t1 = eq1 & pv1;
        const sum1a = t1 +% pv1;
        const sum1 = sum1a +% carry0;
        const xh1 = (sum1 ^ pv1) | eq1;

        const ph0 = mv0 | ~(xh0 | pv0);
        const ph1 = mv1 | ~(xh1 | pv1);
        const mh0 = pv0 & xh0;
        const mh1 = pv1 & xh1;

        // Extract bit (m - 1) from word 1 and sign-extend delta (+1 / -1) into i16x16
        const ph_bit: Vec16i8 = @bitCast((ph1 >> shift_msb) & ones_u8);
        const mh_bit: Vec16i8 = @bitCast((mh1 >> shift_msb) & ones_u8);
        const delta_i8: Vec16i8 = ph_bit -% mh_bit;
        const delta_i16: Vec16i16 = delta_i8;
        score +%= delta_i16;

        const pos_vec: Vec16i16 = @splat(@as(i16, @intCast(pos)));
        const improved = score < min_score;
        min_score = @select(i16, improved, score, min_score);
        best_pos = @select(i16, improved, pos_vec, best_pos);

        // Shift Ph and Mh left by 1 bit across the 2-word boundary
        const c_ph = ph0 >> shift7;
        const c_mh = mh0 >> shift7;
        const ph0_s = ph0 << shift1;
        const ph1_s = (ph1 << shift1) | c_ph;
        const mh0_s = mh0 << shift1;
        const mh1_s = (mh1 << shift1) | c_mh;

        pv0 = mh0_s | ~(xv0 | ph0_s);
        pv1 = mh1_s | ~(xv1 | ph1_s);
        mv0 = ph0_s & xv0;
        mv1 = ph1_s & xv1;
    }

    const dists: [16]i16 = min_score;
    const end_pos: [16]i16 = best_pos;

    var best_dist: i16 = 32767;
    var best_lane: i8 = -1;
    var tie: bool = false;

    for (0..16) |lane| {
        const d = dists[lane];
        if (d < best_dist) {
            best_dist = d;
            best_lane = @intCast(lane);
            tie = false;
        } else if (d == best_dist) {
            tie = true;
        }
    }

    if (tie or best_dist > max_edits) {
        best_lane = -1;
    }

    return .{
        .min_dists = dists,
        .best_end_pos = end_pos,
        .best_lane = best_lane,
        .best_dist = best_dist,
    };
}

/// Independent scalar semi-global Wagner-Fischer DP for exact cross-verification.
pub fn scalarSemiGlobalEditDist(barcode: []const u8, read: []const u8) i16 {
    var prev: [barcodes.MAX_BARCODE_LEN + 1]i16 = undefined;
    var curr: [barcodes.MAX_BARCODE_LEN + 1]i16 = undefined;

    for (0..barcode.len + 1) |i| {
        prev[i] = @intCast(i);
    }

    var min_dist: i16 = @intCast(barcode.len);
    for (read) |rc| {
        curr[0] = 0; // free start gap along read (semi-global)
        for (0..barcode.len) |i| {
            const sub_cost: i16 = if (barcode[i] == rc) 0 else 1;
            const diag = prev[i] + sub_cost;
            const del = prev[i + 1] + 1;
            const ins = curr[i] + 1;
            var best = diag;
            if (del < best) best = del;
            if (ins < best) best = ins;
            curr[i + 1] = best;
        }
        if (curr[barcode.len] < min_dist) {
            min_dist = curr[barcode.len];
        }
        for (0..barcode.len + 1) |i| {
            prev[i] = curr[i];
        }
    }
    return min_dist;
}
