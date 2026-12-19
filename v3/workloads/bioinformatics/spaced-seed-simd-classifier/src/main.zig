//! Spaced-seed metagenomic classifier in Wasm 3.0 memory64 + relaxed-simd.

const std = @import("std");
const tax = @import("taxonomy.zig");
const db = @import("spaced_db.zig");
const clf = @import("classifier.zig");

var g_arena_buf: [8 * 1024 * 1024]u8 align(16) = undefined;

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    var hasher = std.crypto.hash.Blake3.init(.{});
    const seeds = [2]u64{ 0x59ACED2026001, 0x59ACED2026002 };

    for (seeds) |seed| {
        fba.reset();
        const tree = tax.buildTaxonomyAndGenomes(alloc, seed) catch unreachable;
        const index = db.buildSpacedIndex(alloc, &tree) catch unreachable;
        const reads = clf.synthesizeMetagenomicReads(alloc, &tree, seed ^ 0xA5A5A5A5A5A5A5A5) catch unreachable;
        const stats = clf.classifyAllReads(&tree, &index, reads);

        const summary = [_]u64{
            index.unique_keys,
            index.lca_merges,
            stats.classified_reads,
            stats.species_exact_hits,
            stats.genus_or_better_hits,
            stats.unclassified_reads,
            stats.total_seed_hits,
            stats.total_popcnt_matches,
            @bitCast(stats.cumulative_llr_milli),
        };
        hasher.update(std.mem.sliceAsBytes(&summary));
        hasher.update(std.mem.sliceAsBytes(&stats.called_taxons));
    }

    var out: [32]u8 = undefined;
    hasher.final(&out);
    return std.mem.readInt(u64, out[0..8], .little);
}
