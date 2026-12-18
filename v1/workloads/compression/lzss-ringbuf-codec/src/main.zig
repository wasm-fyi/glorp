const lzss = @import("lzss.zig");
const corpus = @import("corpus.zig");
const checksum = @import("checksum.zig");

const BLOCK_CAPACITY: usize = 16384;
const COMP_CAPACITY: usize = BLOCK_CAPACITY + (BLOCK_CAPACITY / 8) + 64;
const NUM_CORPORA: u32 = 6;

var g_codec: lzss.LzssCodec = undefined;
var g_input: [BLOCK_CAPACITY]u8 = undefined;
var g_comp: [COMP_CAPACITY]u8 = undefined;
var g_decomp: [BLOCK_CAPACITY]u8 = undefined;

export fn benchmark() u64 {
    var comp_crc: u32 = 0;
    var decomp_crc: u32 = 0;
    var comp_fnv: u64 = 14695981039346656037;
    var decomp_fnv: u64 = 14695981039346656037;
    var total_in: u64 = 0;
    var total_comp: u64 = 0;
    var stats_acc: u64 = 0;

    for (0..NUM_CORPORA) |idx| {
        const p: u32 = @intCast(idx);
        const cap: usize = 10240 + idx * 1024;
        const in_len = corpus.generateCorpus(&g_input, cap, p);

        const stats = g_codec.compress(g_input[0..in_len], &g_comp) catch {
            return 0xDEAD_0001_0000_0000 | @as(u64, p);
        };

        for (0..in_len) |i| {
            g_decomp[i] = 0x33;
        }

        const dec_len = g_codec.decompress(g_comp[0..stats.compressed_len], &g_decomp) catch {
            return 0xDEAD_0002_0000_0000 | @as(u64, p);
        };
        if (dec_len != in_len) {
            return 0xDEAD_0003_0000_0000 | @as(u64, dec_len);
        }

        for (0..in_len) |i| {
            if (g_decomp[i] != g_input[i]) {
                return 0xDEAD_0004_0000_0000 | (@as(u64, p) << 16) | @as(u64, i);
            }
        }

        // Verify truncated stream rejection on first block
        if (idx == 0 and stats.compressed_len > 8) {
            if (g_codec.decompress(g_comp[0..(stats.compressed_len - 2)], &g_decomp)) |_| {
                return 0xDEAD_0005_0000_0000;
            } else |_| {}
        }

        comp_crc = checksum.crc32Update(comp_crc, g_comp[0..stats.compressed_len]);
        decomp_crc = checksum.crc32Update(decomp_crc, g_decomp[0..in_len]);
        comp_fnv = checksum.fnv1aUpdate(comp_fnv, g_comp[0..stats.compressed_len]);
        decomp_fnv = checksum.fnv1aUpdate(decomp_fnv, g_decomp[0..in_len]);

        total_in += in_len;
        total_comp += stats.compressed_len;
        stats_acc +%= (@as(u64, stats.matches) << 32) ^ (@as(u64, stats.match_bytes) << 16) ^ stats.literals ^ stats.flag_groups;
    }

    var digest = comp_fnv ^ ((decomp_fnv << 19) | (decomp_fnv >> 45));
    digest ^= (@as(u64, comp_crc) << 32) | @as(u64, decomp_crc);
    digest ^= (total_comp << 22) ^ (total_in << 5) ^ stats_acc;
    return digest;
}
