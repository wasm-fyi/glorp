#ifndef GLORP_ALAC_HPP
#define GLORP_ALAC_HPP

#include <stdint.h>
#include <stddef.h>

static constexpr int ALAC_FRAME_SAMPLES = 1024;
static constexpr int ALAC_MAX_ORDER = 8;
static constexpr int ALAC_NUM_FRAMES = 16;

/* Standard Apple Lossless adaptive Rice history constants */
static constexpr uint32_t ALAC_MB0 = 10;
static constexpr uint32_t ALAC_PB0 = 40;
static constexpr uint32_t ALAC_KB0 = 14;
static constexpr uint32_t ALAC_MAX_PREFIX = 9;
static constexpr uint32_t ALAC_MAX_RUN = 255;

struct AlacHeader {
    uint8_t interlacing_shift;
    uint8_t interlacing_leftweight;
    uint8_t order[2];
    uint8_t den_shift[2];
    int16_t coefs[2][ALAC_MAX_ORDER];
    uint32_t payload_bits;
};

struct BitWriter {
    uint8_t *buf;
    size_t capacity;
    size_t bit_pos;

    void init(uint8_t *b, size_t cap) {
        buf = b;
        capacity = cap;
        bit_pos = 0;
        for (size_t i = 0; i < cap; i++) buf[i] = 0;
    }

    inline void write_bit(uint32_t bit) {
        size_t byte_i = bit_pos >> 3;
        if (byte_i < capacity) {
            uint32_t shift = 7u - (uint32_t)(bit_pos & 7u);
            buf[byte_i] |= (uint8_t)((bit & 1u) << shift);
        }
        bit_pos++;
    }

    void write_bits(uint32_t val, int nbits) {
        for (int i = nbits - 1; i >= 0; i--) {
            write_bit((val >> i) & 1u);
        }
    }

    size_t byte_len() const { return (bit_pos + 7u) >> 3; }
};

struct BitReader {
    const uint8_t *buf;
    size_t total_bits;
    size_t bit_pos;

    void init(const uint8_t *b, size_t nbytes) {
        buf = b;
        total_bits = nbytes * 8u;
        bit_pos = 0;
    }

    inline uint32_t read_bit() {
        if (bit_pos >= total_bits) {
            bit_pos++;
            return 0u;
        }
        size_t byte_i = bit_pos >> 3;
        uint32_t shift = 7u - (uint32_t)(bit_pos & 7u);
        uint32_t b = (buf[byte_i] >> shift) & 1u;
        bit_pos++;
        return b;
    }

    uint32_t read_bits(int nbits) {
        uint32_t v = 0;
        for (int i = 0; i < nbits; i++) {
            v = (v << 1) | read_bit();
        }
        return v;
    }
};

void alac_encode_stereo_frame(
    const int32_t *left, const int32_t *right, int nsamples,
    AlacHeader &hdr, uint8_t *out_bytes, size_t out_cap, size_t &out_len);

void alac_decode_stereo_frame(
    const AlacHeader &hdr, const uint8_t *in_bytes, size_t in_len,
    int32_t *out_left, int32_t *out_right, int nsamples);

float alac_score_frame_energy_simd(const int32_t *left, const int32_t *right, int nsamples);

extern "C" {
    void alac_mm_reset(void);
    void alac_mm_store_frame(uint64_t slot, uint64_t src_ptr, uint64_t nbytes);
    void alac_mm_load_frame(uint64_t slot, uint64_t dst_ptr, uint64_t nbytes);
    uint64_t alac_mm_total_bytes(void);
}

#endif /* GLORP_ALAC_HPP */
