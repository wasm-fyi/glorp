#include "framing.hpp"
#include "glorp_shim.h"
#include "snappy-c.h"
#include "snappy.h"

#include <cstring>
#include <string>

void* operator new(size_t s) { return glorp_malloc(s); }
void* operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

namespace {

inline uint32_t xorshift32(uint32_t* s) {
    uint32_t x = *s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *s = x;
    return x;
}

void build_json_corpus(std::string* out, size_t target_len) {
    out->clear();
    out->reserve(target_len + 128);
    uint32_t rng = 0x91827364u;
    const char* ops[4] = {"PUT", "GET", "DEL", "CAS"};
    uint32_t seq = 1;
    while (out->size() < target_len) {
        uint32_t r = xorshift32(&rng);
        char line[96];
        size_t p = 0;
        const char* prefix = "{\"id\":";
        for (size_t i = 0; prefix[i]; ++i) line[p++] = prefix[i];
        uint32_t v = seq++;
        char digits[12];
        int dn = 0;
        do { digits[dn++] = static_cast<char>('0' + (v % 10)); v /= 10; } while (v);
        while (dn--) line[p++] = digits[dn];
        const char* mid = ",\"op\":\"";
        for (size_t i = 0; mid[i]; ++i) line[p++] = mid[i];
        const char* op = ops[r & 3u];
        for (size_t i = 0; op[i]; ++i) line[p++] = op[i];
        const char* suf = "\",\"shard\":";
        for (size_t i = 0; suf[i]; ++i) line[p++] = suf[i];
        line[p++] = static_cast<char>('0' + ((r >> 4) & 7u));
        line[p++] = ',';
        line[p++] = '"';
        line[p++] = 'o';
        line[p++] = 'k';
        line[p++] = '"';
        line[p++] = ':';
        line[p++] = 't';
        line[p++] = 'r';
        line[p++] = 'u';
        line[p++] = 'e';
        line[p++] = '}';
        line[p++] = '\n';
        out->append(line, p);
    }
}

void build_mixed_corpus(std::string* out, size_t target_len) {
    out->clear();
    out->resize(target_len);
    uint32_t rng = 0xCAFEBABEu;
    size_t half = target_len / 2;
    // First half: highly compressible structured pattern (produces 0x00 chunks)
    for (size_t i = 0; i < half; ++i) {
        (*out)[i] = static_cast<char>((i & 15u) == 0 ? ('A' + ((i >> 4) & 7u)) : ('a' + (i & 3u)));
    }
    // Second half: high-entropy bytes (exercises 0x01 uncompressed chunk fallback)
    for (size_t i = half; i < target_len; ++i) {
        (*out)[i] = static_cast<char>(xorshift32(&rng) >> 24);
    }
}

} // namespace

extern "C" __attribute__((export_name("benchmark"))) uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();

    // 1. Verify RFC 3720 / Snappy Castagnoli CRC32C known test vector ("123456789" -> 0xE3069283)
    const uint8_t rfc_vec[9] = {'1','2','3','4','5','6','7','8','9'};
    uint32_t vec_crc = snappy_frame::crc32c(rfc_vec, sizeof(rfc_vec));
    if (vec_crc != 0xE3069283u) {
        return 0xDEAD000100000000ULL | vec_crc;
    }
    h = glorp_fnv1a64_u64(h, vec_crc);

    // 2. Direct Snappy block C and C++ APIs (levels 1 and 2)
    std::string json_buf;
    build_json_corpus(&json_buf, 12288);

    std::string blk1, blk2, unblk;
    snappy::Compress(json_buf.data(), json_buf.size(), &blk1, snappy::CompressionOptions(1));
    snappy::Compress(json_buf.data(), json_buf.size(), &blk2, snappy::CompressionOptions(2));
    if (blk1.empty() || blk2.empty() || blk1.size() >= json_buf.size()) {
        return 0xDEAD000200000000ULL;
    }
    if (!snappy::Uncompress(blk1.data(), blk1.size(), &unblk) || unblk != json_buf) {
        return 0xDEAD000300000000ULL;
    }
    if (!snappy::Uncompress(blk2.data(), blk2.size(), &unblk) || unblk != json_buf) {
        return 0xDEAD000400000000ULL;
    }
    h = glorp_fnv1a64_u64(h, blk1.size());
    h = glorp_fnv1a64_u64(h, blk2.size());

    // C API round-trip check
    size_t c_cap = snappy_max_compressed_length(json_buf.size());
    char* c_comp = static_cast<char*>(glorp_malloc(c_cap));
    size_t c_len = c_cap;
    if (snappy_compress(json_buf.data(), json_buf.size(), c_comp, &c_len) != SNAPPY_OK) {
        return 0xDEAD000500000000ULL;
    }
    if (snappy_validate_compressed_buffer(c_comp, c_len) != SNAPPY_OK) {
        return 0xDEAD000600000000ULL;
    }
    glorp_free(c_comp);
    h = glorp_fnv1a64_u64(h, c_len);

    // 3. Framed Snappy streaming across multi-chunk corpora (4 KB & 8 KB chunks, padding, fallback)
    std::string mixed_buf;
    build_mixed_corpus(&mixed_buf, 16384);

    const std::string* inputs[2] = {&json_buf, &mixed_buf};
    const size_t chunk_sizes[2] = {4096, 8192};

    for (int t = 0; t < 2; ++t) {
        std::string framed, recovered;
        snappy_frame::FrameStats enc_stats, dec_stats;
        if (!snappy_frame::encode_framed(
                reinterpret_cast<const uint8_t*>(inputs[t]->data()),
                inputs[t]->size(),
                &framed,
                chunk_sizes[t],
                true,
                &enc_stats)) {
            return 0xDEAD000700000000ULL | static_cast<uint64_t>(t);
        }

        if (!snappy_frame::decode_framed(
                reinterpret_cast<const uint8_t*>(framed.data()),
                framed.size(),
                &recovered,
                &dec_stats)) {
            return 0xDEAD000800000000ULL | static_cast<uint64_t>(t);
        }

        if (recovered != *inputs[t] ||
            enc_stats.compressed_chunks != dec_stats.compressed_chunks ||
            enc_stats.uncompressed_chunks != dec_stats.uncompressed_chunks) {
            return 0xDEAD000900000000ULL | static_cast<uint64_t>(t);
        }

        // Negative test: corrupt a payload byte and verify masked CRC32C rejects it
        if (framed.size() > 20) {
            framed[18] ^= 0x01;
            std::string bad;
            if (snappy_frame::decode_framed(
                    reinterpret_cast<const uint8_t*>(framed.data()),
                    framed.size(),
                    &bad,
                    nullptr)) {
                return 0xDEAD000A00000000ULL | static_cast<uint64_t>(t);
            }
            framed[18] ^= 0x01;
        }

        h = glorp_fnv1a64_u64(h, framed.size());
        h = glorp_fnv1a64_u64(h, enc_stats.compressed_chunks);
        h = glorp_fnv1a64_u64(h, enc_stats.uncompressed_chunks);
        h = glorp_fnv1a64_u64(h, enc_stats.last_masked_crc);
        h = glorp_fnv1a64_bytes(h, recovered.data(), recovered.size());
    }

    return h;
}
