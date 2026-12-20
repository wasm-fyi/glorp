const std = @import("std");

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

/// Fill `out` with diverse compression-oriented blocks:
/// 0: Tandem-repeat-heavy DNA / genomic motifs (exercises trSort prefix-doubling)
/// 1: Structured JSON / server log telemetry
/// 2: Binary delta-heavy sensor stream with repeated framing
pub fn fillCorpusBlock(kind: usize, out: []u8, seed: u64) void {
    var rng = seed;
    switch (kind) {
        0 => {
            const motifs = [_][]const u8{
                "ACGTACGTACGT",
                "GATTACAGATTACA",
                "TTTTAAAACCCCGGGG",
                "ACGTNNACGT",
                "CGCGATATCGCG",
            };
            var pos: usize = 0;
            while (pos < out.len) {
                const m = motifs[splitmix64(&rng) % motifs.len];
                const rep = 1 + (splitmix64(&rng) % 4);
                for (0..rep) |_| {
                    const take = @min(m.len, out.len - pos);
                    @memcpy(out[pos .. pos + take], m[0..take]);
                    pos += take;
                    if (pos >= out.len) break;
                }
                if (pos < out.len and (splitmix64(&rng) & 7) == 0) {
                    const bases = "ACGT";
                    out[pos] = bases[splitmix64(&rng) & 3];
                    pos += 1;
                }
            }
        },
        1 => {
            const frags = [_][]const u8{
                "{\"blk\":",
                ",\"algo\":\"divsufsort\",\"mem\":\"memory64\",",
                "\"ok\":true,\"crc\":",
                "0x9E3779B9",
                "}\n",
            };
            var pos: usize = 0;
            var seq: u32 = 10000;
            while (pos < out.len) {
                for (frags) |f| {
                    const take = @min(f.len, out.len - pos);
                    @memcpy(out[pos .. pos + take], f[0..take]);
                    pos += take;
                    if (pos >= out.len) break;
                }
                if (pos < out.len) {
                    out[pos] = '0' + @as(u8, @intCast(seq % 10));
                    pos += 1;
                    seq +%= 13;
                }
            }
        },
        else => {
            var v: u8 = 0x55;
            for (out, 0..) |*slot, i| {
                if ((i & 63) < 16) {
                    slot.* = @intCast((i & 15) * 17);
                } else {
                    const step: i16 = @as(i16, @intCast(splitmix64(&rng) & 7)) - 3;
                    v = @truncate(@as(u16, @bitCast(@as(i16, v) + step)));
                    slot.* = v;
                }
            }
        },
    }
}
