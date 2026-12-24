// LZSS compression over structured telemetry bytes with fixed sliding ring buffer and greedy longest-match.

export fn benchmark() u32 {
    const n: usize = 384;
    const win_size: usize = 64;
    const max_match: usize = 18;
    const min_match: usize = 3;

    var src: [n]u8 = undefined;
    var src_work: [n]u8 = undefined;

    // Structured telemetry with repeating frame headers and slowly varying payloads
    var rng: u32 = 0x2244_6688;
    for (0..n) |i| {
        const lane = i & 15;
        if (lane < 4) {
            src[i] = @intCast(0xA0 + lane);
        } else if (lane < 10) {
            src[i] = @intCast((i / 16) & 3);
        } else {
            rng = rng *% 1664525 +% 1013904223;
            src[i] = @truncate((rng >> 24) & 31);
        }
    }

    @memcpy(&src_work, &src);

    var tokens_lit: u32 = 0;
    var tokens_match: u32 = 0;
    var digest: u32 = 0x811C_9DC5;

    var pos: usize = 0;
    while (pos < n) {
        const win_start = if (pos > win_size) pos - win_size else 0;
        var best_len: usize = 0;
        var best_dist: usize = 0;

        var cand: usize = win_start;
        while (cand < pos) : (cand += 1) {
            var mlen: usize = 0;
            while (mlen < max_match and pos + mlen < n and src_work[cand + mlen] == src_work[pos + mlen]) {
                mlen += 1;
            }
            if (mlen > best_len) {
                best_len = mlen;
                best_dist = pos - cand;
            }
        }

        if (best_len >= min_match) {
            tokens_match +%= 1;
            digest ^= (@as(u32, @intCast(best_dist)) << 8) | @as(u32, @intCast(best_len));
            digest *%= 0x0100_0193;
            pos += best_len;
        } else {
            tokens_lit +%= 1;
            digest ^= 0x10000 | @as(u32, src_work[pos]);
            digest *%= 0x0100_0193;
            pos += 1;
        }
    }

    return digest ^ (tokens_match << 16) ^ tokens_lit;
}
