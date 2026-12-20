const std = @import("std");
const kmp = @import("kmp.zig");
const bmh = @import("bmh.zig");
const corpus = @import("corpus.zig");

var g_arena_mem: [128 * 1024]u8 = undefined;

const PATTERNS = [_][]const u8{
    "knuth-morris-pratt",
    "boyer-moore-horspool",
    "bad-character shift tables",
    "ana",
    "ananas",
    "abracadabra",
    "bandana",
    "indexing",
    "search engine pipeline!",
    "backtracking across long matches",
    "ACGT",
    "GATTACA",
    "GATTACAACAGATTACA",
    "ATAT",
    "CGCG",
    "aaaaaaaab",
    "aaaaaaaaaaaaaaaab",
    "aaa",
    "abab",
    "shard_07",
    "prefix_match",
    "status=OK",
    "2026-12-18T15:19:00Z",
    "nonexistent_pattern_xyz_999",
    "zzzzzzzz",
    "e",
    "tables",
    "skip large spans",
    "a",
    "b",
    "idx=",
    "query=\"prefix_match\"",
};

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_mem);
    const alloc = fba.allocator();

    const corpus_buf = alloc.alloc(u8, 28 * 1024) catch return 0;
    const text = corpus.buildCorpus(corpus_buf);

    const max_matches = 8192;
    const kmp_matches = alloc.alloc(u32, max_matches) catch return 0;
    const bmh_matches = alloc.alloc(u32, max_matches) catch return 0;
    const lps = alloc.alloc(u32, 128) catch return 0;

    var hasher = std.hash.Fnv1a_64.init();
    hasher.update(std.mem.asBytes(&text.len));

    var total_kmp_cmp: u64 = 0;
    var total_bmh_cmp: u64 = 0;

    for (PATTERNS) |pat| {
        kmp.buildLps(pat, lps[0..pat.len]);
        const bad_char = bmh.buildBadChar(pat);

        const kc = kmp.searchAll(text, pat, lps[0..pat.len], kmp_matches, &total_kmp_cmp);
        const bc = bmh.searchAll(text, pat, &bad_char, bmh_matches, &total_bmh_cmp);

        if (kc != bc) return 0;
        const stored = @min(kc, max_matches);
        for (0..stored) |idx| {
            if (kmp_matches[idx] != bmh_matches[idx]) return 0;
        }

        // Hash LPS, bad-char, match count, and sample offsets
        hasher.update(std.mem.sliceAsBytes(lps[0..pat.len]));
        hasher.update(std.mem.asBytes(&bad_char[pat[0]]));
        hasher.update(std.mem.asBytes(&kc));
        if (stored > 0) {
            hasher.update(std.mem.sliceAsBytes(kmp_matches[0..@min(stored, 64)]));
        }
    }

    hasher.update(std.mem.asBytes(&total_kmp_cmp));
    hasher.update(std.mem.asBytes(&total_bmh_cmp));
    return hasher.final();
}
