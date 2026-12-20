const std = @import("std");
const corpus = @import("corpus.zig");
const trie = @import("trie.zig");

var codec: trie.Lz78Codec = undefined;
var input_buf: [corpus.MAX_INPUT_LEN]u8 = undefined;
var comp_buf: [corpus.MAX_INPUT_LEN * 2 + 64]u8 = undefined;
var decomp_buf: [corpus.MAX_INPUT_LEN]u8 = undefined;

fn mixU32(h: *std.hash.Fnv1a_64, v: u32) void {
    const bytes = [4]u8{
        @intCast(v & 0xFF),
        @intCast((v >> 8) & 0xFF),
        @intCast((v >> 16) & 0xFF),
        @intCast((v >> 24) & 0xFF),
    };
    h.update(&bytes);
}

export fn benchmark() u64 {
    var hasher = std.hash.Fnv1a_64.init();
    var total_phrases: u64 = 0;
    var total_resets: u64 = 0;
    var crc_acc: u32 = 0;

    const limits = [2]u16{ 512, 4096 };

    var profile: u32 = 0;
    while (profile < 4) : (profile += 1) {
        const in_len = corpus.generateCorpus(profile, &input_buf);
        const limit = limits[profile & 1];

        @memset(&comp_buf, 0);
        const stats = codec.compress(input_buf[0..in_len], &comp_buf, limit) orelse {
            return 0xDEAD000100000000 | @as(u64, profile);
        };

        @memset(decomp_buf[0..in_len], 0xCC);
        const dec_len = codec.decompress(comp_buf[0..stats.out_bytes], &decomp_buf) orelse {
            return 0xDEAD000200000000 | @as(u64, profile);
        };

        if (dec_len != in_len) {
            return 0xDEAD000300000000 | @as(u64, dec_len);
        }

        if (!std.mem.eql(u8, input_buf[0..in_len], decomp_buf[0..in_len])) {
            return 0xDEAD000400000000 | @as(u64, profile);
        }

        total_phrases += stats.phrases;
        total_resets += stats.resets;
        crc_acc ^= std.hash.Crc32.hash(comp_buf[0..stats.out_bytes]);

        hasher.update(comp_buf[0..stats.out_bytes]);
        hasher.update(decomp_buf[0..in_len]);
        mixU32(&hasher, @intCast(stats.out_bytes));
        mixU32(&hasher, stats.phrases);
        mixU32(&hasher, stats.resets);
        mixU32(&hasher, stats.max_depth);
        mixU32(&hasher, stats.trie_probes);
    }

    return hasher.final() ^ (@as(u64, crc_acc) << 32) ^ (total_phrases << 12) ^ total_resets;
}
