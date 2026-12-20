#include "cbor.h"
#include "glorp_shim.h"
#include <stdio.h>
#include <string.h>

cbor_value_t *cbor_build_corpus_doc(uint32_t round, uint64_t *rng) {
    cbor_value_t *root = cbor_new_map(8);

    /* Mix integer keys and text keys in non-canonical insertion order to stress canonical sorter */
    cbor_map_put(root, cbor_new_text("schema_version", 14), cbor_new_uint(4));
    cbor_map_put(root, cbor_new_uint(100), cbor_new_text("tag-55799-self-desc", 19));
    cbor_map_put(root, cbor_new_text("a", 1), cbor_new_bool((round & 1U) == 0));

    /* Tag 1: Epoch-based date/time */
    cbor_map_put(root, cbor_new_text("timestamp", 9),
                 cbor_new_tag(1, cbor_new_uint(1734560000ULL + round * 13ULL)));

    /* Tag 2: Positive bignum */
    uint8_t bignum_bytes[12];
    for (size_t i = 0; i < sizeof(bignum_bytes); i++) {
        bignum_bytes[i] = (uint8_t)(glorp_splitmix64(rng) & 0xFFU);
    }
    bignum_bytes[0] |= 0x80U;
    cbor_map_put(root, cbor_new_text("merkle_root_bn", 14),
                 cbor_new_tag(2, cbor_new_bytes(bignum_bytes, sizeof(bignum_bytes))));

    /* Tag 4: Decimal fraction [exponent, mantissa] */
    cbor_value_t *dec_arr = cbor_new_array(2);
    cbor_array_push(dec_arr, cbor_new_nint(1)); /* -2 */
    cbor_array_push(dec_arr, cbor_new_uint(271828ULL + round * 17ULL));
    cbor_map_put(root, cbor_new_text("fee_decimal", 11), cbor_new_tag(4, dec_arr));

    /* Array exercising float16 exact, float32 exact, float64, uint64, negative ints */
    cbor_value_t *nums = cbor_new_array(8);
    cbor_array_push(nums, cbor_new_float(1.5));             /* exact float16 */
    cbor_array_push(nums, cbor_new_float(-4.0));            /* exact float16 */
    cbor_array_push(nums, cbor_new_float(100000.25));       /* exact float32 */
    cbor_array_push(nums, cbor_new_float(3.141592653589793)); /* requires float64 */
    cbor_array_push(nums, cbor_new_uint(0));
    cbor_array_push(nums, cbor_new_uint(1000000ULL + round));
    cbor_array_push(nums, cbor_new_nint(99 + round));       /* -100 - round */
    cbor_array_push(nums, (round & 2U) ? cbor_new_null() : cbor_new_undefined());
    cbor_map_put(root, cbor_new_text("samples", 7), nums);

    /* Embedded CBOR byte string (Tag 24) */
    cbor_value_t *inner = cbor_new_map(3);
    cbor_map_put(inner, cbor_new_text("node", 4), cbor_new_uint(round));
    cbor_map_put(inner, cbor_new_text("ok", 2), cbor_new_bool(true));
    cbor_map_put(inner, cbor_new_nint(0), cbor_new_text("neg-key", 7));
    cbor_buf_t inner_buf;
    cbor_buf_init(&inner_buf, 64);
    cbor_encode_canonical(inner, &inner_buf);
    cbor_map_put(root, cbor_new_uint(7), cbor_new_tag(24, cbor_new_bytes(inner_buf.buf, inner_buf.len)));

    /* Self-described CBOR wrapper (Tag 55799) */
    return cbor_new_tag(55799, root);
}
