module rans;

import arena;

private enum uint PROB_BITS = 12;
private enum uint PROB_SCALE = 1u << PROB_BITS; // 4096
private enum uint RANS_BYTE_L = 1u << 23;

struct RansModel {
    ushort[256] freq;
    ushort[257] cum;
    ubyte[] sym_lut; // 4096-entry O(1) cumulative-to-symbol decode LUT per context? No: 64 * 4096 = 256 KiB!
}

/// Context-adaptive 32-bit rANS encoder/decoder over 64 octree occupancy contexts (symbols 1..255).
struct RansBuffer {
    ubyte[] bytes;
    size_t compressed_len;
    RansModel[] models;
}

private void buildContextModels(Arena* a, const ubyte[] occ, const ubyte[] ctx, RansModel[] models) @nogc nothrow {
    uint[256] raw;
    for (size_t c = 0; c < 64; c++) {
        for (size_t s = 0; s < 256; s++) raw[s] = 0;
        for (size_t i = 0; i < occ.length; i++) {
            if (ctx[i] == c) raw[occ[i]]++;
        }

        // Symbols 1..255 are valid non-empty octree occupancy masks (255 symbols).
        // Give each symbol 1..255 a minimum frequency of 1 (255 total), distribute remaining 3841 proportionally.
        ulong total_raw = 0;
        for (size_t s = 1; s < 256; s++) total_raw += raw[s];

        models[c].freq[0] = 0;
        uint used = 0;
        size_t max_s = 1;
        uint max_f = 0;
        for (size_t s = 1; s < 256; s++) {
            uint extra = 0;
            if (total_raw > 0 && raw[s] > 0) {
                extra = cast(uint)((cast(ulong)raw[s] * (PROB_SCALE - 255)) / total_raw);
            }
            uint f = 1 + extra;
            models[c].freq[s] = cast(ushort)f;
            used += f;
            if (f > max_f) {
                max_f = f;
                max_s = s;
            }
        }
        // Adjust peak symbol so sum == PROB_SCALE (4096) exactly
        if (used < PROB_SCALE) {
            models[c].freq[max_s] += cast(ushort)(PROB_SCALE - used);
        } else if (used > PROB_SCALE) {
            models[c].freq[max_s] -= cast(ushort)(used - PROB_SCALE);
        }

        uint cum = 0;
        for (size_t s = 0; s < 256; s++) {
            models[c].cum[s] = cast(ushort)cum;
            cum += models[c].freq[s];
        }
        models[c].cum[256] = cast(ushort)cum;

        models[c].sym_lut = a.allocSlice!ubyte(PROB_SCALE);
        for (size_t s = 1; s < 256; s++) {
            uint lo = models[c].cum[s];
            uint hi = models[c].cum[s + 1];
            for (uint v = lo; v < hi; v++) {
                models[c].sym_lut[v] = cast(ubyte)s;
            }
        }
    }
}

RansBuffer ransEncode(Arena* a, const ubyte[] occ, const ubyte[] ctx) @nogc nothrow {
    auto models = a.allocSlice!RansModel(64);
    buildContextModels(a, occ, ctx, models);

    // Reserve output buffer (worst-case ~ 2 * occ.length + 16, encoded backwards from end)
    size_t cap = occ.length * 2 + 64;
    auto raw_buf = a.allocSlice!ubyte(cap);
    size_t ptr = cap;

    uint state = RANS_BYTE_L;

    // Encode in reverse order so decoder reads forward cleanly
    for (size_t i = occ.length; i > 0; i--) {
        size_t idx = i - 1;
        ubyte sym = occ[idx];
        ubyte c = ctx[idx];
        uint freq = models[c].freq[sym];
        uint start = models[c].cum[sym];

        uint x_max = ((RANS_BYTE_L >> PROB_BITS) << 8) * freq;
        while (state >= x_max) {
            raw_buf[--ptr] = cast(ubyte)(state & 0xFFu);
            state >>= 8;
        }
        state = ((state / freq) << PROB_BITS) + (state % freq) + start;
    }

    // Flush final 32-bit state (big-endian for forward read)
    raw_buf[--ptr] = cast(ubyte)(state & 0xFFu);
    raw_buf[--ptr] = cast(ubyte)((state >> 8) & 0xFFu);
    raw_buf[--ptr] = cast(ubyte)((state >> 16) & 0xFFu);
    raw_buf[--ptr] = cast(ubyte)((state >> 24) & 0xFFu);

    size_t len = cap - ptr;
    return RansBuffer(raw_buf[ptr .. cap], len, models);
}

/// Decodes rANS compressed octree occupancy stream forward while updating octree contexts in lockstep!
bool ransDecodeAndVerify(
    Arena* a,
    const ubyte[] bitstream,
    const RansModel[] models,
    uint max_depth,
    size_t expected_points,
    size_t node_count,
    ubyte[] out_occ
) @nogc nothrow {
    if (bitstream.length < 4) return false;
    size_t pos = 0;
    uint state = (cast(uint)bitstream[0] << 24) |
                 (cast(uint)bitstream[1] << 16) |
                 (cast(uint)bitstream[2] << 8) |
                  cast(uint)bitstream[3];
    pos = 4;

    auto cur_ctx = a.allocSlice!ubyte(expected_points + 16);
    auto nxt_ctx = a.allocSlice!ubyte(expected_points + 16);
    size_t cur_len = 1;
    cur_ctx[0] = 0;
    size_t out_idx = 0;

    for (uint d = 0; d < max_depth; d++) {
        size_t nxt_len = 0;
        for (size_t i = 0; i < cur_len; i++) {
            ubyte c = cur_ctx[i];
            uint slot = state & (PROB_SCALE - 1);
            ubyte sym = models[c].sym_lut[slot];
            uint freq = models[c].freq[sym];
            uint start = models[c].cum[sym];

            state = freq * (state >> PROB_BITS) + (slot - start);
            while (state < RANS_BYTE_L && pos < bitstream.length) {
                state = (state << 8) | bitstream[pos++];
            }

            if (out_idx >= node_count) return false;
            out_occ[out_idx++] = sym;

            // Update child contexts identically to encoder
            ubyte pop = 0;
            for (uint b = 0; b < 8; b++) {
                if ((sym & (1u << b)) != 0) pop++;
            }
            if (pop == 0) return false;
            ubyte sib_class = cast(ubyte)(pop - 1);
            for (uint oct = 0; oct < 8; oct++) {
                if ((sym & (1u << oct)) != 0) {
                    nxt_ctx[nxt_len++] = cast(ubyte)((sib_class << 3) | oct);
                }
            }
        }
        auto tc = cur_ctx; cur_ctx = nxt_ctx; nxt_ctx = tc;
        cur_len = nxt_len;
    }

    return out_idx == node_count;
}
