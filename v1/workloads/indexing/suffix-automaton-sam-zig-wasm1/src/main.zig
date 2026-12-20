const std = @import("std");
const sam_mod = @import("sam.zig");

// Fixed 4 MiB arena reset on every benchmark() call for strict purity & idempotency.
var g_arena_buf: [4 * 1024 * 1024]u8 = undefined;

fn splitmix64(x_in: u64) u64 {
    var z = x_in +% 0x9E3779B97F4A7C15;
    z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

/// Independent O(N^2 log N) suffix-array + LCP verifier for distinct substring count.
fn naiveDistinctSubstrings(allocator: std.mem.Allocator, data: []const u8) !u64 {
    const n = data.len;
    const suffixes = try allocator.alloc(usize, n);
    for (0..n) |i| suffixes[i] = i;

    const Ctx = struct {
        buf: []const u8,
        pub fn lessThan(ctx: @This(), a: usize, b: usize) bool {
            return std.mem.order(u8, ctx.buf[a..], ctx.buf[b..]) == .lt;
        }
    };
    std.sort.pdq(usize, suffixes, Ctx{ .buf = data }, Ctx.lessThan);

    var lcp_sum: u64 = 0;
    for (1..n) |i| {
        const s1 = data[suffixes[i - 1]..];
        const s2 = data[suffixes[i]..];
        const lim = @min(s1.len, s2.len);
        var lcp: usize = 0;
        while (lcp < lim and s1[lcp] == s2[lcp]) : (lcp += 1) {}
        lcp_sum += @intCast(lcp);
    }
    const total: u64 = (@as(u64, n) * (@as(u64, n) + 1)) / 2;
    return total - lcp_sum;
}

fn verifyKAT(allocator: std.mem.Allocator) !bool {
    const s1_raw = "abcbc";
    const s2_raw = "xbcby";
    var s1: [5]u8 = undefined;
    var s2: [5]u8 = undefined;
    sam_mod.normalizeSimd(s1_raw, &s1);
    sam_mod.normalizeSimd(s2_raw, &s2);

    var sam = try sam_mod.SuffixAutomaton.init(allocator, 32);
    sam.buildFromSlice(&s1);
    const distinct = sam.finalize();
    if (distinct != 12) return false;
    if (sam.states[0].dp_paths != 12) return false;

    var pat_bc: [2]u8 = undefined;
    sam_mod.normalizeSimd("bc", &pat_bc);
    if (sam.countOccurrences(&pat_bc) != 2) return false;

    const lcs = sam.longestCommonSubstring(&s2);
    if (lcs.length != 3) return false;

    // Cross-check SAM distinct substrings against suffix-sort LCP oracle on len=180
    const len_chk = 180;
    const raw = try allocator.alloc(u8, len_chk);
    const norm = try allocator.alloc(u8, len_chk);
    var rng: u64 = 0x13579BDF2468ACE0;
    for (0..len_chk) |i| {
        rng = splitmix64(rng);
        raw[i] = 'a' + @as(u8, @intCast(rng % 6));
    }
    sam_mod.normalizeSimd(raw, norm);

    var sam2 = try sam_mod.SuffixAutomaton.init(allocator, len_chk);
    sam2.buildFromSlice(norm);
    const sam_dist = sam2.finalize();
    const ref_dist = try naiveDistinctSubstrings(allocator, norm);
    if (sam_dist != ref_dist) return false;

    return true;
}

fn runWorkload(allocator: std.mem.Allocator) !u64 {
    if (!(try verifyKAT(allocator))) {
        return error.KatFailed;
    }

    var hasher = std.hash.Fnv1a_64.init();
    const text_len: usize = 1600;
    var texts: [3][]u8 = undefined;
    for (0..3) |t| {
        const raw = try allocator.alloc(u8, text_len);
        const norm = try allocator.alloc(u8, text_len);
        var rng: u64 = 0xCAFEBABE00000001 +% @as(u64, t) *% 0x9E3779B97F4A7C15;
        for (0..text_len) |i| {
            rng = splitmix64(rng);
            if (t == 0) {
                // Quasi-periodic DNA-like alphabet (4 symbols)
                raw[i] = switch (rng & 3) {
                    0 => 'a',
                    1 => 'c',
                    2 => 'g',
                    else => 't',
                };
            } else if (t == 1) {
                // Structured identifier alphabet (12 symbols with planted repeats)
                raw[i] = 'a' + @as(u8, @intCast(rng % 12));
            } else {
                // Full 26-letter sequence sharing motif blocks with t=1
                raw[i] = 'a' + @as(u8, @intCast(rng % 26));
            }
        }
        // Plant shared multi-byte motifs across texts for LCS verification
        const motif = "algorithmicpatternmatch";
        if (t == 1) {
            @memcpy(raw[412 .. 412 + motif.len], motif);
        } else if (t == 2) {
            @memcpy(raw[977 .. 977 + motif.len], motif);
        }
        sam_mod.normalizeSimd(raw, norm);
        texts[t] = norm;
    }

    var sams: [3]sam_mod.SuffixAutomaton = undefined;
    for (0..3) |t| {
        sams[t] = try sam_mod.SuffixAutomaton.init(allocator, text_len);
        sams[t].buildFromSlice(texts[t]);
        const distinct = sams[t].finalize();
        if (distinct < text_len) return error.InvalidDistinctCount;

        var buf: [16]u8 = undefined;
        std.mem.writeInt(u64, buf[0..8], distinct, .little);
        std.mem.writeInt(u64, buf[8..16], @intCast(sams[t].num_states), .little);
        hasher.update(&buf);

        // Query 64 substrings of lengths 3..12 sampled from the text
        for (0..64) |q| {
            const off = (q * 23) % (text_len - 16);
            const plen = 3 + (q % 10);
            const occ = sams[t].countOccurrences(texts[t][off .. off + plen]);
            if (occ == 0) return error.MissingSubstring;
            var obuf: [4]u8 = undefined;
            std.mem.writeInt(u32, &obuf, occ, .little);
            hasher.update(&obuf);
        }

        // Query 16 k-th lexicographical substrings
        for (1..17) |step| {
            const k = (distinct * step) / 17 + 1;
            const kh = sams[t].kthSubstringHash(k);
            var kbuf: [8]u8 = undefined;
            std.mem.writeInt(u64, &kbuf, kh, .little);
            hasher.update(&kbuf);
        }
    }

    // Compute LCS between texts[1] and texts[2] (must find at least the planted 23-byte motif)
    const lcs12 = sams[1].longestCommonSubstring(texts[2]);
    if (lcs12.length < 23) return error.LcsTooShort;
    const lcs01 = sams[0].longestCommonSubstring(texts[1]);

    var lbuf: [24]u8 = undefined;
    std.mem.writeInt(u32, lbuf[0..4], lcs12.length, .little);
    std.mem.writeInt(u32, lbuf[4..8], lcs12.t1_end, .little);
    std.mem.writeInt(u32, lbuf[8..12], lcs12.t2_end, .little);
    std.mem.writeInt(u32, lbuf[12..16], lcs01.length, .little);
    std.mem.writeInt(u32, lbuf[16..20], lcs01.t1_end, .little);
    std.mem.writeInt(u32, lbuf[20..24], lcs01.t2_end, .little);
    hasher.update(&lbuf);

    return hasher.final();
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return runWorkload(fba.allocator()) catch |err| {
        return 0xDEAD0000 | @as(u64, @intFromError(err));
    };
}
