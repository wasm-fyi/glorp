//! Canonical (w, k)-minimizer seed index + SIMD & Relaxed-SIMD Phred-weighted
//! all-vs-all dovetail overlap verification and containment detection.

const std = @import("std");
const hifi = @import("hifi_reads.zig");

pub const KMER_K: usize = 13;
pub const MINIMIZER_W: usize = 8;
pub const MIN_OVL_LEN: usize = 140;
pub const MAX_OVL_MISMATCH_RATE: f32 = 0.006; // strict HiFi haplotype-resolved threshold

const SeedEntry = struct {
    hash: u32,
    read_id: u16,
    pos: u16,
    is_rev: u8,
};

const CandidateHit = struct {
    key: u64, // (read_a << 32) | (read_b << 16) | (rel_rev << 15) | diag_bin
    diag: i32,
};

pub const RawOverlap = struct {
    u_read: u16,
    u_rev: bool,
    v_read: u16,
    v_rev: bool,
    ovl_len: u16,
    hang_u: u16, // overhang of u before overlap
    hang_v: u16, // overhang of v after overlap (Myers edge length!)
    mismatches: u16,
    phred_llr: f32,
};

pub const OverlapResult = struct {
    overlaps: []RawOverlap,
    is_contained: []bool,
    contained_count: u32,
    seeds_indexed: u32,
    candidates_scored: u32,
};

inline fn hashKmer(val: u32) u32 {
    var x = val;
    x = ((x >> 16) ^ x) *% 0x45d9f3b;
    x = ((x >> 16) ^ x) *% 0x45d9f3b;
    return (x >> 16) ^ x;
}

fn seedLessThan(_: void, a: SeedEntry, b: SeedEntry) bool {
    if (a.hash != b.hash) return a.hash < b.hash;
    if (a.read_id != b.read_id) return a.read_id < b.read_id;
    return a.pos < b.pos;
}

fn candLessThan(_: void, a: CandidateHit, b: CandidateHit) bool {
    return a.key < b.key;
}

/// Relaxed-SIMD Phred-weighted log-likelihood + SIMD128 16-bp vectorized
/// mismatch verification across an overlap window [0..ovl_len).
/// Explicitly exercises `@Vector(16, u8)`, `@Vector(4, f32)` `@mulAdd` (f32x4.relaxed_madd),
/// and signed i8 -> i32 sign extension!
noinline fn verifyOverlapSimd(
    seq_a: []const u8,
    seq_b: []const u8,
    qual_a: []const i8,
    qual_b: []const i8,
    ovl_len: usize,
) struct { mismatches: u32, phred_llr: f32 } {
    const Vec16 = @Vector(16, u8);
    const Vec4f = @Vector(4, f32);

    var mismatches: u32 = 0;
    var acc_llr: Vec4f = @splat(0.0);
    const match_gain: Vec4f = @splat(0.125);
    const mismatch_pen: Vec4f = @splat(-1.85);
    const base_q: Vec4f = @splat(30.0);
    const q_scale: Vec4f = @splat(0.03125);

    var i: usize = 0;
    while (i + 16 <= ovl_len) : (i += 16) {
        const va: Vec16 = seq_a[i..][0..16].*;
        const vb: Vec16 = seq_b[i..][0..16].*;
        const diff_mask = va != vb;
        const ones: Vec16 = @splat(1);
        const zeros: Vec16 = @splat(0);
        const mm_vec = @select(u8, diff_mask, ones, zeros);
        const block_mm: u32 = @reduce(.Add, mm_vec);
        mismatches += block_mm;

        // Relaxed-SIMD FMA accumulation of Phred-weighted log-likelihood over 4 sub-lanes
        comptime var sub: usize = 0;
        inline while (sub < 16) : (sub += 4) {
            const qa = Vec4f{
                @floatFromInt(@as(i32, qual_a[i + sub])),
                @floatFromInt(@as(i32, qual_a[i + sub + 1])),
                @floatFromInt(@as(i32, qual_a[i + sub + 2])),
                @floatFromInt(@as(i32, qual_a[i + sub + 3])),
            };
            const qb = Vec4f{
                @floatFromInt(@as(i32, qual_b[i + sub])),
                @floatFromInt(@as(i32, qual_b[i + sub + 1])),
                @floatFromInt(@as(i32, qual_b[i + sub + 2])),
                @floatFromInt(@as(i32, qual_b[i + sub + 3])),
            };
            // Effective base quality weight: (30 + min(qa, qb)) * 0.03125
            const q_eff = @mulAdd(Vec4f, @min(qa, qb), q_scale, base_q * q_scale);
            const lane_mm = Vec4f{
                @floatFromInt(mm_vec[sub]),
                @floatFromInt(mm_vec[sub + 1]),
                @floatFromInt(mm_vec[sub + 2]),
                @floatFromInt(mm_vec[sub + 3]),
            };
            // score_delta = match_gain + lane_mm * (mismatch_pen - match_gain)
            const delta = @mulAdd(Vec4f, lane_mm, mismatch_pen - match_gain, match_gain);
            // Relaxed FMA into running Phred log-likelihood vector
            acc_llr = @mulAdd(Vec4f, q_eff, delta, acc_llr);
        }
    }

    var scalar_llr: f32 = acc_llr[0] + acc_llr[1] + acc_llr[2] + acc_llr[3];
    while (i < ovl_len) : (i += 1) {
        const qa_i: i32 = qual_a[i];
        const qb_i: i32 = qual_b[i];
        const q_w: f32 = (30.0 + @as(f32, @floatFromInt(@min(qa_i, qb_i)))) * 0.03125;
        if (seq_a[i] != seq_b[i]) {
            mismatches += 1;
            scalar_llr -= 1.85 * q_w;
        } else {
            scalar_llr += 0.125 * q_w;
        }
    }

    return .{ .mismatches = mismatches, .phred_llr = scalar_llr };
}

/// Extract canonical (w, k)-minimizers, find candidate read pairs, verify exact
/// dovetail and containment overlaps, and filter out contained reads.
pub fn computeAllVsAllOverlaps(alloc: std.mem.Allocator, rs: *const hifi.ReadSet) !OverlapResult {
    const n_reads = rs.reads.len;
    const k_mask: u32 = (1 << (2 * KMER_K)) - 1;

    var seeds = std.ArrayList(SeedEntry).empty;
    try seeds.ensureTotalCapacity(alloc, n_reads * 140);

    // 1. Compute canonical (w, k)-minimizers for every read
    var kmer_hashes = try alloc.alloc(u32, 700);
    var kmer_revs = try alloc.alloc(u8, 700);

    for (rs.reads) |r| {
        const seq = rs.getOriented(r.id, false);
        if (seq.len < KMER_K + MINIMIZER_W) continue;
        const num_kmers = seq.len - KMER_K + 1;

        var fwd: u32 = 0;
        var rev: u32 = 0;
        const rev_shift: u5 = @intCast(2 * (KMER_K - 1));

        for (0..seq.len) |i| {
            const b: u32 = seq[i];
            fwd = ((fwd << 2) | b) & k_mask;
            rev = (rev >> 2) | ((b ^ 3) << rev_shift);
            if (i + 1 >= KMER_K) {
                const ki = i + 1 - KMER_K;
                if (fwd <= rev) {
                    kmer_hashes[ki] = hashKmer(fwd);
                    kmer_revs[ki] = 0;
                } else {
                    kmer_hashes[ki] = hashKmer(rev);
                    kmer_revs[ki] = 1;
                }
            }
        }

        // Sliding window of width MINIMIZER_W to pick canonical minimizers
        var last_min_pos: usize = std.math.maxInt(usize);
        var w_start: usize = 0;
        while (w_start + MINIMIZER_W <= num_kmers) : (w_start += 1) {
            var best_h: u32 = std.math.maxInt(u32);
            var best_p: usize = w_start;
            for (w_start..w_start + MINIMIZER_W) |p| {
                if (kmer_hashes[p] < best_h) {
                    best_h = kmer_hashes[p];
                    best_p = p;
                }
            }
            if (best_p != last_min_pos) {
                try seeds.append(alloc, .{
                    .hash = best_h,
                    .read_id = @intCast(r.id),
                    .pos = @intCast(best_p),
                    .is_rev = kmer_revs[best_p],
                });
                last_min_pos = best_p;
            }
        }
    }

    const seeds_indexed: u32 = @intCast(seeds.items.len);
    std.sort.pdq(SeedEntry, seeds.items, {}, seedLessThan);

    // 2. Collect pairwise minimizer seed hits and bin by (read_a, read_b, rel_strand, diagonal)
    var cands = std.ArrayList(CandidateHit).empty;
    try cands.ensureTotalCapacity(alloc, seeds.items.len * 8);

    var s_idx: usize = 0;
    while (s_idx < seeds.items.len) {
        var e_idx = s_idx + 1;
        while (e_idx < seeds.items.len and seeds.items[e_idx].hash == seeds.items[s_idx].hash) : (e_idx += 1) {}
        const bucket_len = e_idx - s_idx;
        // Skip ultra-repetitive minimizer buckets (hifiasm repetitive seed filter)
        if (bucket_len >= 2 and bucket_len <= 32) {
            for (s_idx..e_idx) |ia| {
                const sa = seeds.items[ia];
                for (ia + 1..e_idx) |ib| {
                    const sb = seeds.items[ib];
                    if (sa.read_id == sb.read_id) continue;
                    const rel_rev: u64 = @intCast(sa.is_rev ^ sb.is_rev);
                    const len_b: i32 = @intCast(rs.reads[sb.read_id].len);
                    // Expected start position of read_b (in oriented coords) relative to read_a
                    const pos_b_oriented: i32 = if (rel_rev == 0)
                        @as(i32, sb.pos)
                    else
                        len_b - @as(i32, sb.pos) - @as(i32, KMER_K);
                    const diag: i32 = @as(i32, sa.pos) - pos_b_oriented;
                    const diag_bin: u64 = @intCast(@divFloor(diag + 2048, 8));
                    const key: u64 = (@as(u64, sa.read_id) << 40) |
                        (@as(u64, sb.read_id) << 24) |
                        (rel_rev << 23) |
                        (diag_bin & 0x7FFFFF);
                    try cands.append(alloc, .{ .key = key, .diag = diag });
                }
            }
        }
        s_idx = e_idx;
    }

    std.sort.pdq(CandidateHit, cands.items, {}, candLessThan);

    // 3. Verify candidate clusters with >= 3 supporting minimizer seeds
    var overlaps = std.ArrayList(RawOverlap).empty;
    var is_contained = try alloc.alloc(bool, n_reads);
    @memset(is_contained, false);

    var candidates_scored: u32 = 0;
    var c_idx: usize = 0;
    while (c_idx < cands.items.len) {
        var ce = c_idx + 1;
        while (ce < cands.items.len and cands.items[ce].key == cands.items[c_idx].key) : (ce += 1) {}
        const support = ce - c_idx;
        if (support >= 3) {
            const key = cands.items[c_idx].key;
            const ra: u16 = @intCast((key >> 40) & 0xFFFF);
            const rb: u16 = @intCast((key >> 24) & 0xFFFF);
            const rel_rev: bool = ((key >> 23) & 1) == 1;
            const diag: i32 = cands.items[(c_idx + ce) >> 1].diag;

            const len_a: i32 = @intCast(rs.reads[ra].len);
            const len_b: i32 = @intCast(rs.reads[rb].len);

            // Overlap coordinates on A (forward) and B (oriented by rel_rev):
            // A[a_start..a_end] aligns to B_or[b_start..b_end]
            const a_start: i32 = @max(0, diag);
            const b_start: i32 = @max(0, -diag);
            const ovl_i: i32 = @min(len_a - a_start, len_b - b_start);

            if (ovl_i >= @as(i32, MIN_OVL_LEN)) {
                const ovl_len: usize = @intCast(ovl_i);
                const seq_a = rs.getOriented(ra, false)[@intCast(a_start) .. @as(usize, @intCast(a_start)) + ovl_len];
                const seq_b = rs.getOriented(rb, rel_rev)[@intCast(b_start) .. @as(usize, @intCast(b_start)) + ovl_len];
                const qual_a = rs.getQual(ra)[@intCast(a_start) .. @as(usize, @intCast(a_start)) + ovl_len];
                const qual_b = rs.getQual(rb)[@intCast(b_start) .. @as(usize, @intCast(b_start)) + ovl_len];

                candidates_scored += 1;
                const ver = verifyOverlapSimd(seq_a, seq_b, qual_a, qual_b, ovl_len);

                // Strict HiFi haplotype-resolved overlap acceptance (hifiasm phasing):
                // Reject overlaps crossing heterozygous SNP differences (> 1 mismatch or rate > 0.6%)
                const max_mm: u32 = @max(1, @as(u32, @intFromFloat(@as(f32, @floatFromInt(ovl_len)) * MAX_OVL_MISMATCH_RATE)));
                if (ver.mismatches <= max_mm and ver.phred_llr > 10.0) {
                    const a_left = a_start;
                    const a_right = len_a - (a_start + ovl_i);
                    const b_left = b_start;
                    const b_right = len_b - (b_start + ovl_i);

                    // Check containment (Myers rule: contained reads are excluded from string graph)
                    const b_in_a = (b_left <= 2 and b_right <= 2);
                    const a_in_b = (a_left <= 2 and a_right <= 2);

                    if (b_in_a and a_in_b) {
                        // Identical span: mark higher read ID contained
                        if (rb > ra) is_contained[rb] = true else is_contained[ra] = true;
                    } else if (b_in_a) {
                        is_contained[rb] = true;
                    } else if (a_in_b) {
                        is_contained[ra] = true;
                    } else if (a_left > 2 and a_right <= 2 and b_left <= 2 and b_right > 2) {
                        // Suffix of A(+) overlaps Prefix of B(rel_rev) => edge A(+) -> B(rel_rev)
                        try overlaps.append(alloc, .{
                            .u_read = ra,
                            .u_rev = false,
                            .v_read = rb,
                            .v_rev = rel_rev,
                            .ovl_len = @intCast(ovl_len),
                            .hang_u = @intCast(a_left),
                            .hang_v = @intCast(b_right),
                            .mismatches = @intCast(ver.mismatches),
                            .phred_llr = ver.phred_llr,
                        });
                    } else if (b_left > 2 and b_right <= 2 and a_left <= 2 and a_right > 2) {
                        // Suffix of B(rel_rev) overlaps Prefix of A(+) => edge B(rel_rev) -> A(+)
                        try overlaps.append(alloc, .{
                            .u_read = rb,
                            .u_rev = rel_rev,
                            .v_read = ra,
                            .v_rev = false,
                            .ovl_len = @intCast(ovl_len),
                            .hang_u = @intCast(b_left),
                            .hang_v = @intCast(a_right),
                            .mismatches = @intCast(ver.mismatches),
                            .phred_llr = ver.phred_llr,
                        });
                    }
                }
            }
        }
        c_idx = ce;
    }

    var contained_count: u32 = 0;
    for (is_contained) |c| {
        if (c) contained_count += 1;
    }

    return .{
        .overlaps = overlaps.items,
        .is_contained = is_contained,
        .contained_count = contained_count,
        .seeds_indexed = seeds_indexed,
        .candidates_scored = candidates_scored,
    };
}
