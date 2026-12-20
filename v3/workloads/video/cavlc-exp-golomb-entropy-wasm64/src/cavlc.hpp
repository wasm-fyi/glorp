#ifndef CAVLC_HPP
#define CAVLC_HPP

#include <stddef.h>
#include <stdint.h>
#include "cavlc_tables.hpp"

namespace cavlc {

struct BitWriter {
    uint8_t *buf;
    size_t cap;
    size_t byte_pos;
    uint64_t bit_buf;
    int bit_count;

    void init(uint8_t *b, size_t c) {
        buf = b;
        cap = c;
        byte_pos = 0;
        bit_buf = 0;
        bit_count = 0;
    }

    void write_bits(uint32_t val, int nbits) {
        if (nbits <= 0) return;
        uint64_t masked = static_cast<uint64_t>(val) & ((nbits == 32) ? 0xFFFFFFFFull : ((1ull << nbits) - 1ull));
        bit_buf = (bit_buf << nbits) | masked;
        bit_count += nbits;
        while (bit_count >= 8) {
            bit_count -= 8;
            if (byte_pos < cap) {
                buf[byte_pos++] = static_cast<uint8_t>((bit_buf >> bit_count) & 0xFFu);
            }
        }
    }

    void write_zeros_then_one(int nzeros) {
        while (nzeros > 16) {
            write_bits(0u, 16);
            nzeros -= 16;
        }
        write_bits(1u, nzeros + 1);
    }

    void flush() {
        if (bit_count > 0 && byte_pos < cap) {
            buf[byte_pos++] = static_cast<uint8_t>((bit_buf << (8 - bit_count)) & 0xFFu);
            bit_count = 0;
            bit_buf = 0;
        }
    }

    void write_ue(uint32_t code_num);
    void write_se(int32_t val);
};

struct BitReader {
    const uint8_t *buf;
    size_t len;
    size_t byte_pos;
    uint64_t bit_buf;
    int bit_count;

    void init(const uint8_t *b, size_t l) {
        buf = b;
        len = l;
        byte_pos = 0;
        bit_buf = 0;
        bit_count = 0;
    }

    void refill() {
        while (bit_count <= 56 && byte_pos < len) {
            bit_buf = (bit_buf << 8) | static_cast<uint64_t>(buf[byte_pos++]);
            bit_count += 8;
        }
    }

    uint32_t peek_bits(int nbits) {
        refill();
        if (bit_count < nbits) {
            int pad = nbits - bit_count;
            return static_cast<uint32_t>((bit_buf << pad) & ((1ull << nbits) - 1ull));
        }
        return static_cast<uint32_t>((bit_buf >> (bit_count - nbits)) & ((1ull << nbits) - 1ull));
    }

    void consume_bits(int nbits) {
        if (nbits <= 0) return;
        refill();
        if (bit_count >= nbits) {
            bit_count -= nbits;
            bit_buf &= (bit_count == 0) ? 0ull : ((1ull << bit_count) - 1ull);
        } else {
            bit_count = 0;
            bit_buf = 0;
        }
    }

    uint32_t read_bits(int nbits) {
        if (nbits <= 0) return 0;
        uint32_t v = peek_bits(nbits);
        consume_bits(nbits);
        return v;
    }

    int count_leading_zeros() {
        int zeros = 0;
        while (true) {
            if (read_bits(1) == 1) break;
            zeros++;
            if (zeros > 32) break;
        }
        return zeros;
    }

    uint32_t read_ue();
    int32_t read_se();
};

class NeighborTable {
public:
    void init(int mb_w, int mb_h);
    void clear();
    int compute_nc(int mb_x, int mb_y, int blk_idx) const;
    void set_nz(int mb_x, int mb_y, int blk_idx, uint8_t nz);

private:
    int width_4x4_;
    int height_4x4_;
    uint8_t *nz_grid_;
};

void cavlc_encode_4x4(
    BitWriter &bw,
    const int16_t coeffs[16],
    int nC
);

bool cavlc_decode_4x4(
    BitReader &br,
    const CavlcTables &tables,
    int16_t coeffs[16],
    int nC,
    uint8_t &out_total_coeff
);

} // namespace cavlc

#endif
