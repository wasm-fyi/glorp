const std = @import("std");

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

pub fn buildCorpus(buf: []u8) []const u8 {
    const prose =
        "knuth-morris-pratt prefix tables avoid backtracking across long matches while " ++
        "boyer-moore-horspool bad-character shift tables skip large spans on mismatches. " ++
        "banana bandana ananas abracadabra indexing search engine pipeline! ";
    const dna_bases = "ACGT";

    var off: usize = 0;
    // 1. Prose block (~8 KB)
    var rep: usize = 0;
    while (rep < 36 and off + prose.len < buf.len) : (rep += 1) {
        @memcpy(buf[off .. off + prose.len], prose);
        off += prose.len;
    }

    // 2. DNA block (~8 KB) with planted motifs
    var rng: u64 = 0x4B4D50424D483031;
    var i: usize = 0;
    while (i < 8192 and off < buf.len) : (i += 1) {
        const r = splitmix64(&rng);
        buf[off] = dna_bases[@intCast(r & 3)];
        off += 1;
    }
    const motif = "GATTACAACAGATTACA";
    var m_pos: usize = off - 7500;
    while (m_pos + motif.len < off) : (m_pos += 613) {
        @memcpy(buf[m_pos .. m_pos + motif.len], motif);
    }

    // 3. Periodic pathological block (~4 KB)
    var p: usize = 0;
    while (p < 4096 and off < buf.len) : (p += 1) {
        buf[off] = if ((p % 19) == 18) 'b' else 'a';
        off += 1;
    }

    // 4. Structured log lines (~4 KB)
    const log_line = "[2026-12-18T15:19:00Z] idx=shard_07 query=\"prefix_match\" status=OK; ";
    while (off + log_line.len <= buf.len) {
        @memcpy(buf[off .. off + log_line.len], log_line);
        off += log_line.len;
    }

    return buf[0..off];
}
