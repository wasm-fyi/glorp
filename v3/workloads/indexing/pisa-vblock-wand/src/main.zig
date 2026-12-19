const std = @import("std");
const corpus_mod = @import("corpus.zig");
const part = @import("partition_dp.zig");
const wand = @import("wand.zig");

const TOP_K: usize = 10;

// 16 MiB deterministic static scratch arena (reset cleanly on every benchmark() call)
var g_arena: [16 * 1024 * 1024]u8 align(16) = undefined;

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena);
    const alloc = fba.allocator();

    var checksum: u64 = 0xcbf29ce484222325;

    // 1. Synthesize Zipfian + topic-clustered corpus (8192 docs, 768 vocab) & 96 queries
    const corpus = corpus_mod.generateCorpus(alloc, 0x5049_5341_5642_5001) catch unreachable;
    checksum = fnvMix(checksum, corpus.total_postings);

    // 2. Build DP-partitioned Variable-Block PISA inverted index (PEF + SIMD Delta-Bitpack)
    const index = part.buildPisaIndex(alloc, &corpus, 0.08) catch unreachable;
    checksum = fnvMix(checksum, index.total_blocks);
    checksum = fnvMix(checksum, index.ef_blocks);
    checksum = fnvMix(checksum, index.delta_blocks);
    checksum = fnvMix(checksum, index.total_bits);

    // Hash compressed bitstream payload deterministically with Wyhash
    const used_words = (index.total_bits + 63) / 64;
    const stream_hash = std.hash.Wyhash.hash(
        0x5049_5341_4249_5453,
        std.mem.sliceAsBytes(index.bitstream[0..used_words]),
    );
    checksum = fnvMix(checksum, stream_hash);

    // 3. Execute all 96 queries through both Block-Max WAND and Variable-Block MaxScore
    //    and verify exact top-K equivalence against exhaustive scorer on the first 16 queries
    var bmw_hits: [TOP_K]wand.TopHit = undefined;
    var ms_hits: [TOP_K]wand.TopHit = undefined;
    var exact_hits: [TOP_K]wand.TopHit = undefined;

    var bmw_tel = wand.QueryTelemetry{};
    var ms_tel = wand.QueryTelemetry{};
    var exact_matches: u32 = 0;

    for (corpus.queries, 0..) |q, qi| {
        const n_bmw = wand.runBlockMaxWand(alloc, &index, q, TOP_K, &bmw_hits, &bmw_tel) catch unreachable;
        const n_ms = wand.runMaxScore(alloc, &index, q, TOP_K, &ms_hits, &ms_tel) catch unreachable;

        // Cross-check BMW == MaxScore bit-for-bit on every query
        if (n_bmw == n_ms) {
            var same = true;
            for (0..n_bmw) |i| {
                if (bmw_hits[i].doc_id != ms_hits[i].doc_id or bmw_hits[i].score != ms_hits[i].score) {
                    same = false;
                    break;
                }
            }
            if (same) exact_matches += 1;
        }

        // Cross-check against uncompressed exhaustive BM25 oracle on first 16 queries
        if (qi < 16) {
            const n_ex = wand.runExhaustive(alloc, &corpus, q, TOP_K, &exact_hits) catch unreachable;
            if (n_ex == n_bmw) {
                var same_ex = true;
                for (0..n_ex) |i| {
                    if (bmw_hits[i].doc_id != exact_hits[i].doc_id or bmw_hits[i].score != exact_hits[i].score) {
                        same_ex = false;
                        break;
                    }
                }
                if (same_ex) exact_matches += 1;
            }
        }

        // Fold ranked top-K docIDs and quantized BM25 scores into checksum
        checksum = fnvMix(checksum, n_bmw);
        for (0..n_bmw) |i| {
            checksum = fnvMix(checksum, (@as(u64, bmw_hits[i].doc_id) << 32) | bmw_hits[i].score);
        }
    }

    // 4. Fold engine pruning telemetry & exactness verification count
    checksum = fnvMix(checksum, exact_matches);
    checksum = fnvMix(checksum, bmw_tel.blocks_decoded);
    checksum = fnvMix(checksum, bmw_tel.blocks_skipped);
    checksum = fnvMix(checksum, bmw_tel.postings_scored);
    checksum = fnvMix(checksum, bmw_tel.bmw_upper_prunes);
    checksum = fnvMix(checksum, ms_tel.blocks_decoded);
    checksum = fnvMix(checksum, ms_tel.blocks_skipped);
    checksum = fnvMix(checksum, ms_tel.postings_scored);
    checksum = fnvMix(checksum, ms_tel.bmw_upper_prunes);

    return checksum;
}
