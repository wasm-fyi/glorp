const alias = @import("alias.zig");

pub const RANS_L: u32 = 1 << 16; // 65536

pub fn encodeBlock(tbl: *const alias.AliasTable, syms: []const u8, scratch_buf: []u8) []const u8 {
    var pos: usize = scratch_buf.len;
    var state: u32 = RANS_L;

    // Encode in reverse order for forward FIFO decoding
    var i: usize = syms.len;
    while (i > 0) {
        i -= 1;
        const s: usize = syms[i] & 63;
        const f: u32 = tbl.freq[s];
        const x_max: u32 = ((RANS_L >> alias.PROB_BITS) << 8) * f;
        while (state >= x_max) {
            pos -= 1;
            scratch_buf[pos] = @truncate(state);
            state >>= 8;
        }
        const q: u32 = state / f;
        const r: u32 = state % f;
        const slot: u32 = tbl.encode_slot[tbl.cum[s] + r];
        state = (q << alias.PROB_BITS) | slot;
    }

    // Flush 32-bit state big-endian at the start of the encoded stream
    pos -= 4;
    scratch_buf[pos + 0] = @truncate(state >> 24);
    scratch_buf[pos + 1] = @truncate(state >> 16);
    scratch_buf[pos + 2] = @truncate(state >> 8);
    scratch_buf[pos + 3] = @truncate(state);

    return scratch_buf[pos..];
}

// Pure Zig tail-call verification pass over decoded symbols
pub fn verifyDecodedTail(expected: []const u8, decoded: []const u8, idx: usize, acc: u64) u64 {
    if (idx >= expected.len) return acc;
    if (expected[idx] != decoded[idx]) return 0xBAD00000_00000000 | @as(u64, idx);
    const next_acc = (acc *% 1099511628211) ^ @as(u64, decoded[idx]);
    return @call(.always_tail, verifyDecodedTail, .{ expected, decoded, idx + 1, next_acc });
}
