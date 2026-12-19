#include "crc32c.h"
#include "glorp_shim.h"

// Synthesize deterministic iSCSI, SCTP, and Kafka packet frames and verify
// SIMD128 128-bit polynomial-folded CRC32C Castagnoli against RFC 3720 / scalar.

static void fill_packet(uint8_t *buf, size_t len, uint64_t seed) {
    uint64_t st = seed;
    size_t i = 0;
    while (i + 8 <= len) {
        uint64_t v = glorp_splitmix64(&st);
        for (int k = 0; k < 8; k++) {
            buf[i + k] = (uint8_t)((v >> (k * 8)) & 0xFFu);
        }
        i += 8;
    }
    if (i < len) {
        uint64_t v = glorp_splitmix64(&st);
        for (size_t k = 0; i + k < len; k++) {
            buf[i + k] = (uint8_t)((v >> (k * 8)) & 0xFFu);
        }
    }
}

// Exercise sign-ext on signed 16-bit/8-bit delta fields in iSCSI/SCTP headers
static uint32_t compute_signed_delta_tag(const int16_t *fields, size_t n) {
    int32_t acc = 0;
    for (size_t i = 0; i < n; i++) {
        acc += (int32_t)fields[i] * (int32_t)((int8_t)(i * 17 - 64));
    }
    return (uint32_t)acc;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    crc32c_simd_init();

    // 1. Validate RFC 3720 / iSCSI standard Castagnoli test vector "123456789" -> 0xE3069283
    static const uint8_t rfc_vec[9] = {'1', '2', '3', '4', '5', '6', '7', '8', '9'};
    if (crc32c_scalar(0, rfc_vec, 9) != 0xE3069283u) {
        return 0xDEAD0001ULL;
    }

    // 2. Allocate 16 KiB aligned packet buffer and verify exact SIMD vs scalar across lengths
    const size_t max_len = 16384;
    uint8_t *pkt = (uint8_t *)glorp_malloc(max_len);
    if (!pkt) return 0xDEAD0002ULL;

    static const size_t test_sizes[] = {
        64, 65, 79, 80, 127, 128, 192, 255, 256, 511, 512, 1024, 1500, 4096, 9000, 16384
    };
    const size_t num_sizes = sizeof(test_sizes) / sizeof(test_sizes[0]);

    uint64_t h = glorp_fnv1a64_init();

    for (size_t s = 0; s < num_sizes; s++) {
        size_t len = test_sizes[s];
        fill_packet(pkt, len, 0xA5A55A5A01234567ULL + (uint64_t)s * 0x9E3779B97F4A7C15ULL);

        uint32_t init_crc = (uint32_t)(s * 0x10203040u);
        uint32_t ref_crc = crc32c_scalar(init_crc, pkt, len);
        uint32_t simd_crc = crc32c_simd(init_crc, pkt, len);
        if (ref_crc != simd_crc) {
            return 0xDEAD1000ULL | ((uint64_t)s << 32) | (uint64_t)simd_crc;
        }
        h = glorp_fnv1a64_u64(h, (uint64_t)simd_crc);
    }

    // 3. Throughput workload: checksum a stream of 256 iSCSI/SCTP/Kafka frames
    for (uint32_t frame = 0; frame < 256; frame++) {
        size_t flen = 512 + ((frame * 379u) % (max_len - 512));
        fill_packet(pkt, flen, 0x1122334455667788ULL ^ ((uint64_t)frame * 0xBF58476D1CE4E5B9ULL));
        uint32_t c = crc32c_simd(frame * 0x9E3779B9u, pkt, flen);
        uint32_t tag = compute_signed_delta_tag((const int16_t *)pkt, 32);
        h = glorp_fnv1a64_u64(h, ((uint64_t)c << 32) | (uint64_t)tag);
    }

    return h;
}
