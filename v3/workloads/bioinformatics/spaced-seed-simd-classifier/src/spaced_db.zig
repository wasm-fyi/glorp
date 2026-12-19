//! Memory64 open-addressed multi-spaced-seed hash table with LCA collision merging.

const std = @import("std");
const tax = @import("taxonomy.zig");

pub const NUM_SEEDS: usize = 4;
pub const TABLE_CAP: usize = 131072; // power of 2
pub const TABLE_MASK: usize = TABLE_CAP - 1;

pub const SpacedSeedMask = struct {
    span: u8,
    weight: u8,
    // Care offsets within [0..span)
    care_pos: [10]u8,
};

// Multi-spaced-seed bank anchored on 1110110111 family (weight 10, spans 14..15)
pub const SEED_MASKS = [NUM_SEEDS]SpacedSeedMask{
    .{ .span = 14, .weight = 10, .care_pos = .{ 0, 1, 2, 4, 5, 7, 8, 9, 11, 13 } }, // 11101101110101
    .{ .span = 14, .weight = 10, .care_pos = .{ 0, 1, 3, 4, 6, 8, 9, 10, 12, 13 } }, // 11011010111011
    .{ .span = 14, .weight = 10, .care_pos = .{ 0, 1, 2, 5, 6, 8, 9, 10, 12, 13 } }, // 11100110111011
    .{ .span = 14, .weight = 10, .care_pos = .{ 0, 2, 3, 4, 6, 7, 9, 10, 12, 13 } }, // 10111011011011
};

pub const SeedSlot = struct {
    key: u32, // bit 31 = occupied, bits 20..21 = seed_id, bits 0..19 = canonical 20-bit kmer
    taxon: u16,
    hit_species_cnt: u16,
};

pub const SpacedSeedIndex = struct {
    slots: []SeedSlot,
    unique_keys: u32,
    lca_merges: u32,
};

inline fn hashKey(key: u32) usize {
    var x: u64 = key;
    x = (x ^ (x >> 16)) *% 0x45d9f3b;
    x = (x ^ (x >> 16)) *% 0x45d9f3b;
    return @intCast(((x >> 16) ^ x) & TABLE_MASK);
}

pub inline fn extractCanonicalSeed(seq: []const u8, offset: usize, seed_id: usize) u32 {
    const mask = SEED_MASKS[seed_id];
    var fwd: u32 = 0;
    var rev: u32 = 0;
    inline for (0..10) |k| {
        const p_f = offset + mask.care_pos[k];
        const b_f: u32 = seq[p_f] & 3;
        fwd = (fwd << 2) | b_f;

        // Reverse-complement care position mirrored across span
        const p_r = offset + (mask.span - 1 - mask.care_pos[k]);
        const b_r: u32 = (seq[p_r] ^ 3) & 3;
        rev = (rev << 2) | b_r;
    }
    const canon = if (fwd < rev) fwd else rev;
    return 0x8000_0000 | (@as(u32, @intCast(seed_id)) << 20) | canon;
}

pub fn buildSpacedIndex(alloc: std.mem.Allocator, tree: *const tax.TaxonomyTree) !SpacedSeedIndex {
    const slots = try alloc.alloc(SeedSlot, TABLE_CAP);
    @memset(slots, SeedSlot{ .key = 0, .taxon = 0, .hit_species_cnt = 0 });

    var idx = SpacedSeedIndex{
        .slots = slots,
        .unique_keys = 0,
        .lca_merges = 0,
    };

    for (0..tax.NUM_SPECIES) |s| {
        const seq = tree.genomes[s];
        const sp_tax = tree.species_tax_ids[s];
        const max_off = seq.len - 14;

        var pos: usize = 0;
        while (pos <= max_off) : (pos += 1) {
            for (0..NUM_SEEDS) |sid| {
                const key = extractCanonicalSeed(seq, pos, sid);
                var slot = hashKey(key);
                while (true) {
                    const cur = &slots[slot];
                    if (cur.key == 0) {
                        cur.key = key;
                        cur.taxon = sp_tax;
                        cur.hit_species_cnt = 1;
                        idx.unique_keys += 1;
                        break;
                    } else if (cur.key == key) {
                        const prev = cur.taxon;
                        const merged = tree.lca(prev, sp_tax);
                        if (merged != prev) {
                            cur.taxon = merged;
                            idx.lca_merges += 1;
                        }
                        cur.hit_species_cnt +|= 1;
                        break;
                    }
                    slot = (slot + 1) & TABLE_MASK;
                }
            }
        }
    }

    return idx;
}

pub inline fn lookupSeed(idx: *const SpacedSeedIndex, key: u32) ?SeedSlot {
    var slot = hashKey(key);
    while (true) {
        const cur = idx.slots[slot];
        if (cur.key == 0) return null;
        if (cur.key == key) return cur;
        slot = (slot + 1) & TABLE_MASK;
    }
}
