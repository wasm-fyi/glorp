#include "cbor_scanner.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stddef.h>
#include <stdint.h>

namespace {

class CborWriter {
public:
    uint8_t *buf;
    uint32_t pos;
    uint32_t cap;

    void put_u8(uint8_t v) {
        if (pos < cap) buf[pos++] = v;
    }

    void put_head(uint8_t major, uint64_t val) {
        uint8_t m = (uint8_t)(major << 5);
        if (val < 24) {
            put_u8((uint8_t)(m | val));
        } else if (val <= 0xFF) {
            put_u8((uint8_t)(m | 24));
            put_u8((uint8_t)val);
        } else if (val <= 0xFFFF) {
            put_u8((uint8_t)(m | 25));
            put_u8((uint8_t)(val >> 8));
            put_u8((uint8_t)(val & 0xFF));
        } else if (val <= 0xFFFFFFFFULL) {
            put_u8((uint8_t)(m | 26));
            put_u8((uint8_t)(val >> 24));
            put_u8((uint8_t)(val >> 16));
            put_u8((uint8_t)(val >> 8));
            put_u8((uint8_t)(val & 0xFF));
        } else {
            put_u8((uint8_t)(m | 27));
            for (int s = 56; s >= 0; s -= 8) {
                put_u8((uint8_t)((val >> s) & 0xFF));
            }
        }
    }

    void put_uint(uint64_t v) { put_head(0, v); }
    void put_nint(uint64_t mag) { put_head(1, mag); }
    void put_bstr(const uint8_t *p, uint32_t n) {
        put_head(2, n);
        for (uint32_t i = 0; i < n && pos < cap; i++) buf[pos++] = p[i];
    }
    void put_tstr(const char *s, uint32_t n) {
        put_head(3, n);
        for (uint32_t i = 0; i < n && pos < cap; i++) buf[pos++] = (uint8_t)s[i];
    }
    void put_array(uint32_t n) { put_head(4, n); }
    void put_map(uint32_t n) { put_head(5, n); }
    void put_tag(uint64_t t) { put_head(6, t); }
};

uint32_t build_cose_telemetry_corpus(uint8_t *out, uint32_t cap, uint64_t seed, uint32_t records) {
    CborWriter w{out, 0, cap};
    uint64_t rng = seed;

    /* Tag 18 (COSE_Sign1-like array) inside root map */
    w.put_map(4);

    w.put_tstr("schema", 6);
    w.put_tstr("glorp.cbor.telemetry.v2-\xCE\xB1\xCE\xB2", 28); /* ASCII + valid UTF-8 Greek alpha/beta */

    w.put_tstr("epoch", 5);
    w.put_tag(1);
    w.put_uint(1734567890ULL + seed);

    w.put_tstr("chunks", 6);
    /* Indefinite-length byte string (0x5F ... 0xFF) */
    w.put_u8(0x5F);
    uint8_t chunk[96];
    for (uint32_t c = 0; c < 4; c++) {
        for (uint32_t k = 0; k < 64 + c * 8; k++) {
            chunk[k] = (uint8_t)(glorp_splitmix64(&rng) & 0xFF);
        }
        w.put_bstr(chunk, 64 + c * 8);
    }
    w.put_u8(0xFF);

    w.put_tstr("frames", 6);
    /* Indefinite-length array (0x9F ... 0xFF) of nested frame maps */
    w.put_u8(0x9F);
    uint8_t blob[512];
    for (uint32_t r = 0; r < records; r++) {
        w.put_map(5);

        w.put_tstr("id", 2);
        w.put_uint(10000 + r);

        w.put_tstr("delta", 5);
        w.put_nint((glorp_splitmix64(&rng) & 0xFFFF));

        w.put_tstr("ok", 2);
        w.put_u8((r & 1) ? 0xF5 : 0xF4); /* true / false */

        w.put_tstr("payload", 7);
        uint32_t blen = 64 + ((r * 37) % 384);
        for (uint32_t k = 0; k < blen; k++) {
            blob[k] = (uint8_t)(glorp_splitmix64(&rng) >> 16);
        }
        w.put_bstr(blob, blen);

        w.put_tstr("tags", 4);
        w.put_array(3);
        w.put_tstr("edge", 4);
        w.put_tstr("simd128", 7);
        w.put_u8(0xFA); /* float32 */
        uint32_t fbits = 0x40490FDBu;
        w.put_u8((uint8_t)(fbits >> 24));
        w.put_u8((uint8_t)(fbits >> 16));
        w.put_u8((uint8_t)(fbits >> 8));
        w.put_u8((uint8_t)(fbits & 0xFF));
    }
    w.put_u8(0xFF);

    return w.pos;
}

} /* namespace */

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    constexpr uint32_t WIRE_CAP = 65536;
    constexpr uint32_t EXT_CAP = 65536;
    uint8_t *wire = (uint8_t *)glorp_malloc(WIRE_CAP);
    uint8_t *ext  = (uint8_t *)glorp_malloc(EXT_CAP);
    if (!wire || !ext) return 0xDEAD0001ULL;

    uint64_t acc = glorp_fnv1a64_init();

    for (uint32_t round = 0; round < 3; round++) {
        uint32_t len = build_cose_telemetry_corpus(wire, WIRE_CAP, 0x1001ULL + round, 24 + round * 12);
        CborScanStats st = cbor_validate_and_extract(wire, len, ext, EXT_CAP);
        if (st.status != CborStatus::Ok || st.extracted_bytes == 0) {
            return 0xDEAD1000ULL | (uint64_t)st.status;
        }
        acc = glorp_fnv1a64_u64(acc, st.item_count);
        acc = glorp_fnv1a64_u64(acc, st.bstr_count);
        acc = glorp_fnv1a64_u64(acc, st.tstr_count);
        acc = glorp_fnv1a64_u64(acc, st.max_depth);
        acc = glorp_fnv1a64_u64(acc, st.extracted_bytes);
        acc = glorp_fnv1a64_u64(acc, st.bstr_xxh64);
        acc ^= XXH64(ext, st.extracted_bytes, round);
    }

    /* Negative well-formedness rejection checks */
    const uint8_t bad_trunc[] = {0x1B, 0x01, 0x02};
    const uint8_t bad_ai28[]  = {0x1C};
    const uint8_t bad_break[] = {0xFF};
    const uint8_t bad_odd_map[] = {0xBF, 0x61, 'a', 0xFF};
    const uint8_t bad_indef_bstr[] = {0x5F, 0x5F, 0x41, 0x00, 0xFF, 0xFF};
    const uint8_t bad_utf8[]  = {0x62, 0xC3, 0x28};
    const uint8_t bad_trail[] = {0x01, 0x02};

    struct BadCase { const uint8_t *p; uint32_t n; CborStatus expected; };
    const BadCase bads[] = {
        {bad_trunc, sizeof(bad_trunc), CborStatus::UnexpectedEof},
        {bad_ai28, sizeof(bad_ai28), CborStatus::ReservedAdditionalInfo},
        {bad_break, sizeof(bad_break), CborStatus::UnexpectedBreak},
        {bad_odd_map, sizeof(bad_odd_map), CborStatus::OddMapElements},
        {bad_indef_bstr, sizeof(bad_indef_bstr), CborStatus::InvalidIndefinite},
        {bad_utf8, sizeof(bad_utf8), CborStatus::InvalidUtf8},
        {bad_trail, sizeof(bad_trail), CborStatus::TrailingBytes},
    };

    for (size_t i = 0; i < sizeof(bads) / sizeof(bads[0]); i++) {
        CborScanStats st = cbor_validate_and_extract(bads[i].p, bads[i].n, ext, EXT_CAP);
        if (st.status != bads[i].expected) {
            return 0xDEAD2000ULL | (uint64_t)i;
        }
        acc = glorp_fnv1a64_u64(acc, (uint64_t)st.status);
    }

    return acc;
}
