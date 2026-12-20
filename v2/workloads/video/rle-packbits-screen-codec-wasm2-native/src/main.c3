module main;

import packbits;
import tile;
import frames;

char[tile::FRAME_BYTES] g_prev;
char[tile::FRAME_BYTES] g_curr;
char[tile::FRAME_BYTES] g_dec;
tile::EncodedFrame g_pkt;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong verify_kat() {
    // 1. PackBits replicate run KAT: 256 identical bytes -> two 128-byte runs (4 bytes total)
    char[256] solid;
    char[300] enc;
    char[256] dec;
    for (uint i = 0; i < 256; i++) solid[i] = (char)0x5A;
    uint elen = packbits::encode_packbits(&solid[0], 256, &enc[0], 300);
    if (elen != 4) return 0xDEAD0001;
    if ((uint)(char)enc[0] != 129 || (uint)(char)enc[1] != 0x5A) return 0xDEAD0002;
    uint dlen = packbits::decode_packbits(&enc[0], elen, &dec[0], 256);
    if (dlen != 256) return 0xDEAD0003;
    for (uint i = 0; i < 256; i++) {
        if (dec[i] != solid[i]) return 0xDEAD0004;
    }

    // 2. Mixed literal + replicate + PackBits noop (128) decoding KAT
    char[10] mixed_in = { 1, 2, 3, 4, 77, 77, 77, 77, 77, 9 };
    elen = packbits::encode_packbits(&mixed_in[0], 10, &enc[0], 300);
    if (elen == 0 || elen >= 10) return 0xDEAD0005;
    dlen = packbits::decode_packbits(&enc[0], elen, &dec[0], 256);
    if (dlen != 10) return 0xDEAD0006;
    for (uint i = 0; i < 10; i++) {
        if (dec[i] != mixed_in[i]) return 0xDEAD0007;
    }

    // 3. No-op byte 128 skipped cleanly by decoder
    char[5] noop_stream = { 1, 11, 22, 128, (char)254 };
    char[6] noop_full = { 1, 11, 22, 128, (char)254, 33 };
    dlen = packbits::decode_packbits(&noop_full[0], 6, &dec[0], 256);
    if (dlen != 5 || dec[0] != 11 || dec[1] != 22 || dec[2] != 33 || dec[4] != 33) {
        return 0xDEAD0008;
    }
    (void)noop_stream;

    return 0;
}

fn ulong benchmark() @export("benchmark") {
    ulong err = verify_kat();
    if (err != 0) return err;

    for (uint i = 0; i < tile::FRAME_BYTES; i++) {
        g_prev[i] = 0;
        g_dec[i] = 0;
    }

    ulong h = 14695981039346656037;

    for (uint f = 0; f < 12; f++) {
        if (f == 10) {
            // Exact duplicate frame -> must produce 0 dirty tiles!
            for (uint i = 0; i < tile::FRAME_BYTES; i++) {
                g_curr[i] = g_prev[i];
            }
        } else {
            frames::synthesize_screen_frame(&g_curr[0], f);
        }

        if (!tile::encode_screen_frame(&g_prev[0], &g_curr[0], &g_pkt)) {
            return 0xDEAD0010 + (ulong)f;
        }
        if (f == 10 && (g_pkt.dirty_tiles != 0 || g_pkt.payload_bytes != 20)) {
            return 0xDEAD0020;
        }
        if (f >= 1 && f <= 3 && g_pkt.dirty_tiles > 4) {
            return 0xDEAD0021;
        }

        if (!tile::decode_screen_frame(&g_pkt, &g_dec[0])) {
            return 0xDEAD0030 + (ulong)f;
        }

        // Verify lossless bit-exact reconstruction
        for (uint i = 0; i < tile::FRAME_BYTES; i++) {
            if (g_dec[i] != g_curr[i]) return 0xDEAD0040 + (ulong)f;
            g_prev[i] = g_curr[i];
        }

        h = fnv1a64_u64(h, (ulong)g_pkt.dirty_tiles);
        h = fnv1a64_u64(h, (ulong)g_pkt.payload_bytes);
        h = fnv1a64_u64(h, g_pkt.mask.lo);
        h = fnv1a64_u64(h, g_pkt.mask.hi);

        for (uint k = 0; k < g_pkt.payload_bytes; k += 4) {
            h ^= (ulong)(uint)(char)g_pkt.stream[k];
            h *= 1099511628211;
        }
    }

    // Final framebuffer hash
    for (uint i = 0; i < tile::FRAME_BYTES; i += 8) {
        ulong word = 0;
        for (uint b = 0; b < 8; b++) {
            word |= ((ulong)(uint)(char)g_dec[i + b]) << (b * 8);
        }
        h = fnv1a64_u64(h, word);
    }

    return h;
}
