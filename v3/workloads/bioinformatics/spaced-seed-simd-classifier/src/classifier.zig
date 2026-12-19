//! Metagenomic read classifier with multi-spaced-seed root-to-leaf LCA scoring
//! and SIMD / relaxed-SIMD popcnt alignment verification.

const std = @import("std");
const tax = @import("taxonomy.zig");
const db = @import("spaced_db.zig");

pub const NUM_READS: usize = 320;
pub const READ_LEN: usize = 128; // multiple of 16 for SIMD

pub const ReadRecord = struct {
    bases: [READ_LEN]u8,
    true_species: u16,
    true_offset: u16,
    is_decoy: bool,
};

pub const ClassifyStats = struct {
    classified_reads: u32,
    species_exact_hits: u32,
    genus_or_better_hits: u32,
    unclassified_reads: u32,
    total_seed_hits: u32,
    total_popcnt_matches: u64,
    cumulative_llr_milli: i64,
    called_taxons: [NUM_READS]u16,
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

pub fn synthesizeMetagenomicReads(alloc: std.mem.Allocator, tree: *const tax.TaxonomyTree, seed: u64) ![]ReadRecord {
    const reads = try alloc.alloc(ReadRecord, NUM_READS);
    var rng = seed;

    for (0..NUM_READS) |r| {
        var rec: ReadRecord = undefined;
        if ((r % 16) == 15) {
            // Decoy / host background read that should remain unclassified or low-support
            rec.true_species = 0;
            rec.true_offset = 0;
            rec.is_decoy = true;
            for (0..READ_LEN) |i| {
                rec.bases[i] = @intCast(splitmix64(&rng) & 3);
            }
        } else {
            const sp_idx = r % tax.NUM_SPECIES;
            const sp_tax = tree.species_tax_ids[sp_idx];
            const genome = tree.genomes[sp_idx];
            const max_off = genome.len - READ_LEN;
            const off: usize = @intCast(splitmix64(&rng) % max_off);
            const rev = (r & 1) != 0;

            rec.true_species = sp_tax;
            rec.true_offset = @intCast(off);
            rec.is_decoy = false;

            // Divergent viral/bacterial substitution rate 7%..13%
            const mut_pct: u64 = 7 + (r % 7);
            for (0..READ_LEN) |i| {
                const src_b = if (rev) (genome[off + READ_LEN - 1 - i] ^ 3) else genome[off + i];
                if ((splitmix64(&rng) % 100) < mut_pct) {
                    rec.bases[i] = @intCast((src_b + 1 + (splitmix64(&rng) % 3)) & 3);
                } else {
                    rec.bases[i] = src_b;
                }
            }
        }
        reads[r] = rec;
    }

    return reads;
}

/// Relaxed-SIMD + SIMD128 popcnt verification of candidate alignment window.
/// Packs 16-base chunks into bitmasks, computes bitwise match count via @popCount,
/// and accumulates log-likelihood via `@mulAdd` (`f32x4.relaxed_madd`).
noinline fn verifyAlignmentRelaxed(read_bases: []const u8, ref_bases: []const u8) struct { matches: u32, llr: f32 } {
    const Vec16 = @Vector(16, u8);
    const Vec4f = @Vector(4, f32);

    var matches: u32 = 0;
    var llr_vec: Vec4f = @splat(0.0);
    const match_w: Vec4f = @splat(0.24);
    const mismatch_w: Vec4f = @splat(-1.15);

    var i: usize = 0;
    while (i + 16 <= READ_LEN) : (i += 16) {
        const va: Vec16 = read_bases[i..][0..16].*;
        const vb: Vec16 = ref_bases[i..][0..16].*;
        const eq_mask = va == vb;
        // Convert boolean SIMD lanes to 16-bit integer mask and use popcount!
        const bit_u16: u16 = @bitCast(eq_mask);
        const block_m: u32 = @popCount(bit_u16);
        matches += block_m;

        // Accumulate 4-lane match/mismatch LLR via relaxed FMA
        const lane_m: Vec4f = .{
            @floatFromInt(@popCount(bit_u16 & 0x000F)),
            @floatFromInt(@popCount((bit_u16 >> 4) & 0x000F)),
            @floatFromInt(@popCount((bit_u16 >> 8) & 0x000F)),
            @floatFromInt(@popCount((bit_u16 >> 12) & 0x000F)),
        };
        const lane_mm: Vec4f = @as(Vec4f, @splat(4.0)) - lane_m;
        llr_vec = @mulAdd(Vec4f, lane_m, match_w, llr_vec);
        llr_vec = @mulAdd(Vec4f, lane_mm, mismatch_w, llr_vec);
    }

    const total_llr = @reduce(.Add, llr_vec);
    return .{ .matches = matches, .llr = total_llr };
}

pub fn classifyAllReads(
    tree: *const tax.TaxonomyTree,
    index: *const db.SpacedSeedIndex,
    reads: []const ReadRecord,
) ClassifyStats {
    var stats = ClassifyStats{
        .classified_reads = 0,
        .species_exact_hits = 0,
        .genus_or_better_hits = 0,
        .unclassified_reads = 0,
        .total_seed_hits = 0,
        .total_popcnt_matches = 0,
        .cumulative_llr_milli = 0,
        .called_taxons = @splat(0),
    };

    for (0..reads.len) |r| {
        const rec = &reads[r];
        var counts: [tax.NUM_TAXONS]u32 = @splat(0);
        var hit_total: u32 = 0;

        var pos: usize = 0;
        while (pos <= READ_LEN - 14) : (pos += 1) {
            for (0..db.NUM_SEEDS) |sid| {
                const key = db.extractCanonicalSeed(&rec.bases, pos, sid);
                if (db.lookupSeed(index, key)) |slot| {
                    // Weight specificity higher for narrower taxonomic ranks
                    const w: u32 = switch (tree.nodes[slot.taxon].rank) {
                        3 => 3,
                        2 => 2,
                        else => 1,
                    };
                    counts[slot.taxon] += w;
                    hit_total += 1;
                }
            }
        }
        stats.total_seed_hits += hit_total;

        if (hit_total < 4) {
            stats.unclassified_reads += 1;
            stats.called_taxons[r] = 0;
            continue;
        }

        // Kraken-style root-to-leaf path scoring
        var best_taxon: u16 = 1;
        var best_score: u32 = 0;
        for (1..tax.NUM_TAXONS) |tid_usize| {
            const tid: u16 = @intCast(tid_usize);
            if (counts[tid] == 0) continue;
            var path_score: u32 = 0;
            var cur = tid;
            while (true) {
                path_score += counts[cur];
                if (cur == 1) break;
                cur = tree.nodes[cur].parent;
            }
            if (path_score > best_score) {
                best_score = path_score;
                best_taxon = tid;
            }
        }

        stats.classified_reads += 1;
        stats.called_taxons[r] = best_taxon;

        if (!rec.is_decoy) {
            if (best_taxon == rec.true_species) {
                stats.species_exact_hits += 1;
            }
            if (tree.isAncestor(best_taxon, rec.true_species)) {
                stats.genus_or_better_hits += 1;
            }
            // Verify alignment at candidate species window using relaxed-SIMD popcnt
            const sp_idx: usize = rec.true_species - 9;
            const ref_slice = tree.genomes[sp_idx][rec.true_offset..][0..READ_LEN];
            const ver = verifyAlignmentRelaxed(&rec.bases, ref_slice);
            stats.total_popcnt_matches += ver.matches;
            // Exercises sign-ext + nontrapping-fptoint
            const q_llr: i32 = @intFromFloat(ver.llr * 100.0);
            stats.cumulative_llr_milli += @as(i64, q_llr);
        }
    }

    return stats;
}
