const std = @import("std");
const alias = @import("alias.zig");
const rans = @import("rans.zig");

extern "alias_rt" fn rt_rans_alias_decode(
    alias_ptr: u64,
    freq_ptr: u64,
    stream_ptr: u64,
    stream_len: u32,
    out_ptr: u64,
    n_syms: u32,
) callconv(.c) u64;

var heap_buf: [512 * 1024]u8 align(16) = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn generateCorpusBlock(out: []u8, seed: u64) [alias.ALPHABET]u32 {
    var counts: [alias.ALPHABET]u32 = @splat(0);
    var rng = seed;
    for (out, 0..) |*b, idx| {
        const r = splitmix64(&rng);
        // Skewed realistic distribution across 4 symbol classes (0..15, 16..31, 32..47, 48..63)
        const cls: usize = if ((r & 7) < 4) 0 else if ((r & 7) < 6) 1 else if ((r & 7) == 6) 2 else 3;
        const sub: usize = @intCast(((r >> 4) ^ (idx *% 3)) & 15);
        const sym: u8 = @intCast(cls * 16 + ((sub * sub) & 15));
        b.* = sym;
        counts[sym] += 1;
    }
    return counts;
}

pub export fn benchmark() callconv(.c) u32 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    const N_BLOCKS: usize = 12;
    const BLOCK_LEN: usize = 2048;

    const syms = alloc.alloc(u8, BLOCK_LEN) catch return 0xBAD00001;
    const scratch = alloc.alloc(u8, BLOCK_LEN * 2 + 64) catch return 0xBAD00002;
    const decoded = alloc.alloc(u8, BLOCK_LEN) catch return 0xBAD00003;

    var total_acc: u64 = 0x243f6a8885a308d3;

    for (0..N_BLOCKS) |blk| {
        const counts = generateCorpusBlock(syms, 0x9e3779b97f4a7c15 ^ (@as(u64, blk) *% 0xbf58476d1ce4e5b9));
        var tbl = alias.AliasTable.build(&counts);
        const stream = rans.encodeBlock(&tbl, syms, scratch);

        // Bulk-memory zero decoded buffer before decode
        @memset(decoded, 0);

        const rt_digest = rt_rans_alias_decode(
            @intFromPtr(&tbl.entries[0]),
            @intFromPtr(&tbl.freq[0]),
            @intFromPtr(stream.ptr),
            @intCast(stream.len),
            @intFromPtr(decoded.ptr),
            @intCast(BLOCK_LEN),
        );

        const tail_digest = rans.verifyDecodedTail(syms, decoded, 0, 0xcbf29ce484222325);
        if ((tail_digest >> 32) == 0xBAD00000) {
            return @truncate(tail_digest);
        }

        const xx = std.hash.XxHash64.hash(rt_digest ^ tail_digest, decoded);
        total_acc ^= xx +% @as(u64, stream.len);
    }

    return @truncate(total_acc ^ (total_acc >> 32));
}
