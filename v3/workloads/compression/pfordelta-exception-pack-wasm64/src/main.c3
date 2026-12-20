module main;

import corpus;
import pfordelta;

const uint NUM_BLOCKS = 8u;
const uint COMP_CAP = 1280u;

uint[128] g_frame;
char[COMP_CAP] g_comp;
uint[128] g_decomp;

fn uint crc32_update(uint crc, char* data, uint len) {
    uint c = ~crc;
    for (uint i = 0u; i < len; i++) {
        c ^= (uint)data[i];
        for (int b = 0; b < 8; b++) {
            uint mask = 0u - (c & 1u);
            c = (c >> 1) ^ (0xEDB88320u & mask);
        }
    }
    return ~c;
}

fn ulong fnv1a_update_bytes(ulong h, char* data, uint len) {
    for (uint i = 0u; i < len; i++) {
        h ^= (ulong)data[i];
        h *= 1099511628211uL;
    }
    return h;
}

fn ulong fnv1a_update_u32(ulong h, uint* data, uint len) {
    for (uint i = 0u; i < len; i++) {
        uint v = data[i];
        h ^= (ulong)(v & 0xFFu); h *= 1099511628211uL;
        h ^= (ulong)((v >> 8) & 0xFFu); h *= 1099511628211uL;
        h ^= (ulong)((v >> 16) & 0xFFu); h *= 1099511628211uL;
        h ^= (ulong)((v >> 24) & 0xFFu); h *= 1099511628211uL;
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    uint comp_crc = 0u;
    ulong comp_fnv = 14695981039346656037uL;
    ulong dec_fnv = 14695981039346656037uL;
    ulong stats_acc = 0uL;

    for (uint b = 0u; b < NUM_BLOCKS; b++) {
        corpus::generate_frame(&g_frame[0], b);

        PForStats st = pfordelta::encode_block(&g_frame[0], &g_comp[0]);
        if (st.compressed_bytes == 0u || st.compressed_bytes > COMP_CAP) {
            return 0xDEAD000100000000uL | (ulong)b;
        }

        for (uint i = 0u; i < 128u; i++) {
            g_decomp[i] = 0xCAFEBABEu;
        }

        int dec_bytes = pfordelta::decode_block(&g_comp[0], st.compressed_bytes, &g_decomp[0]);
        if (dec_bytes != (int)st.compressed_bytes) {
            return 0xDEAD000200000000uL | ((ulong)b << 16) | (ulong)(uint)dec_bytes;
        }

        for (uint i = 0u; i < 128u; i++) {
            if (g_decomp[i] != g_frame[i]) {
                return 0xDEAD000300000000uL | ((ulong)b << 16) | (ulong)i;
            }
        }

        comp_crc = crc32_update(comp_crc, &g_comp[0], st.compressed_bytes);
        comp_fnv = fnv1a_update_bytes(comp_fnv, &g_comp[0], st.compressed_bytes);
        dec_fnv = fnv1a_update_u32(dec_fnv, &g_decomp[0], 128u);
        stats_acc ^= ((ulong)st.bit_width << (b * 6u)) ^ ((ulong)st.exception_count << 48) ^ (ulong)st.compressed_bytes;
    }

    ulong digest = comp_fnv ^ ((dec_fnv << 23) | (dec_fnv >> 41));
    digest ^= ((ulong)comp_crc << 32) ^ stats_acc;
    return digest;
}
