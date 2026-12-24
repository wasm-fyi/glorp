// Asymmetric Numeral Systems (rANS) encoder and decoder with 8-bit renormalization.

export fn benchmark() u32 {
    const n_sym: usize = 8;
    const prob_bits: u5 = 8;
    const prob_scale: u32 = 1 << prob_bits; // 256
    const rans_l: u32 = 1 << 16;

    // Symbol frequencies summing to 256
    const freq = [n_sym]u32{ 72, 56, 40, 28, 22, 16, 12, 10 };
    const cum = [n_sym]u32{ 0, 72, 128, 168, 196, 218, 234, 246 };

    var sym_lut: [256]u8 = undefined;
    for (0..n_sym) |s| {
        for (cum[s] .. cum[s] + freq[s]) |slot| {
            sym_lut[slot] = @intCast(s);
        }
    }

    const msg_len: usize = 384;
    var msg: [msg_len]u8 = undefined;
    var stream: [msg_len * 2]u8 = undefined;
    var stream_copy: [msg_len * 2]u8 = undefined;

    var rng: u32 = 0x517C_C1B7;
    for (0..msg_len) |i| {
        rng = rng *% 1664525 +% 1013904223;
        msg[i] = sym_lut[(rng >> 24) & 255];
    }

    // rANS encode in reverse order
    var state: u32 = rans_l;
    var sp: usize = 0;
    var i: usize = msg_len;
    while (i > 0) {
        i -= 1;
        const s = msg[i];
        const f = freq[s];
        const c = cum[s];
        const x_max = ((rans_l >> prob_bits) << 8) *% f;
        while (state >= x_max) {
            stream[sp] = @truncate(state & 0xFF);
            sp += 1;
            state >>= 8;
        }
        state = ((state / f) << prob_bits) +% (state % f) +% c;
    }

    @memcpy(stream_copy[0..sp], stream[0..sp]);

    // rANS decode forward and verify exact round-trip
    var dec_state: u32 = state;
    var rp: usize = sp;
    var mismatches: u32 = 0;
    var hash: u32 = state;

    for (0..msg_len) |k| {
        const slot = dec_state & (prob_scale - 1);
        const s = sym_lut[slot];
        if (s != msg[k]) mismatches +%= 1;
        dec_state = freq[s] *% (dec_state >> prob_bits) +% slot -% cum[s];
        while (dec_state < rans_l and rp > 0) {
            rp -= 1;
            dec_state = (dec_state << 8) | @as(u32, stream_copy[rp]);
        }
        hash ^= dec_state +% @as(u32, s);
        hash *%= 0x0100_0193;
    }

    return hash ^ (@as(u32, @intCast(sp)) << 12) ^ (mismatches << 24);
}
