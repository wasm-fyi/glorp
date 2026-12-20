module main;

import types;
import filter;
import adler32;

char[types::RAW_BYTES] g_orig;
char[types::ENCODED_BYTES] g_encoded;
char[types::RAW_BYTES] g_decoded;

fn ulong benchmark() @export("benchmark") {
    ulong h = types::fnv1a64_init();
    uint[5] filter_counts;

    for (uint scene = 0; scene < 3; scene++) {
        filter::synthesize_image(scene, &g_orig[0]);
        filter::encode_png_filtered_simd(&g_orig[0], &g_encoded[0], &filter_counts);
        filter::decode_png_filtered(&g_encoded[0], &g_decoded[0]);

        // Verify bit-exact PNG filter roundtrip
        for (uint i = 0; i < types::RAW_BYTES; i++) {
            if (g_orig[i] != g_decoded[i]) {
                return 0xDEAD0001 + (ulong)scene;
            }
        }

        // Verify SIMD Adler-32 matches scalar Adler-32 bit-for-bit
        uint a_simd = adler32::adler32_simd(&g_encoded[0], types::ENCODED_BYTES);
        uint a_scal = adler32::adler32_scalar(&g_encoded[0], types::ENCODED_BYTES);
        if (a_simd != a_scal) {
            return 0xDEAD0010 + (ulong)scene;
        }

        h = types::fnv1a64_u64(h, (ulong)a_simd);
        for (int f = 0; f < 5; f++) {
            h = types::fnv1a64_u64(h, (ulong)filter_counts[f]);
        }
        h = types::fnv1a64_bytes(h, &g_encoded[0], types::ENCODED_BYTES);
    }

    return h;
}
