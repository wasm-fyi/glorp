const std = @import("std");
const ac_mod = @import("automaton.zig");
const corpus_mod = @import("corpus.zig");

// Fixed 12 MiB arena reset on every benchmark() call for strict purity & idempotency.
var g_arena_buf: [12 * 1024 * 1024]u8 = undefined;

fn verifyKAT(allocator: std.mem.Allocator) !u64 {
    // Classic Aho-Corasick KAT: {"he", "she", "his", "hers"} on "ushers" -> 3 matches
    const pats1 = [_][]const u8{ "he", "she", "his", "hers" };
    const ac1 = try ac_mod.AhoCorasickDFA.build(allocator, &pats1, false);
    const s1 = ac1.scanAll("ushers");
    const r1 = ac1.scanNaive("ushers");
    if (s1.matches != 3 or s1.matches != r1.matches or s1.checksum != r1.checksum) {
        return 0xDEAD0101;
    }

    // Deep dictionary-suffix link KAT: every proper suffix is itself a pattern
    const pats2 = [_][]const u8{ "abcde", "bcde", "cde", "de", "e", "xbc", "cd" };
    const ac2 = try ac_mod.AhoCorasickDFA.build(allocator, &pats2, false);
    const s2 = ac2.scanAll("xxabcde_xbcde");
    const r2 = ac2.scanNaive("xxabcde_xbcde");
    if (s2.matches != r2.matches or s2.checksum != r2.checksum or s2.dict_hops == 0) {
        return 0xDEAD0102;
    }

    // Case-insensitive KAT
    const pats3 = [_][]const u8{ "Authorization", "Bearer", "SELECT" };
    const ac3 = try ac_mod.AhoCorasickDFA.build(allocator, &pats3, true);
    const s3 = ac3.scanAll("authorization: bearer select *");
    const r3 = ac3.scanNaive("authorization: bearer select *");
    if (s3.matches != 3 or s3.matches != r3.matches or s3.checksum != r3.checksum) {
        return 0xDEAD0103;
    }

    return 0;
}

inline fn mixStats(hasher: *std.hash.Fnv1a_64, s: ac_mod.ScanStats) void {
    var buf: [40]u8 = undefined;
    std.mem.writeInt(u64, buf[0..8], s.matches, .little);
    std.mem.writeInt(u64, buf[8..16], s.checksum, .little);
    std.mem.writeInt(u64, buf[16..24], s.state_transitions, .little);
    std.mem.writeInt(u64, buf[24..32], s.dict_hops, .little);
    std.mem.writeInt(u64, buf[32..40], s.simd_skips, .little);
    hasher.update(&buf);
}

fn runWorkload(allocator: std.mem.Allocator) !u64 {
    const kat_err = try verifyKAT(allocator);
    if (kat_err != 0) return kat_err;

    const keywords = try corpus_mod.buildKeywordDictionary(allocator);
    const ac_exact = try ac_mod.AhoCorasickDFA.build(allocator, keywords, false);
    const ac_ci = try ac_mod.AhoCorasickDFA.build(allocator, keywords, true);

    var hasher = std.hash.Fnv1a_64.init();
    var hdr: [24]u8 = undefined;
    std.mem.writeInt(u64, hdr[0..8], @intCast(ac_exact.nodes.items.len), .little);
    std.mem.writeInt(u64, hdr[8..16], @intCast(ac_exact.classes.num_classes), .little);
    std.mem.writeInt(u64, hdr[16..24], @intCast(ac_ci.nodes.items.len), .little);
    hasher.update(&hdr);

    const corpus_len: usize = 20480;
    for (0..3) |regime| {
        const text = try corpus_mod.synthesizeCorpus(allocator, keywords, regime, corpus_len);

        // 1. Exact overlapping scan
        const stats_exact = ac_exact.scanAll(text);
        if (stats_exact.matches < 100) return 0xDEAD0200 + @as(u64, regime);

        // Cross-check 1536-byte prefix against naive O(N*P) reference
        const chk_exact = ac_exact.scanAll(text[0..1536]);
        const ref_exact = ac_exact.scanNaive(text[0..1536]);
        if (chk_exact.matches != ref_exact.matches or chk_exact.checksum != ref_exact.checksum) {
            return 0xDEAD0300 + @as(u64, regime);
        }

        // 2. Leftmost-longest non-overlapping tokenizer scan
        const stats_ll = try ac_exact.scanLeftmostLongest(allocator, text);
        if (stats_ll.matches > stats_exact.matches) return 0xDEAD0400 + @as(u64, regime);

        // 3. Case-insensitive overlapping scan
        const stats_ci = ac_ci.scanAll(text);
        if (stats_ci.matches < stats_exact.matches) return 0xDEAD0500 + @as(u64, regime);

        const chk_ci = ac_ci.scanAll(text[0..1536]);
        const ref_ci = ac_ci.scanNaive(text[0..1536]);
        if (chk_ci.matches != ref_ci.matches or chk_ci.checksum != ref_ci.checksum) {
            return 0xDEAD0600 + @as(u64, regime);
        }

        mixStats(&hasher, stats_exact);
        mixStats(&hasher, stats_ll);
        mixStats(&hasher, stats_ci);
    }

    return hasher.final();
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return runWorkload(fba.allocator()) catch |err| {
        return 0xDEAD0000 | @as(u64, @intFromError(err));
    };
}
