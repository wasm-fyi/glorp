const std = @import("std");
const lzrw3 = @import("lzrw3.zig");

const BLOCK_CAP: usize = 8192;
var g_src: [BLOCK_CAP]u8 = undefined;
var g_comp: [BLOCK_CAP + 2048]u8 = undefined;
var g_dec: [BLOCK_CAP]u8 = undefined;

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

fn fillPayload(buf: []u8, kind: usize, seed: u64) usize {
    var rng = seed;
    if (kind == 0) {
        // Structured CSV/telemetry rows (highly compressible)
        var pos: usize = 0;
        const tmpl = "node=edge-04,status=200,lat=12ms,region=us-west,tag=";
        while (pos + tmpl.len + 16 <= buf.len) {
            @memcpy(buf[pos .. pos + tmpl.len], tmpl);
            pos += tmpl.len;
            const r = splitmix64(&rng);
            for (0..8) |k| {
                buf[pos + k] = @intCast('A' + ((r >> @intCast(k * 4)) & 0x07));
            }
            pos += 8;
            buf[pos] = '\n';
            pos += 1;
        }
        return pos;
    } else if (kind == 1) {
        // Binary protocol frames with repeated 16-byte headers
        var pos: usize = 0;
        while (pos + 32 <= buf.len) {
            const r = splitmix64(&rng);
            for (0..16) |k| {
                buf[pos + k] = @intCast((k * 13 + 7) & 0x3F);
            }
            for (0..16) |k| {
                buf[pos + 16 + k] = @intCast((r >> @intCast((k & 7) * 8)) & 0x0F);
            }
            pos += 32;
        }
        return pos;
    } else {
        // High-entropy random block (triggers LZRW3 copy-block fallback)
        const n: usize = 2048;
        var pos: usize = 0;
        while (pos + 8 <= n) {
            const r = splitmix64(&rng);
            std.mem.writeInt(u64, buf[pos..][0..8], r, .little);
            pos += 8;
        }
        return n;
    }
}

export fn benchmark() u64 {
    var checksum: u64 = 0xcbf29ce484222325;
    // Confirm memory64 pointer size (8 bytes)
    checksum = fnvMix(checksum, @sizeOf(usize));

    for (0..4) |run| {
        const kind = run % 3;
        const src_len = fillPayload(&g_src, kind, 0x33F3_2026_0001_0000 +% @as(u64, @intCast(run)));
        const comp_len = lzrw3.compress(g_src[0..src_len], &g_comp);
        if (comp_len == 0) @trap();

        // For compressible kinds (0 and 1), ensure compression actually shrank payload
        if (kind < 2 and comp_len >= src_len) @trap();

        // Record dictionary digest (note: raw pointers inside $dict_mem depend on static g_src/g_comp/g_dec addrs, deterministic!)
        const enc_dict_h = lzrw3.dict_digest();

        @memset(g_dec[0..src_len], 0);
        const dec_len = lzrw3.decompress(g_comp[0..comp_len], &g_dec) orelse @trap();
        if (dec_len != src_len) @trap();
        if (!std.mem.eql(u8, g_src[0..src_len], g_dec[0..dec_len])) @trap();

        const dec_dict_h = lzrw3.dict_digest();

        var xxh = std.hash.XxHash64.init(0x9E37_79B9_7F4A_7C15);
        xxh.update(g_comp[0..comp_len]);
        checksum = fnvMix(checksum, xxh.final());

        var xxh_d = std.hash.XxHash64.init(0xBF58_476D_1CE4_E5B9);
        xxh_d.update(g_dec[0..dec_len]);
        checksum = fnvMix(checksum, xxh_d.final());

        checksum = fnvMix(checksum, @intCast(comp_len));
        checksum = fnvMix(checksum, enc_dict_h ^ dec_dict_h);
    }

    return checksum;
}
