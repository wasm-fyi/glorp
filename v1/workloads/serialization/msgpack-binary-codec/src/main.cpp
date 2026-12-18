#include "codec.hpp"
#include "value.hpp"
#include "glorp_shim.h"
#include <string.h>

#define MP_CAP 131072
static uint8_t g_wire_min[MP_CAP];
static uint8_t g_wire_mpk[MP_CAP];
static uint8_t g_wire_re[MP_CAP];

static bool verify_spec_vectors() {
    /* 1. Boundary integer & container minimal encoding checks */
    const int64_t ints[10] = { 0, 127, 128, 255, 256, -1, -32, -33, -128, -32769 };
    const size_t expected_sz[10] = { 1, 1, 2, 2, 3, 1, 1, 2, 2, 5 };
    for (int i = 0; i < 10; i++) {
        mp::Value *v = mp::make_int(ints[i]);
        size_t l1 = 0, l2 = 0;
        if (!mp::encode_minimal(v, g_wire_min, MP_CAP, &l1)) return false;
        if (!mp::encode_via_mpack(v, g_wire_mpk, MP_CAP, &l2)) return false;
        if (l1 != expected_sz[i] || l1 != l2 || memcmp(g_wire_min, g_wire_mpk, l1) != 0) return false;
        mp::Value *d = mp::decode_dispatch(g_wire_min, l1);
        if (!d || !mp::values_equal(v, d)) return false;
    }

    /* 2. Timestamp 32-bit (6B), 64-bit (10B), and 96-bit (15B) extension format checks */
    const int64_t ts_sec[3] = { 1700000000LL, 1700000000LL, -86400LL };
    const uint32_t ts_ns[3] = { 0u, 123456789u, 999000000u };
    const size_t ts_sz[3] = { 6, 10, 15 };
    for (int i = 0; i < 3; i++) {
        mp::Value *tv = mp::make_timestamp(ts_sec[i], ts_ns[i]);
        size_t l1 = 0, l2 = 0;
        if (!mp::encode_minimal(tv, g_wire_min, MP_CAP, &l1)) return false;
        if (!mp::encode_via_mpack(tv, g_wire_mpk, MP_CAP, &l2)) return false;
        if (l1 != ts_sz[i] || l1 != l2 || memcmp(g_wire_min, g_wire_mpk, l1) != 0) return false;
        mp::Value *d = mp::decode_dispatch(g_wire_min, l1);
        if (!d || !mp::values_equal(tv, d)) return false;
    }

    /* 3. Exercise MPack Builder + Expect API directly */
    char *mbuf = nullptr;
    size_t msize = 0;
    mpack_writer_t writer;
    mpack_writer_init_growable(&writer, &mbuf, &msize);
    mpack_build_map(&writer);
    mpack_write_cstr(&writer, "ok");
    mpack_write_true(&writer);
    mpack_write_cstr(&writer, "ext");
    const uint8_t ex[3] = { 0xAA, 0xBB, 0xCC };
    mpack_write_ext(&writer, 7, (const char *)ex, 3);
    mpack_complete_map(&writer);
    if (mpack_writer_destroy(&writer) != mpack_ok) return false;

    mpack_reader_t reader;
    mpack_reader_init_data(&reader, mbuf, msize);
    if (mpack_expect_map(&reader) != 2u) return false;
    mpack_expect_cstr_match(&reader, "ok");
    if (!mpack_expect_bool(&reader)) return false;
    mpack_expect_cstr_match(&reader, "ext");
    uint32_t elen = mpack_expect_ext(&reader, nullptr);
    char ex_got[4] = {};
    mpack_read_bytes(&reader, ex_got, elen);
    mpack_done_ext(&reader);
    mpack_done_map(&reader);
    if (mpack_reader_destroy(&reader) != mpack_ok || elen != 3u || memcmp(ex_got, ex, 3) != 0) {
        return false;
    }
    glorp_free(mbuf);
    return true;
}

static void fill_token(uint64_t *rng, char *dst, size_t len) {
    for (size_t i = 0; i < len; i++) {
        dst[i] = (char)('a' + (glorp_splitmix64(rng) % 26u));
    }
    dst[len] = '\0';
}

static mp::Value *build_workload_doc(uint64_t *rng, int round) {
    mp::Value *root = mp::make_map();
    char sbuf[128];
    uint8_t bbuf[640];

    /* 18 top-level keys -> forces map16 (0xDE) instead of fixmap */
    for (int k = 0; k < 18; k++) {
        fill_token(rng, sbuf, 4 + (size_t)(k % 8));
        sbuf[0] = (char)('a' + k); /* unique key prefix */
        mp::Value *key = mp::make_str(sbuf);
        mp::Value *val = nullptr;

        uint64_t r = glorp_splitmix64(rng);
        switch (k % 9) {
            case 0:
                /* Mix fixint, int8, int16, int32, int64 */
                val = mp::make_int((k == 0) ? -17 : ((int64_t)(r & 0xFFFFFFFFFFFFULL) - 0x800000000000LL));
                break;
            case 1:
                val = mp::make_uint((k == 1) ? 42ULL : r);
                break;
            case 2:
                val = mp::make_f64(((double)((int64_t)(r & 0xFFFFFF) - 0x800000)) / 512.0);
                break;
            case 3: {
                /* Str across fixstr (<=31) and str8 (>31) */
                size_t sl = (round & 1) ? (8u + (r % 20u)) : (40u + (r % 48u));
                fill_token(rng, sbuf, sl);
                val = mp::make_str_n(sbuf, (uint32_t)sl);
                break;
            }
            case 4: {
                /* Bin across bin8 (<=255) and bin16 (>255) */
                uint32_t bl = (k > 9) ? (300u + (uint32_t)(r % 280u)) : (16u + (uint32_t)(r % 120u));
                for (uint32_t i = 0; i < bl; i++) bbuf[i] = (uint8_t)(glorp_splitmix64(rng) >> 24);
                val = mp::make_bin(bbuf, bl);
                break;
            }
            case 5: {
                /* Timestamps across 32/64/96-bit formats */
                int64_t sec = (k == 5) ? (int64_t)(1700000000LL + (int64_t)(r & 0xFFFFF))
                                       : ((k == 14) ? -5000000LL : (int64_t)(1ULL << 35) + (int64_t)(r & 0xFFFFFF));
                uint32_t ns = (k == 5) ? 0u : (uint32_t)(r % 1000000000u);
                val = mp::make_timestamp(sec, ns);
                break;
            }
            case 6: {
                /* fixext1/2/4/8/16 and ext8 */
                static const uint32_t EXT_LENS[5] = { 1, 2, 4, 8, 16 };
                uint32_t el = (k > 9) ? 24u : EXT_LENS[(round + k) % 5];
                for (uint32_t i = 0; i < el; i++) bbuf[i] = (uint8_t)(glorp_splitmix64(rng) >> 16);
                val = mp::make_ext((int8_t)(10 + (k & 7)), bbuf, el);
                break;
            }
            case 7: {
                /* Nested array of 20 items -> forces array16 (0xDC) */
                val = mp::make_array();
                for (int a = 0; a < 20; a++) {
                    if (a % 4 == 0) mp::array_push(val, mp::make_nil());
                    else if (a % 4 == 1) mp::array_push(val, mp::make_bool((a + round) & 1));
                    else if (a % 4 == 2) mp::array_push(val, mp::make_f32((float)a * 1.25f));
                    else mp::array_push(val, mp::make_int((int64_t)a * -19 + round));
                }
                break;
            }
            default: {
                /* Nested sub-map */
                val = mp::make_map();
                mp::map_put(val, mp::make_str("id"), mp::make_uint((uint64_t)round * 32u + (uint64_t)k));
                mp::map_put(val, mp::make_str("ts"), mp::make_timestamp(1750000000LL + k, (uint32_t)(r % 999999u)));
                mp::map_put(val, mp::make_str("tag"), mp::make_bool((r & 1u) != 0));
                break;
            }
        }
        mp::map_put(root, key, val);
    }
    return root;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    if (!verify_spec_vectors()) return 0xDEAD0001ULL;

    uint64_t checksum = glorp_fnv1a64_init();
    uint64_t rng = 0x4d53475041434b35ULL; /* "MSGPACK5" */

    for (int round = 0; round < 16; round++) {
        glorp_heap_reset();

        mp::Value *doc = build_workload_doc(&rng, round);
        if (!doc) return 0xDEAD0002ULL;

        size_t len_min = 0, len_mpk = 0;
        if (!mp::encode_minimal(doc, g_wire_min, MP_CAP, &len_min)) return 0xDEAD0003ULL;
        if (!mp::encode_via_mpack(doc, g_wire_mpk, MP_CAP, &len_mpk)) return 0xDEAD0004ULL;

        /* Custom minimal encoder MUST match vendored MPack byte-for-byte */
        if (len_min != len_mpk || memcmp(g_wire_min, g_wire_mpk, len_min) != 0) {
            return 0xDEAD0005ULL;
        }
        checksum = glorp_fnv1a64_bytes(checksum, g_wire_min, len_min);

        /* Decode with 256-entry dispatch decoder */
        mp::Value *dec_disp = mp::decode_dispatch(g_wire_min, len_min);
        if (!dec_disp || !mp::values_equal(doc, dec_disp)) return 0xDEAD0006ULL;

        /* Decode with vendored MPack node tree */
        mpack_tree_t tree;
        mpack_tree_init_data(&tree, (const char *)g_wire_min, len_min);
        mpack_tree_parse(&tree);
        if (mpack_tree_error(&tree) != mpack_ok) return 0xDEAD0007ULL;
        mp::Value *dec_tree = mp::decode_via_mpack_node(mpack_tree_root(&tree));
        mpack_tree_destroy(&tree);
        if (!dec_tree || !mp::values_equal(doc, dec_tree)) return 0xDEAD0008ULL;

        /* Canonical re-encode check */
        size_t len_re = 0;
        if (!mp::encode_minimal(dec_tree, g_wire_re, MP_CAP, &len_re)) return 0xDEAD0009ULL;
        if (len_re != len_min || memcmp(g_wire_min, g_wire_re, len_min) != 0) return 0xDEAD000aULL;

        checksum = mp::hash_value(checksum, dec_disp);
    }

    return checksum;
}
