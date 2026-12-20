#include "bitstring.hpp"

namespace beam {

void bs_resolve(const ProcHeap& h, Term bin_term, uint8_t*& base_bytes, uint32_t& base_bit_off, uint32_t& bit_len) {
    uint32_t acc_off = 0;
    Term cur = bin_term;
    uint32_t cur_len = 0;
    bool len_set = false;
    while (is_box(cur)) {
        uint64_t* p = h.from_space + heap_off(cur);
        BoxSubtag sub = box_subtag(p[0]);
        if (sub == SUB_SUBBIN) {
            if (!len_set) {
                cur_len = static_cast<uint32_t>(p[3]);
                len_set = true;
            }
            acc_off += static_cast<uint32_t>(p[2]);
            cur = p[1];
        } else if (sub == SUB_BINARY) {
            if (!len_set) {
                cur_len = static_cast<uint32_t>(box_hdr_val(p[0]));
            }
            base_bytes = reinterpret_cast<uint8_t*>(p + 1);
            base_bit_off = acc_off;
            bit_len = cur_len;
            return;
        } else {
            break;
        }
    }
    base_bytes = nullptr;
    base_bit_off = 0;
    bit_len = 0;
}

void bs_resolve_mut(ProcHeap& h, Term bin_term, uint8_t*& base_bytes, uint32_t& base_bit_off, uint32_t& bit_len) {
    bs_resolve(h, bin_term, base_bytes, base_bit_off, bit_len);
}

static inline uint32_t read_bit_be(const uint8_t* buf, uint32_t pos) {
    return (buf[pos >> 3] >> (7u - (pos & 7u))) & 1u;
}

static inline void write_bit_be(uint8_t* buf, uint32_t pos, uint32_t bit) {
    uint32_t byte_idx = pos >> 3;
    uint32_t shift = 7u - (pos & 7u);
    if (bit & 1u) {
        buf[byte_idx] |= static_cast<uint8_t>(1u << shift);
    } else {
        buf[byte_idx] &= static_cast<uint8_t>(~(1u << shift));
    }
}

void bs_put_int(uint8_t* dst, uint32_t bit_pos, uint32_t num_bits, int64_t val, uint32_t flags) {
    if (num_bits == 0u || num_bits > 56u) return;
    uint64_t uval = static_cast<uint64_t>(val);
    if ((flags & BS_LITTLE) == 0u) {
        // Big-endian MSB-first
        for (uint32_t i = 0; i < num_bits; ++i) {
            uint32_t bit = static_cast<uint32_t>((uval >> (num_bits - 1u - i)) & 1ULL);
            write_bit_be(dst, bit_pos + i, bit);
        }
    } else {
        // Little-endian: byte-by-byte from LSB, bits within each byte MSB-first
        uint32_t rem = num_bits;
        uint32_t cur_pos = bit_pos;
        uint64_t v = uval;
        while (rem >= 8u) {
            uint8_t byte_val = static_cast<uint8_t>(v & 0xFFULL);
            for (uint32_t b = 0; b < 8u; ++b) {
                write_bit_be(dst, cur_pos + b, (byte_val >> (7u - b)) & 1u);
            }
            cur_pos += 8u;
            rem -= 8u;
            v >>= 8;
        }
        if (rem > 0u) {
            for (uint32_t b = 0; b < rem; ++b) {
                write_bit_be(dst, cur_pos + b, static_cast<uint32_t>((v >> (rem - 1u - b)) & 1ULL));
            }
        }
    }
}

bool bs_get_int(const uint8_t* src, uint32_t bit_pos, uint32_t end_bit, uint32_t num_bits, uint32_t flags, int64_t& out) {
    if (num_bits > 56u || bit_pos + num_bits > end_bit) return false;
    if (num_bits == 0u) {
        out = 0;
        return true;
    }
    uint64_t acc = 0;
    if ((flags & BS_LITTLE) == 0u) {
        for (uint32_t i = 0; i < num_bits; ++i) {
            acc = (acc << 1) | read_bit_be(src, bit_pos + i);
        }
    } else {
        uint32_t rem = num_bits;
        uint32_t cur_pos = bit_pos;
        uint32_t shift = 0;
        while (rem >= 8u) {
            uint64_t byte_val = 0;
            for (uint32_t b = 0; b < 8u; ++b) {
                byte_val = (byte_val << 1) | read_bit_be(src, cur_pos + b);
            }
            acc |= (byte_val << shift);
            cur_pos += 8u;
            rem -= 8u;
            shift += 8u;
        }
        if (rem > 0u) {
            uint64_t tail = 0;
            for (uint32_t b = 0; b < rem; ++b) {
                tail = (tail << 1) | read_bit_be(src, cur_pos + b);
            }
            acc |= (tail << shift);
        }
    }
    if ((flags & BS_SIGNED) != 0u) {
        uint64_t sign_bit = 1ULL << (num_bits - 1u);
        if (acc & sign_bit) {
            acc |= (~0ULL << num_bits);
        }
    }
    out = static_cast<int64_t>(acc);
    return true;
}

void bs_copy_bits(uint8_t* dst, uint32_t dst_bit, const uint8_t* src, uint32_t src_bit, uint32_t num_bits) {
    for (uint32_t i = 0; i < num_bits; ++i) {
        write_bit_be(dst, dst_bit + i, read_bit_be(src, src_bit + i));
    }
}

} // namespace beam
