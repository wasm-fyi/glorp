#include "cbor.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static bool verify_rfc8949_vectors(void) {
    /* 1. RFC 8949 Appendix A vectors */
    cbor_buf_t buf;
    cbor_buf_init(&buf, 128);

    cbor_value_t *v0 = cbor_new_uint(1000000ULL);
    if (cbor_encode_canonical(v0, &buf) != CBOR_OK) return false;
    const uint8_t exp_1m[] = { 0x1A, 0x00, 0x0F, 0x42, 0x40 };
    if (buf.len != sizeof(exp_1m) || memcmp(buf.buf, exp_1m, sizeof(exp_1m)) != 0) return false;

    /* -100 => 0x38 0x63 */
    buf.len = 0;
    cbor_value_t *vn100 = cbor_new_nint(99);
    if (cbor_encode_canonical(vn100, &buf) != CBOR_OK) return false;
    if (buf.len != 2 || buf.buf[0] != 0x38 || buf.buf[1] != 0x63) return false;

    /* Float16 exact compression: -4.0 => 0xF9 0xC4 0x00 */
    buf.len = 0;
    cbor_value_t *vf = cbor_new_float(-4.0);
    if (cbor_encode_canonical(vf, &buf) != CBOR_OK) return false;
    if (buf.len != 3 || buf.buf[0] != 0xF9 || buf.buf[1] != 0xC4 || buf.buf[2] != 0x00) return false;

    /* Canonical deterministic map key ordering: {100: "x", 10: "y", "a": "z"}
       RFC 8949 §4.2.1: keys sorted by encoded byte length then lexicographically:
       10 => 0x0A (1 byte), "a" => 0x61 'a' (2 bytes), 100 => 0x18 0x64 (2 bytes, 0x18 < 0x61!)
       So order MUST be: 10, 100, "a"! */
    cbor_value_t *m = cbor_new_map(3);
    cbor_map_put(m, cbor_new_text("a", 1), cbor_new_text("z", 1));
    cbor_map_put(m, cbor_new_uint(100), cbor_new_text("x", 1));
    cbor_map_put(m, cbor_new_uint(10), cbor_new_text("y", 1));
    buf.len = 0;
    if (cbor_encode_canonical(m, &buf) != CBOR_OK) return false;
    const uint8_t exp_map[] = {
        0xA3,
        0x0A, 0x61, 'y',
        0x18, 0x64, 0x61, 'x',
        0x61, 'a', 0x61, 'z'
    };
    if (buf.len != sizeof(exp_map) || memcmp(buf.buf, exp_map, sizeof(exp_map)) != 0) return false;

    /* Non-canonical float rejection in strict mode: float64(1.0) must be rejected when float16 suffices */
    const uint8_t non_canon_f64[] = { 0xFB, 0x3F, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 };
    cbor_value_t *tmp = NULL;
    if (cbor_decode(non_canon_f64, sizeof(non_canon_f64), (cbor_dec_opts_t){ .strict_canonical = true }, &tmp) != CBOR_ERR_NON_CANONICAL_FLOAT) {
        return false;
    }
    if (cbor_decode(non_canon_f64, sizeof(non_canon_f64), (cbor_dec_opts_t){ .strict_canonical = false }, &tmp) != CBOR_OK) {
        return false;
    }

    /* Indefinite-length array & text chunking vector: [_ 1, [2, 3], [_ 4, 5]] */
    const uint8_t indef_vec[] = { 0x9F, 0x01, 0x82, 0x02, 0x03, 0x9F, 0x04, 0x05, 0xFF, 0xFF };
    cbor_value_t *indef_val = NULL;
    if (cbor_decode(indef_vec, sizeof(indef_vec), (cbor_dec_opts_t){ .strict_canonical = false }, &indef_val) != CBOR_OK) {
        return false;
    }
    buf.len = 0;
    if (cbor_encode_canonical(indef_val, &buf) != CBOR_OK) return false;
    const uint8_t canon_arr[] = { 0x83, 0x01, 0x82, 0x02, 0x03, 0x82, 0x04, 0x05 };
    if (buf.len != sizeof(canon_arr) || memcmp(buf.buf, canon_arr, sizeof(canon_arr)) != 0) return false;

    return true;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_rfc8949_vectors()) {
        return 0xDEAD0001ULL;
    }

    uint64_t checksum = 14695981039346656037ULL;
    uint64_t rng = 0x43424F525F383934ULL;

    for (uint32_t round = 0; round < 32; round++) {
        glorp_heap_reset();

        cbor_value_t *doc = cbor_build_corpus_doc(round, &rng);
        if (!doc) return 0xDEAD0002ULL;

        cbor_buf_t canon_buf;
        cbor_buf_init(&canon_buf, 512);
        if (cbor_encode_canonical(doc, &canon_buf) != CBOR_OK) return 0xDEAD0003ULL;

        /* Strict canonical decode must accept canonical output */
        cbor_value_t *decoded = NULL;
        if (cbor_decode(canon_buf.buf, canon_buf.len, (cbor_dec_opts_t){ .strict_canonical = true }, &decoded) != CBOR_OK) {
            return 0xDEAD0004ULL;
        }

        /* Re-encode must be bit-identical */
        cbor_buf_t rt_buf;
        cbor_buf_init(&rt_buf, canon_buf.len);
        if (cbor_encode_canonical(decoded, &rt_buf) != CBOR_OK) return 0xDEAD0005ULL;
        if (rt_buf.len != canon_buf.len || memcmp(rt_buf.buf, canon_buf.buf, canon_buf.len) != 0) {
            return 0xDEAD0006ULL;
        }

        /* Also encode inner root in indefinite-length streaming format, decode leniently,
           canonicalize again, and assert exact canonical byte equality */
        cbor_buf_t indef_buf;
        cbor_buf_init(&indef_buf, canon_buf.len + 32);
        if (cbor_encode_indefinite_demo(decoded->u.tagged.inner, &indef_buf) != CBOR_OK) {
            return 0xDEAD0007ULL;
        }
        cbor_value_t *from_indef = NULL;
        if (cbor_decode(indef_buf.buf, indef_buf.len, (cbor_dec_opts_t){ .strict_canonical = false }, &from_indef) != CBOR_OK) {
            return 0xDEAD0008ULL;
        }
        cbor_buf_t recanon_buf;
        cbor_buf_init(&recanon_buf, canon_buf.len);
        cbor_value_t *wrapped = cbor_new_tag(55799, from_indef);
        if (cbor_encode_canonical(wrapped, &recanon_buf) != CBOR_OK) return 0xDEAD0009ULL;
        if (recanon_buf.len != canon_buf.len || memcmp(recanon_buf.buf, canon_buf.buf, canon_buf.len) != 0) {
            return 0xDEAD000AULL;
        }

        uint64_t h1 = XXH64(canon_buf.buf, canon_buf.len, 0x8949ULL + round);
        uint64_t h2 = XXH64(indef_buf.buf, indef_buf.len, 0x9E3779B9ULL ^ round);
        checksum = glorp_fnv1a64_u64(checksum, h1 ^ h2);
    }

    return checksum;
}
